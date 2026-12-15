# Observability

The existing FastAPI instrumentation, logging, Prometheus scrape configuration and Jaeger exporter are unchanged. Grafana now provisions an API overview dashboard from version-controlled configuration using the existing Prometheus data source.

## Start and verify

Run from the project root with Docker Desktop and the local application stack running:

```powershell
docker compose up -d --no-deps grafana
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\observability-smoke.ps1
```

The first command recreates Grafana if its mounts changed. Its existing named data volume is retained. If you changed Grafana's default local admin credentials, invoke the script directly from your PowerShell session using `& .\scripts\observability-smoke.ps1 -GrafanaCredential (Get-Credential)` instead of relying on `admin/admin`.

The smoke test checks Prometheus availability, the provisioned dashboard and Grafana's connection to Prometheus. It then sends a deliberate invalid login with a unique W3C trace ID, verifies the exact trace in Jaeger includes an HTTP span and PostgreSQL span, and checks that request counters and latency histogram buckets are scraped by Prometheus. It does not create application records.

## View the dashboard

- Grafana: http://localhost:3000/d/devops-api-overview
- Prometheus targets: http://localhost:9090/targets
- Jaeger: http://localhost:16686
- Application logs: `docker compose logs app --tail=50`

The four dashboard panels show API scrape availability, application request rate, rates grouped by HTTP status, and p95 request latency. The request-rate and latency graphs exclude routine `/health` and `/metrics` traffic; generate API requests and allow at least two scrape intervals for the graphs to populate. The script prints a link to its specific trace.

## Scope and limitations

- The dashboard is local Compose provisioning; no Kubernetes or cloud configuration has changed.
- HTTP spans and database spans describe one application request, not a multi-service business workflow. Jaeger uses its existing in-memory trace storage.
- The image defaults to multiple Uvicorn workers and does not configure Prometheus multiprocess aggregation. Local Compose now explicitly uses one worker, matching the Helm chart, so subsequent local load tests measure a single worker. The screenshot and initial observability smoke results predate that configuration change.
- Live verification completed on 2026-12-30: all nine observability smoke checks passed in Windows PowerShell. The dashboard rendered four panels and displayed API availability, request-rate/status data, and p95 latency. Jaeger received the exact generated trace (`0fc3d0f8986d4de0b27fee2d264f1ec7`) with both HTTP and PostgreSQL spans. This verifies trace delivery at test time; it does not guarantee later availability of the in-memory trace.
- The dashboard screenshot was captured after deliberately sending an invalid login (HTTP 401). The resulting 4xx spike is expected, and the displayed p95 is not a representative performance benchmark.
