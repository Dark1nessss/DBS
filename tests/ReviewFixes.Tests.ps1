BeforeAll {
    . "$PSScriptRoot/../src/Platform.ps1"
    . "$PSScriptRoot/../src/Config.ps1"
    $env:DBS_BUILTIN_DIR = Join-Path $TestDrive 'no-builtin'
    . "$PSScriptRoot/../src/Safety.ps1"
    . "$PSScriptRoot/../src/Json.ps1"
    . "$PSScriptRoot/../src/State.ps1"
    . "$PSScriptRoot/../src/Definition.ps1"
    . "$PSScriptRoot/../src/Sync.ps1"

    function Test-PostApply { param($SettingsPath) }
    function Send-DbsNotification { param($Title, $Message) }

    function Write-Text([string]$Path, [string]$Text) {
        $d = Split-Path -Parent $Path
        if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
        [IO.File]::WriteAllText($Path, $Text)
    }
    function New-Fixture {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $env:DBS_HOME = Join-Path $root 'home'
        [pscustomobject]@{ Machine = Join-Path $root 'machine'; Repo = Join-Path $root 'repo'; State = @{} }
    }
    function New-JsonItem($Fx, [string[]]$LocalKeys) {
        [pscustomobject]@{ Id = 'i'; Type = 'Json'; MachinePath = (Join-Path $Fx.Machine 's.json'); RepoPath = (Join-Path $Fx.Repo 's.json'); LocalKeys = $LocalKeys; Exclude = @() }
    }
    function New-RunFixture {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $env:DBS_HOME = Join-Path $root 'home'
        $repo = Join-Path $root 'repo'
        $machine = Join-Path $root 'machine\s.json'
        New-Item -ItemType Directory -Path "$repo\programs" -Force | Out-Null
        $def = "@{ Name='t'; PostApply='Test-PostApply'; Items=@( @{ Id='s'; Type='Json'; Windows='$machine'; Repo='t/s.json'; LocalKeys=@('local') } ) }"
        [IO.File]::WriteAllText("$repo\programs\t.psd1", $def)
        [pscustomobject]@{ Repo = $repo; Machine = $machine; Home = $env:DBS_HOME }
    }
    $script:Prog = [pscustomobject]@{ Name = 'p' }
}

Describe 'Critical 1: capture keeps the repo values of this machine''s local keys' {
    It 'does not delete a key that is local on this machine but present in the repo' {
        $fx = New-Fixture; $item = New-JsonItem $fx @('model')
        Write-Text $item.RepoPath '{"model":"sonnet","theme":"dark"}'
        Write-Text $item.MachinePath '{"model":"opus","theme":"dark"}'
        (@(Sync-DbsItem -Program $Prog -Item $item -State $fx.State))[0].Action | Should -Be 'None'
        Write-Text $item.MachinePath '{"model":"opus","theme":"light"}'
        (@(Sync-DbsItem -Program $Prog -Item $item -State $fx.State))[0].Action | Should -Be 'Capture'
        $repo = Get-Content -LiteralPath $item.RepoPath -Raw | ConvertFrom-Json
        $repo.model | Should -Be 'sonnet'
        $repo.theme | Should -Be 'light'
    }
}

Describe 'Important 1: UTF-16 files are secret-scanned' {
    It 'flags a token in a UTF-16LE file with a BOM' {
        $f = Join-Path $TestDrive 'u16bom.txt'
        [IO.File]::WriteAllText($f, ('x ghp_' + ('A' * 36)), [Text.Encoding]::Unicode)
        @(Find-DbsSecret -Path $f).Count | Should -BeGreaterThan 0
    }
    It 'flags a token in a UTF-16LE file without a BOM' {
        $f = Join-Path $TestDrive 'u16nobom.txt'
        [IO.File]::WriteAllBytes($f, [Text.Encoding]::Unicode.GetBytes('x ghp_' + ('A' * 36)))
        @(Find-DbsSecret -Path $f).Count | Should -BeGreaterThan 0
    }
    It 'still skips real binary data' {
        $f = Join-Path $TestDrive 'real.bin'
        [IO.File]::WriteAllBytes($f, [byte[]](0..255))
        @(Find-DbsSecret -Path $f).Count | Should -Be 0
    }
}

Describe 'Important 2: dbs resolve' {
    It 'Use machine: repo takes the machine shared keys, state is in sync afterwards' {
        $fx = New-RunFixture
        Write-Text $fx.Machine '{"a":"m","local":"keep-me"}'
        Write-Text "$($fx.Repo)\files\t\s.json" '{"a":"r"}'
        @(Invoke-DbsSync -RepoRoot $fx.Repo -Confirmed)[0].Action | Should -Be 'Conflict'
        $r = @(Invoke-DbsResolve -RepoRoot $fx.Repo -Name 't/s' -Use machine)
        $r[0].Status | Should -Be 'Done'
        (Get-Content "$($fx.Repo)\files\t\s.json" -Raw | ConvertFrom-Json).a | Should -Be 'm'
        @(Invoke-DbsSync -RepoRoot $fx.Repo).Action | Should -Be @('None')
    }
    It 'Use repo: machine takes the repo shared keys, keeps its local keys, and is backed up' {
        $fx = New-RunFixture
        Write-Text $fx.Machine '{"a":"m","local":"keep-me"}'
        Write-Text "$($fx.Repo)\files\t\s.json" '{"a":"r"}'
        Invoke-DbsSync -RepoRoot $fx.Repo -Confirmed | Out-Null
        $null = Invoke-DbsResolve -RepoRoot $fx.Repo -Name 't/s' -Use repo
        $m = Get-Content $fx.Machine -Raw | ConvertFrom-Json
        $m.a | Should -Be 'r'
        $m.local | Should -Be 'keep-me'
        @(Get-ChildItem -LiteralPath "$($fx.Home)\backups" -Recurse -File).Count | Should -BeGreaterThan 0
        @(Invoke-DbsSync -RepoRoot $fx.Repo).Action | Should -Be @('None')
    }
    It 'throws for an unknown item name' {
        $fx = New-RunFixture
        { Invoke-DbsResolve -RepoRoot $fx.Repo -Name 't/nope' -Use repo } | Should -Throw "*no item*"
    }
}

Describe 'Important 3: failures are visible and isolated' {
    It 'a corrupt state.json throws, logs ERROR and records the error in last-run.json' {
        $fx = New-RunFixture
        Write-Text "$($fx.Home)\state.json" '{"t/s/": "ab'
        { Invoke-DbsSync -RepoRoot $fx.Repo } | Should -Throw
        $last = Get-Content "$($fx.Home)\last-run.json" -Raw | ConvertFrom-Json
        $last.Error | Should -Not -BeNullOrEmpty
        (Get-Content "$($fx.Home)\sync.log" -Raw) | Should -Match 'ERROR'
    }
    It 'a broken definition file is reported as an Error result and the good program still syncs' {
        $fx = New-RunFixture
        Write-Text $fx.Machine '{"a":1}'
        Write-Text "$($fx.Repo)\programs\broken.psd1" '@{ Name = '
        $r = @(Invoke-DbsSync -RepoRoot $fx.Repo -Confirmed)
        ($r | Where-Object Program -eq 'broken.psd1').Status | Should -Be 'Error'
        ($r | Where-Object Program -eq 't').Action | Should -Be 'Capture'
    }
    It 'Write-DbsState replaces state.json without leaving a temp file' {
        Write-DbsState -State @{ 'a/b/' = 'h1' }
        Write-DbsState -State @{ 'a/b/' = 'h2' }
        (Read-DbsState)['a/b/'] | Should -Be 'h2'
        Test-Path -LiteralPath (Join-Path (Get-DbsLocalDir) 'state.json.tmp') | Should -BeFalse
    }
}

Describe 'Important 5: PostApply results are not thrown away' {
    It 'logs a failed plugin install and notifies' {
        Mock Test-PostApply { @([pscustomobject]@{ Plugin = 'a@m'; Status = 'Error'; Message = 'boom' }) }
        Mock Send-DbsNotification {}
        $fx = New-RunFixture
        Write-Text "$($fx.Repo)\files\t\s.json" '{"a":2}'
        Invoke-DbsSync -RepoRoot $fx.Repo -Confirmed | Out-Null
        $log = Get-Content "$($fx.Home)\sync.log" -Raw
        $log | Should -Match 'a@m'
        $log | Should -Match 'boom'
        Should -Invoke Send-DbsNotification -Times 1 -Exactly
        (Get-Content "$($fx.Home)\last-run.json" -Raw | ConvertFrom-Json).PostApply | Should -Not -BeNullOrEmpty
    }
}

Describe 'Important 4: docs give a command that works under the default execution policy' {
    It 'README gives the one-liner and runs .ps1 files directly only with -ExecutionPolicy Bypass' {
        $readme = Get-Content -LiteralPath (Join-Path "$PSScriptRoot\.." 'README.md') -Raw
        $readme | Should -Match ([regex]::Escape('irm https://raw.githubusercontent.com/Dark1nessss/DBS/main/dist/dbs.ps1 | iex'))
        $readme | Should -Match 'ExecutionPolicy Bypass[^\r\n]*dbs\.ps1'
        $readme | Should -Not -Match '(?m)^\s*&\s+.*dbs\.ps1'
    }
}
