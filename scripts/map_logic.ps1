$ErrorActionPreference = 'Stop'
$workspaceDir = Split-Path -Parent $PSScriptRoot
$rtlDir = Join-Path $workspaceDir 'logic/rtl'
$logicDir = Join-Path $workspaceDir 'logic'
$sv2v = Join-Path $workspaceDir 'tools/sv2v.exe'
$yosys = 'C:\Users\user\Desktop\AGM_MCU\pio\AgRV_pio\packages\tool-agrv_logic\map\bin\yosys.exe'
Push-Location $logicDir
try {
    # PowerShell's native `>` redirection can emit UTF-16LE.  Yosys reads the
    # generated Verilog as bytes, so write sv2v text explicitly as UTF-8.
    $sv2vArgs = @(
        (Join-Path $rtlDir 'common.sv'),
        (Join-Path $rtlDir 'main.sv'),
        (Join-Path $rtlDir 'dvp.sv'),
        (Join-Path $rtlDir 'spatial_dpcm.sv'),
        (Join-Path $rtlDir 'tdp256x2.sv'),
        (Join-Path $rtlDir 'rice.sv'),
        (Join-Path $rtlDir 'bitpacker.sv'),
        (Join-Path $rtlDir 'clock_cdc.sv'),
        (Join-Path $rtlDir 'pipeline.sv'),
        (Join-Path $rtlDir 'ahb_mem16x3_master.sv')
    )
    $sv2vText = & $sv2v @sv2vArgs
    $sv2vExitCode = $LASTEXITCODE
    [System.IO.File]::WriteAllText(
        (Join-Path $logicDir 'build/gen.v'),
        ($sv2vText -join [Environment]::NewLine),
        (New-Object System.Text.UTF8Encoding($false))
    )
    if ($sv2vExitCode -ne 0) { exit $sv2vExitCode }
    & $yosys -TQd -v 1 -L 'alta_logs/map.log' -p 'tcl ../scripts/map_design.tcl'
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}
finally { Pop-Location }
