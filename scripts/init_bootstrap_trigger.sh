#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Create the one-time manual Cloud Build trigger for infrastructure bootstrap.

Required environment variables (or interactive prompts):
  GCP_PROJECT_ID          Existing GCP project ID
  BUILD_REGION            Cloud Build region, for example us-central1
  BUILD_REPOSITORY        Full Cloud Build v2 repository resource name
  BOOTSTRAP_SERVICE_ACCOUNT  Existing service account used by the bootstrap build
  STATE_BUCKET            Globally unique GCS bucket name to create for Terraform state

Optional:
  TRIGGER_NAME            Defaults to infrastructure-bootstrap
  BOOTSTRAP_CONFIG        Defaults to cloudbuild-bootstrap.yaml
  BOOTSTRAP_BRANCH        Defaults to main

The repository connection, bootstrap config file, service account, and its IAM
permissions must exist before running this script. The script creates only a
Cloud Build trigger; it does not apply Terraform or create GCP resources.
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
prompt_value BUILD_REPOSITORY 'Cloud Build v2 repository resource (projects/PROJECT/locations/REGION/connections/CONNECTION/repositories/REPOSITORY)'
prompt_value BOOTSTRAP_SERVICE_ACCOUNT 'Existing bootstrap service account email'
prompt_value STATE_BUCKET 'Globally unique Terraform state bucket name'

TRIGGER_NAME="${TRIGGER_NAME:-infrastructure-bootstrap}"
BOOTSTRAP_BRANCH="${BOOTSTRAP_BRANCH:-main}"

[[ "$GCP_PROJECT_ID" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || fail "Invalid GCP project ID."
[[ "$BUILD_REGION" =~ ^[a-z0-9-]+$ ]] || fail "Invalid Cloud Build region."
[[ "$BUILD_REPOSITORY" == "projects/$GCP_PROJECT_ID/locations/$BUILD_REGION/connections/"*"/repositories/"* ]] || fail "BUILD_REPOSITORY must identify a repository connection in the selected project and region."
[[ "$BOOTSTRAP_SERVICE_ACCOUNT" == *@*.iam.gserviceaccount.com ]] || fail "Provide a service account email ending in .iam.gserviceaccount.com."
[[ "$STATE_BUCKET" =~ ^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$ ]] || fail "STATE_BUCKET must be a valid 3-63 character GCS bucket name."

gcloud auth list --filter=status:ACTIVE --format='value(account)' | grep -q . || fail "No active gcloud user. Run 'gcloud auth login' first."
gcloud projects describe "$GCP_PROJECT_ID" --format='value(projectId)' >/dev/null || fail "Cannot access project '$GCP_PROJECT_ID'."
gcloud iam service-accounts describe "$BOOTSTRAP_SERVICE_ACCOUNT" --project="$GCP_PROJECT_ID" --format='value(email)' >/dev/null || fail "Cannot find or access bootstrap service account '$BOOTSTRAP_SERVICE_ACCOUNT'."

existing_id="$(gcloud builds triggers list \
  --project="$GCP_PROJECT_ID" \
  --region="$BUILD_REGION" \
  --filter="name=$TRIGGER_NAME" \
  --format='value(id)')"
if [[ -n "$existing_id" ]]; then
  printf 'Trigger already exists; leaving it unchanged: %s (id %s)\n' "$TRIGGER_NAME" "$existing_id"
  exit 0
fi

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
  --substitutions="_STATE_BUCKET=$STATE_BUCKET,_REGION=$BUILD_REGION,_STATE_PREFIX=user-admin/bootstrap" \
  --require-approval

printf '\nTrigger created. Review it before running; the build config must create the bucket, migrate state, and apply only the approved bootstrap resources.\n'
