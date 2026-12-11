# Keeps dbo.Deletions in the PeopleStage staging database stagingDeletions.database small: deletes the rows of
# checkpoints older than keepMonths (default 6) in batches of 50000, using the newest dbo.[CheckPoint] older than that
# as the cutoff (its own rows stay)
# Opt-in: only runs when the stagingDeletions section is in the settings

If ( $null -eq $Settings.stagingDeletions ) {
    "No stagingDeletions section in the settings, skipped"
    return
}

$keepMonths = If ( $null -ne $Settings.stagingDeletions.keepMonths ) { [int]$Settings.stagingDeletions.keepMonths } else { 6 }

$query = @"
SET NOCOUNT ON;

DECLARE @CutoffId int = (
    SELECT MAX(Id) FROM dbo.[CheckPoint]
    WHERE CheckPointTime < DATEADD(MONTH, -@keepMonths, SYSDATETIME())
);

DECLARE @Rows  int,
        @Total bigint = 0;

IF @CutoffId IS NULL
    RAISERROR('No checkpoint older than %d months, nothing to delete', 0, 1, @keepMonths) WITH NOWAIT;
ELSE
BEGIN
    WHILE 1 = 1
    BEGIN
        DELETE TOP (50000) FROM dbo.Deletions WHERE CheckPointId < @CutoffId;
        SET @Rows = @@ROWCOUNT;          -- capture immediately
        IF @Rows = 0 BREAK;
        SET @Total += @Rows;
        RAISERROR('Deletions: %I64d rows deleted so far', 0, 1, @Total) WITH NOWAIT;
    END
    RAISERROR('Deletions: %I64d rows deleted in total, cutoff checkpoint id %d', 0, 1, @Total, @CutoffId) WITH NOWAIT;
END
"@

Invoke-SqlQuery -Query $query -SqlServer $Settings.sqlServer -Database $Settings.stagingDeletions.database -Parameters @{ keepMonths = $keepMonths } -LogPrefix "45_delete_old_staging_deletions"
