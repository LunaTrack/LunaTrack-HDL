param(
    [string]$OutputDir = '',
    [string]$RtlDirectory = '',
    [string]$YosysPath = ''
)
$ErrorActionPreference = 'Stop'
$workspaceDir = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'resolve_tool.ps1')
$rtlDir = if ($RtlDirectory) { [IO.Path]::GetFullPath($RtlDirectory) } else { Join-Path $workspaceDir 'logic/rtl' }
$logicDir = Join-Path $workspaceDir 'logic'
$sv2v = Join-Path $workspaceDir 'tools/sv2v.exe'
$YosysPath = Resolve-ExternalToolPath -Path $YosysPath -EnvironmentVariable 'YOSYS_PATH' -CommandNames @('yosys.exe', 'yosys') -DisplayName 'Yosys'
$yosys = $YosysPath
$utf8 = New-Object Text.UTF8Encoding($false)
if (!$OutputDir) { $OutputDir = $logicDir }
$OutputDir = [IO.Path]::GetFullPath($OutputDir)
New-Item -ItemType Directory -Force -Path $OutputDir, (Join-Path $OutputDir 'build'), (Join-Path $OutputDir 'alta_logs') | Out-Null
if ($OutputDir -ne $logicDir) {
    foreach ($file in @('board.v', 'facial_v2.v', 'board.pre_map.asf', 'board.post_map.asf')) {
        Copy-Item -LiteralPath (Join-Path $logicDir $file) -Destination (Join-Path $OutputDir $file) -Force
    }
}
$head = (& git -C $workspaceDir rev-parse HEAD).Trim()
if ($LASTEXITCODE -ne 0) { throw 'Cannot identify source revision' }
$names = @('common.sv','sdp8x1024.sv','dvp.sv','spatial_dpcm.sv',
    'rice.sv','bitpacker.sv','ahb_mem32_pipeline.sv','main.sv')
$defines = @()
$sources = @($names | ForEach-Object { Join-Path $rtlDir $_ })
Push-Location $OutputDir
try {
    $flat = & $sv2v --top=MAIN @defines @sources 2> 'alta_logs/sv2v.stderr.log'
    if ($LASTEXITCODE -ne 0) { throw 'sv2v failed' }
    if (!$flat) { throw 'sv2v produced no RTL' }
    [IO.File]::WriteAllText((Join-Path $OutputDir 'build/gen.v'), ($flat -join "`n"), $utf8)
    $tcl = 'set argv [list "@set RETIMING 100" "board.v" "facial_v2.v" "build/gen.v"]' + "`n" +
        'source {' + (Join-Path $logicDir 'af_map.tcl').Replace('\','/') + '}' + "`n"
    [IO.File]::WriteAllText((Join-Path $OutputDir 'build/map_current.tcl'), $tcl, $utf8)
    $manifest = [ordered]@{
         source_commit = $head;
        retiming = 100; top = 'board'; generated_at = (Get-Date -Format o);
        sv2v_defines = $defines;
        mapping_script_sha256 = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash;
        sv2v_version = (& $sv2v --version) -join ' ';
        yosys_version = (& $yosys -V) -join ' ';
        inputs = @((@($sources) + @('board.v','facial_v2.v', (Join-Path $workspaceDir 'board.ve'),
            (Join-Path $logicDir 'af_map.tcl'))) | ForEach-Object {
                @{path = $_; sha256 = (Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash}
            })
    }
    $manifest | ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 'build/mapping_manifest.json'
    & $yosys -TQd -v 1 -L 'alta_logs/map.log' -p 'tcl build/map_current.tcl'
    if ($LASTEXITCODE -ne 0) { throw 'AGM mapping failed; see alta_logs/map.log' }
    if (Select-String -LiteralPath 'alta_logs/map.log' -Pattern '^\s+\d+\s+\$mem' -Quiet) {
        throw 'Mapping left unresolved memory cells; LUT/FF statistics are incomplete'
    }
    Write-Host "MAPPING PASS: $OutputDir (fit was not run)"
}
finally { Pop-Location }
