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
                } elseif ((Read-DbsInput -Prompt 'This is the first run on this machine. Apply these changes? [y/n]' -SingleKey -Allowed 'yn') -match '^(y|yes)$') {
                    Show-DbsPage 'Sync now: applying'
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

function Read-DbsKeyPress {
    # One key press, no Enter. With -Allowed only those keys count (others are ignored); without it any key does.
    param([string]$Allowed = '')
    while ($true) {
        $k = [Console]::ReadKey($true)
        if ($Allowed -eq '') { return [string]$k.KeyChar }
        $c = [string]$k.KeyChar
        if ($c -and $Allowed.ToLowerInvariant().Contains($c.ToLowerInvariant())) { Write-Host $c; return $c }
    }
}

function Read-DbsInput {
    # DBS_INPUT is a ';'-separated queue of answers (used by tests and unattended runs); '<end>' marks it used up.
    # -SingleKey: in a real console, take one key press (limited to -Allowed) instead of a typed line.
    param([string]$Prompt = '', [switch]$SingleKey, [string]$Allowed = '')
    if ($null -ne $env:DBS_INPUT) {
        if ($env:DBS_INPUT -eq '<end>') { return $null }
        $parts = @($env:DBS_INPUT -split ';', 2)
        if ($parts.Count -gt 1) { $env:DBS_INPUT = $parts[1] } else { $env:DBS_INPUT = '<end>' }
        return $parts[0]
    }
    if ($SingleKey -and (Test-DbsInteractive)) {
        Write-Host -NoNewline "  $Prompt : " -ForegroundColor Green
        return (Read-DbsKeyPress -Allowed $Allowed)
    }
    return (Read-Host $Prompt)
}

function Test-DbsInteractive {
    # True only in a real console with a person at it: never when answers are queued (DBS_INPUT) or output is redirected.
    if ($null -ne $env:DBS_INPUT) { return $false }
    try { return ([Environment]::UserInteractive -and -not [Console]::IsOutputRedirected -and -not [Console]::IsInputRedirected) } catch { return $false }
}

function Get-DbsStatusLine {
    $repo = 'not set up yet'; $last = 'never'
    try { $c = Get-DbsConfig; if ($c.DataRepo) { $repo = $c.DataRepo } } catch { }
    try {
        $p = Join-Path (Get-DbsLocalDir) 'last-run.json'
        if (Test-Path -LiteralPath $p) {
            $o = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($p))
            $last = ([datetime]$o.Time).ToString('yyyy-MM-dd HH:mm')
            $n = @($o.Results | Where-Object { $_.Action -eq 'Conflict' }).Count
            if ($n -gt 0) { $last += "  ($n conflicts)" }
        }
    } catch { }
    return "Data repo: $repo    Last sync: $last"
}

function Show-DbsLoader {
    # A short start-up check list. Each step really reads something; the spinner is only there so it is readable.
    $steps = @(
        @{ Label = 'Checking PowerShell';       Run = { "version $($PSVersionTable.PSVersion)" } },
        @{ Label = 'Reading your settings';     Run = { $c = Get-DbsConfig; if ($c.DataRepo) { $c.DataRepo } else { 'no data repo chosen yet' } } },
        @{ Label = 'Loading built-in programs'; Run = { $n = @(Get-ChildItem -LiteralPath (Get-DbsBuiltinDir) -Filter *.psd1 -ErrorAction SilentlyContinue).Count; "$n found" } },
        @{ Label = 'Looking at the last sync';  Run = { (Get-DbsStatusLine) -replace '^.*Last sync: ', 'last sync: ' } }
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
    Write-Host '   ____  ____  ____'          -ForegroundColor Red
    Write-Host '  |  _ \| __ )/ ___|'         -ForegroundColor Red
    Write-Host '  | | | |  _ \\___ \'         -ForegroundColor Yellow
    Write-Host '  | |_| | |_) |___) |'        -ForegroundColor Yellow
    Write-Host '  |____/|____/|____/'         -ForegroundColor DarkYellow
}

function Write-DbsRule {
    param([bool]$Colour)
    $line = '  ' + ('_' * 66)
    if ($Colour) { Write-Host $line -ForegroundColor DarkGray } else { Write-Host $line }
}

function Write-DbsMenuItem {
    param([string]$Key, [string]$Label, [string]$Hint = '', [bool]$Colour)
    if ($Colour) {
        Write-Host -NoNewline '     ['; Write-Host -NoNewline $Key -ForegroundColor Yellow; Write-Host -NoNewline '] '
        Write-Host -NoNewline $Label.PadRight(24) -ForegroundColor White
        Write-Host $Hint -ForegroundColor DarkGray
    } else {
        Write-Host ("     [$Key] " + $Label.PadRight(24) + $Hint).TrimEnd()
    }
}

function Write-DbsLine {
    # One line (or several) of output. Plain text anywhere but a real console; coloured by what it says there.
    param([AllowEmptyString()][string]$Text = '')
    if (-not (Test-DbsInteractive)) { Write-Host $Text; return }
    foreach ($line in ($Text -split "\r?\n")) {
        $colour = 'Gray'
        if     ($line -match '^\[\d+/\d+\]')                                                                  { $colour = 'Cyan' }
        elseif ($line -match '(?i)\b(could not|not logged in|failed|error|conflict|missing|refused)\b|nothing was changed') { $colour = 'Red' }
        elseif ($line -match '^\s*(Done\.|Everything is in sync|No conflicts|installed:)|scheduled task|^\s*Nothing (applied|was created)') { $colour = 'Green' }
        elseif ($line -match '(?i)uncommitted|plugin|warn|nothing chosen|nothing changed')                    { $colour = 'Yellow' }
        Write-Host $line -ForegroundColor $colour
    }
}

function Show-DbsPage {
    # Every action gets its own cleared screen with a title, like a page of its own.
    param([string]$Title)
    if (-not (Test-DbsInteractive)) { return }
    Clear-Host
    Write-Host ''
    Write-Host -NoNewline '  DBS' -ForegroundColor Red
    Write-Host -NoNewline '  >  ' -ForegroundColor DarkGray
    Write-Host $Title -ForegroundColor White
    Write-DbsRule $true
    Write-Host ''
}

function Write-DbsWorking {
    param([bool]$Colour)
    if ($Colour) { Write-Host '  Working, please wait...' -ForegroundColor Yellow }
}

function Show-DbsMenu {
    $wrong = 0
    $titleSet = $false; $oldTitle = $null
    if (Test-DbsInteractive) {
        try { $oldTitle = $Host.UI.RawUI.WindowTitle; $Host.UI.RawUI.WindowTitle = 'DBS - keep your settings in sync'; $titleSet = $true } catch { }
        Show-DbsLoader
    }
    try {
        while ($true) {
            $ui = Test-DbsInteractive
            if ($ui) { Show-DbsBanner }
            Write-Host ''
            Write-DbsRule $ui
            Write-Host ''
            if ($ui) {
                Write-Host '            DBS - keep your settings in sync' -ForegroundColor White
                Write-Host ('            ' + (Get-DbsStatusLine)) -ForegroundColor DarkGray
            } else {
                Write-Host '            DBS - keep your settings in sync'
            }
            Write-Host ''
            Write-DbsMenuItem '1' 'Set up this machine' 'first time on a computer' $ui
            Write-DbsMenuItem '2' 'Sync now' 'compare and update' $ui
            Write-DbsRule $ui
            Write-DbsMenuItem '3' 'Status and conflicts' 'what changed, what clashed' $ui
            Write-DbsMenuItem '4' 'Resolve a conflict' 'keep the repo or machine copy' $ui
            Write-DbsRule $ui
            Write-DbsMenuItem '5' 'Add a program' 'track another app' $ui
            Write-DbsMenuItem '6' 'Schedule on/off' 'sync at logon, every 4 hours' $ui
            Write-DbsMenuItem '7' 'Update this tool' 'get the latest dbs.ps1' $ui
            Write-DbsRule $ui
            Write-DbsMenuItem 'Q' 'Quit' '' $ui
            Write-DbsRule $ui
            Write-Host ''
            $choice = Read-DbsInput -Prompt 'Choose a menu option using your keyboard [1,2,3...7,Q]' -SingleKey -Allowed '1234567q'
            if ($null -eq $choice) { return 1 }
            $choice = $choice.Trim().ToLowerInvariant()
            if ($ui -and $choice -ne 'q') { Write-Host '' }
            try {
                switch ($choice) {
                    '1' { $wrong = 0; Show-DbsPage 'Set up this machine'; Write-DbsWorking $ui; Invoke-DbsCommand -Command setup | Out-String -Stream | ForEach-Object { Write-DbsLine $_ } }
                    '2' { $wrong = 0; Show-DbsPage 'Sync now'; Write-DbsWorking $ui; Invoke-DbsCommand -Command sync | Out-String -Stream | ForEach-Object { Write-DbsLine $_ } }
                    '3' { $wrong = 0; Show-DbsPage 'Status and conflicts'; Invoke-DbsCommand -Command status | Out-String -Stream | ForEach-Object { Write-DbsLine $_ } }
                    '4' {
                        $wrong = 0
                        Show-DbsPage 'Resolve a conflict'
                        $name = Read-DbsInput -Prompt 'Which item? (program/item, for example claude/settings)'
                        if (-not $name) { Write-DbsLine 'Nothing chosen.'; break }
                        Invoke-DbsCommand -Command diff -Name $name | Out-String -Stream | ForEach-Object { Write-DbsLine $_ }
                        $use = Read-DbsInput -Prompt 'Keep which side? [r] repo  [m] machine' -SingleKey -Allowed 'rm'
                        $u = if ($use) { $use.Trim().ToLowerInvariant() } else { '' }
                        if ($u -eq 'r') { $u = 'repo' } elseif ($u -eq 'm') { $u = 'machine' }
                        if ($u -eq 'repo' -or $u -eq 'machine') {
                            Invoke-DbsCommand -Command resolve -Name $name -Use $u | Out-String -Stream | ForEach-Object { Write-DbsLine $_ }
                        } else { Write-DbsLine 'Nothing changed (answer repo or machine).' }
                    }
                    '5' {
                        $wrong = 0
                        Show-DbsPage 'Add a program'
                        $name = Read-DbsInput -Prompt 'Name of the program (letters, digits, - _ .)'
                        if (-not $name) { Write-DbsLine 'Nothing chosen.'; break }
                        Invoke-DbsCommand -Command add -Name $name | Out-String -Stream | ForEach-Object { Write-DbsLine $_ }
                    }
                    '6' {
                        $wrong = 0
                        Show-DbsPage 'Schedule on/off'
                        $onoff = Read-DbsInput -Prompt 'Schedule: [1] on  [0] off' -SingleKey -Allowed '10'
                        $o = if ($onoff) { $onoff.Trim().ToLowerInvariant() } else { '' }
                        if ($o -eq 'on' -or $o -eq '1') {
                            Invoke-DbsCommand -Command install-schedule | Out-String -Stream | ForEach-Object { Write-DbsLine $_ }
                        } elseif ($o -eq 'off' -or $o -eq '0') {
                            Unregister-DbsSchedule
                            Write-DbsLine "scheduled task 'DBS Sync' removed"
                        } else { Write-DbsLine 'Nothing changed (answer on or off).' }
                    }
                    '7' { $wrong = 0; Show-DbsPage 'Update this tool'; Write-DbsWorking $ui; Invoke-DbsCommand -Command update | Out-String -Stream | ForEach-Object { Write-DbsLine $_ } }
                    'q' { return 0 }
                    default {
                        Write-Host 'Please type a number from the list.'
                        $wrong++
                        if ($wrong -ge 3) { return 1 }
                    }
                }
            } catch {
                Write-DbsLine "ERROR: $($_.Exception.Message)"
            }
            # In a real console the next redraw clears the screen, so let the person read the result first.
            if ($ui) {
                Write-Host ''
                Write-DbsRule $true
                Write-Host '  Press any key to go back to the menu...' -ForegroundColor DarkGray
                [void](Read-DbsKeyPress)
            }
        }
    } finally {
        if ($titleSet) { try { $Host.UI.RawUI.WindowTitle = $oldTitle } catch { } }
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
        Invoke-DbsCommand -Command $command @p | Out-String -Stream | ForEach-Object { Write-DbsLine $_ }
        return 0
    } catch {
        Write-DbsLine "ERROR: $($_.Exception.Message)"
        return 1
    }
}
