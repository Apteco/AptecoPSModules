# Checks every FastStats system in faststatsBuilds:
# - logs the last load date from dbo.SystemInfo (LoadDate, in database) and fails when it is older than maxLoadAgeDays (default 1)
# - fails with the lines matching problemPattern in problemFiles (default build_log.txt, DataBuilderLog.txt) of the
#   log folder, but only when a file changed since it was last scanned (buildlogs_state.json next to the SystemMonitor log),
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

$stateFile = Join-Path -Path ( Split-Path -Path ([System.IO.Path]::GetFullPath(( Get-Logfile ))) -Parent ) -ChildPath "buildlogs_state.json"
$scanned = @{}
If ( Test-Path -Path $stateFile ) {
    ( Get-Content -Path $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json ).PSObject.Properties | ForEach-Object { $scanned[$_.Name] = [long]$_.Value }
}

$problems = [System.Collections.Generic.List[String]]::new()
$snapshot = [System.Collections.Generic.List[PSCustomObject]]::new()

foreach ( $build in @( $Settings.faststatsBuilds ) ) {

    $system = $build.system
    $logFolder = If ( $build.logFolder ) { $build.logFolder } else { "C:\FastStats\Build\$( $system )\log" }
    $maxLoadAgeDays = If ( $null -ne $build.maxLoadAgeDays ) { [int]$build.maxLoadAgeDays } else { 1 }
    $loadDateFormat = If ( $build.loadDateFormat ) { $build.loadDateFormat } else { "ddMMyy" }
    $problemPattern = If ( $build.problemPattern ) { $build.problemPattern } else { "(?i)\b(error|fatal|exception|failed)\b" }
    $problemFiles = If ( $build.problemFiles ) { @( $build.problemFiles ) } else { @( "build_log.txt", "DataBuilderLog.txt" ) }
    $problemCount = 0

    # Last load date
    $loadDate = $null
    $info = $systemInfo | Where-Object { $_.Name -eq $system } | Select-Object -First 1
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
        If ( $scanned[$item.FullName] -eq $item.LastWriteTime.Ticks ) {
            continue   # this version of the file was already scanned
        }

        try {
            $hits = @( Get-Content -Path $path -ErrorAction Stop | Where-Object { $_ -match $problemPattern } )
        } catch {
            # e.g. locked by a running build; scanned again with the next run
            "$( $system ): $( $name ) cannot be read now: $( $_.Exception.Message )"
            continue
        }
        $scanned[$item.FullName] = $item.LastWriteTime.Ticks
        $problemCount += $hits.Count
        $hits | Select-Object -First 10 | ForEach-Object { $problems.Add("$( $system ) $( $name ): $( $_.Trim() )") }
        If ( $hits.Count -gt 10 ) {
            $problems.Add("$( $system ) $( $name ): ... and $( $hits.Count - 10 ) more")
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
