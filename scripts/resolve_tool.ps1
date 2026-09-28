function Resolve-ExternalToolPath {
    param(
        [string]$Path,
        [Parameter(Mandatory = $true)][string]$EnvironmentVariable,
        [Parameter(Mandatory = $true)][string[]]$CommandNames,
        [Parameter(Mandatory = $true)][string]$DisplayName
    )

    $candidate = $Path
    if ([string]::IsNullOrWhiteSpace($candidate)) {
        $candidate = [Environment]::GetEnvironmentVariable($EnvironmentVariable)
    }
    if ([string]::IsNullOrWhiteSpace($candidate)) {
        foreach ($commandName in $CommandNames) {
            $command = Get-Command $commandName -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($command) {
                $candidate = $command.Source
                break
            }
        }
    }

    if ([string]::IsNullOrWhiteSpace($candidate) -or !(Test-Path -LiteralPath $candidate -PathType Leaf)) {
        throw "$DisplayName was not found. Set $EnvironmentVariable or add one of [$($CommandNames -join ', ')] to PATH."
    }
    return [IO.Path]::GetFullPath($candidate)
}
