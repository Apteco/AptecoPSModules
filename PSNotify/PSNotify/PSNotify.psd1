
@{

# Die diesem Manifest zugeordnete Skript- oder Binärmoduldatei.
RootModule = 'PSNotify.psm1'

# Die Versionsnummer dieses Moduls
ModuleVersion = '0.4.1'

# Unterstützte PSEditions
# CompatiblePSEditions = @()

# ID zur eindeutigen Kennzeichnung dieses Moduls
GUID = 'fded63d1-caad-4cf3-973a-08426e9f86d9'

# Autor dieses Moduls
Author = 'florian.von.bracht@apteco.de'

# Unternehmen oder Hersteller dieses Moduls
CompanyName = 'Apteco GmbH'

# Urheberrechtserklärung für dieses Modul
Copyright = '(c) 2026 Apteco GmbH. All rights reserved.'

# Beschreibung der von diesem Modul bereitgestellten Funktionen
Description = 'Apteco PS Modules - PowerShell Notify

This module allows you to trigger messages via email, Telegram, Slack, Teams, generic webhooks
and a local Mock channel for testing. You can use the channels separated from each other or
combined as a group, when you want to inform via multiple different channels.

Have a look at the GitHub repository for more information: https://github.com/Apteco/AptecoPSModules/tree/main/PSNotify

'

# Die für dieses Modul mindestens erforderliche Version des Windows PowerShell-Moduls
PowerShellVersion = '5.1'

# Der Name des für dieses Modul erforderlichen Windows PowerShell-Hosts
# PowerShellHostName = ''

# Die für dieses Modul mindestens erforderliche Version des Windows PowerShell-Hosts
# PowerShellHostVersion = ''

# Die für dieses Modul mindestens erforderliche Microsoft .NET Framework-Version. Diese erforderliche Komponente ist nur für die PowerShell Desktop-Edition gültig.
# DotNetFrameworkVersion = ''

# Die für dieses Modul mindestens erforderliche Version der CLR (Common Language Runtime). Diese erforderliche Komponente ist nur für die PowerShell Desktop-Edition gültig.
# CLRVersion = ''

# Die für dieses Modul erforderliche Prozessorarchitektur ("Keine", "X86", "Amd64").
# ProcessorArchitecture = ''

# Die Module, die vor dem Importieren dieses Moduls in die globale Umgebung geladen werden müssen
RequiredModules = @(
    'EncryptCredential'
    @{ ModuleName = 'ImportDependency'; ModuleVersion = '0.4.12' }   # needed by InstallDependency in Install-MailKit
)

# Die Assemblys, die vor dem Importieren dieses Moduls geladen werden müssen
# RequiredAssemblies = @()

# Die Skriptdateien (PS1-Dateien), die vor dem Importieren dieses Moduls in der Umgebung des Aufrufers ausgeführt werden.
ScriptsToProcess = @(
)

# Die Typdateien (.ps1xml), die beim Importieren dieses Moduls geladen werden sollen
# TypesToProcess = @()

# Die Formatdateien (.ps1xml), die beim Importieren dieses Moduls geladen werden sollen
# FormatsToProcess = @()

# Die Module, die als geschachtelte Module des in "RootModule/ModuleToProcess" angegebenen Moduls importiert werden sollen.
# NestedModules = @()

# Aus diesem Modul zu exportierende Funktionen. Um optimale Leistung zu erzielen, verwenden Sie keine Platzhalter und löschen den Eintrag nicht. Verwenden Sie ein leeres Array, wenn keine zu exportierenden Funktionen vorhanden sind.
FunctionsToExport = @(

    # Telegram
    'Add-TelegramChannel'
    'Get-TelegramChannel'
    'Remove-TelegramChannel'
    'Add-TelegramTarget'
    'Remove-TelegramTarget'
    'Send-TelegramNotification'
    'Get-TelegramMe'
    'Get-TelegramUpdate'

    # Email
    'Add-EmailChannel'
    'Get-EmailChannel'
    'Remove-EmailChannel'
    'Add-EmailTarget'
    'Remove-EmailTarget'
    'Install-Mailkit'
    'Send-MailNotification'

    # Slack
    'Add-SlackChannel'
    'Get-SlackChannel'
    'Remove-SlackChannel'
    'Add-SlackTarget'
    'Remove-SlackTarget'
    'Get-SlackConversation'
    'Send-SlackNotification'

    # Teams
    'Add-TeamsChannel'
    'Get-TeamsChannel'
    'Remove-TeamsChannel'
    'Send-TeamsNotification'

    # Mock
    'Add-MockChannel'
    'Get-MockChannel'
    'Remove-MockChannel'
    'Send-MockNotification'

    # Webhook
    'Add-WebhookChannel'
    'Get-WebhookChannel'
    'Remove-WebhookChannel'
    'Send-WebhookNotification'

    # Group
    'Add-NotificationGroup'
    'Add-NotificationGroupTarget'
    'Remove-NotificationGroup'
    'Get-NotificationGroup'
    'Send-GroupNotification'

    # General
    'Get-NotificationChannel'
    'Get-NotificationTarget'

)

# Aus diesem Modul zu exportierende Cmdlets. Um optimale Leistung zu erzielen, verwenden Sie keine Platzhalter und löschen den Eintrag nicht. Verwenden Sie ein leeres Array, wenn keine zu exportierenden Cmdlets vorhanden sind.
CmdletsToExport = @()

# Die aus diesem Modul zu exportierenden Variablen
VariablesToExport = @()

# Aus diesem Modul zu exportierende Aliase. Um optimale Leistung zu erzielen, verwenden Sie keine Platzhalter und löschen den Eintrag nicht. Verwenden Sie ein leeres Array, wenn keine zu exportierenden Aliase vorhanden sind.
AliasesToExport = @(

    'Get-NotificationChannels'
    'Get-NotificationTargets'
    "Get-SlackConversations"
    "Get-TelegramUpdates"
    "Get-NotificationGroups"

)

# Aus diesem Modul zu exportierende DSC-Ressourcen
# DscResourcesToExport = @()

# Liste aller Module in diesem Modulpaket
# ModuleList = @()

# Liste aller Dateien in diesem Modulpaket
# FileList = @()

# Die privaten Daten, die an das in "RootModule/ModuleToProcess" angegebene Modul übergeben werden sollen. Diese können auch eine PSData-Hashtabelle mit zusätzlichen von PowerShell verwendeten Modulmetadaten enthalten.
PrivateData = @{

    PSData = @{

        # 'Tags' wurde auf das Modul angewendet und unterstützt die Modulermittlung in Onlinekatalogen.
        Tags = @("PSEdition_Desktop", "PSEdition_Core", "Windows", "Apteco")

        # Eine URL zur Lizenz für dieses Modul.
        LicenseUri = 'https://gist.github.com/gitfvb/58930387ee8677b5ccef93ffc115d836'

        # Eine URL zur Hauptwebsite für dieses Projekt.
        ProjectUri = 'https://github.com/Apteco/AptecoPSModules/tree/main/PSNotify'

        # Eine URL zu einem Symbol, das das Modul darstellt.
        IconUri = 'https://www.apteco.de/sites/default/files/favicon_3.ico'

        # 'ReleaseNotes' des Moduls
        ReleaseNotes = '
0.4.1 Get- functions for channels only show the definition (with the encrypted secrets) with -IncludeDefinition
      DateAdded and DateModified are returned as dates
      Adding or removing a target no longer prints the channel
0.4.0 Fix: Slack did not work at all (channel list, saved target, Remove-SlackChannel). Add Slack targets again
      Fix: removing a channel, target or group could break the next add
      Adding to an unknown group or target, and sending to a group without targets, are errors now
      A store file that cannot be read now stops the import instead of being replaced by an empty one
      Only the newest 10 backups of the store are kept
      Channel names are compared literally, Remove-<Type>Channel only removes channels of that type
      Added Remove-NotificationGroup
      Long Telegram messages are shortened, a group send without subject uses the group name
      Email errors show the server and the reason, web requests time out after 60 seconds
      Removed the dependency on ExtendFunction and the unused additionalHeaders setting
0.3.1 Fix: Install-MailKit needed the old Install-Dependencies script, it now uses the InstallDependency module
      and installs version 0.4.0 or newer for the current user when missing
      Fix: adding or removing a channel, target or group no longer prints the whole store (new channels showed up twice)
0.3.0 Fix: Send-GroupNotification failed for every email target since 0.2.0 (wrong function name)
      Send-GroupNotification -Attachment sends files to the email targets of a group
      Send-GroupNotification informs all targets, even when one of them fails, and throws the failures at the end
      Teams: works with webhooks of the Workflows app (Adaptive Cards, 202 Accepted), as Microsoft
      retired the Office 365 connectors in May 2026. Needs a new webhook url, see the README
0.2.2 Fixing Add-EmailChannel to suppress some warnings
0.2.1 Added $env:PSNOTIFY_HOME to override where the store and lib folder are kept,
      e.g. for tests or isolated instances. Falls back to the previous
      LocalApplicationData location when unset, so existing installs are unaffected
0.2.0 Added Mock channel (writes each notification to a local file, useful for testing)
      Added Webhook channel (generic POST to any URL, e.g. for n8n/Zapier/custom endpoints)
      Send-GroupNotification now dispatches to Send-<Type>Notification by convention
      instead of a hardcoded switch, so new channel types no longer require changes there
0.1.1 Fixed some minor bugs identified by Claude AI
0.1.0 Added internal enum for ChannelType
      Adding aliases for Verbs with plurals
      Fixing a wrong named function for Slack
      Reformat all code for better readibility
      After more testings, bumped to 0.1.0
0.0.11 Exchanged MailKit with MailKitLite
       Exchanged Import-Dependencies script with Import-Dependency module
       Added support for mail attachments in Send-MailNotification
0.0.10 Updated copyright to 2025
0.0.9 Fixed the order of $null comparisons
0.0.8 Bumped the copyright year to 2024
0.0.7 Improved the Get-TelegramUpdates function to allow input parameter like offset, limit and timeout
0.0.6 Get Telegram updates
0.0.5 Some fixed for Teams Updates
0.0.4 More wrong named functions fixed
0.0.3 Adding milliseconds to backup store file name
      Fixed a bug where "null" was put into the channels
      Fixed wrong named functions
0.0.2 Fixed wrong nameing of Send-TeamsUpdate to Send-TeamsNotification
      Fixed a small $null bug when creating the first channel
0.0.1 Initial release of PSNotify module through psgallery
'

    } # Ende der PSData-Hashtabelle

} # Ende der PrivateData-Hashtabelle

# HelpInfo-URI dieses Moduls
# HelpInfoURI = ''

# Standardpräfix für Befehle, die aus diesem Modul exportiert werden. Das Standardpräfix kann mit "Import-Module -Prefix" überschrieben werden.
# DefaultCommandPrefix = ''

}

