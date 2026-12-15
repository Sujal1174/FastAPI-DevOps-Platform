# Verification and deployment notes

Local development and verification milestone: 2026-12-30. The application and Helm chart originated in the upstream MIT-licensed repository. The incremental work retains the existing FastAPI, Docker, Kubernetes and AWS architecture and adds repeatable local checks, Grafana dashboard provisioning, safer deployment rollback logic and environment-specific Terraform state configuration.

## Recorded local results

| Area | Verified result | Reproduction details |
| --- | --- | --- |
| Compose baseline | 6 services running; 9/9 read-only and 18/18 functional checks; Alembic revision 0002 (head) | [Baseline](phase-1-baseline.md) |
| Local CI | Flake8 and migration consistency passed; 17/17 pytest tests; 89.82% coverage (85% required) | [CI checks](local-ci.md) |
| Observability | 9/9 checks; Grafana four-panel dashboard; exact HTTP/PostgreSQL Jaeger trace | [Observability](observability.md) |
| Performance | k6: 71 HTTP requests, 0 failures, 100% checks, 24.8 ms p95; 2 peak VUs, 70-second staged run | [Load test](load-testing.md) |
| Kubernetes | Helm lint and install; 2 -> 3 -> 2 API replicas; three-pod rolling restart; HTTP dependency health | [Kubernetes](local-kubernetes.md) |
| Local CD | Revision 2 successful upgrade; revision 3 intentionally failed; revision 4 restored revision 2 and two healthy replicas | [Delivery](local-cd.md) |
| Terraform | Formatting, backend-free initialization and validation passed using Terraform 1.17.2 | [Infrastructure](terraform-validation.md) |

These are results of actual local runs supplied by the developer's terminal and dashboard, not production SLAs. The local load test is a deliberately paced smoke workload, not a capacity benchmark.

## Final health check

From the repository root, with the Compose stack and the local Kubernetes release running:

```powershell
docker compose ps -a
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\baseline-smoke.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\observability-smoke.ps1
kubectl --context docker-desktop -n devops-platform-local get 'pods,svc'
helm --kube-context docker-desktop -n devops-platform-local history devops-platform
kubectl --context docker-desktop -n devops-platform-local exec deployment/devops-platform '--' python -c "import json,urllib.request; d=json.load(urllib.request.urlopen('http://devops-platform/health',timeout=10)); assert d['status']=='healthy' and d['dependencies']['database']=='ok' and d['dependencies']['redis']=='ok'; print('HTTP health: database and redis OK')"
```

The observability check makes an intentional invalid login to generate a trace but creates no user or item records. The final health check does not rerun time-consuming benchmarks or destructive database fixtures.

## What remains outside the verified scope

- GitHub-hosted CI/CD, Trivy security scans, GHCR publishing, and real staging/production delivery have not been executed or independently verified for this checkout. Their workflows exist.
- No AWS resources were created; Terraform syntax and schemas passed validation, but cloud plan, apply, live regional version availability and cost are unverified.
- HPA, Ingress/TLS, AWS Redis/ingress provisioning, persistent Kubernetes databases, high-concurrency performance, failover under load, and continuous zero-downtime guarantees have not been tested.
- The Compose stack exposes development credentials and services on published ports. Keep it on a trusted local machine/network. Production requires unique managed secrets, restricted network access, TLS and suitable identity/access controls.
- The rate limiter's default storage is process-local; Kubernetes replicas require shared rate-limit storage for an aggregate limit. The single-worker local metrics dashboard does not verify multi-replica collection.
- The existing API demonstrates shared item CRUD rather than user-specific ownership/authorization. Do not assume multi-tenant isolation.
- The two dependency deprecation warnings and Terraform dependency lock-file pinning remain deferred, and the local Jaeger trace store and Kubernetes test databases are ephemeral.

## Stop local workloads when not in use

`docker compose stop` stops only this project's Compose stack and retains its named volumes. If the local Kubernetes environment is no longer needed, explicitly remove only the `devops-platform-local` namespace after deciding that its disposable database and Helm history can be lost. Do not remove namespaces belonging to other projects.

## Status

All component-level live checks above passed. The final combined health check also passed: all six Compose containers were running, the baseline and observability scripts each passed nine checks, the new Jaeger trace contained HTTP and PostgreSQL spans, and both API pods plus the PostgreSQL and Redis pods were running with zero restarts. Helm revision 4 remained deployed (`Rollback to 2`), and the Kubernetes ClusterIP health request confirmed both dependencies were OK. No cloud infrastructure was provisioned.
