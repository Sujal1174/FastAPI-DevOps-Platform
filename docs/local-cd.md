# Local delivery and rollback rehearsal

The existing GitHub Actions CD workflow is retained. Both staging and production now capture the currently deployed Helm revision before an upgrade. Rollbacks target that exact revision and run only if the upgrade or subsequent smoke test failed, not when checkout, credential setup or baseline lookup failed. Production receives the same health check as staging. A rollback failure remains visible instead of being silently ignored.

## Run locally

Use the healthy two-replica `devops-platform-local` release from the local Kubernetes verification. Run from the repository root in PowerShell:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\cd-local.ps1
```

The script is restricted to the Docker Desktop context and the dedicated local namespace:

1. Verify the current deployed revision and HTTP health.
2. Retag the same application image with a unique local release tag and upgrade Helm, preserving all existing values and credentials. Verify two healthy replicas and the new deployed revision.
3. Attempt an upgrade using a unique nonexistent image tag. With `imagePullPolicy: Never`, Helm is expected to fail after its 60-second wait. Verify a failed Helm revision and a pod waiting due to an unavailable image.
4. Roll back to the explicitly recorded healthy revision and verify two ready replicas, the healthy image, API health and a new deployed Helm revision.
5. Print Helm history. On an unexpected failure, the script attempts to restore the last known healthy revision before exiting.

The successful and failed upgrades modify only the local application release, not PostgreSQL or Redis. The healthy upgrade uses a new tag of identical image content, not a new feature version. Expected image errors during the test are intentional. No cloud resources, registry push, or GitHub secrets are involved.

## Verification scope

Live rehearsal completed on 2026-12-30 using Helm 4.3.3 on Docker Desktop Kubernetes:

| Revision | Result |
| --- | --- |
| 1 | Initial healthy deployment; two replicas and HTTP health verified |
| 2 | Successful upgrade to `devops-platform:local-cd-2dea010b4886`; two replicas and HTTP health verified |
| 3 | Intentionally unavailable image; readiness timeout and failed revision verified |
| 4 | Successful explicit rollback to revision 2; two healthy replicas and PostgreSQL/Redis connectivity verified |

The final release status was `deployed`, with revision 4 described as `Rollback to 2`. The local checks exercise the underlying Helm upgrade/rollback commands and explicit revision selection; they do not execute the remote GitHub Actions workflow or demonstrate zero downtime throughout the failure. Real staging/production deployments require configured repository environments, kubeconfigs, reachable endpoints and appropriate approvals.
