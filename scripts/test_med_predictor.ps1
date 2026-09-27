# Test the current MED stage independently, including border prediction.
$ErrorActionPreference = 'Stop'
$workspaceDir = Split-Path -Parent $PSScriptRoot
$outDir = Join-Path $workspaceDir 'logic/build/sim/med_predictor'
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$sourcePath = Join-Path $workspaceDir 'logic/rtl/spatial_dpcm.sv'
$match = [regex]::Match([IO.File]::ReadAllText($sourcePath), '(?ms)^module MED_PREDICTOR\(.*?^endmodule\b')
if (!$match.Success) { throw 'MED_PREDICTOR was not found in spatial_dpcm.sv' }
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$modulePath = Join-Path $outDir 'med_predictor.snapshot.sv'
$flatPath = Join-Path $outDir 'tb_med_predictor.flat.v'
$vvpPath = Join-Path $outDir 'tb_med_predictor.vvp'
foreach ($path in @($flatPath, $vvpPath)) {
    if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
}
[IO.File]::WriteAllText($modulePath, $match.Value + [Environment]::NewLine, $utf8NoBom)
$sv2v = Join-Path $workspaceDir 'tools/sv2v.exe'
$common = Join-Path $workspaceDir 'logic/rtl/common.sv'
$testbench = Join-Path $workspaceDir 'logic/sim/tb_med_predictor.sv'
$flat = & $sv2v --exclude=SeverityTask --top=TB_MED_PREDICTOR $common $modulePath $testbench 2> (Join-Path $outDir 'sv2v.stderr.log')
$convertExit = $LASTEXITCODE
if ($convertExit -ne 0) { throw "sv2v failed ($convertExit); see $outDir/sv2v.stderr.log" }
# sv2v drops timescale directives; restore precision for post-NBA checks.
[IO.File]::WriteAllText($flatPath, '`timescale 1ns/1ps' + [Environment]::NewLine + ($flat -join [Environment]::NewLine), $utf8NoBom)
& iverilog -g2012 -s TB_MED_PREDICTOR -o $vvpPath $flatPath
if ($LASTEXITCODE -ne 0) { throw 'MED predictor test compilation failed' }
& vvp $vvpPath
if ($LASTEXITCODE -ne 0) { throw 'MED predictor simulation failed' }
