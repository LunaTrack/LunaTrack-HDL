param([string]$OutputDir = '')
$ErrorActionPreference = 'Stop'
$workspaceDir = Split-Path -Parent $PSScriptRoot
$rtlDir = Join-Path $workspaceDir 'logic/rtl'
$testRtlDir = Join-Path $workspaceDir 'logic/test/rtl'
$simDir = Join-Path $workspaceDir 'logic/test/sim'
$simModel = Join-Path $workspaceDir 'logic/sim/alta_ram9k_icarus.sv'
$sv2v = Join-Path $workspaceDir 'tools/sv2v.exe'
$outDir = if ($OutputDir) {
    [IO.Path]::GetFullPath($OutputDir)
} else {
    Join-Path $workspaceDir 'logic/build/headless_test_sim'
}
$utf8NoBom = New-Object Text.UTF8Encoding($false)
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

$sources = @(
    (Join-Path $rtlDir 'common.sv'),
    $simModel,
    (Join-Path $rtlDir 'ahb_mem16_pipeline.sv'),
    (Join-Path $testRtlDir 'xclk_period_monitor.sv'),
    (Join-Path $testRtlDir 'mem_ahb_diagnostic_slave.sv'),
    (Join-Path $testRtlDir 'lfsr_test_producer.sv'),
    (Join-Path $testRtlDir 'headless_main.sv'),
    (Join-Path $simDir 'tb_headless_test.sv')
)
$sources = $sources | ForEach-Object { [IO.Path]::GetFullPath($_) }
$flatPath = Join-Path $outDir 'tb_headless_test.flat.v'
$stderrPath = Join-Path $outDir 'tb_headless_test.sv2v.stderr.log'
$stdout = & $sv2v --exclude=SeverityTask --top=TB_HEADLESS_TEST @sources 2> $stderrPath
if ($LASTEXITCODE -ne 0) { throw 'sv2v failed for the headless test' }
[IO.File]::WriteAllText(
    $flatPath,
    ('`timescale 1ns/1ps' + [Environment]::NewLine + ($stdout -join [Environment]::NewLine)),
    $utf8NoBom
)

$vvp = Join-Path $outDir 'tb_headless_test.vvp'
& iverilog -g2012 -s TB_HEADLESS_TEST -o $vvp $flatPath
if ($LASTEXITCODE -ne 0) { throw 'iverilog failed for the headless test' }
& vvp $vvp
if ($LASTEXITCODE -ne 0) { throw 'vvp failed for the headless test' }
Write-Host 'HEADLESS SIMULATION PASS'
