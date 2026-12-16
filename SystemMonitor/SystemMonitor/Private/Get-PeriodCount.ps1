function Get-PeriodCount {

    # Returns one line for all rows and one per GroupBy value with the number of rows today, yesterday and in the
    # last 14 and 30 days (calendar days including today, by the clock of the SQL Server)
    # Table, columns and Where go into the query as they are, so only use fixed texts, nothing from outside

    [CmdletBinding()]
    param(
         [Parameter(Mandatory=$true)][String]$Label
        ,[Parameter(Mandatory=$true)][String]$Table
        ,[Parameter(Mandatory=$true)][String]$DateColumn
        ,[Parameter(Mandatory=$true)][String]$GroupBy
        ,[Parameter(Mandatory=$true)][String]$SqlServer
        ,[Parameter(Mandatory=$true)][String]$Database
        ,[Parameter(Mandatory=$false)][String]$Where = "1 = 1"
    )

    $query = @"
DECLARE @today datetime = CAST(GETDATE() AS date);
SELECT ISNULL(RTRIM(CAST($( $GroupBy ) AS nvarchar(200))), N'(none)') AS GroupName
     , SUM(CASE WHEN $( $DateColumn ) >= @today THEN 1 ELSE 0 END) AS Today
     , SUM(CASE WHEN $( $DateColumn ) >= DATEADD(DAY, -1, @today) AND $( $DateColumn ) < @today THEN 1 ELSE 0 END) AS Yesterday
     , SUM(CASE WHEN $( $DateColumn ) >= DATEADD(DAY, -13, @today) THEN 1 ELSE 0 END) AS Last14
     , COUNT(*) AS Last30
FROM $( $Table )
WHERE $( $DateColumn ) >= DATEADD(DAY, -29, @today) AND $( $Where )
GROUP BY ISNULL(RTRIM(CAST($( $GroupBy ) AS nvarchar(200))), N'(none)')
ORDER BY Last30 DESC
"@

    $rows = @( Invoke-SqlQuery -Query $query -SqlServer $SqlServer -Database $Database )

    $total = [PSCustomObject]@{ GroupName = "total"; Today = 0; Yesterday = 0; Last14 = 0; Last30 = 0 }
    foreach ( $row in $rows ) {
        foreach ( $period in "Today", "Yesterday", "Last14", "Last30" ) {
            $total.$period += $row.$period
        }
    }

    @( $total ) + $rows | ForEach-Object {
        "$( $Label ), $( $_.GroupName ): $( $_.Today ) today, $( $_.Yesterday ) yesterday, $( $_.Last14 ) in 14 days, $( $_.Last30 ) in 30 days"
    }

}
