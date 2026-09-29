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
    process through the existing Windows START command.  COUNT selects the
    first COUNT rows from the explicit experiment matrix.

.EXAMPLE
    .\scripts\fit_timing_batch.ps1 -Jobs 6 -Count 36 -Retry 3 -RegressionLog logic/build/regression.log
#>

param(
    [ValidateRange(1, 8)]
    [int]$Jobs = 6,

    [ValidateRange(1, 48)]
    [int]$Count = 36,

    [ValidateRange(0, 100)]
    [int]$Retry = 3,

    [string]$BatchTag = '',

    [string]$AffinityMask = '',

    [string]$MapDirectory = '',

    [Parameter(Mandatory = $true)][string]$RegressionLog,

    [string]$AgmToolPath = ''
)

$ErrorActionPreference = 'Stop'

$workspaceDir = Split-Path -Parent $PSScriptRoot
$logicDir = Join-Path $workspaceDir 'logic'
. (Join-Path $PSScriptRoot 'resolve_tool.ps1')
$AgmToolPath = Resolve-ExternalToolPath -Path $AgmToolPath -EnvironmentVariable 'AGM_TOOL_PATH' -CommandNames @('af_cmd.bat', 'af_cmd') -DisplayName 'AGM af_cmd'

if ($BatchTag -and $BatchTag -notmatch '^[a-zA-Z0-9_-]+$') { throw 'Invalid BatchTag' }

if ($BatchTag -eq '') {
    $BatchTag = Get-Date -Format 'yyyyMMdd_HHmmss'
}

$resultRoot = Join-Path $workspaceDir ("logic/build/timing_batch_{0}" -f $BatchTag)
if (Test-Path -LiteralPath $resultRoot) {
    throw "Batch result directory already exists: $resultRoot. Choose another -BatchTag."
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

    [pscustomobject]@{ Name = 'seed3_base';              Seed = 3;    Fitting = 'timing_more'; Effort = 'highest'; Skew = 'boosted';  HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed7_base';              Seed = 7;    Fitting = 'timing_more'; Effort = 'highest'; Skew = 'boosted';  HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed11_base';             Seed = 11;   Fitting = 'timing_more'; Effort = 'highest'; Skew = 'boosted';  HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed21_base';             Seed = 21;   Fitting = 'timing_more'; Effort = 'highest'; Skew = 'boosted';  HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed84_base';             Seed = 84;   Fitting = 'timing_more'; Effort = 'highest'; Skew = 'boosted';  HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed256_base';            Seed = 256;  Fitting = 'timing_more'; Effort = 'highest'; Skew = 'boosted';  HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed314_base';            Seed = 314;  Fitting = 'timing_more'; Effort = 'highest'; Skew = 'boosted';  HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed512_base';            Seed = 512;  Fitting = 'timing_more'; Effort = 'highest'; Skew = 'boosted';  HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed777_base';            Seed = 777;  Fitting = 'timing_more'; Effort = 'highest'; Skew = 'boosted';  HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed1001_base';           Seed = 1001; Fitting = 'timing_more'; Effort = 'highest'; Skew = 'boosted';  HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed2024_base';           Seed = 2024; Fitting = 'timing_more'; Effort = 'highest'; Skew = 'boosted';  HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed7_advanced_default';  Seed = 7;    Fitting = 'timing_more'; Effort = 'highest'; Skew = 'advanced'; HoldX = 'default';    Skope = 'all'; Tuning = 'sharpest' }

    # Additional skew/hold/fitting/effort alternatives; preserve the original matrix.
    [pscustomobject]@{ Name = 'seed42_basic_aggressive_timing_more_highest'; Seed = 42; Fitting = 'timing_more'; Effort = 'highest'; Skew = 'basic'; HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed666_basic_aggressive_timing_more_highest'; Seed = 666; Fitting = 'timing_more'; Effort = 'highest'; Skew = 'basic'; HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed777_basic_aggressive_timing_more_highest'; Seed = 777; Fitting = 'timing_more'; Effort = 'highest'; Skew = 'basic'; HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed888_basic_aggressive_timing_more_highest'; Seed = 888; Fitting = 'timing_more'; Effort = 'highest'; Skew = 'basic'; HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed42_basic_default_timing_more_highest'; Seed = 42; Fitting = 'timing_more'; Effort = 'highest'; Skew = 'basic'; HoldX = 'default'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed666_basic_default_timing_more_highest'; Seed = 666; Fitting = 'timing_more'; Effort = 'highest'; Skew = 'basic'; HoldX = 'default'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed777_basic_default_timing_highest'; Seed = 777; Fitting = 'timing'; Effort = 'highest'; Skew = 'basic'; HoldX = 'default'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed888_basic_default_timing_highest'; Seed = 888; Fitting = 'timing'; Effort = 'highest'; Skew = 'basic'; HoldX = 'default'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed42_advanced_aggressive_timing_more_highest'; Seed = 42; Fitting = 'timing_more'; Effort = 'highest'; Skew = 'advanced'; HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed777_advanced_aggressive_timing_high'; Seed = 777; Fitting = 'timing'; Effort = 'high'; Skew = 'advanced'; HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed666_aggressive_aggressive_timing_more_high'; Seed = 666; Fitting = 'timing_more'; Effort = 'high'; Skew = 'aggressive'; HoldX = 'aggressive'; Skope = 'all'; Tuning = 'sharpest' }
    [pscustomobject]@{ Name = 'seed888_boosted_default_timing_more_high'; Seed = 888; Fitting = 'timing_more'; Effort = 'high'; Skew = 'boosted'; HoldX = 'default'; Skope = 'all'; Tuning = 'sharpest' }
)

if ($Count -gt $configurations.Count) {
    throw "Requested Count=$Count but the experiment matrix contains only $($configurations.Count) configurations."
}
$configurations = @($configurations | Select-Object -First $Count)

New-Item -ItemType Directory -Path $resultRoot -Force | Out-Null


# Verify source provenance before freezing all inputs for this batch.
if (!$MapDirectory) { $MapDirectory=$logicDir }
$MapDirectory=[IO.Path]::GetFullPath($MapDirectory)
$RegressionLog=[IO.Path]::GetFullPath($RegressionLog)
if (!(Get-Content -LiteralPath $RegressionLog -Raw).Contains('REGRESSION PASS:')) { throw 'Passing regression log required' }
$mapping=Get-Content "$MapDirectory/build/mapping_manifest.json" -Raw | ConvertFrom-Json
foreach ($inputFile in $mapping.inputs) {
    $inputPath=$inputFile.path
    if (![IO.Path]::IsPathRooted($inputPath)) { $inputPath=Join-Path $MapDirectory $inputPath }
    if ((Get-FileHash -LiteralPath $inputPath -Algorithm SHA256).Hash -ne $inputFile.sha256) { throw "Mapped input changed: $inputPath" }
}
$utf8=New-Object Text.UTF8Encoding($false)
function Save-Json($Path,$Value) { [IO.File]::WriteAllText($Path,($Value | ConvertTo-Json -Depth 8),$utf8) }
$sourceDir=Join-Path $resultRoot 'inputs'
New-Item -ItemType Directory -Path $sourceDir | Out-Null
Copy-Item "$MapDirectory/board.vqm" $sourceDir
Copy-Item "$MapDirectory/build/mapping_manifest.json" $sourceDir
Copy-Item "$MapDirectory/alta_logs/map.log" "$sourceDir/source_map.log"
Copy-Item $RegressionLog "$sourceDir/regression.log"
$fitInputs=@('board.vqm','board.proj','board.sdc','board.vex','board.asf','board.pre.asf','board.post.asf','af_ip.tcl')
foreach ($name in @('board.proj','board.sdc','board.vex','board.asf','board.pre.asf','board.post.asf','af_ip.tcl','af_run.tcl')) { Copy-Item (Join-Path $logicDir $name) $sourceDir }
$hashes=@{}
foreach ($file in Get-ChildItem $sourceDir -File) { $hashes[$file.Name]=(Get-FileHash $file.FullName -Algorithm SHA256).Hash }
function Read-Number($Text,$Pattern) {
    $match=[regex]::Match($Text,$Pattern)
    if ($match.Success) { return [double]$match.Groups[1].Value }
    return $null
}
function Read-Report($Directory,$Name) {
    $path=Join-Path $Directory "alta_db/$Name"
    if (Test-Path $path) { return [IO.File]::ReadAllText($path) }
    return ''
}

$manifest = [pscustomobject]@{
    CreatedAtUtc  = (Get-Date).ToUniversalTime().ToString('o')
    Workspace     = $workspaceDir
    Jobs          = $Jobs
    Count         = $Count
    Retry         = $Retry
    AffinityMask  = $AffinityMask
    MapDirectory = $MapDirectory
    InputSha256 = $hashes
    SourcesVerified = $true
    SysclkTargetMHz = 160
    PclkTargetMHz = 14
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
    foreach ($name in $fitInputs) { Copy-Item -LiteralPath (Join-Path $sourceDir $name) -Destination $OutputDirectory }
    $prefix = @(
        "set SEED $($Configuration.Seed)", "set RESULT_DIR {$agmResultDirectory}",
        'set QUARTUS_SDC true', "set RETRY $Retry", 'set MODE NATIVE', 'set FLOW ALL',
        "set FITTING $($Configuration.Fitting)", "set EFFORT $($Configuration.Effort)",
        "set HOLDX $($Configuration.HoldX)", "set SKEW $($Configuration.Skew)",
        "set SKOPE $($Configuration.Skope)", "set TUNING $($Configuration.Tuning)",
        'puts "BATCH FIT: SEED=$SEED RETRY=$RETRY SKEW=$SKEW HOLDX=$HOLDX FITTING=$FITTING EFFORT=$EFFORT SKOPE=$SKOPE TUNING=$TUNING"', ''
    ) -join "`n"
    [IO.File]::WriteAllText((Join-Path $OutputDirectory 'af_run.tcl'), $prefix + [IO.File]::ReadAllText("$sourceDir/af_run.tcl"), $utf8)
    if ([string]::IsNullOrWhiteSpace($AffinityMask)) {
        $command = 'call "{0}" -B --batch --mode NATIVE --retry {1}' -f $AgmToolPath, $Retry
    } else {
        if ($AffinityMask -notmatch '^[a-fA-F0-9]+$') { throw 'AffinityMask must be hexadecimal' }
        $command = 'start "" /wait /b /affinity {0} "{1}" -B --batch --mode NATIVE --retry {2}' -f $AffinityMask, $AgmToolPath, $Retry
    }

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = 'cmd.exe'
    $startInfo.Arguments = "/d /c $command"
    $startInfo.WorkingDirectory = $OutputDirectory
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

        $console=$stdout+"`n"+$stderr
        [IO.File]::WriteAllText("$($fit.OutputDirectory)/console.log",$console,$utf8)
        $fmax=Read-Report $fit.OutputDirectory 'fmax.rpt'
        $setup=Read-Report $fit.OutputDirectory 'setup_summary.rpt'
        $hold=Read-Report $fit.OutputDirectory 'hold_summary.rpt'
        $clocks=@{}
        $constraints=@{}
        foreach ($m in [regex]::Matches($fmax,'User constraint:\s*([0-9.]+)MHz, Fmax:\s*([0-9.]+)MHz, Clock:\s*([^\r\n]+)')) {
            $clockName=$m.Groups[3].Value.Trim()
            $clocks[$clockName]=[double]$m.Groups[2].Value
            $constraints[$clockName]=[double]$m.Groups[1].Value
        }
        $sys=$clocks['pll_inst|clkout0']
        $setupSlack=Read-Number $setup 'Worst setup:\s*([-0-9.]+), with clock pll_inst\|clkout0'
        $holdSlack=Read-Number $hold 'Worst\s+hold:\s*([-0-9.]+), with clock pll_inst\|clkout0'
        $negativeSlacks=@([regex]::Matches($setup+$hold,'(?:Slack:|Worst\s+(?:setup|hold):)\s*([-0-9.]+)') | Where-Object { [double]$_.Groups[1].Value -lt 0 })
        $totals=@([regex]::Matches($console,'Total (\d+) fatals, (\d+) errors, (\d+) warnings')) | Select-Object -Last 1
        $route=@([regex]::Matches($console,'iter = .*?overflow#\s*:\s*(\d+), conflict#\s*:\s*(\d+)')) | Select-Object -Last 1
        $errors=if ($totals) { [int]$totals.Groups[1].Value+[int]$totals.Groups[2].Value } else { $null }
        $routeClean=$route -and [int]$route.Groups[1].Value -eq 0 -and [int]$route.Groups[2].Value -eq 0
        $clocksPass=$null -ne $sys -and $sys -ge 160 -and $constraints['pll_inst|clkout0'] -eq 160
        foreach ($camera in 0..2) { $c="dvp${camera}_pclk"; $clocksPass=$clocksPass -and $clocks.ContainsKey($c) -and $clocks[$c] -ge 14 }
        $netlistMatch=(Get-FileHash "$($fit.OutputDirectory)/board.vqm" -Algorithm SHA256).Hash -eq $hashes['board.vqm']
        $status=if (!$netlistMatch) {'INPUT_CHANGED'} elseif ($fit.Process.ExitCode -ne 0 -or $errors -gt 0) {'TOOL_ERROR'} elseif (!$fmax -or !$setup -or !$hold -or $null -eq $errors) {'INCOMPLETE'} elseif (!$routeClean) {'ROUTE_FAIL'} elseif (!$clocksPass -or $null -eq $setupSlack -or $null -eq $holdSlack -or $setupSlack -lt 0 -or $holdSlack -lt 0 -or $negativeSlacks.Count -gt 0) {'TIMING_FAIL'} elseif (!(Test-Path "$($fit.OutputDirectory)/board.bin")) {'NO_BINARY'} else {'PASS'}
        $result=[pscustomobject]@{Name=$fit.Configuration.Name;Seed=$fit.Configuration.Seed;Skew=$fit.Configuration.Skew;Fitting=$fit.Configuration.Fitting;Effort=$fit.Configuration.Effort;HoldX=$fit.Configuration.HoldX;Skope=$fit.Configuration.Skope;Tuning=$fit.Configuration.Tuning;Retry=$Retry;Jobs=$Jobs;AffinityMask=$AffinityMask;SysclkMHz=$sys;SetupSlackNs=$setupSlack;HoldSlackNs=$holdSlack;Status=$status;ExitCode=$fit.Process.ExitCode;ToolErrors=$errors;FinalOverflow=$(if($route){[int]$route.Groups[1].Value}else{$null});FinalConflict=$(if($route){[int]$route.Groups[2].Value}else{$null});LogicSlices=(Read-Number $console 'Logic\s+Slices\s*:\s*(\d+)/(\d+)');Clocks=$clocks;NetlistVerified=$netlistMatch;BinarySha256=$(if(Test-Path "$($fit.OutputDirectory)/board.bin"){(Get-FileHash "$($fit.OutputDirectory)/board.bin" -Algorithm SHA256).Hash}else{$null});ResultDirectory=$fit.OutputDirectory}
        Save-Json "$($fit.OutputDirectory)/summary.json" $result
        [void]$completed.Add($result)
        [void]$running.Remove($fit)
        $fit.Process.Dispose()
        $completed | Sort-Object SysclkMHz -Descending | Select-Object * -ExcludeProperty Clocks |
            Export-Csv -LiteralPath (Join-Path $resultRoot 'batch_summary.csv') -NoTypeInformation -Encoding UTF8
        Write-Host ("Completed {0}: {1}, SYSCLK={2}, setup={3}, hold={4}, errors={5}" -f $result.Name, $result.Status, $result.SysclkMHz, $result.SetupSlackNs, $result.HoldSlackNs, $result.ToolErrors)
    }

    if ($running.Count -gt 0) {
        Start-Sleep -Milliseconds 500
    }
}

$summaryPath = Join-Path $resultRoot 'batch_summary.csv'
$completed | Sort-Object -Property SysclkMHz -Descending | Select-Object * -ExcludeProperty Clocks | Export-Csv -LiteralPath $summaryPath -NoTypeInformation -Encoding UTF8
$completed | Sort-Object -Property SysclkMHz -Descending | Format-Table Name, Seed, Skew, Fitting, Effort, HoldX, Status, SysclkMHz, SetupSlackNs, HoldSlackNs, ToolErrors -AutoSize
Write-Host "Batch results: $resultRoot"
Write-Host "Summary: $summaryPath"

if (@($completed | Where-Object Status -eq 'PASS').Count -eq 0) { exit 2 }
