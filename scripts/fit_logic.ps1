param([int]$Seed = 666)
$ErrorActionPreference = 'Stop'
$workspaceDir = Split-Path -Parent $PSScriptRoot
Push-Location (Join-Path $workspaceDir 'logic')
try {
    & 'C:\Users\user\Desktop\AGM_MCU\pio\AgRV_pio\packages\tool-agrv_logic\bin\af_cmd.bat' -B --batch --mode NATIVE -X "set SEED $Seed" -X 'set QUARTUS_SDC true' --retry 1 -X 'set FITTING timing_more' -X 'set EFFORT highest' -X 'set HOLDX aggressive' -X 'set SKEW boosted' -X 'set SKOPE all' -X 'set TUNING sharpest'
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}
finally { Pop-Location }
