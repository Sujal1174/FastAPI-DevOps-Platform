[CmdletBinding()]
param([switch]$Resume)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$context = 'docker-desktop'
$namespace = 'devops-platform-local'
$release = 'devops-platform'
$image = 'devops-platform:local'
$chart = Join-Path $root 'helm/devops-platform'

function Invoke-Native([string]$Executable, [string[]]$Arguments) {
    & $Executable @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Executable failed (exit $LASTEXITCODE)." }
}
function Kube {
    Invoke-Native kubectl (@('--context', $context, '-n', $namespace) + $args)
}
function Helm-Local {
    Invoke-Native helm (@('--kube-context', $context, '-n', $namespace) + $args)
}
function Check-Service([int]$Replicas) {
    $deployment = Kube get deployment $release -o json | ConvertFrom-Json
    if ($deployment.status.readyReplicas -ne $Replicas -or $deployment.status.updatedReplicas -ne $Replicas) {
        throw "Expected $Replicas ready and updated replicas."
    }
    # EndpointSlice updates can lag behind the Deployment's readiness condition.
    $ready = 0
    for ($attempt = 1; $attempt -le 20; $attempt++) {
        $slices = Kube get endpointslices -l "kubernetes.io/service-name=$release" -o json | ConvertFrom-Json
        $ready = @($slices.items | ForEach-Object { $_.endpoints } | Where-Object { $_.conditions.ready -eq $true }).Count
        if ($ready -eq $Replicas) { break }
        Start-Sleep -Seconds 2
    }
    if ($ready -ne $Replicas) { throw "Expected $Replicas ready Service endpoints; found $ready." }
    # Make an HTTP request through the ClusterIP Service from inside the cluster.
    $healthCode = "import json,urllib.request; d=json.load(urllib.request.urlopen('http://devops-platform/health',timeout=10)); assert d['status']=='healthy' and d['dependencies']['database']=='ok' and d['dependencies']['redis']=='ok'; print('HTTP health: database and redis OK')"
    # Pass the separator as an array element so Windows PowerShell preserves it.
    Invoke-Native kubectl @('--context', $context, '-n', $namespace, 'exec', "deployment/$release", '--', 'python', '-c', $healthCode)
    Write-Host "PASS: $Replicas ready replicas and Service endpoints" -ForegroundColor Green
}

Get-Command kubectl, helm, docker -ErrorAction Stop | Out-Null
Invoke-Native kubectl @('--context', $context, 'get', 'nodes', '--request-timeout=15s')
$existing = Invoke-Native kubectl @('--context', $context, 'get', 'namespace', $namespace, '--ignore-not-found', '-o', 'name')
if ($Resume) {
    if (-not $existing) { throw "Namespace $namespace does not exist. Run without -Resume first." }
    Helm-Local status $release
    $deployed = Kube get deployment $release -o json | ConvertFrom-Json
    $appImage = ($deployed.spec.template.spec.containers | Where-Object { $_.name -eq 'app' }).image
    if ($appImage -ne $image) { throw "Unexpected deployment image $appImage; refusing to scale it." }
    Write-Host 'Resuming verification of the existing local Helm release; credentials and dependencies are unchanged.'
    Kube scale "deployment/$release" --replicas=2
} else {
    if ($existing) { throw "Namespace $namespace already exists. Use -Resume to verify an installed local release without replacing its database." }

Invoke-Native helm @('lint', $chart)
Invoke-Native docker @('build', '-t', $image, (Join-Path $root 'app'))
Invoke-Native kubectl @('--context', $context, 'create', 'namespace', $namespace)
$dbPassword = [guid]::NewGuid().ToString('N')
$secretKey = [guid]::NewGuid().ToString('N') + [guid]::NewGuid().ToString('N')
Kube create secret generic postgres-auth "--from-literal=password=$dbPassword"
Kube apply -f (Join-Path $root 'k8s/e2e-deps.yaml')
Kube rollout status deployment/postgres --timeout=180s
Kube rollout status deployment/redis --timeout=180s

Helm-Local upgrade --install $release $chart `
    --set image.repository=devops-platform --set image.tag=local --set image.pullPolicy=Never `
    --set ingress.enabled=false --set autoscaling.enabled=false --set replicaCount=2 `
    --set-string "secrets.databaseUrl=postgresql://devops:$dbPassword@postgres:5432/devopsdb" `
    --set-string 'secrets.redisUrl=redis://redis:6379/0' --set-string "secrets.secretKey=$secretKey" `
    --wait --timeout 5m
}
Kube rollout status "deployment/$release" --timeout=180s
Check-Service 2

# Verify scaling without an HPA/metrics-server dependency.
Kube scale "deployment/$release" --replicas=3
Kube rollout status "deployment/$release" --timeout=180s
Check-Service 3

# Verify that a rolling restart actually replaces all app pods.
$oldPods = @((Kube get pods -l "app=$release" -o json | ConvertFrom-Json).items | ForEach-Object { $_.metadata.uid })
Kube rollout restart "deployment/$release"
Kube rollout status "deployment/$release" --timeout=180s
Check-Service 3
$newPods = @((Kube get pods -l "app=$release" -o json | ConvertFrom-Json).items | Where-Object { -not $_.metadata.deletionTimestamp } | ForEach-Object { $_.metadata.uid })
if ($newPods.Count -ne 3 -or @($newPods | Where-Object { $_ -in $oldPods }).Count -ne 0) {
    throw 'Rolling restart did not replace all three replicas.'
}
Write-Host 'PASS: rolling restart replaced all three app pods' -ForegroundColor Green

Kube scale "deployment/$release" --replicas=2
Kube rollout status "deployment/$release" --timeout=180s
Check-Service 2
Kube get 'pods,svc'
Helm-Local list
Write-Host "Local Kubernetes verification passed; namespace $namespace retained for follow-up tests."
