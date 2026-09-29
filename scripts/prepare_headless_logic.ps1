param([string]$OutputDir = '')
$ErrorActionPreference = 'Stop'
$workspaceDir = Split-Path -Parent $PSScriptRoot
$logicDir = Join-Path $workspaceDir 'logic'
$testRtlDir = Join-Path $logicDir 'test/rtl'
$outDir = if ($OutputDir) {
    [IO.Path]::GetFullPath($OutputDir)
} else {
    Join-Path $logicDir 'build/headless_test'
}
$utf8NoBom = New-Object Text.UTF8Encoding($false)
New-Item -ItemType Directory -Force -Path $outDir, (Join-Path $outDir 'build'), (Join-Path $outDir 'alta_logs') | Out-Null
Copy-Item -LiteralPath (Join-Path $logicDir 'board.v') -Destination (Join-Path $outDir 'board.v') -Force
Copy-Item -LiteralPath (Join-Path $logicDir 'board.pre_map.asf') -Destination (Join-Path $outDir 'board.pre_map.asf') -Force
Copy-Item -LiteralPath (Join-Path $logicDir 'board.post_map.asf') -Destination (Join-Path $outDir 'board.post_map.asf') -Force
Copy-Item -LiteralPath (Join-Path $logicDir 'test/facial_v2.v') -Destination (Join-Path $outDir 'facial_v2.v') -Force

$sv2v = Join-Path $workspaceDir 'tools/sv2v.exe'
$rtlSources = @(
    (Join-Path $workspaceDir 'logic/rtl/common.sv'),
    (Join-Path $workspaceDir 'logic/rtl/ahb_mem16_pipeline.sv'),
    (Join-Path $testRtlDir 'xclk_period_monitor.sv'),
    (Join-Path $testRtlDir 'mem_ahb_diagnostic_slave.sv'),
    (Join-Path $testRtlDir 'lfsr_test_producer.sv'),
    (Join-Path $testRtlDir 'headless_main.sv'),
    (Join-Path $logicDir 'test/facial_v2.v')
)
Push-Location $outDir
try {
    $flat = & $sv2v --top=facial_v2 @rtlSources 2> 'alta_logs/sv2v.stderr.log'
    if ($LASTEXITCODE -ne 0) { throw 'sv2v failed for headless logic' }
    [IO.File]::WriteAllText(
        (Join-Path $outDir 'build/gen.v'),
        ($flat -join "`n"),
        $utf8NoBom
    )
    Write-Host "HEADLESS RTL PREPARED: $outDir"
}
finally {
    Pop-Location
}
