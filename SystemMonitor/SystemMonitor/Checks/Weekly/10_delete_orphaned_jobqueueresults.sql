-- Deletes JobQueueResults rows whose job no longer exists in JobQueue
-- The database comes from Invoke-SystemMonitor -Database
SET NOCOUNT ON;
SET XACT_ABORT ON;   -- on any error: roll back the current batch and stop
-- CHECKPOINT between batches only frees the log in SIMPLE recovery (FULL needs log backups) and needs db_owner,
-- db_backupoperator or sysadmin; otherwise it is left out and SQL Server checkpoints on its own
DECLARE @checkpoint bit = CASE WHEN CAST(DATABASEPROPERTYEX(DB_NAME(), 'Recovery') AS nvarchar(60)) = N'SIMPLE'
    AND (IS_MEMBER('db_owner') = 1 OR IS_MEMBER('db_backupoperator') = 1 OR IS_SRVROLEMEMBER('sysadmin') = 1) THEN 1 ELSE 0 END;

DECLARE @batch int    = 2000;   -- JobIds per batch; JobResults is a blob, so keep it moderate
DECLARE @total bigint = 0, @found bigint;

-- Match the data type of JobQueueResults.JobId (int / bigint / uniqueidentifier)
CREATE TABLE #orphans (JobId int NOT NULL PRIMARY KEY);
CREATE TABLE #ids     (JobId int NOT NULL PRIMARY KEY);

-- 1) Collect all orphaned JobIds once
INSERT INTO #orphans (JobId)
SELECT DISTINCT r.JobId
FROM dbo.JobQueueResults AS r
WHERE NOT EXISTS (SELECT 1 FROM dbo.JobQueue AS q WHERE q.JobId = r.JobId);

SET @found = @@ROWCOUNT;
RAISERROR('Orphaned JobIds found: %I64d', 0, 1, @found) WITH NOWAIT;

-- 2) Delete them in batches
WHILE 1 = 1
BEGIN
    TRUNCATE TABLE #ids;

    -- Move the next batch from #orphans into #ids
    DELETE TOP (@batch) FROM #orphans
    OUTPUT deleted.JobId INTO #ids (JobId);

    IF @@ROWCOUNT = 0 BREAK;

    DELETE r
    FROM dbo.JobQueueResults AS r
    JOIN #ids AS i ON i.JobId = r.JobId
    WHERE NOT EXISTS (SELECT 1 FROM dbo.JobQueue AS q WHERE q.JobId = r.JobId);  -- re-check in case a job appeared meanwhile

    SET @total += @@ROWCOUNT;

    IF @checkpoint = 1 CHECKPOINT;   -- see @checkpoint above

    RAISERROR('Results deleted: %I64d', 0, 1, @total) WITH NOWAIT;
END

DROP TABLE #ids;
DROP TABLE #orphans;
