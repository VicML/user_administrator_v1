#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Remove the one-time bootstrap trigger and its temporary IAM grants.

Required environment variables (or interactive prompts):
  GCP_PROJECT_ID                 Project used for the bootstrap deployment
  BUILD_REGION                   Cloud Build and Terraform region
  STATE_BUCKET                   Terraform GCS state bucket
  BOOTSTRAP_SERVICE_ACCOUNT      Bootstrap service-account email

Optional:
  PIPELINE_SERVICE_ACCOUNT       Defaults to terraform-pipeline-sa@PROJECT.iam.gserviceaccount.com
  BOOTSTRAP_TRIGGER_NAME        Defaults to infrastructure-bootstrap

The script plans the platform Terraform change with bootstrap_service_account_email
empty, allows only removal of the three bootstrap impersonation bindings, shows the
plan, and asks before applying it. It then deletes the bootstrap trigger and removes
the bootstrap service account's temporary project-level roles. It does not delete the
service account, release triggers, application resources, state bucket, or Cloud Build
service-agent permissions.
EOF
}

fail() { printf 'ERROR: %s\n' "$1" >&2; exit 1; }

prompt_value() {
  local name="$1" prompt="$2" value="${!1:-}"
  if [[ -z "$value" ]]; then read -r -p "$prompt: " value; fi
  [[ -n "$value" ]] || fail "$prompt is required."
  printf -v "$name" '%s' "$value"
}

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then usage; exit 0; fi
[[ $# -eq 0 ]] || { usage >&2; exit 2; }
command -v gcloud >/dev/null 2>&1 || fail 'Google Cloud CLI (gcloud) is not installed.'
command -v terraform >/dev/null 2>&1 || fail 'Terraform is not installed.'
command -v python3 >/dev/null 2>&1 || fail 'Python 3 is required to validate the Terraform plan.'

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
prompt_value GCP_PROJECT_ID 'GCP project ID'
prompt_value BUILD_REGION 'Cloud Build and application region'
prompt_value STATE_BUCKET 'Terraform state bucket name'
prompt_value BOOTSTRAP_SERVICE_ACCOUNT 'Bootstrap service-account email'
PIPELINE_SERVICE_ACCOUNT="${PIPELINE_SERVICE_ACCOUNT:-terraform-pipeline-sa@$GCP_PROJECT_ID.iam.gserviceaccount.com}"
BOOTSTRAP_TRIGGER_NAME="${BOOTSTRAP_TRIGGER_NAME:-infrastructure-bootstrap}"

[[ "$BOOTSTRAP_SERVICE_ACCOUNT" == *@*.iam.gserviceaccount.com ]] \
  || fail 'BOOTSTRAP_SERVICE_ACCOUNT must be a full service-account email.'
[[ "$PIPELINE_SERVICE_ACCOUNT" == *@*.iam.gserviceaccount.com ]] \
  || fail 'PIPELINE_SERVICE_ACCOUNT must be a full service-account email.'

gcloud auth list --filter=status:ACTIVE --format='value(account)' | grep -q . \
  || fail "No active gcloud identity. Run 'gcloud auth login' first."
gcloud projects describe "$GCP_PROJECT_ID" --format='value(projectId)' >/dev/null \
  || fail "Cannot access project '$GCP_PROJECT_ID'."
gcloud auth application-default print-access-token >/dev/null \
  || fail "Terraform ADC is unavailable. Run 'gcloud auth application-default login'."
gcloud iam service-accounts describe "$BOOTSTRAP_SERVICE_ACCOUNT" \
  --project="$GCP_PROJECT_ID" --format='value(email)' >/dev/null \
  || fail "Cannot access bootstrap service account '$BOOTSTRAP_SERVICE_ACCOUNT'."

trigger_id="$(gcloud builds triggers list --project="$GCP_PROJECT_ID" \
  --region="$BUILD_REGION" --format=json | python3 -c '
import json
import sys
name = sys.argv[1]
triggers = json.load(sys.stdin)
match = next((trigger for trigger in triggers if trigger.get("name") == name), None)
if match:
    print(match.get("id", ""))
' "$BOOTSTRAP_TRIGGER_NAME")"

if [[ -n "$trigger_id" ]]; then
  trigger_file="$(mktemp "${TMPDIR:-/tmp}/bootstrap-trigger.XXXXXX")"
  if ! gcloud builds triggers describe "$trigger_id" --project="$GCP_PROJECT_ID" \
      --region="$BUILD_REGION" --format=json > "$trigger_file"; then
    rm -f "$trigger_file"
    fail "Could not inspect trigger '$BOOTSTRAP_TRIGGER_NAME'; no cleanup was applied."
  fi
  if ! EXPECTED_TRIGGER_NAME="$BOOTSTRAP_TRIGGER_NAME" \
       EXPECTED_TRIGGER_SERVICE_ACCOUNT="projects/$GCP_PROJECT_ID/serviceAccounts/$BOOTSTRAP_SERVICE_ACCOUNT" \
       python3 - "$trigger_file" <<'PY'
import json
import os
import sys

with open(sys.argv[1], encoding="utf-8") as stream:
    trigger = json.load(stream)

if trigger.get("name") != os.environ["EXPECTED_TRIGGER_NAME"]:
    raise SystemExit("Trigger name did not match; refusing cleanup.")
if trigger.get("serviceAccount") != os.environ["EXPECTED_TRIGGER_SERVICE_ACCOUNT"]:
    raise SystemExit("Trigger does not use the specified bootstrap identity; refusing cleanup.")
if (trigger.get("gitFileSource", {}).get("path") or trigger.get("filename")) != "cloudbuild-bootstrap.yaml":
    raise SystemExit("Trigger does not use cloudbuild-bootstrap.yaml; refusing cleanup.")
PY
  then
    rm -f "$trigger_file"
    fail 'Bootstrap trigger identity/configuration validation failed; no cleanup was applied.'
  fi
  rm -f "$trigger_file"
else
  printf 'Bootstrap trigger %s is already absent.\n' "$BOOTSTRAP_TRIGGER_NAME"
fi

export TF_VAR_project_id="$GCP_PROJECT_ID"
export TF_VAR_region="$BUILD_REGION"
export TF_VAR_environment=staging
export TF_VAR_terraform_state_bucket_name="$STATE_BUCKET"
export TF_VAR_terraform_pipeline_service_account="$PIPELINE_SERVICE_ACCOUNT"
export TF_VAR_bootstrap_service_account_email=''

plan_file="$(mktemp "${TMPDIR:-/tmp}/bootstrap-cleanup.XXXXXX")"
trap 'rm -f "$plan_file"' EXIT
terraform -chdir="$repo_root/infra/platform" init \
  -input=false \
  -lockfile=readonly \
  -backend-config="bucket=$STATE_BUCKET" \
  -backend-config='prefix=user-admin/platform/staging'
terraform -chdir="$repo_root/infra/platform" plan \
  -input=false -lock-timeout=5m -out="$plan_file"

terraform -chdir="$repo_root/infra/platform" show -json "$plan_file" | python3 -c '
import json
import sys

plan = json.load(sys.stdin)
allowed = {
    "google_service_account_iam_member.bootstrap_act_as_runtime[0]",
    "google_service_account_iam_member.bootstrap_act_as_pipeline[0]",
    "google_service_account_iam_member.bootstrap_act_as_ci_test[0]",
}
unexpected = []
for change in plan.get("resource_changes", []):
    actions = change.get("change", {}).get("actions", [])
    if actions == ["no-op"]:
        continue
    if change.get("address") not in allowed or actions != ["delete"]:
        unexpected.append((change.get("address"), actions))
if unexpected:
    print("Refusing cleanup because Terraform plans unrelated changes:", file=sys.stderr)
    for address, actions in unexpected:
        print(f"  {address}: {actions}", file=sys.stderr)
    sys.exit(1)
'

terraform -chdir="$repo_root/infra/platform" show "$plan_file"
printf '\nThe reviewed Terraform plan removes only temporary bootstrap impersonation bindings.\n'
read -r -p 'Apply this plan, delete the bootstrap trigger, and remove its temporary project roles? [y/N] ' answer
[[ "$answer" == [yY] || "$answer" == [yY][eE][sS] ]] || fail 'Cancelled; no changes applied.'

terraform -chdir="$repo_root/infra/platform" apply -input=false -lock-timeout=5m "$plan_file"

if [[ -n "$trigger_id" ]]; then
  gcloud builds triggers delete "$trigger_id" --project="$GCP_PROJECT_ID" \
    --region="$BUILD_REGION" --quiet
else
  printf 'Bootstrap trigger %s is already absent.\n' "$BOOTSTRAP_TRIGGER_NAME"
fi

roles=(
  roles/serviceusage.serviceUsageAdmin
  roles/storage.admin
  roles/iam.serviceAccountAdmin
  roles/iam.roleAdmin
  roles/resourcemanager.projectIamAdmin
  roles/artifactregistry.admin
  roles/datastore.owner
  roles/run.admin
  roles/secretmanager.admin
  roles/monitoring.editor
  roles/cloudbuild.builds.editor
  roles/logging.logWriter
)
policy_file="$(mktemp "${TMPDIR:-/tmp}/bootstrap-iam-policy.XXXXXX")"
trap 'rm -f "$plan_file" "$policy_file"' EXIT
gcloud projects get-iam-policy "$GCP_PROJECT_ID" --format=json > "$policy_file"
for role in "${roles[@]}"; do
  if python3 -c '
import json
import sys
role, member = sys.argv[1:]
policy = json.load(sys.stdin)
sys.exit(0 if any(binding.get("role") == role and member in binding.get("members", []) for binding in policy.get("bindings", [])) else 1)
' "$role" "serviceAccount:$BOOTSTRAP_SERVICE_ACCOUNT" < "$policy_file"; then
    gcloud projects remove-iam-policy-binding "$GCP_PROJECT_ID" \
      --member="serviceAccount:$BOOTSTRAP_SERVICE_ACCOUNT" --role="$role" --quiet
  fi
done

printf '\nBootstrap trigger and temporary project-level grants have been removed.\n'
printf 'The bootstrap service account remains; it has no bootstrap project roles.\n'
