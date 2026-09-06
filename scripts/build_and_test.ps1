$ErrorActionPreference = 'Stop'
& (Join-Path $PSScriptRoot 'prepare_logic.ps1')
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& (Join-Path $PSScriptRoot 'map_logic.ps1')
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& (Join-Path $PSScriptRoot 'fit_logic.ps1')
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& (Join-Path $PSScriptRoot 'simulate.ps1')
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
