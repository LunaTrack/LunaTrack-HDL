param(
    [int]$Seed = 777,
    [ValidateRange(0, 100)][int]$Retry = 1,
    [string]$MapDirectory = '',
    [string]$OutputDirectory = '',
    [string]$AgmToolPath = ''
)
$ErrorActionPreference = 'Stop'
$workspaceDir = Split-Path -Parent $PSScriptRoot
$logicDir = Join-Path $workspaceDir 'logic'
$mapDir = if ($MapDirectory) {
    [IO.Path]::GetFullPath($MapDirectory)
} else {
    Join-Path $logicDir 'build/headless_test'
}
$fitDir = if ($OutputDirectory) {
    [IO.Path]::GetFullPath($OutputDirectory)
} else {
    Join-Path $logicDir 'build/headless_test_fit'
}
. (Join-Path $PSScriptRoot 'resolve_tool.ps1')
$AgmToolPath = Resolve-ExternalToolPath -Path $AgmToolPath -EnvironmentVariable 'AGM_TOOL_PATH' -CommandNames @('af_cmd.bat', 'af_cmd') -DisplayName 'AGM af_cmd'
$utf8NoBom = New-Object Text.UTF8Encoding($false)
New-Item -ItemType Directory -Force -Path $fitDir, (Join-Path $fitDir 'build') | Out-Null

$inputs = @(
    'board.vqm', 'board.proj', 'board.sdc', 'board.vex', 'board.asf',
    'board.pre.asf', 'board.post.asf', 'af_ip.tcl', 'af_run.tcl',
    'board.v', 'facial_v2.v'
)
foreach ($name in $inputs) {
    $source = if ($name -eq 'board.vqm') {
        Join-Path $mapDir $name
    } else {
        Join-Path $logicDir $name
    }
    if (!(Test-Path -LiteralPath $source)) {
        throw "Missing headless fit input: $source"
    }
    Copy-Item -LiteralPath $source -Destination (Join-Path $fitDir $name) -Force
}
$genSource = Join-Path $mapDir 'build/gen.v'
if (!(Test-Path -LiteralPath $genSource)) { throw "Missing headless generated RTL: $genSource" }
Copy-Item -LiteralPath $genSource -Destination (Join-Path $fitDir 'build/gen.v') -Force

$resultDir = $fitDir.Replace('\', '/')
$fitConfig = [ordered]@{
    seed = $Seed
    retry = $Retry
    map_directory = $mapDir
    output_directory = $fitDir
    production_board_bin_untouched = $true
}
[IO.File]::WriteAllText(
    (Join-Path $fitDir 'fit_config.json'),
    ($fitConfig | ConvertTo-Json),
    $utf8NoBom
)

Push-Location $fitDir
try {
    & $AgmToolPath -B --batch --mode NATIVE `
        -X "set SEED $Seed" `
        -X "set RESULT_DIR $resultDir" `
        -X 'set QUARTUS_SDC true' `
        --retry $Retry `
        -X 'set FITTING timing_more' `
        -X 'set EFFORT highest' `
        -X 'set HOLDX aggressive' `
        -X 'set SKEW boosted' `
        -X 'set SKOPE all' `
        -X 'set TUNING sharpest'
    if ($LASTEXITCODE -ne 0) { throw 'headless AGM fit failed' }
    # AGM can complete the fit and emit a binary even when a user timing
    # constraint is negative. Treat this message as completion only; callers
    # must inspect alta_logs/fmax.rpt before considering the image qualified.
    Write-Host "HEADLESS FIT COMPLETE: $fitDir"
}
finally {
    Pop-Location
}
