BeforeAll {
    Import-Module "$PSScriptRoot/../WriteLog" -Force
}

Describe "Set-Logfile / Get-Logfile" {

    BeforeEach {
        $script:testLogfile = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "$([guid]::NewGuid()).log"
    }

    AfterEach {
        if (Test-Path $script:testLogfile) {
            Remove-Item $script:testLogfile -Force
        }
    }

    It "Sets a valid logfile path and Get-Logfile returns it" {
        Set-Logfile -Path $script:testLogfile
        Get-Logfile | Should -Be $script:testLogfile
    }

    It "Sets logfileOverride to true by default" {
        Set-Logfile -Path $script:testLogfile
        Get-LogfileOverride | Should -BeTrue
    }

    It "Sets logfileOverride to false when -DisableOverride is used" {
        Set-Logfile -Path $script:testLogfile -DisableOverride
        Get-LogfileOverride | Should -BeFalse
    }

    It "Get-Logfile returns a non-null value after module import" {
        # Module initialises logfile to a temp path on import
        Get-Logfile | Should -Not -BeNullOrEmpty
    }

    It "Get-Logfile returns a string" {
        Set-Logfile -Path $script:testLogfile
        Get-Logfile | Should -BeOfType [String]
    }

}

Describe "Get-LogfileOverride" {

    BeforeEach {
        $script:testLogfile = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "$([guid]::NewGuid()).log"
    }

    AfterEach {
        if (Test-Path $script:testLogfile) {
            Remove-Item $script:testLogfile -Force
        }
    }

    It "Returns false before any override has been set" {
        # Re-import to reset state
        Import-Module "$PSScriptRoot/../WriteLog" -Force
        Get-LogfileOverride | Should -BeFalse
    }

    It "Returns true after Set-Logfile is called without -DisableOverride" {
        Set-Logfile -Path $script:testLogfile
        Get-LogfileOverride | Should -BeTrue
    }

    It "Returns false after Set-Logfile is called with -DisableOverride" {
        Set-Logfile -Path $script:testLogfile -DisableOverride
        Get-LogfileOverride | Should -BeFalse
    }

}

Describe "Set-ProcessId / Get-ProcessId" {

    It "Sets the process ID and Get-ProcessId returns it" {
        $id = "test-process-id-123"
        Set-ProcessId -Id $id
        Get-ProcessId | Should -Be $id
    }

    It "Sets processIdOverride to true after Set-ProcessId" {
        Set-ProcessId -Id "any-id"
        Get-ProcessIdOverride | Should -BeTrue
    }

    It "Get-ProcessId returns a non-null value after module import" {
        Import-Module "$PSScriptRoot/../WriteLog" -Force
        Get-ProcessId | Should -Not -BeNullOrEmpty
    }

    It "Default process ID is a valid GUID" {
        Import-Module "$PSScriptRoot/../WriteLog" -Force
        $id = Get-ProcessId
        $parsed = [System.Guid]::Empty
        [System.Guid]::TryParse($id, [ref]$parsed) | Should -BeTrue
    }

}

Describe "Get-ProcessIdOverride" {

    It "Returns false before any override has been set" {
        Import-Module "$PSScriptRoot/../WriteLog" -Force
        Get-ProcessIdOverride | Should -BeFalse
    }

    It "Returns true after Set-ProcessId is called" {
        Set-ProcessId -Id "override-id"
        Get-ProcessIdOverride | Should -BeTrue
    }

}

Describe "Set-TimestampFormat / Get-TimestampFormat" {

    AfterEach {
        # Restore default
        Set-TimestampFormat -Format "yyyyMMddHHmmss"
    }

    It "Returns the default format after import" {
        Import-Module "$PSScriptRoot/../WriteLog" -Force
        Get-TimestampFormat | Should -Be "yyyyMMddHHmmss"
    }

    It "Sets a custom timestamp format and returns it" {
        Set-TimestampFormat -Format "yyyy-MM-dd HH:mm:ss"
        Get-TimestampFormat | Should -Be "yyyy-MM-dd HH:mm:ss"
    }

    It "Returns the format string from Set-TimestampFormat" {
        $result = Set-TimestampFormat -Format "dd/MM/yyyy"
        $result | Should -Be "dd/MM/yyyy"
    }

    It "Accepts ISO 8601 format" {
        { Set-TimestampFormat -Format "yyyy-MM-ddTHH:mm:ssZ" } | Should -Not -Throw
        Get-TimestampFormat | Should -Be "yyyy-MM-ddTHH:mm:ssZ"
    }

}

Describe "Set-LogFormat / Get-LogFormat" {

    AfterEach {
        Set-LogFormat -Format "TIMESTAMP`tPROCESSID`tSEVERITY`tMESSAGE"
    }

    It "Returns the default format after import" {
        Import-Module "$PSScriptRoot/../WriteLog" -Force
        Get-LogFormat | Should -Be "TIMESTAMP`tPROCESSID`tSEVERITY`tMESSAGE"
    }

    It "Sets a custom log format and returns it via Get-LogFormat" {
        Set-LogFormat -Format "TIMESTAMP MESSAGE"
        Get-LogFormat | Should -Be "TIMESTAMP MESSAGE"
    }

    It "Accepts a format with all supported tokens" {
        $fmt = "TIMESTAMP`tPROCESSID`tSEVERITY`tMESSAGE`tUSER`tMACHINE"
        Set-LogFormat -Format $fmt
        Get-LogFormat | Should -Be $fmt
    }

}

Describe "Write-Log" {

    BeforeEach {
        Import-Module "$PSScriptRoot/../WriteLog" -Force
        $script:testLogfile = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "$([guid]::NewGuid()).log"
        Set-Logfile -Path $script:testLogfile
    }

    AfterEach {
        if (Test-Path $script:testLogfile) {
            Remove-Item $script:testLogfile -Force
        }
    }

    It "Creates the logfile when a message is written" {
        Write-Log -Message "Hello World"
        Test-Path $script:testLogfile | Should -BeTrue
    }

    It "Writes the message content to the logfile" {
        Write-Log -Message "Hello World"
        $content = Get-Content -Path $script:testLogfile -Raw
        $content | Should -Match "Hello World"
    }

    It "Writes the severity INFO to the logfile" {
        Write-Log -Message "Info message" -Severity INFO
        $content = Get-Content -Path $script:testLogfile -Raw
        $content | Should -Match "INFO"
    }

    It "Writes the severity WARNING to the logfile" {
        Write-Log -Message "Warning message" -Severity WARNING -WriteToHostToo $false
        $content = Get-Content -Path $script:testLogfile -Raw
        $content | Should -Match "WARNING"
    }

    It "Writes the severity ERROR to the logfile" {
        Write-Log -Message "Error message" -Severity ERROR -WriteToHostToo $false -ErrorAction SilentlyContinue
        $content = Get-Content -Path $script:testLogfile -Raw
        $content | Should -Match "ERROR"
    }

    It "Writes the severity VERBOSE to the logfile" {
        Write-Log -Message "Verbose message" -Severity VERBOSE
        $content = Get-Content -Path $script:testLogfile -Raw
        $content | Should -Match "VERBOSE"
    }

    It "Supports pipeline input" {
        "Pipeline message" | Write-Log
        $content = Get-Content -Path $script:testLogfile -Raw
        $content | Should -Match "Pipeline message"
    }

    It "Writes multiple pipeline messages" {
        "First", "Second", "Third" | Write-Log
        $lines = Get-Content -Path $script:testLogfile
        $lines.Count | Should -Be 3
    }

    It "Includes the process ID in the log entry" {
        $newProcessId = "my-test-pid"
        Set-ProcessId -Id $newProcessId
        Write-Log -Message "Check PID"
        $content = Get-Content -Path $script:testLogfile -Raw
        $content | Should -Match $newProcessId
    }

    It "Includes the timestamp in the log entry" {
        Write-Log -Message "Timestamp check"
        $content = Get-Content -Path $script:testLogfile -Raw
        # Default format is yyyyMMddHHmmss — 14 digits
        $content | Should -Match "\d{14}"
    }

    It "Appends multiple log entries to the same file" {
        Write-Log -Message "Line one"
        Write-Log -Message "Line two"
        $lines = Get-Content -Path $script:testLogfile
        $lines.Count | Should -Be 2
    }

    It "Writes to an additional logfile when one is configured" {
        $addLog = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "$([guid]::NewGuid()).log"
        try {
            Add-AdditionalLogfile -Path $addLog
            Write-Log -Message "Additional log test"
            $content = Get-Content -Path $addLog -Raw
            $content | Should -Match "Additional log test"
        } finally {
            if (Test-Path $addLog) { Remove-Item $addLog -Force }
        }
    }

    It "Fails fast instead of retrying when the folder does not exist" {
        Set-Logfile -Path (Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "$([guid]::NewGuid())/x.log")
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        { Write-Log -Message "x" -WriteToHostToo $false -WarningAction SilentlyContinue } | Should -Throw
        $sw.Elapsed.TotalSeconds | Should -BeLessThan 1
    }

    It "Writes PROCRAM and PROCCPU when the format asks for them" {
        Set-LogFormat -Format "PROCRAM`tPROCCPU`tMESSAGE"
        try {
            Write-Log -Message "stats" -WriteToHostToo $false
            Get-Content -Path $script:testLogfile | Should -Match "^[\d.,]+`t[\d.,]+`tstats$"
        } finally {
            Set-LogFormat -Format "TIMESTAMP`tPROCESSID`tSEVERITY`tMESSAGE"
        }
    }

    It "UtcTimestamp switch uses a UTC timestamp" {
        # Capture the local time and UTC time around the write
        $before = [datetime]::UtcNow.AddSeconds(-2)
        Write-Log -Message "UTC test" -UtcTimestamp
        $after = [datetime]::UtcNow.AddSeconds(2)
        $line = Get-Content -Path $script:testLogfile | Select-Object -First 1
        $timestampStr = ($line -split "`t")[0]
        $ts = [datetime]::ParseExact($timestampStr, "yyyyMMddHHmmss", $null)
        $ts | Should -BeGreaterOrEqual $before
        $ts | Should -BeLessOrEqual $after
    }

}

Describe "Add-AdditionalLogfile / Remove-AdditionalLogfile / Get-AdditionalLog" {

    BeforeEach {
        Import-Module "$PSScriptRoot/../WriteLog" -Force
        $script:addLog1 = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "$([guid]::NewGuid()).log"
        $script:addLog2 = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "$([guid]::NewGuid()).log"
    }

    AfterEach {
        foreach ($f in @($script:addLog1, $script:addLog2)) {
            if ($f -and (Test-Path $f)) { Remove-Item $f -Force }
        }
    }

    It "Returns an empty list before any additional logs are added" {
        Get-AdditionalLog | Should -BeNullOrEmpty
    }

    It "Adds an additional logfile and Get-AdditionalLog returns it" {
        Add-AdditionalLogfile -Path $script:addLog1
        $logs = Get-AdditionalLog
        $logs.Count | Should -Be 1
        $logs[0].Options.Path | Should -Be $script:addLog1
    }

    It "Auto-generates a name when none is provided" {
        Add-AdditionalLogfile -Path $script:addLog1
        $logs = Get-AdditionalLog
        $logs[0].Name | Should -Match "^Textfile_"
    }

    It "Uses the provided name when specified" {
        Add-AdditionalLogfile -Path $script:addLog1 -Name "MyCustomLog"
        $logs = Get-AdditionalLog
        $logs[0].Name | Should -Be "MyCustomLog"
    }

    It "Sets the type to 'textfile'" {
        Add-AdditionalLogfile -Path $script:addLog1
        $logs = Get-AdditionalLog
        $logs[0].Type | Should -Be "textfile"
    }

    It "Can add multiple additional logfiles" {
        Add-AdditionalLogfile -Path $script:addLog1 -Name "Log1"
        Add-AdditionalLogfile -Path $script:addLog2 -Name "Log2"
        $logs = Get-AdditionalLog
        $logs.Count | Should -Be 2
    }

    It "Removes an additional logfile by name" {
        Add-AdditionalLogfile -Path $script:addLog1 -Name "ToRemove"
        Remove-AdditionalLogfile -Name "ToRemove"
        $logs = Get-AdditionalLog
        $logs | Where-Object { $_.Name -eq "ToRemove" } | Should -BeNullOrEmpty
    }

    It "Removes an additional logfile by path" {
        Add-AdditionalLogfile -Path $script:addLog1 -Name "ByPath"
        Remove-AdditionalLogfile -Path $script:addLog1
        $logs = Get-AdditionalLog
        $logs | Where-Object { $_.Options.Path -eq $script:addLog1 } | Should -BeNullOrEmpty
    }

    It "Writes an error when removing a non-existent log by name" {
        { Remove-AdditionalLogfile -Name "DoesNotExist" -ErrorAction Stop } | Should -Throw
    }

    It "Auto-increments textfile names correctly" {
        Add-AdditionalLogfile -Path $script:addLog1
        Add-AdditionalLogfile -Path $script:addLog2
        $logs = Get-AdditionalLog
        $logs[0].Name | Should -Be "Textfile_1"
        $logs[1].Name | Should -Be "Textfile_2"
    }

    It "Does not reuse a taken name after a removal" {
        Add-AdditionalLogfile -Path $script:addLog1
        Add-AdditionalLogfile -Path $script:addLog2
        Remove-AdditionalLogfile -Name "Textfile_1"
        Add-AdditionalLogfile -Path $script:addLog1
        $names = @( (Get-AdditionalLog).Name )
        $names.Count | Should -Be 2
        @( $names | Select-Object -Unique ).Count | Should -Be 2
    }

    It "Rejects an invalid path" {
        # NUL is invalid in paths on every OS (a pipe is legal on Linux)
        { Add-AdditionalLogfile -Path "bad`0name.log" -ErrorAction SilentlyContinue } | Should -Throw
        Get-AdditionalLog | Should -BeNullOrEmpty
    }

}

Describe "Add-AdditionalDatabase" {

    BeforeEach {
        Import-Module "$PSScriptRoot/../WriteLog" -Force
        $script:testLogfile = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "$([guid]::NewGuid()).log"
        Set-Logfile -Path $script:testLogfile
    }

    AfterEach {
        if (Test-Path $script:testLogfile) {
            Remove-Item $script:testLogfile -Force
        }
    }

    It "Adds a database log target and Get-AdditionalLog returns it" {
        Add-AdditionalDatabase -Name "MyDb" -Writer { param($LogEntry) }
        $logs = Get-AdditionalLog
        $logs.Count | Should -Be 1
        $logs[0].Type | Should -Be "database"
        $logs[0].Name | Should -Be "MyDb"
    }

    It "Auto-generates a name when none is provided" {
        Add-AdditionalDatabase -Writer { param($LogEntry) }
        $logs = Get-AdditionalLog
        $logs[0].Name | Should -Match "^Database_"
    }

    It "Auto-increments database names correctly" {
        Add-AdditionalDatabase -Writer { param($LogEntry) }
        Add-AdditionalDatabase -Writer { param($LogEntry) }
        $logs = Get-AdditionalLog
        $logs[0].Name | Should -Be "Database_1"
        $logs[1].Name | Should -Be "Database_2"
    }

    It "Invokes the Writer scriptblock with the log entry when Write-Log is called" {
        # Writer scriptblocks run dynamically scoped inside Write-Log, not lexically closed over
        # this test's local scope, so hand data back via a Global variable rather than a closure.
        $Global:writeLogDbCapture = $null
        try {
            Add-AdditionalDatabase -Name "Capture" -Writer {
                param($LogEntry)
                $Global:writeLogDbCapture = $LogEntry.MESSAGE
            }
            Write-Log -Message "Database writer test" -WriteToHostToo $false
            $Global:writeLogDbCapture | Should -Be "Database writer test"
        } finally {
            Remove-Variable -Name writeLogDbCapture -Scope Global -ErrorAction SilentlyContinue
        }
    }

    It "Logs a warning and does not throw when the Writer scriptblock fails" {
        Add-AdditionalDatabase -Name "Failing" -Writer { param($LogEntry) throw "boom" }
        { Write-Log -Message "Should not throw" -WriteToHostToo $false -WarningAction SilentlyContinue } | Should -Not -Throw
    }

    It "Removes a database log target by name" {
        Add-AdditionalDatabase -Name "ToRemove" -Writer { param($LogEntry) }
        Remove-AdditionalLogfile -Name "ToRemove"
        $logs = Get-AdditionalLog
        $logs | Where-Object { $_.Name -eq "ToRemove" } | Should -BeNullOrEmpty
    }

}

Describe "Resize-Logfile" {

    BeforeEach {
        Import-Module "$PSScriptRoot/../WriteLog" -Force
        $script:testLogfile = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "$([guid]::NewGuid()).log"
        write-verbose $script:testLogfile -verbose
        Set-Logfile -Path $script:testLogfile
    }

    AfterEach {
        if (Test-Path $script:testLogfile) {
            Remove-Item $script:testLogfile -Force
        }
    }

    It "Keeps only the specified number of rows" {
        1..10 | ForEach-Object { Write-Log -Message "Line $_" }
        Resize-Logfile -RowsToKeep 5
        $lines = Get-Content -Path $script:testLogfile
        $lines.Count | Should -Be 5
    }

    It "Keeps all rows when RowsToKeep exceeds the total line count" {
        1..3 | ForEach-Object { Write-Log -Message "Line $_" }
        Resize-Logfile -RowsToKeep 100
        $lines = Get-Content -Path $script:testLogfile
        $lines.Count | Should -Be 3
    }

    It "Retains the most recent lines" {
        1..5 | ForEach-Object { Write-Log -Message "Line $_" }
        Resize-Logfile -RowsToKeep 2
        $lines = Get-Content -Path $script:testLogfile
        $lines[-1] | Should -Match "Line 5"
    }

    It "Logfile still exists after resize" {
        1..5 | ForEach-Object { Write-Log -Message "Entry $_" }
        Resize-Logfile -RowsToKeep 3
        Test-Path $script:testLogfile | Should -BeTrue
    }

    It "-All skips additional logfiles that were not written yet" {
        Write-Log -Message "Main only" -WriteToHostToo $false
        $missing = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "$([guid]::NewGuid()).log"
        Add-AdditionalLogfile -Path $missing   # registered after the write, so the file does not exist
        { Resize-Logfile -RowsToKeep 5 -All -ErrorAction Stop } | Should -Not -Throw
        Test-Path $missing | Should -BeFalse
    }

}

Describe "Invoke-LogfileRotation" {

    BeforeEach {
        Import-Module "$PSScriptRoot/../WriteLog" -Force
        $script:folder = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ([guid]::NewGuid().ToString())
        New-Item -Path $script:folder -ItemType Directory | Out-Null
        $script:testLogfile = Join-Path $script:folder "app.log"
        Set-Logfile -Path $script:testLogfile
    }

    AfterEach {
        Remove-Item -Path $script:folder -Recurse -Force
    }

    It "Shifts the copies, drops the oldest and leaves other files alone" {
        Set-Content -Path (Join-Path $script:folder "app.1.log") -Value "previous"
        Set-Content -Path (Join-Path $script:folder "app.2.log") -Value "oldest"
        Set-Content -Path (Join-Path $script:folder "app.2026.log") -Value "not a rotated copy"
        Write-Log -Message "current" -WriteToHostToo $false

        Invoke-LogfileRotation -Keep 2

        Test-Path $script:testLogfile | Should -BeFalse
        Get-Content (Join-Path $script:folder "app.1.log") -Raw | Should -Match "current"
        Get-Content (Join-Path $script:folder "app.2.log") -Raw | Should -Match "previous"
        Test-Path (Join-Path $script:folder "app.3.log") | Should -BeFalse
        Test-Path (Join-Path $script:folder "app.2026.log") | Should -BeTrue
    }

    It "Starts a new file with the next Write-Log" {
        Write-Log -Message "before" -WriteToHostToo $false
        Invoke-LogfileRotation
        Write-Log -Message "after" -WriteToHostToo $false
        Get-Content $script:testLogfile -Raw | Should -Not -Match "before"
    }

    It "Rotates several paths from the pipeline and skips missing or empty files" {
        $other = Join-Path $script:folder "other.txt"
        $empty = Join-Path $script:folder "empty.log"
        Set-Content -Path $other -Value "x"
        New-Item -Path $empty -ItemType File | Out-Null

        { $other, $empty, (Join-Path $script:folder "missing.log") | Invoke-LogfileRotation -ErrorAction Stop } | Should -Not -Throw

        Test-Path (Join-Path $script:folder "other.1.txt") | Should -BeTrue
        Test-Path (Join-Path $script:folder "empty.1.log") | Should -BeFalse
    }

    It "Reports no errors to -ErrorVariable for a normal rotation" {
        Write-Log -Message "first" -WriteToHostToo $false
        Invoke-LogfileRotation -ErrorVariable rotationErrors
        $rotationErrors.Count | Should -Be 0
    }

    It "-All rotates the main and additional textfile logs" {
        $additional = Join-Path $script:folder "extra.log"
        Add-AdditionalLogfile -Path $additional
        Write-Log -Message "both" -WriteToHostToo $false

        Invoke-LogfileRotation -All

        Test-Path (Join-Path $script:folder "app.1.log") | Should -BeTrue
        Test-Path (Join-Path $script:folder "extra.1.log") | Should -BeTrue
    }

}
