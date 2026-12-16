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

        $channel = Get-WebhookChannel -Name "PesterWebhook"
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
