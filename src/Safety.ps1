# Hard denylist and secret scan. Nothing here is overridable by definitions or overrides.

$script:DbsDeniedSegments = @('sessions', 'session-env', 'paste-cache', 'cache', 'caches')
$script:DbsDeniedNames = @(
    '.credentials.json', 'history.jsonl', '*credentials*', '*token*', '*secret*',
    '*.pem', '*.key', 'id_rsa*', 'id_ed25519*', '*apikey*', '*api-key*', '*api_key*'
)

function Test-DbsDenied {
    param([Parameter(Mandatory)][string]$RelativePath)
    $parts = @($RelativePath -split '[\\/]' | Where-Object { $_ })
    foreach ($seg in $parts) {
        if ($script:DbsDeniedSegments -contains $seg.ToLowerInvariant()) { return $true }
        foreach ($pat in $script:DbsDeniedNames) { if ($seg -like $pat) { return $true } }
    }
    return $false
}

$script:DbsSecretPatterns = @(
    @{ Name = 'Anthropic key';    Regex = 'sk-ant-[A-Za-z0-9_-]{20,}' },
    @{ Name = 'GitHub token';     Regex = 'ghp_[A-Za-z0-9]{36}' },
    @{ Name = 'GitHub PAT';       Regex = 'github_pat_[A-Za-z0-9_]{20,}' },
    @{ Name = 'AWS access key';   Regex = 'AKIA[0-9A-Z]{16}' },
    @{ Name = 'Slack token';      Regex = 'xox[baprs]-[A-Za-z0-9-]{10,}' },
    @{ Name = 'Private key';      Regex = '-----BEGIN [A-Z ]*PRIVATE KEY-----' },
    @{ Name = 'Generic secret';   Regex = '(?i)(api[_-]?key|secret|token|password)\s*["'':=]+\s*["'']?[A-Za-z0-9/+_-]{20,}' }
)

function Find-DbsSecret {
    param([Parameter(Mandatory)][string]$Path)
    $bytes = [IO.File]::ReadAllBytes($Path)
    $len = $bytes.Length
    if ($len -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        $text = [Text.Encoding]::Unicode.GetString($bytes)
    } elseif ($len -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) {
        $text = [Text.Encoding]::BigEndianUnicode.GetString($bytes)
    } elseif ($bytes -contains 0) {
        # No BOM: PowerShell 5.1's `>` writes UTF-16. Text in UTF-16 has NULs alternating, real binary does not.
        $nul = 0; $odd = 0
        for ($i = 0; $i -lt $len; $i++) { if ($bytes[$i] -eq 0) { $nul++; if ($i % 2 -eq 1) { $odd++ } } }
        if ($nul -ge ($len / 4) -and $odd -ge (0.9 * $nul)) { $text = [Text.Encoding]::Unicode.GetString($bytes) }
        elseif ($nul -ge ($len / 4) -and ($nul - $odd) -ge (0.9 * $nul)) { $text = [Text.Encoding]::BigEndianUnicode.GetString($bytes) }
        else { return @() }
    } else {
        $text = [Text.Encoding]::UTF8.GetString($bytes)
    }
    $hits = foreach ($p in $script:DbsSecretPatterns) {
        if ($text -match $p.Regex) { $p.Name }
    }
    return @($hits)
}
