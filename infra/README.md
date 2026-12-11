# Terraform state

The initial Cloud Build bootstrap creates a private, versioned state bucket, configures the GCS backend, and imports the bucket into `infra/bootstrap` state before applying the root module. This avoids persisting bootstrap state in the repository or a local build workspace. ADC from the trigger's user-managed service account authorizes access; no backend credentials are committed.

Bootstrap, platform, service, and CI roots use separate prefixes in the same bucket, for example `user-admin/bootstrap`, `user-admin/platform/staging`, `user-admin/service/staging`, and `user-admin/ci/staging`. Do not create state per release tag. Commit each root module's `.terraform.lock.hcl`; keep state, binary plans, and `.terraform/` out of Git.

For local Terraform work, provide an ignored `backend.hcl` and a local `terraform.tfvars` with non-secret values, then initialize the desired root with `terraform init -backend-config=backend.hcl`. ADC authorizes GCS and provider access. Review `terraform plan` before applying local changes.
