BeforeAll {

    # Resolve WriteLog, PSNotify and their dependencies from this repository instead of installed versions
    $repoRoot = Resolve-Path "$PSScriptRoot/../.."
    $moduleFolders = "WriteLog", "PSNotify", "EncryptCredential", "ExtendFunction", "ImportDependency" | ForEach-Object { Join-Path $repoRoot $_ }
    $env:PSModulePath = ( @( $moduleFolders ) + $env:PSModulePath ) -join [System.IO.Path]::PathSeparator
    $env:PSNOTIFY_HOME = Join-Path $TestDrive "psnotify"

    Import-Module "$PSScriptRoot/../SystemMonitor" -Force
    $shippedChecks = "$PSScriptRoot/../SystemMonitor/Checks"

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

    It "Stops when no check matches" {
        { Invoke-SystemMonitor -Check "nope" -ChecksPath $checks -SettingsFile (New-TestSettings) } | Should -Throw "No check matches*"
    }

    It "Stops when the settings file is missing" {
        { Invoke-SystemMonitor -Schedule Daily -SettingsFile (Join-Path $TestDrive "nope.yaml") } | Should -Throw "*settings.example.yaml*"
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
        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile (New-TestSettings) -ErrorAction SilentlyContinue
        $result.Error | Should -Match "CN=orbit.example expires .* \(\d+ days left\)"
    }

    It "Passes when the certificate is valid long enough" {
        Mock -ModuleName SystemMonitor Get-Item -ParameterFilter { $Path -like "Cert:*" } {
            [PSCustomObject]@{ Subject = "CN=orbit.example"; NotAfter = [DateTime]::Now.AddDays(200) }
        }
        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile (New-TestSettings)
        $result.Success | Should -BeTrue
    }

    It "Fails when the bound certificate is missing from the store" {
        Mock -ModuleName SystemMonitor Get-Item -ParameterFilter { $Path -like "Cert:*" } {}
        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile (New-TestSettings) -ErrorAction SilentlyContinue
        $result.Error | Should -Match "AB01 not found"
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
        $settings = Join-Path $TestDrive "example.yaml"
        Copy-Item "$PSScriptRoot/../SystemMonitor/settings.example.yaml" $settings
        Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile $settings | Out-Null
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
        $settings = Join-Path $TestDrive "example_weekly.yaml"
        Copy-Item "$PSScriptRoot/../SystemMonitor/settings.example.yaml" $settings
        Invoke-SystemMonitor -Schedule Weekly -ChecksPath $checksPath -SettingsFile $settings | Out-Null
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
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "dm_db_partition_stats" -and $Database -eq "WS_TEST" } {
            [PSCustomObject]@{ TableName = "dbo.JobQueueResults"; Rows = 5000; ReservedMB = [decimal]800.2; DataMB = [decimal]790.1; IndexMB = [decimal]9.5 }
        }
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Database -eq "BROKEN" } { throw "permission denied" }

        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath (New-ChecksPathWith -Schedule Daily -Check "80_database_sizes.ps1") -SettingsFile $settings -ErrorAction SilentlyContinue

        $result.Error | Should -Match "1 database\(s\) could not be read: BROKEN: permission denied"
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 1 -ParameterFilter { $Query -match "FROM sys.databases" -and $Database -eq "master" }
        Should -Invoke -ModuleName SystemMonitor Invoke-SqlQuery -Times 1 -ParameterFilter { $Query -match "dm_db_partition_stats" -and $Parameters.minSizeMB -eq 10 }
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
"@
        $today = [DateTime]::Today
        Mock -ModuleName SystemMonitor Send-GroupNotification {}
        Mock -ModuleName SystemMonitor Invoke-SqlQuery -ParameterFilter { $Query -match "dbo.SystemInfo" } {
            [PSCustomObject]@{ Name = "DB01"; LoadDate = [DateTime]::Today.ToString("ddMMyy") }
            # numeric column: 5 days ago without its leading zero, if it has one
            [PSCustomObject]@{ Name = "DB02"; LoadDate = [int][DateTime]::Today.AddDays(-5).ToString("ddMMyy") }
        }
    }

    It "25_faststats_builds reports an old load date and new problem lines once, and writes the csv" {
        Set-Content -Path (Join-Path $log01 "build_log.txt") -Value "Build started", "Error: table Customers could not be loaded", "0 rows"
        Set-Content -Path (Join-Path $log01 "DataBuilderLog.txt") -Value "all fine"
        $checksPath = New-ChecksPathWith -Schedule Daily -Check "25_faststats_builds.ps1"

        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile $settings -ErrorAction SilentlyContinue

        $result.Error | Should -Match "DB02: last load $( $today.AddDays(-5).ToString("yyyy-MM-dd") ) is 5 days ago \(limit 3\)"
        $result.Error | Should -Match "DB01 build_log.txt: Error: table Customers could not be loaded"
        $result.Error | Should -Not -Match "DB01: last load|all fine|DataBuilderLog"
        Get-Content $monitorLog -Raw | Should -Match "DB01: last load $( $today.ToString("yyyy-MM-dd") ) \(0 day\(s\) ago\)"
        $csv = Import-Csv (Join-Path $root "faststats_builds_daily.csv") -Delimiter ";"
        $csv.System | Should -Be @( "DB01", "DB02" )
        $csv[0].ProblemLines | Should -Be "1"
        $csv[1].LoadAgeDays | Should -Be "5"

        # Same build log again: only the old load date of DB02 is left
        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath $checksPath -SettingsFile $settings -ErrorAction SilentlyContinue
        $result.Error | Should -Not -Match "Customers"
        $result.Error | Should -Match "DB02: last load"
    }

    It "45_rotate_build_logs deletes only old files with a date in their name" {
        $old = [DateTime]::Today.AddDays(-40)
        "fs32svrMsg20261001-0000.log", "-20261001-034143.log", "DB01-20261001.xml", "designer.xml", "build_log.txt" | ForEach-Object {
            Set-Content -Path (Join-Path $log01 $_) -Value "x"
            ( Get-Item (Join-Path $log01 $_) ).LastWriteTime = $old
        }
        Set-Content -Path (Join-Path $log01 "fs32svrErr20261210-0000.log") -Value "recent"
        Set-Content -Path (Join-Path $log02 "DB02-20261125.log") -Value "x"
        ( Get-Item (Join-Path $log02 "DB02-20261125.log") ).LastWriteTime = [DateTime]::Today.AddDays(-15)   # older than the 10 days of DB02

        $result = Invoke-SystemMonitor -Schedule Daily -ChecksPath (New-ChecksPathWith -Schedule Daily -Check "45_rotate_build_logs.ps1") -SettingsFile $settings

        $result.Success | Should -BeTrue
        @( Get-ChildItem $log01 ).Name | Sort-Object | Should -Be @( "build_log.txt", "designer.xml", "fs32svrErr20261210-0000.log" )
        @( Get-ChildItem $log02 ).Count | Should -Be 0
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

}

Describe "Register-SystemMonitorTask" {

    It "Registers a frequent task that repeats every RepeatMinutes" {
        Mock -ModuleName SystemMonitor Register-ScheduledTask {}
        Register-SystemMonitorTask -Schedule Frequent -RepeatMinutes 5 -SettingsFile (New-TestSettings)
        Should -Invoke -ModuleName SystemMonitor Register-ScheduledTask -Times 1 -ParameterFilter {
            $TaskName -eq "SystemMonitor Frequent" -and $Trigger.Repetition.Interval -eq "PT5M" -and [String]::IsNullOrEmpty($Trigger.Repetition.Duration)
        }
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
