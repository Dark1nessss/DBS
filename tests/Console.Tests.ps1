BeforeAll {
    . "$PSScriptRoot/../src/Platform.ps1"
    . "$PSScriptRoot/../src/Config.ps1"
    . "$PSScriptRoot/../src/Cli.ps1"

    function Invoke-Menu([string]$Answers) {
        $env:DBS_INPUT = $Answers
        try { $all = @(Show-DbsMenu 6>&1) } finally { $env:DBS_INPUT = $null }
        $code = $all | Where-Object { $_ -is [int] } | Select-Object -Last 1
        $text = ($all | Where-Object { $_ -isnot [int] } | ForEach-Object { "$_" }) -join "`n"
        [pscustomobject]@{ Code = $code; Output = $text }
    }
}

Describe 'Test-DbsInteractive' {
    AfterEach { $env:DBS_INPUT = $null }
    It 'is false whenever answers are queued in DBS_INPUT (tests, unattended runs)' {
        $env:DBS_INPUT = 'q'
        Test-DbsInteractive | Should -BeFalse
    }
}

Describe 'the menu in a script or test (not interactive)' {
    BeforeEach {
        $env:DBS_HOME = Join-Path $TestDrive ('c' + [guid]::NewGuid().ToString('N'))
        Mock Invoke-DbsCommand {}
        Mock Clear-Host {}
        Mock Read-Host { 'x' }
        Mock Start-Sleep {}
    }
    It 'never clears the screen, waits for Enter or sleeps' {
        $null = Invoke-Menu '3;q'
        Should -Invoke Clear-Host -Times 0 -Exactly
        Should -Invoke Read-Host -Times 0 -Exactly
        Should -Invoke Start-Sleep -Times 0 -Exactly
    }
}

Describe 'the menu in a real console (interactive)' {
    BeforeEach {
        $env:DBS_HOME = Join-Path $TestDrive ('c' + [guid]::NewGuid().ToString('N'))
        Mock Test-DbsInteractive { $true }
        Mock Invoke-DbsCommand {}
        Mock Clear-Host {}
        Mock Read-Host { '' }
        Mock Start-Sleep {}
    }
    It 'clears the screen so the pasted command is gone, shows a loader with every step done, then the logo and menu' {
        $r = Invoke-Menu 'q'
        $r.Code | Should -Be 0
        Should -Invoke Clear-Host -Times 2 -Scope It   # after the loader, and for the banner
        ([regex]::Matches($r.Output, '\[\s*ok\s*\]')).Count | Should -BeGreaterOrEqual 4
        $r.Output | Should -Match 'Checking PowerShell'
        $r.Output | Should -Match '\|____/'
        $r.Output | Should -Match 'DBS - keep your settings in sync'
        $r.Output | Should -Match '1\s+Set up this machine'
    }
    It 'waits for Enter after an action so its output can be read, then redraws' {
        $null = Invoke-Menu '3;q'
        Should -Invoke Invoke-DbsCommand -Times 1 -Exactly -ParameterFilter { $Command -eq 'status' }
        Should -Invoke Read-Host -Times 1 -Exactly -ParameterFilter { $Prompt -like '*Enter*' }
        Should -Invoke Clear-Host -Times 3 -Scope It
    }
    It 'does not wait when quitting' {
        $null = Invoke-Menu 'q'
        Should -Invoke Read-Host -Times 0 -Exactly
    }
}
