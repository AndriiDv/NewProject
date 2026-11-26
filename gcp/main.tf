# Spry backend on Google Cloud: Cloud Run (scales to zero) + Cloud SQL for PostgreSQL.
# The frontend, Cognito auth, reports and the AI parser stay on AWS (docs/adr/0008).

locals {
  name           = var.project_name
  backend_image  = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.backend.repository_id}/backend:${var.image_tag}"
  cloudsql_mount = "/cloudsql"
}

# ------------------------------------------------------------------------------------- APIs
resource "google_project_service" "apis" {
  for_each = toset([
    "run.googleapis.com",              # Cloud Run
    "sqladmin.googleapis.com",         # Cloud SQL Admin (also used by the Cloud Run connector)
    "artifactregistry.googleapis.com", # Docker image registry
    "secretmanager.googleapis.com",    # DB password
    "iam.googleapis.com",              # Service accounts
  ])

  service = each.value
  # Turning an API off on destroy would break anything else in the project that uses it.
  disable_on_destroy = false
}

# ------------------------------------------------------------------------ Artifact Registry
resource "google_artifact_registry_repository" "backend" {
  repository_id = "${local.name}-backend"
  location      = var.region
  format        = "DOCKER"
  description   = "Backend images for Cloud Run (backend/Dockerfile.cloudrun)"

  # Keep the 5 newest images; storage over 0.5 GB is billed.
  cleanup_policies {
    id     = "keep-latest-5"
    action = "KEEP"
    most_recent_versions {
      keep_count = 5
    }
  }
  cleanup_policies {
    id     = "delete-older"
    action = "DELETE"
    condition {
      older_than = "2592000s" # 30 days
    }
  }

  depends_on = [google_project_service.apis]
}

# -------------------------------------------------------------------------- DB password
# Generated here, stored only in Secret Manager (and in the Terraform state, which is why the
# state must live in an encrypted, access-controlled backend, never in Git).
resource "random_password" "db" {
  length  = 32
  special = false
}

resource "google_secret_manager_secret" "db_password" {
  secret_id = "${local.name}-db-password"

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "db_password" {
  secret      = google_secret_manager_secret.db_password.id
  secret_data = random_password.db.result
}

# ---------------------------------------------------------------------------- Cloud SQL
resource "google_sql_database_instance" "main" {
  name             = "${local.name}-pg"
  database_version = "POSTGRES_17"
  region           = var.region

  deletion_protection = var.deletion_protection

  settings {
    # db-f1-micro is a shared-core tier, available only in the Enterprise edition.
    edition           = "ENTERPRISE"
    tier              = var.db_tier
    availability_type = "ZONAL"
    disk_type         = "PD_SSD"
    disk_size         = var.db_disk_size_gb
    disk_autoresize   = false

    # Public IP with no authorized networks: only the Cloud SQL connector (IAM-checked, TLS)
    # can reach it. Private IP would need a VPC and Serverless VPC Access, which bills 24/7.
    ip_configuration {
      ipv4_enabled = true
      ssl_mode     = "ENCRYPTED_ONLY"
    }

    backup_configuration {
      enabled    = true
      start_time = "02:00"
      backup_retention_settings {
        retained_backups = 7
      }
    }

    maintenance_window {
      day  = 7 # Sunday
      hour = 3
    }

    user_labels = {
      project_name = var.project_name
    }
  }

  depends_on = [google_project_service.apis]
}

resource "google_sql_database" "app" {
  name     = var.db_name
  instance = google_sql_database_instance.main.name
}

resource "google_sql_user" "app" {
  name     = var.db_user
  instance = google_sql_database_instance.main.name
  password = random_password.db.result
}

# ------------------------------------------------------------- Service account (Cloud Run)
# A dedicated identity instead of the default compute service account (which has Editor on
# the whole project). No keys are created: Cloud Run gets short-lived tokens from metadata.
resource "google_service_account" "backend" {
  account_id   = "${local.name}-backend-run"
  display_name = "Spry backend on Cloud Run"
  description  = "Runs the Cloud Run backend; may connect to Cloud SQL and read the DB password"

  depends_on = [google_project_service.apis]
}

resource "google_project_iam_member" "backend_cloudsql_client" {
  project = var.project_id
  role    = "roles/cloudsql.client"
  member  = "serviceAccount:${google_service_account.backend.email}"
}

# Scoped to the one secret, not the whole project.
resource "google_secret_manager_secret_iam_member" "backend_db_password" {
  secret_id = google_secret_manager_secret.db_password.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.backend.email}"
}

# ---------------------------------------------------------------------------- Cloud Run
resource "google_cloud_run_v2_service" "backend" {
  name                = "${local.name}-backend"
  location            = var.region
  ingress             = "INGRESS_TRAFFIC_ALL"
  deletion_protection = false

  template {
    service_account = google_service_account.backend.email

    scaling {
      min_instance_count = 0 # scale to zero: no requests, no CPU/memory bill
      max_instance_count = var.max_instances
    }

    # The Cloud SQL connector: a unix socket at /cloudsql/<connection name>.
    volumes {
      name = "cloudsql"
      cloud_sql_instance {
        instances = [google_sql_database_instance.main.connection_name]
      }
    }

    containers {
      image = local.backend_image

      ports {
        container_port = 8080 # Cloud Run passes it to the app as $PORT
      }

      resources {
        limits = {
          cpu    = "1"
          memory = "512Mi"
        }
        cpu_idle          = true # CPU billed only while handling requests
        startup_cpu_boost = true
      }

      volume_mounts {
        name       = "cloudsql"
        mount_path = local.cloudsql_mount
      }

      # app/config.py builds DATABASE_URL from these parts.
      env {
        name  = "DB_SOCKET_DIR"
        value = "${local.cloudsql_mount}/${google_sql_database_instance.main.connection_name}"
      }
      env {
        name  = "DB_NAME"
        value = google_sql_database.app.name
      }
      env {
        name  = "DB_USER"
        value = google_sql_user.app.name
      }
      env {
        name = "DB_PASSWORD"
        value_source {
          secret_key_ref {
            secret  = google_secret_manager_secret.db_password.secret_id
            version = "latest"
          }
        }
      }
      # db-f1-micro allows ~25 connections: max_instances x (pool + overflow) stays well below.
      env {
        name  = "DB_POOL_SIZE"
        value = "2"
      }
      env {
        name  = "DB_MAX_OVERFLOW"
        value = "3"
      }
      env {
        name  = "CORS_ORIGINS"
        value = join(",", var.cors_origins)
      }
      env {
        name  = "COGNITO_USER_POOL_ID"
        value = var.cognito_user_pool_id
      }
      env {
        name  = "COGNITO_CLIENT_ID"
        value = var.cognito_client_id
      }

      # Migrations run before uvicorn listens (entrypoint.sh): give the first start time.
      startup_probe {
        tcp_socket {
          port = 8080
        }
        initial_delay_seconds = 0
        period_seconds        = 5
        timeout_seconds       = 3
        failure_threshold     = 24
      }
    }

    max_instance_request_concurrency = 40
    timeout                          = "60s"
  }

  depends_on = [
    google_project_service.apis,
    google_project_iam_member.backend_cloudsql_client,
    google_secret_manager_secret_iam_member.backend_db_password,
    google_secret_manager_secret_version.db_password,
  ]
}

# The API is public like the Lambda function URL on AWS; every route but /api/health checks a
# Cognito ID token in the app itself.
resource "google_cloud_run_v2_service_iam_member" "public" {
  name     = google_cloud_run_v2_service.backend.name
  location = google_cloud_run_v2_service.backend.location
  role     = "roles/run.invoker"
  member   = "allUsers"
}
