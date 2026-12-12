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

To create a staging test client, authenticate ADC as an authorized operator, select the staging project, and run the same provisioner against that project's Firestore database:

```bash
gcloud auth application-default login
export GOOGLE_CLOUD_PROJECT='STAGING_PROJECT_ID'
uv run --project . python -m scripts.provision_oauth_client \
  --client-id staging-smoke-$(date +%Y%m%d) \
  --scope users:read
```

The operator needs Firestore access to create documents in `oauth_clients`. Capture the one-time `client_secret` output in a secure password manager or the test client's Secret Manager; do not paste it into tickets, Cloud Build substitutions/logs, or Git. Give test clients only the scopes they need. The script creates Firestore data directly; there is no public API endpoint for creating OAuth clients. Use a new client ID to rotate a lost test secret, then deactivate/remove the old client through the controlled operator workflow.

### Rotate the JWT Signing Key

Store a JSON object containing the accepted keys in Secret Manager. When rotating the key, add the new key without removing the old one, then update `JWT_ACTIVE_KID` so newly issued tokens are signed with it:

```json
{"2026-01":"OLD_KEY_AT_LEAST_32_BYTES","2026-02":"NEW_KEY_AT_LEAST_32_BYTES"}
```

Configure JWT_SIGNING_KEYS_JSON as a reference to the secret and set JWT_ACTIVE_KID=2026-02. After waiting longer than the maximum token lifetime, publish a new secret version that removes 2026-01. Do not store this JSON in Git or in the image.

### Token endpoint rate limit

The application applies a fixed-window quota of 10 successful token requests per OAuth client per 60 seconds by default. In Cloud Run, counters are updated transactionally in the shared Firestore collection `oauth_token_rate_limits`, so the quota is shared across service instances. Exceeded requests receive `429 Too Many Requests` with a `Retry-After` header. Local development without a GCP project uses an in-memory limiter and is therefore limited to one process.

Configure the defaults with `TOKEN_RATE_LIMIT_MAX_REQUESTS` and `TOKEN_RATE_LIMIT_WINDOW_SECONDS`. This quota is keyed by the authenticated `client_id`; invalid client credentials are rejected before consuming it. Firestore adds a transaction to each successfully authenticated token request. This application-level quota protects issuance per known client; it is not an IP-based denial-of-service or credential-guessing control.

## Initial GCP Bootstrap and Deployment

The one-time manual bootstrap trigger runs static/unit and Firestore emulator checks in parallel, creates a private versioned Terraform state bucket, adopts it into the bootstrap Terraform state, provisions the platform and a JWT signing key in Secret Manager, builds and deploys the initial staging release to Cloud Run, and creates the staging release and pull request triggers. A GCP project and the GitHub authorization are prerequisites: Cloud Build cannot create the project or its own initial trigger from a build that does not yet exist.

### End-to-end setup

Run these steps from a trusted workstation with permission to create projects, link billing, and grant project IAM. The scripts are in this repository so the setup is reviewable and repeatable. They prompt before granting the bootstrap identity broad, temporary permissions. Do not put credentials or secret values in Git.

1. Install Google Cloud CLI, authenticate, and select a billing account you are allowed to use:

   ```bash
   gcloud auth login
   gcloud billing accounts list
   ```

2. Create a new project and link billing. Choose a globally unique project ID and use the billing account ID from the previous command:

   ```bash
   export GCP_PROJECT_ID='YOUR_UNIQUE_PROJECT_ID'
   export BILLING_ACCOUNT_ID='YOUR_BILLING_ACCOUNT_ID'
   gcloud projects create "$GCP_PROJECT_ID" --name='User Administration API'
   gcloud billing projects link "$GCP_PROJECT_ID" --billing-account="$BILLING_ACCOUNT_ID"
   ```

   If using an existing project, omit project creation and confirm billing is enabled with `gcloud billing projects describe "$GCP_PROJECT_ID"`.

3. Prepare APIs, the bootstrap service account, and its one-time IAM grants:

   ```bash
   export BOOTSTRAP_SERVICE_ACCOUNT='bootstrap-deployer'
   ./scripts/prepare_gcp_project.sh
   ```

   The script is idempotent for the API enablement, service account, and IAM bindings. The bootstrap identity receives project-level permissions to provision the initial platform. Remove these broad grants after bootstrap; the permanent deployment identities are narrower and are created by Terraform.

4. Create and authorize the Cloud Build GitHub connection. This is the user-interactive OAuth step; the CLI prints a URL to open in a browser. Authorize the Cloud Build GitHub App and install it only for the intended private repository:

   ```bash
   export BUILD_REGION='YOUR_CLOUD_BUILD_REGION'
   export GITHUB_CONNECTION='YOUR_CONNECTION_NAME'
   gcloud builds connections create github "$GITHUB_CONNECTION" \
     --project="$GCP_PROJECT_ID" --region="$BUILD_REGION"
   gcloud builds connections describe "$GITHUB_CONNECTION" \
     --project="$GCP_PROJECT_ID" --region="$BUILD_REGION"
   ```

   Complete both browser prompts shown by Cloud Build. Re-run `describe` and continue only when the installation state is `COMPLETE`. The GitHub OAuth token is managed by Cloud Build/Secret Manager; do not copy it into a local file or Terraform variable.

5. Register the private repository with the completed connection. The repository resource must use the same project and region as the connection and trigger:

   ```bash
   export GITHUB_REPOSITORY='YOUR_GITHUB_OWNER/YOUR_PRIVATE_REPOSITORY'
   export BUILD_REPOSITORY_NAME='user-administrator-api'
   gcloud builds repositories create "$BUILD_REPOSITORY_NAME" \
     --project="$GCP_PROJECT_ID" --region="$BUILD_REGION" \
     --connection="$GITHUB_CONNECTION" \
     --remote-uri="https://github.com/$GITHUB_REPOSITORY.git"
   gcloud builds repositories describe "$BUILD_REPOSITORY_NAME" \
     --project="$GCP_PROJECT_ID" --region="$BUILD_REGION" \
     --connection="$GITHUB_CONNECTION"
   ```

6. Protect `main`, review `cloudbuild-bootstrap.yaml`, then commit and push the bootstrap config and scripts. Create the manual, approval-gated trigger from the repository root:

   ```bash
   ./scripts/init_bootstrap_trigger.sh
   ```

   It prompts separately for the project ID, region, Cloud Build connection name, Cloud Build repository name, bootstrap service account email, and globally unique state bucket name. It constructs the full Cloud Build v2 repository resource, then reads the trigger back and verifies repository, branch, build config, service account, substitutions, and approval setting. Re-running it leaves a matching trigger unchanged and rejects a mismatch. It does not run the trigger or apply Terraform.

7. Start the bootstrap build and approve it in Cloud Build when prompted:

   ```bash
   gcloud builds triggers run infrastructure-bootstrap \
     --project="$GCP_PROJECT_ID" --region="$BUILD_REGION" --branch=main
   ```

   The build creates the private, versioned state bucket if needed and uses Terraform remote state from the start. It runs tests, applies bootstrap and platform infrastructure, prepares the JWT signing key in Secret Manager, builds the image, deploys the current commit to staging, and creates the staging release and pull request triggers. The build output includes the Cloud Run URL. Later release tags run through the automated release trigger.

8. After a successful bootstrap, remove the temporary bootstrap access. Authenticate `gcloud` and Terraform ADC, then run the cleanup script from the repository root:

   ```bash
   gcloud auth login
   gcloud auth application-default login
   export GCP_PROJECT_ID='YOUR_PROJECT_ID'
   export BUILD_REGION='YOUR_CLOUD_BUILD_REGION'
   export STATE_BUCKET='YOUR_TERRAFORM_STATE_BUCKET'
   export BOOTSTRAP_SERVICE_ACCOUNT='bootstrap-deployer@YOUR_PROJECT_ID.iam.gserviceaccount.com'
   ./scripts/cleanup_bootstrap.sh
   ```

   The script verifies the bootstrap trigger, plans the platform stack with `bootstrap_service_account_email` empty, and refuses any Terraform plan that changes resources beyond the three bootstrap impersonation bindings. Review and confirm the plan; it then applies it, deletes only the `infrastructure-bootstrap` trigger, and removes the bootstrap service account's temporary project-level roles. It leaves the service account, staging release/PR triggers, and application resources intact. The cleanup is safe to rerun if interrupted. The human identity needs permission to update the platform IAM bindings, delete the manual trigger, and remove project-level IAM grants.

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
