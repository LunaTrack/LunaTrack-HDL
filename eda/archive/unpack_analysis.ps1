[CmdletBinding()]
param(
    [string]$ArchivePath,
    [string]$Destination
)

$ErrorActionPreference = 'Stop'

$archiveDirectory = (Resolve-Path -LiteralPath $PSScriptRoot).Path
$edaDirectory = (Resolve-Path -LiteralPath (Join-Path $archiveDirectory '..')).Path

if ([string]::IsNullOrWhiteSpace($ArchivePath)) {
    $candidates = @(
        Get-ChildItem -LiteralPath $archiveDirectory -File -Filter 'analysis_*.tar.xz' |
            ForEach-Object {
                if ($_.Name -match '^analysis_(?<date>\d{8})_(?<time>\d{6})(?:_KST)?\.tar\.xz$') {
                    try {
                        $stamp = [datetime]::ParseExact("$($Matches.date)_$($Matches.time)", 'yyyyMMdd_HHmmss', $null)
                        [PSCustomObject]@{ File = $_; Stamp = $stamp }
                    }
                    catch {
                        # Ignore files whose timestamp is not valid.
                    }
                }
            } |
            Sort-Object Stamp -Descending
    )
    if ($candidates.Count -eq 0) {
        throw "No timestamped analysis archive found under $archiveDirectory"
    }
    $ArchivePath = $candidates[0].File.FullName
}
$archivePathResolved = (Resolve-Path -LiteralPath $ArchivePath).Path
if (-not $archivePathResolved.EndsWith('.tar.xz', [StringComparison]::OrdinalIgnoreCase)) {
    throw "Archive must be a .tar.xz file: $archivePathResolved"
}

if ([string]::IsNullOrWhiteSpace($Destination)) {
    $Destination = Join-Path $edaDirectory 'analysis'
}
$destinationPath = [IO.Path]::GetFullPath($Destination)
$destinationParent = Split-Path -Parent $destinationPath
if (-not (Test-Path -LiteralPath $destinationParent -PathType Container)) {
    New-Item -ItemType Directory -Path $destinationParent | Out-Null
}

$entries = @(tar.exe '-tJf' $archivePathResolved)
if ($LASTEXITCODE -ne 0) {
    throw "Could not list archive: $archivePathResolved"
}
foreach ($entry in $entries) {
    $name = $entry.Trim().Replace('\', '/')
    if ([string]::IsNullOrWhiteSpace($name) -or $name -eq './' -or $name -eq '.') {
        continue
    }
    if ($name -match '^(?:/|[A-Za-z]:/)' -or ($name -split '/' | Where-Object { $_ -eq '..' })) {
        throw "Unsafe archive path: $name"
    }
}

$manifestPath = "$archivePathResolved.manifest.json"
$manifest = $null
if (Test-Path -LiteralPath $manifestPath -PathType Leaf) {
    $manifest = Get-Content -Raw -LiteralPath $manifestPath | ConvertFrom-Json
    $actualHash = (Get-FileHash -LiteralPath $archivePathResolved -Algorithm SHA256).Hash
    if ($manifest.archive_sha256 -and $manifest.archive_sha256 -ne $actualHash) {
        throw "Archive SHA-256 does not match manifest: $archivePathResolved"
    }
}

$destinationDisplay = $destinationPath.TrimEnd('\') + '\'
Write-Host "Unpacking archive $archivePathResolved to $destinationDisplay"
if (Test-Path -LiteralPath $destinationPath -PathType Container) {
    $existing = @(Get-ChildItem -LiteralPath $destinationPath -Force)
    if ($existing.Count -gt 0) {
        Write-Host 'Destination contains existing files; matching files may be overwritten.' -ForegroundColor Yellow
    }
}
$answer = Read-Host 'Proceed? (y/n)'
if ($answer.Trim().ToLowerInvariant() -ne 'y') {
    Write-Output 'Cancelled.'
    exit 0
}

if (-not (Test-Path -LiteralPath $destinationPath -PathType Container)) {
    New-Item -ItemType Directory -Path $destinationPath | Out-Null
}

# New archives contain the contents of analysis/ directly. Older archives may
# contain a top-level analysis/ directory; extract those one level above.
$hasTopLevelAnalysis = @($entries | Where-Object { $_.Trim().Replace('\', '/') -match '^\.?/?analysis(?:/|$)' }).Count -gt 0
$extractRoot = $destinationPath
if ($hasTopLevelAnalysis) {
    $extractRoot = Split-Path -Parent $destinationPath
    if (-not (Test-Path -LiteralPath $extractRoot -PathType Container)) {
        New-Item -ItemType Directory -Path $extractRoot | Out-Null
    }
}

& tar.exe '-xJf' $archivePathResolved '-C' $extractRoot
if ($LASTEXITCODE -ne 0) {
    throw "tar extraction failed with exit code $LASTEXITCODE"
}

if ($manifest -and $manifest.files) {
    foreach ($record in $manifest.files) {
        $restored = Join-Path $destinationPath ($record.path.Replace('/', '\'))
        if (-not (Test-Path -LiteralPath $restored -PathType Leaf)) {
            throw "Manifest file missing after extraction: $($record.path)"
        }
        $restoredHash = (Get-FileHash -LiteralPath $restored -Algorithm SHA256).Hash
        if ($restoredHash -ne $record.sha256) {
            throw "Manifest hash mismatch after extraction: $($record.path)"
        }
    }
    Write-Output "Verified $($manifest.files.Count) files against manifest."
}
Write-Output "Restored: $destinationPath"
