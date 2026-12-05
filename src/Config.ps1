# Per-machine config: where the private data repo is cloned (the "data root") and which repo it is.

function Get-DbsConfig {
    $cfg = [pscustomobject]@{ DataRoot = (Join-Path $HOME 'dbs-data'); DataRepo = '' }
    $p = Join-Path (Get-DbsLocalDir) 'config.json'
    if (Test-Path -LiteralPath $p) {
        $o = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($p))
        if ($o.DataRoot) { $cfg.DataRoot = [string]$o.DataRoot }
        if ($o.DataRepo) { $cfg.DataRepo = [string]$o.DataRepo }
    }
    return $cfg
}

function Set-DbsConfig {
    param([Parameter(Mandatory)][string]$DataRoot, [Parameter(Mandatory)][string]$DataRepo)
    $json = ConvertTo-Json -InputObject ([ordered]@{ DataRoot = $DataRoot; DataRepo = $DataRepo })
    [IO.File]::WriteAllText((Join-Path (Get-DbsLocalDir) 'config.json'), $json, (New-Object Text.UTF8Encoding $false))
}

function Get-DbsDataRoot { (Get-DbsConfig).DataRoot }

function Get-DbsBuiltinDir {
    # DBS_BUILTIN_DIR lets tests (and nothing else) point away from the tool's own definitions.
    if ($env:DBS_BUILTIN_DIR) { return $env:DBS_BUILTIN_DIR }
    if ($script:DbsBuiltinDir) { return $script:DbsBuiltinDir }
    return (Join-Path (Get-DbsRepoRoot) 'programs')
}
