<#
.SYNOPSIS
Promote a qualified FPGA timing result to logic/board.bin.

.DESCRIPTION
The default batch mode selects the highest passing SYSCLK candidate from a
timing-batch directory. It retains the existing summary.json and camera PCLK
qualification rules.

Single-fit mode is intended for a standalone fit directory such as the
headless FPGA test image. It validates the fit report, SYSCLK Fmax, SYSCLK
setup/hold slack, fit log result, and board.bin without requiring a batch
summary or DVP camera-clock results.

Use -ValidateOnly to perform all qualification checks without changing the
production logic directory.

.EXAMPLE
./scripts/promote_timing_binary.ps1 `
    -FitDirectory logic/build/headless_test_fit `
    -ValidateOnly

.EXAMPLE
./scripts/promote_timing_binary.ps1 `
    -FitDirectory logic/build/headless_test_fit `
    -Force
#>
[CmdletBinding(DefaultParameterSetName = 'Batch')]
param(
    [Parameter(Mandatory = $true, ParameterSetName = 'Batch')]
    [string]$BatchDirectory,

    [Parameter(Mandatory = $true, ParameterSetName = 'SingleFit')]
    [string]$FitDirectory,

    [Parameter(ParameterSetName = 'Batch')]
    [string]$CandidateName = '',

    [switch]$Force,

    [switch]$ValidateOnly
)

$ErrorActionPreference = 'Stop'

$workspaceDir = Split-Path -Parent $PSScriptRoot
$logicDir = Join-Path $workspaceDir 'logic'
$buildRoot = [System.IO.Path]::GetFullPath((Join-Path $logicDir 'build'))
$destinationPath = Join-Path $logicDir 'board.bin'
$artifactNames = @('board.bin', 'board_batch.bin', 'board.inc', 'board_routed.v')
$sysclkName = 'pll_inst|clkout0'

function Resolve-BuildDirectory {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,

        [Parameter(Mandatory = $true)]
        [string]$Label
    )

    $pathToResolve = if ([System.IO.Path]::IsPathRooted($Path)) {
        $Path
    }
    else {
        Join-Path $workspaceDir $Path
    }
    $resolvedPath = [System.IO.Path]::GetFullPath($pathToResolve)
    $buildPrefix = $buildRoot + [System.IO.Path]::DirectorySeparatorChar

    if (-not $resolvedPath.StartsWith($buildPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "$Label must be below ${buildRoot}: $resolvedPath"
    }

    if (-not (Test-Path -LiteralPath $resolvedPath -PathType Container)) {
        throw "$Label was not found: $resolvedPath"
    }

    return $resolvedPath
}

function Read-FmaxValue {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Report,

        [Parameter(Mandatory = $true)]
        [string]$ClockName
    )

    $pattern = 'Fmax:\s+([0-9.]+)MHz,\s+Clock:\s+{0}' -f [regex]::Escape($ClockName)
    $matches = [regex]::Matches($Report, $pattern)
    if ($matches.Count -gt 0) {
        return [double]$matches[$matches.Count - 1].Groups[1].Value
    }

    return $null
}

function Read-ClockSlackValue {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Report,

        [Parameter(Mandatory = $true)]
        [ValidateSet('setup', 'hold')]
        [string]$SlackType,

        [Parameter(Mandatory = $true)]
        [string]$ClockName
    )

    $pattern = 'Worst\s+{0}:\s+([-+]?[0-9.]+),\s+with clock\s+{1}' -f $SlackType, [regex]::Escape($ClockName)
    $matches = [regex]::Matches($Report, $pattern)
    if ($matches.Count -gt 0) {
        return [double]$matches[$matches.Count - 1].Groups[1].Value
    }

    return $null
}

function Read-FitRunSummary {
    param(
        [Parameter(Mandatory = $true)]
        [string]$LogPath
    )

    if (-not (Test-Path -LiteralPath $LogPath -PathType Leaf)) {
        throw "Single-fit run log was not found: $LogPath"
    }

    $log = Get-Content -LiteralPath $LogPath -Raw
    $pattern = 'Total\s+(?<fatals>\d+)\s+fatals,\s+(?<errors>\d+)\s+errors,\s+(?<warnings>\d+)\s+warnings'
    $match = [regex]::Match($log, $pattern)
    if (-not $match.Success) {
        throw "Could not find the final AGM error summary in: $LogPath"
    }

    $summary = [pscustomobject]@{
        Fatals = [int]$match.Groups['fatals'].Value
        Errors = [int]$match.Groups['errors'].Value
        Warnings = [int]$match.Groups['warnings'].Value
    }

    if ($summary.Fatals -ne 0 -or $summary.Errors -ne 0 -or $summary.Warnings -ne 0) {
        throw "Single-fit run log is not clean: $($summary.Fatals) fatals, $($summary.Errors) errors, $($summary.Warnings) warnings"
    }

    return $summary
}

$mode = $PSCmdlet.ParameterSetName
$sourceBatch = $null
$sourceFitDirectory = $null
$candidates = @()

if (-not $ValidateOnly -and (Test-Path -LiteralPath $destinationPath -PathType Leaf) -and -not $Force) {
    throw "Destination already exists: $destinationPath. Re-run with -Force to replace it."
}

if ($mode -eq 'Batch') {
    $batchPath = Resolve-BuildDirectory -Path $BatchDirectory -Label 'BatchDirectory'
    $sourceBatch = $batchPath

    $candidateDirectories = Get-ChildItem -LiteralPath $batchPath -Directory | Sort-Object Name
    if ($CandidateName) {
        $candidateDirectories = $candidateDirectories | Where-Object { $_.Name -eq $CandidateName }
    }

    foreach ($candidateDirectory in $candidateDirectories) {
        $reportPath = Join-Path $candidateDirectory.FullName 'alta_db/fmax.rpt'
        $binaryPath = Join-Path $candidateDirectory.FullName 'board.bin'
        $summaryPath = Join-Path $candidateDirectory.FullName 'summary.json'

        if (-not (Test-Path -LiteralPath $reportPath -PathType Leaf)) { continue }
        if (-not (Test-Path -LiteralPath $binaryPath -PathType Leaf)) { continue }
        if (-not (Test-Path -LiteralPath $summaryPath -PathType Leaf)) { continue }

        $report = Get-Content -LiteralPath $reportPath -Raw
        $sysclk = Read-FmaxValue -Report $report -ClockName $sysclkName
        if ($null -eq $sysclk) { continue }

        $summary = Get-Content -LiteralPath $summaryPath -Raw | ConvertFrom-Json
        $summaryPass =
            $summary.Status -eq 'PASS' -and
            $summary.NetlistVerified -eq $true -and
            [int]$summary.ToolErrors -eq 0 -and
            [double]$summary.SetupSlackNs -ge 0 -and
            [double]$summary.HoldSlackNs -ge 0
        if (-not $summaryPass) { continue }

        $actualHash = (Get-FileHash -LiteralPath $binaryPath -Algorithm SHA256).Hash
        if ($actualHash -ne $summary.BinarySha256) { continue }

        $cameraPass = $true
        for ($camera = 0; $camera -lt 3; $camera++) {
            $cameraClock = Read-FmaxValue -Report $report -ClockName "dvp${camera}_pclk"
            if ($null -eq $cameraClock -or $cameraClock -lt 14) {
                $cameraPass = $false
                break
            }
        }
        if (-not $cameraPass) { continue }

        $candidates += [pscustomobject]@{
            Name = $candidateDirectory.Name
            Mode = 'timing_batch'
            SourceDirectory = $candidateDirectory.FullName
            Sysclk = $sysclk
            SetupSlackNs = [double]$summary.SetupSlackNs
            HoldSlackNs = [double]$summary.HoldSlackNs
            WorstMargin = [math]::Min([double]$summary.SetupSlackNs, [double]$summary.HoldSlackNs)
            ReportPath = $reportPath
            BinaryPath = $binaryPath
        }
    }
}
else {
    $fitPath = Resolve-BuildDirectory -Path $FitDirectory -Label 'FitDirectory'
    $sourceFitDirectory = $fitPath
    $reportPath = Join-Path $fitPath 'alta_db/fmax.rpt'
    $binaryPath = Join-Path $fitPath 'board.bin'
    $configPath = Join-Path $fitPath 'fit_config.json'
    $runLogPath = Join-Path $fitPath 'alta_logs/run.log'

    if (-not (Test-Path -LiteralPath $reportPath -PathType Leaf)) {
        throw "Single-fit fmax report was not found: $reportPath"
    }
    if (-not (Test-Path -LiteralPath $binaryPath -PathType Leaf)) {
        throw "Single-fit board.bin was not found: $binaryPath"
    }
    if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) {
        throw "Single-fit fit_config.json was not found: $configPath"
    }

    $fitConfig = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
    if ($fitConfig.production_board_bin_untouched -ne $true) {
        throw 'Single-fit fit_config.json does not confirm that production logic/board.bin was untouched'
    }

    $fitRunSummary = Read-FitRunSummary -LogPath $runLogPath
    $fitRunLog = Get-Content -LiteralPath $runLogPath -Raw
    $report = Get-Content -LiteralPath $reportPath -Raw
    $sysclk = Read-FmaxValue -Report $report -ClockName $sysclkName
    $setupSlack = Read-ClockSlackValue -Report $fitRunLog -SlackType setup -ClockName $sysclkName
    $holdSlack = Read-ClockSlackValue -Report $fitRunLog -SlackType hold -ClockName $sysclkName

    if ($null -eq $sysclk) { throw "Single-fit SYSCLK Fmax was not found for clock $sysclkName" }
    if ($null -eq $setupSlack) { throw "Single-fit SYSCLK setup slack was not found for clock $sysclkName" }
    if ($null -eq $holdSlack) { throw "Single-fit SYSCLK hold slack was not found for clock $sysclkName" }
    if ($sysclk -lt 160) { throw "Single-fit SYSCLK Fmax is below 160MHz: $sysclk MHz" }
    if ($setupSlack -lt 0) { throw "Single-fit SYSCLK setup slack is negative: $setupSlack ns" }
    if ($holdSlack -lt 0) { throw "Single-fit SYSCLK hold slack is negative: $holdSlack ns" }

    $candidates += [pscustomobject]@{
        Name = Split-Path $fitPath -Leaf
        Mode = 'single_fit'
        SourceDirectory = $fitPath
        Sysclk = $sysclk
        SetupSlackNs = $setupSlack
        HoldSlackNs = $holdSlack
        WorstMargin = [math]::Min($setupSlack, $holdSlack)
        ReportPath = $reportPath
        BinaryPath = $binaryPath
        FitRunSummary = $fitRunSummary
    }
}

if ($candidates.Count -eq 0) {
    if ($mode -eq 'Batch') {
        throw 'No passing timing candidate was found'
    }

    throw 'No passing single-fit result was found'
}

$selected = $candidates |
    Sort-Object -Property @{Expression = 'WorstMargin'; Descending = $true}, @{Expression = 'Sysclk'; Descending = $true} |
    Select-Object -First 1

if ($ValidateOnly) {
    Write-Host ('Validation PASS: {0}' -f $selected.SourceDirectory)
    Write-Host ('  SYSCLK Fmax: {0:N3} MHz' -f $selected.Sysclk)
    Write-Host ('  SYSCLK setup slack: {0:N3} ns' -f $selected.SetupSlackNs)
    Write-Host ('  SYSCLK hold slack: {0:N3} ns' -f $selected.HoldSlackNs)
    if ($mode -eq 'SingleFit') {
        Write-Host '  Camera PCLK qualification: skipped for single-fit mode'
    }
    Write-Host ('  board.bin: {0}' -f $selected.BinaryPath)
    return
}

$copiedArtifacts = @()
foreach ($artifactName in $artifactNames) {
    $sourceArtifact = Join-Path $selected.SourceDirectory $artifactName
    if (-not (Test-Path -LiteralPath $sourceArtifact -PathType Leaf)) {
        if ($artifactName -eq 'board.bin') {
            throw "Selected fit is missing required artifact: $sourceArtifact"
        }
        Write-Warning "Optional AGM artifact is missing: $sourceArtifact"
        continue
    }

    $destinationArtifact = Join-Path $logicDir $artifactName
    Copy-Item -LiteralPath $sourceArtifact -Destination $destinationArtifact -Force
    $copiedArtifacts += $destinationArtifact
}

$promotedHash = (Get-FileHash -LiteralPath $destinationPath -Algorithm SHA256).Hash
$manifestPath = Join-Path $logicDir 'board.bin.source.json'
$manifest = [ordered]@{
    PromotionMode = $selected.Mode
    PromotedAtUtc = (Get-Date).ToUniversalTime().ToString('o')
    SourceBatch = $sourceBatch
    SourceFitDirectory = $sourceFitDirectory
    SourceCandidate = $selected.Name
    SourceBinary = $selected.BinaryPath
    SourceFmaxReport = $selected.ReportPath
    SysclkMHz = $selected.Sysclk
    SetupSlackNs = $selected.SetupSlackNs
    HoldSlackNs = $selected.HoldSlackNs
    WorstMarginMHz = $selected.WorstMargin
    WorstMargin = $selected.WorstMargin
    CopiedArtifacts = $copiedArtifacts
    Destination = $destinationPath
    Sha256 = $promotedHash
}
$manifest | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $manifestPath -Encoding utf8

Write-Host ('Promoted {0} to {1}' -f $selected.Name, $destinationPath)
Write-Host ('  SYSCLK Fmax: {0:N3} MHz' -f $selected.Sysclk)
Write-Host ('  SYSCLK setup slack: {0:N3} ns' -f $selected.SetupSlackNs)
Write-Host ('  SYSCLK hold slack: {0:N3} ns' -f $selected.HoldSlackNs)
Write-Host ('  SHA-256: {0}' -f $promotedHash)
