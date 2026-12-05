BeforeAll {
    . "$PSScriptRoot/../src/Platform.ps1"
    . "$PSScriptRoot/../src/State.ps1"
}

Describe 'State' {
    BeforeEach { $env:DBS_HOME = Join-Path $TestDrive ('h' + [guid]::NewGuid().ToString('N')) }

    It 'Get-DbsTextHash returns the known SHA256 of "abc"' {
        Get-DbsTextHash -Text 'abc' | Should -Be 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'
    }
    It 'Get-DbsFileHash matches the text hash and is $null for a missing file' {
        $f = Join-Path $TestDrive 'abc.txt'
        [IO.File]::WriteAllBytes($f, [Text.Encoding]::UTF8.GetBytes('abc'))
        Get-DbsFileHash -Path $f | Should -Be (Get-DbsTextHash -Text 'abc')
        Get-DbsFileHash -Path (Join-Path $TestDrive 'nope') | Should -BeNullOrEmpty
    }
    It 'state round-trips and Test-DbsStateExists flips' {
        Test-DbsStateExists | Should -BeFalse
        (Read-DbsState).Count | Should -Be 0
        Write-DbsState -State @{ 'claude/settings/' = 'aaa'; 'claude/skills/x y/SKILL.md' = 'bbb' }
        Test-DbsStateExists | Should -BeTrue
        $s = Read-DbsState
        $s['claude/settings/'] | Should -Be 'aaa'
        $s['claude/skills/x y/SKILL.md'] | Should -Be 'bbb'
    }
    It 'Backup-DbsFile copies the file under backups with identical content' {
        $f = Join-Path $TestDrive 'orig.txt'
        Set-Content -LiteralPath $f -Value 'old content'
        $b = Backup-DbsFile -Path $f
        $b | Should -BeLike "$env:DBS_HOME\backups\*"
        Get-Content -LiteralPath $b | Should -Be 'old content'
    }
    It 'Backup-DbsFile path length does not grow with how deep the original is (Windows 260-char limit)' {
        $deep = Join-Path $TestDrive 'a\bbbbbbbbbbbbbbbbbbbb\cccccccccccccccccccc\dddddddddddddddddddd\eeeeeeeeeeeeeeeeeeee'
        New-Item -ItemType Directory -Path $deep -Force | Out-Null
        $f = Join-Path $deep 'f.txt'
        Set-Content -LiteralPath $f -Value 'x'
        $b = Backup-DbsFile -Path $f
        $b.Length | Should -BeLessThan ($env:DBS_HOME.Length + 70)
    }
    It 'Backup-DbsFile records where each backup came from' {
        $f = Join-Path $TestDrive 'orig2.txt'
        Set-Content -LiteralPath $f -Value 'x'
        $b = Backup-DbsFile -Path $f
        $manifest = Join-Path (Split-Path -Parent $b) 'zzz-manifest.txt'
        (Get-Content -LiteralPath $manifest -Raw) | Should -BeLike "*$f*"
    }
    It 'Enter-DbsLock returns $null while held and works again after Exit-DbsLock' {
        $a = Enter-DbsLock
        $a | Should -Not -BeNullOrEmpty
        Enter-DbsLock | Should -BeNullOrEmpty
        Exit-DbsLock -Lock $a
        $c = Enter-DbsLock
        $c | Should -Not -BeNullOrEmpty
        Exit-DbsLock -Lock $c
    }
    It 'Write-DbsLog appends a line with level and message' {
        Write-DbsLog -Message 'hello there' -Level WARN
        $log = Get-Content -LiteralPath (Join-Path $env:DBS_HOME 'sync.log') -Raw
        $log | Should -Match 'WARN'
        $log | Should -Match 'hello there'
    }
}
