terraform {
  required_version = ">= 1.10"

  # Local state for now. To share it the way infra/ does, add a `cloud {}` block for HCP
  # Terraform (or a `backend "gcs" {}` bucket) once a Google Cloud project exists.

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}
