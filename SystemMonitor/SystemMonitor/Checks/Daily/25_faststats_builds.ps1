# Checks every FastStats system in faststatsBuilds:
# - logs the last load date from dbo.SystemInfo (LoadDate, in database) and fails when it is older than maxLoadAgeDays (default 1)
# - fails with the lines matching problemPattern in problemFiles (default build_log.txt, DataBuilderLog.txt) of the
#   log folder, but only in the lines written since the last scan (buildlogs_state.json next to the SystemMonitor log),
#   so the same build is not reported every day
# - appends System;LoadDate;LoadAgeDays;LastLogWrite;ProblemLines to faststats_builds_daily.csv in the csv folder
# Run the Daily task after the nightly build has finished, otherwise it checks the build of the day before

If ( $null -eq $Settings.faststatsBuilds ) {
    "No faststatsBuilds section in the settings, skipped"
    return
}

$invariant = [System.Globalization.CultureInfo]::InvariantCulture
$today = [DateTime]::Today

$systemInfo = @( Invoke-SqlQuery -Query "SELECT Name, LoadDate FROM dbo.SystemInfo" -SqlServer $Settings.sqlServer -Database $Settings.database )

# Per file the scanned length and its first line: build_log.txt grows with every build (years of builds in one file),
# so only the part after the last scan is read; DataBuilderLog.txt is rewritten per build, a new first line or a
# shorter file means it is read from the start again
$stateFile = Join-Path -Path ( Split-Path -Path ([System.IO.Path]::GetFullPath(( Get-Logfile ))) -Parent ) -ChildPath "buildlogs_state.json"
$scanned = @{}
If ( Test-Path -Path $stateFile ) {
    ( Get-Content -Path $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json ).PSObject.Properties | Where-Object { $null -ne $_.Value.Offset } | ForEach-Object {
        $scanned[$_.Name] = @{ Offset = [long]$_.Value.Offset; Head = [String]$_.Value.Head }
    }
}

$startRegex = [regex]'\tBuild process starting\.\.\.'
$problems = [System.Collections.Generic.List[String]]::new()
$snapshot = [System.Collections.Generic.List[PSCustomObject]]::new()

foreach ( $build in @( $Settings.faststatsBuilds ) ) {

    $system = $build.system
    $logFolder = If ( $build.logFolder ) { $build.logFolder } else { "C:\FastStats\Build\$( $system )\log" }
    $maxLoadAgeDays = If ( $null -ne $build.maxLoadAgeDays ) { [int]$build.maxLoadAgeDays } else { 1 }
    $loadDateFormat = If ( $build.loadDateFormat ) { $build.loadDateFormat } else { "ddMMyy" }
    # Default: the ERROR/FATAL severity column of build_log.txt, failed/cancelled builds (sometimes only logged as INFO)
    # and exceptions. Not WARNING lines like "Error parsing expression" or "Failed to create virtual variable", which
    # successful builds have too, nor "INFO Errors will be treated as Error"
    $problemPattern = If ( $build.problemPattern ) { $build.problemPattern } else { '(?i)\t(error|fatal)\s*\t|\bbuild (process )?(failed|cancelled)\b|\bexception\b' }
    $problemRegex = [regex]::new($problemPattern)
    $problemFiles = If ( $build.problemFiles ) { @( $build.problemFiles ) } else { @( "build_log.txt", "DataBuilderLog.txt" ) }
    $problemCount = 0

    # Last load date
    $loadDate = $null
    # Name is char(8) in dbo.SystemInfo, so shorter names come with trailing blanks
    $info = $systemInfo | Where-Object { "$( $_.Name )".Trim() -eq $system } | Select-Object -First 1
    If ( $null -eq $info ) {
        $problems.Add("$( $system ): not found in dbo.SystemInfo")
    } elseif ( $info.LoadDate -is [DateTime] ) {
        $loadDate = $info.LoadDate.Date
    } else {
        $raw = "$( $info.LoadDate )".Trim()
        # A numeric column loses the leading zero of e.g. 010126
        If ( $raw -match '^\d+$' -and $raw.Length -lt $loadDateFormat.Length ) {
            $raw = $raw.PadLeft($loadDateFormat.Length, "0")
        }
        $parsed = [DateTime]::MinValue
        If ( [DateTime]::TryParseExact($raw, $loadDateFormat, $invariant, [System.Globalization.DateTimeStyles]::None, [ref]$parsed) ) {
            $loadDate = $parsed
        } else {
            $problems.Add("$( $system ): LoadDate '$( $raw )' does not match the format '$( $loadDateFormat )'")
        }
    }
    $loadAgeDays = $null
    If ( $null -ne $loadDate ) {
        $loadAgeDays = ( $today - $loadDate ).Days
        "$( $system ): last load $( $loadDate.ToString("yyyy-MM-dd") ) ($( $loadAgeDays ) day(s) ago)"
        If ( $loadAgeDays -gt $maxLoadAgeDays ) {
            $problems.Add("$( $system ): last load $( $loadDate.ToString("yyyy-MM-dd") ) is $( $loadAgeDays ) days ago (limit $( $maxLoadAgeDays ))")
        }
    }

    # Problems in the build logs
    $lastLogWrite = $null
    foreach ( $name in $problemFiles ) {

        $path = Join-Path -Path $logFolder -ChildPath $name
        If ( ( Test-Path -Path $path -PathType Leaf ) -eq $false ) {
            "$( $system ): '$( $path )' not found"
            continue
        }

        $item = Get-Item -Path $path
        "$( $system ): $( $name ) last written $( $item.LastWriteTime.ToString("yyyy-MM-dd HH:mm") )"
        If ( $null -eq $lastLogWrite -or $item.LastWriteTime -gt $lastLogWrite ) {
            $lastLogWrite = $item.LastWriteTime
        }
        # build_log.txt can be several GB, so it is read in chunks and only the first 10 hits are kept, plus their count
        $hits = [System.Collections.Generic.List[String]]::new()
        $hitCount = 0
        $lineCount = 0
        $lastStartLine = 0
        $position = 0
        try {
            # Share ReadWrite, as a running build may be writing to the file right now
            $stream = [System.IO.FileStream]::new($item.FullName, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            try {
                $reader = [System.IO.StreamReader]::new($stream, [System.Text.Encoding]::UTF8, $true)
                $head = $reader.ReadLine()
                $length = $stream.Length
                $last = $scanned[$item.FullName]
                $firstScan = $null -eq $last
                $offset = 0
                If ( -not $firstScan -and $last.Head -eq $head -and $length -ge $last.Offset ) {
                    $offset = $last.Offset   # same file, grown or unchanged
                }
                If ( $length -eq $offset ) {
                    continue   # nothing new since the last scan
                }
                [void]$stream.Seek($offset, [System.IO.SeekOrigin]::Begin)   # the reader is not used anymore, its buffer does not matter
                $position = $offset   # end of the last complete line read
                $remaining = $length - $offset   # stop at the length seen now, a running build may keep writing
                $buffer = [byte[]]::new(4MB)
                $filled = 0
                while ( $remaining -gt 0 ) {
                    If ( $filled -eq $buffer.Length ) {
                        # one line longer than the buffer
                        $bigger = [byte[]]::new($buffer.Length * 2)
                        [Array]::Copy($buffer, $bigger, $filled)
                        $buffer = $bigger
                    }
                    $n = $stream.Read($buffer, $filled, [int][Math]::Min($buffer.Length - $filled, $remaining))
                    If ( $n -le 0 ) { break }
                    $remaining -= $n
                    $filled += $n

                    # Only complete lines; a line still being written is scanned with the next run
                    $complete = [Array]::LastIndexOf($buffer, [byte]10, $filled - 1)
                    If ( $complete -lt 0 ) { continue }
                    # LF never occurs inside a UTF-8 multi-byte character, so cutting there is safe
                    $text = [System.Text.Encoding]::UTF8.GetString($buffer, 0, $complete + 1).TrimEnd("`r", "`n")
                    foreach ( $line in ( $text -split "\r?\n" ) ) {
                        $lineCount++
                        # A file seen for the first time: only its last build, older builds in a growing build_log.txt are history
                        If ( $firstScan -and $startRegex.IsMatch($line) ) {
                            $lastStartLine = $lineCount
                            $hits.Clear()
                            $hitCount = 0
                        }
                        If ( $problemRegex.IsMatch($line) ) {
                            $hitCount++
                            If ( $hits.Count -lt 10 ) { $hits.Add($line.Trim()) }
                        }
                    }
                    $position += $complete + 1
                    $filled -= $complete + 1
                    [Array]::Copy($buffer, $complete + 1, $buffer, 0, $filled)
                }
            } finally {
                $stream.Dispose()
            }
        } catch {
            # scanned again with the next run
            "$( $system ): $( $name ) cannot be read now: $( $_.Exception.Message )"
            continue
        }

        If ( $position -eq $offset ) {
            continue   # no complete new line yet
        }
        $scanned[$item.FullName] = @{ Offset = $position; Head = $head }

        If ( $lastStartLine -gt 1 ) {
            "$( $system ): $( $name ) seen for the first time, scanning its last build from line $( $lastStartLine )"
            $lineCount = $lineCount - $lastStartLine + 1
        }
        "$( $system ): $( $name ) $( $lineCount ) new line(s), $( $hitCount ) matching the problem pattern"
        $problemCount += $hitCount
        $hits | ForEach-Object { $problems.Add("$( $system ) $( $name ): $( $_ )") }
        If ( $hitCount -gt 10 ) {
            $problems.Add("$( $system ) $( $name ): ... and $( $hitCount - 10 ) more")
        }

    }

    $snapshot.Add([PSCustomObject]@{
        System       = $system
        LoadDate     = If ( $null -ne $loadDate ) { $loadDate.ToString("yyyy-MM-dd") } else { "" }
        LoadAgeDays  = $loadAgeDays
        LastLogWrite = If ( $null -ne $lastLogWrite ) { $lastLogWrite.ToString("yyyy-MM-dd HH:mm") } else { "" }
        ProblemLines = $problemCount
    })

}

$scanned | ConvertTo-Json | Set-Content -Path $stateFile -Encoding UTF8
Add-CsvSnapshot -CsvFile (Join-Path -Path $csvFolder -ChildPath "faststats_builds_daily.csv") -Columns "System", "LoadDate", "LoadAgeDays", "LastLogWrite", "ProblemLines" -Rows $snapshot

If ( $problems.Count -gt 0 ) {
    throw ( $problems -join "`n" )
}
