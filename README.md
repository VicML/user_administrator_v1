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
cp .env.example .env
docker compose up --build -d
```

In another terminal, provision the test client. The command prints the secret only once; keep it only for this local session and do not commit it to Git:

```bash
set -a
source .env
set +a
export FIRESTORE_EMULATOR_HOST=127.0.0.1:8085
uv run --project . python -m scripts.provision_oauth_client \
  --client-id local-smoke --scope users:read --scope users:write
```

With the client provisioned, test the full container flow:

```bash
export API_URL=http://127.0.0.1:8080
export CLIENT_ID=local-smoke
export CLIENT_SECRET='SECRET_FROM_PREVIOUS_OUTPUT'
uv run --project pyproject.toml pytest -q --run-integration -m integration tests/smoke
docker compose down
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
```

The command displays the secret only once. Store it in the client's secret store. The server persists only the Argon2 hash.

Running the command again with the same client ID preserves the existing hash and scopes; it does not reveal or rotate the secret. In GCP, run the command with an ADC identity authorized to access Firestore. The consuming client should store its secret in its own Secret Manager. Read endpoints require users:read; creating, updating, or deleting users requires users:write. Assigning the admin role also requires users:admin.

### Rotate the JWT Signing Key

Store a JSON object containing the accepted keys in Secret Manager. When rotating the key, add the new key without removing the old one, then update `JWT_ACTIVE_KID` so newly issued tokens are signed with it:

```json
{"2026-01":"OLD_KEY_AT_LEAST_32_BYTES","2026-02":"NEW_KEY_AT_LEAST_32_BYTES"}
```

Configure JWT_SIGNING_KEYS_JSON as a reference to the secret and set JWT_ACTIVE_KID=2026-02. After waiting longer than the maximum token lifetime, publish a new secret version that removes 2026-01. Do not store this JSON in Git or in the image.

The token endpoint still needs edge rate limiting before it is exposed in production. A per-instance limiter would not be effective as Cloud Run scales.

## Initial GCP Bootstrap and Deployment

The one-time manual bootstrap trigger runs tests, creates a private versioned Terraform state bucket, adopts it into the bootstrap Terraform state, provisions the platform and a JWT signing key in Secret Manager, builds and deploys the initial staging release to Cloud Run, and creates the staging release and pull request triggers. It does not create a GCP project or connect GitHub; those are prerequisites.

Before using it:

- Install Google Cloud CLI, run `gcloud auth login`, and select an existing project with billing enabled.
- Enable the Cloud Build API and connect the GitHub repository through a Cloud Build v2 connection. The repository resource must point to this project and the same region used by the trigger.
- Create a dedicated bootstrap service account. Grant it the roles required by the initial build: `roles/serviceusage.serviceUsageAdmin`, `roles/storage.admin`, `roles/iam.serviceAccountAdmin`, `roles/iam.roleAdmin`, `roles/resourcemanager.projectIamAdmin`, `roles/artifactregistry.admin`, `roles/datastore.owner`, `roles/run.admin`, `roles/secretmanager.admin`, `roles/monitoring.editor`, `roles/cloudbuild.builds.editor`, and `roles/logging.logWriter`. The platform stack grants that account `roles/iam.serviceAccountUser` only on the runtime and trigger service accounts it must use. The human identity creating/running the trigger needs `roles/iam.serviceAccountUser` on the bootstrap account and Cloud Build permissions to create, run, and approve builds.
- Protect `main` and review the bootstrap config. It has elevated project permissions; the trigger requires manual approval. Delete or disable the bootstrap trigger after a successful initial deployment.
- Commit and push the bootstrap config and scripts to the `main` branch before creating/running the trigger. The bootstrap run itself still requires approval in Cloud Build.

Create the trigger from the repository root:

```bash
export PATH="$HOME/.local/google-cloud-sdk/bin:$PATH" # only if gcloud is installed there
gcloud auth login
./scripts/init_bootstrap_trigger.sh
```

The script prompts for the project ID, Cloud Build region, full Cloud Build v2 repository resource name, bootstrap service account email, and globally unique state bucket name. It creates a manual trigger with approval required and then reads it back from Cloud Build to verify its repository, branch, build config, service account, substitutions, and approval setting. Rerunning it leaves a matching trigger unchanged and fails if an existing trigger with that name differs. It does not create infrastructure or run the trigger itself. The build creates the bucket if needed, then uses Terraform remote state from the beginning. It deploys the current commit as `staging`; later release tags use the automated release triggers.

The initial build uses an enabled JWT secret version if it contains the configured active key ID. If the secret has no enabled versions, it generates a signing key and writes it directly to Secret Manager without printing or storing its value in the repository. Keep the generated secret there; do not add it to Git, substitutions, or build arguments.

Run the created trigger from the CLI with the same project and region entered above, then approve the build in Cloud Build when it requests approval:

```bash
gcloud builds triggers run infrastructure-bootstrap \
  --project=YOUR_PROJECT_ID \
  --region=YOUR_CLOUD_BUILD_REGION \
  --branch=main
```

The build output reports the staging Cloud Run URL. The bootstrap trigger is privileged and intended for initial setup. After success, delete or disable it, remove its project-level bootstrap role grants, and apply the platform stack with `bootstrap_service_account_email` empty to remove the temporary service-account impersonation bindings. The staging release and pull request triggers are created by Terraform and use separate service accounts.

## Logging and Monitoring

Each request writes a JSON line to stdout with its severity, parameterized FastAPI route, method, status, duration, request ID, release, and GCP trace, when available. The route does not include specific IDs, and the middleware does not log query strings, headers, or request bodies. Cloud Run sends stdout logs to Cloud Logging and exposes request and latency metrics to Cloud Monitoring.

## Simulate a Local Release
After committing your changes and ensuring the working tree is clean, pin the reference to a commit and run the local test and build workflow. The label is only the name of the local artifact; this command does not create Git tags or publish images:

```bash
uv run --project . python -m scripts.release_local \
  --ref HEAD --release v0.1.0-rc.1
```


The script creates a temporary worktree, runs the test suite, builds the Docker image, and records the commit and image ID in ~/.cache/user-admin/releases. Repeating the same release for the same commit reuses the local image. Reusing the label for a different commit, or if the image has been changed or is missing, results in an error. To validate with the Firestore Emulator and authenticated smoke tests, first run the workflow in the previous section; the release simulation runs the default test suite.
