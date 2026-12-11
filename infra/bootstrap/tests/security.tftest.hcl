mock_provider "google" {}

run "state_bucket_is_private_and_versioned" {
  command = plan

  variables {
    project_id        = "bootstrap-test"
    region            = "us-central1"
    state_bucket_name = "admin-tfstate-example-unique"
  }

  assert {
    condition     = google_storage_bucket.terraform_state.uniform_bucket_level_access
    error_message = "Terraform state bucket must use uniform bucket-level access."
  }

  assert {
    condition     = google_storage_bucket.terraform_state.public_access_prevention == "enforced"
    error_message = "Terraform state bucket must prevent public access."
  }

  assert {
    condition     = google_storage_bucket.terraform_state.versioning[0].enabled
    error_message = "Terraform state bucket must retain versions."
  }

  assert {
    condition     = google_service_account.terraform_pipeline.account_id == "terraform-pipeline-sa"
    error_message = "Bootstrap must create the dedicated pipeline identity."
  }
}
