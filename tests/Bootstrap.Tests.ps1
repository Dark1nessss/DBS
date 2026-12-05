Describe 'dbs.ps1 and the sources' {
    It 'dbs.ps1 exists and has no syntax errors' {
        $path = Join-Path "$PSScriptRoot\.." 'dbs.ps1'
        Test-Path $path | Should -BeTrue
        $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path $path).Path, [ref]$null, [ref]$errors)
        @($errors).Count | Should -Be 0
    }
    It 'the old bootstrap.ps1 is gone (the one-liner replaced it)' {
        Test-Path (Join-Path "$PSScriptRoot\.." 'bootstrap.ps1') | Should -BeFalse
    }
    It 'no source file runs git pull, commit or push' {
        $hits = Get-ChildItem -LiteralPath "$PSScriptRoot\..\src" -Filter *.ps1 | Select-String -Pattern 'git\s+(pull|commit|push)|\bpull --rebase|gh\s+repo\s+sync'
        @($hits).Count | Should -Be 0
    }
}
