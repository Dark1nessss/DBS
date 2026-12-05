BeforeAll {
    . "$PSScriptRoot/../src/Safety.ps1"
    function New-TextFile([string]$Text) {
        $p = Join-Path $TestDrive ([guid]::NewGuid().ToString() + '.txt')
        [IO.File]::WriteAllText($p, $Text)
        return $p
    }
}

Describe 'Test-DbsDenied' {
    It 'denies <p>' -TestCases @(
        @{ p = '.credentials.json' }, @{ p = 'sessions\abc.json' }, @{ p = 'a/paste-cache/x' },
        @{ p = 'my_token.txt' }, @{ p = 'id_rsa' }, @{ p = 'key.pem' }, @{ p = 'history.jsonl' },
        @{ p = 'x\session-env\y' }, @{ p = 'plugins\cache\z.json' }
    ) { Test-DbsDenied -RelativePath $p | Should -BeTrue }

    It 'allows <p>' -TestCases @(
        @{ p = 'settings.json' }, @{ p = 'skills/foo/SKILL.md' }, @{ p = 'keybindings.json' }
    ) { Test-DbsDenied -RelativePath $p | Should -BeFalse }
}

Describe 'Find-DbsSecret' {
    It 'flags an Anthropic-style key' {
        $f = New-TextFile ('key = ' + 'sk-ant-api03-' + ('a' * 30))
        @(Find-DbsSecret -Path $f).Count | Should -Be 1
    }
    It 'flags a GitHub token' {
        $f = New-TextFile ('ghp_' + ('A' * 36))
        @(Find-DbsSecret -Path $f).Count | Should -BeGreaterThan 0
    }
    It 'flags a private key block' {
        $f = New-TextFile ('-----BEGIN RSA ' + 'PRIVATE KEY-----' + "`nabc")
        @(Find-DbsSecret -Path $f).Count | Should -BeGreaterThan 0
    }
    It 'returns nothing for a normal markdown file' {
        $f = New-TextFile "# Skill`nUse the token budget wisely.`n"
        @(Find-DbsSecret -Path $f).Count | Should -Be 0
    }
    It 'skips a binary file' {
        $p = Join-Path $TestDrive 'bin.dat'
        [IO.File]::WriteAllBytes($p, [byte[]](0, 1, 2, 115, 107, 45, 97, 110, 116, 45) )
        @(Find-DbsSecret -Path $p).Count | Should -Be 0
    }
}
