BeforeAll {
    . "$PSScriptRoot/../src/Claude.ps1"
    function New-Settings([string]$Json) {
        $p = Join-Path $TestDrive ([guid]::NewGuid().ToString() + '.json')
        [IO.File]::WriteAllText($p, $Json)
        return $p
    }
    $script:settings = '{"enabledPlugins":{"a@m":true,"b@m":true,"off@m":false},"extraKnownMarketplaces":{"gh":{"source":{"source":"github","repo":"o/r"}},"g":{"source":{"source":"git","url":"https://x.example/y.git"}}}}'
}

Describe 'Install-DbsClaudePlugins' {
    BeforeEach {
        Mock Invoke-DbsClaude { [pscustomobject]@{ ExitCode = 0; Output = 'ok' } }
    }

    It 'adds each marketplace using the right source argument' {
        $null = Install-DbsClaudePlugins -SettingsPath (New-Settings $settings)
        Should -Invoke Invoke-DbsClaude -Times 1 -Exactly -ParameterFilter { ($Arguments -join ' ') -eq 'plugin marketplace add o/r' }
        Should -Invoke Invoke-DbsClaude -Times 1 -Exactly -ParameterFilter { ($Arguments -join ' ') -eq 'plugin marketplace add https://x.example/y.git' }
    }
    It 'installs every enabled plugin and none that are false' {
        $r = @(Install-DbsClaudePlugins -SettingsPath (New-Settings $settings))
        Should -Invoke Invoke-DbsClaude -Times 1 -Exactly -ParameterFilter { ($Arguments -join ' ') -eq 'plugin install a@m' }
        Should -Invoke Invoke-DbsClaude -Times 1 -Exactly -ParameterFilter { ($Arguments -join ' ') -eq 'plugin install b@m' }
        Should -Invoke Invoke-DbsClaude -Times 0 -Exactly -ParameterFilter { ($Arguments -join ' ') -like '*off@m*' }
        ($r | Where-Object Plugin -eq 'a@m').Status | Should -Be 'Installed'
    }
    It 'a failure on the first plugin does not stop the second' {
        Mock Invoke-DbsClaude { [pscustomobject]@{ ExitCode = 1; Output = 'boom' } } -ParameterFilter { ($Arguments -join ' ') -eq 'plugin install a@m' }
        $r = @(Install-DbsClaudePlugins -SettingsPath (New-Settings $settings))
        ($r | Where-Object Plugin -eq 'a@m').Status | Should -Be 'Error'
        ($r | Where-Object Plugin -eq 'b@m').Status | Should -Be 'Installed'
    }
    It 'treats an "already installed" failure as Installed' {
        Mock Invoke-DbsClaude { [pscustomobject]@{ ExitCode = 1; Output = 'Plugin a@m is already installed' } } -ParameterFilter { ($Arguments -join ' ') -eq 'plugin install a@m' }
        $r = @(Install-DbsClaudePlugins -SettingsPath (New-Settings $settings))
        ($r | Where-Object Plugin -eq 'a@m').Status | Should -Be 'Installed'
    }
    It 'returns a single Skipped result when the claude CLI is not available' {
        Mock Invoke-DbsClaude { [pscustomobject]@{ ExitCode = -1; Output = 'claude not found' } }
        $r = @(Install-DbsClaudePlugins -SettingsPath (New-Settings $settings))
        $r.Count | Should -Be 1
        $r[0].Status | Should -Be 'Skipped'
    }
}

Describe 'programs/claude.psd1' {
    It 'loads with the settings and skills items and only autoMode as a local key' {
        . "$PSScriptRoot/../src/Platform.ps1"
        . "$PSScriptRoot/../src/Config.ps1"
        . "$PSScriptRoot/../src/Definition.ps1"
        $env:DBS_HOME = Join-Path $TestDrive 'home'
        $d = Import-DbsDefinition -Path "$PSScriptRoot/../programs/claude.psd1"
        $d.Name | Should -Be 'claude'
        $d.PostApply | Should -Be 'Install-DbsClaudePlugins'
        $d.Items.Id | Should -Be @('settings', 'skills')
        ($d.Items | Where-Object Id -eq 'settings').LocalKeys | Should -Be @('autoMode')
        ($d.Items | Where-Object Id -eq 'settings').Type | Should -Be 'Json'
    }
    It 'excludes Claude-managed skill folders (account-synced and trash) from the skills item' {
        . "$PSScriptRoot/../src/Platform.ps1"
        . "$PSScriptRoot/../src/Config.ps1"
        . "$PSScriptRoot/../src/Definition.ps1"
        . "$PSScriptRoot/../src/Safety.ps1"
        . "$PSScriptRoot/../src/Sync.ps1"
        $env:DBS_HOME = Join-Path $TestDrive 'home2'
        $d = Import-DbsDefinition -Path "$PSScriptRoot/../programs/claude.psd1"
        $skills = $d.Items | Where-Object Id -eq 'skills'
        Test-DbsExcluded -Relative 'synced/abc/manifest.json' -Exclude $skills.Exclude | Should -BeTrue
        Test-DbsExcluded -Relative '.trash/x/SKILL.md' -Exclude $skills.Exclude | Should -BeTrue
        Test-DbsExcluded -Relative 'find-skills/SKILL.md' -Exclude $skills.Exclude | Should -BeFalse
    }
}
