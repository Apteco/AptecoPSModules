# Logs the number of workflow actions and jobs started today, yesterday and in the last 14 and 30 days, from
# WorkflowActionState and JobQueue in the database from the settings. Only informs, never fails on a status
# Runs before 10_cleanup_old_jobqueue, which deletes the jobs older than 30 days

$target = @{ SqlServer = $Settings.sqlServer; Database = $Settings.database }

# One row per action that is updated with every run, so this is the number of actions by their last run, not of all runs
Get-PeriodCount -Label "Workflow actions by last start" -Table "dbo.WorkflowActionState" -DateColumn "LastStarted" -GroupBy "ActionType" @target

# The status of these last runs is only in the job queue
Get-PeriodCount -Label "Last job of the workflow actions" -Table "dbo.WorkflowActionState AS w LEFT JOIN dbo.JobQueue AS j ON j.JobID = w.JobId" `
    -DateColumn "w.LastStarted" -GroupBy "CASE WHEN j.JobID IS NULL THEN 'not in the job queue anymore' ELSE j.JobStatus END" -Where "w.JobId IS NOT NULL" @target

# The job queue gets a new row per run, so repeated runs of an action are only visible here. Only the job types used by
# workflow actions, as most PS_* jobs (PS_LISTAPPROVALS, PS_GETDASHBOARDINFORMATION, ...) come from the user interface
Get-PeriodCount -Label "All workflow jobs" -Table "dbo.JobQueue" -DateColumn "TimeAdded" -GroupBy "RTRIM(JobType) + ' ' + COALESCE(JobStatus, '(no status)')" `
    -Where "JobType IN (SELECT q.JobType FROM dbo.WorkflowActionState AS w JOIN dbo.JobQueue AS q ON q.JobID = w.JobId)" @target
