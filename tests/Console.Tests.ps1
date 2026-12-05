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
        Mock Read-DbsKeyPress { 'x' }
        Mock Start-Sleep {}
    }
    It 'never clears the screen, waits for a key or sleeps' {
        $null = Invoke-Menu '3;q'
        Should -Invoke Clear-Host -Times 0 -Exactly
        Should -Invoke Read-Host -Times 0 -Exactly
        Should -Invoke Read-DbsKeyPress -Times 0 -Exactly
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
        Mock Read-DbsKeyPress { 'x' }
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
        $r.Output | Should -Match '\[\s*1\s*\]\s+Set up this machine'
    }
    It 'waits for a key after an action so its output can be read, then redraws' {
        $null = Invoke-Menu '3;q'
        Should -Invoke Invoke-DbsCommand -Times 1 -Exactly -ParameterFilter { $Command -eq 'status' }
        Should -Invoke Read-DbsKeyPress -Times 1 -Exactly
        Should -Invoke Read-Host -Times 0 -Exactly
        Should -Invoke Clear-Host -Times 4 -Scope It   # loader, banner, the action's own page, banner again
    }
    It 'gives every action its own page: a cleared screen with a DBS > title, and no menu on it' {
        $r = Invoke-Menu '2;q'
        $r.Output | Should -Match 'DBS\s+>\s+Sync now'
    }
    It 'does not wait when quitting' {
        $null = Invoke-Menu 'q'
        Should -Invoke Read-DbsKeyPress -Times 0 -Exactly
    }
}

Describe 'single key presses (no Enter) in a real console' {
    BeforeEach {
        $env:DBS_HOME = Join-Path $TestDrive ('k' + [guid]::NewGuid().ToString('N'))
        $env:DBS_INPUT = $null
        $script:keys = [System.Collections.Queue]::new()
        Mock Test-DbsInteractive { $true }
        Mock Invoke-DbsCommand {}
        Mock Clear-Host {}
        Mock Read-Host { '' }
        Mock Start-Sleep {}
        Mock Read-DbsKeyPress { $script:keys.Dequeue() }
    }
    It 'pressing 7 runs the update straight away: the choice is read with a key press, never Read-Host' {
        foreach ($k in '7', 'x', 'q') { $script:keys.Enqueue($k) }   # choice, any key to go back, choice
        $all = @(Show-DbsMenu 6>&1)
        ($all | Where-Object { $_ -is [int] } | Select-Object -Last 1) | Should -Be 0
        Should -Invoke Invoke-DbsCommand -Times 1 -Exactly -ParameterFilter { $Command -eq 'update' }
        Should -Invoke Read-Host -Times 0 -Exactly
    }
    It 'only accepts the keys on the menu' {
        $script:keys.Enqueue('3')
        $null = Read-DbsInput -Prompt 'Choose' -SingleKey -Allowed '1234567q' -NoBack
        Should -Invoke Read-DbsKeyPress -Times 1 -Exactly -ParameterFilter { $Allowed -eq '1234567q' }
    }
    It 'every other question also accepts B (back)' {
        $script:keys.Enqueue('b')
        Read-DbsInput -Prompt 'Apply? [y/n]' -SingleKey -Allowed 'yn' | Should -Be 'b'
        Should -Invoke Read-DbsKeyPress -Times 1 -Exactly -ParameterFilter { $Allowed -eq 'ynb' }
    }
    It 'a page ends with a Back to the menu footer' {
        $script:keys.Enqueue('3'); $script:keys.Enqueue('x'); $script:keys.Enqueue('q')
        $all = @(Show-DbsMenu 6>&1)
        (($all | Where-Object { $_ -isnot [int] } | ForEach-Object { "$_" }) -join "`n") | Should -Match 'Back to the menu'
    }
    It 'falls back to typing when queued answers exist (tests, unattended runs)' {
        $env:DBS_INPUT = 'abc'
        try { Read-DbsInput -Prompt 'Choose' -SingleKey -Allowed '1' | Should -Be 'abc' } finally { $env:DBS_INPUT = $null }
        Should -Invoke Read-DbsKeyPress -Times 0 -Exactly
    }
}

Describe 'the menu looks like a menu (colour aside, the text is the same everywhere)' {
    BeforeEach {
        $env:DBS_HOME = Join-Path $TestDrive ('m' + [guid]::NewGuid().ToString('N'))
        Mock Invoke-DbsCommand {}
    }
    It 'has a title, rules between groups, bracketed keys with a hint each, and a key prompt' {
        $r = Invoke-Menu 'q'
        $r.Output | Should -Match '_{40,}'
        $r.Output | Should -Match 'DBS - keep your settings in sync'
        foreach ($k in '1', '2', '3', '4', '5', '6', '7', 'Q') { $r.Output | Should -Match "\[$k\]" }
        $r.Output | Should -Match '\[2\]\s+Sync now\s+\S'
    }
    It 'shows a status line (data repo and last sync) when interactive' {
        Mock Test-DbsInteractive { $true }
        Mock Clear-Host {}
        Mock Start-Sleep {}
        Mock Read-DbsKeyPress { 'x' }
        $r = Invoke-Menu 'q'
        $r.Output | Should -Match 'Data repo:'
        $r.Output | Should -Match 'Last sync:'
    }
}

Describe 'Write-DbsLine' {
    It 'writes the text unchanged and without colour when not interactive' {
        $env:DBS_INPUT = 'q'
        try {
            Mock Write-Host {}
            Write-DbsLine '  Could not clone x'
            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq '  Could not clone x' -and -not $ForegroundColor }
        } finally { $env:DBS_INPUT = $null }
    }
    It 'colours problems red, successes green and step headings cyan in a real console' {
        Mock Test-DbsInteractive { $true }
        Mock Write-Host {}
        Write-DbsLine '  Could not clone x'
        Write-DbsLine 'Done.'
        Write-DbsLine '[1/6] Checking git'
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $ForegroundColor -eq 'Red' }
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $ForegroundColor -eq 'Green' }
        Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $ForegroundColor -eq 'Cyan' }
    }
}

Describe 'centring' {
    It 'indents a block by half of the free width in a real console, and a fixed small indent otherwise' {
        Mock Get-DbsWidth { 120 }
        Mock Test-DbsInteractive { $true }
        (Get-DbsIndent -Width 64).Length | Should -Be 28
        Mock Test-DbsInteractive { $false }
        (Get-DbsIndent -Width 64).Length | Should -Be 2
    }
    It 'never goes negative in a narrow window' {
        Mock Get-DbsWidth { 50 }
        Mock Test-DbsInteractive { $true }
        (Get-DbsIndent -Width 64).Length | Should -Be 2
    }
}
