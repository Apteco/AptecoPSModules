Function Add-AdditionalLogfile {

    [cmdletbinding()]
    param(
       [Parameter(Mandatory=$true)]
       [String]$Path

       ,[Parameter(Mandatory=$false)]
       [String]$Name = ""
    )

    Begin {
        
        # Testing the path
        If ( ( Test-Path -Path $Path -IsValid ) -eq $false ) {
            Write-Error -Message "The path '$( $Path )' is invalid."
            throw "The path '$( $Path )' is invalid."
        }

        # If Name is empty, use the first free Textfile_<n>, so a removed entry cannot cause duplicate names
        If ( [String]::IsNullOrWhiteSpace( $Name ) ) {
            $i = 1
            while ( @( $Script:additionalLogs.Name ) -contains "Textfile_$( $i )" ) { $i++ }
            $Name = "Textfile_$( $i )"
        }

    }

    Process {
        $Script:additionalLogs.Add( [PSCustomObject]@{
            "Type" = "textfile"
            "Name" = $Name
            "Options" = [PSCustomObject]@{
                "Path" = $Path
            }
        } ) | Out-Null
        Write-Verbose -Message "Added additional textfile to '$( $Path )' with name '$( $Name )'"
    }

}