[CmdletBinding()]
param(
    [string]$AnalysisPath,
    [string]$ArchivePath
)

$ErrorActionPreference = 'Stop'

$archiveDirectory = (Resolve-Path -LiteralPath $PSScriptRoot).Path
$edaDirectory = (Resolve-Path -LiteralPath (Join-Path $archiveDirectory '..')).Path

if ([string]::IsNullOrWhiteSpace($AnalysisPath)) {
    $AnalysisPath = Join-Path $edaDirectory 'analysis'
}
$analysisDirectory = (Resolve-Path -LiteralPath $AnalysisPath).Path

if ([string]::IsNullOrWhiteSpace($ArchivePath)) {
    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $ArchivePath = Join-Path $archiveDirectory "analysis_${stamp}_KST.tar.xz"
}
$archivePathResolved = [IO.Path]::GetFullPath($ArchivePath)
$archiveParent = Split-Path -Parent $archivePathResolved
if (-not (Test-Path -LiteralPath $archiveParent -PathType Container)) {
    New-Item -ItemType Directory -Path $archiveParent | Out-Null
}

if ([IO.Path]::GetExtension($archivePathResolved) -ne '.xz') {
    throw "ArchivePath must end in .tar.xz: $archivePathResolved"
}
if (Test-Path -LiteralPath $archivePathResolved) {
    throw "Archive already exists: $archivePathResolved"
}
if ($archivePathResolved.StartsWith($analysisDirectory + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'The output archive must not be inside the analysis input directory.'
}

$files = @(
    Get-ChildItem -LiteralPath $analysisDirectory -Recurse -File -Force |
        Where-Object {
            $relative = $_.FullName.Substring($analysisDirectory.Length + 1).Replace('\', '/')
            $relative -notmatch '^archive(?:_|/)' -and $_.Name -notlike '*.tar.xz'
        }
)
if ($files.Count -eq 0) {
    throw "No analysis files found under $analysisDirectory"
}

$archiveCreated = $false
try {
    & tar.exe '--exclude=./archive' '--exclude=./archive_*' '--exclude=*.tar.xz' '-cJf' $archivePathResolved '-C' $analysisDirectory '.'
    if ($LASTEXITCODE -ne 0) {
        throw "tar failed with exit code $LASTEXITCODE"
    }
    $archiveCreated = $true

    $records = @(
        foreach ($file in $files) {
            $relative = $file.FullName.Substring($analysisDirectory.Length + 1).Replace('\', '/')
            [ordered]@{
                path = $relative
                bytes = $file.Length
                sha256 = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
            }
        }
    )
    $archiveHash = (Get-FileHash -LiteralPath $archivePathResolved -Algorithm SHA256).Hash
    $manifest = [ordered]@{
        schema = 1
        created_local = (Get-Date).ToString('o')
        source = 'eda/analysis'
        archive = [IO.Path]::GetFileName($archivePathResolved)
        archive_sha256 = $archiveHash
        source_file_count = $records.Count
        source_bytes = [int64](($files | Measure-Object -Property Length -Sum).Sum)
        files = $records
    }
    $manifestPath = "$archivePathResolved.manifest.json"
    $manifestTemp = "$manifestPath.tmp.$PID"
    $manifest | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $manifestTemp -Encoding utf8
    Move-Item -LiteralPath $manifestTemp -Destination $manifestPath

    Write-Output "Created: $archivePathResolved"
    Write-Output "SHA-256: $archiveHash"
    Write-Output "Files: $($records.Count)"
    Write-Output "Bytes: $($manifest.source_bytes)"
}
catch {
    if (Test-Path -LiteralPath "$archivePathResolved.manifest.json.tmp.$PID") {
        Remove-Item -LiteralPath "$archivePathResolved.manifest.json.tmp.$PID" -Force
    }
    if ($archiveCreated -and (Test-Path -LiteralPath $archivePathResolved)) {
        Remove-Item -LiteralPath $archivePathResolved -Force
    }
    throw
}
