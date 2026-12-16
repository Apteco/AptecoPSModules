

# Quickstart

```PowerShell
# Check your executionpolicy: https:/go.microsoft.com/fwlink/?LinkID=135170
Get-ExecutionPolicy

# Either set it to Bypass to generally allow scripts for current user
Set-ExecutionPolicy -ExecutionPolicy Bypass -Scope CurrentUser
# or
Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser

# Then install this module and other dependencies
install-script install-dependencies
install-module writelog, ImportDependency
Install-Dependencies -module PSNotify

# Then you can import the module and it will tell you the path for your channel store, when using -verbose flag
Import-Module PSNotify -Verbose
```

This will install the module. After installation there will be an automatic "store" file created in the current user account. Then you can add different channels to that module.

By default the store (channels/groups/settings) and any downloaded libs (e.g. MailKit) are kept under `%LOCALAPPDATA%\AptecoPSModules\PSNotify`. If you want to redirect that, e.g. to run isolated instances side by side or for tests, set `$env:PSNOTIFY_HOME` to a different folder **before** importing the module:

```PowerShell
$env:PSNOTIFY_HOME = "C:\temp\PSNotifyInstance2"
Import-Module PSNotify -Verbose
```

When you have problems with the installation, please add the script folder in your session first. This can be done via

```PowerShell
$scriptPath = @( [System.Environment]::GetEnvironmentVariable("Path") -split ";" ) + @(
    "$( [System.Environment]::GetEnvironmentVariable("ProgramFiles") )\WindowsPowerShell\Scripts"
    "$( [System.Environment]::GetEnvironmentVariable("ProgramFiles(x86)") )\WindowsPowerShell\Scripts"
    "$( [System.Environment]::GetEnvironmentVariable("USERPROFILE") )\Documents\WindowsPowerShell\Scripts"
)
$Env:Path = ( $scriptPath | Sort-Object -unique ) -join ";"
```

A "channel" is something like `Teams|Slack|Email|Telegram|Webhook|Mock`. A target specifies a defined #channel in slack or a chat in telegram. A group is a combination of different targets

# Telegram

## Pre-Requisites

1. Go to the @Botfather Account 
1. Create a new bot with `/newbot` and follow the steps like giving it a name `PSNotify` and a username `PSNotifBot`. You are completely free with this naming. The username must be unique in Telegram, so this can take a moment to find a free one.
1. After that you are getting the token that you will need. To get your token, it is easier with [https://desktop.telegram.org/](Telegram Desktop) or [https://web.telegram.org/k/](Telegram Web)
    1. Optionally you can define a password for the bot via `/p password`
1. Then click in the same message on the link for the bot and you can chat with it. This module is not intended to receive something, so only broadcasting messages for now. If you want to use a group with colleagues, just create a new group and add your bot.

## Add channel to PSNotify

Add the channel now to this module

```PowerShell
Import-Module PSNotify
Add-TelegramChannel -Name "MyNewChannel" -Token "tokenfromtelegram"
Add-TelegramTarget -Name "MyNewChannel" -TargetName "MyNewTarget"

# Send two messages - One with notification, another one without notification
Send-TelegramNotification -Name "MyNewChannel" -Target "MyNewTarget" -Text "Hello World"
Send-TelegramNotification -Name "MyNewChannel" -Target "MyNewTarget" -Text "Hello World" -DisableNotification
```

More telegram specific commands

```PowerShell
Get-TelegramMe -Name "MyNewChannel"
Get-TelegramUpdates -Name "MyNewChannel"
```

## Add a target to a notification group

A notification group combines multiple channels/targets together. It needs to be created first

```PowerShell
Add-NotificationGroup -Name "MyNewGroup"
```

Then add already existing targets to your group. In the end it is a reference to your channel/target

```PowerShell
Add-NotificationGroupTarget -Group "MyNewGroup" -Channel "MyNewChannel" -Target "MyNewTarget"
```

## Send a message to a notification group

```PowerShell
Send-GroupNotification -Name "MyNewGroup" -Message "Hello world"

# Teams and email need a subject, too. Attachments are sent to the email targets, the others get the message without them
Send-GroupNotification -Name "MyNewGroup" -Subject "Build finished" -Message "Hello world" -Attachment "C:\temp\build.log"
```

All targets are tried, even when one of them fails. The failed ones are thrown as one error at the end.

## Notes

This should allow you to wait in PowerShell until someone has written a message directly to the bot or a group and choose that message. From that message we get the chat_id, which is needed for conversations.
This module should be able to handle multiple chat_ids via a virtual group, maybe with different channels.

# Teams

## Pre-Requisites

PSNotify sends to Teams through a webhook of the **Workflows** app, which can post into a channel or into a chat. The older `Incoming Webhook` connectors (`...webhook.office.com...`) were [retired by Microsoft in May 2026](https://devblogs.microsoft.com/microsoft365dev/retirement-of-office-365-connectors-within-microsoft-teams/).

1. Open the `Workflows` app in Teams and search for `webhook`
1. Choose `Send webhook alerts to a chat` or `Send webhook alerts to a channel`. The variants "from specific people" and "from people in an org" need a sign-in, which PSNotify does not support
1. Choose the chat or the team and channel, create the workflow and copy its webhook url

More details: [Send messages in Teams using incoming webhooks](https://support.microsoft.com/en-us/teams/apps-service/create-incoming-webhooks-with-workflows-for-microsoft-teams)

Good to know:

- The workflow belongs to the user who created it. Add a co-owner, so it keeps working when that user leaves
- The url contains the key to post messages, so treat it like a password. PSNotify stores it encrypted
- `Workflows` only confirms that it received the message. When nothing shows up in Teams, look into the run history of the workflow
- Files cannot be attached, and texts over 10,000 characters are shortened, because Teams refuses messages over 28 KB

## Add channel to PSNotify

Add the channel now to this module

```PowerShell
Import-Module PSNotify
Add-TeamsChannel -Name "MyNewTeamsChannel" -Webhook "https://...the url copied from the workflow..."

# To replace the url of an older connector: Remove-TeamsChannel, Add-TeamsChannel and Add-NotificationGroupTarget again

Send-TeamsNotification -Name "MyNewTeamsChannel" -Title "Great title!" -Text "Hello World"
```

To show all channels, use the command `Get-NotificationChannels`



# Slack

## Pre-Requisites

1. Follow the pretty good explanations here, create an app there: https://api.slack.com/tutorials/tracks/getting-a-token
1. After creating the app it directs you back to that link and attached the app id similar to here: https://api.slack.com/tutorials/tracks/getting-a-token?app_id_from_manifest=Z05XXXXXXXX
1. When you scroll down to Step 1 on that page, tadaa.... there is the token you can use now in this module. It is easy like that!


## Add channel to PSNotify

Add the channel now to this module

```PowerShell
Import-Module PSNotify
Add-SlackChannel -Name "MyNewSlackChannel" -Token "xoxb-not-a-real-token-this-will-not-work"
Add-SlackTarget -Name "MyNewSlackChannel" -TargetName "MyNewSlackTarget"


Send-SlackNotification -Name "MyNewSlackChannel" -Target "MyNewSlackTarget" -Text "Hello World"
```

There will be some misunderstanding with the terminology. A target in this module is a Slack channel.

More Slack specific commands

```PowerShell
Get-SlackConversations -Name "MyNewSlackChannel"
```


# Email

## Pre-Requisites

To make this happen, we need `MailKitLite` and `MimeKitLite` first. You can install it with

```PowerShell
Install-MailKit -Verbose
```

This will automatically install it into `%LOCALAPPDATA%\AptecoPSModules\PSNotify\lib`. As this loads also all dependencies, this can be something around 80MB. When you are sure you only need MailKit and MimeKit, then you can manually delete all other packages in that folder. This can also improve performance.

CAUTION: MimeKitLite currently only loads properly with `pwsh` (PowerShell Core). If some messages invole email, you should only use that from `pwsh` and as long as it is installed, you can also start it from WindowsPowerShell 5.1 Desktop like this one liner:

```PowerShell
pwsh -command { import-module PSNotify; Send-Mailnotification -Name "awsmail" -Target "TestTarget" -Subject "Hello World" -Text "I am done!" }
```


## Add channel to PSNotify


Add the channel now to this module

```PowerShell
Import-Module PSNotify

$emailParams = [Hashtable]@{
    "Name" = "example" # TODO rename this entry
    "From" = "sender@example.com"
    "Username" = "sender@example.com"
    "Password" = "acbdefg" # TODO remove this!
    "Host" = "smtp.ionos.de"
    "Port" = 465
    "UseSSL" = $true
}

# Add the email channel with the parameters above
# Note: The @ is correct!
Add-EmailChannel @emailParams

# Now add targets, which is a group of receivers. The -Name parameter refers to the channel name
Add-EmailTarget -Name "example" -TargetName "Email1" -Receivers "florian.von.bracht@apteco.de", "user@example.com" # TODO rename this entry

# And send an email
Send-Mailnotification -Name ionos -Target Email1 -Subject "Achtung Test!" -Text "Beware of the text"

# Or if you want to attach files, just to something like this
Send-Mailnotification -Name ionos -Target Email1 -Subject "Achtung Test!" -Text "Beware of the text" -Attachment @("C:\temp\abc.log","C:\temp\xyz.log")
```

## Example for sending attachments via Windows PowerShell 5.1 Desktop

Here is a more advanced example with logs that need to be attached:

```PowerShell
# Send a status email after upload
$attachments = [Array]@( ( Get-ChildItem -Path "C:\temp\UploadLog" -Recurse | Where-Object { $_.Name -like "*$( $processId )*" } ).FullName )
If ($attachments.Count -gt 0) {
    $sendMailScriptBlock = [ScriptBlock]{

        param(
            $attach
        )

        Set-Location -Path "C:\FastStats\Scripts\PSNotify"
        import-module PSNotify

        $mailArgs = [Hashtable]@{
            "Name" = "awsmail"
            "Target" = "TestTarget"
            "Subject" = "[Apteco] Salesforce Upload Status"
            "Text" = "Attached you will find the logs"
            "Attachment" = $attach
        }
        Send-Mailnotification @mailArgs

    }
    pwsh -command $sendMailScriptBlock -args (,$attachments)
}
```

# Webhook

Generic channel for any endpoint that accepts an HTTP POST with a JSON body, e.g. n8n, Zapier, Make, or your own API.

## Add channel to PSNotify

```PowerShell
Import-Module PSNotify
Add-WebhookChannel -Name "MyNewWebhookChannel" -Url "https://example.com/hooks/abc123"

Send-WebhookNotification -Name "MyNewWebhookChannel" -Title "Great title!" -Text "Hello World"
```

By default this posts `{ "title": ..., "text": ... }`. If the receiving endpoint expects a different JSON shape, pass your own payload with `-Body` instead:

```PowerShell
Send-WebhookNotification -Name "MyNewWebhookChannel" -Text "Hello World" -Body ([PSCustomObject]@{ "event" = "build.finished"; "status" = "ok" })
```

# Mock

A local channel for testing pipelines that trigger notifications, without needing real credentials or hitting any external service. Every call to `Send-MockNotification` writes one JSON file into the configured folder instead of sending anything.

## Add channel to PSNotify

```PowerShell
Import-Module PSNotify
Add-MockChannel -Name "MyNewMockChannel" -Folder "C:\temp\mock-notifications"

Send-MockNotification -Name "MyNewMockChannel" -Title "Great title!" -Text "Hello World"
```

# FAQ

## Using PSNotify with Teams in Apteco FastStats Designer

If you want to get an update, e.g. if a build starts or is finished, you could simply enter something like this in the arguments

```
 -Command "Import-Module PSNotify; Send-TeamsNotification -Name 'CRM Notifications' -Title '[CRM] Designer' -Text 'Updated SCV successfully'"
```

So it looks like this:

![grafik](https://github.com/Apteco/AptecoPSModules/assets/14135678/f0e40664-85d8-4392-b8a4-cba519d0ca73)

## Getting notified when a line with a keyword appears

So if you have log files and want to scan all new lines for some keywords and then got notified, you can see it is pretty easy like in this video



https://github.com/Apteco/AptecoPSModules/assets/14135678/858bb92c-7c23-4988-acfd-c8a5fad86f9c



## Reading messages from Telegram

There is also a use case to use this module to receive commands via Telegram and do something with it. The code from the video below can be found here.



https://github.com/Apteco/AptecoPSModules/assets/14135678/c431d908-fcdb-42e2-be76-e1956462d6b2



```PowerShell
$updateId = 0
Do {
    $msg = Get-TelegramUpdates -Name "MyNewChannel" -Offset $updateId -verbose
    If ( $msg.Count -gt 0 ) {
        $msg | where-object { $_.update_id -gt $updateId } | ForEach-Object {
            $m = $_
            Write-Verbose "Update $( $m.update_id ) with '$( $m.message.Text )" -Verbose
            If ( $m.message.Text -like "*do*" ) {
                Write-Warning "Hurry up! You need to DO something!!!"
            }
        }
        $updateId = [long]$msg[-1].update_id
        Write-Verbose "Changed `$updateId to $( $updateId )" -Verbose
    }
    Start-Sleep -Seconds 5
} While (1 -ne 2)
```
