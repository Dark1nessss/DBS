# Key-level JSON helpers. A JSON file is split into "shared" keys (synced) and LocalKeys (per machine).

function ConvertTo-DbsCanonicalJson {
    param([Parameter(Mandatory)][AllowNull()]$Object, [int]$Indent = 0)
    if ($null -eq $Object) { return 'null' }
    $pad = '  ' * $Indent
    $pad1 = '  ' * ($Indent + 1)

    $isDict = $Object -is [System.Collections.IDictionary]
    if ($isDict -or $Object -is [pscustomobject]) {
        if ($isDict) { $names = [string[]]@($Object.Keys) } else { $names = [string[]]@($Object.PSObject.Properties | ForEach-Object { $_.Name }) }
        if ($names.Count -eq 0) { return '{}' }
        [Array]::Sort($names, [StringComparer]::Ordinal)
        $lines = foreach ($n in $names) {
            if ($isDict) { $v = $Object[$n] } else { $v = $Object.$n }
            $key = ConvertTo-Json -InputObject $n -Compress
            "$pad1$key`: " + (ConvertTo-DbsCanonicalJson -Object $v -Indent ($Indent + 1))
        }
        return "{`n" + ($lines -join ",`n") + "`n$pad}"
    }
    if ($Object -is [System.Array]) {
        if ($Object.Count -eq 0) { return '[]' }
        $lines = foreach ($e in $Object) { $pad1 + (ConvertTo-DbsCanonicalJson -Object $e -Indent ($Indent + 1)) }
        return "[`n" + ($lines -join ",`n") + "`n$pad]"
    }
    return (ConvertTo-Json -InputObject $Object -Compress)
}

function Read-DbsJsonObject {
    param([Parameter(Mandatory)][string]$Path)
    $text = [IO.File]::ReadAllText($Path)
    try { $obj = ConvertFrom-Json -InputObject $text -ErrorAction Stop } catch { throw "invalid JSON: $Path" }
    if ($obj -isnot [pscustomobject]) { throw "invalid JSON: $Path" }
    return $obj
}

function ConvertFrom-DbsJsonText {
    param([Parameter(Mandatory)][string]$Text, [string]$What = 'shared json')
    try { $obj = ConvertFrom-Json -InputObject $Text -ErrorAction Stop } catch { throw "invalid JSON: $What" }
    if ($obj -isnot [pscustomobject]) { throw "invalid JSON: $What" }
    return $obj
}

function Get-DbsSharedJson {
    param([Parameter(Mandatory)][string]$Path, [string[]]$LocalKeys = @())
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $obj = Read-DbsJsonObject -Path $Path
    $shared = [ordered]@{}
    foreach ($p in $obj.PSObject.Properties) {
        if ($LocalKeys -notcontains $p.Name) { $shared[$p.Name] = $p.Value }
    }
    return (ConvertTo-DbsCanonicalJson -Object $shared)
}

function Set-DbsSharedJson {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$SharedJson,
        [string[]]$LocalKeys = @()
    )
    $incoming = ConvertFrom-DbsJsonText -Text $SharedJson
    $merged = [ordered]@{}
    foreach ($p in $incoming.PSObject.Properties) {
        if ($LocalKeys -notcontains $p.Name) { $merged[$p.Name] = $p.Value }
    }
    if (Test-Path -LiteralPath $Path) {
        $existing = Read-DbsJsonObject -Path $Path
        foreach ($k in $LocalKeys) {
            if ($existing.PSObject.Properties.Name -contains $k) { $merged[$k] = $existing.$k }
        }
    }
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $text = (ConvertTo-DbsCanonicalJson -Object $merged) + "`n"
    [IO.File]::WriteAllText($Path, $text, (New-Object Text.UTF8Encoding $false))
}
