# Local Kubernetes and Helm verification

The existing Helm chart and CI dependency manifests are reused without modification. The local runner only targets the Docker Desktop Kubernetes context and a dedicated `devops-platform-local` namespace. It does not modify the Compose services or any e-commerce namespace.

## Prerequisites

- Start Docker Desktop and enable Kubernetes if it is disabled.
- Install Helm for Windows if necessary and open a new PowerShell window so its executable is on PATH.
- Verify the local node is ready with `kubectl --context docker-desktop get nodes` and verify Helm with `helm version`.

## Deploy and verify

From the repository root:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\k8s-local.ps1
```

The runner lints the Helm chart, builds the local API image, creates isolated Postgres/Redis dependencies with throwaway credentials, deploys the chart with two replicas, checks readiness and actual HTTP health through its ClusterIP Service, scales to three replicas, verifies three ready endpoints, performs a rolling restart and checks that all three pods have been replaced, then restores two replicas. The deployment is left running for subsequent delivery/rollback tests.

No AWS resources, external registry credentials, ingress controller, or cloud billing are required. The local chart overrides disable Ingress and HPA; manual scaling is tested instead because a metrics server may not be installed. The chart's existing Ingress and HPA templates remain unchanged. The local dependencies use ephemeral pod storage, not production persistence.

The app image uses `imagePullPolicy: Never` so the cluster must be able to access the Docker Desktop local image store. If the app pods show `ErrImageNeverPull`, check the Kubernetes provisioner/image-store setup before proceeding. If any step fails, the namespace is retained for diagnosis. The runner refuses to overwrite an existing namespace, preventing accidental credential regeneration or database replacement. If the Helm release was installed successfully but verification stopped, resume it without recreating resources:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\k8s-local.ps1 -Resume
```

## Inspect

```powershell
kubectl --context docker-desktop -n devops-platform-local get 'pods,svc'
helm --kube-context docker-desktop -n devops-platform-local history devops-platform
kubectl --context docker-desktop -n devops-platform-local port-forward svc/devops-platform 8080:80
```

With port-forward running, open http://localhost:8080/docs. Press Ctrl+C to stop the port-forward. The Compose API remains on port 8000.

## Local verification results

On 2026-12-30, Helm 4.3.3 and the Docker Desktop Kubernetes v1.36.1 node successfully deployed the chart (release revision 1). Helm lint passed. The actual cluster verification confirmed two ready API replicas and Service endpoints, scaling to three ready replicas, replacement of all three pods through a rolling restart, and scaling back to two. HTTP health confirmed PostgreSQL and Redis connectivity after each operation. The final optional resource-listing command initially failed because Windows PowerShell split the comma-separated resource types; after correcting the quoting, the user confirmed two running application pods, one running PostgreSQL pod and one running Redis pod, each with zero restarts, plus the three ClusterIP Services.

The smoke runner tests successful rollouts and post-rollout readiness, not continuous zero downtime under load or HPA-driven autoscaling.
