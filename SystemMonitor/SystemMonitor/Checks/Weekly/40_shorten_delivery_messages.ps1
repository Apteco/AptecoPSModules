# Cuts DeliveryJobSummary.Messages to 2000 characters for errored/cancelled deliveries whose
# last summary has more than 2,000,000 characters, in deliveryMessages.database: the FastStats web service
# database (WS_...), the delivery tables are not in the PeopleStage database
# Opt-in: only runs when the deliveryMessages section is in the settings

If ( $null -eq $Settings.deliveryMessages ) {
    "No deliveryMessages section in the settings, skipped"
    return
}

$query = @"
UPDATE DeliveryJobSummary
SET Messages = LEFT(Messages, 2000)
WHERE LEN(Messages) > 2000   -- shorter rows would stay the same, so do not rewrite them
  AND DeliveryId IN (
    SELECT DeliveryActionState.Id
    FROM DeliveryActionState WITH(NOLOCK)
    OUTER APPLY (SELECT TOP 1 Messages FROM DeliveryJobSummary WITH(NOLOCK) WHERE DeliveryId = DeliveryActionState.Id ORDER BY ActionTime DESC) AS LastDeliveryJobSummary
    WHERE DeliveryActionState.JobStatus IN ('Errored', 'Cancelled') AND LEN(LastDeliveryJobSummary.Messages) > 2000000
  );

DECLARE @rows bigint = @@ROWCOUNT;
RAISERROR('DeliveryJobSummary messages shortened: %I64d rows', 0, 1, @rows) WITH NOWAIT;
"@

Invoke-SqlQuery -Query $query -SqlServer $Settings.sqlServer -Database $Settings.deliveryMessages.database -LogPrefix "40_shorten_delivery_messages"
