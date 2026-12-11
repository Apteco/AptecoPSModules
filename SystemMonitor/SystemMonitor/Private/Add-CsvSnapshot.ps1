function Add-CsvSnapshot {

    # Appends the rows as today's snapshot: Date;<Columns>, numbers culture independent (1.5, not 1,5)
    # Only one snapshot per day: when the csv already ends with today, nothing is appended

    [CmdletBinding()]
    param(
         [Parameter(Mandatory=$true)][String]$CsvFile
        ,[Parameter(Mandatory=$true)][String[]]$Columns
        ,[Parameter(Mandatory=$false)][Object[]]$Rows = @()
    )

    $today = [DateTime]::Today.ToString("yyyy-MM-dd")
    $invariant = [System.Globalization.CultureInfo]::InvariantCulture

    If ( Test-Path -Path $CsvFile ) {
        If ( ( Get-Content -Path $CsvFile -Tail 1 -Encoding UTF8 ) -like "`"$( $today )`"*" ) {
            "'$( $CsvFile )' already has the snapshot of $( $today )"
            return
        }
    } else {
        [void](New-Item -Path (Split-Path -Path $CsvFile -Parent) -ItemType Directory -Force)
    }

    $lines = @( $Rows | ForEach-Object {
        $row = $_
        $line = [Ordered]@{ Date = $today }
        foreach ( $column in $Columns ) {
            $line[$column] = [System.Convert]::ToString($row.$column, $invariant)
        }
        [PSCustomObject]$line
    } )

    If ( $lines.Count -gt 0 ) {
        $lines | Export-Csv -Path $CsvFile -Delimiter ";" -Encoding UTF8 -NoTypeInformation -Append
    }
    "Appended $( $lines.Count ) row(s) to '$( $CsvFile )'"

}
