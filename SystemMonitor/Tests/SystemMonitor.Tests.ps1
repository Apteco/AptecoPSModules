BeforeAll {

    # Resolve WriteLog, PSNotify and their dependencies from this repository instead of installed versions
    $repoRoot = Resolve-Path "$PSScriptRoot/../.."
    $moduleFolders = "WriteLog", "PSNotify", "EncryptCredential", "ExtendFunction", "ImportDependency" | ForEach-Object { Join-Path $repoRoot $_ }
    $env:PSModulePath = ( @( $moduleFolders ) + $env:PSModulePath ) -join [System.IO.Path]::PathSeparator
    $env:PSNOTIFY_HOME = Join-Path $TestDrive "psnotify"

    Import-Module "$PSScriptRoot/../SystemMonitor" -Force
    $shippedChecks = "$PSScriptRoot/../SystemMonitor/Checks"

    # Safety net for all tests: nothing reaches PSNotify, a SQL Server or the Task Scheduler. Blocks and tests mock these
    # again where they need them; a call that no mock of theirs covers ends here. Notifications are swallowed (most
    # tests have failing checks), SQL and task registration fail the check/test, so a missing mock shows up
    Mock -ModuleName SystemMonitor Send-GroupNotification {}
    Mock -ModuleName SystemMonitor Invoke-SqlQuery { throw "Invoke-SqlQuery is not mocked for this call: $( $Database ): $( $Query )" }
    Mock -ModuleName SystemMonitor Register-ScheduledTask { throw "Register-ScheduledTask is not mocked in this test" }

    # Writes a settings file and returns its path
    function New-TestSettings {
        param([String]$Extra = "")
        $path = Join-Path $TestDrive "settings_$( [guid]::NewGuid() ).yaml"
        Set-Content -Path $path -Encoding UTF8 -Value @"
sqlServer: testserver
database: TestDB
notificationGroup: Ops
logfile: $( Join-Path $TestDrive "monitor.log" )
$( $Extra )
"@
        $path
    }

    # Copies the shipped settings.example.yaml into its own TestDrive folder and returns its path; without
    # logfile/csvFolder in the example, log and csv files land next to it
    function New-ExampleSettings {
        $path = Join-Path $TestDrive "example_$( [guid]::NewGuid() )/settings.yaml"
        New-SystemMonitorSettings -Path $path | Out-Null
        $path
    }

    # Copies one shipped check into its own checks folder and returns that folder
    function New-ChecksPathWith {
        param([String]$Schedule, [String]$Check)
        $path = Join-Path $TestDrive "checks_$( [guid]::NewGuid() )"
        New-Item -Path "$path/$Schedule" -ItemType Directory -Force | Out-Null
        Copy-Item -Path "$shippedChecks/$Schedule/$Check" -Destination "$path/$Schedule/"
        $path
    }

}

Describe "Invoke-SystemMonitor" {

    BeforeAll {
        $checks = Join-Path $TestDrive "checks"
        New-Item -Path "$checks/Daily", "$checks/Weekly" -ItemType Directory -Force | Out-Null
        Set-Content -Path "$checks/Daily/10_ok.ps1" -Value '"ok check ran against $( $Settings.database )"'
        Set-Content -Path "$checks/Daily/20_query.sql" -Value 'SELECT 1'
        Set-Content -Path "$checks/Weekly/10_broken.ps1" -Value 'throw "disk is full"'
        Set-Content -Path "$checks/Weekly/20_ok.ps1" -Value '"still runs after a failure"'
    }

    BeforeEach {
        Mock -ModuleName SystemMonitor Send-GroupNotification {}
        Mock -ModuleName SystemMonitor Invoke-SqlQuery {}
    }

    It "Runs sql and ps1 checks of the schedule in name order with the settings" {
        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath $checks -SettingsFile (New-TestSettings)

        $result.Check | Should -Be @( "10_ok.ps1", "20_query.sql" )
        $result.Success | Should -Not -Contain $false
        Get-Content (Join-Path $TestDrive "monitor.log") -Raw | Should -Match "\[10_ok\] ok check ran against TestDB"
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 1 -ParameterFilter { $SqlServer -eq "testserver" -and $Database -eq "TestDB" -and $Query -match "SELECT 1" }
        Should -Invoke -ModuleName SystemMonitor Send-GroupNotification -Times 0
    }

    It "Keeps going after a failed check, notifies the group once and writes an error" {
        $result = Invoke-SystemMonitor -Schedule Weekly -ChecksPath $checks -SettingsFile (New-TestSettings) -ErrorAction SilentlyContinue -ErrorVariable err

        $result.Success | Should -Be @( $false, $true )
        $result[0].Error | Should -Be "disk is full"
        $err | Should -Not -BeNullOrEmpty
        Should -Invoke -ModuleName SystemMonitor Send-GroupNotification -Times 1 -ParameterFilter { $Name -eq "Ops" -and $Message -match "10_broken.ps1: disk is full" }
    }

    It "Keeps going after a failed check when the global ErrorActionPreference is Stop, as in GitHub Actions or scripts" {
        # Write-Log in the WriteLog module follows the global preference, not -ErrorAction of Invoke-SystemMonitor
        $before = $global:ErrorActionPreference
        try {
            $global:ErrorActionPreference = "Stop"
            $result = Invoke-SystemMonitor -Schedule Weekly -ChecksPath $checks -SettingsFile (New-TestSettings) -ErrorAction SilentlyContinue -WarningAction SilentlyContinue
        } finally {
            $global:ErrorActionPreference = $before
        }
        $result.Success | Should -Be @( $false, $true )
        Should -Invoke -ModuleName SystemMonitor Send-GroupNotification -Times 1
        Get-Content (Join-Path $TestDrive "monitor.log") -Raw | Should -Match "\tERROR\t\[10_broken\] Failed after \d+s: disk is full"
    }

    It "Sends nothing without a notification group" {
        $settings = New-TestSettings
        (Get-Content $settings) -replace "notificationGroup: Ops", 'notificationGroup: ""' | Set-Content $settings
        Invoke-SystemMonitor -Schedule Weekly -ChecksPath $checks -SettingsFile $settings -ErrorAction SilentlyContinue | Out-Null
        Should -Invoke -ModuleName SystemMonitor Send-GroupNotification -Times 0
    }

    It "Runs single checks by name from both schedules" {
        $result = Invoke-SystemMonitor -Check "20_ok", "20_query.sql" -ChecksPath $checks -SettingsFile (New-TestSettings)

        $result.Check | Should -Be @( "20_ok.ps1", "20_query.sql" )
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 1
    }

    It "Limits -Check to the given schedule and supports wildcards" {
        $result = Invoke-SystemMonitor -Schedule Daily -Check "*ok*" -ChecksPath $checks -SettingsFile (New-TestSettings)
        $result.Check | Should -Be @( "10_ok.ps1" )
    }

    It "Limits the schedule to includeChecks without excludeChecks, -Check overrides both" {
        $include = New-TestSettings -Extra 'includeChecks: [ "20_*" ]'
        (Invoke-SystemMonitor -Schedule Daily -ChecksPath $checks -SettingsFile $include).Check | Should -Be "20_query.sql"
        (Invoke-SystemMonitor -Schedule Daily -Check "10_ok" -ChecksPath $checks -SettingsFile $include).Check | Should -Be "10_ok.ps1"

        $exclude = New-TestSettings -Extra 'excludeChecks: 20_query.sql'
        (Invoke-SystemMonitor -Schedule Daily -ChecksPath $checks -SettingsFile $exclude).Check | Should -Be "10_ok.ps1"

        $both = New-TestSettings -Extra "includeChecks: [ `"*_ok`", `"20_*`" ]`nexcludeChecks: [ `"20_*`" ]"
        (Invoke-SystemMonitor -Schedule Daily -ChecksPath $checks -SettingsFile $both).Check | Should -Be "10_ok.ps1"
    }

    It "Warns about names in excludeChecks that match no check of any schedule" {
        $settings = Join-Path $TestDrive "typo/settings.yaml"
        New-Item -Path (Split-Path $settings) -ItemType Directory -Force | Out-Null
        Set-Content -Path $settings -Value "sqlServer: testserver`ndatabase: TestDB`nexcludeChecks: [ 10_broken, 99_typo ]"
        (Invoke-SystemMonitor -Schedule Daily -ChecksPath $checks -SettingsFile $settings).Count | Should -Be 2
        $log = Get-Content (Join-Path (Split-Path $settings) "systemmonitor.log") -Raw
        $log | Should -Match "'99_typo' in includeChecks/excludeChecks matches no check"
        $log | Should -Not -Match "'10_broken' in"   # a weekly check
    }

    It "Attaches the log of the run to the notification of Daily and keeps it only when it was sent" {
        $folder = Join-Path $TestDrive "runlog_$( [guid]::NewGuid() )"
        New-Item -Path $folder -ItemType Directory -Force | Out-Null
        $settings = New-TestSettings -Extra "excludeChecks: [ 99_none ]"
        ( Get-Content $settings ) -replace "^logfile:.*", "logfile: $( Join-Path $folder "monitor.log" )" | Set-Content $settings
        $failing = Join-Path $folder "checks"
        New-Item -Path "$failing/Daily" -ItemType Directory -Force | Out-Null
        Set-Content -Path "$failing/Daily/10_broken.ps1" -Value 'throw "disk is full"'
        Mock -ModuleName SystemMonitor Send-GroupNotification { "answer of the server" }

        # All ok and no notifySuccess: nothing sent, no file left
        Invoke-SystemMonitor -Schedule Daily -ChecksPath $checks -SettingsFile $settings | Out-Null
        Get-ChildItem "$folder/runlogs" | Should -BeNullOrEmpty

        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath $failing -SettingsFile $settings -ErrorAction SilentlyContinue
        @( $result ).Check | Should -Be "10_broken.ps1"   # the answer is no result
        $runLog = @( Get-ChildItem "$folder/runlogs" )
        $runLog.Count | Should -Be 1
        $content = Get-Content $runLog.FullName -Raw
        $content | Should -Match "Daily started"
        $content | Should -Match "ERROR\t\[10_broken\] Failed"
        $content | Should -Match "finished: 0 ok, 1 failed"
        $content | Should -Not -Match "10_ok"   # the run before
        Should -Invoke -ModuleName SystemMonitor Send-GroupNotification -Times 1 -Exactly -ParameterFilter { $Attachment -eq $runLog.FullName }
        Remove-Item $runLog.FullName

        # Sending failed
        Mock -ModuleName SystemMonitor Send-GroupNotification { throw "no connection" }
        Invoke-SystemMonitor -Schedule Daily -ChecksPath $failing -SettingsFile $settings -ErrorAction SilentlyContinue | Out-Null
        Get-ChildItem "$folder/runlogs" | Should -BeNullOrEmpty
        Get-Content "$folder/monitor.log" -Raw | Should -Match "Notification to group 'Ops' failed: no connection"
    }

    It "Reports success only for the schedules in notifySuccess, and never without any check" {
        $settings = New-TestSettings -Extra "notifySuccess: [ Daily ]"
        Invoke-SystemMonitor -Schedule Daily -ChecksPath $checks -SettingsFile $settings | Out-Null
        Invoke-SystemMonitor -Schedule Weekly -Check "20_ok" -ChecksPath $checks -SettingsFile $settings | Out-Null
        Should -Invoke -ModuleName SystemMonitor Send-GroupNotification -Times 1 -Exactly
        Should -Invoke -ModuleName SystemMonitor Send-GroupNotification -Times 1 -Exactly -ParameterFilter { $Subject -like "*Daily*everything is ok" -and $Message -match "10_ok.ps1: ok" -and $Message -match "Summary: 2 ok, 0 failed" }

        $empty = New-TestSettings -Extra "notifySuccess: [ Daily ]`nexcludeChecks: [ `"*`" ]"
        Invoke-SystemMonitor -Schedule Daily -ChecksPath $checks -SettingsFile $empty | Out-Null
        Should -Invoke -ModuleName SystemMonitor Send-GroupNotification -Times 1 -Exactly -ParameterFilter { $Subject -like "*no check was run" }
    }

    It "Stops when no check matches" {
        { Invoke-SystemMonitor -Check "nope" -ChecksPath $checks -SettingsFile (New-TestSettings) } | Should -Throw "No check matches*"
    }

    It "Stops when the settings file is missing" {
        { Invoke-SystemMonitor -Schedule Daily -SettingsFile (Join-Path $TestDrive "nope.yaml") } | Should -Throw "*settings.example.yaml*"
    }

    It "Stops even with -ErrorAction SilentlyContinue, which would skip a plain throw" {
        { Invoke-SystemMonitor -Check "nope" -ChecksPath $checks -SettingsFile (New-TestSettings) -ErrorAction SilentlyContinue } | Should -Throw "No check matches*" -ErrorId "CheckNotFound,Invoke-SystemMonitor"
        { Invoke-SystemMonitor -Schedule Daily -SettingsFile (Join-Path $TestDrive "nope.yaml") -ErrorAction SilentlyContinue } | Should -Throw "*settings.example.yaml*" -ErrorId "SettingsFileNotFound,Invoke-SystemMonitor"
    }

    It "Stops on a broken or empty settings file instead of running with the default logfile" {
        $broken = Join-Path $TestDrive "broken.yaml"
        Set-Content -Path $broken -Encoding UTF8 -Value "sqlServer: testserver`nlogfile: $( Join-Path $TestDrive "broken.log" )`n  database: [unclosed"
        { Invoke-SystemMonitor -Schedule Daily -ChecksPath $checks -SettingsFile $broken -ErrorAction SilentlyContinue } | Should -Throw "*cannot be read*" -ErrorId "SettingsFileInvalid,Invoke-SystemMonitor"
        $empty = Join-Path $TestDrive "empty.yaml"
        Set-Content -Path $empty -Encoding UTF8 -Value "# only a comment"
        { Invoke-SystemMonitor -Schedule Daily -ChecksPath $checks -SettingsFile $empty -ErrorAction SilentlyContinue } | Should -Throw "*contains no settings*" -ErrorId "SettingsFileInvalid,Invoke-SystemMonitor"
        Test-Path (Join-Path $TestDrive "broken.log") | Should -BeFalse
    }

    It "Writes log and csv files next to the settings file when logfile and csvFolder are not set" {
        $settings = New-ExampleSettings
        Invoke-SystemMonitor -Schedule Daily -ChecksPath $checks -SettingsFile $settings | Out-Null
        Get-Content (Join-Path (Split-Path $settings -Parent) "systemmonitor.log") -Raw | Should -Match "\[10_ok\] ok check ran against WS_DB01"
    }

    It "Connects with the SQL login from ps1 checks and helpers, and with Windows authentication without sqlUser" {
        Mock -ModuleName SystemMonitor Convert-SecureToPlaintext { "s3cret" } -ParameterFilter { $String -eq "ApSec2|Machine|abc" }
        # A real check file: its own script scope is what hid the login from Invoke-SqlQuery in 0.0.3
        $loginChecks = Join-Path $TestDrive "login_checks"
        New-Item -Path "$loginChecks/Daily" -ItemType Directory -Force | Out-Null
        Set-Content -Path "$loginChecks/Daily/10_login.ps1" -Value @'
$c = New-SqlConnection -SqlServer "testserver" -Database "TestDB"
$password = If ( $c.Credential ) { [System.Net.NetworkCredential]::new("", $c.Credential.Password).Password }
throw "user=$( $c.Credential.UserId ) password=$( $password ) windows=$( $c.ConnectionString -match 'Integrated Security=True' )"
'@

        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath $loginChecks -SettingsFile (New-TestSettings -Extra "sqlUser: monitor`nsqlPassword: ApSec2|Machine|abc") -ErrorAction SilentlyContinue
        $result.Error | Should -Be "user=monitor password=s3cret windows=False"

        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath $loginChecks -SettingsFile (New-TestSettings) -ErrorAction SilentlyContinue
        $result.Error | Should -Be "user= password= windows=True"
    }

    It "Stops before any check when sqlPassword cannot be decrypted" {
        Mock -ModuleName SystemMonitor Convert-SecureToPlaintext { throw "wrong keyfile" }
        { Invoke-SystemMonitor -Schedule Daily -ChecksPath $checks -SettingsFile (New-TestSettings -Extra "sqlUser: monitor`nsqlPassword: ApSec2|Machine|abc") -ErrorAction SilentlyContinue } |
            Should -Throw "*cannot be decrypted*wrong keyfile*" -ErrorId "SqlPasswordInvalid,Invoke-SystemMonitor"
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 0
    }

}

Describe "Check 05_failed_delivery_job_sizes" {

    It "Appends the job sizes per day from the job queue database, with culture independent numbers" {
        $folder = New-Item -Path (Join-Path $TestDrive "csv_$( [guid]::NewGuid() )") -ItemType Directory
        $csv = Join-Path $folder "failed_delivery_jobs_daily.csv"
        Mock -ModuleName SystemMonitor Invoke-SqlQuery {
            [PSCustomObject]@{ Date = [DateTime]::Today.AddDays(-1); Jobs = 4; AvgUncompressedLength = 123456; AvgResultMB = [decimal]1.5; MaxResultMB = [decimal]12.25 }
        }

        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath (New-ChecksPathWith -Schedule Daily -Check "05_failed_delivery_job_sizes.ps1") -SettingsFile (New-TestSettings -Extra "csvFolder: $( $folder )")

        $result.Success | Should -BeTrue
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 1 -ParameterFilter { $Database -eq "TestDB" -and $Query -match "JobType = 'PS_LISTFAILEDDELIVERIES'" }
        ( Get-Content $csv )[0] | Should -Be '"Date";"Jobs";"AvgUncompressedLength";"AvgResultMB";"MaxResultMB"'
        ( Get-Content $csv )[1] | Should -Be "`"$( [DateTime]::Today.AddDays(-1).ToString("yyyy-MM-dd") )`";`"4`";`"123456`";`"1.5`";`"12.25`""
    }

}

Describe "Check 06_heartbeats" {

    BeforeAll {
        $checksPath = New-ChecksPathWith -Schedule Daily -Check "06_heartbeats.ps1"
        $now = [DateTime]::Now
    }

    It "Passes up to 20 minutes and fails for an older or missing heartbeat" {
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "DeliveryHeartbeat" } {
            [PSCustomObject]@{ FriendlyName = "db01"; LastUpdated = $now.AddMinutes(-20); AgeMinutes = 20; ServerTime = $now }
        }
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "WorkflowHeartbeat WHERE MachineIdentity IS NOT NULL" } {
            [PSCustomObject]@{ FriendlyName = "db01"; LastUpdated = $now.AddMinutes(-1); AgeMinutes = 1; ServerTime = $now }
        }
        ( Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile (New-TestSettings) ).Success | Should -BeTrue

        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "DeliveryHeartbeat" } {
            [PSCustomObject]@{ FriendlyName = "db01"; LastUpdated = $now.AddMinutes(-21); AgeMinutes = 21; ServerTime = $now }
        }
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "WorkflowHeartbeat" } {}
        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile (New-TestSettings) -ErrorAction SilentlyContinue
        $result.Error | Should -Match "Delivery heartbeat of db01: .* 21 minute\(s\) old \(limit 20\)"
        $result.Error | Should -Match "Workflow has no heartbeat"
    }

    It "Still checks the workflow when the delivery heartbeat cannot be read" {
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "DeliveryHeartbeat" } { throw "permission denied" }
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "WorkflowHeartbeat" } {
            [PSCustomObject]@{ FriendlyName = "db01"; LastUpdated = $now.AddMinutes(-90); AgeMinutes = 90; ServerTime = $now }
        }
        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile (New-TestSettings) -ErrorAction SilentlyContinue
        $result.Error | Should -Match "Delivery heartbeat cannot be read: permission denied"
        $result.Error | Should -Match "Workflow heartbeat of db01: .* 90 minute"
    }

}

Describe "Checks 07_delivery_counts and 08_workflow_counts" {

    BeforeEach {
        $folder = New-Item -Path (Join-Path $TestDrive "counts_$( [guid]::NewGuid() )") -ItemType Directory
        $settings = Join-Path $folder "settings.yaml"
        Set-Content -Path $settings -Value "sqlServer: testserver`ndatabase: TestDB"
    }

    It "Logs the total and one line per ActionStatus" {
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "FROM dbo.DeliveryActionState" -and $Query -match "ActionStatus" -and $Database -eq "TestDB" } {
            [PSCustomObject]@{ GroupName = "Delivered"; Today = 1; Yesterday = 2; Last14 = 5; Last30 = 9 }
            [PSCustomObject]@{ GroupName = "Failed"; Today = 0; Yesterday = 1; Last14 = 1; Last30 = 2 }
        }
        ( Invoke-SystemMonitor -Schedule Daily -ChecksPath (New-ChecksPathWith -Schedule Daily -Check "07_delivery_counts.ps1") -SettingsFile $settings ).Success | Should -BeTrue
        $log = Get-Content (Join-Path $folder "systemmonitor.log") -Raw
        $log | Should -Match "Deliveries, total: 1 today, 3 yesterday, 6 in 14 days, 11 in 30 days"
        $log | Should -Match "Deliveries, Delivered: 1 today, 2 yesterday, 5 in 14 days, 9 in 30 days"
        $log | Should -Match "Deliveries, Failed: 0 today, 1 yesterday, 1 in 14 days, 2 in 30 days"
    }

    It "Logs the workflow jobs per JobStatus, and zeros without rows" {
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "FROM dbo.WorkflowActionState\r?\n" } {}
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "LEFT JOIN dbo.JobQueue AS j" -and $Query -match "j.JobStatus" } {
            [PSCustomObject]@{ GroupName = "done"; Today = 1; Yesterday = 1; Last14 = 2; Last30 = 4 }
            [PSCustomObject]@{ GroupName = "not in the job queue anymore"; Today = 0; Yesterday = 0; Last14 = 0; Last30 = 3 }
        }
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "FROM dbo.JobQueue\r?\n" -and $Query -match "JobType IN \(SELECT" } {
            [PSCustomObject]@{ GroupName = "PS_BLOCK done"; Today = 5; Yesterday = 6; Last14 = 20; Last30 = 40 }
        }
        ( Invoke-SystemMonitor -Schedule Daily -ChecksPath (New-ChecksPathWith -Schedule Daily -Check "08_workflow_counts.ps1") -SettingsFile $settings ).Success | Should -BeTrue
        $log = Get-Content (Join-Path $folder "systemmonitor.log") -Raw
        $log | Should -Match "Workflow actions by last start, total: 0 today"
        $log | Should -Match "Last job of the workflow actions, total: 1 today, 1 yesterday, 2 in 14 days, 7 in 30 days"
        $log | Should -Match "Last job of the workflow actions, not in the job queue anymore: 0 today"
        $log | Should -Match "All workflow jobs, PS_BLOCK done: 5 today, 6 yesterday, 20 in 14 days, 40 in 30 days"
    }

}

Describe "Check 20_archivelog_daily_counts" {

    BeforeAll {
        $checksPath = New-ChecksPathWith -Schedule Daily -Check "20_archivelog_daily_counts.ps1"
        $today = [DateTime]::Today
    }

    BeforeEach {
        $folder = New-Item -Path (Join-Path $TestDrive "csv_$( [guid]::NewGuid() )") -ItemType Directory
        $csv = Join-Path $folder "archivelog_daily.csv"
        $settings = New-TestSettings -Extra "csvFolder: $( $folder )`narchiveLog:`n  database: ar_test"
    }

    It "Reads the whole table when the csv does not exist, without today" {
        Mock -ModuleName SystemMonitor Invoke-SqlQuery {
            [PSCustomObject]@{ Date = [DateTime]::Today.AddDays(-5); Archived = 7 }
            [PSCustomObject]@{ Date = [DateTime]::Today.AddDays(-1); Archived = 3 }
        }

        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile $settings

        $result.Success | Should -BeTrue
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 1 -ParameterFilter { $Database -eq "ar_test" -and $Parameters.from -eq [DateTime]::new(1900, 1, 1) }
        $rows = Import-Csv $csv -Delimiter ";"
        $rows.Date | Should -Be @( $today.AddDays(-5).ToString("yyyy-MM-dd"), $today.AddDays(-1).ToString("yyyy-MM-dd") )
        $rows.Archived | Should -Be @( "7", "3" )
    }

    It "Continues after the last csv date and writes 0 for a yesterday without archiving" {
        Set-Content -Path $csv -Encoding UTF8 -Value "`"Date`";`"Archived`"", "`"$( $today.AddDays(-2).ToString("yyyy-MM-dd") )`";`"4`""
        Mock -ModuleName SystemMonitor Invoke-SqlQuery {}

        Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile $settings | Out-Null

        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 1 -ParameterFilter { $Parameters.from -eq [DateTime]::Today.AddDays(-1) }
        $rows = Import-Csv $csv -Delimiter ";"
        $rows[-1].Date | Should -Be $today.AddDays(-1).ToString("yyyy-MM-dd")
        $rows[-1].Archived | Should -Be "0"
        $rows.Count | Should -Be 2
    }

    It "Does not query again when yesterday is already in the csv" {
        Set-Content -Path $csv -Encoding UTF8 -Value "`"Date`";`"Archived`"", "`"$( $today.AddDays(-1).ToString("yyyy-MM-dd") )`";`"4`""
        Mock -ModuleName SystemMonitor Invoke-SqlQuery {}

        Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile $settings | Out-Null

        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 0
        @( Import-Csv $csv -Delimiter ";" ).Count | Should -Be 1
    }

}

Describe "Check 30_ssl_certificates" {

    BeforeAll {
        $checksPath = New-ChecksPathWith -Schedule Daily -Check "30_ssl_certificates.ps1"
    }

    BeforeEach {
        Mock -ModuleName SystemMonitor Send-GroupNotification {}
        Mock -ModuleName SystemMonitor Get-ChildItem -ParameterFilter { "$Path" -like "*SslBindingInfo*" } {
            $binding = [PSCustomObject]@{ PSChildName = "0.0.0.0:443" }
            $binding | Add-Member -MemberType ScriptMethod -Name GetValue -Value { param($name) @{ SslCertHash = [byte[]]( 0xAB, 0x01 ); SslCertStoreName = "WebHosting" }[$name] }
            $binding
        }
    }

    It "Fails when the bound certificate expires within warnDays" {
        Mock -ModuleName SystemMonitor Get-Item -ParameterFilter { $Path -eq "Cert:\LocalMachine\WebHosting\AB01" } {
            [PSCustomObject]@{ Subject = "CN=orbit.example"; NotAfter = [DateTime]::Now.AddDays(10) }
        }
        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile (New-TestSettings -Extra "sslCertificates:`n  warnDays: 30") -ErrorAction SilentlyContinue
        $result.Error | Should -Match "CN=orbit.example expires .* \(\d+ days left\)"
    }

    It "Passes when the certificate is valid long enough" {
        Mock -ModuleName SystemMonitor Get-Item -ParameterFilter { $Path -like "Cert:*" } {
            [PSCustomObject]@{ Subject = "CN=orbit.example"; NotAfter = [DateTime]::Now.AddDays(200) }
        }
        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile (New-TestSettings -Extra "sslCertificates:`n  warnDays: 30")
        $result.Success | Should -BeTrue
    }

    It "Names SNI bindings by HostnamePort when the key is a GUID, as on newer Windows versions" {
        Mock -ModuleName SystemMonitor Get-ChildItem -ParameterFilter { "$Path" -like "*SslBindingInfo*" } {
            $binding = [PSCustomObject]@{ PSChildName = "{2a8fee8d-f49d-11f1-ac79-3cecef2260ac}" }
            $binding | Add-Member -MemberType ScriptMethod -Name GetValue -Value { param($name) @{ SslCertHash = [byte[]]( 0xAB, 0x01 ); SslCertStoreName = "WebHosting"; HostnamePort = "orbit.example:443" }[$name] }
            $binding
        }
        Mock -ModuleName SystemMonitor Get-Item -ParameterFilter { $Path -like "Cert:*" } {
            [PSCustomObject]@{ Subject = "CN=orbit.example"; NotAfter = [DateTime]::Now.AddDays(10) }
        }
        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile (New-TestSettings -Extra "sslCertificates:`n  warnDays: 30") -ErrorAction SilentlyContinue
        $result.Error | Should -Match "^orbit\.example:443: CN=orbit.example expires"
    }

    It "Fails when the bound certificate is missing from the store" {
        Mock -ModuleName SystemMonitor Get-Item -ParameterFilter { $Path -like "Cert:*" } {}
        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile (New-TestSettings -Extra "sslCertificates:`n  warnDays: 30") -ErrorAction SilentlyContinue
        $result.Error | Should -Match "AB01 not found"
    }

    It "Does nothing without the sslCertificates section" {
        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile (New-TestSettings)
        $result.Success | Should -BeTrue
        Should -Invoke -ModuleName SystemMonitor Get-ChildItem -Times 0 -ParameterFilter { "$Path" -like "*SslBindingInfo*" }
    }

}

Describe "Check 40_rotate_orbit_logs" {

    It "Deletes only old files of the RollingFile pattern from appsettings.json" {
        $logs = Join-Path $TestDrive "orbitlogs"
        New-Item -Path $logs -ItemType Directory -Force | Out-Null
        $appSettings = Join-Path $TestDrive "appsettings.json"
        # RollingFile nested in an Async sink, as Serilog allows
        @{ Serilog = @{ WriteTo = @( @{ Name = "Async"; Args = @{ configure = @( @{ Name = "RollingFile"; Args = @{ pathFormat = "$logs\OrbitAPI-{Date}.txt" } } ) } } ) } } |
            ConvertTo-Json -Depth 10 | Set-Content -Path $appSettings -Encoding UTF8

        "OrbitAPI-20200101.txt", "OrbitAPI-20261201.txt", "other-20200101.txt" | ForEach-Object { Set-Content -Path "$logs/$_" -Value "x" }
        "OrbitAPI-20200101.txt", "other-20200101.txt" | ForEach-Object { (Get-Item "$logs/$_").LastWriteTime = [DateTime]::Today.AddDays(-60) }

        $settings = New-TestSettings -Extra "orbitLogs:`n  retentionDays: 30`n  appSettingsFiles:`n    - $( $appSettings )`n    - $( Join-Path $TestDrive "missing.json" )"
        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath (New-ChecksPathWith -Schedule Daily -Check "40_rotate_orbit_logs.ps1") -SettingsFile $settings

        $result.Success | Should -BeTrue
        $remaining = @( Get-ChildItem $logs ).Name
        $remaining.Count | Should -Be 2
        $remaining | Should -Contain "other-20200101.txt"
        $remaining | Should -Contain "OrbitAPI-20261201.txt"
    }

}

Describe "Check 30_rotate_logs" {

    It "Rotates the SystemMonitor log and the configured WriteLog logs" {
        $extra = Join-Path $TestDrive "plugin.log"
        Set-Content -Path $extra -Value "plugin line"
        $settings = New-TestSettings -Extra "logRotation:`n  keep: 2`n  files:`n    - $( $extra )"

        $result = Invoke-SystemMonitor -Schedule Weekly -ChecksPath (New-ChecksPathWith -Schedule Weekly -Check "30_rotate_logs.ps1") -SettingsFile $settings

        $result.Success | Should -BeTrue
        Test-Path (Join-Path $TestDrive "plugin.1.log") | Should -BeTrue
        Test-Path (Join-Path $TestDrive "monitor.1.log") | Should -BeTrue
    }

    It "Deletes only run logs older than 30 days" {
        $runLogs = New-Item -Path (Join-Path $TestDrive "runlogs") -ItemType Directory -Force
        foreach ( $name in "Daily_20260101030000.log", "Weekly_20260102030000.log", "Daily_20260103030000.log", "other.log" ) {
            Set-Content -Path (Join-Path $runLogs $name) -Value "x"
            ( Get-Item (Join-Path $runLogs $name) ).LastWriteTime = [DateTime]::Now.AddDays(-31)
        }
        ( Get-Item (Join-Path $runLogs "Daily_20260103030000.log") ).LastWriteTime = [DateTime]::Now.AddDays(-29)

        ( Invoke-SystemMonitor -Schedule Weekly -ChecksPath (New-ChecksPathWith -Schedule Weekly -Check "30_rotate_logs.ps1") -SettingsFile (New-TestSettings) ).Success | Should -BeTrue

        ( Get-ChildItem $runLogs ).Name | Sort-Object | Should -Be @( "Daily_20260103030000.log", "other.log" )
    }

}

Describe "Check 50_truncate_journeyhistory" {

    BeforeAll {
        $checksPath = New-ChecksPathWith -Schedule Daily -Check "50_truncate_journeyhistory.ps1"
    }

    BeforeEach {
        Mock -ModuleName SystemMonitor Invoke-SqlQuery {}
    }

    It "Truncates JourneyHistory in the configured database" {
        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile (New-TestSettings -Extra "journeyHistory:`n  database: PS_TEST")
        $result.Success | Should -BeTrue
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 1 -ParameterFilter { $Database -eq "PS_TEST" -and $Query -match "TRUNCATE TABLE dbo\.JourneyHistory;" }
    }

    It "Does nothing without the journeyHistory section, as in the example settings" {
        $settings = New-ExampleSettings
        Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile $settings | Out-Null
        Get-Content (Join-Path (Split-Path $settings) "systemmonitor.log") -Raw | Should -Match "No journeyHistory section"
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 0
    }

}

Describe "Check 40_shorten_delivery_messages" {

    BeforeAll {
        $checksPath = New-ChecksPathWith -Schedule Weekly -Check "40_shorten_delivery_messages.ps1"
    }

    BeforeEach {
        Mock -ModuleName SystemMonitor Invoke-SqlQuery {}
    }

    It "Shortens the messages in the configured database" {
        $result = Invoke-SystemMonitor -Schedule Weekly -ChecksPath $checksPath -SettingsFile (New-TestSettings -Extra "deliveryMessages:`n  database: PS_TEST")
        $result.Success | Should -BeTrue
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 1 -ParameterFilter { $Database -eq "PS_TEST" -and $Query -match "SET Messages = LEFT\(Messages, 2000\)" }
    }

    It "Does nothing without the deliveryMessages section, as in the example settings" {
        $settings = New-ExampleSettings
        Invoke-SystemMonitor -Schedule Weekly -ChecksPath $checksPath -SettingsFile $settings | Out-Null
        Get-Content (Join-Path (Split-Path $settings) "systemmonitor.log") -Raw | Should -Match "No deliveryMessages section"
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 0
    }

}

Describe "Check 45_delete_old_staging_deletions" {

    BeforeAll {
        $checksPath = New-ChecksPathWith -Schedule Weekly -Check "45_delete_old_staging_deletions.ps1"
    }

    BeforeEach {
        Mock -ModuleName SystemMonitor Invoke-SqlQuery {}
    }

    It "Deletes in the configured database with keepMonths as parameter, default 6" {
        $result = Invoke-SystemMonitor -Schedule Weekly -ChecksPath $checksPath -SettingsFile (New-TestSettings -Extra "stagingDeletions:`n  database: PS_STAGING")
        $result.Success | Should -BeTrue
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 1 -ParameterFilter { $Database -eq "PS_STAGING" -and $Parameters.keepMonths -eq 6 -and $Query -match "DELETE TOP \(50000\) FROM dbo.Deletions WHERE CheckPointId < @CutoffId" }

        Invoke-SystemMonitor -Schedule Weekly -ChecksPath $checksPath -SettingsFile (New-TestSettings -Extra "stagingDeletions:`n  database: PS_STAGING`n  keepMonths: 3") | Out-Null
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 1 -ParameterFilter { $Parameters.keepMonths -eq 3 }
    }

    It "Does nothing without the stagingDeletions section, as in the example settings" {
        $settings = New-ExampleSettings
        Invoke-SystemMonitor -Schedule Weekly -ChecksPath $checksPath -SettingsFile $settings | Out-Null
        Get-Content (Join-Path (Split-Path $settings) "systemmonitor.log") -Raw | Should -Match "No stagingDeletions section"
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 0
    }

}

Describe "Check 50_reorganize_indexes" {

    BeforeAll {
        $checksPath = New-ChecksPathWith -Schedule Weekly -Check "50_reorganize_indexes.ps1"
    }

    BeforeEach {
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "dm_db_index_physical_stats" -and $Database -eq "DB1" } {
            [PSCustomObject]@{ SchemaName = "dbo"; TableName = "Small"; IndexName = "IX_a"; Fragmentation = 30; TableRows = 10; HasLob = 0 }
            [PSCustomObject]@{ SchemaName = "dbo"; TableName = "Big]Table"; IndexName = "IX_b"; Fragmentation = 8; TableRows = 1000; HasLob = 1 }
        }
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Database -eq "MISSING" } { throw "Cannot open database" }
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -like "ALTER INDEX*" } {}
    }

    It "Reorganizes fragmented indexes with LOB compaction and quoted names, and reports a failing database" {
        $settings = New-TestSettings -Extra "indexMaintenance:`n  minFragmentation: 7`n  databases:`n    - MISSING`n    - DB1"

        $result = Invoke-SystemMonitor -Schedule Weekly -ChecksPath $checksPath -SettingsFile $settings -ErrorAction SilentlyContinue

        $result.Error | Should -Match "MISSING: Cannot open database"
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 1 -Exactly -ParameterFilter { $Query -eq "ALTER INDEX [IX_a] ON [dbo].[Small] REORGANIZE" }
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 1 -Exactly -ParameterFilter { $Query -eq "ALTER INDEX [IX_b] ON [dbo].[Big]]Table] REORGANIZE WITH (LOB_COMPACTION = ON)" }
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 1 -Exactly -ParameterFilter { $Database -eq "DB1" -and $Parameters.minFragmentation -eq 7 }
    }

    It "Starts no index after the time limit" {
        $settings = New-TestSettings -Extra "indexMaintenance:`n  maxMinutes: 0`n  databases:`n    - DB1"
        $result = Invoke-SystemMonitor -Schedule Weekly -ChecksPath $checksPath -SettingsFile $settings
        $result.Success | Should -BeTrue
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 0 -ParameterFilter { $Query -like "ALTER INDEX*" }
    }

}

Describe "Check 60_report_unused_indexes" {

    BeforeAll {
        $checksPath = New-ChecksPathWith -Schedule Weekly -Check "60_report_unused_indexes.ps1"
    }

    BeforeEach {
        $folder = New-Item -Path (Join-Path $TestDrive "csv_$( [guid]::NewGuid() )") -ItemType Directory
        $csv = Join-Path $folder "unused_indexes.csv"
        Mock -ModuleName SystemMonitor Send-GroupNotification {}
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "sqlserver_start_time" } {
            [PSCustomObject]@{ StartTime = [DateTime]::Now.AddDays(-90) }
        }
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "dm_db_index_usage_stats" -and $Database -eq "DB1" } {
            [PSCustomObject]@{ SchemaName = "dbo"; TableName = "Orders"; IndexName = "IX_old"; SizeMB = [decimal]2048.5; Reads = 0; Writes = 99000; LastRead = [DBNull]::Value }
            [PSCustomObject]@{ SchemaName = "dbo"; TableName = "Orders"; IndexName = "IX_rare"; SizeMB = [decimal]150; Reads = 3; Writes = 10; LastRead = [DateTime]::new(2026, 1, 2, 3, 4, 0) }
        }
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Database -eq "MISSING" } { throw "Cannot open database" }
    }

    It "Writes the big unused indexes to the log and csv without notifying" {
        $settings = New-TestSettings -Extra "csvFolder: $( $folder )`nunusedIndexes:`n  minSizeMB: 120`n  unusedDays: 60`n  databases:`n    - DB1"

        $result = Invoke-SystemMonitor -Schedule Weekly -ChecksPath $checksPath -SettingsFile $settings

        $result.Success | Should -BeTrue
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 1 -Exactly -ParameterFilter { $Query -match "dm_db_index_usage_stats" -and $Parameters.minSizeMB -eq 120 -and $Parameters.unusedDays -eq 60 }
        $rows = Import-Csv $csv -Delimiter ";"
        $rows[0].Index | Should -Be "[dbo].[Orders].[IX_old]"
        $rows[0].SizeMB | Should -Be "2048.5"
        $rows[0].LastRead | Should -Be ""
        $rows[1].LastRead | Should -Be "2026-01-02 03:04"
        Get-Content (Join-Path $TestDrive "monitor.log") -Raw | Should -Match "IX_old\]: 2048.5 MB, never read, 99000 writes"
        Should -Invoke -ModuleName SystemMonitor Send-GroupNotification -Times 0
    }

    It "Notifies with notify: true and reports a failing database" {
        $settings = New-TestSettings -Extra "unusedIndexes:`n  notify: true`n  databases:`n    - MISSING`n    - DB1"

        $result = Invoke-SystemMonitor -Schedule Weekly -ChecksPath $checksPath -SettingsFile $settings -ErrorAction SilentlyContinue

        $result.Error | Should -Match "MISSING: Cannot open database"
        Should -Invoke -ModuleName SystemMonitor Send-GroupNotification -Times 1 -Exactly
    }

    It "Notifies the list when notify is on and all databases work" {
        $settings = New-TestSettings -Extra "unusedIndexes:`n  notify: true`n  databases:`n    - DB1"
        $result = Invoke-SystemMonitor -Schedule Weekly -ChecksPath $checksPath -SettingsFile $settings -ErrorAction SilentlyContinue
        $result.Error | Should -Match "2 unused index\(es\) with 2198.5 MB"
        $result.Error | Should -Match "DB1 \[dbo\]\.\[Orders\]\.\[IX_old\] 2048.5 MB"
    }

}

Describe "Check 60_delete_deletioncontrol_duplicates" {

    BeforeAll {
        $checksPath = New-ChecksPathWith -Schedule Daily -Check "60_delete_deletioncontrol_duplicates.ps1"
        $settings = New-TestSettings -Extra "deletionControl:`n  database: PS_TEST"
    }

    It "Logs the duplicates per table and deletes them in the configured database" {
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "SELECT TableName, COUNT_BIG" } {
            [PSCustomObject]@{ TableName = "Customers"; Duplicates = 3 }
        }
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "DELETE FROM cte" } {}

        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile $settings

        $result.Success | Should -BeTrue
        Get-Content (Join-Path $TestDrive "monitor.log") -Raw | Should -Match "Customers: 3 duplicate"
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 1 -Exactly -ParameterFilter { $Database -eq "PS_TEST" -and $Query -match "PARTITION BY TableName, TableId ORDER BY Id ASC" -and $Query -match "DELETE FROM cte WHERE rn > 1" }
    }

    It "Deletes nothing when there are no duplicates" {
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "SELECT TableName, COUNT_BIG" } {}
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "DELETE FROM cte" } {}

        Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile $settings | Out-Null

        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 1 -Exactly -ParameterFilter { $Query -match "SELECT TableName, COUNT_BIG" }
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 0 -ParameterFilter { $Query -match "DELETE FROM cte" }
    }

}

Describe "Check 20_disk_space" {

    It "Reports a low drive once, again after it recovered and got low again" {
        Mock -ModuleName SystemMonitor Send-GroupNotification {}
        Mock -ModuleName SystemMonitor Get-CimInstance {
            [PSCustomObject]@{ DeviceID = "C:"; FreeSpace = $script:freeC; Size = 100GB }
            [PSCustomObject]@{ DeviceID = "D:"; FreeSpace = 50GB; Size = 100GB }
        }
        $folder = Join-Path $TestDrive "disk"
        New-Item -Path $folder -ItemType Directory -Force | Out-Null
        $settings = Join-Path $folder "settings.yaml"
        Set-Content -Path $settings -Encoding UTF8 -Value "notificationGroup: Ops`nlogfile: $( Join-Path $folder "monitor.log" )`ndiskSpace:`n  minFreeGB: 20"
        $checksPath = New-ChecksPathWith -Schedule Frequent -Check "20_disk_space.ps1"
        $run = { Invoke-SystemMonitor -Schedule Frequent -ChecksPath $checksPath -SettingsFile $settings -ErrorAction SilentlyContinue }

        $script:freeC = 10GB
        $result = & $run
        $result.Error | Should -Match "C: only 10 GB free \(limit 20 GB\)"
        $result.Error | Should -Not -Match "D:"
        Should -Invoke -ModuleName SystemMonitor Send-GroupNotification -Times 1 -Exactly

        ( & $run ).Success | Should -BeTrue    # still low, but reminder not due yet

        $script:freeC = 30GB
        ( & $run ).Success | Should -BeTrue

        $script:freeC = 5GB
        ( & $run ).Error | Should -Match "C: only 5 GB free"
        Should -Invoke -ModuleName SystemMonitor Send-GroupNotification -Times 2 -Exactly
    }

}

Describe "Daily csv snapshots" {

    BeforeEach {
        $folder = New-Item -Path (Join-Path $TestDrive "csv_$( [guid]::NewGuid() )") -ItemType Directory
        $settings = New-TestSettings -Extra "csvFolder: $( $folder )"
        $today = [DateTime]::Today.ToString("yyyy-MM-dd")
    }

    It "70_disk_space_daily appends one snapshot per day per drive" {
        Mock -ModuleName SystemMonitor Get-CimInstance {
            [PSCustomObject]@{ DeviceID = "C:"; FreeSpace = 40.44GB; Size = 474.7GB }
            [PSCustomObject]@{ DeviceID = "D:"; FreeSpace = 1.5GB; Size = 10GB }
        }
        $checksPath = New-ChecksPathWith -Schedule Daily -Check "70_disk_space_daily.ps1"

        ( Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile $settings ).Success | Should -BeTrue
        Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile $settings | Out-Null   # same day again

        $lines = Get-Content (Join-Path $folder "disk_space_daily.csv")
        $lines | Should -Be @( '"Date";"Drive";"SizeGB";"FreeGB"', "`"$( $today )`";`"C:`";`"474.7`";`"40.4`"", "`"$( $today )`";`"D:`";`"10`";`"1.5`"" )
    }

    It "80_database_sizes writes database and table sizes of all readable databases and reports the others" {
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "FROM sys.databases" } {
            [PSCustomObject]@{ DatabaseName = "WS_TEST" }
            [PSCustomObject]@{ DatabaseName = "BROKEN" }
        }
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "sys.database_files" -and $Database -eq "WS_TEST" } {
            [PSCustomObject]@{ DataMB = [decimal]1024.5; DataUsedMB = [decimal]900; LogMB = [decimal]256; LogUsedMB = [decimal]12.3 }
        }
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "sys.allocation_units" -and $Database -eq "WS_TEST" } {
            [PSCustomObject]@{ TableName = "dbo.JobQueueResults"; Rows = 5000; ReservedMB = [decimal]800.2; DataMB = [decimal]790.1; IndexMB = [decimal]9.5 }
        }
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Database -eq "BROKEN" } { throw "permission denied" }

        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath (New-ChecksPathWith -Schedule Daily -Check "80_database_sizes.ps1") -SettingsFile $settings -ErrorAction SilentlyContinue

        $result.Error | Should -Match "1 database\(s\) could not be read: BROKEN: permission denied"
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 1 -ParameterFilter { $Query -match "FROM sys.databases" -and $Database -eq "master" }
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 1 -ParameterFilter { $Query -match "sys.allocation_units" -and $Parameters.minSizeMB -eq 10 }
        ( Get-Content (Join-Path $folder "database_sizes_daily.csv") ) | Should -Be @( '"Date";"Database";"DataMB";"DataUsedMB";"LogMB";"LogUsedMB"', "`"$( $today )`";`"WS_TEST`";`"1024.5`";`"900`";`"256`";`"12.3`"" )
        ( Get-Content (Join-Path $folder "table_sizes_daily.csv") ) | Should -Be @( '"Date";"Database";"Table";"Rows";"ReservedMB";"DataMB";"IndexMB"', "`"$( $today )`";`"WS_TEST`";`"dbo.JobQueueResults`";`"5000`";`"800.2`";`"790.1`";`"9.5`"" )
    }

}

Describe "FastStats build checks" {

    BeforeEach {
        $root = New-Item -Path (Join-Path $TestDrive "fs_$( [guid]::NewGuid() )") -ItemType Directory
        $log01 = New-Item -Path (Join-Path $root "DB01\log") -ItemType Directory
        $log02 = New-Item -Path (Join-Path $root "DB02\log") -ItemType Directory
        $monitorLog = Join-Path $root "monitor.log"
        $settings = Join-Path $root "settings.yaml"
        Set-Content -Path $settings -Encoding UTF8 -Value @"
sqlServer: testserver
database: TestDB
notificationGroup: Ops
logfile: $( $monitorLog )
faststatsBuilds:
  - system: DB01
    logFolder: $( $log01 )
  - system: DB02
    logFolder: $( $log02 )
    maxLoadAgeDays: 3
    retentionDays: 10
    keepLastFiles: 1
"@
        $today = [DateTime]::Today
        Mock -ModuleName SystemMonitor Send-GroupNotification {}
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "dbo.SystemInfo" } {
            # Name char(8) and LoadDate char(10) as in FastStats, with trailing blanks
            [PSCustomObject]@{ Name = "DB01    "; LoadDate = [DateTime]::Today.ToString("ddMMyy") + "    " }
            # numeric column: 5 days ago without its leading zero, if it has one
            [PSCustomObject]@{ Name = "DB02    "; LoadDate = [int][DateTime]::Today.AddDays(-5).ToString("ddMMyy") }
        }
    }

    It "25_faststats_builds reports an old load date and new problem lines once, and writes the csv" {
        # Lines as in a real build_log.txt: TIMESTAMP<TAB>SEVERITY (padded)<TAB><TAB>MESSAGE<TAB>memory<TAB>memory
        Set-Content -Path (Join-Path $log01 "build_log.txt") -Value @(
            "09.09.2026 10:04:43`tINFO   `t`tBuild process starting...`t1`t2"
            "09.09.2026 10:04:44`tINFO   `t`tErrors will be treated as Error`t1`t2"
            "09.09.2026 10:06:27`tWARNING`t`tError 'pe1ABCDE' unrecognised or illegal variable in expression`t1`t2"
            "09.09.2026 10:06:27`tWARNING`t`tFailed to create virtual variable Dynamic Sales 1(pe1VWXYZ)`t1`t2"
            "09.09.2026 10:07:00`tINFO   `t`tCleaning done, 0 errors`t1`t2"
            "09.09.2026 10:07:01`tERROR  `t`tError: table Customers could not be loaded`t1`t2"
            "09.09.2026 10:07:02`tINFO   `t`tBuild process failed.  No more actions to run.`t1`t2"
        )
        Set-Content -Path (Join-Path $log01 "DataBuilderLog.txt") -Value "20260909 10:05:26.376`tall fine`t0`t1`t2"
        $checksPath = New-ChecksPathWith -Schedule Daily -Check "25_faststats_builds.ps1"

        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile $settings -ErrorAction SilentlyContinue

        $result.Error | Should -Match "DB02: last load $( $today.AddDays(-5).ToString("yyyy-MM-dd") ) is 5 days ago \(limit 3\)"
        # The default problemPattern: ERROR column and failed builds, not WARNING lines or "Errors will be treated as Error"
        $result.Error | Should -Match "DB01 build_log.txt: .*ERROR\s+Error: table Customers could not be loaded"
        $result.Error | Should -Match "DB01 build_log.txt: .*Build process failed"
        $result.Error | Should -Not -Match "DB01: last load|all fine|DataBuilderLog|treated as Error|pe1ABCDE|virtual variable|0 errors"
        Get-Content $monitorLog -Raw | Should -Match "DB01: last load $( $today.ToString("yyyy-MM-dd") ) \(0 day\(s\) ago\)"
        $csv = Import-Csv (Join-Path $root "faststats_builds_daily.csv") -Delimiter ";"
        $csv.System | Should -Be @( "DB01", "DB02" )
        $csv[0].ProblemLines | Should -Be "2"
        $csv[1].LoadAgeDays | Should -Be "5"

        # Same build log again: only the old load date of DB02 is left
        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile $settings -ErrorAction SilentlyContinue
        $result.Error | Should -Not -Match "Customers"
        $result.Error | Should -Match "DB02: last load"
    }

    It "25_faststats_builds reads only the last build of a growing build_log.txt and the new part after that, and a rewritten DataBuilderLog.txt again" {
        $buildLog = Join-Path $log01 "build_log.txt"
        $dataLog = Join-Path $log01 "DataBuilderLog.txt"
        [System.IO.File]::WriteAllText($buildLog, "01.01.2025 10:00:00`tINFO   `t`tBuild process starting...`r`n01.01.2025 10:00:01`tERROR  `t`told build broken`r`n02.01.2025 10:00:00`tINFO   `t`tBuild process starting...`r`n02.01.2025 10:00:01`tINFO   `t`tBuild success.`r`n")
        [System.IO.File]::WriteAllText($dataLog, "20250102 10:00:00.000`tfirst data build`t0`t1`t2`r`n")
        $checksPath = New-ChecksPathWith -Schedule Daily -Check "25_faststats_builds.ps1"
        $run = { Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile $settings -ErrorAction SilentlyContinue }

        ( & $run ).Error | Should -Not -Match "old build broken"

        # Next build appended to build_log.txt, DataBuilderLog.txt rewritten with a longer file
        [System.IO.File]::AppendAllText($buildLog, "03.01.2025 10:00:00`tINFO   `t`tBuild process starting...`r`n03.01.2025 10:00:01`tERROR  `t`tnew build broken`r`n")
        [System.IO.File]::WriteAllText($dataLog, "20250103 10:00:00.000`tsecond data build`t0`t1`t2`r`n20250103 10:00:01.000`tException: disk full`t0`t1`t2`r`n")
        $result = & $run
        $result.Error | Should -Match "DB01 build_log.txt: .*new build broken"
        $result.Error | Should -Match "DB01 DataBuilderLog.txt: .*Exception: disk full"
        $result.Error | Should -Not -Match "old build broken"

        ( & $run ).Error | Should -Not -Match "broken|disk full"
    }

    It "25_faststats_builds reads a build_log.txt bigger than its 4 MB read buffer in chunks" {
        $buildLog = Join-Path $log01 "build_log.txt"
        $sb = [System.Text.StringBuilder]::new()
        # Old build of ~8 MB with errors, so lines cross the chunk borders
        [void]$sb.Append("01.01.2025 10:00:00`tINFO   `t`tBuild process starting...`r`n")
        for ( $i = 0; $i -lt 100000; $i++ ) {
            If ( $i % 1000 -eq 0 ) { [void]$sb.Append("01.01.2025 10:00:01`tERROR  `t`told build broken $( $i )`r`n") }
            [void]$sb.Append("01.01.2025 10:00:01`tINFO   `t`tfiller line $( $i ) of the old build, long enough`r`n")
        }
        # One line longer than the buffer
        [void]$sb.Append("01.01.2025 10:00:02`tINFO   `t`t").Append("x", 5MB).Append("`r`n")
        # Last build with 15 errors among filler lines, and a line still being written
        [void]$sb.Append("02.01.2025 10:00:00`tINFO   `t`tBuild process starting...`r`n")
        for ( $i = 1; $i -le 15; $i++ ) {
            [void]$sb.Append("02.01.2025 10:00:01`tERROR  `t`tnew build broken $( $i )`r`n02.01.2025 10:00:01`tINFO   `t`tfiller`r`n")
        }
        [void]$sb.Append("02.01.2025 10:00:02`tERROR  `t`thalf writ")
        [System.IO.File]::WriteAllText($buildLog, $sb.ToString())
        $checksPath = New-ChecksPathWith -Schedule Daily -Check "25_faststats_builds.ps1"
        $run = { Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile $settings -ErrorAction SilentlyContinue }

        $result = & $run
        $result.Error | Should -Match "new build broken 1\b"
        $result.Error | Should -Match "new build broken 10\b"
        $result.Error | Should -Not -Match "new build broken 11|old build broken|half writ"
        $result.Error | Should -Match "DB01 build_log.txt: \.\.\. and 5 more"
        Get-Content $monitorLog -Raw | Should -Match "build_log.txt 31 new line\(s\), 15 matching the problem pattern"
        ( Import-Csv (Join-Path $root "faststats_builds_daily.csv") -Delimiter ";" )[0].ProblemLines | Should -Be "15"

        # The half written line is completed: only that one is new
        [System.IO.File]::AppendAllText($buildLog, "ten`r`n")
        $result = & $run
        $result.Error | Should -Match "DB01 build_log.txt: .*half written"
        $result.Error | Should -Not -Match "build broken"
    }

    It "45_rotate_build_logs deletes only old files with a date in their name and keeps the newest keepLastFiles of each kind" {
        function New-OldFile([String]$Folder, [String]$Name, [int]$DaysAgo) {
            Set-Content -Path (Join-Path $Folder $Name) -Value "x"
            ( Get-Item (Join-Path $Folder $Name) ).LastWriteTime = [DateTime]::Today.AddDays(-$DaysAgo)
        }
        # DB01: retention 30 days, default keepLastFiles 3; builds stopped 40 days ago
        40..44 | ForEach-Object { New-OldFile $log01 "fs32svrMsg$( [DateTime]::Today.AddDays(-$_).ToString("yyyyMMdd") )-0000.log" $_ }
        40..43 | ForEach-Object { New-OldFile $log01 "DB01-$( [DateTime]::Today.AddDays(-$_).ToString("yyyyMMdd") ).xml" $_ }
        New-OldFile $log01 "-20261001-034143.log" 40
        New-OldFile $log01 "designer.xml" 400
        New-OldFile $log01 "build_log.txt" 400
        Set-Content -Path (Join-Path $log01 "fs32svrErr20261210-0000.log") -Value "recent"
        # DB02: retention 10 days, keepLastFiles 1
        New-OldFile $log02 "DB02-20261125.log" 15
        New-OldFile $log02 "DB02-20261124.log" 16

        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath (New-ChecksPathWith -Schedule Daily -Check "45_rotate_build_logs.ps1") -SettingsFile $settings

        $result.Success | Should -BeTrue
        $kept = @( Get-ChildItem $log01 ).Name
        $kept.Count | Should -Be 10   # 3 fs32svrMsg, 3 DB01-*.xml, the only -*-*.log, designer.xml, build_log.txt, the recent fs32svrErr
        $kept | Should -Not -Contain "fs32svrMsg$( [DateTime]::Today.AddDays(-44).ToString("yyyyMMdd") )-0000.log"
        $kept | Should -Not -Contain "fs32svrMsg$( [DateTime]::Today.AddDays(-43).ToString("yyyyMMdd") )-0000.log"
        $kept | Should -Contain "fs32svrMsg$( [DateTime]::Today.AddDays(-40).ToString("yyyyMMdd") )-0000.log"
        $kept | Should -Not -Contain "DB01-$( [DateTime]::Today.AddDays(-43).ToString("yyyyMMdd") ).xml"
        $kept | Should -Contain "-20261001-034143.log"
        @( Get-ChildItem $log02 ).Name | Should -Be @( "DB02-20261125.log" )
    }

}

Describe "Check 10_watch_logs" {

    It "Reports only new WARNING/ERROR lines of complete lines, once, and skips its own log" {
        Mock -ModuleName SystemMonitor Send-GroupNotification {}
        $watch = Join-Path $TestDrive "watch"
        New-Item -Path $watch -ItemType Directory -Force | Out-Null
        $log = Join-Path $watch "plugin.log"
        $settings = Join-Path $TestDrive "watch_settings.yaml"
        # The SystemMonitor log lies in the watched folder, its own ERROR lines must not be reported
        Set-Content -Path $settings -Encoding UTF8 -Value "notificationGroup: Ops`nlogfile: $( Join-Path $watch "monitor.log" )`nlogWatch:`n  files:`n    - $( $watch )\*.log"
        $checksPath = New-ChecksPathWith -Schedule Frequent -Check "10_watch_logs.ps1"
        $run = { Invoke-SystemMonitor -Schedule Frequent -ChecksPath $checksPath -SettingsFile $settings -ErrorAction SilentlyContinue }

        [System.IO.File]::WriteAllText($log, "20261211080000`t1`tERROR`told error before watching`r`n")
        ( & $run ).Success | Should -BeTrue

        [System.IO.File]::AppendAllText($log, "20261211090000`t1`tINFO`tall fine`r`n20261211090001`t1`tWARNING`tdisk almost full`r`n20261211090002`t1`tERROR`tupload failed`r`n20261211090003`t1`tERROR`thalf writ")
        $result = & $run
        $result.Success | Should -BeFalse
        $result.Error | Should -Match "2 new WARNING/ERROR line"
        $result.Error | Should -Match "plugin.log: .*disk almost full"
        $result.Error | Should -Match "upload failed"
        $result.Error | Should -Not -Match "old error|all fine|half writ"
        Should -Invoke -ModuleName SystemMonitor Send-GroupNotification -Times 1 -ParameterFilter { $Message -match "upload failed" }

        [System.IO.File]::AppendAllText($log, "ten`r`n")
        ( & $run ).Error | Should -Match "half written"

        ( & $run ).Success | Should -BeTrue

        # Rotated: the new, smaller file is read from the start
        [System.IO.File]::WriteAllText($log, "20261211100000`t1`tWARNING`tafter rotation`r`n")
        ( & $run ).Error | Should -Match "after rotation"
    }

    It "Reads a logfile created after the last run from its start, like the log of a new day" {
        Mock -ModuleName SystemMonitor Send-GroupNotification {}
        $watch = Join-Path $TestDrive "watch_dated"
        New-Item -Path $watch -ItemType Directory -Force | Out-Null
        $settings = Join-Path $TestDrive "watch_dated_settings.yaml"
        Set-Content -Path $settings -Encoding UTF8 -Value "notificationGroup: Ops`nlogfile: $( Join-Path $TestDrive "watch_dated_monitor.log" )`nlogWatch:`n  files:`n    - $( $watch )\plugin_*.log"
        $checksPath = New-ChecksPathWith -Schedule Frequent -Check "10_watch_logs.ps1"
        $run = { Invoke-SystemMonitor -Schedule Frequent -ChecksPath $checksPath -SettingsFile $settings -ErrorAction SilentlyContinue }

        [System.IO.File]::WriteAllText((Join-Path $watch "plugin_20261210.log"), "20261210080000`t1`tERROR`tyesterday, before watching`r`n")
        ( & $run ).Success | Should -BeTrue

        Start-Sleep -Milliseconds 50
        [System.IO.File]::WriteAllText((Join-Path $watch "plugin_20261211.log"), "20261211000100`t1`tERROR`tfirst minute of the new day`r`n")
        $result = & $run
        $result.Error | Should -Match "plugin_20261211.log: .*first minute of the new day"
        $result.Error | Should -Not -Match "yesterday"

        # The log of the day before is deleted: it drops out of the state
        Remove-Item (Join-Path $watch "plugin_20261210.log")
        ( & $run ).Success | Should -BeTrue
        ( Get-Content (Join-Path $TestDrive "logwatch_state.json") -Raw ) | Should -Not -Match "plugin_20261210"
    }

}

Describe "New-SystemMonitorSettings" {

    It "Creates settings.yaml in the current folder and never overwrites it" {
        Push-Location $TestDrive
        try {
            ( New-SystemMonitorSettings ).FullName | Should -Be (Join-Path $TestDrive "settings.yaml")
            Get-Content "settings.yaml" -Raw | Should -Match "database: WS_DB01"
            { New-SystemMonitorSettings -ErrorAction SilentlyContinue } | Should -Throw "*already exists*"
        } finally {
            Pop-Location
        }
    }

}

Describe "Register-SystemMonitorTask" {

    It "Registers a frequent task that repeats every RepeatMinutes" {
        Mock -ModuleName SystemMonitor Register-ScheduledTask {}
        Register-SystemMonitorTask -Schedule Frequent -RepeatMinutes 5 -SettingsFile (New-TestSettings)
        Should -Invoke -ModuleName SystemMonitor Register-ScheduledTask -Times 1 -ParameterFilter {
            $TaskName -eq "SystemMonitor Frequent" -and $Trigger.Repetition.Interval -eq "PT5M" -and [String]::IsNullOrEmpty($Trigger.Repetition.Duration)
        }
    }


    It "Registers the task under TaskName when given" {
        Mock -ModuleName SystemMonitor Register-ScheduledTask {}
        Register-SystemMonitorTask -Schedule Daily -SettingsFile (New-TestSettings) -TaskName "SystemMonitor Daily Admin"
        Should -Invoke -ModuleName SystemMonitor Register-ScheduledTask -Times 1 -ParameterFilter { $TaskName -eq "SystemMonitor Daily Admin" }
    }

    It "Creates missing settings from the example and registers a weekly task with them" {
        Mock -ModuleName SystemMonitor Register-ScheduledTask {}
        $settings = Join-Path $TestDrive "new/settings.yaml"

        Register-SystemMonitorTask -Schedule Weekly -At "04:30" -DayOfWeek Monday -SettingsFile $settings -WarningAction SilentlyContinue

        Get-Content $settings -Raw | Should -Match "database: WS_DB01"
        Should -Invoke -ModuleName SystemMonitor Register-ScheduledTask -Times 1 -ParameterFilter {
            $TaskName -eq "SystemMonitor Weekly" -and
            $Action.Arguments -match "Invoke-SystemMonitor -Schedule Weekly -SettingsFile '.*settings\.yaml'" -and
            $Action.Arguments -notmatch "-ChecksPath" -and
            $Trigger.DaysOfWeek -eq 2 -and   # bitmask, Monday = 2
            $Principal.LogonType -eq "S4U"
        }
    }

}
