# Exhaustive actual-ROM quantizer simulation, including independent reconstruction.
$ErrorActionPreference = 'Stop'
$workspaceDir = Split-Path -Parent $PSScriptRoot
$outDir = Join-Path $workspaceDir 'logic/build/sim/dpcm_quant'
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$match = [regex]::Match([IO.File]::ReadAllText((Join-Path $workspaceDir 'logic/rtl/spatial_dpcm.sv')), '(?ms)^module DPCM_QUANT\(.*?^endmodule\b')
if (!$match.Success) { throw 'DPCM_QUANT was not found' }
$utf8 = New-Object System.Text.UTF8Encoding($false)
$modulePath = Join-Path $outDir 'dpcm_quant.snapshot.sv'
$flatPath = Join-Path $outDir 'tb_dpcm_quant.flat.v'
$vvpPath = Join-Path $outDir 'tb_dpcm_quant.vvp'
[IO.File]::WriteAllText($modulePath, $match.Value, $utf8)
$flat = & (Join-Path $workspaceDir 'tools/sv2v.exe') --exclude=SeverityTask --top=TB_DPCM_QUANT (Join-Path $workspaceDir 'logic/rtl/common.sv') (Join-Path $workspaceDir 'logic/sim/alta_ram9k_icarus.sv') $modulePath (Join-Path $workspaceDir 'logic/sim/tb_dpcm_quant.sv') 2> (Join-Path $outDir 'sv2v.stderr.log')
if ($LASTEXITCODE -ne 0) { throw "Quantizer sv2v failed; see $outDir/sv2v.stderr.log" }
[IO.File]::WriteAllText($flatPath, '`timescale 1ns/1ps' + [Environment]::NewLine + ($flat -join [Environment]::NewLine), $utf8)
& iverilog -g2012 -s TB_DPCM_QUANT -o $vvpPath $flatPath
if ($LASTEXITCODE -ne 0) { throw 'Quantizer compilation failed' }
& vvp $vvpPath
if ($LASTEXITCODE -ne 0) { throw 'Quantizer simulation failed' }
