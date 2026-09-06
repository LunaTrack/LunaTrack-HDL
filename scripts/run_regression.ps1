# Run the complete simulation and exact codec-stream regression.
# Invoke from any directory:
#   powershell -ExecutionPolicy Bypass -File scripts/run_regression.ps1

$ErrorActionPreference = 'Stop'
$workspaceDir = Split-Path -Parent $PSScriptRoot
$srcDir = Join-Path $workspaceDir 'logic/rtl'
$simDir = Join-Path $workspaceDir 'logic/sim'
$sv2v = Join-Path $workspaceDir 'tools/sv2v.exe'
$model = Join-Path $simDir 'alta_ram9k_icarus.sv'
$outDir = Join-Path $workspaceDir 'logic/build/sim'
$compare = Join-Path $simDir 'compare_stream.js'
$image0 = Join-Path $workspaceDir 'testdata/pgm/left_eye.hex'
$image1 = Join-Path $workspaceDir 'testdata/pgm/right_eye.hex'
$image2 = Join-Path $workspaceDir 'testdata/pgm/lower_face.hex'
$reference0 = Join-Path $workspaceDir 'testdata/pgm/left_eye.reference.json'
$reference1 = Join-Path $workspaceDir 'testdata/pgm/right_eye.reference.json'
$reference2 = Join-Path $workspaceDir 'testdata/pgm/lower_face.reference.json'

New-Item -ItemType Directory -Force -Path $outDir | Out-Null

# Native stdout redirection with Windows PowerShell's `>` can create UTF-16LE
# Verilog. Capture sv2v text and write it explicitly as UTF-8 without a BOM.
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Invoke-Sv2vFlat {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string[]]$Arguments
    )

    $flatPath = Join-Path $outDir ("{0}.flat.v" -f $Name)
    $stderrPath = Join-Path $outDir ("{0}.sv2v.stderr.log" -f $Name)
    foreach ($path in @($flatPath, $stderrPath)) {
        if (Test-Path -LiteralPath $path) {
            Remove-Item -LiteralPath $path -Force
        }
    }

    Write-Host ("[sv2v] {0}" -f $Name)
    $stdout = & $sv2v @Arguments 2> $stderrPath
    $exitCode = $LASTEXITCODE
    $text = $stdout -join [Environment]::NewLine
    [System.IO.File]::WriteAllText($flatPath, $text, $utf8NoBom)

    if ($exitCode -ne 0) {
        throw "sv2v failed for $Name with exit code $exitCode. See $stderrPath"
    }
    if (!(Test-Path -LiteralPath $flatPath) -or (Get-Item -LiteralPath $flatPath).Length -eq 0) {
        throw "sv2v produced no output for $Name"
    }
    return $flatPath
}

function Invoke-NativeRequired {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $false)][string[]]$Arguments = @()
    )

    Write-Host ("[{0}]" -f $Name)
    & $FilePath @Arguments
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        throw "$Name failed with exit code $exitCode"
    }
}

function Remove-Generated {
    param([Parameter(Mandatory = $true)][string[]]$Names)
    foreach ($name in $Names) {
        $path = Join-Path $outDir $name
        if (Test-Path -LiteralPath $path) {
            Remove-Item -LiteralPath $path -Force
        }
    }
}

Push-Location $srcDir
try {
    $flat = Invoke-Sv2vFlat -Name 'tb_m9k_layout' -Arguments @(
        'common.sv', 'tdp256x2.sv', (Join-Path $simDir 'tb_m9k_layout.sv')
    )
    $vvp = Join-Path $outDir 'tb_m9k_layout.vvp'
    Remove-Generated @('tb_m9k_layout.vvp')
    Invoke-NativeRequired -Name 'iverilog TB_M9K_LAYOUT' -FilePath 'iverilog' -Arguments @(
        '-g2012', '-s', 'TB_M9K_LAYOUT', '-o', $vvp, $flat
    )
    Invoke-NativeRequired -Name 'vvp TB_M9K_LAYOUT' -FilePath 'vvp' -Arguments @($vvp)

    $flat = Invoke-Sv2vFlat -Name 'tb_ahb_direct' -Arguments @(
        '-DAGM_RAM9K_SIM', 'common.sv', $model, 'tdp256x2.sv',
        'ahb_mem16x3_master.sv', (Join-Path $simDir 'tb_ahb_direct.sv')
    )
    $vvp = Join-Path $outDir 'tb_ahb_direct.vvp'
    Remove-Generated @('tb_ahb_direct.vvp')
    Invoke-NativeRequired -Name 'iverilog TB_AHB_DIRECT' -FilePath 'iverilog' -Arguments @(
        '-g2012', '-s', 'TB_AHB_DIRECT', '-P', 'TB_AHB_DIRECT.NWORDS=11000',
        '-o', $vvp, $flat
    )
    Invoke-NativeRequired -Name 'vvp TB_AHB_DIRECT' -FilePath 'vvp' -Arguments @($vvp)

    $flat = Invoke-Sv2vFlat -Name 'tb_ahb_throughput' -Arguments @(
        '-DAGM_RAM9K_SIM', 'common.sv', $model, 'tdp256x2.sv',
        'ahb_mem16x3_master.sv', (Join-Path $simDir 'tb_ahb_throughput.sv')
    )
    $vvp = Join-Path $outDir 'tb_ahb_throughput.vvp'
    Remove-Generated @('tb_ahb_throughput.vvp')
    Invoke-NativeRequired -Name 'iverilog TB_AHB_THROUGHPUT' -FilePath 'iverilog' -Arguments @(
        '-g2012', '-s', 'TB_AHB_THROUGHPUT', '-o', $vvp, $flat
    )
    Invoke-NativeRequired -Name 'vvp TB_AHB_THROUGHPUT PERIOD=16' -FilePath 'vvp' -Arguments @(
        $vvp, '+PERIOD=16', '+SEED=4256'
    )
    Invoke-NativeRequired -Name 'vvp TB_AHB_THROUGHPUT PERIOD=12' -FilePath 'vvp' -Arguments @(
        $vvp, '+PERIOD=12', '+SEED=4257', '+BURST=64', '+BURST_AT=1800'
    )

    $flat = Invoke-Sv2vFlat -Name 'tb_bitpacker' -Arguments @(
        'common.sv', 'rice.sv', 'bitpacker.sv', (Join-Path $simDir 'tb_bitpacker.sv')
    )
    $vvp = Join-Path $outDir 'tb_bitpacker.vvp'
    Remove-Generated @('tb_bitpacker.vvp')
    Invoke-NativeRequired -Name 'iverilog TB_BITPACKER' -FilePath 'iverilog' -Arguments @(
        '-g2012', '-s', 'TB_BITPACKER', '-o', $vvp, $flat
    )
    Invoke-NativeRequired -Name 'vvp TB_BITPACKER' -FilePath 'vvp' -Arguments @($vvp)

    $flat = Invoke-Sv2vFlat -Name 'tb_clock_cdc' -Arguments @(
        'common.sv', 'clock_cdc.sv', (Join-Path $simDir 'tb_clock_cdc.sv')
    )
    $vvp = Join-Path $outDir 'tb_clock_cdc.vvp'
    Remove-Generated @('tb_clock_cdc.vvp')
    Invoke-NativeRequired -Name 'iverilog TB_CLOCK_CDC' -FilePath 'iverilog' -Arguments @(
        '-g2012', '-s', 'TB_CLOCK_CDC', '-o', $vvp, $flat
    )
    Invoke-NativeRequired -Name 'vvp TB_CLOCK_CDC' -FilePath 'vvp' -Arguments @($vvp)

    $flat = Invoke-Sv2vFlat -Name 'tb_dpcm_split' -Arguments @(
        '-DAGM_RAM9K_SIM', 'common.sv', $model, 'tdp256x2.sv', 'dvp.sv',
        'spatial_dpcm.sv', 'rice.sv', 'bitpacker.sv', 'clock_cdc.sv',
        (Join-Path $simDir 'tb_dpcm_split.sv')
    )
    $vvp = Join-Path $outDir 'tb_dpcm_split.vvp'
    $rtlSplit = Join-Path $outDir 'tb_dpcm_split.txt'
    Remove-Generated @('tb_dpcm_split.vvp', 'tb_dpcm_split.txt')
    Invoke-NativeRequired -Name 'iverilog TB_DPCM_SPLIT' -FilePath 'iverilog' -Arguments @(
        '-g2012', '-s', 'TB_DPCM_SPLIT', '-o', $vvp, $flat
    )
    Invoke-NativeRequired -Name 'vvp TB_DPCM_SPLIT' -FilePath 'vvp' -Arguments @(
        $vvp, '+BUS_MHZ=80', '+SYS_MHZ=160', "+IMAGE=$image0", "+RTL=$rtlSplit"
    )
    Invoke-NativeRequired -Name 'compare TB_DPCM_SPLIT' -FilePath 'node' -Arguments @(
        $compare, $rtlSplit, $reference0
    )

    $flat = Invoke-Sv2vFlat -Name 'tb_three_camera_agm' -Arguments @(
        '-DAGM_RAM9K_SIM', 'common.sv', $model, 'tdp256x2.sv', 'dvp.sv',
        'spatial_dpcm.sv', 'rice.sv', 'bitpacker.sv', 'clock_cdc.sv',
        'pipeline.sv', 'ahb_mem16x3_master.sv',
        (Join-Path $simDir 'tb_three_camera_agm.sv')
    )
    $vvp = Join-Path $outDir 'tb_three_camera_agm.vvp'
    $rtl0 = Join-Path $outDir 'tb_three_camera_cam0.txt'
    $rtl1 = Join-Path $outDir 'tb_three_camera_cam1.txt'
    $rtl2 = Join-Path $outDir 'tb_three_camera_cam2.txt'
    Remove-Generated @('tb_three_camera_agm.vvp', 'tb_three_camera_cam0.txt',
        'tb_three_camera_cam1.txt', 'tb_three_camera_cam2.txt')
    Invoke-NativeRequired -Name 'iverilog TB_THREE_CAMERA_AGM' -FilePath 'iverilog' -Arguments @(
        '-g2012', '-s', 'TB_THREE_CAMERA_AGM', '-o', $vvp, $flat
    )
    Invoke-NativeRequired -Name 'vvp TB_THREE_CAMERA_AGM' -FilePath 'vvp' -Arguments @(
        $vvp, '+PCLK_MHZ=14', '+BUS_MHZ=80', '+SYS_MHZ=160',
        "+IMAGE0=$image0", "+IMAGE1=$image1", "+IMAGE2=$image2",
        "+RTL0=$rtl0", "+RTL1=$rtl1", "+RTL2=$rtl2"
    )
    Invoke-NativeRequired -Name 'compare TB_THREE_CAMERA_AGM camera0' -FilePath 'node' -Arguments @(
        $compare, $rtl0, $reference0
    )
    Invoke-NativeRequired -Name 'compare TB_THREE_CAMERA_AGM camera1' -FilePath 'node' -Arguments @(
        $compare, $rtl1, $reference1
    )
    Invoke-NativeRequired -Name 'compare TB_THREE_CAMERA_AGM camera2' -FilePath 'node' -Arguments @(
        $compare, $rtl2, $reference2
    )
}
finally {
    Pop-Location
}

Write-Host 'REGRESSION PASS: all active simulation gates completed.'
