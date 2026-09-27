# Source-only simulation of the new shared modules; no synthesis or mapping.
$ErrorActionPreference = 'Stop'
$workspaceDir = Split-Path -Parent $PSScriptRoot
$outDir = Join-Path $workspaceDir 'logic/build/sim/entropy3'
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$rice = Join-Path $workspaceDir 'logic/rtl/rice.sv'
$packer = Join-Path $workspaceDir 'logic/rtl/bitpacker.sv'
$fixtureDir = Join-Path $outDir 'fixtures'
& python (Join-Path $workspaceDir 'logic/sim/export_entropy_fixtures.py') $workspaceDir $fixtureDir
if ($LASTEXITCODE -ne 0) { throw 'Image fixture export failed' }
$flatPath = Join-Path $outDir 'tb_entropy3.flat.v'
$vvpPath = Join-Path $outDir 'tb_entropy3.vvp'
foreach ($path in @($flatPath, $vvpPath)) {
    if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
}
$sv2v = Join-Path $workspaceDir 'tools/sv2v.exe'
$common = Join-Path $workspaceDir 'logic/rtl/common.sv'
$ramModel = Join-Path $workspaceDir 'logic/sim/alta_ram9k_icarus.sv'
$testbench = Join-Path $workspaceDir 'logic/sim/tb_entropy3_pipeline.sv'
$flat = & $sv2v --exclude=SeverityTask -DENTROPY3_SIM_CHECKS --top=TB_ENTROPY3_PIPELINE $common $ramModel $rice $packer $testbench 2> (Join-Path $outDir 'sv2v.stderr.log')
if ($LASTEXITCODE -ne 0) { throw "Entropy sv2v conversion failed; see $outDir/sv2v.stderr.log" }
[IO.File]::WriteAllText($flatPath, '`timescale 1ns/1ps' + [Environment]::NewLine + ($flat -join [Environment]::NewLine), $utf8NoBom)
& iverilog -g2012 -s TB_ENTROPY3_PIPELINE -o $vvpPath $flatPath
if ($LASTEXITCODE -ne 0) { throw 'Entropy test compilation failed' }
& vvp $vvpPath "+FIXTURE_DIR=$($fixtureDir.Replace('\', '/'))"
if ($LASTEXITCODE -ne 0) { throw 'Entropy simulation failed' }
