# Appends today's sizes of all online user databases on sqlServer that this account can access to
# database_sizes_daily.csv (data/log allocated and used) and of their tables from tableMinSizeMB on to
# table_sizes_daily.csv (rows, reserved, data incl. clustered index, non-clustered indexes), both in the csv folder.
# A database that cannot be read is reported at the end, the others are still written. Needs VIEW DATABASE STATE.

$tableMinSizeMB = 10   # keeps the daily table csv small; tables below this size are left out

$databasesQuery = @"
SELECT name AS DatabaseName
FROM sys.databases
WHERE database_id > 4 AND state = 0 AND HAS_DBACCESS(name) = 1
ORDER BY name
"@

$filesQuery = @"
SELECT CAST(SUM(CASE WHEN type = 0 THEN size END) * 8 / 1024.0 AS decimal(18, 1)) AS DataMB
     , CAST(SUM(CASE WHEN type = 0 THEN FILEPROPERTY(name, 'SpaceUsed') END) * 8 / 1024.0 AS decimal(18, 1)) AS DataUsedMB
     , CAST(SUM(CASE WHEN type = 1 THEN size END) * 8 / 1024.0 AS decimal(18, 1)) AS LogMB
     , CAST(SUM(CASE WHEN type = 1 THEN FILEPROPERTY(name, 'SpaceUsed') END) * 8 / 1024.0 AS decimal(18, 1)) AS LogUsedMB
FROM sys.database_files
"@

$tablesQuery = @"
SELECT s.name + '.' + t.name AS TableName
     , SUM(CASE WHEN ps.index_id IN (0, 1) THEN ps.row_count ELSE 0 END) AS [Rows]
     , CAST(SUM(ps.reserved_page_count) * 8 / 1024.0 AS decimal(18, 1)) AS ReservedMB
     , CAST(SUM(CASE WHEN ps.index_id IN (0, 1) THEN ps.used_page_count ELSE 0 END) * 8 / 1024.0 AS decimal(18, 1)) AS DataMB
     , CAST(SUM(CASE WHEN ps.index_id > 1 THEN ps.used_page_count ELSE 0 END) * 8 / 1024.0 AS decimal(18, 1)) AS IndexMB
FROM sys.dm_db_partition_stats AS ps
JOIN sys.tables AS t ON t.object_id = ps.object_id
JOIN sys.schemas AS s ON s.schema_id = t.schema_id
WHERE t.is_ms_shipped = 0
GROUP BY s.name, t.name
HAVING SUM(ps.reserved_page_count) * 8 / 1024.0 >= @minSizeMB
ORDER BY ReservedMB DESC
"@

$databaseRows = [System.Collections.Generic.List[PSCustomObject]]::new()
$tableRows = [System.Collections.Generic.List[PSCustomObject]]::new()
$errors = [System.Collections.Generic.List[String]]::new()

$databases = @( Invoke-SqlQuery -Query $databasesQuery -SqlServer $Settings.sqlServer -Database "master" | ForEach-Object { $_.DatabaseName } )

foreach ( $database in $databases ) {
    try {
        $files = Invoke-SqlQuery -Query $filesQuery -SqlServer $Settings.sqlServer -Database $database
        $databaseRows.Add([PSCustomObject]@{ Database = $database; DataMB = $files.DataMB; DataUsedMB = $files.DataUsedMB; LogMB = $files.LogMB; LogUsedMB = $files.LogUsedMB })
        Invoke-SqlQuery -Query $tablesQuery -SqlServer $Settings.sqlServer -Database $database -Parameters @{ minSizeMB = $tableMinSizeMB } | ForEach-Object {
            $tableRows.Add([PSCustomObject]@{ Database = $database; Table = $_.TableName; Rows = $_.Rows; ReservedMB = $_.ReservedMB; DataMB = $_.DataMB; IndexMB = $_.IndexMB })
        }
    } catch {
        $errors.Add("$( $database ): $( $_.Exception.Message )")
    }
}

Add-CsvSnapshot -CsvFile (Join-Path -Path $csvFolder -ChildPath "database_sizes_daily.csv") -Columns "Database", "DataMB", "DataUsedMB", "LogMB", "LogUsedMB" -Rows $databaseRows
Add-CsvSnapshot -CsvFile (Join-Path -Path $csvFolder -ChildPath "table_sizes_daily.csv") -Columns "Database", "Table", "Rows", "ReservedMB", "DataMB", "IndexMB" -Rows $tableRows

If ( $errors.Count -gt 0 ) {
    throw "$( $errors.Count ) database(s) could not be read: $( $errors -join '; ' )"
}
