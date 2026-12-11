# Terraform state

Bootstrap starts with a local backend because it creates the bucket that will become the remote backend. After the bucket exists, configure a credential-free GCS backend and migrate the protected local state:

```hcl
terraform {
  backend "gcs" {
    bucket = "BOOTSTRAP_BUCKET_NAME"
    prefix = "admin/bootstrap"
  }
}
```

From `infra/bootstrap`, first make a private copy of the local state outside the repository. Then run:

```bash
terraform init -migrate-state
terraform state list
terraform plan
```

Confirm that the state migrated to the GCS backend and that the plan proposes no changes before securely removing the local copy. ADC authorizes access; do not put credentials in the backend block.

Platform and service states use the same private bucket with separate prefixes, such as `admin/platform/dev` and `admin/service/dev`. Do not create a separate state per tag. Commit each root module's `.terraform.lock.hcl`; keep state, binary plans, and `.terraform/` out of Git.
