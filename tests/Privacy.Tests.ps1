BeforeAll {
    $script:Root = (Resolve-Path "$PSScriptRoot/..").Path
    $script:Self = 'tests/Privacy.Tests.ps1'
    # The owner's private words are kept only as SHA-256 hashes of single lowercase words, so a public
    # reader cannot recover them from this file. Files are split into words and each word is hashed.
    $script:WordHashes = @(
        '349d55fa720b221d1cf047fe2fb453149d713ed4dcd055a3dab07cb33be01f37',
        '9d3508a8484ee2520ca5fe0e52eab835774efa3fe533267e914eb00ad78d2579'
    )
    $script:Sha = [Security.Cryptography.SHA256]::Create()
    function Test-HasPrivateWord([string]$Text) {
        foreach ($m in [regex]::Matches($Text, '[A-Za-z0-9]+')) {
            $h = ($Sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($m.Value.ToLowerInvariant())) | ForEach-Object { $_.ToString('x2') }) -join ''
            if ($WordHashes -contains $h) { return $true }
        }
        return $false
    }
    # This machine's own home path is read at run time, never stored.
    $script:Needles = @($env:USERPROFILE, '"autoMode":') | Where-Object { $_ }
    $script:Tracked = @(& git -C $Root ls-files) | Where-Object { $_ -ne $Self }
    $script:TextExt = '.ps1', '.psd1', '.md', '.json', '.html', '.css', '.js', '.yml', '.yaml', '.txt', '.gitignore', '.gitattributes'
}

Describe 'the public repo holds no personal data' {
    It 'tracks no file under files/' {
        @($Tracked | Where-Object { $_ -like 'files/*' }).Count | Should -Be 0
    }
    It 'has no personal needle in any tracked text file' {
        $hits = @()
        foreach ($f in $Tracked) {
            $ext = [IO.Path]::GetExtension($f)
            if ($TextExt -notcontains $ext -and $TextExt -notcontains (Split-Path $f -Leaf)) { continue }
            $path = Join-Path $Root $f
            if (-not (Test-Path -LiteralPath $path)) { continue }
            $text = [IO.File]::ReadAllText($path)
            foreach ($n in $Needles) { if ($text.IndexOf($n, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $hits += "$f contains a personal needle" } }
            if (Test-HasPrivateWord $text) { $hits += "$f contains a private word" }
        }
        $hits | Should -BeNullOrEmpty
    }
    It 'has no personal needle in dist/dbs.ps1' {
        $text = [IO.File]::ReadAllText((Join-Path $Root 'dist\dbs.ps1'))
        foreach ($n in $Needles) { $text.IndexOf($n, [StringComparison]::OrdinalIgnoreCase) | Should -BeLessThan 0 }
        Test-HasPrivateWord $text | Should -BeFalse
    }
    It 'ignores files/ so the captured settings cannot be committed here' {
        (Get-Content -LiteralPath (Join-Path $Root '.gitignore')) | Should -Contain 'files/'
    }
}
