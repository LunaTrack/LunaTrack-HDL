# Run the complete vendor-M9K simulation and exact codec-stream regression.
# Invoke from any directory:
#   powershell -ExecutionPolicy Bypass -File scripts/run_regression.ps1

$ErrorActionPreference = 'Stop'
$workspaceDir = Split-Path -Parent $PSScriptRoot
$srcDir = Join-Path $workspaceDir 'logic/rtl'
$simDir = Join-Path $workspaceDir 'logic/sim'
$sv2v = Join-Path $workspaceDir 'tools/sv2v.exe'
$model = Join-Path $simDir 'alta_ram9k_icarus.sv'
$outDir = Join-Path $workspaceDir 'logic/build/sim'
$image = Join-Path $workspaceDir 'testdata/pgm/left_eye.hex'
$reference = Join-Path $workspaceDir 'testdata/pgm/left_eye.reference.json'
$stream = Join-Path $workspaceDir 'testdata/pgm/left_eye.endtoend.txt'
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

Push-Location $srcDir
try {
    & $sv2v common.sv tdp256x2.sv (Join-Path $simDir 'tb_m9k_layout.sv') > (Join-Path $outDir 'tb_m9k_layout_flat.v')
    & iverilog -g2012 -s TB_M9K_LAYOUT -o (Join-Path $outDir 'tb_m9k_layout_agm.vvp') (Join-Path $outDir 'tb_m9k_layout_flat.v')
    & vvp (Join-Path $outDir 'tb_m9k_layout_agm.vvp')

    & $sv2v -DAGM_RAM9K_SIM common.sv $model tdp256x2.sv ahb_mem16x3_master.sv (Join-Path $simDir 'tb_ahb_direct.sv') > (Join-Path $outDir 'tb_ahb_direct_agm_flat.v')
    & iverilog -g2012 -s TB_AHB_DIRECT -o (Join-Path $outDir 'tb_ahb_direct_agm.vvp') (Join-Path $outDir 'tb_ahb_direct_agm_flat.v')
    & vvp (Join-Path $outDir 'tb_ahb_direct_agm.vvp')

    & $sv2v common.sv $model tdp256x2.sv dvp.sv spatial_dpcm.sv rice.sv bitpacker.sv clock_cdc.sv ahb_mem16x3_master.sv (Join-Path $simDir 'tb_end_to_end_agm.sv') > (Join-Path $outDir 'tb_end_to_end_agm_flat.v')
    & iverilog -g2012 -s TB_END_TO_END_AGM -o (Join-Path $outDir 'tb_end_to_end_agm.vvp') (Join-Path $outDir 'tb_end_to_end_agm_flat.v')
    & vvp (Join-Path $outDir 'tb_end_to_end_agm.vvp') "+IMAGE=$image" "+RTL=$stream"
}
finally {
    Pop-Location
}

node (Join-Path $simDir 'compare_stream.js') $stream $reference
