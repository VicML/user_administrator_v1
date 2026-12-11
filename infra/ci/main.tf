locals {
  release_tag_regex         = var.environment == "staging" ? "^v[0-9]+\\.[0-9]+\\.[0-9]+-rc\\.[1-9][0-9]*$" : "^v[0-9]+\\.[0-9]+\\.[0-9]+$"
  image_registry_project_id = var.image_registry_project_id == "" ? var.project_id : var.image_registry_project_id
  release_build_config      = var.environment == "staging" ? "cloudbuild.yaml" : "cloudbuild-prod.yaml"
}

resource "google_cloudbuild_trigger" "release" {
  project         = var.project_id
  location        = var.region
  name            = "user-admin-${var.environment}-release"
  description     = "Test, publish by immutable tag, and deploy the API release by digest."
  filename        = local.release_build_config
  service_account = "projects/${var.project_id}/serviceAccounts/${var.pipeline_service_account}"

  repository_event_config {
    repository = var.cloud_build_repository

    push {
      tag = local.release_tag_regex
    }
  }

  substitutions = {
    _ENVIRONMENT                       = var.environment
    _IMAGE_PROJECT_ID                  = local.image_registry_project_id
    _LOCATION                          = var.region
    _REGION                            = var.region
    _STATE_BUCKET                      = var.state_bucket
    _STATE_PREFIX                      = "admin/service"
    _API_RUNTIME_SERVICE_ACCOUNT_EMAIL = var.api_runtime_service_account
    _JWT_SECRET_VERSION                = var.jwt_secret_version
    _JWT_ACTIVE_KID                    = var.jwt_active_kid
  }
}

resource "google_cloudbuild_trigger" "pull_request" {
  count = var.environment == "prod" ? 0 : 1

  project         = var.project_id
  location        = var.region
  name            = "user-admin-${var.environment}-pull-request"
  description     = "Run lint, tests, emulator smoke, and container build without deployment."
  filename        = "cloudbuild-pr.yaml"
  service_account = "projects/${var.project_id}/serviceAccounts/${var.pr_service_account}"

  repository_event_config {
    repository = var.cloud_build_repository

    pull_request {
      branch = "^main$"
    }
  }
}
