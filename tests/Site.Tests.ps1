BeforeAll {
    $script:Docs = Join-Path $PSScriptRoot '..\docs'
    $script:Html = ''
    if (Test-Path (Join-Path $Docs 'index.html')) { $script:Html = Get-Content -LiteralPath (Join-Path $Docs 'index.html') -Raw }
    $script:Css = ''
    if (Test-Path (Join-Path $Docs 'style.css')) { $script:Css = Get-Content -LiteralPath (Join-Path $Docs 'style.css') -Raw }
    $script:Js = ''
    if (Test-Path (Join-Path $Docs 'site.js')) { $script:Js = Get-Content -LiteralPath (Join-Path $Docs 'site.js') -Raw }
    $script:OneLiner = 'irm https://raw.githubusercontent.com/Dark1nessss/DBS/main/dist/dbs.ps1 | iex'
}

Describe 'website (docs/)' {
    It 'has index.html, style.css and site.js' {
        foreach ($f in 'index.html', 'style.css', 'site.js') { Test-Path (Join-Path $Docs $f) | Should -BeTrue -Because $f }
    }
    It 'shows the exact one-liner' {
        $Html | Should -Match ([regex]::Escape($OneLiner))
    }
    It 'is a proper page: lang, viewport, title, exactly one h1' {
        $Html | Should -Match '<html[^>]*lang="en"'
        $Html | Should -Match '<meta[^>]*name="viewport"'
        $Html | Should -Match '<title>[^<]+</title>'
        ([regex]::Matches($Html, '<h1[\s>]')).Count | Should -Be 1
    }
    It 'never writes to the visitor''s clipboard (browser protections flag a page that puts a PowerShell command there)' {
        $Js | Should -Not -Match '(?i)clipboard|execCommand|\.copy\('
        $Html | Should -Not -Match '(?i)id="copy"|Copy command|navigator\.clipboard|oncopy'
    }
    It 'lets the visitor select the command themselves and says how' {
        $Css | Should -Match 'user-select:\s*all'
        $Html | Should -Match '<kbd>Ctrl</kbd>'
        $Html | Should -Match 'id="cmd"'
    }
    It 'makes download-and-run-from-a-file the main route: a GitHub button, then Run with PowerShell' {
        $Html | Should -Match '<a class="btn primary" href="https://github\.com/Dark1nessss/DBS/blob/main/dist/dbs\.ps1"'
        $Html | Should -Match 'Download raw file'
        $Html | Should -Match 'Run with PowerShell'
    }
    It 'keeps the one-liner, but only inside a collapsed "prefer one line" section' {
        $Html | Should -Match '<details[^>]*id="oneline"(?![^>]*open)[^>]*>[\s\S]*?irm https://raw\.githubusercontent\.com/Dark1nessss/DBS/main/dist/dbs\.ps1 \| iex[\s\S]*?</details>'
        $heroTop = $Html.Substring(0, $Html.IndexOf('id="oneline"'))
        $heroTop | Should -Not -Match 'irm https://'
    }
    It 'explains the ClickFix warning some browsers show' {
        $Html | Should -Match 'ClickFix'
    }
    It 'previews the real console: loader steps, logo and menu' {
        $Html | Should -Match 'Checking PowerShell'
        $Html | Should -Match '\|____/'
        $Html | Should -Match '\[\s*<span[^>]*>ok</span>\s*\]|\[ok\]'
    }
    It 'makes no requests to other sites: only github.com links, no http://, no CDN' {
        $Html | Should -Not -Match 'http://'
        $hosts = [regex]::Matches($Html, '(?:src|href)="https://([^/"]+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
        foreach ($h in $hosts) { @('github.com', 'raw.githubusercontent.com') | Should -Contain $h }
        $Css | Should -Not -Match 'url\(\s*["'']?https?:'
        $Css | Should -Not -Match '@import'
        $Js | Should -Not -Match 'fetch\(|XMLHttpRequest|WebSocket|sendBeacon'
    }
    It 'says plainly that the one-liner runs remote code, and links the source' {
        $Html | Should -Match 'remote code'
        $Html | Should -Match 'github\.com/Dark1nessss/DBS/blob/main/dist/dbs\.ps1'
    }
    It 'covers what is never synced, the dry run, no git, and adding a program' {
        $Html | Should -Match '(?i)never synced'
        $Html | Should -Match '\.credentials\.json'
        $Html | Should -Match '(?i)dry run'
        $Html | Should -Match '(?i)never runs git'
        $Html | Should -Match '(?i)add a program'
    }
    It 'respects reduced motion and shows keyboard focus' {
        $Css | Should -Match 'prefers-reduced-motion'
        $Css | Should -Match ':focus-visible'
    }
    It 'contains no personal data' {
        ($Html + $Css + $Js) | Should -Not -Match 'C:\\Users\\'
    }
    It 'has a tab icon that exists and is linked from the page' {
        $Html | Should -Match '<link[^>]*rel="icon"[^>]*href="favicon\.svg"'
        Test-Path (Join-Path $Docs 'favicon.svg') | Should -BeTrue
        (Get-Content -LiteralPath (Join-Path $Docs 'favicon.svg') -Raw) | Should -Match '<svg[^>]*xmlns="http://www\.w3\.org/2000/svg"'
    }
    It 'shows the command on one line, with no padding or background leaking onto it' {
        $Css | Should -Match '\.cmd code\s*\{[^}]*padding:\s*0'
        $Css | Should -Match '\.cmd code\s*\{[^}]*background:\s*none'
        $Css | Should -Match '\.cmd pre\s*\{[^}]*white-space:\s*nowrap'
        $Css | Should -Match '\.cmd pre\s*\{[^}]*overflow-x:\s*auto'
        $Html | Should -Match '<pre id="cmd" tabindex="0"'
    }
}
