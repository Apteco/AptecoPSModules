function Register-SystemMonitorTask {

<#
.SYNOPSIS
    Creates or updates the Windows scheduled task that runs Invoke-SystemMonitor

.DESCRIPTION
    Registers the task "\Apteco\SystemMonitor <Schedule>". Running it again with other
    values overwrites the existing task. SettingsFile and ChecksPath are passed on to
    Invoke-SystemMonitor when given. When the settings file does not exist yet, it is
    created from settings.example.yaml, review it before the first run.

    The task runs as the current user, because PSNotify keeps its channels per user.
    With -Credential it runs with that account and stored password. Without it, it uses
    an S4U logon (no stored password), which only reaches local resources: use -Credential
    when the SQL Server is on another machine.

.PARAMETER Schedule
    Daily, Weekly or Frequent (every RepeatMinutes, starting at At)

.PARAMETER At
    Start time, e.g. "03:00"

.PARAMETER DayOfWeek
    Weekday for the weekly task

.PARAMETER RepeatMinutes
    Interval of the Frequent task, default 15

.PARAMETER Credential
    Account the task runs with, the user name in the form DOMAIN\user

.PARAMETER SettingsFile
    YAML settings file for the task, created from settings.example.yaml when it does not exist yet

.PARAMETER ChecksPath
    Own checks folder, passed on to Invoke-SystemMonitor when given

.EXAMPLE
    Register-SystemMonitorTask -Schedule Daily -At "03:00"

.EXAMPLE
    Register-SystemMonitorTask -Schedule Weekly -DayOfWeek Sunday -At "04:00" -Credential (Get-Credential)

.NOTES
    Author:  florian.von.bracht@apteco.de
#>

    [CmdletBinding()]
    param(
         [Parameter(Mandatory=$true)][ValidateSet("Daily", "Weekly", "Frequent")][String]$Schedule
        ,[Parameter(Mandatory=$false)][DateTime]$At = "03:00"
        ,[Parameter(Mandatory=$false)][System.DayOfWeek]$DayOfWeek = [System.DayOfWeek]::Sunday
        ,[Parameter(Mandatory=$false)][ValidateRange(1, 1440)][int]$RepeatMinutes = 15
        ,[Parameter(Mandatory=$false)][PSCredential]$Credential
        ,[Parameter(Mandatory=$false)][String]$SettingsFile = "$( $env:ProgramData )/AptecoPSModules/SystemMonitor/settings.yaml"
        ,[Parameter(Mandatory=$false)][String]$ChecksPath
    )

    If ( (Test-Path -Path $SettingsFile) -eq $false ) {
        [void](New-Item -Path (Split-Path -Path $SettingsFile -Parent) -ItemType Directory -Force)
        Copy-Item -Path "$( $Script:moduleRoot )/settings.example.yaml" -Destination $SettingsFile
        Write-Warning -Message "Created '$( $SettingsFile )' from the example, please review it before the first run"
    }

    # Hand the given values on to Invoke-SystemMonitor, its defaults apply to the rest
    $forward = [System.Collections.Generic.List[String]]::new()
    $forward.Add("-Schedule $( $Schedule )")
    $forward.Add("-SettingsFile '$( (Resolve-Path -Path $SettingsFile).Path -replace "'", "''" )'")
    If ( $PSBoundParameters.ContainsKey("ChecksPath") ) {
        $forward.Add("-ChecksPath '$( $ChecksPath -replace "'", "''" )'")
    }
    $command = "Import-Module SystemMonitor; Invoke-SystemMonitor $( $forward -join ' ' )"

    # Same PowerShell edition (powershell.exe or pwsh.exe) as the one registering the task
    $action = New-ScheduledTaskAction -Execute (Get-Process -Id $PID).Path `
        -Argument "-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command `"$( $command )`""

    Switch ( $Schedule ) {
        "Daily"    { $trigger = New-ScheduledTaskTrigger -Daily -At $At }
        "Weekly"   { $trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek $DayOfWeek -At $At }
        # No RepetitionDuration means it repeats indefinitely
        "Frequent" { $trigger = New-ScheduledTaskTrigger -Once -At $At -RepetitionInterval (New-TimeSpan -Minutes $RepeatMinutes) }
    }

    $taskParams = @{
        TaskName    = "SystemMonitor $( $Schedule )"
        TaskPath    = "\Apteco\"
        Description = "Apteco SystemMonitor, $( $Schedule.ToLower() ) checks"
        Action      = $action
        Trigger     = $trigger
        Settings    = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -StartWhenAvailable
        Force       = $true
    }

    If ( $null -ne $Credential ) {
        $taskParams.User = $Credential.UserName
        $taskParams.Password = $Credential.GetNetworkCredential().Password
    } else {
        $taskParams.Principal = New-ScheduledTaskPrincipal -UserId "$( $env:USERDOMAIN )\$( $env:USERNAME )" -LogonType S4U
    }

    Register-ScheduledTask @taskParams

}
