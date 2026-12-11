mock_provider "google" {}

run "cloud_run_uses_jwt_auth_and_pinned_artifacts" {
  command = plan

  variables {
    project_id                        = "app-service-test"
    region                            = "southamerica-west1"
    image_digest                      = "southamerica-west1-docker.pkg.dev/app-service-test/user-admin/api@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    release_revision                  = "0123456789abcdef0123456789abcdef01234567"
    api_runtime_service_account_email = "api-runtime@app-service-test.iam.gserviceaccount.com"
    jwt_signing_secret_id             = "jwt-signing-keys"
    jwt_secret_version                = "7"
    jwt_active_kid                    = "2026-12"
  }

  assert {
    condition     = google_cloud_run_v2_service.api.invoker_iam_disabled
    error_message = "Cloud Run must forward requests to FastAPI for application JWT validation."
  }

  assert {
    condition     = google_cloud_run_v2_service.api.template[0].containers[0].image == "southamerica-west1-docker.pkg.dev/app-service-test/user-admin/api@sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    error_message = "Cloud Run must deploy an immutable image digest."
  }

  assert {
    condition     = one([for env in google_cloud_run_v2_service.api.template[0].containers[0].env : env if env.name == "JWT_SIGNING_KEYS_JSON"]).value_source[0].secret_key_ref[0].version == "7"
    error_message = "JWT signing key references must use a numeric secret version."
  }

  assert {
    condition     = google_cloud_run_v2_service.api.template[0].service_account == "api-runtime@app-service-test.iam.gserviceaccount.com"
    error_message = "Cloud Run must use the dedicated runtime identity."
  }

  assert {
    condition     = google_cloud_run_v2_service.api.template[0].max_instance_request_concurrency <= 80
    error_message = "Cloud Run concurrency must remain bounded."
  }
}

run "rejects_mutable_image_and_secret_latest" {
  command = plan

  variables {
    project_id                        = "app-service-test"
    region                            = "southamerica-west1"
    image_digest                      = "southamerica-west1-docker.pkg.dev/app-service-test/user-admin/api:latest"
    release_revision                  = "0123456789abcdef0123456789abcdef01234567"
    api_runtime_service_account_email = "api-runtime@app-service-test.iam.gserviceaccount.com"
    jwt_signing_secret_id             = "jwt-signing-keys"
    jwt_secret_version                = "latest"
    jwt_active_kid                    = "2026-12"
  }

  expect_failures = [
    var.image_digest,
    var.jwt_secret_version,
  ]
}
