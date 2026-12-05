BeforeAll {
    $script:Dbs = (Resolve-Path "$PSScriptRoot/../dbs.ps1").Path
    foreach ($f in 'Platform', 'Safety', 'Json', 'State', 'Config', 'Definition', 'Sync', 'Claude', 'Platform.Windows', 'Cli') {
        . "$PSScriptRoot/../src/$f.ps1"
    }
    $env:DBS_BUILTIN_DIR = Join-Path $TestDrive 'no-builtin'

    # Start-Dbs prints with Write-Host and returns an int exit code; collect both.
    function Invoke-Cli([string[]]$CliArgs) {
        $all = @(Start-Dbs -Arguments $CliArgs 6>&1)
        $code = $all | Where-Object { $_ -is [int] } | Select-Object -Last 1
        $text = ($all | Where-Object { $_ -isnot [int] } | ForEach-Object { "$_" }) -join "`n"
        [pscustomobject]@{ Code = $code; Output = $text }
    }
}

Describe 'Start-Dbs' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path "$root\programs" -Force | Out-Null
        $env:DBS_HOME = Join-Path $root 'home'
    }

    It 'add creates a definition that Import-DbsDefinition loads' {
        $r = Invoke-Cli @('add', '-Name', 'foo', '-DataRoot', $root)
        $r.Code | Should -Be 0
        $d = Import-DbsDefinition -Path "$root\programs\foo.psd1" -DataRoot $root
        $d.Name | Should -Be 'foo'
        $d.Items.Count | Should -Be 1
        $d.Items[0].RepoPath | Should -BeLike "$root\files\foo\*"
    }
    It 'add refuses to overwrite an existing definition' {
        Invoke-Cli @('add', '-Name', 'foo', '-DataRoot', $root) | Out-Null
        $r = Invoke-Cli @('add', '-Name', 'foo', '-DataRoot', $root)
        $r.Code | Should -Be 1
        $r.Output | Should -Match 'already exists'
    }
    It 'add rejects a name that is not a plain word' {
        $r = Invoke-Cli @('add', '-Name', '..\evil', '-DataRoot', $root)
        $r.Code | Should -Be 1
        $r.Output | Should -Match 'Name'
    }
    It 'status lists a conflict from last-run.json' {
        $last = @{ Time = '2026-12-04T10:00:00'; DryRun = $false; Results = @(
            @{ Program = 't'; Item = 's'; RelativePath = 'x.md'; Action = 'Conflict'; Status = 'Skipped'; Message = 'conflict' }) }
        [IO.File]::WriteAllText("$(Get-DbsLocalDir)\last-run.json", (ConvertTo-Json -InputObject $last -Depth 4))
        $r = Invoke-Cli @('status')
        $r.Output | Should -Match 'CONFLICT'
        $r.Output | Should -Match 't/s/x\.md'
    }
    It 'status shows a failed run and a failed plugin install' {
        $last = @{ Time = '2026-12-04T10:00:00'; DryRun = $false; Error = 'state.json is corrupt'; Results = @();
            PostApply = @(@{ Plugin = 'a@m'; Status = 'Error'; Message = 'boom' }) }
        [IO.File]::WriteAllText("$(Get-DbsLocalDir)\last-run.json", (ConvertTo-Json -InputObject $last -Depth 4))
        $r = Invoke-Cli @('status')
        $r.Output | Should -Match 'RUN FAILED: state.json is corrupt'
        $r.Output | Should -Match 'PLUGIN Error: a@m boom'
    }
    It 'status says so when nothing has run yet' {
        (Invoke-Cli @('status')).Output | Should -Match 'no sync has run'
    }
    It 'still accepts the legacy -Command and -RepoRoot forms' {
        $r = Invoke-Cli @('-Command', 'status', '-RepoRoot', $root)
        $r.Code | Should -Be 0
        $r.Output | Should -Match 'no sync has run'
    }
    It 'parses flags and values into Invoke-DbsCommand' {
        Mock Invoke-DbsCommand {}
        $null = Invoke-Cli @('sync', '-DryRun', '-DataRoot', $root)
        Should -Invoke Invoke-DbsCommand -Times 1 -Exactly -ParameterFilter { $Command -eq 'sync' -and $DryRun -and $DataRoot -eq $root }
    }
    It 'no arguments means the menu' {
        Mock Invoke-DbsCommand {}
        $null = Invoke-Cli @()
        Should -Invoke Invoke-DbsCommand -Times 1 -Exactly -ParameterFilter { $Command -eq 'menu' }
    }
    It 'an unknown command prints usage and returns 1' {
        $r = Invoke-Cli @('frobnicate')
        $r.Code | Should -Be 1
        $r.Output | Should -Match 'Usage'
    }
    It 'a value flag without a value returns 1' {
        (Invoke-Cli @('add', '-Name')).Code | Should -Be 1
    }
}

Describe 'dbs.ps1 entry point' {
    It 'runs end to end in its own process and exits 0' {
        $env:DBS_HOME = Join-Path $TestDrive ('e2e' + [guid]::NewGuid().ToString('N'))
        $out = & powershell -NoProfile -ExecutionPolicy Bypass -File $Dbs status 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0
        $out | Should -Match 'no sync has run'
    }
}

Describe 'Register-DbsSchedule' -Tag Windows {
    It 'registers a logon trigger plus a 4-hour repeating trigger, then unregisters' {
        $name = 'DBS Sync Test'
        try {
            Register-DbsSchedule -ScriptPath $Dbs -TaskName $name
            $t = Get-ScheduledTask -TaskName $name
            @($t.Triggers).Count | Should -Be 2
            (@($t.Triggers).Repetition.Interval | Where-Object { $_ }) | Should -Be 'PT4H'
            $t.Actions[0].Arguments | Should -Match 'sync -Scheduled'
            $t.Actions[0].Arguments | Should -Match ([regex]::Escape($Dbs))
        } finally {
            Unregister-DbsSchedule -TaskName $name
        }
        Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }
}
