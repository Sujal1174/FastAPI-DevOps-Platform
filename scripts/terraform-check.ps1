[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$source = Join-Path $root 'terraform'
Get-Command docker -ErrorAction Stop | Out-Null

# Same Terraform version and validation commands as the existing CI workflow.
# Copy only source files into temporary container storage; never initialize the remote backend.
$commands = @'
set -eu
mkdir -p /tmp/terraform-check
cp /source/*.tf /tmp/terraform-check/
cd /tmp/terraform-check
terraform version
terraform fmt -check -recursive -diff
terraform init -backend=false -input=false
terraform validate
'@
$commands = $commands.Replace("`r`n", "`n")
& docker run --rm --mount "type=bind,source=$source,target=/source,readonly" `
    --entrypoint sh hashicorp/terraform:1.17.2 -ec $commands
if ($LASTEXITCODE -ne 0) { throw "Terraform checks failed (exit $LASTEXITCODE)." }
Write-Host 'PASS: Terraform formatting, backend-free initialization and validation' -ForegroundColor Green
