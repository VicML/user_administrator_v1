resource "google_project_service" "required" {
  for_each = toset([
    "iam.googleapis.com",
    "storage.googleapis.com",
  ])

  project                    = var.project_id
  service                    = each.value
  disable_on_destroy         = false
  disable_dependent_services = false
}

resource "google_storage_bucket" "terraform_state" {
  project                     = var.project_id
  name                        = var.state_bucket_name
  location                    = var.region
  storage_class               = "STANDARD"
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = false
  labels                      = var.labels

  versioning {
    enabled = true
  }

  lifecycle_rule {
    action {
      type = "Delete"
    }

    condition {
      num_newer_versions = 50
    }
  }

  lifecycle {
    prevent_destroy = true
  }

  depends_on = [google_project_service.required]
}

resource "google_service_account" "terraform_pipeline" {
  project      = var.project_id
  account_id   = var.terraform_pipeline_account_id
  display_name = "Terraform deployment pipeline"
  description  = "Identity for the app infrastructure CI pipeline."

  depends_on = [google_project_service.required]

  lifecycle {
    prevent_destroy = true
  }
}
