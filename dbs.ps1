# Development entry point: loads the loose src files and runs the launcher.
# (dist\dbs.ps1 is the same thing bundled into one file.) No param() block on purpose.
$ErrorActionPreference = 'Stop'
$script:DbsEntryPath = $PSCommandPath

foreach ($f in 'Platform', 'Safety', 'Json', 'State', 'Config', 'Definition', 'Sync', 'Claude') {
    . (Join-Path $PSScriptRoot "src\$f.ps1")
}
if ((Get-DbsOs) -eq 'Windows') { . (Join-Path $PSScriptRoot 'src\Platform.Windows.ps1') }
foreach ($f in 'Cli', 'Setup') {
    $path = Join-Path $PSScriptRoot "src\$f.ps1"
    if (Test-Path -LiteralPath $path) { . $path }
}

exit (Start-Dbs -Arguments $args)
