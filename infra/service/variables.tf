variable "project_id" {
  description = "Google Cloud project containing the persistent platform."
  type        = string
}

variable "region" {
  description = "Cloud Run region; keep aligned with Firestore and Artifact Registry."
  type        = string
  default     = "southamerica-west1"
}

variable "environment" {
  description = "Environment name used for service name and labels."
  type        = string
  default     = "dev"

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be dev, staging, or prod."
  }
}

variable "image_digest" {
  description = "Full Artifact Registry image reference pinned by sha256 digest."
  type        = string

  validation {
    condition     = can(regex("^.+@sha256:[0-9a-f]{64}$", var.image_digest))
    error_message = "image_digest must be an image reference pinned by a SHA-256 digest."
  }
}

variable "release_revision" {
  description = "Full Git commit hash recorded on the service revision and in logs."
  type        = string

  validation {
    condition     = can(regex("^(?:[0-9a-f]{40}|[0-9a-f]{64})$", var.release_revision))
    error_message = "release_revision must be a full Git commit hash."
  }
}

variable "api_runtime_service_account_email" {
  description = "Runtime service account created by the platform stack."
  type        = string
}

variable "jwt_signing_secret_id" {
  description = "Secret Manager ID created by the platform stack."
  type        = string
  default     = "jwt-signing-keys"
}

variable "jwt_secret_version" {
  description = "Numeric Secret Manager version; never use latest for an audited release."
  type        = string

  validation {
    condition     = can(regex("^[1-9][0-9]*$", var.jwt_secret_version))
    error_message = "jwt_secret_version must be a positive numeric version."
  }
}

variable "jwt_active_kid" {
  description = "Key ID selected to sign new application access tokens."
  type        = string
}

variable "jwt_issuer" {
  description = "JWT issuer claim expected by the API."
  type        = string
  default     = "user-administrator"
}

variable "jwt_audience" {
  description = "JWT audience claim expected by the API."
  type        = string
  default     = "user-administrator"
}

variable "min_instance_count" {
  description = "Minimum warm instances; zero avoids idle instance charges."
  type        = number
  default     = 0
}

variable "max_instance_count" {
  description = "Maximum service instances to cap resource usage."
  type        = number
  default     = 3

  validation {
    condition     = var.max_instance_count >= var.min_instance_count && var.max_instance_count >= 1
    error_message = "max_instance_count must be at least 1 and not below min_instance_count."
  }
}
