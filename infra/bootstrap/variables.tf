variable "project_id" {
  description = "Existing Google Cloud project that will own the bootstrap resources."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", var.project_id))
    error_message = "project_id must be a valid 6-30 character Google Cloud project ID."
  }
}

variable "region" {
  description = "Region for Terraform state storage."
  type        = string
  default     = "us-central1"
}

variable "state_bucket_name" {
  description = "Globally unique name for the private Terraform state bucket."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$", var.state_bucket_name))
    error_message = "state_bucket_name must be 3-63 lowercase letters, digits, or hyphens."
  }
}

variable "terraform_pipeline_account_id" {
  description = "Account ID of the dedicated CI identity; permissions are granted in later stacks."
  type        = string
  default     = "terraform-pipeline-sa"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", var.terraform_pipeline_account_id))
    error_message = "terraform_pipeline_account_id must be a valid 6-30 character service account ID."
  }
}

variable "labels" {
  description = "Labels applied to bootstrap resources."
  type        = map(string)
  default = {
    application = "user-admin"
    managed_by  = "terraform"
  }
}
