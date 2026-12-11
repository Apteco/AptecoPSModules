-- Deletes jobs older than 30 days from JobQueue with their JobQueueCommands and JobQueueResults
-- The database comes from Invoke-SystemMonitor -Database
SET NOCOUNT ON;
SET XACT_ABORT ON;   -- on any error: roll back the current batch and stop
-- CHECKPOINT between batches only frees the log in SIMPLE recovery (FULL needs log backups) and needs db_owner,
-- db_backupoperator or sysadmin; otherwise it is left out and SQL Server checkpoints on its own
DECLARE @checkpoint bit = CASE WHEN CAST(DATABASEPROPERTYEX(DB_NAME(), 'Recovery') AS nvarchar(60)) = N'SIMPLE'
    AND (IS_MEMBER('db_owner') = 1 OR IS_MEMBER('db_backupoperator') = 1 OR IS_SRVROLEMEMBER('sysadmin') = 1) THEN 1 ELSE 0 END;

-- Same cutoff as DATEDIFF(DAY, TimeAdded, GETDATE()) >= 30
DECLARE @cutoff  datetime = DATEADD(DAY, -29, CAST(GETDATE() AS date));
DECLARE @batch   int      = 5000;      -- jobs per batch
DECLARE @maxJobs bigint   = 1000000;   -- max jobs per run; NULL = no limit

DECLARE @take int, @jobs int = 1;
DECLARE @totalJobs bigint = 0, @totalCmd bigint = 0, @totalRes bigint = 0;

-- Match the data type of JobQueue.JobId (int / bigint / uniqueidentifier)
CREATE TABLE #ids (JobId int NOT NULL PRIMARY KEY);

WHILE @jobs > 0 AND (@maxJobs IS NULL OR @totalJobs < @maxJobs)
BEGIN
    TRUNCATE TABLE #ids;

    SET @take = CASE WHEN @maxJobs IS NULL OR @maxJobs - @totalJobs > @batch
                     THEN @batch ELSE @maxJobs - @totalJobs END;

    -- Next batch of the oldest jobs
    INSERT INTO #ids (JobId)
    SELECT TOP (@take) JobId
    FROM dbo.JobQueue
    WHERE TimeAdded < @cutoff
    ORDER BY TimeAdded;

    SET @jobs = @@ROWCOUNT;
    IF @jobs = 0 BREAK;

    BEGIN TRAN;
        DELETE c FROM dbo.JobQueueCommands AS c JOIN #ids AS i ON i.JobId = c.JobId;
        SET @totalCmd += @@ROWCOUNT;

        DELETE r FROM dbo.JobQueueResults  AS r JOIN #ids AS i ON i.JobId = r.JobId;
        SET @totalRes += @@ROWCOUNT;

        DELETE q FROM dbo.JobQueue         AS q JOIN #ids AS i ON i.JobId = q.JobId;
        SET @totalJobs += @@ROWCOUNT;
    COMMIT;

    IF @checkpoint = 1 CHECKPOINT;   -- see @checkpoint above

    RAISERROR('Jobs: %I64d | Commands: %I64d | Results: %I64d', 0, 1,
              @totalJobs, @totalCmd, @totalRes) WITH NOWAIT;
END

DROP TABLE #ids;
