resource "google_cloud_run_v2_service" "api" {
  project              = var.project_id
  name                 = "user-admin-${var.environment}"
  location             = var.region
  ingress              = "INGRESS_TRAFFIC_ALL"
  invoker_iam_disabled = true
  deletion_protection  = true
  labels = {
    application = "user-admin"
    environment = var.environment
    managed_by  = "terraform"
  }

  template {
    service_account                  = var.api_runtime_service_account_email
    max_instance_request_concurrency = 80
    timeout                          = "60s"
    labels = {
      release = var.release_revision
    }

    scaling {
      min_instance_count = var.min_instance_count
      max_instance_count = var.max_instance_count
    }

    containers {
      image = var.image_digest

      ports {
        container_port = 8080
      }

      resources {
        limits = {
          cpu    = "1"
          memory = "512Mi"
        }
        cpu_idle = true
      }

      env {
        name  = "GOOGLE_CLOUD_PROJECT"
        value = var.project_id
      }

      env {
        name  = "JWT_ISSUER"
        value = var.jwt_issuer
      }

      env {
        name  = "JWT_AUDIENCE"
        value = var.jwt_audience
      }

      env {
        name  = "JWT_ACTIVE_KID"
        value = var.jwt_active_kid
      }

      env {
        name = "JWT_SIGNING_KEYS_JSON"
        value_source {
          secret_key_ref {
            secret  = var.jwt_signing_secret_id
            version = var.jwt_secret_version
          }
        }
      }

      env {
        name  = "APP_VERSION"
        value = var.release_revision
      }

      startup_probe {
        initial_delay_seconds = 0
        timeout_seconds       = 3
        period_seconds        = 5
        failure_threshold     = 12

        http_get {
          path = "/health"
          port = 8080
        }
      }

      liveness_probe {
        timeout_seconds   = 3
        period_seconds    = 60
        failure_threshold = 3

        http_get {
          path = "/health"
          port = 8080
        }
      }
    }
  }

  traffic {
    type    = "TRAFFIC_TARGET_ALLOCATION_TYPE_LATEST"
    percent = 100
  }
}
