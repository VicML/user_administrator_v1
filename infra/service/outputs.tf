output "service_url" {
  description = "HTTPS URL of the public Cloud Run entry point; API routes still validate application JWTs."
  value       = google_cloud_run_v2_service.api.uri
}

output "service_name" {
  description = "Cloud Run service name."
  value       = google_cloud_run_v2_service.api.name
}

output "deployed_image_digest" {
  description = "Immutable container image reference assigned to this release."
  value       = google_cloud_run_v2_service.api.template[0].containers[0].image
}
