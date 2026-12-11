# Appends per day the number and result sizes of PS_LISTFAILEDDELIVERIES jobs in the job queue
# (database from the settings) to failed_delivery_jobs_daily.csv in the csv folder. High sizes point to
# unshortened delivery messages, see the weekly 40_shorten_delivery_messages check
# Runs before 10_cleanup_old_jobqueue, so the first run still sees the oldest day

$query = @"
SELECT CAST(j.TimeAdded AS date) AS Date
     , COUNT(DISTINCT j.JobId) AS Jobs
     , AVG(CAST(r.UncompressedLength AS bigint)) AS AvgUncompressedLength
     , CAST(AVG(DATALENGTH(r.JobResults) / 1048576.0) AS decimal(18, 2)) AS AvgResultMB
     , CAST(MAX(DATALENGTH(r.JobResults) / 1048576.0) AS decimal(18, 2)) AS MaxResultMB
FROM dbo.JobQueue AS j
LEFT JOIN dbo.JobQueueResults AS r ON r.JobId = j.JobId
WHERE j.JobType = 'PS_LISTFAILEDDELIVERIES' AND j.TimeAdded >= @from AND j.TimeAdded < CAST(GETDATE() AS date)
GROUP BY CAST(j.TimeAdded AS date)
ORDER BY Date
"@

Update-DailyCsv -CsvFile (Join-Path -Path $csvFolder -ChildPath "failed_delivery_jobs_daily.csv") -Query $query -SqlServer $Settings.sqlServer -Database $Settings.database -Columns "Jobs", "AvgUncompressedLength", "AvgResultMB", "MaxResultMB"
