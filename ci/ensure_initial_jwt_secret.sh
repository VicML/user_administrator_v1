#!/usr/bin/env bash
set -euo pipefail

: "${PROJECT_ID:?PROJECT_ID is required}"
: "${JWT_SECRET_ID:?JWT_SECRET_ID is required}"
: "${JWT_ACTIVE_KID:?JWT_ACTIVE_KID is required}"

if ! [[ "$JWT_ACTIVE_KID" =~ ^[A-Za-z0-9._-]{1,64}$ ]]; then
  echo 'JWT_ACTIVE_KID must contain only letters, digits, dot, underscore, or hyphen.' >&2
  exit 1
fi

version_name="$(gcloud secrets versions list "$JWT_SECRET_ID" \
  --project="$PROJECT_ID" \
  --filter='state=ENABLED' \
  --sort-by='~createTime' \
  --limit=1 \
  --format='value(name)' | awk -F/ 'NF { print $NF; exit }')"

if [[ -z "$version_name" ]]; then
  # The Cloud SDK builder image does not guarantee python3. Generate a
  # JSON-safe hexadecimal key using standard shell utilities instead.
  jwt_key="$(od -An -N48 -tx1 /dev/urandom | tr -d '[:space:]')"
  [[ "$jwt_key" =~ ^[0-9a-f]{96}$ ]] || {
    echo 'Could not generate a valid JWT signing key.' >&2
    exit 1
  }
  secret_payload="{\"$JWT_ACTIVE_KID\":\"$jwt_key\"}"
  printf '%s' "$secret_payload" \
    | gcloud secrets versions add "$JWT_SECRET_ID" --project="$PROJECT_ID" --data-file=- >/dev/null

  version_name="$(gcloud secrets versions list "$JWT_SECRET_ID" \
    --project="$PROJECT_ID" \
    --filter='state=ENABLED' \
    --sort-by='~createTime' \
    --limit=1 \
    --format='value(name)' | awk -F/ 'NF { print $NF; exit }')"
else
  escaped_kid="${JWT_ACTIVE_KID//./\\.}"
  if ! gcloud secrets versions access "$version_name" \
      --secret="$JWT_SECRET_ID" \
      --project="$PROJECT_ID" \
      | grep -Eq "\"${escaped_kid}\"[[:space:]]*:[[:space:]]*\"[A-Za-z0-9_-]{32,}\""; then
    printf 'Secret %s already has an enabled version but it does not contain JWT_ACTIVE_KID=%s. Set the correct trigger substitution or rotate the secret deliberately.\n' \
      "$JWT_SECRET_ID" "$JWT_ACTIVE_KID" >&2
    exit 1
  fi
fi

[[ "$version_name" =~ ^[1-9][0-9]*$ ]] || {
  echo 'Could not determine a numeric enabled JWT secret version.' >&2
  exit 1
}

printf '%s\n' "$version_name" > /workspace/jwt-secret-version
printf 'JWT Secret Manager version ready: %s (key ID %s).\n' "$version_name" "$JWT_ACTIVE_KID"
