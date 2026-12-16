# Logs the last heartbeat of the delivery and the workflow service per system (DeliveryHeartbeat and WorkflowHeartbeat,
# database from the settings) and fails when one is older than maxAgeMinutes or when there is none at all
# The age is calculated with the local time of the SQL Server

$maxAgeMinutes = 20

$sources = [Ordered]@{
    "Delivery" = "dbo.DeliveryHeartbeat"
    "Workflow" = "dbo.WorkflowHeartbeat WHERE MachineIdentity IS NOT NULL"
}

$problems = [System.Collections.Generic.List[String]]::new()

foreach ( $service in $sources.Keys ) {

    $query = @"
SELECT FriendlyName, MAX(LastUpdated) AS LastUpdated, DATEDIFF(MINUTE, MAX(LastUpdated), GETDATE()) AS AgeMinutes, GETDATE() AS ServerTime
FROM $( $sources[$service] )
GROUP BY FriendlyName
ORDER BY FriendlyName
"@

    # One table that cannot be read does not hide the other heartbeat
    try {
        $heartbeats = @( Invoke-SqlQuery -Query $query -SqlServer $Settings.sqlServer -Database $Settings.database )
    } catch {
        $problems.Add("$( $service ) heartbeat cannot be read: $( $_.Exception.Message )")
        continue
    }

    If ( $heartbeats.Count -eq 0 ) {
        $problems.Add("$( $service ) has no heartbeat")
    }

    foreach ( $heartbeat in $heartbeats ) {
        If ( $heartbeat.LastUpdated -isnot [DateTime] ) {
            $problems.Add("$( $service ) heartbeat of $( $heartbeat.FriendlyName ) has no date")
            continue
        }
        $line = "$( $service ) heartbeat of $( $heartbeat.FriendlyName ): $( $heartbeat.LastUpdated.ToString("yyyy-MM-dd HH:mm:ss") ), $( $heartbeat.AgeMinutes ) minute(s) old"
        "$( $line ) (SQL Server time $( $heartbeat.ServerTime.ToString("HH:mm:ss") ))"
        If ( $heartbeat.AgeMinutes -gt $maxAgeMinutes ) {
            $problems.Add("$( $line ) (limit $( $maxAgeMinutes ))")
        }
    }

}

If ( $problems.Count -gt 0 ) {
    throw ( $problems -join "`n" )
}
