# Reports big non-clustered indexes in unusedIndexes.databases (at least minSizeMB, default 100) that were not
# read (seek, scan, lookup) for unusedDays (default 30) or never. Primary keys, unique indexes and unique
# constraints are left out, they enforce data integrity even when nobody reads them. Nothing is dropped.
# The list goes to the log and to unused_indexes.csv in the csv folder (overwritten each run); with notify: true it is also sent.
# SQL Server resets the usage statistics on restart, so "never read" means "not since the last SQL Server start".
# Opt-in: only runs when the unusedIndexes section is in the settings. Needs VIEW SERVER STATE.

If ( $null -eq $Settings.unusedIndexes ) {
    "No unusedIndexes section in the settings, skipped"
    return
}

$minSizeMB = 100
If ( $null -ne $Settings.unusedIndexes.minSizeMB ) {
    $minSizeMB = [double]$Settings.unusedIndexes.minSizeMB
}
$unusedDays = 30
If ( $null -ne $Settings.unusedIndexes.unusedDays ) {
    $unusedDays = [int]$Settings.unusedIndexes.unusedDays
}
$invariant = [System.Globalization.CultureInfo]::InvariantCulture

$query = @"
WITH usage AS (
    SELECT object_id, index_id
         , user_seeks + user_scans + user_lookups AS Reads
         , user_updates AS Writes
         , (SELECT MAX(v) FROM (VALUES (last_user_seek), (last_user_scan), (last_user_lookup)) AS x(v)) AS LastRead
    FROM sys.dm_db_index_usage_stats
    WHERE database_id = DB_ID()
), size AS (
    SELECT object_id, index_id, SUM(used_page_count) * 8 / 1024.0 AS SizeMB
    FROM sys.dm_db_partition_stats
    GROUP BY object_id, index_id
)
SELECT s.name AS SchemaName, t.name AS TableName, i.name AS IndexName
     , CAST(sz.SizeMB AS decimal(18, 1)) AS SizeMB
     , ISNULL(u.Reads, 0) AS Reads
     , ISNULL(u.Writes, 0) AS Writes
     , u.LastRead
FROM sys.indexes AS i
JOIN sys.tables AS t ON t.object_id = i.object_id
JOIN sys.schemas AS s ON s.schema_id = t.schema_id
JOIN size AS sz ON sz.object_id = i.object_id AND sz.index_id = i.index_id
LEFT JOIN usage AS u ON u.object_id = i.object_id AND u.index_id = i.index_id
WHERE i.index_id > 1
  AND i.is_primary_key = 0 AND i.is_unique_constraint = 0 AND i.is_unique = 0
  AND i.is_hypothetical = 0 AND i.is_disabled = 0 AND t.is_ms_shipped = 0
  AND sz.SizeMB >= @minSizeMB
  AND (u.LastRead IS NULL OR u.LastRead < DATEADD(DAY, -@unusedDays, GETDATE()))
ORDER BY sz.SizeMB DESC
"@

$databases = @( $Settings.unusedIndexes.databases )
$errors = [System.Collections.Generic.List[String]]::new()
$report = [System.Collections.Generic.List[PSCustomObject]]::new()

If ( $databases.Count -gt 0 ) {
    try {
        $start = ( Invoke-SqlQuery -Query "SELECT sqlserver_start_time AS StartTime FROM sys.dm_os_sys_info" -SqlServer $Settings.sqlServer -Database $databases[0] ).StartTime
        $uptimeDays = [int]( [DateTime]::Now - $start ).TotalDays
        "Usage statistics cover the time since the SQL Server start on $( $start.ToString("yyyy-MM-dd HH:mm") ) ($( $uptimeDays ) days)"
        If ( $uptimeDays -lt $unusedDays ) {
            "SQL Server runs shorter than $( $unusedDays ) days, so 'not read for $( $unusedDays ) days' cannot be told apart from 'not read since the start'"
        }
    } catch {
        $errors.Add("SQL Server start time: $( $_.Exception.Message )")
    }
}

foreach ( $database in $databases ) {
    try {
        Invoke-SqlQuery -Query $query -SqlServer $Settings.sqlServer -Database $database -Parameters @{ minSizeMB = $minSizeMB; unusedDays = $unusedDays } | ForEach-Object {
            $lastRead = If ( $_.LastRead -is [DateTime] ) { $_.LastRead.ToString("yyyy-MM-dd HH:mm") } else { "" }
            $report.Add([PSCustomObject][Ordered]@{
                Database = $database
                Index    = "[$( $_.SchemaName )].[$( $_.TableName )].[$( $_.IndexName )]"
                SizeMB   = [System.Convert]::ToString($_.SizeMB, $invariant)
                Reads    = [System.Convert]::ToString($_.Reads, $invariant)
                Writes   = [System.Convert]::ToString($_.Writes, $invariant)
                LastRead = $lastRead
            })
        }
    } catch {
        $errors.Add("$( $database ): $( $_.Exception.Message )")
    }
}

$report | ForEach-Object {
    $read = If ( $_.LastRead -eq "" ) { "never read" } else { "last read $( $_.LastRead )" }
    "$( $_.Database ) $( $_.Index ): $( $_.SizeMB ) MB, $( $read ), $( $_.Writes ) writes"
}
$totalMB = ( $report | ForEach-Object { [double]::Parse($_.SizeMB, $invariant) } | Measure-Object -Sum ).Sum
$summary = "$( $report.Count ) unused index(es) with $( [Math]::Round([double]$totalMB, 1) ) MB in $( $databases.Count ) database(s)"
$summary

# Overwritten each run, so it always shows the current state; an empty report leaves only the header
$csvFile = Join-Path -Path $csvFolder -ChildPath "unused_indexes.csv"
If ( $report.Count -gt 0 ) {
    $report | Export-Csv -Path $csvFile -Delimiter ";" -Encoding UTF8 -NoTypeInformation
} else {
    Set-Content -Path $csvFile -Encoding UTF8 -Value '"Database";"Index";"SizeMB";"Reads";"Writes";"LastRead"'
}

If ( $errors.Count -gt 0 ) {
    throw "$( $errors.Count ) error(s): $( $errors -join '; ' )"
}
If ( $Settings.unusedIndexes.notify -eq $true -and $report.Count -gt 0 ) {
    throw "$( $summary ):`n$( ( $report | Select-Object -First 20 | ForEach-Object { "$( $_.Database ) $( $_.Index ) $( $_.SizeMB ) MB" } ) -join "`n" )"
}
