#!/usr/bin/env bash
set -euo pipefail

uv run --project . ruff check .
uv run --project . ruff format --check .
bash ci/verify_terraform.sh
uv run --project . pytest -q

export GOOGLE_CLOUD_PROJECT=user-admin-ci
export JWT_SIGNING_KEYS_JSON='{"ci":"ci-only-signing-key-012345678901234567890123456789"}'
export JWT_ACTIVE_KID=ci
export JWT_ISSUER=user-admin-ci
export JWT_AUDIENCE=user-admin-ci
uv run --project . pytest -q --run-integration -m integration tests/integration

uv run --project . python -m scripts.provision_oauth_client \
  --client-id ci-smoke --scope users:read --scope users:write > /tmp/ci-client.json

uv run --project . uvicorn app.main:app --host 127.0.0.1 --port 8080 \
  > /tmp/api.log 2>&1 &
api_pid=$!
trap 'kill "$api_pid" 2>/dev/null || true' EXIT

uv run --project . python - <<'PY'
import time

import httpx

for _ in range(40):
    try:
        response = httpx.get("http://127.0.0.1:8080/health", timeout=1)
        if response.status_code == 200:
            break
    except httpx.HTTPError:
        time.sleep(0.25)
else:
    raise SystemExit("API health did not become ready")
PY

export API_URL=http://127.0.0.1:8080
export CLIENT_ID="$(uv run --project . python -c 'import json; print(json.load(open("/tmp/ci-client.json"))["client_id"])')"
export CLIENT_SECRET="$(uv run --project . python -c 'import json; print(json.load(open("/tmp/ci-client.json"))["client_secret"])')"
uv run --project . pytest -q --run-integration -m integration tests/smoke
