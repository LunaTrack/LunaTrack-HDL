# Run the complete simulation and exact codec-stream regression.
# Invoke from any directory:
#   powershell -ExecutionPolicy Bypass -File scripts/run_regression.ps1

param(
    [int[]]$MainClockMHz = @(160),
    [string]$OutputDir = '',
    [string]$AltaRv32ModelPath = ''
)
$ErrorActionPreference = 'Stop'
$workspaceDir = Split-Path -Parent $PSScriptRoot
$srcDir = Join-Path $workspaceDir 'logic/rtl'
$simDir = Join-Path $workspaceDir 'logic/sim'
$sv2v = Join-Path $workspaceDir 'tools/sv2v.exe'
$model = Join-Path $simDir 'alta_ram9k_icarus.sv'
$outDir = if ($OutputDir) { [IO.Path]::GetFullPath($OutputDir) } else { Join-Path $workspaceDir 'logic/build/sim' }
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
    $stdout = & $sv2v --exclude=SeverityTask @Arguments 2> $stderrPath
    $exitCode = $LASTEXITCODE
    $text = '`timescale 1ns/1ps' + [Environment]::NewLine + ($stdout -join [Environment]::NewLine)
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
    & (Join-Path $PSScriptRoot 'test_med_predictor.ps1')
    & (Join-Path $PSScriptRoot 'test_dpcm_quant.ps1')
    & (Join-Path $PSScriptRoot 'test_entropy_pipeline.ps1')
    $fixtureDir = Join-Path $outDir 'pipeline3'
    Invoke-NativeRequired -Name 'shared codec reference' -FilePath 'python' -Arguments @(
        (Join-Path $simDir 'export_pipeline_fixtures.py'), $workspaceDir, $fixtureDir
    )
    $flat = Invoke-Sv2vFlat -Name 'tb_ahb_pipeline' -Arguments @(
        '-DPIPELINE3_SIM_CHECKS', '--top=TB_AHB_PIPELINE', 'common.sv', $model,
        'ahb_mem32_pipeline.sv', (Join-Path $simDir 'tb_ahb_pipeline.sv')
    )
    $vvp = Join-Path $outDir 'tb_ahb_pipeline.vvp'
    Remove-Generated @('tb_ahb_pipeline.vvp')
    Invoke-NativeRequired -Name 'iverilog tagged AHB' -FilePath 'iverilog' -Arguments @(
        '-g2012', '-s', 'TB_AHB_PIPELINE', '-o', $vvp, $flat
    )
    Invoke-NativeRequired -Name 'vvp tagged AHB' -FilePath 'vvp' -Arguments @($vvp)
    $ag32OutputDir = Join-Path $outDir 'ag32_ahb'
    Write-Host '[AG32] alta_rv32_top AHB slave model'
    if ($AltaRv32ModelPath) {
        & (Join-Path $PSScriptRoot 'test_ag32_ahb.ps1') `
            -OutputDir $ag32OutputDir -AltaRv32ModelPath $AltaRv32ModelPath
    } else {
        & (Join-Path $PSScriptRoot 'test_ag32_ahb.ps1') -OutputDir $ag32OutputDir
    }
    if ($LASTEXITCODE -ne 0) {
        throw "AG32 AHB model test failed with exit code $LASTEXITCODE"
    }
    $flat = Invoke-Sv2vFlat -Name 'tb_main_pipeline' -Arguments @(
        '-DPIPELINE3_SIM_CHECKS', '-DENTROPY3_SIM_CHECKS',
        '--top=TB_MAIN_PIPELINE', 'common.sv', $model, 'sdp8x1024.sv', 'dvp.sv',
        'spatial_dpcm.sv', 'rice.sv', 'bitpacker.sv', 'ahb_mem32_pipeline.sv', 'main.sv',
        (Join-Path $simDir 'tb_main_pipeline.sv')
    )
    foreach ($mhz in $MainClockMHz) {
      foreach ($aligned in @(0, 1, 2)) {
        $vvp = Join-Path $outDir ("tb_main_pipeline_{0}_{1}.vvp" -f $mhz,$aligned)
        Remove-Generated @("tb_main_pipeline_${mhz}_$aligned.vvp")
        Invoke-NativeRequired -Name "iverilog MAIN aligned=$aligned" -FilePath 'iverilog' -Arguments @(
            '-g2012', '-s', 'TB_MAIN_PIPELINE', '-P', "TB_MAIN_PIPELINE.ALIGNED=$aligned",
            '-P', "TB_MAIN_PIPELINE.SYSCLK_MHZ=$mhz", '-o', $vvp, $flat
        )
        Invoke-NativeRequired -Name "vvp MAIN aligned=$aligned" -FilePath 'vvp' -Arguments @(
            $vvp, "+FIXTURE_DIR=$($fixtureDir.Replace('\', '/'))"
        )
      }
    }
}
finally {
    Pop-Location
}
Write-Host 'REGRESSION PASS: all active shared-pipeline gates completed.'
