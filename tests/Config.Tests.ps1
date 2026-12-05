BeforeAll {
    . "$PSScriptRoot/../src/Platform.ps1"
    . "$PSScriptRoot/../src/Config.ps1"
    . "$PSScriptRoot/../src/Definition.ps1"
    function Write-Def([string]$Dir, [string]$File, [string]$Text) {
        if (-not (Test-Path $Dir)) { New-Item -ItemType Directory -Path $Dir -Force | Out-Null }
        [IO.File]::WriteAllText((Join-Path $Dir $File), $Text)
    }
    function New-DefText([string]$Name, [string]$PostApply) {
        "@{ Name='$Name'; PostApply='$PostApply'; Items=@( @{ Id='x'; Type='File'; Windows='%USERPROFILE%\x.txt'; Repo='$Name/x.txt' } ) }"
    }
}

Describe 'Config' {
    BeforeEach { $env:DBS_HOME = Join-Path $TestDrive ('h' + [guid]::NewGuid().ToString('N')); $env:DBS_BUILTIN_DIR = $null }

    It 'has defaults when no config file exists' {
        $c = Get-DbsConfig
        $c.DataRoot | Should -Be (Join-Path $HOME 'dbs-data')
        $c.DataRepo | Should -BeNullOrEmpty
    }
    It 'round-trips a data root that contains spaces' {
        Set-DbsConfig -DataRoot 'C:\My Data\dbs data' -DataRepo 'someone/else'
        $c = Get-DbsConfig
        $c.DataRoot | Should -Be 'C:\My Data\dbs data'
        $c.DataRepo | Should -Be 'someone/else'
        Get-DbsDataRoot | Should -Be 'C:\My Data\dbs data'
    }
    It 'writes config.json without a BOM' {
        Set-DbsConfig -DataRoot 'C:\d' -DataRepo 'a/b'
        $bytes = [IO.File]::ReadAllBytes((Join-Path $env:DBS_HOME 'config.json'))
        $bytes[0] | Should -Be ([byte][char]'{')
    }
    It 'Get-DbsBuiltinDir prefers DBS_BUILTIN_DIR, otherwise the tool programs folder' {
        $env:DBS_BUILTIN_DIR = 'X:\custom'
        Get-DbsBuiltinDir | Should -Be 'X:\custom'
        $env:DBS_BUILTIN_DIR = $null
        Get-DbsBuiltinDir | Should -Be (Join-Path (Get-DbsRepoRoot) 'programs')
    }
}

Describe 'Get-DbsPrograms with built-in and data definitions' {
    BeforeEach { $env:DBS_HOME = Join-Path $TestDrive ('h' + [guid]::NewGuid().ToString('N')) }

    It 'loads built-in only, data only, and lets a data definition replace a built-in of the same name' {
        $root = Join-Path $TestDrive ('d' + [guid]::NewGuid().ToString('N'))
        $builtin = Join-Path $TestDrive ('b' + [guid]::NewGuid().ToString('N'))
        Write-Def $builtin 'claude.psd1' (New-DefText 'claude' 'Builtin-Post')
        Write-Def $builtin 'only-builtin.psd1' (New-DefText 'only-builtin' 'P')
        Write-Def "$root\programs" 'claude.psd1' (New-DefText 'claude' 'Data-Post')
        Write-Def "$root\programs" 'mine.psd1' (New-DefText 'mine' 'P')
        $p = @(Get-DbsPrograms -DataRoot $root -BuiltinDir $builtin)
        $p.Name | Sort-Object | Should -Be @('claude', 'mine', 'only-builtin')
        ($p | Where-Object Name -eq 'claude').PostApply | Should -Be 'Data-Post'
    }
    It 'RepoPath is under <DataRoot>\files\' {
        $root = Join-Path $TestDrive ('d' + [guid]::NewGuid().ToString('N'))
        Write-Def "$root\programs" 'a.psd1' (New-DefText 'a' 'P')
        $p = @(Get-DbsPrograms -DataRoot $root -BuiltinDir (Join-Path $TestDrive 'none'))
        $p[0].Items[0].RepoPath | Should -Be (Join-Path $root 'files\a\x.txt')
    }
    It 'still accepts the old -RepoRoot name' {
        $root = Join-Path $TestDrive ('d' + [guid]::NewGuid().ToString('N'))
        Write-Def "$root\programs" 'a.psd1' (New-DefText 'a' 'P')
        @(Get-DbsPrograms -RepoRoot $root -BuiltinDir (Join-Path $TestDrive 'none')).Count | Should -Be 1
    }
    It 'reports a broken built-in definition via -Errors and still loads the others' {
        $root = Join-Path $TestDrive ('d' + [guid]::NewGuid().ToString('N'))
        $builtin = Join-Path $TestDrive ('b' + [guid]::NewGuid().ToString('N'))
        Write-Def $builtin 'broken.psd1' '@{ Name = '
        Write-Def "$root\programs" 'ok.psd1' (New-DefText 'ok' 'P')
        $errs = New-Object System.Collections.ArrayList
        $p = @(Get-DbsPrograms -DataRoot $root -BuiltinDir $builtin -Errors $errs)
        $p.Name | Should -Be @('ok')
        $errs.Count | Should -Be 1
    }
}
