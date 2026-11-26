# Meetings App

List, create, and delete meetings with participants. FastAPI + PostgreSQL backend, React + shadcn/ui frontend, all run with Docker Compose. See [SPEC.md](SPEC.md) for the full specification.

## Quick start

Requires Docker.

```sh
make up      # creates .env from .env.example, builds and starts everything
make seed    # optional: sample participants and meetings
```

- App: http://localhost:3000
- API docs: http://localhost:8000/api/docs

If port 5432 is already in use on your machine, set `DB_PORT` in `.env` (e.g. `DB_PORT=5433`).

## Common commands

Run `make` to list all targets. The most used:

| Command | What it does |
|---|---|
| `make up` / `make down` | Start / stop the stack |
| `make logs s=backend` | Follow logs of one service |
| `make test` | Backend tests (in the backend container, against `<db>_test`) |
| `make lint` / `make format` | Ruff + oxlint/Prettier |
| `make migration m="..."` | Autogenerate an Alembic migration |
| `make psql` | Open a psql shell |
| `make clean` | Stop and delete the database volume |

## Local development without rebuilding images

Requires [uv](https://docs.astral.sh/uv/) and Node.js.

```sh
make install        # uv sync + npm install
make dev-backend    # Postgres in Docker, API on :8000 with reload
make dev-frontend   # Vite on :5173, proxies /api to :8000
```

## Deploy to AWS

Everything is described with CloudFormation in [`infra/`](infra/) and deployed to `us-east-1` by default (`AWS_REGION` in `.env`):

- **Backend** (`make deploy-backend`): the backend container on AWS Lambda (via [Lambda Web Adapter](https://github.com/awslabs/aws-lambda-web-adapter), so the FastAPI app runs unchanged), exposed through a public **Lambda function URL**, and its PostgreSQL 17 database on **Aurora Serverless v2 scaling between 0 and 1 ACU**. After 5 idle minutes the database pauses and costs only storage; the first request after that waits about 15 seconds while it resumes. The function runs in the database's private subnets; there is no NAT gateway, load balancer or public IP.
- **Frontend** (`make deploy-frontend`): the app, built with `VITE_API_URL` set to the function URL, in a private S3 bucket behind CloudFront on **pay-as-you-go** pricing (no flat-rate plan; `PriceClass_100`). The browser calls the function URL directly; the deploy adds the CloudFront address to the backend's CORS origins.

1. Put the credentials of an IAM user into `.env` (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_REGION`; see `.env.example` for the optional settings). `.env` is gitignored.
2. `make deploy` (backend, then frontend). It prints the app and API URLs. The first run takes about 20 minutes (database and CloudFront distribution); later runs take a few minutes. Deploy the two parts separately with `make deploy-backend` / `make deploy-frontend`.
3. `make destroy-frontend` and `make destroy-backend` delete everything except a final database snapshot.

Requires Docker, Node.js and the AWS CLI. `make infra-lint` checks the templates.

### Custom domain

Once everything is deployed, set the domain in `.env` and attach it:

```sh
DOMAIN_NAME=app.example.com
HOSTED_ZONE_ID=Z0123456789ABC   # optional: only if the domain's DNS is in Route 53
```

```sh
make add-domain
```

This requests an ACM certificate in `us-east-1` (the only region CloudFront accepts), adds the domain to the CloudFront distribution and to the backend's CORS origins. With `HOSTED_ZONE_ID`, the validation and alias records are created in Route 53 for you. Without it, the command prints the validation CNAME to add at your DNS provider, waits for the certificate, and then prints the CNAME that points the domain at CloudFront. Later `make deploy` runs keep the domain. `make remove-domain` detaches it again (to switch domains: `make remove-domain`, change `DOMAIN_NAME`, `make add-domain`).

### Tags

Every AWS resource that supports tags is tagged `PROJECT_NAME=<PROJECT_NAME>` (in the templates as `Key: PROJECT_NAME, Value: !Ref ProjectName`, plus stack tags and tags on the SSM parameter). Find the whole app with Resource Groups & Tag Editor, and split out its costs in Billing once `PROJECT_NAME` is activated as a cost allocation tag. `APP_NAME` in older `.env` files still works as the project name.

## Google Cloud (`gcp/`)

[`gcp/`](gcp/) is a separate Terraform root module that runs the backend on **Cloud Run** (scales to zero) with **Cloud SQL for PostgreSQL 17** (`db-f1-micro`, 10 GB SSD). The frontend, Cognito, reports and the AI parser stay on AWS; see [ADR 0008](docs/adr/0008-gcp-migration-and-service-selection.md) for what moves and why.

It creates: the required APIs, an Artifact Registry repository, a generated DB password in Secret Manager, the Cloud SQL instance, database and user, a dedicated service account with only `roles/cloudsql.client` and `roles/secretmanager.secretAccessor` (no JSON keys, not the default compute account), and the Cloud Run v2 service with the Cloud SQL connector and the password injected from Secret Manager.

Check it without a Google Cloud account:

```sh
cd gcp
terraform init -backend=false
terraform validate
```

To deploy (needs a project with billing): copy `terraform.tfvars.example` to `terraform.tfvars` (gitignored), `gcloud auth application-default login`, then

```sh
terraform apply -target=google_artifact_registry_repository.backend   # the registry first
gcloud auth configure-docker europe-central2-docker.pkg.dev
docker build -f backend/Dockerfile.cloudrun -t "$(terraform -chdir=gcp output -raw artifact_registry_repository)/backend:latest" backend
docker push "$(terraform -chdir=gcp output -raw artifact_registry_repository)/backend:latest"
terraform apply                                                          # everything else
```

Cloud SQL bills ~$11–12/month even with no traffic (it has no scale-to-zero); `terraform destroy` needs `deletion_protection = false`.

### Run the backend locally the way Cloud Run does

`backend/Dockerfile.cloudrun` is the backend image without the Lambda Web Adapter: uvicorn listens on `$PORT` (8080 by default), as Cloud Run expects. Migrations run on start.

```sh
docker network create spry-lab9
docker run -d --name spry-pg --network spry-lab9 -p 5433:5432 \
  -e POSTGRES_USER=meetings -e POSTGRES_PASSWORD=meetings -e POSTGRES_DB=meetings postgres:17-alpine
docker build -f backend/Dockerfile.cloudrun -t spry-backend:cloudrun backend
docker run -d --name spry-api --network spry-lab9 -e PORT=8080 -p 8080:8080 \
  -e DATABASE_URL=postgresql+asyncpg://meetings:meetings@spry-pg:5432/meetings \
  -e CORS_ORIGINS=http://localhost:5173 \
  -e COGNITO_USER_POOL_ID=<pool id> -e COGNITO_CLIENT_ID=<client id> \
  spry-backend:cloudrun
docker exec spry-api python -m app.seed          # sample participants (and meetings for signed-up users)
curl http://localhost:8080/api/health

cd frontend && VITE_API_PROXY=http://localhost:8080 npm run dev   # http://localhost:5173
```

Sign in with your Cognito account, then run the seed again to get sample meetings for that user. Stop everything with `docker rm -f spry-api spry-pg && docker network rm spry-lab9`.

## Layout

```
backend/    FastAPI app (app/), Alembic migrations (alembic/), tests (tests/)
frontend/   Vite + React + shadcn/ui (src/components/ui is generated by shadcn)
infra/      Terraform (and older CloudFormation) and deploy scripts for AWS
gcp/        Terraform for the backend on Google Cloud (Cloud Run + Cloud SQL)
docs/adr/   Architecture decision records
```
