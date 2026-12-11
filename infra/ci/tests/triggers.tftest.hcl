mock_provider "google" {}

run "staging_triggers_use_rc_policy_and_correct_configs" {
  command = plan

  variables {
    project_id                  = "trigger-test"
    region                      = "southamerica-west1"
    environment                 = "staging"
    image_registry_project_id   = "images"
    cloud_build_repository      = "projects/trigger-test/locations/southamerica-west1/connections/gh/repositories/user-admin"
    pipeline_service_account    = "terraform-pipeline-sa@trigger-test.iam.gserviceaccount.com"
    pr_service_account          = "ci-test@trigger-test.iam.gserviceaccount.com"
    state_bucket                = "trigger-state"
    api_runtime_service_account = "api-runtime@trigger-test.iam.gserviceaccount.com"
    jwt_secret_version          = "1"
    jwt_active_kid              = "release-key"
  }

  assert {
    condition     = google_cloudbuild_trigger.release.filename == "cloudbuild.yaml"
    error_message = "Release trigger must point to the root cloudbuild.yaml."
  }

  assert {
    condition     = google_cloudbuild_trigger.release.substitutions["_IMAGE_PROJECT_ID"] == "images"
    error_message = "Staging must publish the shared canonical image to the configured registry project."
  }

  assert {
    condition     = google_cloudbuild_trigger.release.repository_event_config[0].push[0].tag == "^v[0-9]+\\.[0-9]+\\.[0-9]+-rc\\.[1-9][0-9]*$"
    error_message = "Staging must trigger only from release candidate tags."
  }

  assert {
    condition     = google_cloudbuild_trigger.release.substitutions["_ENVIRONMENT"] == "staging"
    error_message = "Release candidate builds must target staging."
  }

  assert {
    condition     = google_cloudbuild_trigger.pull_request[0].filename == "cloudbuild-pr.yaml"
    error_message = "Pull request trigger must use the non-deploying validation config."
  }

  assert {
    condition     = google_cloudbuild_trigger.pull_request[0].service_account == "projects/trigger-test/serviceAccounts/ci-test@trigger-test.iam.gserviceaccount.com"
    error_message = "Untrusted pull requests must use the restricted test identity."
  }

  assert {
    condition     = google_cloudbuild_trigger.pull_request[0].repository_event_config[0].pull_request[0].comment_control == null
    error_message = "Leave the optional comment control unset to match Cloud Build's canonical trigger state."
  }
}

run "production_trigger_only_accepts_stable_tags" {
  command = plan

  variables {
    project_id                  = "trigger-test"
    region                      = "southamerica-west1"
    environment                 = "prod"
    image_registry_project_id   = "images"
    cloud_build_repository      = "projects/trigger-test/locations/southamerica-west1/connections/gh/repositories/user-admin"
    pipeline_service_account    = "terraform-pipeline-sa@trigger-test.iam.gserviceaccount.com"
    pr_service_account          = "ci-test@trigger-test.iam.gserviceaccount.com"
    state_bucket                = "trigger-state"
    api_runtime_service_account = "api-runtime@trigger-test.iam.gserviceaccount.com"
    jwt_secret_version          = "1"
    jwt_active_kid              = "release-key"
  }

  assert {
    condition     = google_cloudbuild_trigger.release.repository_event_config[0].push[0].tag == "^v[0-9]+\\.[0-9]+\\.[0-9]+$"
    error_message = "Production must trigger only from stable semantic version tags."
  }

  assert {
    condition     = google_cloudbuild_trigger.release.filename == "cloudbuild-prod.yaml"
    error_message = "Production must promote the existing staging image without rebuilding it."
  }

  assert {
    condition     = google_cloudbuild_trigger.release.substitutions["_IMAGE_PROJECT_ID"] == "images"
    error_message = "Production must read and promote from the shared staging image registry."
  }

  assert {
    condition     = length(google_cloudbuild_trigger.pull_request) == 0
    error_message = "Production projects must not run pull request builds."
  }
}
