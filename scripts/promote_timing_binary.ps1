<#
.SYNOPSIS
    Promote the best passing timing-batch board.bin to logic/board.bin.

.DESCRIPTION
    Scans one timing-batch result directory, validates SYSCLK and BUSCLK from
    each candidate's fmax.rpt, and selects the candidate with the largest
    minimum margin above the two required clocks.  A candidate must also have
    a completed board.bin.  The selected image is copied to the AGM root
    location used by downstream tools.

    The destination is protected by default.  Pass -Force when intentionally
    replacing an existing logic/board.bin.

.EXAMPLE
    .\scripts\promote_timing_binary.ps1 `
        -BatchDirectory logic/build/timing_batch_final_topology_batch1 `
        -Force

.EXAMPLE
    .\scripts\promote_timing_binary.ps1 `
        -BatchDirectory logic/build/timing_batch_final_topology_batch1 `
        -CandidateName seed42_base `
        -Force
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$BatchDirectory,

    [string]$CandidateName = '',

    [switch]$Force
)

$ErrorActionPreference = 'Stop'

$workspaceDir = [System.IO.Path]::GetFullPath($PSScriptRoot + '\..')
$batchPath = if ([System.IO.Path]::IsPathRooted($BatchDirectory)) {
    [System.IO.Path]::GetFullPath($BatchDirectory)
} else {
    [System.IO.Path]::GetFullPath((Join-Path $workspaceDir $BatchDirectory))
}
$logicDir = Join-Path $workspaceDir 'logic'
$destinationPath = Join-Path $logicDir 'board.bin'
$artifactNames = @(
    'board.bin'
    'board_batch.bin'
    'board.inc'
    'board_routed.v'
)

if (-not (Test-Path -LiteralPath $batchPath -PathType Container)) {
    throw "Timing batch directory was not found: $batchPath"
}

$buildRoot = [System.IO.Path]::GetFullPath((Join-Path $logicDir 'build'))
if (-not $batchPath.StartsWith(
        $buildRoot + [System.IO.Path]::DirectorySeparatorChar,
        [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "Refusing to scan a batch directory outside logic/build: $batchPath"
}

if ((Test-Path -LiteralPath $destinationPath) -and (-not $Force)) {
    throw "Destination already exists: $destinationPath. Re-run with -Force to replace it."
}

function Read-FmaxValue {
    param(
        [Parameter(Mandatory = $true)][string]$Report,
        [Parameter(Mandatory = $true)][string]$ClockName
    )

    $match = [regex]::Match($Report, ('Fmax:\s+([0-9.]+)MHz,\s+Clock:\s+{0}' -f [regex]::Escape($ClockName)))
    if ($match.Success) {
        return [double]$match.Groups[1].Value
    }
    return $null
}

$candidates = @()
foreach ($candidateDir in Get-ChildItem -LiteralPath $batchPath -Directory) {
    if (($CandidateName -ne '') -and ($candidateDir.Name -ne $CandidateName)) {
        continue
    }

    $reportPath = Join-Path $candidateDir.FullName 'alta_db/fmax.rpt'
    $binaryPath = Join-Path $candidateDir.FullName 'board.bin'
    if ((-not (Test-Path -LiteralPath $reportPath -PathType Leaf)) -or
        (-not (Test-Path -LiteralPath $binaryPath -PathType Leaf))) {
        continue
    }

    $report = Get-Content -LiteralPath $reportPath -Raw
    $sysclk = Read-FmaxValue -Report $report -ClockName 'pll_inst|clkout0'
    $busclk = Read-FmaxValue -Report $report -ClockName 'pll_inst|clkout3'
    if (($null -eq $sysclk) -or ($null -eq $busclk)) {
        continue
    }

    $sysMargin = $sysclk - 160.0
    $busMargin = $busclk - 80.0
    $candidates += [pscustomobject]@{
        Name = $candidateDir.Name
        SysclkMHz = $sysclk
        BusclkMHz = $busclk
        SysMarginMHz = $sysMargin
        BusMarginMHz = $busMargin
        WorstMarginMHz = [Math]::Min($sysMargin, $busMargin)
        ReportPath = $reportPath
        BinaryPath = $binaryPath
    }
}

$passingCandidates = @($candidates | Where-Object {
    ($_.SysclkMHz -ge 160.0) -and ($_.BusclkMHz -ge 80.0)
})
if ($passingCandidates.Count -eq 0) {
    if ($CandidateName -ne '') {
        throw "Candidate '$CandidateName' has no complete timing-passing fmax.rpt and board.bin in $batchPath"
    }
    throw "No complete candidate in $batchPath meets SYSCLK >= 160 MHz and BUSCLK >= 80 MHz"
}

$selected = $passingCandidates | Sort-Object `
    @{ Expression = 'WorstMarginMHz'; Descending = $true },
    @{ Expression = 'SysclkMHz'; Descending = $true },
    @{ Expression = 'BusclkMHz'; Descending = $true } | Select-Object -First 1

$sourceCandidateDirectory = Split-Path -Parent $selected.BinaryPath
$copiedArtifacts = @()
foreach ($artifactName in $artifactNames) {
    $sourceArtifact = Join-Path $sourceCandidateDirectory $artifactName
    if (-not (Test-Path -LiteralPath $sourceArtifact -PathType Leaf)) {
        if ($artifactName -eq 'board.bin') {
            throw "Selected candidate is missing required artifact: $sourceArtifact"
        }
        Write-Warning "Optional AGM artifact is missing: $sourceArtifact"
        continue
    }

    $destinationArtifact = Join-Path $logicDir $artifactName
    Copy-Item -LiteralPath $sourceArtifact -Destination $destinationArtifact -Force
    $copiedArtifacts += $destinationArtifact
}

$hash = (Get-FileHash -LiteralPath $destinationPath -Algorithm SHA256).Hash
$manifestPath = Join-Path $logicDir 'board.bin.source.json'
$manifest = [pscustomobject]@{
    PromotedAtUtc = (Get-Date).ToUniversalTime().ToString('o')
    SourceBatch = $batchPath
    SourceCandidate = $selected.Name
    SourceBinary = $selected.BinaryPath
    SourceFmaxReport = $selected.ReportPath
    SysclkMHz = $selected.SysclkMHz
    BusclkMHz = $selected.BusclkMHz
    WorstMarginMHz = $selected.WorstMarginMHz
    CopiedArtifacts = $copiedArtifacts
    Destination = $destinationPath
    Sha256 = $hash
}
$manifest | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $manifestPath -Encoding UTF8

Write-Host ("Promoted {0}: SYSCLK={1} MHz, BUSCLK={2} MHz, worst margin={3} MHz" -f `
    $selected.Name, $selected.SysclkMHz, $selected.BusclkMHz, $selected.WorstMarginMHz)
Write-Host ("Copied AGM artifacts: {0}" -f ($copiedArtifacts -join ', '))
Write-Host "Destination: $destinationPath"
Write-Host "Source report: $($selected.ReportPath)"
Write-Host "SHA-256: $hash"
