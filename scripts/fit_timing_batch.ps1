<#
.SYNOPSIS
    Run an explicit set of AGM timing fits concurrently.

.DESCRIPTION
    This is a controlled multi-fit driver based on logic/af_batch.tcl.  Each
    row below is one complete AGM fit with an explicit seed and timing-mode
    configuration.  Results are isolated under logic/build and the exact row
    configuration is written beside its fmax.rpt.

    JOBS controls the number of complete fits running at once.  It is not an
    AGM internal thread-count setting.  AffinityMask is applied to each AGM
    process through the existing Windows START command.

.EXAMPLE
    .\scripts\fit_timing_batch.ps1 -Jobs 3 -BatchTag final_topology_a
#>

param(
    [ValidateRange(1, 8)]
    [int]$Jobs = 3,

    [ValidateRange(0, 100)]
    [int]$Retry = 0,

    [string]$BatchTag = '',

    [string]$AffinityMask = '',

    [string]$AgmToolPath = 'C:\Users\user\Desktop\AGM_MCU\pio\AgRV_pio\packages\tool-agrv_logic\bin\af_cmd.bat'
)

$ErrorActionPreference = 'Stop'

$workspaceDir = Split-Path -Parent $PSScriptRoot
$logicDir = Join-Path $workspaceDir 'logic'

if ($BatchTag -eq '') {
    $BatchTag = Get-Date -Format 'yyyyMMdd_HHmmss'
}

$resultRoot = Join-Path $workspaceDir ("logic/build/timing_batch_{0}" -f $BatchTag)
if (Test-Path -LiteralPath $resultRoot) {
    throw "Batch result directory already exists: $resultRoot. Choose another -BatchTag."
}

if (-not (Test-Path -LiteralPath $AgmToolPath)) {
    throw "AGM tool was not found: $AgmToolPath"
}

# Native AGM fitting forces FITTER to 'full'.  The useful exposed variations
# here are the seed and the timing-oriented fitting/effort/skew/hold/tuning
# modes.  Keep the rows explicit so the selected settings are reproducible as
# an experiment description even when AGM's physical result is not.
$configurations = @(
    [pscustomobject]@{ Name = 'seed1_base';             Seed = 1;   Fitting = 'timing_more'; Effort = 'highest'; Skew = 'boosted';    HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed2_base';             Seed = 2;   Fitting = 'timing_more'; Effort = 'highest'; Skew = 'boosted';    HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed9_base';             Seed = 9;   Fitting = 'timing_more'; Effort = 'highest'; Skew = 'boosted';    HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed42_base';            Seed = 42;  Fitting = 'timing_more'; Effort = 'highest'; Skew = 'boosted';    HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed666_base';           Seed = 666; Fitting = 'timing_more'; Effort = 'highest'; Skew = 'boosted';    HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed888_base';           Seed = 888; Fitting = 'timing_more'; Effort = 'highest'; Skew = 'boosted';    HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }

    [pscustomobject]@{ Name = 'seed2_advanced_default';  Seed = 2;   Fitting = 'timing_more'; Effort = 'highest'; Skew = 'advanced'; HoldX = 'default';    Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed42_advanced_default'; Seed = 42;  Fitting = 'timing_more'; Effort = 'highest'; Skew = 'advanced'; HoldX = 'default';    Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed9_aggressive_default'; Seed = 9;   Fitting = 'timing_more'; Effort = 'highest'; Skew = 'aggressive'; HoldX = 'default'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed666_timing_boosted';  Seed = 666; Fitting = 'timing';      Effort = 'highest'; Skew = 'boosted';  HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed888_timing_default';  Seed = 888; Fitting = 'timing';      Effort = 'highest'; Skew = 'advanced'; HoldX = 'default';    Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed123_base';            Seed = 123; Fitting = 'timing_more'; Effort = 'highest'; Skew = 'boosted';  HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
)

New-Item -ItemType Directory -Path $resultRoot -Force | Out-Null

$manifest = [pscustomobject]@{
    CreatedAtUtc  = (Get-Date).ToUniversalTime().ToString('o')
    Workspace     = $workspaceDir
    Jobs          = $Jobs
    Retry         = $Retry
    AffinityMask  = $AffinityMask
    AgmToolPath   = $AgmToolPath
    Configurations = $configurations
}
$manifest | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $resultRoot 'batch_manifest.json') -Encoding UTF8

function Convert-ToAgmPath {
    param([Parameter(Mandatory = $true)][string]$Path)
    return $Path.Replace('\', '/')
}

function Start-AgmFit {
    param(
        [Parameter(Mandatory = $true)]$Configuration,
        [Parameter(Mandatory = $true)][string]$OutputDirectory
    )

    $agmResultDirectory = Convert-ToAgmPath $OutputDirectory
    $tool = $AgmToolPath

    # START applies the affinity mask to af_cmd.bat and its inherited child
    # process.  Forward slashes are intentional: AGM interprets backslashes
    # in RESULT_DIR as Tcl escape characters.
    $affinityOption = ''
    if (-not [string]::IsNullOrWhiteSpace($AffinityMask)) {
        $affinityOption = "/affinity $AffinityMask"
    }
    if ($affinityOption -ne '') {
        $command = 'start "" /wait /b {0} {1} -B --batch --mode NATIVE -X "set SEED {2}" -X "set RESULT_DIR {3}" -X "set QUARTUS_SDC true" --retry {4} -X "set FITTING {5}" -X "set EFFORT {6}" -X "set HOLDX {7}" -X "set SKEW {8}" -X "set SKOPE {9}" -X "set TUNING {10}"' -f `
            $affinityOption, $tool, $Configuration.Seed, $agmResultDirectory, $Retry, `
            $Configuration.Fitting, $Configuration.Effort, $Configuration.HoldX, `
            $Configuration.Skew, $Configuration.Skope, $Configuration.Tuning
    } else {
        $command = 'call {0} -B --batch --mode NATIVE -X "set SEED {1}" -X "set RESULT_DIR {2}" -X "set QUARTUS_SDC true" --retry {3} -X "set FITTING {4}" -X "set EFFORT {5}" -X "set HOLDX {6}" -X "set SKEW {7}" -X "set SKOPE {8}" -X "set TUNING {9}"' -f `
            $tool, $Configuration.Seed, $agmResultDirectory, $Retry, `
            $Configuration.Fitting, $Configuration.Effort, $Configuration.HoldX, `
            $Configuration.Skew, $Configuration.Skope, $Configuration.Tuning
    }

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = 'cmd.exe'
    $startInfo.Arguments = "/d /c $command"
    $startInfo.WorkingDirectory = $logicDir
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $startInfo
    if (-not $process.Start()) {
        throw "Could not start AGM fit: $($Configuration.Name)"
    }

    $stdoutTask = $process.StandardOutput.ReadToEndAsync()
    $stderrTask = $process.StandardError.ReadToEndAsync()

    return [pscustomobject]@{
        Configuration = $Configuration
        OutputDirectory = $OutputDirectory
        Process = $process
        StdoutTask = $stdoutTask
        StderrTask = $stderrTask
        StartedAt = Get-Date
    }
}

$pending = New-Object System.Collections.Queue
foreach ($configuration in $configurations) {
    $outputDirectory = Join-Path $resultRoot $configuration.Name
    New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null
    $configuration | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $outputDirectory 'fit_config.json') -Encoding UTF8
    $pending.Enqueue([pscustomobject]@{
        Configuration = $configuration
        OutputDirectory = $outputDirectory
    })
}

$running = New-Object System.Collections.ArrayList
$completed = New-Object System.Collections.ArrayList

while (($pending.Count -gt 0) -or ($running.Count -gt 0)) {
    while (($pending.Count -gt 0) -and ($running.Count -lt $Jobs)) {
        $work = $pending.Dequeue()
        Write-Host ("Starting {0} (seed {1})" -f $work.Configuration.Name, $work.Configuration.Seed)
        [void]$running.Add((Start-AgmFit -Configuration $work.Configuration -OutputDirectory $work.OutputDirectory))
    }

    foreach ($fit in @($running)) {
        if (-not $fit.Process.HasExited) {
            continue
        }

        $fit.Process.WaitForExit()
        $stdout = $fit.StdoutTask.Result
        $stderr = $fit.StderrTask.Result
        $stdout | Set-Content -LiteralPath (Join-Path $fit.OutputDirectory 'fit.stdout.log') -Encoding UTF8
        $stderr | Set-Content -LiteralPath (Join-Path $fit.OutputDirectory 'fit.stderr.log') -Encoding UTF8

        $reportPath = Join-Path $fit.OutputDirectory 'alta_db/fmax.rpt'
        $sysclk = $null
        $busclk = $null
        $routeFailed = $false
        if (Test-Path -LiteralPath $reportPath) {
            $report = Get-Content -LiteralPath $reportPath -Raw
            $sysMatch = [regex]::Match($report, 'Fmax:\s+([0-9.]+)MHz, Clock: pll_inst\|clkout0')
            $busMatch = [regex]::Match($report, 'Fmax:\s+([0-9.]+)MHz, Clock: pll_inst\|clkout3')
            if ($sysMatch.Success) { $sysclk = [double]$sysMatch.Groups[1].Value }
            if ($busMatch.Success) { $busclk = [double]$busMatch.Groups[1].Value }
        } else {
            $routeFailed = ($stdout -match 'Routing failed|Failed to route|overflows remain unsolved')
        }

        $passed = ($null -ne $sysclk) -and ($null -ne $busclk) -and ($sysclk -ge 160.0) -and ($busclk -ge 80.0)
        $status = if ($passed) { 'PASS' } elseif ($routeFailed) { 'ROUTE_FAIL' } elseif ($null -eq $sysclk) { 'NO_REPORT' } else { 'TIMING_FAIL' }
        $result = [pscustomobject]@{
            Name = $fit.Configuration.Name
            Seed = $fit.Configuration.Seed
            Retry = $Retry
            Jobs = $Jobs
            AffinityMask = $AffinityMask
            SysclkMHz = $sysclk
            BusclkMHz = $busclk
            Status = $status
            ExitCode = $fit.Process.ExitCode
            ResultDirectory = $fit.OutputDirectory
        }
        [void]$completed.Add($result)
        [void]$running.Remove($fit)
        $fit.Process.Dispose()
        Write-Host ("Completed {0}: {1}, SYSCLK={2}, BUSCLK={3}" -f $result.Name, $result.Status, $result.SysclkMHz, $result.BusclkMHz)
    }

    if ($running.Count -gt 0) {
        Start-Sleep -Milliseconds 500
    }
}

$summaryPath = Join-Path $resultRoot 'batch_summary.csv'
$completed | Sort-Object -Property SysclkMHz -Descending | Export-Csv -LiteralPath $summaryPath -NoTypeInformation -Encoding UTF8
$completed | Sort-Object -Property SysclkMHz -Descending | Format-Table Name, Seed, Status, SysclkMHz, BusclkMHz, ExitCode -AutoSize
Write-Host "Batch results: $resultRoot"
Write-Host "Summary: $summaryPath"
