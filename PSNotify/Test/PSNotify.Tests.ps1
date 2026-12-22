BeforeAll {

    # Redirect the module's persistent store to an isolated temp folder, so tests
    # don't read or write the real local PSNotify store on the machine running them.
    $script:testStoreDir = Join-Path ([System.IO.Path]::GetTempPath()) "PSNotifyTests_$( [guid]::NewGuid() )"
    New-Item -Path $script:testStoreDir -ItemType Directory -Force | Out-Null
    $env:PSNOTIFY_HOME = $script:testStoreDir

    # Import the module (must happen after PSNOTIFY_HOME is set, it's read at import time)
    Import-Module $PSScriptRoot/../"PSNotify" -Force

}

AfterAll {
    Remove-Item Env:\PSNOTIFY_HOME -ErrorAction SilentlyContinue
    Remove-Item -Path $script:testStoreDir -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Mock channel' {

    BeforeAll {
        $script:mockFolder = Join-Path $script:testStoreDir "mock-messages"
        Add-MockChannel -Name "PesterMock" -Folder $script:mockFolder
    }

    It 'Writes a file per notification with the right content' {

        $filePath = Send-MockNotification -Name "PesterMock" -Title "Pester" -Text "Hello from Pester"

        $filePath | Should -Exist

        $content = Get-Content -Path $filePath -Raw | ConvertFrom-Json
        $content.name  | Should -Be "PesterMock"
        $content.title | Should -Be "Pester"
        $content.text  | Should -Be "Hello from Pester"

    }

    It 'Is retrievable via Get-MockChannel and Get-NotificationChannel' {

        (Get-MockChannel -Name "PesterMock").Name | Should -Be "PesterMock"
        (Get-NotificationChannel -Type Mock).Name  | Should -Contain "PesterMock"

    }

}

Describe 'Webhook channel' {

    BeforeAll {
        Add-WebhookChannel -Name "PesterWebhook" -Url "https://postman-echo.com/post"
    }

    It 'Encrypts the url at rest' {

        $channel = Get-WebhookChannel -Name "PesterWebhook" -IncludeDefinition
        $channel.Definition.url | Should -Not -Be "https://postman-echo.com/post"

    }

    It 'POSTs the notification to the configured url' -Tag "Network" {

        $result = Send-WebhookNotification -Name "PesterWebhook" -Title "Pester" -Text "Hello via Webhook"
        $echo = $result | ConvertFrom-Json

        $echo.json.title | Should -Be "Pester"
        $echo.json.text  | Should -Be "Hello via Webhook"

    }

}

Describe 'Group notification dispatch' {

    BeforeAll {
        $script:groupMockFolder = Join-Path $script:testStoreDir "group-mock-messages"
        Add-MockChannel -Name "PesterGroupMock" -Folder $script:groupMockFolder
        Add-NotificationGroup -Name "PesterGroup"
        Add-NotificationGroupTarget -Group "PesterGroup" -Channel "PesterGroupMock" -Target "PesterGroupMock"
    }

    It 'Dispatches to Send-<Type>Notification by convention (no hardcoded per-type case)' {

        Send-GroupNotification -Name "PesterGroup" -Message "Hello group"

        $latest = Get-ChildItem -Path $script:groupMockFolder | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        $latest | Should -Not -BeNullOrEmpty

        (Get-Content -Path $latest.FullName -Raw | ConvertFrom-Json).text | Should -Be "Hello group"

    }

    It 'Informs the other targets when one fails, sends attachments by email and throws the failure at the end' {

        InModuleScope PSNotify {
            Add-Channel -Type "Email" -Name "PesterMail" -Definition ([PSCustomObject]@{ "host" = "localhost" })
            Add-Channel -Type "Mock" -Name "PesterBroken" -Definition ([PSCustomObject]@{ "folder" = "does/not/exist" })
            Add-Target -Name "PesterBroken" -TargetName "PesterBroken" -Definition ([PSCustomObject]@{})
        }
        Add-EmailTarget -Name "PesterMail" -TargetName "PesterMail" -Receivers "user@example.com"
        Add-NotificationGroup -Name "PesterMixed"
        # Broken first, so the order would stop the email
        Add-NotificationGroupTarget -Group "PesterMixed" -Channel "PesterBroken" -Target "PesterBroken"
        Add-NotificationGroupTarget -Group "PesterMixed" -Channel "PesterMail" -Target "PesterMail"
        Mock -ModuleName PSNotify Send-MockNotification { throw "folder is gone" }
        Mock -ModuleName PSNotify Send-MailNotification {}

        { Send-GroupNotification -Name "PesterMixed" -Subject "Pester" -Message "Hello" -Attachment "C:\temp\run.log" } |
            Should -Throw "1 of 2 target(s)*PesterBroken (Mock): folder is gone*"

        Should -Invoke -ModuleName PSNotify Send-MailNotification -Times 1 -Exactly -ParameterFilter {
            $Name -eq "PesterMail" -and $Target -eq "PesterMail" -and $Subject -eq "Pester" -and $Text -eq "Hello" -and $Attachment -eq "C:\temp\run.log"
        }

    }

}

Describe 'Teams channel' {

    It 'Posts an Adaptive Card and accepts the 202 of the Workflows app' {

        # A local server instead of a mock, so the real request and its encoding are tested
        $port = Get-Random -Minimum 20000 -Maximum 40000
        $listener = [System.Net.HttpListener]::new()
        $listener.Prefixes.Add("http://localhost:$( $port )/")
        $listener.Start()
        try {
            $server = [PowerShell]::Create().AddScript({
                param($listener)
                $context = $listener.GetContext()
                [System.IO.StreamReader]::new($context.Request.InputStream, [System.Text.Encoding]::UTF8).ReadToEnd()
                $context.Response.StatusCode = 202
                $context.Response.Close()
            }).AddArgument($listener)
            $request = $server.BeginInvoke()

            Add-TeamsChannel -Name "PesterTeams" -Webhook "http://localhost:$( $port )/workflow?sig=abc"
            $umlaut = [char]0xFC
            { Send-TeamsNotification -Name "PesterTeams" -Title "Title" -Text "f$( $umlaut )r`r`nline 2 $( "x" * 20000 )" } | Should -Not -Throw

            $raw = "$( $server.EndInvoke($request) )"
        } finally {
            $listener.Close()
        }

        $raw.Length | Should -BeLessThan 28KB
        $card = $raw | ConvertFrom-Json
        $card.type | Should -Be "message"
        $card.attachments[0].contentType | Should -Be "application/vnd.microsoft.card.adaptive"
        $card.attachments[0].content.'$schema' | Should -Be "http://adaptivecards.io/schemas/adaptive-card.json"
        $card.attachments[0].content.body[0].text | Should -Be "Title"
        $card.attachments[0].content.body[1].text | Should -BeLike "f$( $umlaut )r`n`nline 2 xxx*(shortened)"

    }

}

Describe 'Removing' {

    It 'Keeps lists as lists, so adding still works after removing' {

        InModuleScope PSNotify {
            $Script:store.channels = @()
            Add-Channel -Type "Mock" -Name "one" -Definition ([PSCustomObject]@{})
            Add-Channel -Type "Mock" -Name "two" -Definition ([PSCustomObject]@{})
            Remove-Channel -Name "two"
            Add-Target -Name "one" -TargetName "a" -Definition ([PSCustomObject]@{}) | Out-Null
            Add-Target -Name "one" -TargetName "b" -Definition ([PSCustomObject]@{}) | Out-Null
            Remove-Target -Name "one" -TargetName "b" | Out-Null
            Get-Store
        }

        { Add-MockChannel -Name "three" -Folder (Join-Path $script:testStoreDir "three") } | Should -Not -Throw
        { InModuleScope PSNotify { Add-Target -Name "one" -TargetName "c" -Definition ([PSCustomObject]@{}) } } | Should -Not -Throw

    }

    It 'Compares names literally and only removes the right type' {

        Add-MockChannel -Name "[CRM] x" -Folder (Join-Path $script:testStoreDir "crm")
        (Get-MockChannel -Name "[CRM] x").Name | Should -Be "[CRM] x"
        { Remove-MockChannel -Name "*" } | Should -Throw "*not found*"
        { Remove-EmailChannel -Name "[CRM] x" } | Should -Throw "*not found*"
        Remove-MockChannel -Name "[CRM] x"
        { Get-MockChannel -Name "[CRM] x" } | Should -Throw "*not found*"

    }

}

Describe 'Groups without receivers' {

    It 'Throws instead of doing nothing' {

        Add-NotificationGroup -Name "PesterEmpty"
        { Send-GroupNotification -Name "PesterEmpty" -Message "x" } | Should -Throw "*no targets*"
        { Add-NotificationGroupTarget -Group "Typo" -Channel "PesterEmpty" -Target "x" } | Should -Throw "*does not exist*"
        Remove-NotificationGroup -Name "PesterEmpty"
        Get-NotificationGroup -Name "PesterEmpty" | Should -BeNullOrEmpty

    }

}

Describe 'Slack and Telegram' {

    It 'Sends to the chosen Slack conversation and lists conversations' {

        Add-SlackChannel -Name "PesterSlack" -Token "t"
        # Out-GridView does not exist on the Linux runner, Mock needs a command to replace
        If ( -not (Get-Command Out-GridView -ErrorAction SilentlyContinue) ) {
            function global:Out-GridView { param([Parameter(ValueFromPipeline = $true)]$InputObject, [Switch]$PassThru) }
        }
        Mock -ModuleName PSNotify Out-GridView { [PSCustomObject]@{ "id" = "C123" } }
        Mock -ModuleName PSNotify Invoke-RestMethod { [PSCustomObject]@{ "ok" = $true; "channels" = @( [PSCustomObject]@{ "id" = "C123" } ) } }

        Add-SlackTarget -Name "PesterSlack" -TargetName "general"
        Send-SlackNotification -Name "PesterSlack" -Target "general" -Text "hi"

        (Get-SlackConversation -Name "PesterSlack").id | Should -Be "C123"
        Should -Invoke -ModuleName PSNotify Invoke-RestMethod -ParameterFilter { $Uri -like "*chat.postMessage" -and ($Body | ConvertFrom-Json).channel -eq "C123" }
        Remove-SlackChannel -Name "PesterSlack"

    }

    It 'Shortens long Telegram messages' {

        Add-TelegramChannel -Name "PesterTelegram" -Token "t"
        InModuleScope PSNotify { Add-Target -Name "PesterTelegram" -TargetName "me" -Definition ([PSCustomObject]@{ "ChatId" = 1 }) | Out-Null }
        Mock -ModuleName PSNotify Invoke-RestMethod { [PSCustomObject]@{ "ok" = $true } }

        Send-TelegramNotification -Name "PesterTelegram" -Target "me" -Text ("x" * 5000)

        Should -Invoke -ModuleName PSNotify Invoke-RestMethod -ParameterFilter { ($Body | ConvertFrom-Json).text.Length -le 4096 }

    }

}

Describe 'Channel output' {

    It 'Hides the definition unless asked for, and shows real dates' {

        # Adding must not print the channel with its secret either
        Add-WebhookChannel -Name "PesterOutput" -Url "https://example.com/secret" | Should -BeNullOrEmpty

        foreach ( $channel in @( (Get-WebhookChannel -Name "PesterOutput"), (Get-NotificationChannel -Name "PesterOutput"), (Get-WebhookChannel | Select-Object -First 1) ) ) {
            $channel.PSObject.Properties.Name | Should -Not -Contain "Definition"
            $channel.DateAdded | Should -BeOfType [datetime]
        }
        (Get-NotificationChannel -Name "PesterOutput" -IncludeDefinition).Definition.url | Should -Not -BeNullOrEmpty
        (Get-NotificationTarget -Name "PesterOutput").added | Should -BeOfType [datetime]
        Add-NotificationGroup -Name "PesterDates"
        (Get-NotificationGroup -Name "PesterDates").DateModified | Should -BeOfType [datetime]

    }

}

Describe 'Store file' {

    It 'Keeps 10 backups' {

        1..15 | ForEach-Object { Add-NotificationGroup -Name "backup$_" }
        @( Get-ChildItem -Path $script:testStoreDir -Filter "store.json.*" | Where-Object { $_.Name -ne "store.json" } ).Count | Should -Be 10

    }

    It 'Stops the import when the store is damaged, and leaves the file alone' {

        $storeFile = Join-Path $script:testStoreDir "store.json"
        Set-Content -Path $storeFile -Value "{ broken"

        { Import-Module $PSScriptRoot/../"PSNotify" -Force -ErrorAction Stop } | Should -Throw "*Failed to load store*"
        Get-Content -Path $storeFile | Should -Be "{ broken"

    }

}
