function Send-GroupNotification {

    [CmdletBinding()]
    param (

         [Parameter(Mandatory = $true)]
         [String]$Name        # Give the channel a name, this is the "identifier for this channel"

        ,[Parameter(Mandatory = $true)]
         [String]$Message     # Main message to send

        ,[Parameter(Mandatory = $false)]
         [String]$Subject    # Used for teams and email

        ,[Parameter(Mandatory = $false)]
         [String[]]$Attachment = @()    # Files to attach, only sent by channels that support it (email, mock)

    )

    process {

        $group = Get-NotificationGroups | Where-Object { $_.Name -eq $Name }

        # Check
        if ( $group.count -eq 0 ) {
            throw "Group $( $Name ) does not exist"
        } elseif ( $group.count -gt 1 ) {
            throw "More than 1 group $( $Name ) with this name"
        }

        $targets = Get-NotificationTargets | where-object { $_.MemberOf -contains $group.GroupId }

        If ( @( $targets ).Count -eq 0 ) {
            throw "Group '$( $Name )' has no targets, nothing was sent"
        }

        # Email and Teams need a subject
        If ( [String]::IsNullOrEmpty($Subject) ) {
            $Subject = $Name
        }

        # Send a message to each target
        # Every channel type is expected to expose a "Send-<Type>Notification" function.
        # Which of the candidate arguments below actually get passed is derived from that
        # function's own parameter list, so new channel types plug in here automatically.
        # A target that fails does not keep the others from being informed, all failures are thrown at the end.
        $failed = [System.Collections.Generic.List[String]]::new()
        foreach ( $target in $targets ) {

            try {

                # The function for email is the only one not named after its channel type
                $commandName = If ( "$( $target.type )" -eq "Email" ) { "Send-MailNotification" } else { "Send-$( $target.type )Notification" }
                $command = Get-Command -Name $commandName -CommandType Function -ErrorAction SilentlyContinue

                If ( $null -eq $command ) {
                    throw "No notification function found for channel type '$( $target.type )' (expected '$( $commandName )')"
                }

                $candidateArgs = [Ordered]@{
                    "Name" = $target.Name
                    "Target" = $target.targetname
                    "Text" = $Message
                    "Subject" = $Subject
                    "Title" = $Subject
                }

                $callArgs = @{}
                foreach ( $key in $candidateArgs.Keys ) {
                    If ( $command.Parameters.ContainsKey($key) -and [String]::IsNullOrEmpty($candidateArgs[$key]) -eq $false ) {
                        $callArgs[$key] = $candidateArgs[$key]
                    }
                }

                If ( $Attachment.Count -gt 0 ) {
                    If ( $command.Parameters.ContainsKey("Attachment") ) {
                        $callArgs["Attachment"] = $Attachment
                    } else {
                        Write-Verbose "Channel '$( $target.Name )' ($( $target.type )) cannot send attachments, sending the message without them"
                    }
                }

                & $commandName @callArgs

            } catch {
                $failed.Add("$( $target.Name ) ($( $target.type )): $( $_.Exception.Message )")
            }

        }

        If ( $failed.Count -gt 0 ) {
            throw "$( $failed.Count ) of $( @( $targets ).Count ) target(s) of group '$( $Name )' failed: $( $failed -join '; ' )"
        }

    }

}