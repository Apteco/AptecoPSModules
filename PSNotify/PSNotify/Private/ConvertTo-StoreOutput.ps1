function ConvertTo-StoreOutput {

    # What the Get- functions show: a copy with real dates and without the channel definition (secrets)
    [CmdletBinding()]
    param (
         [Parameter(Mandatory=$true, ValueFromPipeline=$true)][PSCustomObject]$InputObject
        ,[Parameter(Mandatory=$false)][Switch]$IncludeDefinition
    )

    process {

        $output = [Ordered]@{}
        foreach ( $property in $InputObject.PSObject.Properties ) {
            If ( $property.Name -eq "Definition" -and -not $IncludeDefinition ) {
                continue
            }
            $value = $property.Value
            If ( $property.Name -in "DateAdded", "DateModified" ) {
                $value = [datetime]::ParseExact($value, "yyyyMMddHHmmss", [cultureinfo]::InvariantCulture)
            }
            $output[$property.Name] = $value
        }
        [PSCustomObject]$output

    }

}
