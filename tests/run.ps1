param([string]$Path = (Join-Path $PSScriptRoot '.'), [string]$Tag)
Import-Module Pester -MinimumVersion 5.0 -MaximumVersion 5.99 -ErrorAction Stop
$cfg = New-PesterConfiguration
$cfg.Run.Path = $Path
$cfg.Run.PassThru = $true
$cfg.Output.Verbosity = 'Normal'
if ($Tag) { $cfg.Filter.Tag = $Tag }
$r = Invoke-Pester -Configuration $cfg
Write-Host "Passed: $($r.PassedCount) Failed: $($r.FailedCount)"
if ($r.FailedCount -gt 0 -or $r.Result -ne 'Passed') { exit 1 }
