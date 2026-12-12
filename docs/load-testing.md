# Local load testing

The existing CI k6 workload is reused: up to two virtual users, 70 seconds of staged traffic, and a five-second pause per iteration. Each iteration checks API health, reads items and creates one item. The pace is intentionally below the current per-IP rate limits. The smoke workload tests basic response-time and reliability thresholds, not maximum throughput or production capacity.

The Compose service now uses a single Uvicorn worker, matching the existing Helm configuration. This avoids mixing metrics from independent worker processes within one container. Kubernetes can still scale by replicas; this change is only for local Compose. Nothing else in application logic or deployment architecture is changed.

## Run locally (PowerShell)

Ensure the Compose stack is up, then run from the project root:

```powershell
docker compose up -d --no-deps --wait app
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\baseline-smoke.ps1
docker run --rm --network container:devops_app --mount "type=bind,source=$((Resolve-Path .\load-tests).Path),target=/tests,readonly" grafana/k6:1.0.0 run /tests/smoke.js
```

Recreating only the app container preserves PostgreSQL, Redis, Grafana, and their data volumes. The disposable k6 container shares the app's local network namespace, so `http://localhost:8000` is the correct API target. The first run may download the pinned k6 image. Leave the dashboard open at http://localhost:3000/d/devops-api-overview to observe traffic; use k6's own client-side measurements for the authoritative test results.

Each run now uses its own synthetic user, fails early when registration or authentication fails, and tags item names with the run username, virtual user and iteration. This prevents duplicate-registration failures on repeat runs. The synthetic user and active test items remain in the local database; the workload does not run against a production environment and does not delete existing data.

## Acceptance criteria

- HTTP request p95 latency below 500 ms.
- HTTP request failure rate below 1%.
- All status-code checks pass (100%).

## Local baseline results

Verified on 2026-12-30 using Docker Desktop and k6 1.0.0 after recreating the app with one worker. All nine read-only baseline checks passed before the load test.

| Metric | Result |
| --- | ---: |
| Peak virtual users | 2 |
| Staged test duration | 70 s |
| Completed iterations | 23 (0 interrupted) |
| HTTP requests | 71 |
| Average request throughput | 0.998526 req/s |
| Mean HTTP latency | 18.49 ms |
| Median HTTP latency | 8.27 ms |
| p90 HTTP latency | 15.99 ms |
| p95 HTTP latency | 24.80 ms |
| Maximum HTTP latency | 340.13 ms |
| HTTP failures | 0/71 (0%) |
| Status-code checks | 71/71 (100%) |

All three k6 thresholds passed. These are measurements of a single controlled local smoke run, with deliberate pauses and low concurrency, not a throughput limit or production SLA. Do not interpret metrics from before the worker configuration change as comparable to the new single-worker measurements.
