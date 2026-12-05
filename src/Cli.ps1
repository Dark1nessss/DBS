# Command launcher: Start-Dbs parses $args-style input and runs Invoke-DbsCommand.
# No param() blocks at script level anywhere, so the same code works from a file and under `irm | iex`.

$script:DbsCommands = @('sync', 'status', 'diff', 'resolve', 'add', 'install-schedule', 'setup', 'update', 'menu')

function Format-DbsResults {
    param($Results)
    $rows = @($Results | Where-Object { -not ($_.Action -eq 'None' -and $_.Status -eq 'Done') })
    if ($rows.Count -eq 0) { return 'Everything is in sync.' }
    ($rows | Format-Table Program, Item, RelativePath, Action, Status, Message -AutoSize -Wrap | Out-String).TrimEnd()
}

function Get-DbsSelfPath {
    # The script the scheduled task should run: the installed local copy if there is one, else the entry script.
    $local = Join-Path (Get-DbsLocalDir) 'dbs.ps1'
    if (Test-Path -LiteralPath $local) { return $local }
    if ($script:DbsEntryPath -and (Test-Path -LiteralPath $script:DbsEntryPath)) { return $script:DbsEntryPath }
    throw 'cannot tell which script to schedule; run Set up this machine from the menu first'
}

function Invoke-DbsCommand {
    param(
        [Parameter(Mandatory)][string]$Command,
        [string]$Name,
        [string]$Use,
        [switch]$DryRun,
        [switch]$Confirmed,
        [switch]$Scheduled,
        [string]$DataRoot,
        [string]$DataRepo
    )
    if (-not $DataRoot) { $DataRoot = Get-DbsDataRoot }

    switch ($Command) {
        'sync' {
            $results = @(Invoke-DbsSync -DataRoot $DataRoot -DryRun:$DryRun -Confirmed:$Confirmed)
            Format-DbsResults $results
            $firstRunDry = ($results | Where-Object { $_.Status -eq 'DryRun' }) -and -not $DryRun -and -not (Test-DbsStateExists)
            if ($firstRunDry) {
                if ($Scheduled -or -not [Environment]::UserInteractive) {
                    Write-DbsLog -Message "first run on this machine: run 'dbs sync' once interactively" -Level WARN
                } elseif ((Read-DbsInput -Prompt 'This is the first run on this machine. Apply these changes? [y/N]') -match '^(y|yes)$') {
                    Format-DbsResults @(Invoke-DbsSync -DataRoot $DataRoot -Confirmed)
                }
            }
        }
        'status' {
            $p = Join-Path (Get-DbsLocalDir) 'last-run.json'
            if (-not (Test-Path -LiteralPath $p)) { 'no sync has run yet on this machine'; break }
            $last = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($p))
            "Last run: $($last.Time) (dry run: $($last.DryRun))"
            if ($last.Error) { "RUN FAILED: $($last.Error)  (see $(Join-Path (Get-DbsLocalDir) 'sync.log'))" }
            foreach ($pa in @($last.PostApply)) { if ($pa -and $pa.Status -ne 'Installed') { "PLUGIN $($pa.Status): $($pa.Plugin) $($pa.Message)" } }
            $res = @($last.Results)
            $bad = @($res | Where-Object { $_.Action -eq 'Conflict' -or $_.Status -eq 'Error' })
            foreach ($r in $bad) {
                $label = 'ERROR'; if ($r.Action -eq 'Conflict') { $label = 'CONFLICT' }
                "$label $($r.Program)/$($r.Item)/$($r.RelativePath) $($r.Message)"
            }
            if ($bad.Count -eq 0) { 'No conflicts or errors.' }
        }
        'diff' {
            if ($Name -notmatch '^[^/]+/[^/]+$') { throw "diff needs -Name <program>/<item>" }
            $progName, $itemId = $Name -split '/'
            $prog = @(Get-DbsPrograms -DataRoot $DataRoot -Overrides (Get-DbsOverrides)) | Where-Object Name -eq $progName
            $item = $prog.Items | Where-Object Id -eq $itemId
            if (-not $item) { throw "no item '$Name' on this machine" }
            foreach ($rel in (Get-DbsUnits -Item $item)) {
                $m = $item.MachinePath; $r = $item.RepoPath
                if ($rel) { $m = Join-Path $m $rel; $r = Join-Path $r $rel }
                if ($item.Type -eq 'Json') {
                    $mt = Get-DbsSharedJson -Path $m -LocalKeys $item.LocalKeys; $rt = Get-DbsSharedJson -Path $r -LocalKeys $item.LocalKeys
                    $ml = @(); if ($mt) { $ml = $mt -split "`n" }; $rl = @(); if ($rt) { $rl = $rt -split "`n" }
                } else {
                    $ml = @(); if (Test-Path -LiteralPath $m) { $ml = @(Get-Content -LiteralPath $m) }
                    $rl = @(); if (Test-Path -LiteralPath $r) { $rl = @(Get-Content -LiteralPath $r) }
                }
                $d = @(Compare-Object -ReferenceObject $rl -DifferenceObject $ml)
                if ($d.Count -gt 0) {
                    "=== $Name/$rel  ( <= repo only, => machine only )"
                    $d | ForEach-Object { "$($_.SideIndicator) $($_.InputObject)" }
                }
            }
        }
        'resolve' {
            if (-not $Name -or -not $Use) { throw "resolve needs -Name <program>/<item> and -Use repo|machine (see 'diff' first)" }
            if ('repo', 'machine' -notcontains $Use) { throw "-Use must be 'repo' or 'machine'" }
            Format-DbsResults @(Invoke-DbsResolve -DataRoot $DataRoot -Name $Name -Use $Use)
        }
        'add' {
            if ($Name -notmatch '^[A-Za-z0-9._-]+$') { throw "Name must be letters, digits, '.', '_' or '-'" }
            $dir = Join-Path $DataRoot 'programs'
            if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            $target = Join-Path $dir "$Name.psd1"
            if (Test-Path -LiteralPath $target) { throw "$target already exists" }
            $template = @"
@{
    Name  = '$Name'
    # PostApply = 'Some-Function'   # optional: runs after files were applied to this machine
    Items = @(
        @{
            Id      = 'config'
            Type    = 'File'          # File | Folder | Json
            Windows = '%APPDATA%\$Name\config.json'
            Linux   = '~/.config/$Name/config.json'
            Repo    = '$Name/config.json'
            # LocalKeys = @('key')    # Json only: top-level keys that stay per machine
            # Exclude   = @('*.log')  # Folder only: patterns never synced
        }
    )
}
"@
            [IO.File]::WriteAllText($target, $template, (New-Object Text.UTF8Encoding $false))
            "created $target - edit it, then run: dbs sync"
        }
        'install-schedule' {
            Register-DbsSchedule -ScriptPath (Get-DbsSelfPath)
            "scheduled task 'DBS Sync' registered (at logon, then every 4 hours)"
        }
        'menu' {
            [void](Show-DbsMenu)
        }
        'setup' {
            [void](Invoke-DbsSetup -DataRoot $DataRoot -DataRepo $DataRepo -Confirmed:$Confirmed)
        }
        'update' {
            "updated: $(Update-DbsSelf)"
        }
    }
}

function Read-DbsInput {
    # DBS_INPUT is a ';'-separated queue of answers (used by tests and unattended runs); '<end>' marks it used up.
    param([string]$Prompt = '')
    if ($null -ne $env:DBS_INPUT) {
        if ($env:DBS_INPUT -eq '<end>') { return $null }
        $parts = @($env:DBS_INPUT -split ';', 2)
        if ($parts.Count -gt 1) { $env:DBS_INPUT = $parts[1] } else { $env:DBS_INPUT = '<end>' }
        return $parts[0]
    }
    return (Read-Host $Prompt)
}

function Test-DbsInteractive {
    # True only in a real console with a person at it: never when answers are queued (DBS_INPUT) or output is redirected.
    if ($null -ne $env:DBS_INPUT) { return $false }
    try { return ([Environment]::UserInteractive -and -not [Console]::IsOutputRedirected -and -not [Console]::IsInputRedirected) } catch { return $false }
}

function Show-DbsLoader {
    # A short start-up check list. Each step really reads something; the spinner is only there so it is readable.
    $steps = @(
        @{ Label = 'Checking PowerShell';       Run = { "version $($PSVersionTable.PSVersion)" } },
        @{ Label = 'Reading your settings';     Run = { $c = Get-DbsConfig; if ($c.DataRepo) { $c.DataRepo } else { 'no data repo chosen yet' } } },
        @{ Label = 'Loading built-in programs'; Run = { $n = @(Get-ChildItem -LiteralPath (Get-DbsBuiltinDir) -Filter *.psd1 -ErrorAction SilentlyContinue).Count; "$n found" } },
        @{ Label = 'Looking at the last sync';  Run = {
                $p = Join-Path (Get-DbsLocalDir) 'last-run.json'
                if (Test-Path -LiteralPath $p) { 'last run ' + ((ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($p))).Time -replace 'T', ' ').Substring(0, 16) } else { 'no sync has run yet' } } }
    )
    $frames = '|', '/', '-', '\'
    Write-Host ''
    foreach ($s in $steps) {
        $detail = ''; $ok = $true
        try { $detail = [string](& $s.Run) } catch { $ok = $false; $detail = $_.Exception.Message }
        foreach ($i in 0..5) {
            Write-Host -NoNewline ("`r  [ $($frames[$i % 4]) ] $($s.Label)...".PadRight(60))
            Start-Sleep -Milliseconds 45
        }
        if ($ok) { Write-Host -NoNewline "`r  [" ; Write-Host -NoNewline 'ok' -ForegroundColor Green; Write-Host "] $($s.Label)  ($detail)" }
        else { Write-Host -NoNewline "`r  ["; Write-Host -NoNewline '!!' -ForegroundColor Red; Write-Host "] $($s.Label)  ($detail)" }
    }
    Start-Sleep -Milliseconds 350
    Clear-Host
}

function Show-DbsBanner {
    Clear-Host
    Write-Host ''
    Write-Host ''
    Write-Host '   ____  ____  ____'          -ForegroundColor Red
    Write-Host '  |  _ \| __ )/ ___|'         -ForegroundColor Red
    Write-Host '  | | | |  _ \\___ \'         -ForegroundColor Yellow
    Write-Host '  | |_| | |_) |___) |'        -ForegroundColor Yellow
    Write-Host '  |____/|____/|____/'         -ForegroundColor DarkYellow
    Write-Host ''
}

function Write-DbsMenuItem {
    param([string]$Key, [string]$Label, [bool]$Colour)
    if ($Colour) {
        Write-Host -NoNewline '  '; Write-Host -NoNewline $Key -ForegroundColor Yellow; Write-Host "  $Label"
    } else {
        Write-Host "  $Key  $Label"
    }
}

function Show-DbsMenu {
    $wrong = 0
    if (Test-DbsInteractive) { Show-DbsLoader }
    while ($true) {
        $ui = Test-DbsInteractive
        if ($ui) { Show-DbsBanner }
        Write-Host ''
        if ($ui) { Write-Host '  DBS - keep your settings in sync' -ForegroundColor White } else { Write-Host '  DBS - keep your settings in sync' }
        Write-DbsMenuItem '1' 'Set up this machine' $ui
        Write-DbsMenuItem '2' 'Sync now' $ui
        Write-DbsMenuItem '3' 'Status and conflicts' $ui
        Write-DbsMenuItem '4' 'Resolve a conflict' $ui
        Write-DbsMenuItem '5' 'Add a program' $ui
        Write-DbsMenuItem '6' 'Schedule on/off' $ui
        Write-DbsMenuItem '7' 'Update this tool' $ui
        Write-DbsMenuItem 'Q' 'Quit' $ui
        if ($ui) { Write-Host '' }
        $choice = Read-DbsInput -Prompt 'Type a number'
        if ($null -eq $choice) { return 1 }
        $choice = $choice.Trim().ToLowerInvariant()
        if ($ui -and $choice -ne 'q') { Write-Host '' }
        try {
            switch ($choice) {
                '1' { $wrong = 0; Invoke-DbsCommand -Command setup | Out-String -Stream | ForEach-Object { Write-Host $_ } }
                '2' { $wrong = 0; Invoke-DbsCommand -Command sync | Out-String -Stream | ForEach-Object { Write-Host $_ } }
                '3' { $wrong = 0; Invoke-DbsCommand -Command status | Out-String -Stream | ForEach-Object { Write-Host $_ } }
                '4' {
                    $wrong = 0
                    $name = Read-DbsInput -Prompt 'Which item? (program/item, for example claude/settings)'
                    if (-not $name) { Write-Host 'Nothing chosen.'; break }
                    Invoke-DbsCommand -Command diff -Name $name | Out-String -Stream | ForEach-Object { Write-Host $_ }
                    $use = Read-DbsInput -Prompt 'Keep which side? (repo / machine)'
                    if ($use -and ('repo', 'machine' -contains $use.Trim().ToLowerInvariant())) {
                        Invoke-DbsCommand -Command resolve -Name $name -Use $use.Trim().ToLowerInvariant() | Out-String -Stream | ForEach-Object { Write-Host $_ }
                    } else { Write-Host 'Nothing changed (answer repo or machine).' }
                }
                '5' {
                    $wrong = 0
                    $name = Read-DbsInput -Prompt 'Name of the program (letters, digits, - _ .)'
                    if (-not $name) { Write-Host 'Nothing chosen.'; break }
                    Invoke-DbsCommand -Command add -Name $name | Out-String -Stream | ForEach-Object { Write-Host $_ }
                }
                '6' {
                    $wrong = 0
                    $onoff = Read-DbsInput -Prompt 'Schedule on or off?'
                    if ($onoff -and $onoff.Trim().ToLowerInvariant() -eq 'on') {
                        Invoke-DbsCommand -Command install-schedule | Out-String -Stream | ForEach-Object { Write-Host $_ }
                    } elseif ($onoff -and $onoff.Trim().ToLowerInvariant() -eq 'off') {
                        Unregister-DbsSchedule
                        Write-Host "scheduled task 'DBS Sync' removed"
                    } else { Write-Host 'Nothing changed (answer on or off).' }
                }
                '7' { $wrong = 0; Invoke-DbsCommand -Command update | Out-String -Stream | ForEach-Object { Write-Host $_ } }
                'q' { return 0 }
                default {
                    Write-Host 'Please type a number from the list.'
                    $wrong++
                    if ($wrong -ge 3) { return 1 }
                }
            }
        } catch {
            Write-Host "ERROR: $($_.Exception.Message)"
        }
        # In a real console the next redraw clears the screen, so let the person read the result first.
        if ($ui) { [void](Read-Host '  Press Enter to go back to the menu') }
    }
}

function Write-DbsUsage {
    Write-Host 'Usage: dbs <command> [options]'
    Write-Host '  sync              compare this machine with the data repo folder and apply/capture changes'
    Write-Host '  status            last run, conflicts and errors'
    Write-Host '  diff              -Name <program>/<item>'
    Write-Host '  resolve           -Name <program>/<item> -Use repo|machine'
    Write-Host '  add               -Name <program>   (new definition)'
    Write-Host '  install-schedule  run sync at logon and every 4 hours'
    Write-Host '  setup             set up this machine'
    Write-Host '  update            download the latest dbs.ps1'
    Write-Host '  menu              (default) show the menu'
    Write-Host 'Options: -DryRun -Confirmed -Scheduled -DataRoot <folder>'
}

function Start-Dbs {
    param([string[]]$Arguments = @())
    # Function-local, so it covers everything called from here without changing the caller's session (iex).
    $ErrorActionPreference = 'Stop'
    try {
        $command = $null
        $p = @{}
        $i = 0
        while ($i -lt $Arguments.Count) {
            $a = $Arguments[$i]
            if ($a -match '^-(DryRun|Confirmed|Scheduled)$') {
                $p[$Matches[1]] = [switch]$true
            } elseif ($a -match '^-(Name|Use|DataRoot|DataRepo|RepoRoot|Command)$') {
                $key = $Matches[1]
                $i++
                if ($i -ge $Arguments.Count) { Write-Host "ERROR: -$key needs a value"; return 1 }
                if ($key -eq 'Command') { $command = $Arguments[$i] }
                elseif ($key -eq 'RepoRoot') { $p['DataRoot'] = $Arguments[$i] }
                else { $p[$key] = $Arguments[$i] }
            } elseif (-not $command -and $a -notmatch '^-') {
                $command = $a
            } else {
                Write-Host "ERROR: unknown argument '$a'"; Write-DbsUsage; return 1
            }
            $i++
        }
        if (-not $command) { $command = 'menu' }
        if ($script:DbsCommands -notcontains $command) {
            Write-Host "ERROR: unknown command '$command'"; Write-DbsUsage; return 1
        }
        Invoke-DbsCommand -Command $command @p | Out-String -Stream | ForEach-Object { Write-Host $_ }
        return 0
    } catch {
        Write-Host "ERROR: $($_.Exception.Message)"
        return 1
    }
}
