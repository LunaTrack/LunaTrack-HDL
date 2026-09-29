param(
    [string]$OutputDir = '',
    [string]$YosysPath = ''
)
$ErrorActionPreference = 'Stop'
$workspaceDir = Split-Path -Parent $PSScriptRoot
$logicDir = Join-Path $workspaceDir 'logic'
$outDir = if ($OutputDir) {
    [IO.Path]::GetFullPath($OutputDir)
} else {
    Join-Path $logicDir 'build/headless_test'
}
if (!(Test-Path -LiteralPath (Join-Path $outDir 'build/gen.v'))) {
    & (Join-Path $PSScriptRoot 'prepare_headless_logic.ps1') -OutputDir $outDir
    if ($LASTEXITCODE -ne 0) { throw 'headless RTL preparation failed' }
}
. (Join-Path $PSScriptRoot 'resolve_tool.ps1')
$YosysPath = Resolve-ExternalToolPath -Path $YosysPath -EnvironmentVariable 'YOSYS_PATH' -CommandNames @('yosys.exe', 'yosys') -DisplayName 'Yosys'
$utf8NoBom = New-Object Text.UTF8Encoding($false)
Push-Location $outDir
try {
    $tcl = 'set argv [list "@set RETIMING 100" "board.v" "build/gen.v"]' + "`n" +
        'source {' + (Join-Path $logicDir 'af_map.tcl').Replace('\','/') + '}' + "`n"
    [IO.File]::WriteAllText((Join-Path $outDir 'build/map_current.tcl'), $tcl, $utf8NoBom)
    & $YosysPath -TQd -v 1 -L 'alta_logs/map.log' -p 'tcl build/map_current.tcl'
    if ($LASTEXITCODE -ne 0) { throw 'headless AGM mapping failed; see alta_logs/map.log' }
    Write-Host "HEADLESS MAPPING PASS: $outDir"
}
finally {
    Pop-Location
}
