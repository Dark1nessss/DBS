# Claude Code specifics: make the plugin/marketplace list in settings.json real on this machine.

function Invoke-DbsClaude {
    param([Parameter(Mandatory)][string[]]$Arguments)
    if (-not (Get-Command claude -ErrorAction SilentlyContinue)) {
        return [pscustomobject]@{ ExitCode = -1; Output = 'claude CLI not found on PATH' }
    }
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { $out = (& claude @Arguments 2>&1 | Out-String).Trim(); $code = $LASTEXITCODE } finally { $ErrorActionPreference = $prev }
    return [pscustomobject]@{ ExitCode = $code; Output = $out }
}

function Install-DbsClaudePlugins {
    param([Parameter(Mandatory)][string]$SettingsPath)
    $results = New-Object System.Collections.ArrayList
    if (-not (Test-Path -LiteralPath $SettingsPath)) { return @() }
    $s = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($SettingsPath))

    $steps = New-Object System.Collections.ArrayList
    if ($s.PSObject.Properties.Name -contains 'extraKnownMarketplaces') {
        foreach ($m in $s.extraKnownMarketplaces.PSObject.Properties) {
            $src = $m.Value.source
            if ($src.source -eq 'github') { $arg = $src.repo }
            elseif ($src.source -eq 'git') { $arg = $src.url }
            else { [void]$results.Add([pscustomobject]@{ Plugin = "marketplace:$($m.Name)"; Status = 'Skipped'; Message = "unsupported source type '$($src.source)'" }); continue }
            [void]$steps.Add(@{ Name = "marketplace:$($m.Name)"; Args = @('plugin', 'marketplace', 'add', $arg) })
        }
    }
    if ($s.PSObject.Properties.Name -contains 'enabledPlugins') {
        foreach ($p in $s.enabledPlugins.PSObject.Properties) {
            if ($p.Value -eq $true) { [void]$steps.Add(@{ Name = $p.Name; Args = @('plugin', 'install', $p.Name) }) }
        }
    }

    foreach ($step in $steps) {
        $r = Invoke-DbsClaude -Arguments $step.Args
        if ($r.ExitCode -eq -1) {
            return @([pscustomobject]@{ Plugin = '*'; Status = 'Skipped'; Message = $r.Output })
        }
        if ($r.ExitCode -eq 0 -or $r.Output -match 'already') {
            [void]$results.Add([pscustomobject]@{ Plugin = $step.Name; Status = 'Installed'; Message = '' })
        } else {
            [void]$results.Add([pscustomobject]@{ Plugin = $step.Name; Status = 'Error'; Message = $r.Output })
        }
    }
    return @($results)
}
