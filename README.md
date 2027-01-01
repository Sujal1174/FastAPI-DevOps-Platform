# FastAPI DevOps Platform

**A containerized REST API with automated delivery, Kubernetes orchestration, observability, and infrastructure as code.**

`Python 3.12` · `FastAPI` · `PostgreSQL` · `Redis` · `Docker` · `Kubernetes` · `Helm` · `GitHub Actions` · `Terraform`

Maintained by [Sujal Singh](https://github.com/Sujal1174).

[Quick start](#quick-start) · [Architecture](#system-architecture) · [API reference](#api-reference) · [Delivery pipeline](#delivery-pipeline) · [Verification](#reproduce-the-checks)

## Project overview

The application is a small, authenticated item-management API. The main focus of this project is the engineering around that application: building repeatable environments, validating changes before release, monitoring service behavior, managing database migrations, scaling workloads, and recovering from unsuccessful deployments.

The same API runs locally with Docker Compose and can be deployed to Kubernetes using a Helm chart. AWS infrastructure is defined separately in Terraform.

### Verified results

| Area | Recorded local result |
| --- | --- |
| API and dependency checks | 9/9 baseline checks and 18/18 functional checks passed |
| Automated testing | 17/17 tests passed; **89.82%** code coverage |
| Load testing | **24.8 ms** p95 latency; **0/71** failed HTTP requests |
| Kubernetes | Scaled from 2 to 3 replicas and back; rolling restart verified |
| Deployment recovery | Recovered from an intentionally failed Helm upgrade |
| Observability | 9/9 checks passed; Grafana dashboard and Jaeger traces verified |
| Infrastructure | Terraform formatting and validation passed without provisioning AWS |

Results were recorded on 30 December 2026 in a local Docker Desktop environment. The k6 result is from a controlled 70-second smoke test with up to two virtual users, not a production capacity benchmark.

**Deployment status:** local application, Kubernetes and rollback verification are complete. Remote GitHub Actions execution, GHCR publishing and live AWS deployment have not been independently verified for this checkout.

See the full [verification record](docs/verification.md) for commands, evidence and limitations.

## System architecture

### Local runtime

All six services run on a shared Docker Compose network.

```mermaid
flowchart LR
    Client["Client / Swagger UI"] --> API["FastAPI"]
    API --> DB[("PostgreSQL 16")]
    API --> Cache[("Redis 7")]
    API -->|"OTLP traces"| Jaeger["Jaeger"]
    Prom["Prometheus"] -->|"Scrape /metrics"| API
    Grafana["Grafana"] -->|"Query metrics"| Prom
```

- **FastAPI** handles authentication and item operations.
- **PostgreSQL** stores users and items; Alembic manages schema changes.
- **Redis** caches paginated item queries for 60 seconds by default. Writes invalidate the cache, and requests fall back to PostgreSQL when Redis is unavailable.
- **Prometheus and Grafana** collect and visualize application metrics.
- **OpenTelemetry and Jaeger** provide request tracing, including database spans.

### Kubernetes and target cloud architecture

```mermaid
flowchart TB
    GH["GitHub Actions"] --> Registry["GHCR"]
    GH -->|"Helm deployment"| Release
    Users["API clients"] --> Ingress["Ingress"]
    subgraph EKS["Target AWS EKS cluster"]
        Ingress --> Service["ClusterIP Service"]
        Service --> Release["FastAPI Deployment"]
        Release --> P1["Pod 1"]
        Release --> P2["Pod 2"]
        Release -.-> PN["Additional replicas"]
        HPA["HPA: 2–6 replicas"] -.-> Release
    end
    Registry -->|"Container image"| Release
    P1 & P2 & PN --> RDS[("Private RDS PostgreSQL")]
    P1 & P2 & PN --> Redis[("Redis dependency")]
```

The Helm chart defines rolling updates, readiness and liveness probes, resource requests and limits, an optional Ingress, and CPU-based horizontal pod autoscaling (2–6 replicas at a 70% target CPU utilization).

Local Kubernetes verification uses Docker Desktop, isolated PostgreSQL and Redis deployments, manual scaling and a ClusterIP Service. The AWS design is a target architecture: Terraform defines VPC, EKS and RDS, but Redis, ingress and associated production services still require provisioning and configuration.

## Quick start

### 1. Start the stack

Install Git and Docker with Docker Compose (Docker Desktop on Windows), then run:

```bash
git clone https://github.com/Sujal1174/FastAPI-DevOps-Platform.git
cd FastAPI-DevOps-Platform
docker compose up -d --build
docker compose ps
```

### 2. Open the application and monitoring tools

| Component | Address |
| --- | --- |
| Swagger / interactive API | [localhost:8000/docs](http://localhost:8000/docs) |
| ReDoc | [localhost:8000/redoc](http://localhost:8000/redoc) |
| API health | [localhost:8000/health](http://localhost:8000/health) |
| Application metrics | [localhost:8000/metrics](http://localhost:8000/metrics) |
| Grafana dashboard | [localhost:3000](http://localhost:3000/d/devops-api-overview) |
| Prometheus | [localhost:9090](http://localhost:9090) |
| Jaeger | [localhost:16686](http://localhost:16686) |

Grafana is provisioned with a Prometheus data source and an API overview dashboard. Its local login is `admin / admin`. Generate a few API requests and select `devops-platform` in Jaeger to inspect traces.

### 3. Check and manage the environment

```bash
docker compose logs -f app
docker compose stop
docker compose down
```

Stopping the stack preserves named volumes. Avoid `docker compose down -v` unless you explicitly intend to remove the stored local data.

> The Compose configuration uses development credentials and publishes service ports. Run it only on a trusted local machine or network.

## API reference

| Method | Endpoint | Authentication | Purpose |
| --- | --- | --- | --- |
| GET | `/health` | No | Report service and dependency health |
| POST | `/auth/register` | No | Register a user |
| POST | `/auth/token` | No | Exchange credentials for a JWT |
| GET | `/items?skip=0&limit=10` | JWT | Fetch paginated items |
| POST | `/items` | JWT | Create an item |
| DELETE | `/items/{item_id}` | JWT | Delete an item |
| GET | `/metrics` | No | Expose Prometheus metrics |

### Try an authenticated request

In a Bash-compatible shell:

```bash
# Register a test user
curl -X POST http://localhost:8000/auth/register \
  -H "Content-Type: application/json" \
  -d '{"username":"demo_user","password":"local-demo-password"}'

# Request the access token
curl -X POST http://localhost:8000/auth/token \
  -d "username=demo_user&password=local-demo-password"

# Replace <token> with the returned access_token
curl http://localhost:8000/items \
  -H "Authorization: Bearer <token>"
```

Alternatively, open Swagger UI and use **Authorize** after registration. On Windows, Bash commands can be run in Git Bash or WSL.

The application uses bcrypt password hashing and JWT access tokens with a default 30-minute lifetime. Item reads are limited to 60 requests/minute and item writes to 30 requests/minute per IP by the configured rate limiter. The current limiter is process-local, and the item collection is shared between authenticated users rather than isolated by owner.

## Delivery pipeline

The GitHub Actions workflows describe a path from source code to a versioned container image, followed by environment-specific deployment.

```mermaid
flowchart TD
    Commit["Push / pull request / version tag"] --> Lint["Lint"]
    Commit --> TF["Terraform validation"]
    Lint --> Tests["PostgreSQL migrations + pytest"]
    Lint --> Scan["Trivy dependency scan"]
    Tests & Scan --> Load["k6 smoke test"]
    Tests & Scan --> E2E["Image scan + Helm / kind E2E"]
    Load & E2E --> Publish["Publish to GHCR: main / version tags"]
    Publish -->|"Version tag"| Release["GitHub Release"]
    Publish -->|"Successful main CI"| Stage["Staging upgrade + health check"]
    Stage -->|"Production environment approval, if configured"| Prod["Production upgrade + health check"]
    Stage & Prod -.->|"Failed upgrade or health check"| Rollback["Restore last healthy Helm revision"]
```

### Continuous integration

Defined in [ci.yml](.github/workflows/ci.yml):

| Check | Coverage |
| --- | --- |
| Lint | Flake8 |
| Database | Apply migrations and check model/schema consistency |
| Tests | pytest against PostgreSQL, minimum 85% coverage |
| Security | Trivy dependency and container image scans |
| Performance | k6: p95 below 500 ms, failures below 1%, all status checks passing |
| Kubernetes E2E | Helm lint, ephemeral kind cluster, chart install/upgrade and API smoke test |
| Infrastructure | Terraform format check, backend-free initialization and validation |

Dependabot is configured for Python dependencies, GitHub Actions, Docker and Terraform.

Successful eligible pushes to `main` or version tags publish images to `ghcr.io/sujal1174/devops-platform`. The configured tagging strategy uses `sha-<short-sha>`, `latest` on the default branch, and semantic-version tags (`X.Y.Z` and `X.Y`) for releases.

### Continuous delivery

Defined in [cd.yml](.github/workflows/cd.yml). A successful CI push on `main` triggers a configuration check. The deployment jobs upgrade an existing Helm release, verify its health and roll back to the previously deployed revision when an upgrade or smoke test fails.

To enable remote deployment, configure:

| GitHub setting | Values |
| --- | --- |
| Repository secrets | `KUBE_CONFIG_STAGING`, `KUBE_CONFIG_PROD` (base64-encoded kubeconfigs) |
| Repository variables | `STAGING_URL`, `PROD_URL` |
| Environments | `staging`, `production` (configure required reviewers for production) |
| Existing Helm release | `devops-platform` in each target namespace |

Staging uses `devops-platform-staging`; production uses `devops-platform`. Install the releases before enabling CD. The workflow updates their image repository and tag while reusing existing Helm values.

Releases are triggered by version tags, for example:

```bash
git tag v3.0.0
git push origin v3.0.0
```

Use an unused version tag when creating a new release.

## Reproduce the checks

PowerShell commands below are intended for the repository root on Windows. Start Docker Desktop before running container-based checks.

| Task | Script or guide |
| --- | --- |
| API and dependency smoke checks | `scripts/baseline-smoke.ps1` · [Guide](docs/phase-1-baseline.md) |
| Isolated lint, migrations and tests | `scripts/ci-local.ps1` · [Guide](docs/local-ci.md) |
| Metrics and tracing | `scripts/observability-smoke.ps1` · [Guide](docs/observability.md) |
| k6 workload | [Load testing guide](docs/load-testing.md) |
| Kubernetes scaling and restart | `scripts/k8s-local.ps1` · [Guide](docs/local-kubernetes.md) |
| Helm rollback rehearsal | `scripts/cd-local.ps1` · [Guide](docs/local-cd.md) |
| Terraform validation | `scripts/terraform-check.ps1` · [Guide](docs/terraform-validation.md) |

For example, run the isolated CI checks:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\ci-local.ps1
```

**Important:** pytest fixtures drop and recreate tables. Never run them against the application's persistent database or a production environment. Use the isolated CI runner instead.

### Kubernetes rehearsal

Enable Kubernetes in Docker Desktop, install Helm, and ensure the local node is ready.

```powershell
kubectl --context docker-desktop get nodes
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\k8s-local.ps1
```

The runner creates an isolated `devops-platform-local` namespace and verifies installation, scaling, rolling restart and dependency connectivity. It disables Ingress and HPA for the local exercise. If a healthy release already exists, refer to the guide for the `-Resume` option.

Next, rehearse a successful upgrade, an intentional failure and a recovery:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\cd-local.ps1
```

### Deploy to another configured Kubernetes cluster

With the correct Kubernetes context selected and PostgreSQL/Redis already available, use the chart:

```bash
helm upgrade --install devops-platform ./helm/devops-platform \
  -n devops-platform --create-namespace \
  --set secrets.databaseUrl="postgresql://..." \
  --set secrets.redisUrl="redis://..." \
  --set secrets.secretKey="<your-secret-key>" \
  --set image.tag="<published-image-tag>"
```

Supply environment-specific values, restricted credentials and an available image. Set `env.OTEL_EXPORTER_OTLP_ENDPOINT` to an OTLP HTTP collector if tracing is required. Application startup runs Alembic migrations using a PostgreSQL advisory lock to avoid simultaneous migrations by multiple replicas.

## Infrastructure as code

The [Terraform configuration](terraform/) defines an AWS network spanning three availability zones, an EKS cluster with managed worker nodes, and private RDS PostgreSQL infrastructure.

Validate it locally without provisioning cloud resources:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\terraform-check.ps1
```

Before a real deployment, review the [infrastructure guide](docs/terraform-validation.md) and configure an account-owned S3 backend using [the backend template](terraform/backend.tfbackend.example), with separate state keys for each environment.

AWS planning, live resource availability and deployment remain unverified. EKS, NAT gateways, worker nodes and RDS can incur costs; local validation does not create them.

## Repository map

| Path | Responsibility |
| --- | --- |
| [app/](app/) | FastAPI routes, authentication, caching, persistence and tests |
| [helm/devops-platform/](helm/devops-platform/) | Kubernetes manifests packaged as a Helm chart |
| [k8s/](k8s/) | Temporary dependencies for Kubernetes E2E checks |
| [monitoring/](monitoring/) | Prometheus configuration and Grafana provisioning |
| [load-tests/](load-tests/) | k6 smoke workload |
| [terraform/](terraform/) | AWS infrastructure definition |
| [scripts/](scripts/) | Repeatable local verification scripts |
| [.github/](.github/) | CI/CD workflows and dependency update configuration |
| [docs/](docs/) | Operational guides and recorded test results |
| [docker-compose.yml](docker-compose.yml) | Local six-service environment |
| [Makefile](Makefile) | Development command shortcuts |

Where GNU Make is available, use `make help` to list shortcuts such as `make up`, `make down`, `make logs`, `make health`, `make lint` and `make migrate`. The `make clean` target removes volumes as well as containers.

## Next steps

- Execute and verify the remote CI/CD workflows and publish a release to GHCR.
- Provision an AWS environment, including Redis, ingress, TLS and secure secret management.
- Verify automated HPA behavior and multi-replica metrics collection under sustained traffic.
- Add shared rate-limit storage, refresh tokens and item ownership authorization.
- Evaluate GitOps delivery with Argo CD and expand performance and failure testing.

