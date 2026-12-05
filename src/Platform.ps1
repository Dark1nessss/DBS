# OS-neutral platform helpers. OS-specific behaviour lives only here and in Platform.Windows.ps1.

function Get-DbsOs {
    if ($env:OS -eq 'Windows_NT') { return 'Windows' }
    if ((Get-Variable -Name IsMacOS -ValueOnly -ErrorAction SilentlyContinue)) { return 'macOS' }
    return 'Linux'
}

function Get-DbsLocalDir {
    if ($env:DBS_HOME) { $dir = $env:DBS_HOME }
    elseif ((Get-DbsOs) -eq 'Windows') { $dir = Join-Path $env:LOCALAPPDATA 'dbs' }
    else { $dir = Join-Path $HOME '.local/state/dbs' }
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    return $dir
}

function Expand-DbsPath {
    param([Parameter(Mandatory)][string]$Path)
    $p = [Environment]::ExpandEnvironmentVariables($Path)
    if ($p -eq '~' -or $p.StartsWith('~/') -or $p.StartsWith('~\')) { $p = $HOME + $p.Substring(1) }
    return $p
}

function Get-DbsRepoRoot {
    return (Split-Path $PSScriptRoot -Parent)
}
