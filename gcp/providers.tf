# Credentials come from Application Default Credentials (`gcloud auth application-default login`
# locally, Workload Identity Federation in CI). No service-account JSON keys anywhere.
provider "google" {
  project = var.project_id
  region  = var.region

  # The Google counterpart of PROJECT_NAME tags on AWS: every resource that supports labels gets it.
  default_labels = {
    project_name = var.project_name
  }
}
