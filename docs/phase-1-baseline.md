# Phase 1: Local baseline stabilization

The upstream application, authentication, databases, Docker architecture and CI workflows are unchanged. The only Compose change is removal of its obsolete top-level `version` field.

## Run from the repository root (PowerShell)

With Docker Desktop running, execute:

```powershell
docker compose up -d --build
docker compose ps -a
docker compose exec app alembic current
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\baseline-smoke.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\baseline-smoke.ps1 -Functional
```

Wait at least one Prometheus scrape interval (15 seconds) after the application is healthy before running the smoke script. The default script probes endpoints without writing application data. The `-Functional` option creates a unique synthetic user and item, tests authentication, pagination and cache invalidation, and soft-deletes its own item. A synthetic user and soft-deleted item remain because the API has no user deletion or hard-delete endpoint. Run only against the local development stack. The functional check is bounded to catalogs with fewer than 1,000 active items.

Existing pytest tests reset database tables. Do not point them at the running development database or any persistent environment. Run them in an isolated environment in the next testing phase.

## Verification status

- **Completed on 2026-12-30** using the user's live Windows PowerShell terminal output.
- All six Compose services running; app, PostgreSQL and Redis healthy; `/health` reports both dependencies OK.
- Alembic revision: `0002 (head)` on PostgreSQL.
- Read-only smoke: 9/9 checks passed (Swagger, API health, metrics, unauthorized and invalid-token rejection, Grafana, both Prometheus targets, Jaeger).
- Functional smoke: 18/18 checks passed, including the nine read-only checks plus registration, duplicate rejection, incorrect password rejection, JWT login, catalog bound, item creation, cache invalidation on create/delete and pagination.
- Compose configuration validation and PowerShell script syntax checks also passed. The live script ran successfully in Windows PowerShell; agent-side Docker/socket access remains restricted.
- Full pytest coverage, trace content, performance thresholds, resilience and deployment have not yet been verified.
- Later phases: CI, tracing/dashboard verification, load testing, Helm/Kubernetes, delivery and infrastructure. No AWS resources are required for this baseline.
