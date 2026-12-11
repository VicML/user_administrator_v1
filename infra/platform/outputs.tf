output "artifact_repository" {
  description = "Docker repository path for release image tags."
  value       = "${var.region}-docker.pkg.dev/${local.image_registry_project_id}/${var.artifact_repository_id}"
}

output "firestore_database" {
  description = "Firestore database ID used by the API."
  value       = google_firestore_database.users.name
}

output "api_runtime_service_account" {
  description = "Runtime service account email for Cloud Run."
  value       = google_service_account.api_runtime.email
}

output "ci_test_service_account" {
  description = "Restricted service account for pull request validation builds."
  value       = google_service_account.ci_test.email
}

output "jwt_signing_secret_id" {
  description = "Secret Manager resource name; the secret value is provisioned separately."
  value       = google_secret_manager_secret.jwt_signing_keys.secret_id
}
