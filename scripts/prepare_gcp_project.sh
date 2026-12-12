#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Prepare an existing, billing-enabled GCP project for the one-time bootstrap build.

Required environment variables (or interactive prompts):
  GCP_PROJECT_ID              Existing GCP project ID
  BOOTSTRAP_SERVICE_ACCOUNT   Service-account ID, e.g. bootstrap-deployer

This script enables required APIs, creates the bootstrap service account if
missing, and grants the project roles required by cloudbuild-bootstrap.yaml.
It does not create a project, link billing, connect GitHub, create a trigger,
or run Terraform/deployments.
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
command -v gcloud >/dev/null 2>&1 || fail "Google Cloud CLI (gcloud) is not installed."

prompt_value GCP_PROJECT_ID 'Existing GCP project ID'
prompt_value BOOTSTRAP_SERVICE_ACCOUNT 'Bootstrap service-account ID'
[[ "$GCP_PROJECT_ID" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || fail 'Invalid GCP project ID.'
[[ "$BOOTSTRAP_SERVICE_ACCOUNT" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || fail 'Invalid service-account ID.'

active_account="$(gcloud auth list --filter=status:ACTIVE --format='value(account)')"
[[ -n "$active_account" ]] || fail "No active gcloud identity. Run 'gcloud auth login' first."
gcloud projects describe "$GCP_PROJECT_ID" --format='value(projectId)' >/dev/null \
  || fail "Cannot access project '$GCP_PROJECT_ID'."
billing_enabled="$(gcloud billing projects describe "$GCP_PROJECT_ID" --format='value(billingEnabled)')"
[[ "$billing_enabled" == true || "$billing_enabled" == True ]] \
  || fail "Project '$GCP_PROJECT_ID' must have an active billing account linked."

printf 'Preparing project %s using identity %s. This grants elevated bootstrap permissions.\n' \
  "$GCP_PROJECT_ID" "$active_account"
read -r -p 'Continue? [y/N] ' answer
[[ "$answer" == [yY] || "$answer" == [yY][eE][sS] ]] || fail 'Cancelled; no changes applied.'

for api in cloudbuild.googleapis.com secretmanager.googleapis.com \
           run.googleapis.com artifactregistry.googleapis.com \
           firestore.googleapis.com iam.googleapis.com \
           cloudresourcemanager.googleapis.com monitoring.googleapis.com \
           logging.googleapis.com storage.googleapis.com; do
  gcloud services enable "$api" --project="$GCP_PROJECT_ID"
done

gcloud beta services identity create --service=cloudbuild.googleapis.com \
  --project="$GCP_PROJECT_ID" >/dev/null

if ! gcloud iam service-accounts describe \
    "$BOOTSTRAP_SERVICE_ACCOUNT@$GCP_PROJECT_ID.iam.gserviceaccount.com" \
    --project="$GCP_PROJECT_ID" --format='value(email)' >/dev/null 2>&1; then
  gcloud iam service-accounts create "$BOOTSTRAP_SERVICE_ACCOUNT" \
    --project="$GCP_PROJECT_ID" \
    --display-name='One-time infrastructure bootstrap deployer'
fi

service_account="$BOOTSTRAP_SERVICE_ACCOUNT@$GCP_PROJECT_ID.iam.gserviceaccount.com"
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
for role in "${roles[@]}"; do
  gcloud projects add-iam-policy-binding "$GCP_PROJECT_ID" \
    --member="serviceAccount:$service_account" --role="$role" --quiet
done

project_number="$(gcloud projects describe "$GCP_PROJECT_ID" --format='value(projectNumber)')"
cloudbuild_agent="service-$project_number@gcp-sa-cloudbuild.iam.gserviceaccount.com"
gcloud projects add-iam-policy-binding "$GCP_PROJECT_ID" \
  --member="serviceAccount:$cloudbuild_agent" \
  --role=roles/secretmanager.admin --quiet

printf '\nBootstrap identity is ready: %s\n' "$service_account"
printf 'Next: complete the GitHub connection authorization, register the repository, then run scripts/init_bootstrap_trigger.sh.\n'
