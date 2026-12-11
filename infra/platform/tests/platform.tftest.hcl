mock_provider "google" {
  mock_data "google_project" {
    defaults = {
      number = "987654321"
    }
  }
}

run "persistent_platform_has_least_privilege_and_immutable_artifacts" {
  command = plan

  variables {
    project_id                         = "platform-test"
    region                             = "southamerica-west1"
    terraform_state_bucket_name        = "state-test"
    terraform_pipeline_service_account = "terraform-pipeline-sa@platform-test.iam.gserviceaccount.com"
  }

  assert {
    condition     = google_firestore_database.users.location_id == "southamerica-west1"
    error_message = "Firestore must be colocated in the configured region."
  }

  assert {
    condition     = google_firestore_database.users.delete_protection_state == "DELETE_PROTECTION_ENABLED"
    error_message = "Firestore deletion protection must be enabled."
  }

  assert {
    condition     = google_firestore_index.users_created_at_id.fields[0].field_path == "created_at" && google_firestore_index.users_created_at_id.fields[1].field_path == "id"
    error_message = "Firestore index must match the API pagination order."
  }

  assert {
    condition     = google_artifact_registry_repository.api[0].docker_config[0].immutable_tags
    error_message = "Release image tags must not be movable or deletable."
  }

  assert {
    condition     = google_secret_manager_secret.jwt_signing_keys.secret_id == "jwt-signing-keys"
    error_message = "Terraform should create secret metadata without secret versions."
  }

  assert {
    condition     = google_project_iam_member.api_firestore_user.role == "roles/datastore.user"
    error_message = "The API identity needs the Firestore data role."
  }

  assert {
    condition     = contains(google_project_iam_custom_role.cloud_run_deployer.permissions, "run.services.update")
    error_message = "The release pipeline needs a narrow Cloud Run deploy role."
  }

  assert {
    condition     = contains(google_project_iam_custom_role.cloud_run_deployer.permissions, "run.services.setIamPolicy")
    error_message = "The release pipeline needs this permission to deploy Cloud Run with application JWT authentication instead of IAM invoker checks."
  }

  assert {
    condition     = google_service_account_iam_member.pipeline_act_as_runtime.role == "roles/iam.serviceAccountUser"
    error_message = "Only the release pipeline should attach the runtime service account."
  }

  assert {
    condition     = google_project_iam_member.ci_test_log_writer.role == "roles/logging.logWriter"
    error_message = "The PR test identity should only receive build log permissions."
  }

  assert {
    condition     = google_secret_manager_secret_iam_member.api_jwt_accessor.role == "roles/secretmanager.secretAccessor"
    error_message = "Only the API identity should read the JWT signing secret."
  }

  assert {
    condition     = google_artifact_registry_repository_iam_member.pipeline_writer[0].role == "roles/artifactregistry.writer"
    error_message = "The pipeline should write only to the API image repository."
  }

  assert {
    condition     = length(google_artifact_registry_repository_iam_member.external_pipeline_writer) == 0 && length(google_artifact_registry_repository_iam_member.cloud_run_image_reader) == 0
    error_message = "A same-project registry needs no cross-project IAM bindings."
  }

  assert {
    condition     = google_storage_bucket_iam_member.pipeline_state_access.role == "roles/storage.objectAdmin"
    error_message = "The pipeline needs state object access scoped to the state bucket."
  }

  assert {
    condition     = strcontains(file("${path.module}/../../firestore/firestore.rules"), "allow read, write: if false;")
    error_message = "Firestore rules source must deny direct client access."
  }
}

run "production_consumes_shared_immutable_registry" {
  command = plan

  variables {
    project_id                         = "prod-test"
    region                             = "southamerica-west1"
    terraform_state_bucket_name        = "prod-state-test"
    terraform_pipeline_service_account = "terraform-pipeline-sa@prod-test.iam.gserviceaccount.com"
    image_registry_project_id          = "image-host"
  }

  assert {
    condition     = length(google_artifact_registry_repository.api) == 0
    error_message = "Production must not create a second Artifact Registry repository."
  }

  assert {
    condition     = length(google_artifact_registry_repository_iam_member.pipeline_writer) == 0
    error_message = "Production pipeline must not receive writer on an unused local repository."
  }

  assert {
    condition     = google_artifact_registry_repository_iam_member.external_pipeline_writer[0].role == "roles/artifactregistry.writer"
    error_message = "Production pipeline must write immutable promotion tags to the shared image repository."
  }

  assert {
    condition     = google_artifact_registry_repository_iam_member.cloud_run_image_reader[0].role == "roles/artifactregistry.reader"
    error_message = "Cloud Run service agent must read the shared image repository across projects."
  }
}

run "monitoring_alerts_and_dashboard_are_scoped_to_the_cloud_run_service" {
  command = plan

  variables {
    project_id                         = "monitoring-test"
    region                             = "southamerica-west1"
    environment                        = "staging"
    terraform_state_bucket_name        = "monitoring-state-test"
    terraform_pipeline_service_account = "terraform-pipeline-sa@monitoring-test.iam.gserviceaccount.com"
    notification_channels              = ["projects/monitoring-test/notificationChannels/12345"]
  }

  assert {
    condition     = google_monitoring_alert_policy.api_5xx.enabled && google_monitoring_alert_policy.api_5xx.conditions[0].condition_threshold[0].threshold_value == 5
    error_message = "The API must alert when 5xx responses exceed the configured threshold in the alignment period."
  }

  assert {
    condition     = contains(google_monitoring_alert_policy.api_5xx.notification_channels, "projects/monitoring-test/notificationChannels/12345")
    error_message = "Configured notification channels must receive API error incidents."
  }

  assert {
    condition     = strcontains(google_monitoring_alert_policy.api_5xx.conditions[0].condition_threshold[0].filter, "user-admin-staging") && strcontains(google_monitoring_alert_policy.api_5xx.conditions[0].condition_threshold[0].filter, "response_code_class = \"5xx\"")
    error_message = "The 5xx alert must filter only this environment's Cloud Run service."
  }

  assert {
    condition     = google_monitoring_alert_policy.api_p95_latency.conditions[0].condition_threshold[0].threshold_value == 2000
    error_message = "The API latency alert must use the configurable p95 threshold in milliseconds."
  }

  assert {
    condition     = strcontains(google_monitoring_alert_policy.api_p95_latency.conditions[0].condition_threshold[0].filter, "run.googleapis.com/request_latencies")
    error_message = "Latency monitoring must use Cloud Run request latency metrics."
  }

  assert {
    condition     = jsondecode(google_monitoring_dashboard.api.dashboard_json).displayName == "User Administration API staging"
    error_message = "The environment-specific Cloud Monitoring dashboard must be versioned in Terraform."
  }

  assert {
    condition     = strcontains(google_monitoring_dashboard.api.dashboard_json, "run.googleapis.com/request_count") && strcontains(google_monitoring_dashboard.api.dashboard_json, "run.googleapis.com/request_latencies")
    error_message = "The dashboard must visualize the built-in Cloud Run request and latency metrics."
  }

  assert {
    condition     = jsondecode(google_monitoring_dashboard.api.dashboard_json).gridLayout.columns == "2"
    error_message = "Dashboard grid columns must use the JSON string representation returned by Cloud Monitoring."
  }
}
