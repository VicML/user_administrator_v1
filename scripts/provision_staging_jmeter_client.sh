#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
CLIENT_ID="${1:-}"
PROJECT_ID="${2:-${STAGING_PROJECT_ID:-}}"

if [[ -z "$CLIENT_ID" ]]; then
  printf '%s\n' "Usage: $0 CLIENT_ID [PROJECT_ID]" >&2
  exit 2
fi
if [[ -z "$PROJECT_ID" ]]; then
  read -r -p 'Staging GCP project ID: ' PROJECT_ID
fi
if [[ -z "$PROJECT_ID" ]]; then
  printf '%s\n' 'ERROR: A staging project ID is required.' >&2
  exit 2
fi
if ! command -v uv >/dev/null 2>&1; then
  printf '%s\n' 'ERROR: uv is required to run the OAuth client provisioner.' >&2
  exit 2
fi
if ! command -v python3 >/dev/null 2>&1; then
  printf '%s\n' 'ERROR: python3 is required to validate the provisioner output.' >&2
  exit 2
fi

printf 'Creating OAuth test client %s in staging project %s...\n' "$CLIENT_ID" "$PROJECT_ID" >&2
PROVISIONED="$(
  GOOGLE_CLOUD_PROJECT="$PROJECT_ID" \
    uv run --project "$REPO_ROOT" python -m scripts.provision_oauth_client \
      --client-id "$CLIENT_ID" \
      --scope users:read \
      --scope users:write
)"

if ! CLIENT_SECRET="$(printf '%s' "$PROVISIONED" | python3 -c '
import json, sys
result = json.load(sys.stdin)
if result.get("created") is not True or not result.get("client_secret"):
    raise SystemExit(3)
print(result["client_secret"])
')"; then
  printf 'ERROR: Client ID %s already exists or the provisioner returned no new secret. It does not reveal or rotate an existing secret. Choose a new client ID.\n' "$CLIENT_ID" >&2
  exit 3
fi

printf '{"client_id":"%s","project_id":"%s","scopes":["users:read","users:write"],"client_secret":"%s"}\n' \
  "$CLIENT_ID" "$PROJECT_ID" "$CLIENT_SECRET"
unset CLIENT_SECRET PROVISIONED
