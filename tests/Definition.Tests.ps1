BeforeAll {
    . "$PSScriptRoot/../src/Platform.ps1"
    . "$PSScriptRoot/../src/Config.ps1"
    $env:DBS_BUILTIN_DIR = Join-Path $TestDrive 'no-builtin'
    . "$PSScriptRoot/../src/Definition.ps1"
    function New-Def([string]$Text) {
        $p = Join-Path $TestDrive ([guid]::NewGuid().ToString() + '.psd1')
        Set-Content -LiteralPath $p -Value $Text -Encoding UTF8
        return $p
    }
    $script:good = @'
@{
  Name = 'claude'
  PostApply = 'Install-DbsClaudePlugins'
  Items = @(
    @{ Id='settings'; Type='Json'; Windows='%USERPROFILE%\.claude\settings.json'; Linux='~/.claude/settings.json'; Repo='claude/settings.json'; LocalKeys=@('autoMode') }
    @{ Id='skills'; Type='Folder'; Windows='%USERPROFILE%\.claude\skills'; Repo='claude/skills' }
    @{ Id='linuxonly'; Type='File'; Linux='~/x'; Repo='claude/x' }
  )
}
'@
}

Describe 'Import-DbsDefinition' {
    BeforeEach { $env:DBS_HOME = Join-Path $TestDrive 'home' }

    It 'loads Name and Items with expanded MachinePath and RepoPath under files\claude' {
        $d = Import-DbsDefinition -Path (New-Def $good)
        $d.Name | Should -Be 'claude'
        $d.PostApply | Should -Be 'Install-DbsClaudePlugins'
        $s = $d.Items | Where-Object Id -eq 'settings'
        $s.MachinePath | Should -Be "$env:USERPROFILE\.claude\settings.json"
        $s.RepoPath | Should -BeLike '*\files\claude\settings.json'
        $s.Type | Should -Be 'Json'
    }
    It 'adds ExtraLocalKeys from overrides' {
        $d = Import-DbsDefinition -Path (New-Def $good) -Overrides @{ claude = @{ ExtraLocalKeys = @('model') } }
        ($d.Items | Where-Object Id -eq 'settings').LocalKeys | Should -Be @('autoMode', 'model')
    }
    It 'drops items listed in SkipItems' {
        $d = Import-DbsDefinition -Path (New-Def $good) -Overrides @{ claude = @{ SkipItems = @('skills') } }
        $d.Items.Id | Should -Not -Contain 'skills'
    }
    It 'drops items with no path for the current OS' {
        $d = Import-DbsDefinition -Path (New-Def $good)
        $d.Items.Id | Should -Not -Contain 'linuxonly'
    }
    It 'throws on an unknown Type' {
        $bad = $good.Replace("Type='Folder'", "Type='Blob'")
        { Import-DbsDefinition -Path (New-Def $bad) } | Should -Throw "*unknown Type 'Blob'*"
    }
    It 'throws when Name is missing' {
        { Import-DbsDefinition -Path (New-Def "@{ Items=@() }") } | Should -Throw '*Name*'
    }
}

Describe 'Get-DbsOverrides and Get-DbsPrograms' {
    BeforeEach { $env:DBS_HOME = Join-Path $TestDrive ('h' + [guid]::NewGuid().ToString('N')) }

    It 'Get-DbsOverrides returns an empty hashtable when no file exists' {
        (Get-DbsOverrides).Count | Should -Be 0
    }
    It 'Get-DbsOverrides reads overrides.psd1 from the local dir' {
        Set-Content -LiteralPath (Join-Path (Get-DbsLocalDir) 'overrides.psd1') -Value "@{ claude = @{ SkipItems=@('skills') } }"
        (Get-DbsOverrides).claude.SkipItems | Should -Be @('skills')
    }
    It 'Get-DbsPrograms loads every programs\*.psd1 and builds RepoPath from the given root' {
        $root = Join-Path $TestDrive 'repo'
        New-Item -ItemType Directory -Path "$root\programs" | Out-Null
        Set-Content -LiteralPath "$root\programs\claude.psd1" -Value $good
        $p = @(Get-DbsPrograms -RepoRoot $root -Overrides @{})
        $p.Count | Should -Be 1
        $p[0].Items[0].RepoPath | Should -BeLike "$root\files\claude\*"
    }
}
