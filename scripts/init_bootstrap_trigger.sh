#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Create the one-time manual Cloud Build trigger for infrastructure bootstrap.

Required environment variables (or interactive prompts):
  GCP_PROJECT_ID          Existing GCP project ID
  BUILD_REGION            Cloud Build region, for example us-central1
  BUILD_CONNECTION        Existing Cloud Build GitHub connection name
  BUILD_REPOSITORY_NAME   Existing Cloud Build repository name
  BOOTSTRAP_SERVICE_ACCOUNT  Existing service account used by the bootstrap build
  STATE_BUCKET            Globally unique GCS bucket name to create for Terraform state

Optional:
  TRIGGER_NAME            Defaults to infrastructure-bootstrap
  BOOTSTRAP_CONFIG        Defaults to cloudbuild-bootstrap.yaml
  BOOTSTRAP_BRANCH        Defaults to main
  JWT_ACTIVE_KID          Defaults to bootstrap-v1

The repository connection, bootstrap config file, service account, and its IAM
permissions must exist before running this script. The script creates or
validates only the Cloud Build trigger; it does not run the build or apply Terraform.
EOF
}

fail() {
  printf 'ERROR: %s\n' "$1" >&2
  exit 1
}

prompt_value() {
  local var_name="$1" prompt="$2" current="${!1:-}"
  if [[ -z "$current" ]]; then
    read -r -p "$prompt: " current
  fi
  [[ -n "$current" ]] || fail "$prompt is required."
  printf -v "$var_name" '%s' "$current"
}

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  usage
  exit 0
fi
[[ $# -eq 0 ]] || { usage >&2; exit 2; }

command -v gcloud >/dev/null 2>&1 || fail "Google Cloud CLI (gcloud) is not installed."

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
config_file="${BOOTSTRAP_CONFIG:-cloudbuild-bootstrap.yaml}"
config_path="$repo_root/$config_file"
[[ -f "$config_path" ]] || fail "Build config '$config_file' is missing from the repository. Add and commit the bootstrap build config before creating its trigger."

prompt_value GCP_PROJECT_ID 'Existing GCP project ID'
prompt_value BUILD_REGION 'Cloud Build region'
prompt_value BUILD_CONNECTION 'Cloud Build connection name'
prompt_value BUILD_REPOSITORY_NAME 'Cloud Build repository name'
prompt_value BOOTSTRAP_SERVICE_ACCOUNT 'Existing bootstrap service account email'
prompt_value STATE_BUCKET 'Globally unique Terraform state bucket name'

BUILD_REPOSITORY="projects/$GCP_PROJECT_ID/locations/$BUILD_REGION/connections/$BUILD_CONNECTION/repositories/$BUILD_REPOSITORY_NAME"

TRIGGER_NAME="${TRIGGER_NAME:-infrastructure-bootstrap}"
BOOTSTRAP_BRANCH="${BOOTSTRAP_BRANCH:-main}"

[[ "$GCP_PROJECT_ID" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || fail "Invalid GCP project ID."
[[ "$BUILD_REGION" =~ ^[a-z0-9-]+$ ]] || fail "Invalid Cloud Build region."
[[ "$BUILD_CONNECTION" =~ ^[a-z][a-z0-9-]{0,62}$ ]] || fail "Invalid Cloud Build connection name."
[[ "$BUILD_REPOSITORY_NAME" =~ ^[a-z][a-z0-9-]{0,62}$ ]] || fail "Invalid Cloud Build repository name."
[[ "$BOOTSTRAP_SERVICE_ACCOUNT" == *@*.iam.gserviceaccount.com ]] || fail "Provide a service account email ending in .iam.gserviceaccount.com."
[[ "$BOOTSTRAP_SERVICE_ACCOUNT" != "terraform-pipeline-sa@$GCP_PROJECT_ID.iam.gserviceaccount.com" ]] || fail "Use a dedicated bootstrap identity; the Terraform release identity must remain separate."
[[ "$STATE_BUCKET" =~ ^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$ ]] || fail "STATE_BUCKET must be a valid 3-63 character GCS bucket name."

gcloud auth list --filter=status:ACTIVE --format='value(account)' | grep -q . || fail "No active gcloud user. Run 'gcloud auth login' first."
gcloud projects describe "$GCP_PROJECT_ID" --format='value(projectId)' >/dev/null || fail "Cannot access project '$GCP_PROJECT_ID'."
gcloud iam service-accounts describe "$BOOTSTRAP_SERVICE_ACCOUNT" --project="$GCP_PROJECT_ID" --format='value(email)' >/dev/null || fail "Cannot find or access bootstrap service account '$BOOTSTRAP_SERVICE_ACCOUNT'."

existing_id="$(gcloud builds triggers list \
  --project="$GCP_PROJECT_ID" \
  --region="$BUILD_REGION" \
  --format=json | python3 -c '
import json
import sys

name = sys.argv[1]
triggers = json.load(sys.stdin)
match = next((trigger for trigger in triggers if trigger.get("name") == name), None)
if match:
    print(match.get("id", ""))
' "$TRIGGER_NAME")"

if [[ -n "$existing_id" ]]; then
  printf 'Trigger already exists; validating it without changes: %s (id %s)\n' "$TRIGGER_NAME" "$existing_id"
else
  printf 'Creating manual bootstrap trigger %s in project %s...\n' "$TRIGGER_NAME" "$GCP_PROJECT_ID"
  gcloud builds triggers create manual \
    --project="$GCP_PROJECT_ID" \
    --region="$BUILD_REGION" \
    --name="$TRIGGER_NAME" \
    --description='One-time infrastructure bootstrap using Terraform.' \
    --repository="$BUILD_REPOSITORY" \
    --branch="$BOOTSTRAP_BRANCH" \
    --build-config="$config_file" \
    --service-account="projects/$GCP_PROJECT_ID/serviceAccounts/$BOOTSTRAP_SERVICE_ACCOUNT" \
    --substitutions="_STATE_BUCKET=$STATE_BUCKET,_REGION=$BUILD_REGION,_STATE_PREFIX=user-admin/bootstrap,_BUILD_REPOSITORY=$BUILD_REPOSITORY,_BOOTSTRAP_SERVICE_ACCOUNT_EMAIL=$BOOTSTRAP_SERVICE_ACCOUNT,_ENVIRONMENT=staging,_JWT_ACTIVE_KID=${JWT_ACTIVE_KID:-bootstrap-v1}" \
    --require-approval
fi

trigger_file="$(mktemp)"
described=false
for attempt in 1 2 3 4 5; do
  if gcloud builds triggers describe "$TRIGGER_NAME" \
      --project="$GCP_PROJECT_ID" \
      --region="$BUILD_REGION" \
      --format=json > "$trigger_file" 2>/dev/null; then
    described=true
    break
  fi
  sleep 2
done

if [[ "$described" != true ]]; then
  rm -f "$trigger_file"
  fail "Cloud Build did not return trigger '$TRIGGER_NAME' after creation. Re-run this script to check it again."
fi

if ! EXPECTED_TRIGGER_NAME="$TRIGGER_NAME" \
    EXPECTED_CONFIG="$config_file" \
    EXPECTED_PROJECT_ID="$GCP_PROJECT_ID" \
    EXPECTED_REGION="$BUILD_REGION" \
    EXPECTED_REPOSITORY="$BUILD_REPOSITORY" \
    EXPECTED_BRANCH="$BOOTSTRAP_BRANCH" \
    EXPECTED_SERVICE_ACCOUNT="projects/$GCP_PROJECT_ID/serviceAccounts/$BOOTSTRAP_SERVICE_ACCOUNT" \
    EXPECTED_BOOTSTRAP_SERVICE_ACCOUNT_EMAIL="$BOOTSTRAP_SERVICE_ACCOUNT" \
    EXPECTED_STATE_BUCKET="$STATE_BUCKET" \
    EXPECTED_JWT_ACTIVE_KID="${JWT_ACTIVE_KID:-bootstrap-v1}" \
    python3 - "$trigger_file" <<'PY'
import json
import os
import sys

with open(sys.argv[1], encoding="utf-8") as trigger_file:
    trigger = json.load(trigger_file)

config_path = trigger.get("gitFileSource", {}).get("path") or trigger.get("filename")
expected = {
    "name": os.environ["EXPECTED_TRIGGER_NAME"],
    "build config path": os.environ["EXPECTED_CONFIG"],
    "serviceAccount": os.environ["EXPECTED_SERVICE_ACCOUNT"],
}
actual = {
    "name": trigger.get("name"),
    "build config path": config_path,
    "serviceAccount": trigger.get("serviceAccount"),
}
for key, value in expected.items():
    if actual[key] != value:
        print(f"Trigger mismatch for {key}: expected {value!r}, got {actual[key]!r}", file=sys.stderr)
        sys.exit(1)

expected_substitutions = {
    "_STATE_BUCKET": os.environ["EXPECTED_STATE_BUCKET"],
    "_REGION": os.environ["EXPECTED_REGION"],
    "_STATE_PREFIX": "user-admin/bootstrap",
    "_BUILD_REPOSITORY": os.environ["EXPECTED_REPOSITORY"],
    "_BOOTSTRAP_SERVICE_ACCOUNT_EMAIL": os.environ["EXPECTED_BOOTSTRAP_SERVICE_ACCOUNT_EMAIL"],
    "_ENVIRONMENT": "staging",
    "_JWT_ACTIVE_KID": os.environ["EXPECTED_JWT_ACTIVE_KID"],
}
if trigger.get("substitutions", {}) != expected_substitutions:
    print("Trigger substitutions do not match the requested configuration.", file=sys.stderr)
    sys.exit(1)

if trigger.get("approvalConfig", {}).get("approvalRequired") is not True:
    print("Trigger does not require manual approval.", file=sys.stderr)
    sys.exit(1)

event_type = trigger.get("eventType")
if event_type not in {None, "MANUAL"}:
    print(f"Expected a manual trigger, got eventType={event_type!r}.", file=sys.stderr)
    sys.exit(1)

source = trigger.get("sourceToBuild", {})
repository = source.get("repository") or source.get("uri")
if repository != os.environ["EXPECTED_REPOSITORY"]:
    print(f"Trigger repository mismatch: expected {os.environ['EXPECTED_REPOSITORY']!r}, got {repository!r}", file=sys.stderr)
    sys.exit(1)

ref = source.get("ref", "")
if ref not in {os.environ["EXPECTED_BRANCH"], f"refs/heads/{os.environ['EXPECTED_BRANCH']}"}:
    print(f"Trigger branch mismatch: expected {os.environ['EXPECTED_BRANCH']!r}, got {ref!r}", file=sys.stderr)
    sys.exit(1)

if trigger.get("disabled", False):
    print("Trigger exists but is disabled.", file=sys.stderr)
    sys.exit(1)
PY
then
  rm -f "$trigger_file"
  fail "Trigger '$TRIGGER_NAME' exists but does not match the requested configuration. It was not modified."
fi

rm -f "$trigger_file"

printf '\nTrigger is present and its configuration was verified: %s\n' "$TRIGGER_NAME"
printf 'It is idempotent: another run validates and leaves a matching trigger unchanged.\n'
