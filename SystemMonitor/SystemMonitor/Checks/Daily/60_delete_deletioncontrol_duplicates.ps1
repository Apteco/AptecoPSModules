# Looks for duplicate rows in dbo.DeletionControl (same TableName and TableId), logs them per TableName
# and only if there are any, deletes them; the row with the lowest Id is kept
# in the PeopleStage database deletionControl.database
# Opt-in: only runs when the deletionControl section is in the settings. Taken from IndexOptimierung.ps1

If ( $null -eq $Settings.deletionControl ) {
    "No deletionControl section in the settings, skipped"
    return
}

$database = $Settings.deletionControl.database

$findQuery = @"
WITH cte AS (
    SELECT TableName, ROW_NUMBER() OVER (PARTITION BY TableName, TableId ORDER BY Id ASC) AS rn
    FROM dbo.DeletionControl
)
SELECT TableName, COUNT_BIG(*) AS Duplicates
FROM cte
WHERE rn > 1
GROUP BY TableName
ORDER BY TableName
"@

$deleteQuery = @"
WITH cte AS (
    SELECT ROW_NUMBER() OVER (PARTITION BY TableName, TableId ORDER BY Id ASC) AS rn
    FROM dbo.DeletionControl
)
DELETE FROM cte WHERE rn > 1;

DECLARE @rows bigint = @@ROWCOUNT;
RAISERROR('DeletionControl duplicates deleted: %I64d', 0, 1, @rows) WITH NOWAIT;
"@

$found = @( Invoke-SqlQuery -Query $findQuery -SqlServer $Settings.sqlServer -Database $database )

If ( $found.Count -eq 0 ) {
    "No duplicates in DeletionControl"
    return
}

$found | ForEach-Object { "$( $_.TableName ): $( $_.Duplicates ) duplicate(s)" }
Invoke-SqlQuery -Query $deleteQuery -SqlServer $Settings.sqlServer -Database $database -LogPrefix "60_delete_deletioncontrol_duplicates"
