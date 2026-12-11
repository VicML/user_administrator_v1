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