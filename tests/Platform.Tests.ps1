BeforeAll { . "$PSScriptRoot/../src/Platform.ps1" }

Describe 'Platform' {
    BeforeEach { $script:old = $env:DBS_HOME }
    AfterEach { $env:DBS_HOME = $script:old }

    It 'Get-DbsLocalDir uses DBS_HOME and creates the folder' {
        $env:DBS_HOME = Join-Path $TestDrive 'x'
        Get-DbsLocalDir | Should -Be $env:DBS_HOME
        Test-Path $env:DBS_HOME | Should -BeTrue
    }
    It 'Expand-DbsPath expands %VAR%' {
        Expand-DbsPath '%USERPROFILE%\.claude' | Should -Be "$env:USERPROFILE\.claude"
    }
    It 'Expand-DbsPath expands ~ and keeps spaces intact' {
        $p = Expand-DbsPath '~\a b\c'
        $p.StartsWith($HOME) | Should -BeTrue
        $p.EndsWith('a b\c') | Should -BeTrue
    }
    It 'Get-DbsOs returns Windows on this machine' {
        Get-DbsOs | Should -Be 'Windows'
    }
    It 'Get-DbsRepoRoot is the parent of src' {
        Test-Path (Join-Path (Get-DbsRepoRoot) 'src\Platform.ps1') | Should -BeTrue
    }
}
