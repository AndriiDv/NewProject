variable "project_id" {
  description = "Google Cloud project id to deploy into"
  type        = string
}

variable "project_name" {
  description = "Name prefix for all resources (the same role as PROJECT_NAME on AWS)"
  type        = string
  default     = "spry"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,20}$", var.project_name))
    error_message = "project_name must be 3-21 lowercase letters, digits or hyphens, starting with a letter."
  }
}

variable "region" {
  description = "Region for Cloud Run, Cloud SQL and Artifact Registry (Warsaw is closest to Lviv)"
  type        = string
  default     = "europe-central2"
}

variable "image_tag" {
  description = "Tag of the backend image in Artifact Registry (built from backend/Dockerfile.cloudrun)"
  type        = string
  default     = "latest"
}

variable "db_tier" {
  description = "Cloud SQL machine tier (db-f1-micro: shared core, 0.6 GB RAM, the cheapest)"
  type        = string
  default     = "db-f1-micro"
}

variable "db_disk_size_gb" {
  description = "Cloud SQL SSD size in GB"
  type        = number
  default     = 10
}

variable "db_name" {
  description = "PostgreSQL database name"
  type        = string
  default     = "meetings"
}

variable "db_user" {
  description = "PostgreSQL user the app connects as"
  type        = string
  default     = "meetings"
}

variable "deletion_protection" {
  description = "Protect the Cloud SQL instance from terraform destroy (set false only to tear down)"
  type        = bool
  default     = true
}

variable "max_instances" {
  description = "Upper bound of Cloud Run instances; also caps connections to the small database"
  type        = number
  default     = 2
}

variable "cors_origins" {
  description = "Frontend origins allowed to call the API (comma-separated in the app)"
  type        = list(string)
  default     = ["http://localhost:5173", "http://localhost:3000"]
}

# Auth stays on AWS Cognito (see docs/adr/0008). These ids are public, not secrets.
variable "cognito_user_pool_id" {
  description = "Cognito user pool id whose ID tokens the API accepts"
  type        = string
  default     = ""
}

variable "cognito_client_id" {
  description = "Cognito app client id whose ID tokens the API accepts"
  type        = string
  default     = ""
}
