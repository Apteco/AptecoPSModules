
function Merge-PSCustomObject {


    <#
    .SYNOPSIS
        This function merges two PSCustomObjects into one. It uses the "Left" one as the kind of master and extends it with "Right"

    .DESCRIPTION
        Apteco PS Modules - PowerShell merge PSCustomObject

        The function uses the "Left" one as the kind of master and extends it with "Right"
        This runs recursively through the PSCustomObject and merges all values
        By default, properties in "Left" get overwritten, but with the flag "AddPropertiesFromRight"
        it also adds properties from the right one
        add the -verbose flag if you want to know more whats about to happen

        The result keeps the property order of left, properties added from right come last

        A nested hashtable or PSCustomObject that is filled on the left side is kept when the value on the
        right side is empty or $null, also without any merge flag

        The result is a new top level object, but values that are not merged are the same objects as in
        the input (no deep copy). Changing a nested value of the result also changes it in "Left" or "Right"

    .PARAMETER Left
        Master PSCustomObject that is the base and where values are getting replaced from right

    .PARAMETER Right
        Those values will be added into the left one

    .PARAMETER AddPropertiesFromRight
        Add properties from right to left, otherwise not matching properties from right will be ignored

    .PARAMETER MergePSCustomObjects
        PSCustomObjects with the same name would be overwritten by default. Use this flag to merge them
        This also merges an [ordered] dictionary with a PSCustomObject, the result is a PSCustomObject

    .PARAMETER MergeArrays
        Arrays and ArrayLists with the same name would be overwritten by default. Use this flag to merge them.
        The merge keeps the order of left, then appends the items of right that are not in it yet.
        Duplicates are removed by .NET equality: strings are case sensitive, numbers of different types
        (like [int] 1 and [long] 1) are different, and hashtables/PSCustomObjects are only equal to themselves,
        so two different objects are both kept. The result is an ArrayList if left is one, otherwise an array

    .PARAMETER MergeHashtables
        Hashtables and [ordered] dictionaries with the same name would be overwritten by default. Use this flag to merge them

    .EXAMPLE
        $left = [PSCustomObject]@{
            "firstname" = "Florian"
            "lastname" = "Friedrichs"
        }

        $right = [PSCustomObject]@{
            "lastname" = "von Bracht"
            "Street" = "Schaumainkai 87"
        }

        Merge-PSCustomObject -Left $left -right $right

        results to

        firstname lastname
        --------- --------
        Florian   von Bracht

        So it replaces all values on left with the ones from right

    .EXAMPLE
        $left = [PSCustomObject]@{
            "firstname" = "Florian"
            "lastname" = "Friedrichs"
        }

        $right = [PSCustomObject]@{
            "lastname" = "von Bracht"
            "Street" = "Schaumainkai 87"
        }

        Merge-PSCustomObject -Left $left -right $right -AddPropertiesFromRight

        results to

        firstname lastname   Street
        --------- --------   ------
        Florian   von Bracht Schaumainkai 87

        So it adds properties from right to left that are not existing in left

    .EXAMPLE
        $left = [PSCustomObject]@{
            "firstname" = "Florian"
            "lastname" = "Friedrichs"
            "address" = [PSCustomObject]@{
                "Street" = "Schaumainkai 87"
            }
        }

        $right = [PSCustomObject]@{
            "lastname" = "von Bracht"
            "Street" = "Schaumainkai 87"
            "address" = [PSCustomObject]@{
                "Postcode" = 60596
            }
        }

        Merge-PSCustomObject -Left $left -right $right

        results to

        firstname lastname   address
        --------- --------   -------
        Florian   von Bracht @{Postcode=60596}


        So it replaces the PSCustomObject from left with the one from right.
        Using the `-MergePSCustomObjects` flag will merge the child PSCustomObject as well

    .EXAMPLE
        $left = [PSCustomObject]@{
            "firstname" = "Florian"
            "lastname" = "Friedrichs"
            "address" = [PSCustomObject]@{
                "Street" = "Schaumainkai 87"
            }
        }

        $right = [PSCustomObject]@{
            "lastname" = "von Bracht"
            "Street" = "Schaumainkai 87"
            "address" = [PSCustomObject]@{
                "Street" = "Kaiserstraße 35"
                "Postcode" = 60596
            }
        }

        Merge-PSCustomObject -Left $left -right $right -MergePSCustomObjects

        So it replaces the also nested PSCustomObjects from left with the one from right.
        Using the `-AddPropertiesFromRight` flag will add properties from right to left, also in nested PSCustomObjects

        It results to

        firstname lastname   address
        --------- --------   -------
        Florian   von Bracht @{Street=Kaiserstraße 35}

    .EXAMPLE
        $left = [PSCustomObject]@{
            "firstname" = "Florian"
            "lastname" = "Friedrichs"
            "address" = [PSCustomObject]@{
                "Street" = "Schaumainkai 87"
            }
        }

        $right = [PSCustomObject]@{
            "lastname" = "von Bracht"
            "Street" = "Schaumainkai 87"
            "address" = [PSCustomObject]@{
                "Street" = "Kaiserstraße 35"
                "Postcode" = 60596
            }
        }

        Merge-PSCustomObject -Left $left -right $right -MergePSCustomObjects -AddPropertiesFromRight


        will result to

        firstname lastname   address                                   Street
        --------- --------   -------                                   ------
        Florian   von Bracht @{Street=Kaiserstraße 35; Postcode=60596} Schaumainkai 87

    .INPUTS
        PSCustomObject

    .OUTPUTS
        PSCustomObject

    .NOTES
        Author:  florian.von.bracht@apteco.de

    #>

    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param (
         [Parameter(Mandatory=$true,ValueFromPipeline)][PSCustomObject]$Left
        ,[Parameter(Mandatory=$true)][PSCustomObject]$Right
        ,[Parameter(Mandatory=$false)][Switch]$AddPropertiesFromRight = $false
        ,[Parameter(Mandatory=$false)][Switch]$MergePSCustomObjects = $false
        ,[Parameter(Mandatory=$false)][Switch]$MergeArrays = $false
        ,[Parameter(Mandatory=$false)][Switch]$MergeHashtables = $false
    )

    process {

        # Number of entries of a nested PSCustomObject or dictionary, 0 for anything else
        $countOf = {
            param( $value )
            If ( $value -is [System.Management.Automation.PSCustomObject] ) {
                @( $value.PSObject.Properties | Where-Object { $_.MemberType -eq "NoteProperty" } ).Count
            } elseif ( $value -is [System.Collections.IDictionary] ) {
                $value.Count
            } else {
                0
            }
        }

        # Collect into an ordered dictionary, so the result keeps the property order of left
        $joined = [ordered]@{}

        foreach ( $prop in @( $Left.PSObject.Properties ) ) {

            $key = $prop.Name
            $rightProp = $Right.PSObject.Properties[$key]

            # Properties only on the left side are taken as they are
            If ( $null -eq $rightProp ) {
                $joined[$key] = $prop.Value
                Write-Verbose "Add '$( $key )' from left side"
                continue
            }

            # Properties on both sides get overwritten or merged
            $l = $prop.Value
            $r = $rightProp.Value
            $countLeft = & $countOf $l
            $countRight = & $countOf $r

            If ( $MergeHashtables -eq $true -and $l -is [System.Collections.IDictionary] -and $r -is [System.Collections.IDictionary] -and $countRight -gt 0 ) {

                Write-Verbose "Merging hashtables from '$( $key )'"

                # Check if we have all dependencies available. Get-InstalledModule only knows about
                # PowerShellGet-installed modules, so it misses a MergeHashtable that is merely
                # imported into the session (e.g. from a local path) -- Get-Module catches both cases
                If ( -not ( Get-Module -Name "MergeHashtable" ) -and -not ( Get-Module -Name "MergeHashtable" -ListAvailable ) )
                {
                    Write-Warning "You need to install the module 'MergeHashtable' to use this feature"
                    Write-Warning "Install-Module -Name MergeHashtable"
                    Write-Warning "https://www.powershellgallery.com/packages/MergeHashtable"
                    throw "Please install 'MergeHashtable'"
                }

                # Recursively call this function, if it is nested hashtable
                $params = [Hashtable]@{
                    "Left" = $l
                    "Right" = $r
                    "AddKeysFromRight" = $AddPropertiesFromRight
                    "MergePSCustomObjects" = $MergePSCustomObjects
                    "MergeArrays" = $MergeArrays
                    "MergeHashtables" = $MergeHashtables
                }
                $value = Merge-Hashtable @params

            } elseif ( $MergePSCustomObjects -eq $true -and ( $l -is [System.Management.Automation.PSCustomObject] -or $l -is [System.Collections.Specialized.OrderedDictionary] ) -and ( $r -is [System.Management.Automation.PSCustomObject] -or $r -is [System.Collections.Specialized.OrderedDictionary] ) -and $countRight -gt 0 ) {

                Write-Verbose "Going recursively into '$( $key )'"

                # Recursively call this function, if it is nested ps custom
                $params = [Hashtable]@{
                    "Left" = [PSCustomObject]$l
                    "Right" = [PSCustomObject]$r
                    "AddPropertiesFromRight" = $AddPropertiesFromRight
                    "MergePSCustomObjects" = $MergePSCustomObjects
                    "MergeArrays" = $MergeArrays
                    "MergeHashtables" = $MergeHashtables
                }
                $value = Merge-PSCustomObject @params

            } elseif ( $MergeArrays -eq $true -and $l -is [System.Collections.IList] -and $r -is [System.Collections.IList] ) {

                Write-Verbose "Merging arrays from '$( $key )'"

                # Ordered union: left first, then new items from right. @() keeps it an array even for 0 or 1 items
                $seen = [System.Collections.Generic.HashSet[object]]::new()
                $value = @( foreach ( $item in @( $l ) + @( $r ) ) { If ( $seen.Add($item) ) { $item } } )
                If ( $l -is [System.Collections.ArrayList] ) {
                    $value = [System.Collections.ArrayList]$value
                }

            } elseif ( $countLeft -gt 0 -and $countRight -eq 0 ) {

                # Keep a filled nested object from left when right is empty or $null
                $value = $l
                Write-Verbose "Keep '$( $key )' from left side, right side is empty"

            } else {

                # just overwrite existing values if datatypes of attribute are different or no merging is wished
                $value = $r
                Write-Verbose "Overwrite '$( $key )' with value from right side"

            }

            $joined[$key] = $value

        }

        # Now check if we can add more properties
        If ( $AddPropertiesFromRight -eq $true ) {
            foreach ( $prop in @( $Right.PSObject.Properties ) ) {
                If ( -not $joined.Contains($prop.Name) ) {
                    $joined[$prop.Name] = $prop.Value
                    Write-Verbose "Add '$( $prop.Name )' from right side"
                }
            }
        }

        # return
        [PSCustomObject]$joined

    }

}

