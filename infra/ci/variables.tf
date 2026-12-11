variable "project_id" {
  description = "GCP project for this environment's build triggers."
  type        = string
}

variable "image_registry_project_id" {
  description = "Project hosting the shared immutable release image repository."
  type        = string
  default     = ""
}

variable "region" {
  description = "Region of the Cloud Build v2 repository connection."
  type        = string
  default     = "southamerica-west1"
}

variable "environment" {
  description = "Environment targeted by this trigger stack."
  type        = string

  validation {
    condition     = contains(["staging", "prod"], var.environment)
    error_message = "environment must be staging or prod."
  }
}

variable "cloud_build_repository" {
  description = "Qualified Cloud Build v2 repository resource name."
  type        = string
}

variable "pipeline_service_account" {
  description = "Privileged release deploy identity created by bootstrap."
  type        = string
}

variable "pr_service_account" {
  description = "Restricted identity with no deploy, state, or secret permissions."
  type        = string
}

variable "state_bucket" {
  description = "Private state bucket created by bootstrap."
  type        = string
}

variable "api_runtime_service_account" {
  description = "Cloud Run API runtime identity."
  type        = string
}

variable "jwt_secret_version" {
  description = "Numeric JWT keyring version selected for this environment."
  type        = string

  validation {
    condition     = can(regex("^[1-9][0-9]*$", var.jwt_secret_version))
    error_message = "jwt_secret_version must be a positive numeric version."
  }
}

variable "jwt_active_kid" {
  description = "Key ID used to sign access tokens in this environment."
  type        = string
}
