locals {
  image_registry_project_id = var.image_registry_project_id == "" ? var.project_id : var.image_registry_project_id
  external_image_registry   = local.image_registry_project_id != var.project_id
  required_services = toset([
    "artifactregistry.googleapis.com",
    "cloudbuild.googleapis.com",
    "firestore.googleapis.com",
    "iam.googleapis.com",
    "logging.googleapis.com",
    "monitoring.googleapis.com",
    "run.googleapis.com",
    "secretmanager.googleapis.com",
  ])
  common_labels = {
    application = "user-admin"
    environment = var.environment
    managed_by  = "terraform"
  }
}

data "google_project" "current" {
  project_id = var.project_id
}

resource "google_project_service" "required" {
  for_each = local.required_services

  project                    = var.project_id
  service                    = each.value
  disable_on_destroy         = false
  disable_dependent_services = false
}

resource "google_artifact_registry_repository" "api" {
  count         = local.external_image_registry ? 0 : 1
  project       = var.project_id
  location      = var.region
  repository_id = var.artifact_repository_id
  description   = "Immutable release images for the User Administration API."
  format        = "DOCKER"
  labels        = local.common_labels

  docker_config {
    immutable_tags = true
  }

  cleanup_policy_dry_run = false
  cleanup_policies {
    id     = "delete-untagged-after-30-days"
    action = "DELETE"
    condition {
      tag_state  = "UNTAGGED"
      older_than = "30d"
    }
  }

  deletion_policy = "PREVENT"
  depends_on      = [google_project_service.required]
}

resource "google_firestore_database" "users" {
  project                           = var.project_id
  name                              = "(default)"
  location_id                       = var.region
  type                              = "FIRESTORE_NATIVE"
  delete_protection_state           = "DELETE_PROTECTION_ENABLED"
  point_in_time_recovery_enablement = var.enable_point_in_time_recovery ? "POINT_IN_TIME_RECOVERY_ENABLED" : "POINT_IN_TIME_RECOVERY_DISABLED"
  deletion_policy                   = "ABANDON"

  depends_on = [google_project_service.required]
}

resource "google_firestore_index" "users_created_at_id" {
  project     = var.project_id
  database    = google_firestore_database.users.name
  collection  = "users"
  query_scope = "COLLECTION"

  fields {
    field_path = "created_at"
    order      = "ASCENDING"
  }

  fields {
    field_path = "id"
    order      = "ASCENDING"
  }
}

resource "google_service_account" "api_runtime" {
  project      = var.project_id
  account_id   = var.api_service_account_id
  display_name = "API Cloud Run runtime"
  description  = "Least-privilege identity for the user administration API."

  depends_on = [google_project_service.required]
}

resource "google_service_account" "ci_test" {
  project      = var.project_id
  account_id   = "ci-test"
  display_name = "Untrusted pull request test runner"
  description  = "Restricted identity for validation builds; no deploy or secret access."

  depends_on = [google_project_service.required]
}

resource "google_service_account_iam_member" "bootstrap_act_as_runtime" {
  count = var.bootstrap_service_account_email == "" ? 0 : 1

  service_account_id = google_service_account.api_runtime.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${var.bootstrap_service_account_email}"
}

resource "google_service_account_iam_member" "bootstrap_act_as_pipeline" {
  count = var.bootstrap_service_account_email == "" ? 0 : 1

  service_account_id = "projects/${var.project_id}/serviceAccounts/${var.terraform_pipeline_service_account}"
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${var.bootstrap_service_account_email}"
}

resource "google_service_account_iam_member" "bootstrap_act_as_ci_test" {
  count = var.bootstrap_service_account_email == "" ? 0 : 1

  service_account_id = google_service_account.ci_test.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${var.bootstrap_service_account_email}"
}

resource "google_project_iam_custom_role" "cloud_run_deployer" {
  project     = var.project_id
  role_id     = "userAdminCloudRunDeployer"
  title       = "Cloud Run service deployer"
  description = "Manage Cloud Run service revisions for the release pipeline."
  stage       = "GA"
  permissions = [
    "run.locations.get",
    "run.locations.list",
    "run.operations.get",
    "run.operations.list",
    "run.revisions.get",
    "run.revisions.list",
    "run.services.create",
    "run.services.get",
    "run.services.list",
    "run.services.update",
    "run.services.setIamPolicy",
  ]
}

resource "google_project_iam_member" "pipeline_cloud_run_deployer" {
  project = var.project_id
  role    = google_project_iam_custom_role.cloud_run_deployer.name
  member  = "serviceAccount:${var.terraform_pipeline_service_account}"
}

resource "google_service_account_iam_member" "pipeline_act_as_runtime" {
  service_account_id = google_service_account.api_runtime.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${var.terraform_pipeline_service_account}"
}

resource "google_project_iam_member" "pipeline_log_writer" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${var.terraform_pipeline_service_account}"
}

resource "google_project_iam_member" "ci_test_log_writer" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${google_service_account.ci_test.email}"
}

resource "google_project_iam_member" "api_firestore_user" {
  project = var.project_id
  role    = "roles/datastore.user"
  member  = "serviceAccount:${google_service_account.api_runtime.email}"
}

resource "google_secret_manager_secret" "jwt_signing_keys" {
  project   = var.project_id
  secret_id = var.jwt_signing_secret_id
  labels    = local.common_labels

  replication {
    auto {}
  }

  deletion_protection = true
  deletion_policy     = "PREVENT"
  depends_on          = [google_project_service.required]
}

resource "google_secret_manager_secret_iam_member" "api_jwt_accessor" {
  project   = var.project_id
  secret_id = google_secret_manager_secret.jwt_signing_keys.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.api_runtime.email}"
}

resource "google_artifact_registry_repository_iam_member" "pipeline_writer" {
  count      = local.external_image_registry ? 0 : 1
  project    = var.project_id
  location   = google_artifact_registry_repository.api[0].location
  repository = google_artifact_registry_repository.api[0].name
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${var.terraform_pipeline_service_account}"
}

resource "google_artifact_registry_repository_iam_member" "external_pipeline_writer" {
  count = local.external_image_registry ? 1 : 0

  project    = local.image_registry_project_id
  location   = var.region
  repository = var.artifact_repository_id
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${var.terraform_pipeline_service_account}"
}

resource "google_artifact_registry_repository_iam_member" "cloud_run_image_reader" {
  count = local.external_image_registry ? 1 : 0

  project    = local.image_registry_project_id
  location   = var.region
  repository = var.artifact_repository_id
  role       = "roles/artifactregistry.reader"
  member     = "serviceAccount:service-${data.google_project.current.number}@serverless-robot-prod.iam.gserviceaccount.com"
}

resource "google_storage_bucket_iam_member" "pipeline_state_access" {
  bucket = var.terraform_state_bucket_name
  role   = "roles/storage.objectAdmin"
  member = "serviceAccount:${var.terraform_pipeline_service_account}"
}
