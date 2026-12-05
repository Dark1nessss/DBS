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
    function Write-Text([string]$Path, [string]$Text) {
        $d = Split-Path -Parent $Path
        if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
        [IO.File]::WriteAllText($Path, $Text)
    }
}

Describe 'Invoke-DbsSync' {
    BeforeEach { Mock Test-PostApply {}; Mock Send-DbsNotification {} }

    It 'first run on a machine (no state, no -Confirmed) is forced to a dry run' {
        $fx = New-RunFixture
        Write-Text $fx.Machine '{"a":1}'
        $r = @(Invoke-DbsSync -RepoRoot $fx.Repo)
        $r.Count | Should -Be 1
        $r[0].Status | Should -Be 'DryRun'
        Test-Path "$($fx.Repo)\files\t\s.json" | Should -BeFalse
        Test-DbsStateExists | Should -BeFalse
    }
    It 'with -Confirmed it syncs, writes state, and a second run is all None' {
        $fx = New-RunFixture
        Write-Text $fx.Machine '{"a":1}'
        $r = @(Invoke-DbsSync -RepoRoot $fx.Repo -Confirmed)
        $r[0].Action | Should -Be 'Capture'; $r[0].Status | Should -Be 'Done'
        Test-DbsStateExists | Should -BeTrue
        Test-Path "$($fx.Repo)\files\t\s.json" | Should -BeTrue
        $r2 = @(Invoke-DbsSync -RepoRoot $fx.Repo)
        $r2.Action | Should -Be @('None')
    }
    It 'returns nothing when another run holds the lock' {
        $fx = New-RunFixture
        $lock = Enter-DbsLock
        try { @(Invoke-DbsSync -RepoRoot $fx.Repo -Confirmed).Count | Should -Be 0 } finally { Exit-DbsLock -Lock $lock }
    }
    It 'calls PostApply only when an Apply happened' {
        $fx = New-RunFixture
        Write-Text $fx.Machine '{"a":1}'
        Invoke-DbsSync -RepoRoot $fx.Repo -Confirmed | Out-Null
        Should -Invoke Test-PostApply -Times 0 -Exactly
        Write-Text "$($fx.Repo)\files\t\s.json" '{"a":2}'
        Invoke-DbsSync -RepoRoot $fx.Repo | Out-Null
        Should -Invoke Test-PostApply -Times 1 -Exactly -ParameterFilter { $SettingsPath -eq $fx.Machine }
    }
    It 'records a conflict in last-run.json and changes neither side' {
        $fx = New-RunFixture
        Write-Text $fx.Machine '{"a":1}'
        Invoke-DbsSync -RepoRoot $fx.Repo -Confirmed | Out-Null
        Write-Text $fx.Machine '{"a":"machine"}'
        Write-Text "$($fx.Repo)\files\t\s.json" '{"a":"repo"}'
        $r = @(Invoke-DbsSync -RepoRoot $fx.Repo)
        $r[0].Action | Should -Be 'Conflict'
        $last = Get-Content -LiteralPath "$($fx.Home)\last-run.json" -Raw | ConvertFrom-Json
        @($last.Results)[0].Action | Should -Be 'Conflict'
        (Get-Content -LiteralPath $fx.Machine -Raw) | Should -BeLike '*machine*'
    }
    It 'does not scan or push anything: runs fine in a folder that is not a git repo' {
        $fx = New-RunFixture
        Write-Text $fx.Machine '{"a":1}'
        { Invoke-DbsSync -RepoRoot $fx.Repo -Confirmed } | Should -Not -Throw
        Test-Path "$($fx.Repo)\.git" | Should -BeFalse
    }
    It 'notifies once when a real run has a conflict, and not on a clean run or a dry run' {
        $fx = New-RunFixture
        Write-Text $fx.Machine '{"a":1}'
        Invoke-DbsSync -RepoRoot $fx.Repo -Confirmed | Out-Null
        Should -Invoke Send-DbsNotification -Times 0 -Exactly
        Write-Text $fx.Machine '{"a":"machine"}'
        Write-Text "$($fx.Repo)\files\t\s.json" '{"a":"repo"}'
        Invoke-DbsSync -RepoRoot $fx.Repo -DryRun | Out-Null
        Should -Invoke Send-DbsNotification -Times 0 -Exactly
        Invoke-DbsSync -RepoRoot $fx.Repo | Out-Null
        Should -Invoke Send-DbsNotification -Times 1 -Exactly
    }
}
