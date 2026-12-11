#!/usr/bin/env sh
set -eu

: "${PROJECT_ID:?PROJECT_ID is required}"
: "${STATE_BUCKET:?STATE_BUCKET is required}"
: "${REGION:?REGION is required}"
: "${ENVIRONMENT:?ENVIRONMENT is required}"
: "${BUILD_REPOSITORY:?BUILD_REPOSITORY is required}"
: "${JWT_ACTIVE_KID:?JWT_ACTIVE_KID is required}"
: "${COMMIT_SHA:?COMMIT_SHA is required}"

secret_version="$(cat /workspace/jwt-secret-version)"
image_digest="$(cat /workspace/api-image-digest)"
runtime_email="$(cat /workspace/runtime-service-account-email)"
pipeline_email="$(cat /workspace/pipeline-service-account-email)"
pr_email="$(cat /workspace/ci-test-service-account-email)"

service=infra/service
terraform -chdir="$service" init \
  -input=false \
  -lockfile=readonly \
  -backend-config="bucket=$STATE_BUCKET" \
  -backend-config="prefix=user-admin/service/$ENVIRONMENT"

export TF_VAR_project_id="$PROJECT_ID"
export TF_VAR_region="$REGION"
export TF_VAR_environment="$ENVIRONMENT"
export TF_VAR_image_digest="$image_digest"
export TF_VAR_release_revision="$COMMIT_SHA"
export TF_VAR_api_runtime_service_account_email="$runtime_email"
export TF_VAR_jwt_secret_version="$secret_version"
export TF_VAR_jwt_active_kid="$JWT_ACTIVE_KID"

terraform -chdir="$service" plan -input=false -lock-timeout=5m -out=/workspace/service.tfplan
terraform -chdir="$service" apply -input=false -lock-timeout=5m /workspace/service.tfplan
service_url="$(terraform -chdir="$service" output -raw service_url)"

ci=infra/ci
terraform -chdir="$ci" init \
  -input=false \
  -lockfile=readonly \
  -backend-config="bucket=$STATE_BUCKET" \
  -backend-config="prefix=user-admin/ci/$ENVIRONMENT"

export TF_VAR_project_id="$PROJECT_ID"
export TF_VAR_region="$REGION"
export TF_VAR_environment="$ENVIRONMENT"
export TF_VAR_cloud_build_repository="$BUILD_REPOSITORY"
export TF_VAR_pipeline_service_account="$pipeline_email"
export TF_VAR_pr_service_account="$pr_email"
export TF_VAR_state_bucket="$STATE_BUCKET"
export TF_VAR_api_runtime_service_account="$runtime_email"
export TF_VAR_jwt_secret_version="$secret_version"
export TF_VAR_jwt_active_kid="$JWT_ACTIVE_KID"

terraform -chdir="$ci" plan -input=false -lock-timeout=5m -out=/workspace/ci.tfplan
terraform -chdir="$ci" apply -input=false -lock-timeout=5m /workspace/ci.tfplan

printf 'Initial API deployment is ready: %s\n' "$service_url"
printf 'Release triggers are configured for %s.\n' "$ENVIRONMENT"
