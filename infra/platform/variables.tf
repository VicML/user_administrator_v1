variable "project_id" {
  description = "Google Cloud project for the persistent application platform."
  type        = string
}

variable "region" {
  description = "Colocated region for Cloud Run, Firestore, and Artifact Registry."
  type        = string
  default     = "southamerica-west1"
}

variable "environment" {
  description = "Environment name used for resource labels."
  type        = string
  default     = "dev"

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be dev, staging, or prod."
  }
}

variable "terraform_state_bucket_name" {
  description = "GCS bucket created by the bootstrap stack."
  type        = string
}

variable "terraform_pipeline_service_account" {
  description = "Service account email created by the bootstrap stack."
  type        = string
}

variable "bootstrap_service_account_email" {
  description = "One-time bootstrap build identity; scoped act-as permissions are granted only to the API and build identities it must configure."
  type        = string
  default     = ""
}

variable "enable_point_in_time_recovery" {
  description = "Enable Firestore PITR; evaluate storage cost and recovery needs first."
  type        = bool
  default     = false
}

variable "api_service_account_id" {
  description = "Runtime identity account ID for Cloud Run."
  type        = string
  default     = "api-runtime"
}

variable "artifact_repository_id" {
  description = "Docker repository for immutable tagged API images."
  type        = string
  default     = "user-admin"
}

variable "image_registry_project_id" {
  description = "Project owning the shared immutable image repository; defaults to this project."
  type        = string
  default     = ""
}

variable "notification_channels" {
  description = "Existing Cloud Monitoring notification channel resource names for alert policies."
  type        = list(string)
  default     = []
}

variable "alert_5xx_threshold" {
  description = "5xx responses in a five-minute alignment period that trigger an incident."
  type        = number
  default     = 5

  validation {
    condition     = var.alert_5xx_threshold > 0
    error_message = "alert_5xx_threshold must be greater than zero."
  }
}

variable "alert_p95_latency_milliseconds" {
  description = "P95 Cloud Run request latency threshold in milliseconds."
  type        = number
  default     = 2000

  validation {
    condition     = var.alert_p95_latency_milliseconds > 0
    error_message = "alert_p95_latency_milliseconds must be greater than zero."
  }
}

variable "jwt_signing_secret_id" {
  description = "Secret Manager metadata ID for the JWT signing keyring."
  type        = string
  default     = "jwt-signing-keys"
}
