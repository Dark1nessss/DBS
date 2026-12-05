BeforeAll {
    . "$PSScriptRoot/../src/Json.ps1"
    function New-JsonFile([string]$Text, [string]$Name = ([guid]::NewGuid().ToString() + '.json')) {
        $p = Join-Path $TestDrive $Name
        [IO.File]::WriteAllText($p, $Text)
        return $p
    }
}

Describe 'Get-DbsSharedJson' {
    It 'gives the same text when keys are reordered and whitespace differs' {
        $a = New-JsonFile '{"b":1,"a":{"y":2,"x":[1,2]}}'
        $b = New-JsonFile "{`n  `"a`": { `"x`": [1,2], `"y`": 2 },`n  `"b`": 1 }"
        (Get-DbsSharedJson -Path $a -LocalKeys @()) | Should -Be (Get-DbsSharedJson -Path $b -LocalKeys @())
    }
    It 'ignores a LocalKeys change but sees a shared key change' {
        $base = New-JsonFile '{"theme":"dark","localKey":{"x":1}}'
        $local = New-JsonFile '{"theme":"dark","localKey":{"x":2}}'
        $shared = New-JsonFile '{"theme":"light","localKey":{"x":1}}'
        $h = Get-DbsSharedJson -Path $base -LocalKeys @('localKey')
        (Get-DbsSharedJson -Path $local -LocalKeys @('localKey')) | Should -Be $h
        (Get-DbsSharedJson -Path $shared -LocalKeys @('localKey')) | Should -Not -Be $h
    }
    It 'returns $null for a missing file' {
        Get-DbsSharedJson -Path (Join-Path $TestDrive 'nope.json') -LocalKeys @() | Should -BeNullOrEmpty
    }
    It 'throws "invalid JSON" for a half-written file' {
        $f = New-JsonFile '{"a":'
        { Get-DbsSharedJson -Path $f -LocalKeys @() } | Should -Throw '*invalid JSON*'
    }
    It 'throws "invalid JSON" for an empty file' {
        $f = New-JsonFile ''
        { Get-DbsSharedJson -Path $f -LocalKeys @() } | Should -Throw '*invalid JSON*'
    }
}

Describe 'Set-DbsSharedJson' {
    It 'keeps the existing LocalKeys value and replaces shared keys' {
        $f = New-JsonFile '{"theme":"dark","localKey":{"keep":true}}'
        Set-DbsSharedJson -Path $f -SharedJson '{"theme":"light","localKey":{"keep":false}}' -LocalKeys @('localKey')
        $o = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
        $o.theme | Should -Be 'light'
        $o.localKey.keep | Should -BeTrue
    }
    It 'creates missing folders and file without LocalKeys' {
        $f = Join-Path $TestDrive 'new\deep\settings.json'
        Set-DbsSharedJson -Path $f -SharedJson '{"theme":"light","localKey":{"x":1}}' -LocalKeys @('localKey')
        $o = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
        $o.theme | Should -Be 'light'
        $o.PSObject.Properties.Name | Should -Not -Contain 'localKey'
    }
    It 'writes UTF-8 without BOM' {
        $f = Join-Path $TestDrive 'bom.json'
        Set-DbsSharedJson -Path $f -SharedJson '{"a":1}' -LocalKeys @()
        $bytes = [IO.File]::ReadAllBytes($f)
        $bytes[0] | Should -Be ([byte][char]'{')
    }
    It 'round-trips plugin-shaped nested objects and arrays unchanged' {
        $src = '{"enabledPlugins":{"a@m":true,"b@m":false},"extraKnownMarketplaces":{"m":{"source":{"source":"github","repo":"o/r"},"autoUpdate":true}},"list":[1,"two",{"k":[]}],"empty":{}}'
        $in = New-JsonFile $src
        $shared = Get-DbsSharedJson -Path $in -LocalKeys @()
        $out = Join-Path $TestDrive 'out.json'
        Set-DbsSharedJson -Path $out -SharedJson $shared -LocalKeys @()
        (Get-DbsSharedJson -Path $out -LocalKeys @()) | Should -Be $shared
        ($shared | ConvertFrom-Json).list[2].k.Count | Should -Be 0
        ($shared | ConvertFrom-Json).enabledPlugins.'b@m' | Should -BeFalse
    }
    It 'throws invalid JSON when the existing machine file is invalid' {
        $f = New-JsonFile '{"a":'
        { Set-DbsSharedJson -Path $f -SharedJson '{"a":1}' -LocalKeys @('x') } | Should -Throw '*invalid JSON*'
    }
}
