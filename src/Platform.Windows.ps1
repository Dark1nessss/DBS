# Windows-only pieces: the scheduled task and desktop notifications.

function Register-DbsSchedule {
    param([Parameter(Mandatory)][string]$ScriptPath, [string]$TaskName = 'DBS Sync')
    $user = "$env:USERDOMAIN\$env:USERNAME"
    $arg = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$ScriptPath`" sync -Scheduled"
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arg
    $logon = New-ScheduledTaskTrigger -AtLogOn -User $user
    $repeat = New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Hours 4)
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger @($logon, $repeat) -Settings $settings -Principal $principal -Force | Out-Null
}

function Unregister-DbsSchedule {
    param([string]$TaskName = 'DBS Sync')
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
}

function Send-DbsNotification {
    # Best effort: a notification must never break a sync.
    param([Parameter(Mandatory)][string]$Title, [Parameter(Mandatory)][string]$Message)
    try {
        Add-Type -AssemblyName System.Windows.Forms, System.Drawing
        $n = New-Object System.Windows.Forms.NotifyIcon
        $n.Icon = [System.Drawing.SystemIcons]::Warning
        $n.Visible = $true
        $n.ShowBalloonTip(10000, $Title, $Message, [System.Windows.Forms.ToolTipIcon]::Warning)
        Start-Sleep -Seconds 6
        $n.Dispose()
    } catch { }
}
