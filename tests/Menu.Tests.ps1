BeforeAll {
    . "$PSScriptRoot/../src/Platform.ps1"
    . "$PSScriptRoot/../src/Cli.ps1"

    function Invoke-Menu([string]$Answers) {
        $env:DBS_INPUT = $Answers
        try {
            $all = @(Show-DbsMenu 6>&1)
        } finally { $env:DBS_INPUT = $null }
        $code = $all | Where-Object { $_ -is [int] } | Select-Object -Last 1
        $text = ($all | Where-Object { $_ -isnot [int] } | ForEach-Object { "$_" }) -join "`n"
        [pscustomobject]@{ Code = $code; Output = $text }
    }
}

Describe 'Read-DbsInput' {
    AfterEach { $env:DBS_INPUT = $null }
    It 'returns queued answers in order, keeps empty answers, then $null' {
        $env:DBS_INPUT = 'a;;b'
        Read-DbsInput -Prompt 'x' | Should -Be 'a'
        Read-DbsInput -Prompt 'x' | Should -Be ''
        Read-DbsInput -Prompt 'x' | Should -Be 'b'
        Read-DbsInput -Prompt 'x' | Should -BeNullOrEmpty
        Read-DbsInput -Prompt 'x' | Should -BeNullOrEmpty
    }
}

Describe 'Show-DbsMenu' {
    BeforeEach { Mock Invoke-DbsCommand {} }

    It 'q quits with 0 and prints the menu' {
        $r = Invoke-Menu 'q'
        $r.Code | Should -Be 0
        $r.Output | Should -Match 'DBS - keep your settings in sync'
        $r.Output | Should -Match '1\s+Set up this machine'
        $r.Output | Should -Match '7\s+Update this tool'
    }
    It '3 runs status once' {
        $null = Invoke-Menu '3;q'
        Should -Invoke Invoke-DbsCommand -Times 1 -Exactly -ParameterFilter { $Command -eq 'status' }
    }
    It '1, 2, 7 run setup, sync and update' {
        $null = Invoke-Menu '1;2;7;q'
        Should -Invoke Invoke-DbsCommand -Times 1 -Exactly -ParameterFilter { $Command -eq 'setup' }
        Should -Invoke Invoke-DbsCommand -Times 1 -Exactly -ParameterFilter { $Command -eq 'sync' }
        Should -Invoke Invoke-DbsCommand -Times 1 -Exactly -ParameterFilter { $Command -eq 'update' }
    }
    It 'an unknown answer and an empty answer each print the hint, then q still quits with 0' {
        $r = Invoke-Menu 'x;;q'
        $r.Code | Should -Be 0
        ([regex]::Matches($r.Output, 'Please type a number from the list\.')).Count | Should -Be 2
    }
    It 'three wrong answers in a row end the menu with 1' {
        (Invoke-Menu 'x;x;x').Code | Should -Be 1
    }
    It 'end of input ends the menu with 1 instead of looping' {
        (Invoke-Menu 'x;x').Code | Should -Be 1
    }
    It 'a good answer resets the wrong-answer count' {
        (Invoke-Menu 'x;x;3;x;x;q').Code | Should -Be 0
    }
    It '4 shows the diff, then resolves with the chosen side' {
        $null = Invoke-Menu '4;claude/settings;repo;q'
        Should -Invoke Invoke-DbsCommand -Times 1 -Exactly -ParameterFilter { $Command -eq 'diff' -and $Name -eq 'claude/settings' }
        Should -Invoke Invoke-DbsCommand -Times 1 -Exactly -ParameterFilter { $Command -eq 'resolve' -and $Name -eq 'claude/settings' -and $Use -eq 'repo' }
    }
    It '4 with an invalid side does not resolve' {
        $null = Invoke-Menu '4;claude/settings;nope;q'
        Should -Invoke Invoke-DbsCommand -Times 0 -Exactly -ParameterFilter { $Command -eq 'resolve' }
    }
    It '5 adds a program with the typed name' {
        $null = Invoke-Menu '5;myprog;q'
        Should -Invoke Invoke-DbsCommand -Times 1 -Exactly -ParameterFilter { $Command -eq 'add' -and $Name -eq 'myprog' }
    }
    It '6 on installs the schedule' {
        $null = Invoke-Menu '6;on;q'
        Should -Invoke Invoke-DbsCommand -Times 1 -Exactly -ParameterFilter { $Command -eq 'install-schedule' }
    }
    It 'an error inside a menu action is shown and the menu keeps going' {
        Mock Invoke-DbsCommand { throw 'boom' }
        $r = Invoke-Menu '3;q'
        $r.Code | Should -Be 0
        $r.Output | Should -Match 'ERROR: boom'
    }
}
