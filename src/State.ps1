# Hashes, the last-sync state file, backups, the run lock and the log. All live in the local dir.

function Get-DbsTextHash {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $bytes = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text)) } finally { $sha.Dispose() }
    return (($bytes | ForEach-Object { $_.ToString('x2') }) -join '')
}

function Get-DbsFileHash {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $bytes = $sha.ComputeHash([IO.File]::ReadAllBytes($Path)) } finally { $sha.Dispose() }
    return (($bytes | ForEach-Object { $_.ToString('x2') }) -join '')
}

function Get-DbsStatePath { Join-Path (Get-DbsLocalDir) 'state.json' }

function Test-DbsStateExists { Test-Path -LiteralPath (Get-DbsStatePath) -PathType Leaf }

function Read-DbsState {
    $p = Get-DbsStatePath
    $state = @{}
    if (-not (Test-Path -LiteralPath $p)) { return $state }
    $obj = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($p))
    foreach ($prop in $obj.PSObject.Properties) { $state[$prop.Name] = [string]$prop.Value }
    return $state
}

function Write-DbsState {
    param([Parameter(Mandatory)][hashtable]$State)
    $ordered = [ordered]@{}
    foreach ($k in ($State.Keys | Sort-Object)) { $ordered[$k] = $State[$k] }
    $json = ConvertTo-Json -InputObject $ordered
    # Write to a temp file and swap it in, so a run killed mid-write cannot leave a truncated state.json.
    $path = Get-DbsStatePath
    $tmp = "$path.tmp"
    [IO.File]::WriteAllText($tmp, $json, (New-Object Text.UTF8Encoding $false))
    if (Test-Path -LiteralPath $path) { [IO.File]::Replace($tmp, $path, [NullString]::Value) } else { Move-Item -LiteralPath $tmp -Destination $path }
}

function Backup-DbsFile {
    param([Parameter(Mandatory)][string]$Path)
    $stamp = (Get-Date).ToString('yyyyMMdd-HHmmss-fff')
    # Short, flat names (hash of the original path + file name) keep us under Windows' 260-char limit
    # no matter how deep the original is; the manifest records where each backup came from.
    $dir = Join-Path (Join-Path (Get-DbsLocalDir) 'backups') $stamp
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $short = (Get-DbsTextHash -Text $Path).Substring(0, 8)
    $dest = Join-Path $dir ("$short-" + (Split-Path -Leaf $Path))
    Copy-Item -LiteralPath $Path -Destination $dest -Force
    [IO.File]::AppendAllText((Join-Path $dir 'zzz-manifest.txt'), "$dest`t$Path`n")
    return $dest
}

function Enter-DbsLock {
    $p = Join-Path (Get-DbsLocalDir) 'sync.lock'
    try {
        return [IO.File]::Open($p, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    } catch [IO.IOException] {
        return $null
    }
}

function Exit-DbsLock {
    param([Parameter(Mandatory)]$Lock)
    $Lock.Dispose()
}

function Write-DbsLog {
    param([Parameter(Mandatory)][string]$Message, [ValidateSet('INFO', 'WARN', 'ERROR')][string]$Level = 'INFO')
    $line = '{0} {1,-5} {2}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Level, $Message
    [IO.File]::AppendAllText((Join-Path (Get-DbsLocalDir) 'sync.log'), $line + "`n")
}
