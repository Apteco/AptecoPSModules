# Empties dbo.JourneyHistory (TRUNCATE TABLE) in the PeopleStage database journeyHistory.database
# Opt-in: only runs when the journeyHistory section is in the settings

If ( $null -eq $Settings.journeyHistory ) {
    "No journeyHistory section in the settings, skipped"
    return
}

# Row count from the metadata, so it costs nothing on a big table
$query = @"
DECLARE @rows bigint = (SELECT SUM(rows) FROM sys.partitions WHERE object_id = OBJECT_ID('dbo.JourneyHistory') AND index_id IN (0, 1));
TRUNCATE TABLE dbo.JourneyHistory;
RAISERROR('JourneyHistory truncated, %I64d rows removed', 0, 1, @rows) WITH NOWAIT;
"@

Invoke-SqlQuery -Query $query -SqlServer $Settings.sqlServer -Database $Settings.journeyHistory.database -LogPrefix "50_truncate_journeyhistory"
