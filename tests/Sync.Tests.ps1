BeforeAll {
    . "$PSScriptRoot/../src/Platform.ps1"
    . "$PSScriptRoot/../src/Safety.ps1"
    . "$PSScriptRoot/../src/Json.ps1"
    . "$PSScriptRoot/../src/State.ps1"
    . "$PSScriptRoot/../src/Sync.ps1"

    function New-Fixture {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $env:DBS_HOME = Join-Path $root 'home'
        [pscustomobject]@{ Machine = Join-Path $root 'machine'; Repo = Join-Path $root 'repo'; State = @{} }
    }
    function New-Item2($Fx, [string]$Type, [string[]]$LocalKeys = @(), [string]$Leaf = '') {
        $m = $Fx.Machine; $r = $Fx.Repo
        if ($Leaf) { $m = Join-Path $m $Leaf; $r = Join-Path $r $Leaf }
        [pscustomobject]@{ Id = 'i'; Type = $Type; MachinePath = $m; RepoPath = $r; LocalKeys = $LocalKeys; Exclude = @() }
    }
    function Write-Text([string]$Path, [string]$Text) {
        $d = Split-Path -Parent $Path
        if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
        [IO.File]::WriteAllText($Path, $Text)
    }
    $script:Prog = [pscustomobject]@{ Name = 'p' }
}

Describe 'Get-DbsAction' {
    It 'returns <expected> for repo=<repo> machine=<machine> state=<state>' -TestCases @(
        @{ repo = 'a'; machine = 'a'; state = 'a'; expected = 'None' }
        @{ repo = $null; machine = $null; state = $null; expected = 'None' }
        @{ repo = 'b'; machine = 'b'; state = 'a'; expected = 'None' }
        @{ repo = $null; machine = 'm'; state = $null; expected = 'Capture' }
        @{ repo = 'r'; machine = $null; state = $null; expected = 'Apply' }
        @{ repo = 'r'; machine = 'm'; state = $null; expected = 'Conflict' }
        @{ repo = 'a'; machine = 'm'; state = 'a'; expected = 'Capture' }
        @{ repo = 'a'; machine = $null; state = 'a'; expected = 'Deleted' }
        @{ repo = 'r'; machine = 'a'; state = 'a'; expected = 'Apply' }
        @{ repo = $null; machine = 'a'; state = 'a'; expected = 'Deleted' }
        @{ repo = 'r'; machine = 'm'; state = 'a'; expected = 'Conflict' }
    ) {
        Get-DbsAction -RepoHash $repo -MachineHash $machine -StateHash $state | Should -Be $expected
    }
}

Describe 'Sync-DbsItem' {
    It 'fresh machine: creates the missing folder and file on Apply' {
        $fx = New-Fixture; $item = New-Item2 $fx 'Folder'
        Write-Text "$($fx.Repo)\a.md" 'hello'
        $r = @(Sync-DbsItem -Program $Prog -Item $item -State $fx.State)
        $r.Count | Should -Be 1
        $r[0].Action | Should -Be 'Apply'; $r[0].Status | Should -Be 'Done'
        Get-DbsFileHash "$($fx.Machine)\a.md" | Should -Be (Get-DbsFileHash "$($fx.Repo)\a.md")
    }
    It 'captures a machine-only file, records state, then reports None' {
        $fx = New-Fixture; $item = New-Item2 $fx 'File' -Leaf 'f.txt'
        Write-Text $item.MachinePath 'mine'
        $r = @(Sync-DbsItem -Program $Prog -Item $item -State $fx.State)
        $r[0].Action | Should -Be 'Capture'
        Get-Content -LiteralPath $item.RepoPath | Should -Be 'mine'
        $fx.State.Count | Should -Be 1
        (@(Sync-DbsItem -Program $Prog -Item $item -State $fx.State))[0].Action | Should -Be 'None'
    }
    It 'Json: keeps machine LocalKeys on Apply and captures only shared keys' {
        $fx = New-Fixture; $item = New-Item2 $fx 'Json' @('localKey') -Leaf 's.json'
        Write-Text $item.MachinePath '{"theme":"dark","localKey":{"x":1}}'
        (@(Sync-DbsItem -Program $Prog -Item $item -State $fx.State))[0].Action | Should -Be 'Capture'
        $repoObj = Get-Content -LiteralPath $item.RepoPath -Raw | ConvertFrom-Json
        $repoObj.theme | Should -Be 'dark'
        $repoObj.PSObject.Properties.Name | Should -Not -Contain 'localKey'
        Write-Text $item.RepoPath '{"theme":"light"}'
        (@(Sync-DbsItem -Program $Prog -Item $item -State $fx.State))[0].Action | Should -Be 'Apply'
        $m = Get-Content -LiteralPath $item.MachinePath -Raw | ConvertFrom-Json
        $m.theme | Should -Be 'light'
        $m.localKey.x | Should -Be 1
    }
    It 'Json: invalid machine JSON gives one Error result and touches nothing' {
        $fx = New-Fixture; $item = New-Item2 $fx 'Json' @() -Leaf 's.json'
        Write-Text $item.MachinePath '{"a":'
        $before = Get-DbsFileHash $item.MachinePath
        $r = @(Sync-DbsItem -Program $Prog -Item $item -State $fx.State)
        $r.Count | Should -Be 1
        $r[0].Status | Should -Be 'Error'
        $r[0].Message | Should -BeLike '*invalid JSON*'
        Get-DbsFileHash $item.MachinePath | Should -Be $before
        Test-Path $item.RepoPath | Should -BeFalse
    }
    It 'refuses to capture a file containing a secret but still captures its clean sibling' {
        $fx = New-Fixture; $item = New-Item2 $fx 'Folder'
        Write-Text "$($fx.Machine)\bad.md" ('token: ' + 'sk-ant-' + ('b' * 30))
        Write-Text "$($fx.Machine)\good.md" 'fine'
        $r = @(Sync-DbsItem -Program $Prog -Item $item -State $fx.State)
        ($r | Where-Object RelativePath -eq 'bad.md').Status | Should -Be 'Error'
        ($r | Where-Object RelativePath -eq 'bad.md').Message | Should -Be 'secret detected'
        ($r | Where-Object RelativePath -eq 'good.md').Status | Should -Be 'Done'
        Test-Path "$($fx.Repo)\bad.md" | Should -BeFalse
        Test-Path "$($fx.Repo)\good.md" | Should -BeTrue
    }
    It 'reports Conflict and changes nothing when both sides changed' {
        $fx = New-Fixture; $item = New-Item2 $fx 'File' -Leaf 'f.txt'
        Write-Text $item.MachinePath 'v1'
        Sync-DbsItem -Program $Prog -Item $item -State $fx.State | Out-Null
        Write-Text $item.MachinePath 'machine edit'
        Write-Text $item.RepoPath 'repo edit'
        $r = @(Sync-DbsItem -Program $Prog -Item $item -State $fx.State)
        $r[0].Action | Should -Be 'Conflict'; $r[0].Status | Should -Be 'Skipped'
        Get-Content -LiteralPath $item.MachinePath | Should -Be 'machine edit'
        Get-Content -LiteralPath $item.RepoPath | Should -Be 'repo edit'
    }
    It 'backs up the machine file before overwriting it' {
        $fx = New-Fixture; $item = New-Item2 $fx 'File' -Leaf 'f.txt'
        Write-Text $item.MachinePath 'v1'
        Sync-DbsItem -Program $Prog -Item $item -State $fx.State | Out-Null
        Write-Text $item.RepoPath 'v2'
        (@(Sync-DbsItem -Program $Prog -Item $item -State $fx.State))[0].Action | Should -Be 'Apply'
        Get-Content -LiteralPath $item.MachinePath | Should -Be 'v2'
        $b = Get-ChildItem -LiteralPath "$env:DBS_HOME\backups" -Recurse -File
        Get-Content -LiteralPath $b[0].FullName | Should -Be 'v1'
    }
    It '-DryRun changes no file and not the state' {
        $fx = New-Fixture; $item = New-Item2 $fx 'File' -Leaf 'f.txt'
        Write-Text $item.MachinePath 'mine'
        $r = @(Sync-DbsItem -Program $Prog -Item $item -State $fx.State -DryRun)
        $r[0].Action | Should -Be 'Capture'; $r[0].Status | Should -Be 'DryRun'
        Test-Path $item.RepoPath | Should -BeFalse
        $fx.State.Count | Should -Be 0
    }
    It 'never lists denied files in a folder item' {
        $fx = New-Fixture; $item = New-Item2 $fx 'Folder'
        Write-Text "$($fx.Machine)\.credentials.json" '{}'
        Write-Text "$($fx.Machine)\ok.md" 'ok'
        $r = @(Sync-DbsItem -Program $Prog -Item $item -State $fx.State)
        $r.RelativePath | Should -Not -Contain '.credentials.json'
        Test-Path "$($fx.Repo)\.credentials.json" | Should -BeFalse
    }
}
