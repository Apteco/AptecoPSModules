function Update-DailyCsv {

    # Appends one csv line per day: Date;<Columns>
    # The query gets @from and returns a Date column plus the Columns, grouped per day, without today
    # Continues after the last date in the csv; without the csv @from is 1900-01-01, so the whole table is read
    # A yesterday without rows still gets a line with 0, so a missing yesterday means the monitor did not run

    [CmdletBinding()]
    param(
         [Parameter(Mandatory=$true)][String]$CsvFile
        ,[Parameter(Mandatory=$true)][String]$Query
        ,[Parameter(Mandatory=$true)][String]$SqlServer
        ,[Parameter(Mandatory=$true)][String]$Database
        ,[Parameter(Mandatory=$true)][String[]]$Columns
    )

    $today = [DateTime]::Today
    $from = [DateTime]::new(1900, 1, 1)
    $invariant = [System.Globalization.CultureInfo]::InvariantCulture

    If ( Test-Path -Path $CsvFile ) {
        $last = Import-Csv -Path $CsvFile -Delimiter ";" -Encoding UTF8 | Select-Object -Last 1
        If ( $null -ne $last ) {
            $from = [DateTime]::ParseExact($last.Date, "yyyy-MM-dd", $invariant).AddDays(1)
        }
    } else {
        [void](New-Item -Path (Split-Path -Path $CsvFile -Parent) -ItemType Directory -Force)
    }

    If ( $from -ge $today ) {
        "'$( $CsvFile )' is already up to date"
        return
    }

    # Numbers are written culture independent (1.5, not 1,5)
    $lines = @( Invoke-SqlQuery -Query $Query -SqlServer $SqlServer -Database $Database -Parameters @{ from = $from } | ForEach-Object {
        $row = $_
        $line = [Ordered]@{ Date = $row.Date.ToString("yyyy-MM-dd") }
        foreach ( $column in $Columns ) {
            $line[$column] = [System.Convert]::ToString($row.$column, $invariant)
        }
        [PSCustomObject]$line
    } )

    $yesterday = $today.AddDays(-1).ToString("yyyy-MM-dd")
    If ( @( $lines.Date ) -notcontains $yesterday ) {
        $line = [Ordered]@{ Date = $yesterday }
        foreach ( $column in $Columns ) {
            $line[$column] = "0"
        }
        $lines += [PSCustomObject]$line
    }

    $lines | Export-Csv -Path $CsvFile -Delimiter ";" -Encoding UTF8 -NoTypeInformation -Append
    "Appended $( $lines.Count ) day(s) to '$( $CsvFile )', $( $yesterday ): $( ( $Columns | ForEach-Object { "$( $_ ) $( $lines[-1].$_ )" } ) -join ', ' )"

}
