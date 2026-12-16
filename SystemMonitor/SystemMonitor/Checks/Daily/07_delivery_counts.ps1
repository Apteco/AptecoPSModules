# Logs the number of deliveries started today, yesterday and in the last 14 and 30 days, in total and per
# ActionStatus (Delivered, ...), from DeliveryActionState in the database from the settings. Only informs, never fails on a status

Get-PeriodCount -Label "Deliveries" -Table "dbo.DeliveryActionState" -DateColumn "LastStarted" -GroupBy "ActionStatus" -SqlServer $Settings.sqlServer -Database $Settings.database
