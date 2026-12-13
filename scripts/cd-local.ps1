[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$context = 'docker-desktop'
$namespace = 'devops-platform-local'
$release = 'devops-platform'
$chart = Join-Path $root 'helm/devops-platform'
$suffix = [guid]::NewGuid().ToString('N').Substring(0, 12)
$goodTag = "local-cd-$suffix"
$badTag = "local-missing-$suffix"
$goodImage = "devops-platform:$goodTag"
$badImage = "devops-platform:$badTag"

function Invoke-Native([string]$Executable, [string[]]$Arguments) {
    & $Executable @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Executable failed (exit $LASTEXITCODE)." }
}
function Kube { Invoke-Native kubectl (@('--context', $context, '-n', $namespace) + $args) }
function Helm-Local { Invoke-Native helm (@('--kube-context', $context, '-n', $namespace) + $args) }
function Get-History {
    $entries = Helm-Local history $release -o json | ConvertFrom-Json
    foreach ($entry in $entries) { $entry }
}
function Get-DeployedRevision {
    $entry = Get-History | Where-Object { $_.status -eq 'deployed' } | Select-Object -Last 1
    if ($null -eq $entry) { throw 'No deployed Helm revision found.' }
    [int]$entry.revision
}
function Check-Healthy([string]$ExpectedImage) {
    Kube rollout status "deployment/$release" --timeout=180s
    $deployment = Kube get deployment $release -o json | ConvertFrom-Json
    $container = $deployment.spec.template.spec.containers | Where-Object { $_.name -eq 'app' }
    if ($container.image -ne $ExpectedImage -or $deployment.status.readyReplicas -ne 2 -or $deployment.status.updatedReplicas -ne 2) {
        throw 'Deployment image or readiness did not match the expected state.'
    }
    $healthCode = "import json,urllib.request; d=json.load(urllib.request.urlopen('http://devops-platform/health',timeout=10)); assert d['status']=='healthy' and d['dependencies']['database']=='ok' and d['dependencies']['redis']=='ok'; print('HTTP health: database and redis OK')"
    Invoke-Native kubectl @('--context', $context, '-n', $namespace, 'exec', "deployment/$release", '--', 'python', '-c', $healthCode)
    Write-Host "PASS: $ExpectedImage has two healthy replicas" -ForegroundColor Green
}

Get-Command kubectl, helm, docker -ErrorAction Stop | Out-Null
$deployment = Kube get deployment $release -o json | ConvertFrom-Json
$container = $deployment.spec.template.spec.containers | Where-Object { $_.name -eq 'app' }
$originalImage = $container.image
if ($originalImage -notmatch '^devops-platform:local(-cd-[a-f0-9]+)?$' -or $container.imagePullPolicy -ne 'Never' -or $deployment.spec.replicas -ne 2) {
    throw 'Expected the dedicated two-replica local release with imagePullPolicy Never. No changes made.'
}
$originalRevision = Get-DeployedRevision
$latest = Get-History | Select-Object -Last 1
if ([int]$latest.revision -ne $originalRevision) { throw 'Latest Helm revision is not deployed. Inspect Helm history before running.' }
Check-Healthy $originalImage

# Retag the current local image to simulate a distinct, known-good release without modifying code.
Invoke-Native docker @('tag', $originalImage, $goodImage)
$restoreRevision = $originalRevision
$restoreImage = $originalImage
$completed = $false
try {
    Helm-Local upgrade $release $chart --reuse-values --set "image.tag=$goodTag" --wait --timeout 3m
    Check-Healthy $goodImage
    $restoreRevision = Get-DeployedRevision
    $restoreImage = $goodImage
    if ($restoreRevision -le $originalRevision) { throw 'Healthy upgrade did not create a new Helm revision.' }
    Write-Host "PASS: healthy upgrade recorded revision $restoreRevision" -ForegroundColor Green

    # A unique nonexistent tag with pull policy Never should fail readiness, not remove the healthy pods.
    Write-Host "Testing intentionally unavailable image $badImage (expected Helm failure)" -ForegroundColor Yellow
    $upgradeFailed = $false
    try {
        Helm-Local upgrade $release $chart --reuse-values --set "image.tag=$badTag" --wait --timeout 60s
    } catch {
        $upgradeFailed = $true
        Write-Host 'Expected failed upgrade; inspecting the attempted pods.'
    }
    if (-not $upgradeFailed) { throw 'Unavailable-image upgrade unexpectedly succeeded.' }
    $failed = Get-History | Select-Object -Last 1
    if ($failed.status -ne 'failed' -or [int]$failed.revision -le $restoreRevision) { throw 'Expected a new failed Helm revision.' }
    $pods = Kube get pods -l "app=$release" -o json | ConvertFrom-Json
    $blocked = @($pods.items | Where-Object {
        @($_.spec.containers | Where-Object { $_.image -eq $badImage }).Count -gt 0 -and
        @($_.status.containerStatuses | Where-Object { $_.state.waiting.reason -in @('ErrImageNeverPull','ImagePullBackOff','ErrImagePull') }).Count -gt 0
    })
    if ($blocked.Count -eq 0) { throw 'Failed upgrade was not confirmed to be an unavailable-image test.' }
    Write-Host "PASS: failed revision $($failed.revision) recorded with an unavailable image" -ForegroundColor Green

    # Restore the exact successful revision, rather than assuming previous revision number.
    Helm-Local rollback $release $restoreRevision --wait --timeout 3m
    Check-Healthy $restoreImage
    $rolledBack = Get-DeployedRevision
    if ($rolledBack -le [int]$failed.revision) { throw 'Rollback did not create a new deployed revision.' }
    Write-Host "PASS: rollback to revision $restoreRevision produced healthy revision $rolledBack" -ForegroundColor Green
    $completed = $true
} finally {
    if (-not $completed) {
        Write-Warning "Rehearsal stopped. Attempting to restore known healthy revision $restoreRevision."
        Helm-Local rollback $release $restoreRevision --wait --timeout 3m
        Check-Healthy $restoreImage
    }
}
Helm-Local history $release
Write-Host 'Local CD upgrade and rollback rehearsal passed.'
