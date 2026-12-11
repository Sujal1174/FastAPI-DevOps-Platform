[CmdletBinding()]
param([pscredential]$GrafanaCredential)

$ErrorActionPreference = 'Stop'
if ($null -eq $GrafanaCredential) {
    $GrafanaCredential = New-Object System.Management.Automation.PSCredential('admin', (ConvertTo-SecureString 'admin' -AsPlainText -Force))
}
function Assert-Check($Condition, [string]$Message) {
    if (-not $Condition) { throw "FAIL: $Message" }
    Write-Host "PASS: $Message" -ForegroundColor Green
}

$prometheus = 'http://localhost:9090'
$grafana = 'http://localhost:3000'
$jaeger = 'http://localhost:16686'
$api = 'http://localhost:8000'
$credential = $GrafanaCredential.GetNetworkCredential()
$basic = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("$($GrafanaCredential.UserName):$($credential.Password)"))
$grafanaHeaders = @{ Authorization = "Basic $basic" }

function Query-Prometheus([string]$Query, [string]$Base = $prometheus, [hashtable]$Headers = @{}) {
    $encoded = [Uri]::EscapeDataString($Query)
    Invoke-RestMethod -Uri "$Base/api/v1/query?query=$encoded" -Headers $Headers -TimeoutSec 10
}

$upQuery = 'up{job="devops-platform-api"}'
$up = Query-Prometheus $upQuery
Assert-Check ($up.status -eq 'success' -and @($up.data.result | Where-Object { $_.value[1] -eq '1' }).Count -gt 0) 'Prometheus is scraping the API'

# Query through Grafana, not directly from Prometheus, to check the provisioned data source.
$dashboard = Invoke-RestMethod -Uri "$grafana/api/dashboards/uid/devops-api-overview" -Headers $grafanaHeaders -TimeoutSec 10
Assert-Check ($dashboard.dashboard.uid -eq 'devops-api-overview' -and $dashboard.dashboard.panels.Count -eq 4) 'Grafana dashboard contains four provisioned panels'
$proxy = Query-Prometheus $upQuery "$grafana/api/datasources/proxy/uid/devops-prometheus" $grafanaHeaders
Assert-Check ($proxy.status -eq 'success' -and @($proxy.data.result | Where-Object { $_.value[1] -eq '1' }).Count -gt 0) 'Grafana data source can query Prometheus'

# Generate a read-only database lookup through a deliberate invalid login, with a unique trace ID.
$traceId = [guid]::NewGuid().ToString('N')
$spanId = [guid]::NewGuid().ToString('N').Substring(0, 16)
$traceHeaders = @{ traceparent = "00-$traceId-$spanId-01" }
$status = 0
try {
    $response = Invoke-WebRequest -Uri "$api/auth/token" -Method POST -Headers $traceHeaders `
        -ContentType 'application/x-www-form-urlencoded' -Body @{username = "observability-$traceId"; password = 'invalid-local-smoke-password'} `
        -UseBasicParsing -TimeoutSec 10
    $status = [int]$response.StatusCode
} catch {
    if ($null -eq $_.Exception.Response) { throw }
    $status = [int]$_.Exception.Response.StatusCode
}
Assert-Check ($status -eq 401) 'Generated expected HTTP 401 on a database-backed endpoint'

$trace = $null
for ($attempt = 1; $attempt -le 20; $attempt++) {
    try {
        $response = Invoke-RestMethod -Uri "$jaeger/api/traces/$traceId" -TimeoutSec 5
        if (@($response.data | Where-Object { $_.traceID -eq $traceId }).Count -gt 0) {
            $trace = $response.data | Where-Object { $_.traceID -eq $traceId } | Select-Object -First 1
            if ($trace.spans.Count -gt 1) { break }
        }
    } catch {
        if ($null -eq $_.Exception.Response -or [int]$_.Exception.Response.StatusCode -ne 404) { throw }
    }
    Start-Sleep -Seconds 2
}
Assert-Check ($null -ne $trace -and $trace.spans.Count -gt 1) 'Jaeger received the exact generated request trace'
$httpSpans = @($trace.spans | Where-Object { $_.operationName -match '/auth/token' })
$sqlSpans = @($trace.spans | Where-Object { @($_.tags | Where-Object { $_.key -in @('db.system','db.system.name') -and $_.value -match 'postgresql|postgres' }).Count -gt 0 })
Assert-Check ($httpSpans.Count -gt 0) 'Trace contains the HTTP endpoint span'
Assert-Check ($sqlSpans.Count -gt 0) 'Trace contains a PostgreSQL span'

# Wait for a scrape to contain the actual API metric families.
$traffic = $null
$latency = $null
for ($attempt = 1; $attempt -le 15; $attempt++) {
    $traffic = Query-Prometheus 'sum(http_requests_total{job="devops-platform-api",handler="/auth/token"})'
    $latency = Query-Prometheus 'sum(http_request_duration_seconds_bucket{job="devops-platform-api",handler="/auth/token",le="+Inf"})'
    if ($traffic.data.result.Count -gt 0 -and $latency.data.result.Count -gt 0) { break }
    Start-Sleep -Seconds 2
}
Assert-Check ($traffic.status -eq 'success' -and $traffic.data.result.Count -gt 0) 'Prometheus contains HTTP request counters'
Assert-Check ($latency.status -eq 'success' -and $latency.data.result.Count -gt 0) 'Prometheus contains HTTP latency histogram buckets'
Write-Host "Trace: $jaeger/trace/$traceId"
Write-Host 'Observability smoke checks passed.'
