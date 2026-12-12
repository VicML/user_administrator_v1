#!/usr/bin/env sh
set -eu

: "${PROJECT_ID:?PROJECT_ID is required}"
: "${STATE_BUCKET:?STATE_BUCKET is required}"
: "${STATE_PREFIX:?STATE_PREFIX is required}"
: "${REGION:?REGION is required}"
: "${BOOTSTRAP_SERVICE_ACCOUNT_EMAIL:?BOOTSTRAP_SERVICE_ACCOUNT_EMAIL is required}"

bootstrap=infra/bootstrap
terraform -chdir="$bootstrap" init \
  -input=false \
  -lockfile=readonly \
  -backend-config="bucket=$STATE_BUCKET" \
  -backend-config="prefix=$STATE_PREFIX"

# Terraform evaluates required root-module variables for state and import
# commands too, so provide them before inspecting or importing the state.
export TF_VAR_project_id="$PROJECT_ID"
export TF_VAR_region="$REGION"
export TF_VAR_state_bucket_name="$STATE_BUCKET"

if ! terraform -chdir="$bootstrap" state list 2>/dev/null | grep -qx 'google_storage_bucket.terraform_state'; then
  terraform -chdir="$bootstrap" import \
    -input=false \
    -lock-timeout=5m \
    google_storage_bucket.terraform_state \
    "$STATE_BUCKET"
fi

if ! terraform -chdir="$bootstrap" state list 2>/dev/null | grep -qx 'google_service_account.terraform_pipeline' \
    && [ "$(cat /workspace/pipeline-service-account-exists)" = true ]; then
  pipeline_email="terraform-pipeline-sa@${PROJECT_ID}.iam.gserviceaccount.com"
  terraform -chdir="$bootstrap" import \
    -input=false \
    -lock-timeout=5m \
    google_service_account.terraform_pipeline \
    "projects/${PROJECT_ID}/serviceAccounts/${pipeline_email}"
fi

terraform -chdir="$bootstrap" plan \
  -input=false \
  -lock-timeout=5m \
  -out=/workspace/bootstrap.tfplan
terraform -chdir="$bootstrap" apply -input=false -lock-timeout=5m /workspace/bootstrap.tfplan
terraform -chdir="$bootstrap" output -raw terraform_pipeline_service_account > /workspace/pipeline-service-account-email

platform=infra/platform
terraform -chdir="$platform" init \
  -input=false \
  -lockfile=readonly \
  -backend-config="bucket=$STATE_BUCKET" \
  -backend-config="prefix=user-admin/platform/staging"

export TF_VAR_project_id="$PROJECT_ID"
export TF_VAR_region="$REGION"
export TF_VAR_environment=staging
export TF_VAR_terraform_state_bucket_name="$STATE_BUCKET"
export TF_VAR_terraform_pipeline_service_account="terraform-pipeline-sa@${PROJECT_ID}.iam.gserviceaccount.com"
export TF_VAR_bootstrap_service_account_email="$BOOTSTRAP_SERVICE_ACCOUNT_EMAIL"

terraform -chdir="$platform" plan -input=false -lock-timeout=5m -out=/workspace/platform.tfplan
terraform -chdir="$platform" apply -input=false -lock-timeout=5m /workspace/platform.tfplan
terraform -chdir="$platform" output -raw api_runtime_service_account > /workspace/runtime-service-account-email
terraform -chdir="$platform" output -raw ci_test_service_account > /workspace/ci-test-service-account-email

printf 'Bootstrap and platform Terraform stacks are applied.\n'
