output "terraform_state_bucket" {
  description = "Bucket to configure as the GCS backend in subsequent Terraform stacks."
  value       = google_storage_bucket.terraform_state.name
}

output "terraform_pipeline_service_account" {
  description = "Service account email for subsequent least-privilege IAM bindings."
  value       = google_service_account.terraform_pipeline.email
}
