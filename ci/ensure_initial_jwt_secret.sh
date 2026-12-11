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
  python3 - "$JWT_ACTIVE_KID" <<'PY' | gcloud secrets versions add "$JWT_SECRET_ID" --project="$PROJECT_ID" --data-file=- >/dev/null
import json
import secrets
import sys

print(json.dumps({sys.argv[1]: secrets.token_urlsafe(48)}))
PY

  version_name="$(gcloud secrets versions list "$JWT_SECRET_ID" \
    --project="$PROJECT_ID" \
    --filter='state=ENABLED' \
    --sort-by='~createTime' \
    --limit=1 \
    --format='value(name)' | awk -F/ 'NF { print $NF; exit }')"
else
  if ! gcloud secrets versions access "$version_name" \
      --secret="$JWT_SECRET_ID" \
      --project="$PROJECT_ID" \
      | python3 -c 'import json,sys; value=json.load(sys.stdin).get(sys.argv[1]); sys.exit(0 if isinstance(value,str) and len(value.encode()) >= 32 else 1)' "$JWT_ACTIVE_KID"; then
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
