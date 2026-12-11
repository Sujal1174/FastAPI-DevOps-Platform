[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$suffix = [guid]::NewGuid().ToString('N').Substring(0, 12)
$network = "devops-ci-$suffix"
$database = "devops-ci-postgres-$suffix"
$networkCreated = $false
$databaseStarted = $false

function Invoke-Docker {
    & docker @args
    if ($LASTEXITCODE -ne 0) {
        throw "Docker command failed (exit $LASTEXITCODE): $($args[0])"
    }
}

# Match the existing CI lint, migration and test steps against disposable Postgres.
$testCommands = @'
set -eu
mkdir -p /tmp/ci
cp -R /source/app /tmp/ci/app
cp /source/.coveragerc /tmp/ci/.coveragerc
cd /tmp/ci
python -m pip install --no-cache-dir -r app/requirements-dev.txt
flake8 app/ --max-line-length=100 --exclude=app/tests,app/migrations
cd app
alembic upgrade head
alembic check
cd ..
pytest app/tests/ -v --cov=app --cov-report=term-missing --cov-fail-under=85
'@
$testCommands = $testCommands.Replace("`r`n", "`n")

try {
    Invoke-Docker network create $network | Out-Null
    $networkCreated = $true
    Invoke-Docker run --detach --rm --name $database --network $network --network-alias postgres `
        -e POSTGRES_USER=devops -e POSTGRES_PASSWORD=devops -e POSTGRES_DB=devopsdb `
        postgres:16-alpine | Out-Null
    $databaseStarted = $true

    $ready = $false
    for ($attempt = 1; $attempt -le 60; $attempt++) {
        & docker exec $database pg_isready -h 127.0.0.1 -U devops -d devopsdb | Out-Null
        if ($LASTEXITCODE -eq 0) { $ready = $true; break }
        Start-Sleep -Seconds 2
    }
    if (-not $ready) { throw 'Isolated PostgreSQL did not become ready.' }
    Write-Host 'PASS: disposable PostgreSQL is ready' -ForegroundColor Green

    Invoke-Docker run --rm --network $network `
        --mount "type=bind,source=$root,target=/source,readonly" `
        -e DATABASE_URL=postgresql://devops:devops@postgres:5432/devopsdb `
        python:3.12-slim sh -ec $testCommands

    Write-Host 'PASS: local CI lint, migrations and tests (coverage >= 85%)' -ForegroundColor Green
} finally {
    if ($databaseStarted) {
        & docker stop $database | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-Warning "Check disposable container $database." }
    }
    if ($networkCreated) {
        & docker network rm $network | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-Warning "Check disposable network $network." }
    }
}
