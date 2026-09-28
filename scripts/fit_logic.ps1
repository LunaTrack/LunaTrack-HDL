param(
    [int]$Seed = 666,
    [string]$AgmToolPath = ''
)
$ErrorActionPreference = 'Stop'
$workspaceDir = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'resolve_tool.ps1')
$AgmToolPath = Resolve-ExternalToolPath -Path $AgmToolPath -EnvironmentVariable 'AGM_TOOL_PATH' -CommandNames @('af_cmd.bat', 'af_cmd') -DisplayName 'AGM af_cmd'
Push-Location (Join-Path $workspaceDir 'logic')
try {
    & $AgmToolPath -B --batch --mode NATIVE -X "set SEED $Seed" -X 'set QUARTUS_SDC true' --retry 3 -X 'set FITTING timing_more' -X 'set EFFORT highest' -X 'set HOLDX aggressive' -X 'set SKEW boosted' -X 'set SKOPE all' -X 'set TUNING sharpest'
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}
finally { Pop-Location }
