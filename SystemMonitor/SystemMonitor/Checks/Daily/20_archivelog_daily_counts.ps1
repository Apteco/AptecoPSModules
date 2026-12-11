# Appends the number of archived records per day (ArchiveLog.DeletedOn) to archivelog_daily.csv in the csv folder
# Continues after the last date in the csv; without the csv it reads the whole table

If ( $null -eq $Settings.archiveLog ) {
    "No archiveLog section in the settings, skipped"
    return
}

$query = @"
SELECT CAST(DeletedOn AS date) AS Date, COUNT(*) AS Archived
FROM dbo.ArchiveLog
WHERE DeletedOn >= @from AND DeletedOn < CAST(GETDATE() AS date)
GROUP BY CAST(DeletedOn AS date)
ORDER BY Date
"@

Update-DailyCsv -CsvFile (Join-Path -Path $csvFolder -ChildPath "archivelog_daily.csv") -Query $query -SqlServer $Settings.sqlServer -Database $Settings.archiveLog.database -Columns "Archived"
