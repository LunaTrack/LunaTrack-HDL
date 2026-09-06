$ErrorActionPreference = 'Stop'
& (Join-Path $PSScriptRoot 'run_regression.ps1')
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
