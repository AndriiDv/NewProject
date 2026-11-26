output "backend_url" {
  description = "Public HTTPS URL of the Cloud Run backend (use as VITE_API_URL)"
  value       = google_cloud_run_v2_service.backend.uri
}

output "artifact_registry_repository" {
  description = "Where to push the backend image: docker push <this>/backend:<tag>"
  value       = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.backend.repository_id}"
}

output "cloudsql_connection_name" {
  description = "Cloud SQL instance connection name (project:region:instance)"
  value       = google_sql_database_instance.main.connection_name
}

output "backend_service_account" {
  description = "Identity the Cloud Run service runs as"
  value       = google_service_account.backend.email
}

output "db_password_secret" {
  description = "Secret Manager secret holding the DB password (the value is never output)"
  value       = google_secret_manager_secret.db_password.id
}
