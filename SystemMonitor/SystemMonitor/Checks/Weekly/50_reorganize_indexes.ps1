# Reorganizes fragmented indexes in indexMaintenance.databases: more than 100 pages and at least
# minFragmentation % (default 5), LOB_COMPACTION for tables with (n)varchar(max)/varbinary(max)/xml columns.
# Smallest tables first; no new index is started after maxMinutes (default 120), a running REORGANIZE is not stopped.
# Opt-in: only runs when the indexMaintenance section is in the settings. Taken from IndexOptimierung.ps1

If ( $null -eq $Settings.indexMaintenance ) {
    "No indexMaintenance section in the settings, skipped"
    return
}

$minFragmentation = 5
If ( $null -ne $Settings.indexMaintenance.minFragmentation ) {
    $minFragmentation = [double]$Settings.indexMaintenance.minFragmentation
}
$maxMinutes = 120
If ( $null -ne $Settings.indexMaintenance.maxMinutes ) {
    $maxMinutes = [int]$Settings.indexMaintenance.maxMinutes
}
$deadline = [DateTime]::Now.AddMinutes($maxMinutes)

$query = @"
SELECT s.name AS SchemaName, t.name AS TableName, i.name AS IndexName
     , CAST(MAX(ips.avg_fragmentation_in_percent) AS decimal(5, 2)) AS Fragmentation
     , (SELECT SUM(p.rows) FROM sys.partitions AS p WHERE p.object_id = t.object_id AND p.index_id IN (0, 1)) AS TableRows
     , CASE WHEN EXISTS (
           SELECT 1 FROM sys.columns AS c JOIN sys.types AS ty ON ty.user_type_id = c.user_type_id
           WHERE c.object_id = t.object_id AND c.max_length = -1 AND ty.name IN ('varchar', 'nvarchar', 'varbinary', 'xml', 'text', 'ntext', 'image')
       ) THEN 1 ELSE 0 END AS HasLob
FROM sys.dm_db_index_physical_stats(DB_ID(), NULL, NULL, NULL, 'LIMITED') AS ips
JOIN sys.indexes AS i ON i.object_id = ips.object_id AND i.index_id = ips.index_id
JOIN sys.tables AS t ON t.object_id = ips.object_id
JOIN sys.schemas AS s ON s.schema_id = t.schema_id
WHERE i.name IS NOT NULL
GROUP BY s.name, t.name, i.name, t.object_id
HAVING MAX(ips.page_count) > 100 AND MAX(ips.avg_fragmentation_in_percent) >= @minFragmentation
ORDER BY TableRows, s.name, t.name
"@

function Format-SqlName {
    param([String]$Name)
    "[$( $Name.Replace(']', ']]') )]"
}

$errors = [System.Collections.Generic.List[String]]::new()

:databases foreach ( $database in @( $Settings.indexMaintenance.databases ) ) {

    $reorganized = 0
    try {
        $indexes = @( Invoke-SqlQuery -Query $query -SqlServer $Settings.sqlServer -Database $database -Parameters @{ minFragmentation = $minFragmentation } )
    } catch {
        $errors.Add("$( $database ): $( $_.Exception.Message )")
        continue
    }

    foreach ( $index in $indexes ) {

        If ( [DateTime]::Now -ge $deadline ) {
            "Time limit of $( $maxMinutes ) minutes reached in $( $database ), the remaining indexes follow with the next run"
            break databases
        }

        $name = "$( Format-SqlName $index.SchemaName ).$( Format-SqlName $index.TableName )"
        $statement = "ALTER INDEX $( Format-SqlName $index.IndexName ) ON $( $name ) REORGANIZE"
        If ( $index.HasLob -eq 1 ) {
            $statement += " WITH (LOB_COMPACTION = ON)"
        }

        try {
            "$( $database ): REORGANIZE $( $name ).$( Format-SqlName $index.IndexName ) ($( $index.Fragmentation )%, $( $index.TableRows ) rows)"
            [void](Invoke-SqlQuery -Query $statement -SqlServer $Settings.sqlServer -Database $database)
            $reorganized++
        } catch {
            $errors.Add("$( $database ) $( $name ).$( Format-SqlName $index.IndexName ): $( $_.Exception.Message )")
        }

    }

    "$( $database ): $( $reorganized ) of $( $indexes.Count ) fragmented index(es) reorganized"

}

If ( $errors.Count -gt 0 ) {
    throw "$( $errors.Count ) error(s): $( $errors -join '; ' )"
}
