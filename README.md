# User Administration API

This repository contains the ongoing development of a RESTful user administration API.

## Local development

Requires Python 3.13, `uv`

```bash
uv sync --project . --group dev
uv run --project . fastapi dev app/main.py
```


Check `http://127.0.0.1:8000/health` and the API documentation at
`http://127.0.0.1:8000/docs`.

## Local Firestore

The emulator does not require a GCP project or credentials. In one terminal, run:

```bash
docker compose up --build -d firestore-emulator
```

In another terminal, explicitly run the integration tests:

```bash
FIRESTORE_EMULATOR_HOST=127.0.0.1:8085 \
GOOGLE_CLOUD_PROJECT=user-administrator-test \
uv run --project pyproject.toml pytest -q --run-integration -m integration
```

The regular test suite skips integration tests. Integration tests fail if enabled without FIRESTORE_EMULATOR_HOST, preventing accidental connections to GCP.

## Provision an OAuth Client

With the local Firestore emulator running, create an evaluation client:

```bash
GOOGLE_CLOUD_PROJECT=user-administrator-test \
FIRESTORE_EMULATOR_HOST=127.0.0.1:8085 \
uv run --project pyproject.toml python scripts/provision_oauth_client.py \
  --client-id local-evaluator \
  --scope users:read --scope users:write

The command displays the secret only once. Store it in the client's secret store. The server persists only the Argon2 hash.
```

Running the command again with the same client ID preserves the existing hash and scopes; it does not reveal or rotate the secret. In GCP, run the command with an ADC identity authorized to access Firestore. The consuming client should store its secret in its own Secret Manager. Read endpoints require users:read; creating, updating, or deleting users requires users:write. Assigning the admin role also requires users:admin.

### Rotate the JWT Signing Key

Store a JSON object containing the accepted keys in Secret Manager. When rotating the key, add the new key without removing the old one, then update `JWT_ACTIVE_KID` so newly issued tokens are signed with it:

```json
{"2026-01":"OLD_KEY_AT_LEAST_32_BYTES","2026-02":"NEW_KEY_AT_LEAST_32_BYTES"}
```

Configure JWT_SIGNING_KEYS_JSON as a reference to the secret and set JWT_ACTIVE_KID=2026-02. After waiting longer than the maximum token lifetime, publish a new secret version that removes 2026-01. Do not store this JSON in Git or in the image.

The token endpoint still needs edge rate limiting before it is exposed in production. A per-instance limiter would not be effective as Cloud Run scales.

## Logging and Monitoring

Each request writes a JSON line to stdout with its severity, parameterized FastAPI route, method, status, duration, request ID, release, and GCP trace, when available. The route does not include specific IDs, and the middleware does not log query strings, headers, or request bodies. Cloud Run sends stdout logs to Cloud Logging and exposes request and latency metrics to Cloud Monitoring.