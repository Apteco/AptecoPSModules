function Invoke-NotificationRequest {

    # The one place that talks to the services. Non-2xx answers throw.
    [CmdletBinding()]
    param (
         [Parameter(Mandatory=$true)][String]$Uri
        ,[Parameter(Mandatory=$false)]$Body
        ,[Parameter(Mandatory=$false)][String]$Method = "Post"
        ,[Parameter(Mandatory=$false)][Hashtable]$Headers = @{}
        ,[Parameter(Mandatory=$false)][Int]$TimeoutSec = 60
        ,[Parameter(Mandatory=$false)][Switch]$Raw          # return the answer as text instead of parsing it
    )

    process {

        $request = @{
            "Uri" = $Uri
            "Method" = $Method
            "Headers" = $Headers
            "TimeoutSec" = $TimeoutSec
        }

        If ( $null -ne $Body ) {
            $request.Body = ConvertTo-Json -InputObject $Body -Depth 99
            # Without the charset, Windows PowerShell 5.1 breaks umlauts
            $request.ContentType = "application/json; charset=utf-8"
        }

        If ( $Raw ) {
            ( Invoke-WebRequest @request -UseBasicParsing ).Content
        } else {
            Invoke-RestMethod @request
        }

    }

}
