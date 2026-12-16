function Invoke-SystemMonitor {

<#
.SYNOPSIS
    Runs all daily or weekly checks, or single checks by name, and logs the results

.DESCRIPTION
    Executes every *.sql and *.ps1 file in <ChecksPath>/<Schedule> in name order.
    includeChecks and excludeChecks in the settings file limit them to some of the checks.
    With -Check only the named checks run, whatever these lists say; without -Schedule they
    are looked up in the Daily, Weekly and Frequent folder.
    SQL files run against sqlServer/database from the settings file with Windows authentication,
    or with the SQL Server login sqlUser and its EncryptCredential-encrypted sqlPassword when set,
    PRINT/RAISERROR messages are written to the log. PowerShell files are executed and
    their output is written to the log; they can use $Settings (the parsed settings file),
    $csvFolder (csvFolder from the settings, default the folder of the logfile),
    $Schedule (empty for -Check without -Schedule) and the module's Invoke-SqlQuery.
    A check fails when it throws. Failed checks are sent as one message to the PSNotify
    group notificationGroup from the settings, Daily and Weekly with the log of the run attached
    (email only). With notifySuccess they also send a message when all checks are ok.
    When a check failed, the function ends with a non-terminating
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

    # Used by New-SqlConnection
    $sqlCredential = $null
    If ( -not [String]::IsNullOrEmpty($Settings.sqlUser) ) {
        try {
            $password = ConvertTo-SecureString -String (Convert-SecureToPlaintext -String $Settings.sqlPassword -ErrorAction Stop) -AsPlainText -Force
        } catch {
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                [System.Security.Cryptography.CryptographicException]::new("sqlPassword in '$( $SettingsFile )' cannot be decrypted, encrypt it with Convert-PlaintextToSecure as the account of the task on this machine: $( $_.Exception.Message )", $_.Exception),
                "SqlPasswordInvalid", [System.Management.Automation.ErrorCategory]::InvalidData, $SettingsFile))
        }
        $password.MakeReadOnly()
        $sqlCredential = [System.Data.SqlClient.SqlCredential]::new($Settings.sqlUser, $password)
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

    # Daily and Weekly also write a log of only this run, to attach it to the notification
    $runLog = $null
    $hasGroup = [String]::IsNullOrEmpty($Settings.notificationGroup) -eq $false
    If ( (Get-AdditionalLog).Name -contains "SystemMonitorRun" ) {
        Remove-AdditionalLogfile -Name "SystemMonitorRun"   # left over from a cancelled run in this session
    }
    If ( $hasGroup -and $null -eq $Check -and $Schedule -ne "Frequent" ) {
        # Own folder, so a logWatch pattern for the folder of the log does not report the same errors again
        $runLogFolder = Join-Path -Path (Split-Path -Path (Get-Logfile) -Parent) -ChildPath "runlogs"
        [void](New-Item -Path $runLogFolder -ItemType Directory -Force)
        $runLog = Join-Path -Path $runLogFolder -ChildPath "$( $Schedule )_$( [DateTime]::Now.ToString("yyyyMMddHHmmss") ).log"
        Add-AdditionalLogfile -Path $runLog -Name "SystemMonitorRun"
    }
    Write-Log -Message "SystemMonitor $( $runName ) started on $( $env:COMPUTERNAME ) with '$( $SettingsFile )'" -Severity INFO

    $results = [System.Collections.Generic.List[PSCustomObject]]::new()
    $folders = @( $Schedule )
    If ( [String]::IsNullOrEmpty($Schedule) ) {
        $folders = @( "Daily", "Weekly", "Frequent" | Where-Object { Test-Path -Path (Join-Path -Path $ChecksPath -ChildPath $_) } )
    }
    $checks = @( $folders | ForEach-Object { Get-ChildItem -Path (Join-Path -Path $ChecksPath -ChildPath $_) -File -Include "*.sql", "*.ps1" -Recurse } |
        Where-Object { $null -eq $Check -or (Test-CheckName -File $_ -Name $Check) } |
        Sort-Object -Property Name )
    If ( $checks.Count -eq 0 -and $null -ne $Check ) {
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
            [System.ArgumentException]::new("No check matches '$( $Check -join "', '" )' in '$( $ChecksPath )'"),
            "CheckNotFound", [System.Management.Automation.ErrorCategory]::ObjectNotFound, $Check))
    }

    # Checks named with -Check always run, the lists in the settings are for the whole schedules
    $include = @( $Settings.includeChecks | Where-Object { $_ } )
    $exclude = @( $Settings.excludeChecks | Where-Object { $_ } )
    If ( $null -eq $Check -and ( $include.Count + $exclude.Count ) -gt 0 ) {
        # Compared with all schedules, as the same settings file can be used for Daily, Weekly and Frequent
        $allChecks = @( Get-ChildItem -Path $ChecksPath -File -Include "*.sql", "*.ps1" -Recurse )
        foreach ( $name in $include + $exclude ) {
            If ( @( $allChecks | Where-Object { Test-CheckName -File $_ -Name $name } ).Count -eq 0 ) {
                Write-Log -Message "'$( $name )' in includeChecks/excludeChecks matches no check" -Severity WARNING
            }
        }
        $scheduled = $checks
        $checks = @( $scheduled | Where-Object {
            ( $include.Count -eq 0 -or (Test-CheckName -File $_ -Name $include) ) -and
            ( $exclude.Count -eq 0 -or -not (Test-CheckName -File $_ -Name $exclude) )
        } )
        $leftOut = @( $scheduled | Where-Object { $checks -notcontains $_ } )
        If ( $leftOut.Count -gt 0 ) {
            Write-Log -Message "Left out by includeChecks/excludeChecks: $( $leftOut.BaseName -join ', ' )" -Severity INFO
        }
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
    $summary = "$( $results.Count - $failed.Count ) ok, $( $failed.Count ) failed"
    Write-Log -Message "SystemMonitor $( $runName ) finished: $( $summary )" -Severity INFO

    If ( $null -ne $runLog ) {
        Remove-AdditionalLogfile -Name "SystemMonitorRun"
    }

    # notifySuccess is for the scheduled runs, not for checks named with -Check
    $notifySuccess = $null -eq $Check -and @( $Settings.notifySuccess ) -contains $Schedule
    $sent = $false
    If ( $hasGroup -and ( $failed.Count -gt 0 -or $notifySuccess ) ) {
        If ( $failed.Count -gt 0 ) {
            $subject = "$( $failed.Count ) check(s) failed"
            $lines = @( $failed | ForEach-Object { "$( $_.Check ): $( $_.Error )" } )
        } else {
            $subject = If ( $results.Count -gt 0 ) { "everything is ok" } else { "no check was run" }   # e.g. all left out
            $lines = @( $results | ForEach-Object { "$( $_.Check ): ok" } )
        }
        $notification = @{
            Name    = $Settings.notificationGroup
            Subject = "SystemMonitor $( $runName ) on $( $env:COMPUTERNAME ): $( $subject )"
            Message = ( $lines + "Summary: $( $summary ), log: $( Get-Logfile )" ) -join "`n"
        }
        If ( $null -ne $runLog ) {
            $notification.Attachment = $runLog
        }
        try {
            [void](Send-GroupNotification @notification)   # some channels return the answer of their server
            $sent = $true
        } catch {
            $failMessage = "Notification to group '$( $Settings.notificationGroup )' failed: $( $_.Exception.Message )"
            Write-Log -Message $failMessage -Severity ERROR -WriteToHostToo $false   # see the check failures above
            Write-Warning -Message $failMessage
        }
    }

    # Everything in it is in the main log, too, so it is only kept when it was sent
    If ( $null -ne $runLog -and $sent -eq $false ) {
        Remove-Item -Path $runLog -Force -ErrorAction SilentlyContinue
    }

    $results

    If ( $failed.Count -gt 0 ) {
        Write-Error -Message "$( $failed.Count ) SystemMonitor check(s) failed, see '$( $logfile )'"
    }

}
