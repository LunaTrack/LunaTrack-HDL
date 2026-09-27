$ErrorActionPreference = 'Stop'
$regressionLog = Join-Path $PSScriptRoot '../logic/build/build_regression.log'
& (Join-Path $PSScriptRoot 'run_regression.ps1') *> $regressionLog
& (Join-Path $PSScriptRoot 'prepare_logic.ps1')
& (Join-Path $PSScriptRoot 'map_logic.ps1')
& (Join-Path $PSScriptRoot 'fit_timing_batch.ps1') -RegressionLog $regressionLog
