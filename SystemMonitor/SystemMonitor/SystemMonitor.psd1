@{
RootModule = 'SystemMonitor.psm1'
ModuleVersion = '0.0.5'
GUID = 'b718ca23-dcac-4df1-811b-f52dfe9f2fea'
Author = 'florian.von.bracht@apteco.de'
CompanyName = 'Apteco GmbH'
Copyright = '(c) 2026 Apteco GmbH. All rights reserved.'
Description = 'Apteco PS Modules - SystemMonitor
Runs daily and weekly maintenance checks (SQL and PowerShell) on an Apteco system,
logs the results with WriteLog and notifies via PSNotify when a check fails.
Register-SystemMonitorTask creates the Windows scheduled task to run them regularly.
Have a look at the GitHub repository for more information: https://github.com/Apteco/AptecoPSModules/tree/main/SystemMonitor
'
PowerShellVersion = '5.1'
RequiredModules = @(
    @{ ModuleName = 'WriteLog'; ModuleVersion = '0.11.0' }
    @{ ModuleName = 'PSNotify'; ModuleVersion = '0.3.0' }
    'EncryptCredential'
    'powershell-yaml'
)
FunctionsToExport = @(
    'Invoke-SystemMonitor'
    'New-SystemMonitorSettings'
    'Register-SystemMonitorTask'
)
CmdletsToExport = @()
VariablesToExport = @()
AliasesToExport = @()
PrivateData = @{
    PSData = @{
        Tags = @("PSEdition_Desktop", "PSEdition_Core", "Windows", "Apteco")
        LicenseUri = 'https://gist.github.com/gitfvb/58930387ee8677b5ccef93ffc115d836'
        ProjectUri = 'https://github.com/Apteco/AptecoPSModules/tree/main/SystemMonitor'
        IconUri = 'https://www.apteco.de/sites/default/files/favicon_3.ico'
        ReleaseNotes = '
0.0.5 includeChecks/excludeChecks in the settings and Register-SystemMonitorTask -TaskName, to split the
      checks of one schedule over several settings files, SQL logins or task accounts;
      table sizes no longer need VIEW DATABASE STATE; PS_DB01_Archive as archive database in the example;
      new daily checks for the delivery and workflow heartbeats and the number of deliveries and workflow jobs;
      Daily and Weekly attach the log of the run to the notification, notifySuccess also sends when all is ok;
      needs PSNotify 0.3.0
0.0.4 Fix: PowerShell checks ignored sqlUser/sqlPassword and used Windows authentication;
      the certificate check only runs when the sslCertificates section is set
0.0.3 sqlUser/sqlPassword (EncryptCredential) for a SQL Server login instead of Windows authentication
0.0.2 New-SystemMonitorSettings creates settings.yaml in the current folder; without logfile in the
      settings, log and csv files go next to the settings file instead of %ProgramData%\AptecoPSModules\SystemMonitor
0.0.1 Initial release: daily/weekly checks from the Checks folder configured by a YAML settings file,
      job queue cleanup, archive log csv, IIS certificate expiry, Orbit and WriteLog log rotation,
      watcher for new WARNING/ERROR lines in WriteLog logs and free disk space (Frequent schedule),
      FastStats build checks (load date, build log problems, dated build log cleanup),
      disk space, database and table size csvs, unused index report, index reorganization,
      DeletionControl duplicates, JourneyHistory truncation, staging Deletions cleanup, delivery message
      shortening, failed delivery job sizes, single checks via -Check,
      PSNotify notification on failed checks, scheduled task registration
'
    }
}
}
