#!/usr/bin/env bash
set -euo pipefail

: "${PROJECT_ID:?PROJECT_ID is required}"
: "${REGION:?REGION is required}"
: "${BUILD_ID:?BUILD_ID is required}"

image="${REGION}-docker.pkg.dev/${PROJECT_ID}/user-admin/api:bootstrap-${BUILD_ID}"
digest="$(gcloud artifacts docker images describe "$image" \
  --project="$PROJECT_ID" \
  --format='value(image_summary.digest)')"

[[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || {
  printf 'Artifact Registry returned an invalid image digest for %s.\n' "$image" >&2
  exit 1
}

printf '%s\n' "${image%:*}@${digest}" > /workspace/api-image-digest
printf 'Resolved immutable image digest: %s@%s\n' "${image%:*}" "$digest"
