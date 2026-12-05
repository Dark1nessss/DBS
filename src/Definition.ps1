# Loads program definition files (programs/*.psd1) and per-machine overrides.

function Get-DbsOverrides {
    $p = Join-Path (Get-DbsLocalDir) 'overrides.psd1'
    if (-not (Test-Path -LiteralPath $p)) { return @{} }
    return (Import-PowerShellDataFile -LiteralPath $p)
}

function Import-DbsDefinition {
    param(
        [Parameter(Mandatory)][string]$Path,
        [hashtable]$Overrides = @{},
        [Alias('RepoRoot')][string]$DataRoot = (Get-DbsDataRoot)
    )
    $d = Import-PowerShellDataFile -LiteralPath $Path
    if (-not $d.Name) { throw "definition '$Path' has no Name" }
    $ov = @{}
    if ($Overrides.ContainsKey($d.Name)) { $ov = $Overrides[$d.Name] }
    $skip = @($ov.SkipItems | Where-Object { $_ })
    $extra = @($ov.ExtraLocalKeys | Where-Object { $_ })
    $os = Get-DbsOs

    $items = foreach ($it in @($d.Items)) {
        if ('Json', 'File', 'Folder' -notcontains $it.Type) { throw "unknown Type '$($it.Type)' in item '$($it.Id)' of $($d.Name)" }
        if ($skip -contains $it.Id) { continue }
        $raw = $it[$os]
        if (-not $raw) { continue }
        [pscustomobject]@{
            Id          = $it.Id
            Type        = $it.Type
            MachinePath = Expand-DbsPath $raw
            RepoPath    = Join-Path $DataRoot (Join-Path 'files' ($it.Repo -replace '/', '\'))
            LocalKeys   = @(@($it.LocalKeys) + $extra | Where-Object { $_ })
            Exclude     = @($it.Exclude | Where-Object { $_ })
        }
    }
    [pscustomobject]@{ Name = $d.Name; PostApply = $d.PostApply; Items = @($items) }
}

function Get-DbsPrograms {
    # Built-in definitions first, then the owner's data definitions; a data definition replaces a built-in of the same Name.
    # With -Errors (a list), a definition that fails to load is reported there and the others still load.
    param(
        [Parameter(Mandatory)][Alias('RepoRoot')][string]$DataRoot,
        [string]$BuiltinDir = (Get-DbsBuiltinDir),
        [hashtable]$Overrides = @{},
        [System.Collections.IList]$Errors = $null
    )
    $byName = [ordered]@{}
    foreach ($dir in @($BuiltinDir, (Join-Path $DataRoot 'programs'))) {
        if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { continue }
        foreach ($f in (Get-ChildItem -LiteralPath $dir -Filter *.psd1 -File)) {
            try {
                $d = Import-DbsDefinition -Path $f.FullName -Overrides $Overrides -DataRoot $DataRoot
                $byName[$d.Name] = $d
            } catch {
                if ($null -eq $Errors) { throw }
                [void]$Errors.Add([pscustomobject]@{ Program = $f.Name; Item = ''; RelativePath = ''; Action = 'Load'; Status = 'Error'; Message = $_.Exception.Message })
            }
        }
    }
    return @($byName.Values)
}
