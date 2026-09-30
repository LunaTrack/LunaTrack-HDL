# Validate the grouped AHB writer against the AG32 SDK's alta_rv32_top model.
# The model is an SDK artifact and is selected explicitly or from a standard
# local AgRV SDK installation.
param(
    [string]$AltaRv32ModelPath = '',
    [string]$OutputDir = ''
)

$ErrorActionPreference = 'Stop'
$workspaceDir = Split-Path -Parent $PSScriptRoot
$srcDir = Join-Path $workspaceDir 'logic/rtl'
$simDir = Join-Path $workspaceDir 'logic/sim'
$sv2v = Join-Path $workspaceDir 'tools/sv2v.exe'
$outDir = if ($OutputDir) { [IO.Path]::GetFullPath($OutputDir) } else {
    Join-Path $workspaceDir 'logic/build/sim/ag32_ahb'
}

if (!$AltaRv32ModelPath) {
    $candidates = @()
    if ($env:AGRV_RV32_MODEL) {
        $candidates += $env:AGRV_RV32_MODEL
    }
    if ($env:USERPROFILE) {
        $candidates += Join-Path $env:USERPROFILE 'Desktop/AGM_MCU/pio/AgRV_pio/packages/tool-agrv_logic/etc/arch/rodinia/alta_rv32_top.v'
        $candidates += Join-Path $env:USERPROFILE '.platformio/packages/tool-agrv_logic/etc/arch/rodinia/alta_rv32_top.v'
    }
    $AltaRv32ModelPath = $candidates | Where-Object {
        Test-Path -LiteralPath $_ -PathType Leaf
    } | Select-Object -First 1
}

if (!$AltaRv32ModelPath -or !(Test-Path -LiteralPath $AltaRv32ModelPath -PathType Leaf)) {
    throw 'alta_rv32_top.v was not found. Pass -AltaRv32ModelPath or set AGRV_RV32_MODEL.'
}
$AltaRv32ModelPath = [IO.Path]::GetFullPath($AltaRv32ModelPath)

New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$flatPath = Join-Path $outDir 'tb_ahb_pipeline_ag32.flat.v'
$stderrPath = Join-Path $outDir 'tb_ahb_pipeline_ag32.sv2v.stderr.log'
$vvpPath = Join-Path $outDir 'tb_ahb_pipeline_ag32.vvp'
$modelSnapshotPath = Join-Path $outDir 'alta_rv32_top_ahb_slave.sv'
foreach ($path in @($flatPath, $stderrPath, $vvpPath)) {
    if (Test-Path -LiteralPath $path) {
        Remove-Item -LiteralPath $path -Force
    }
}

# The SDK model also contains CPU/DMA host tasks that use semaphore and
# dynamic-array syntax unsupported by the lightweight Icarus flow. The
# AHB-slave/SRAM model is self-contained before those tasks begin. Extract
# that authoritative section without changing its latency or lane behavior.
$modelText = [IO.File]::ReadAllText($AltaRv32ModelPath)
$cutMarker = 'semaphore mem_ahb_sem = new(1);'
$cutIndex = $modelText.IndexOf($cutMarker, [StringComparison]::Ordinal)
if ($cutIndex -lt 0) {
    throw "Could not identify the unsupported host-task boundary in $AltaRv32ModelPath"
}
$modelSnapshot = $modelText.Substring(0, $cutIndex) +
    'endmodule' + [Environment]::NewLine
[IO.File]::WriteAllText($modelSnapshotPath, $modelSnapshot, $utf8NoBom)

$arguments = @(
    '-DPIPELINE3_SIM_CHECKS', '--top=TB_AHB_PIPELINE_AG32',
    (Join-Path $srcDir 'common.sv'),
    (Join-Path $simDir 'alta_ram9k_icarus.sv'),
    (Join-Path $srcDir 'ahb_mem32_pipeline.sv'),
    $modelSnapshotPath,
    (Join-Path $simDir 'tb_ahb_pipeline_ag32.sv')
)
Write-Host ("[sv2v] AG32 AHB model: {0}" -f $AltaRv32ModelPath)
$flat = & $sv2v --exclude=SeverityTask @arguments 2> $stderrPath
if ($LASTEXITCODE -ne 0) {
    throw "sv2v failed for the AG32 AHB model. See $stderrPath"
}
[IO.File]::WriteAllText(
    $flatPath,
    '`timescale 1ns/1ps' + [Environment]::NewLine + ($flat -join [Environment]::NewLine),
    $utf8NoBom
)

Write-Host '[iverilog] AG32 AHB model'
& iverilog -g2012 -s TB_AHB_PIPELINE_AG32 -o $vvpPath $flatPath
if ($LASTEXITCODE -ne 0) {
    throw 'AG32 AHB model test compilation failed'
}

Write-Host '[vvp] AG32 AHB model'
& vvp $vvpPath
if ($LASTEXITCODE -ne 0) {
    throw 'AG32 AHB model simulation failed'
}
Write-Host 'AG32 AHB MODEL PASS'
