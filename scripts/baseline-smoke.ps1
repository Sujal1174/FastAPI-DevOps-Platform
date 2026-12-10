[CmdletBinding()]
param([switch]$Functional)

$ErrorActionPreference = 'Stop'
$api = 'http://localhost:8000'

function Assert-Check($Condition, [string]$Message) {
    if (-not $Condition) { throw "FAIL: $Message" }
    Write-Host "PASS: $Message" -ForegroundColor Green
}

function Request-Endpoint {
    param(
        [string]$Url,
        [int]$Expected = 200,
        [string]$Method = 'GET',
        [hashtable]$Headers = @{},
        $Body,
        [string]$ContentType = 'application/json'
    )
    $options = @{
        Uri = $Url; Method = $Method; Headers = $Headers
        UseBasicParsing = $true; TimeoutSec = 15; ErrorAction = 'Stop'
    }
    if ($null -ne $Body) {
        $options.Body = $Body
        $options.ContentType = $ContentType
    }
    $response = $null
    try {
        $response = Invoke-WebRequest @options
        $status = [int]$response.StatusCode
    } catch {
        if ($null -eq $_.Exception.Response) { throw }
        $status = [int]$_.Exception.Response.StatusCode
    }
    if ($status -ne $Expected) {
        throw "$Method $Url returned HTTP $status; expected $Expected"
    }
    return $response
}

function Get-Items([string]$Url, [hashtable]$Headers) {
    $parsed = (Request-Endpoint $Url -Headers $Headers).Content | ConvertFrom-Json
    # Normalize array output across Windows PowerShell 5.1 and PowerShell 7.
    foreach ($entry in $parsed) {
        if ($null -ne $entry) { $entry }
    }
}

$health = (Request-Endpoint "$api/health").Content | ConvertFrom-Json
Assert-Check ($health.status -eq 'healthy' -and $health.dependencies.database -eq 'ok' -and $health.dependencies.redis -eq 'ok') 'API, PostgreSQL and Redis health'
$null = Request-Endpoint "$api/docs"
Assert-Check $true 'Swagger UI responds'
$metrics = (Request-Endpoint "$api/metrics").Content
Assert-Check ($metrics -match '(?m)^# (HELP|TYPE) ') 'Prometheus-format API metrics'
$null = Request-Endpoint "$api/items" -Expected 401
Assert-Check $true 'Unauthenticated items request rejected'
$null = Request-Endpoint "$api/items" -Expected 401 -Headers @{Authorization = 'Bearer invalid-token'}
Assert-Check $true 'Invalid JWT rejected'

$grafana = (Request-Endpoint 'http://localhost:3000/api/health').Content | ConvertFrom-Json
Assert-Check ($grafana.database -eq 'ok') 'Grafana health'
$targets = (Request-Endpoint 'http://localhost:9090/api/v1/targets').Content | ConvertFrom-Json
foreach ($job in @('devops-platform-api', 'prometheus')) {
    $matches = @($targets.data.activeTargets | Where-Object { $_.labels.job -eq $job })
    Assert-Check ($targets.status -eq 'success' -and $matches.Count -gt 0 -and @($matches | Where-Object { $_.health -ne 'up' }).Count -eq 0) "Prometheus target $job is UP"
}
$null = Request-Endpoint 'http://localhost:16686/api/services'
Assert-Check $true 'Jaeger API responds'

if (-not $Functional) {
    Write-Host 'Read-only smoke checks passed. Use -Functional for authentication and item lifecycle checks.'
    return
}

# Only synthetic local data is created. The public API does not support deleting users.
$suffix = [guid]::NewGuid().ToString('N')
$username = "baseline-$suffix"
$password = [guid]::NewGuid().ToString('N')
$registration = @{ username = $username; password = $password } | ConvertTo-Json -Compress
$registered = (Request-Endpoint "$api/auth/register" -Method POST -Expected 201 -Body $registration).Content | ConvertFrom-Json
Assert-Check ($registered.username -eq $username -and $null -eq $registered.PSObject.Properties['hashed_password']) 'Register synthetic user without exposing password hash'
$null = Request-Endpoint "$api/auth/register" -Method POST -Expected 400 -Body $registration
Assert-Check $true 'Duplicate registration rejected'
$null = Request-Endpoint "$api/auth/token" -Method POST -Expected 401 -ContentType 'application/x-www-form-urlencoded' -Body @{username = $username; password = 'wrong-password'}
Assert-Check $true 'Incorrect password rejected'
$login = (Request-Endpoint "$api/auth/token" -Method POST -ContentType 'application/x-www-form-urlencoded' -Body @{username = $username; password = $password}).Content | ConvertFrom-Json
Assert-Check (-not [string]::IsNullOrWhiteSpace($login.access_token) -and $login.token_type -eq 'bearer') 'Login returns JWT'
$headers = @{Authorization = "Bearer $($login.access_token)"}
$listUrl = "$api/items?skip=0&limit=1000"
$itemId = $null
try {
    # Warm this exact cache key before each write; the next read should reflect the mutation.
    $before = @(Get-Items $listUrl $headers)
    Assert-Check ($before.Count -lt 1000) 'Catalog fits bounded local smoke-test page'
    $name = "baseline-item-$suffix"
    $item = (Request-Endpoint "$api/items" -Method POST -Expected 201 -Headers $headers -Body (@{name = $name; description = 'Synthetic baseline smoke test'} | ConvertTo-Json -Compress)).Content | ConvertFrom-Json
    $itemId = $item.id
    Assert-Check ($itemId -gt 0 -and $item.name -eq $name) 'Create item'
    $after = @(Get-Items $listUrl $headers)
    Assert-Check (@($after | Where-Object { $_.id -eq $itemId }).Count -eq 1) 'Read item after cached list is invalidated'
    $page = @(Get-Items "$api/items?skip=0&limit=1" $headers)
    Assert-Check ($page.Count -eq 1) 'Pagination limit respected'
    $null = Request-Endpoint "$api/items/$itemId" -Method DELETE -Expected 204 -Headers $headers
    $remaining = @(Get-Items $listUrl $headers)
    Assert-Check (@($remaining | Where-Object { $_.id -eq $itemId }).Count -eq 0) 'Deleted item absent from previously cached list'
    $itemId = $null
} finally {
    if ($null -ne $itemId) {
        try {
            $null = Request-Endpoint "$api/items/$itemId" -Method DELETE -Expected 204 -Headers $headers
        } catch { Write-Warning "Could not clean up synthetic item $itemId." }
    }
}
Write-Host 'Functional checks passed. A synthetic user and soft-deleted item remain in the local database.'
