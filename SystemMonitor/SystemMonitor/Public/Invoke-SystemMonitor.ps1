function Invoke-SystemMonitor {

<#
.SYNOPSIS
    Runs all daily or weekly checks, or single checks by name, and logs the results

.DESCRIPTION
    Executes every *.sql and *.ps1 file in <ChecksPath>/<Schedule> in name order.
    With -Check only the named checks run; without -Schedule they are looked up in
    the Daily, Weekly and Frequent folder.
    SQL files run against sqlServer/database from the settings file with Windows authentication,
    or with the SQL Server login sqlUser and its EncryptCredential-encrypted sqlPassword when set,
    PRINT/RAISERROR messages are written to the log. PowerShell files are executed and
    their output is written to the log; they can use $Settings (the parsed settings file),
    $csvFolder (csvFolder from the settings, default the folder of the logfile),
    $Schedule (empty for -Check without -Schedule) and the module's Invoke-SqlQuery.
    A check fails when it throws. Failed checks are sent as one message to the PSNotify
    group notificationGroup from the settings and the function ends with a non-terminating
    error, so a scheduled task shows a failed last run result.

.PARAMETER Schedule
    Daily, Weekly or Frequent, selects the subfolder of the checks to run. Optional with -Check.

.PARAMETER Check
    Names of the checks to run, with or without extension, wildcards allowed, e.g. "30_ssl*"

.PARAMETER SettingsFile
    YAML settings file, see settings.example.yaml in the module folder or New-SystemMonitorSettings.
    Without logfile in it, the log (and the csv files) go next to this file

.PARAMETER ChecksPath
    Folder that contains the Daily, Weekly and/or Frequent subfolders, defaults to the checks shipped with this module

.EXAMPLE
    Invoke-SystemMonitor -Schedule Daily

.EXAMPLE
    Invoke-SystemMonitor -Check "20_archivelog_daily_counts", "30_ssl*"

.NOTES
    Author:  florian.von.bracht@apteco.de
#>

    [CmdletBinding(DefaultParameterSetName="Schedule")]
    # sqlPassword is decrypted by EncryptCredential, which only returns plain text; it is turned into a SecureString right away for SqlCredential
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '')]
    param(
         [Parameter(Mandatory=$true, ParameterSetName="Schedule")]
         [Parameter(Mandatory=$false, ParameterSetName="Check")]
         [ValidateSet("Daily", "Weekly", "Frequent")][String]$Schedule
        ,[Parameter(Mandatory=$true, ParameterSetName="Check")][String[]]$Check
        ,[Parameter(Mandatory=$false)][String]$SettingsFile = "$( $env:ProgramData )/AptecoPSModules/SystemMonitor/settings.yaml"
        ,[Parameter(Mandatory=$false)][String]$ChecksPath = "$( $Script:moduleRoot )/Checks"
    )

    # ThrowTerminatingError instead of throw: a plain throw is skipped when the caller passes -ErrorAction SilentlyContinue,
    # then the run would go on without settings or end as "0 ok, 0 failed" without any check
    If ( (Test-Path -Path $SettingsFile) -eq $false ) {
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
            [System.IO.FileNotFoundException]::new("Settings file '$( $SettingsFile )' not found. Copy '$( $Script:moduleRoot )/settings.example.yaml' there and adjust it."),
            "SettingsFileNotFound", [System.Management.Automation.ErrorCategory]::ObjectNotFound, $SettingsFile))
    }
    try {
        $Settings = Get-Content -Path $SettingsFile -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Yaml -ErrorAction Stop
    } catch {
        # Without this, -ErrorAction SilentlyContinue would let the run go on with empty settings and the default logfile
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
            [System.IO.InvalidDataException]::new("Settings file '$( $SettingsFile )' cannot be read: $( $_.Exception.Message )", $_.Exception),
            "SettingsFileInvalid", [System.Management.Automation.ErrorCategory]::InvalidData, $SettingsFile))
    }
    If ( $Settings -isnot [System.Collections.IDictionary] ) {
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
            [System.IO.InvalidDataException]::new("Settings file '$( $SettingsFile )' contains no settings"),
            "SettingsFileInvalid", [System.Management.Automation.ErrorCategory]::InvalidData, $SettingsFile))
    }

    $logfile = $Settings.logfile
    If ( [String]::IsNullOrEmpty($logfile) ) {
        $logfile = Join-Path -Path (Split-Path -Path (Resolve-Path -Path $SettingsFile).Path -Parent) -ChildPath "systemmonitor.log"
    }
    [void](New-Item -Path (Split-Path -Path $logfile -Parent) -ItemType Directory -Force)
    Set-Logfile -Path $logfile

    # Used by Invoke-SqlQuery; reset on every run, the module scope outlives a run in the same session
    $Script:sqlCredential = $null
    If ( -not [String]::IsNullOrEmpty($Settings.sqlUser) ) {
        try {
            $password = ConvertTo-SecureString -String (Convert-SecureToPlaintext -String $Settings.sqlPassword -ErrorAction Stop) -AsPlainText -Force
        } catch {
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                [System.Security.Cryptography.CryptographicException]::new("sqlPassword in '$( $SettingsFile )' cannot be decrypted, encrypt it with Convert-PlaintextToSecure as the account of the task on this machine: $( $_.Exception.Message )", $_.Exception),
                "SqlPasswordInvalid", [System.Management.Automation.ErrorCategory]::InvalidData, $SettingsFile))
        }
        $password.MakeReadOnly()
        $Script:sqlCredential = [System.Data.SqlClient.SqlCredential]::new($Settings.sqlUser, $password)
    }

    # All csv files of the checks go here
    $csvFolder = $Settings.csvFolder
    If ( [String]::IsNullOrEmpty($csvFolder) ) {
        $csvFolder = Split-Path -Path $logfile -Parent
    }
    [void](New-Item -Path $csvFolder -ItemType Directory -Force)
    $runName = $Schedule
    If ( $PSCmdlet.ParameterSetName -eq "Check" ) {
        $runName = "manual run ($( $Check -join ', ' ))"
    }
    Write-Log -Message "SystemMonitor $( $runName ) started on $( $env:COMPUTERNAME ) with '$( $SettingsFile )'" -Severity INFO

    $results = [System.Collections.Generic.List[PSCustomObject]]::new()
    $folders = @( $Schedule )
    If ( [String]::IsNullOrEmpty($Schedule) ) {
        $folders = @( "Daily", "Weekly", "Frequent" | Where-Object { Test-Path -Path (Join-Path -Path $ChecksPath -ChildPath $_) } )
    }
    $checks = @( $folders | ForEach-Object { Get-ChildItem -Path (Join-Path -Path $ChecksPath -ChildPath $_) -File -Include "*.sql", "*.ps1" -Recurse } |
        Where-Object { $file = $_; $null -eq $Check -or @( $Check | Where-Object { $file.BaseName -like $_ -or $file.Name -like $_ } ).Count -gt 0 } |
        Sort-Object -Property Name )
    If ( $checks.Count -eq 0 -and $null -ne $Check ) {
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
            [System.ArgumentException]::new("No check matches '$( $Check -join "', '" )' in '$( $ChecksPath )'"),
            "CheckNotFound", [System.Management.Automation.ErrorCategory]::ObjectNotFound, $Check))
    }

    foreach ( $checkFile in $checks ) {

        Write-Log -Message "[$( $checkFile.BaseName )] Starting" -Severity INFO
        $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
        $errorMessage = $null

        try {
            If ( $checkFile.Extension -eq ".sql" ) {
                # shortcut: result sets of *.sql checks are not logged, only their PRINT/RAISERROR messages; log rows when a check needs it
                [void](Invoke-SqlQuery -Query (Get-Content -Path $checkFile.FullName -Raw -Encoding UTF8) -SqlServer $Settings.sqlServer -Database $Settings.database -LogPrefix $checkFile.BaseName)
            } else {
                & $checkFile.FullName | ForEach-Object { Write-Log -Message "[$( $checkFile.BaseName )] $( $_ )" -Severity INFO }
            }
            Write-Log -Message "[$( $checkFile.BaseName )] Finished in $( [int]$stopwatch.Elapsed.TotalSeconds )s" -Severity INFO
        } catch {
            $errorMessage = $_.Exception.Message
            # ERROR in the log, but a warning on the console: Write-Log's Write-Error follows the global
            # $ErrorActionPreference (not this function's -ErrorAction), so with 'Stop' it would end the run here,
            # before the other checks and the notification. The run ends with one Write-Error below
            $failMessage = "[$( $checkFile.BaseName )] Failed after $( [int]$stopwatch.Elapsed.TotalSeconds )s: $( $errorMessage )"
            Write-Log -Message $failMessage -Severity ERROR -WriteToHostToo $false
            Write-Warning -Message $failMessage
        }

        $results.Add([PSCustomObject]@{
            Check   = $checkFile.Name
            Success = $null -eq $errorMessage
            Seconds = [int]$stopwatch.Elapsed.TotalSeconds
            Error   = $errorMessage
        })

    }

    $failed = @( $results | Where-Object { $_.Success -eq $false } )
    Write-Log -Message "SystemMonitor $( $runName ) finished: $( $results.Count - $failed.Count ) ok, $( $failed.Count ) failed" -Severity INFO

    If ( $failed.Count -gt 0 -and [String]::IsNullOrEmpty($Settings.notificationGroup) -eq $false ) {
        try {
            Send-GroupNotification -Name $Settings.notificationGroup `
                -Subject "SystemMonitor $( $runName ) on $( $env:COMPUTERNAME ): $( $failed.Count ) check(s) failed" `
                -Message (( $failed | ForEach-Object { "$( $_.Check ): $( $_.Error )" } ) -join "`n")
        } catch {
            $failMessage = "Notification to group '$( $Settings.notificationGroup )' failed: $( $_.Exception.Message )"
            Write-Log -Message $failMessage -Severity ERROR -WriteToHostToo $false   # see the check failures above
            Write-Warning -Message $failMessage
        }
    }

    $results

    If ( $failed.Count -gt 0 ) {
        Write-Error -Message "$( $failed.Count ) SystemMonitor check(s) failed, see '$( $logfile )'"
    }

}
