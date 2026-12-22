


function Merge-Hashtable {

    <#
    .SYNOPSIS
        This function merges two hashtables into one. It uses the "Left" one as the kind of master and extends it with "Right"

    .DESCRIPTION
        Apteco PS Modules - PowerShell merge hashtables

        The function uses the "Left" one as the kind of master and extends it with "Right"
        This runs recursively through the hashtable and merges all values
        By default, keys in "Left" get overwritten, but with the flag "AddKeysFromRight"
        it also adds key from the right one
        add the -verbose flag if you want to know more whats about to happen

        The result has the type of "Left": a [hashtable] gives a [hashtable], an [ordered] dictionary
        gives an [ordered] dictionary and keeps the key order of left (keys added from right come last)

        A nested hashtable or PSCustomObject that is filled on the left side is kept when the value on the
        right side is empty or $null, also without any merge flag

        The result is a new top level object, but values that are not merged are the same objects as in
        the input (no deep copy). Changing a nested value of the result also changes it in "Left" or "Right"

    .PARAMETER Left
        Master Hashtable that is the base and where values are getting replaced from right

    .PARAMETER Right
        Those values will be added into the left one

    .PARAMETER AddKeysFromRight
        Add key from right to left, otherwise not matching keys from right will be ignored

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

        $left = [hashtable]@{
            "firstname" = "Florian"
            "lastname" = "Friedrichs"
        }

        $right = [hashtable]@{
            "lastname" = "von Bracht"
            "Street" = "Schaumainkai 87"
        }

        Merge-Hashtable -Left $left -right $right

        results to

        Name                           Value
        ----                           -----
        lastname                       von Bracht
        firstname                      Florian

        So it replaces all values on left with the ones from right

    .EXAMPLE
        $left = [hashtable]@{
            "firstname" = "Florian"
            "lastname" = "Friedrichs"
        }

        $right = [hashtable]@{
            "lastname" = "von Bracht"
            "Street" = "Schaumainkai 87"
        }

        Merge-Hashtable -Left $left -right $right -AddKeysFromRight

        results to

        Name                           Value
        ----                           -----
        Street                         Schaumainkai 87
        lastname                       von Bracht
        firstname                      Florian

        So it adds key from right to left that are not existing in left

    .EXAMPLE
        $left = [hashtable]@{
            "firstname" = "Florian"
            "lastname" = "Friedrichs"
            "address" = [hashtable]@{
                "Street" = "Schaumainkai 87"
            }
        }

        $right = [hashtable]@{
            "lastname" = "von Bracht"
            "Street" = "Schaumainkai 87"
            "address" = [hashtable]@{
                "Postcode" = 60596
            }
        }

        Merge-Hashtable -Left $left -right $right

        results to

        Name                           Value
        ----                           -----
        lastname                       von Bracht
        address                        {[Postcode, 60596]}
        firstname                      Florian

        So it replaces the hashtable from left with the one from right. Using the -MergeHashtables flag will merge
        the child hashtables as well

    .EXAMPLE
        $left = [hashtable]@{
            "firstname" = "Florian"
            "lastname" = "Friedrichs"
            "address" = [hashtable]@{
                "Street" = "Schaumainkai 87"
            }
        }

        $right = [hashtable]@{
            "lastname" = "von Bracht"
            "Street" = "Schaumainkai 87"
            "address" = [hashtable]@{
                "Street" = "Kaiserstraße 35"
                "Postcode" = 60596
            }
        }

        $h = Merge-Hashtable -Left $left -right $right -MergeHashtables

        So it replaces the also nested hashtables from left with the one from right. Using the -AddKeysFromRight flag will
        add keys from right to left, also in nested hashtables

        It results to

        Name                           Value
        ----                           -----
        lastname                       von Bracht
        address                        {[Street, Kaiserstraße 35]}
        firstname                      Florian

    .EXAMPLE
        $left = [hashtable]@{
            "firstname" = "Florian"
            "lastname" = "Friedrichs"
            "address" = [hashtable]@{
                "Street" = "Schaumainkai 87"
            }
        }

        $right = [hashtable]@{
            "lastname" = "von Bracht"
            "Street" = "Schaumainkai 87"
            "address" = [hashtable]@{
                "Street" = "Kaiserstraße 35"
                "Postcode" = 60596
            }
        }

        Merge-Hashtable -Left $left -right $right -MergeHashtables -AddKeysFromRight

        will result to

        Name                           Value
        ----                           -----
        Street                         Schaumainkai 87
        lastname                       von Bracht
        address                        {[Postcode, 60596], [Street, Kaiserstraße 35]}
        firstname                      Florian

    .INPUTS
        Hashtable or [ordered] dictionary

    .OUTPUTS
        Hashtable or [ordered] dictionary, same type as Left

    .NOTES
        Author:  florian.von.bracht@apteco.de

    #>


    [CmdletBinding()]
    [OutputType([hashtable], [System.Collections.Specialized.OrderedDictionary])]
    param (
         [Parameter(Mandatory=$true,ValueFromPipeline)][System.Collections.IDictionary]$Left
        ,[Parameter(Mandatory=$true)][System.Collections.IDictionary]$Right
        ,[Parameter(Mandatory=$false)][Switch]$AddKeysFromRight = $false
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

        # The result keeps the type of left, so [ordered] keeps its key order
        If ( $Left -is [System.Collections.Specialized.OrderedDictionary] ) {
            $joined = [ordered]@{}
        } else {
            $joined = [hashtable]@{}
        }

        foreach ( $key in @( $Left.Keys ) ) {

            # Keys only on the left side are taken as they are
            If ( -not $Right.Contains($key) ) {
                $joined[$key] = $Left[$key]
                Write-Verbose "Add '$( $key )' from left side"
                continue
            }

            # Keys on both sides get overwritten or merged
            $l = $Left[$key]
            $r = $Right[$key]
            $countLeft = & $countOf $l
            $countRight = & $countOf $r

            If ( $MergeHashtables -eq $true -and $l -is [System.Collections.IDictionary] -and $r -is [System.Collections.IDictionary] -and $countRight -gt 0 ) {

                Write-Verbose "Merging hashtables from '$( $key )'"

                # Recursively call this function, if it is nested hashtable
                $params = [Hashtable]@{
                    "Left" = $l
                    "Right" = $r
                    "AddKeysFromRight" = $AddKeysFromRight
                    "MergePSCustomObjects" = $MergePSCustomObjects
                    "MergeArrays" = $MergeArrays
                    "MergeHashtables" = $MergeHashtables
                }
                $value = Merge-Hashtable @params

            } elseif ( $MergePSCustomObjects -eq $true -and ( $l -is [System.Management.Automation.PSCustomObject] -or $l -is [System.Collections.Specialized.OrderedDictionary] ) -and ( $r -is [System.Management.Automation.PSCustomObject] -or $r -is [System.Collections.Specialized.OrderedDictionary] ) -and $countRight -gt 0 ) {

                Write-Verbose "Going recursively into '$( $key )'"

                # Check if we have all dependencies available. Get-InstalledModule only knows about
                # PowerShellGet-installed modules, so it misses a MergePSCustomObject that is merely
                # imported into the session (e.g. from a local path) -- Get-Module catches both cases
                If ( -not ( Get-Module -Name "MergePSCustomObject" ) -and -not ( Get-Module -Name "MergePSCustomObject" -ListAvailable ) )
                {
                    Write-Warning "You need to install the module 'MergePSCustomObject' to use this feature"
                    Write-Warning "Install-Module -Name MergePSCustomObject"
                    Write-Warning "https://www.powershellgallery.com/packages/MergePSCustomObject"
                    throw "Please install 'MergePSCustomObject'"
                }

                # Recursively call this function, if it is nested ps custom
                $params = [Hashtable]@{
                    "Left" = [PSCustomObject]$l
                    "Right" = [PSCustomObject]$r
                    "AddPropertiesFromRight" = $AddKeysFromRight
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

        # Now check if we can add more keys
        If ( $AddKeysFromRight -eq $true ) {
            foreach ( $key in @( $Right.Keys ) ) {
                If ( -not $joined.Contains($key) ) {
                    $joined[$key] = $Right[$key]
                    Write-Verbose "Add '$( $key )' from right side"
                }
            }
        }

        # return
        $joined

    }

}
