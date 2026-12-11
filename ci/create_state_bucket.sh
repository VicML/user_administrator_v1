#!/usr/bin/env bash
set -euo pipefail

: "${PROJECT_ID:?PROJECT_ID is required}"
: "${STATE_BUCKET:?STATE_BUCKET is required}"
: "${REGION:?REGION is required}"

bucket_uri="gs://${STATE_BUCKET}"

gcloud services enable storage.googleapis.com iam.googleapis.com --project="$PROJECT_ID"

if gcloud storage buckets describe "$bucket_uri" --project="$PROJECT_ID" >/dev/null 2>&1; then
  existing_location="$(gcloud storage buckets describe "$bucket_uri" --project="$PROJECT_ID" --format='value(location)')"
  if [[ "${existing_location,,}" != "${REGION,,}" ]]; then
    printf 'Bucket %s already exists in location %s, expected %s.\n' "$STATE_BUCKET" "$existing_location" "$REGION" >&2
    exit 1
  fi
else
  gcloud storage buckets create "$bucket_uri" \
    --project="$PROJECT_ID" \
    --location="$REGION" \
    --uniform-bucket-level-access \
    --public-access-prevention \
    --labels='application=user-admin,managed_by=terraform'
fi

gcloud storage buckets update "$bucket_uri" \
  --project="$PROJECT_ID" \
  --uniform-bucket-level-access \
  --public-access-prevention \
  --versioning

pipeline_account="terraform-pipeline-sa@${PROJECT_ID}.iam.gserviceaccount.com"
if gcloud iam service-accounts describe "$pipeline_account" --project="$PROJECT_ID" >/dev/null 2>&1; then
  printf 'true\n' > /workspace/pipeline-service-account-exists
else
  printf 'false\n' > /workspace/pipeline-service-account-exists
fi
