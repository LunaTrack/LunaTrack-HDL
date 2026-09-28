param(
    [Parameter(Mandatory=$true)][int]$Seed,
    [string]$ResultTag = '',
    [ValidateRange(0, 100)][int]$Retry = 3,
    [string]$AgmToolPath = ''
)
$ErrorActionPreference = 'Stop'
$workspaceDir = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'resolve_tool.ps1')
$AgmToolPath = Resolve-ExternalToolPath -Path $AgmToolPath -EnvironmentVariable 'AGM_TOOL_PATH' -CommandNames @('af_cmd.bat', 'af_cmd') -DisplayName 'AGM af_cmd'
$resultName = "seed_{0}" -f $Seed
if ($ResultTag -ne '') {
    $resultName = "{0}_{1}" -f $resultName, $ResultTag
}
$resultDir = Join-Path $workspaceDir ("logic/build/{0}" -f $resultName)
# AGM receives RESULT_DIR through a Tcl command. Use Tcl-safe separators so
# Windows backslashes are not interpreted as escape characters by af_cmd.
$resultDirForAgm = $resultDir.Replace('\', '/')
Push-Location (Join-Path $workspaceDir 'logic')
try {
    & $AgmToolPath -B --batch --mode NATIVE -X "set SEED $Seed" -X "set RESULT_DIR $resultDirForAgm" -X 'set QUARTUS_SDC true' --retry $Retry -X 'set FITTING timing_more' -X 'set EFFORT highest' -X 'set HOLDX aggressive' -X 'set SKEW boosted' -X 'set SKOPE all' -X 'set TUNING sharpest'
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}
finally { Pop-Location }
