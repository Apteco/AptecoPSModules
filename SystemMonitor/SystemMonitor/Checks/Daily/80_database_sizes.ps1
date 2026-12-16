# Appends today's sizes of all online user databases on sqlServer that this account can access to
# database_sizes_daily.csv (data/log allocated and used) and of their tables from tableMinSizeMB on to
# table_sizes_daily.csv (rows, reserved, data incl. clustered index, non-clustered indexes), both in the csv folder.
# A database that cannot be read is reported at the end, the others are still written. Needs no extra permission,
# but only tables this account has a permission on are listed (e.g. db_datareader for all).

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

# Catalog views instead of sys.dm_db_partition_stats: same page counts, but that view needs
# VIEW DATABASE (PERFORMANCE) STATE. Summed per partition first, so its rows are not counted once per allocation unit
$tablesQuery = @"
SELECT s.name + '.' + t.name AS TableName
     , SUM(CASE WHEN p.index_id IN (0, 1) THEN p.rows ELSE 0 END) AS [Rows]
     , CAST(SUM(a.TotalPages) * 8 / 1024.0 AS decimal(18, 1)) AS ReservedMB
     , CAST(SUM(CASE WHEN p.index_id IN (0, 1) THEN a.UsedPages ELSE 0 END) * 8 / 1024.0 AS decimal(18, 1)) AS DataMB
     , CAST(SUM(CASE WHEN p.index_id > 1 THEN a.UsedPages ELSE 0 END) * 8 / 1024.0 AS decimal(18, 1)) AS IndexMB
FROM sys.partitions AS p
JOIN sys.tables AS t ON t.object_id = p.object_id
JOIN sys.schemas AS s ON s.schema_id = t.schema_id
CROSS APPLY (
    SELECT SUM(au.total_pages) AS TotalPages, SUM(au.used_pages) AS UsedPages
    FROM sys.allocation_units AS au
    WHERE (au.type IN (1, 3) AND au.container_id = p.hobt_id) OR (au.type = 2 AND au.container_id = p.partition_id)
) AS a
WHERE t.is_ms_shipped = 0
GROUP BY s.name, t.name
HAVING SUM(a.TotalPages) * 8 / 1024.0 >= @minSizeMB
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
