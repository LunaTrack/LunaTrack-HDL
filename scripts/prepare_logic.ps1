$ErrorActionPreference = 'Stop'
$workspaceDir = Split-Path -Parent $PSScriptRoot
$pio = 'C:\Users\user\.platformio\penv\Scripts\pio.exe'
& $pio run -e debug -t prelogic --project-dir $workspaceDir
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
