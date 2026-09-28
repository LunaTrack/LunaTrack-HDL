param([string]$PioPath = '')
$ErrorActionPreference = 'Stop'
$workspaceDir = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'resolve_tool.ps1')
$PioPath = Resolve-ExternalToolPath -Path $PioPath -EnvironmentVariable 'PLATFORMIO_PIO' -CommandNames @('pio.exe', 'pio') -DisplayName 'PlatformIO pio'
$pio = $PioPath
& $pio run -e debug -t prelogic --project-dir $workspaceDir
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

# The vendor generator always emits the optional IP bus_clock interface, even
# without a BUSCLK directive. This project has one clock domain, so remove
# that unused port and connection after every generation (no vendor edits).
$utf8 = New-Object System.Text.UTF8Encoding($false)
foreach ($name in @('board.v', 'facial_v2.v')) {
    $generatedPath = Join-Path $workspaceDir "logic/$name"
    $generatedText = [IO.File]::ReadAllText($generatedPath)
    $generatedText = [regex]::Replace($generatedText, '(?m)^.*\b(?:bus_clock|bus_clk)\b.*\r?\n', '')
    [IO.File]::WriteAllText($generatedPath, $generatedText, $utf8)
}

# prelogic regenerates af_map.tcl from the vendor template. Keep the process
# lowering needed by inferred RAM wrappers and the small DPCM context arrays.
$mapPath = Join-Path $workspaceDir 'logic/af_map.tcl'
$mapText = [IO.File]::ReadAllText($mapPath)
$anchor = '(?m)^    flatten -separator \|\r?\n(?=\r?\n#map_ffram:)'
if ([regex]::IsMatch($mapText, $anchor)) {
    $replacement = @(
        '    flatten -separator |',
        '    # RAM wrappers introduce processes after the earlier proc pass. Lower them',
        '    # before memory_map, otherwise the remaining context arrays are skipped.',
        '    yosys proc',
        ''
    ) -join [Environment]::NewLine
    $mapText = [regex]::Replace($mapText, $anchor, $replacement)
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($mapPath, $mapText, $utf8)
} elseif (![regex]::IsMatch($mapText, '(?s)flatten -separator \|\s*(?:#[^\r\n]*\s*)*yosys proc\s*#map_ffram:')) {
    throw 'Generated af_map.tcl has an unexpected RAM-wrapper mapping sequence'
}
