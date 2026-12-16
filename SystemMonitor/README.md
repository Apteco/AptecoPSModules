# SystemMonitor PowerShell Module

Runs maintenance checks on an Apteco system daily, weekly and every few minutes (Frequent), logs the results with [WriteLog](../WriteLog/), writes csv histories and informs a [PSNotify](../PSNotify/) group when a check fails. Successor of the monitor scripts in [Apteco/HelperScripts](https://github.com/Apteco/HelperScripts/tree/master/scripts/monitor).

> **Note:** Windows-only, works with Windows PowerShell 5.1 and PowerShell 7.

## Installation

```powershell
Install-Module SystemMonitor   # also installs WriteLog (0.11.0+), PSNotify (0.3.0+) and powershell-yaml
```

Until SystemMonitor and WriteLog 0.11.0 are on the PowerShell Gallery, copy the folders `SystemMonitor/SystemMonitor` and `WriteLog/WriteLog` of this repository into a folder of `$env:PSModulePath` (e.g. `C:\Program Files\WindowsPowerShell\Modules`) and run `Install-Module PSNotify, powershell-yaml`. WriteLog 0.10.x from the Gallery is not enough, SystemMonitor will not import with it.

## Requirements

- **Account of the task**: the user that set up the PSNotify group, because PSNotify keeps its channels per user. With Windows authentication it is also the SQL Server login. With `sqlUser`/`sqlPassword` it must be the account that encrypted the password (see [SQL Server login](#sql-server-login)).
- **SQL Server permissions**, depending on the enabled checks:

| Permission | Needed by |
|---|---|
| `SELECT`/`DELETE` on `JobQueue`, `JobQueueCommands`, `JobQueueResults` (`database`) | job queue cleanup, orphans, failed delivery job sizes, workflow counts |
| `SELECT` on `DeliveryHeartbeat`, `WorkflowHeartbeat`, `DeliveryActionState`, `WorkflowActionState` (`database`) | heartbeats, delivery and workflow counts |
| `SELECT` on `ArchiveLog` (`archiveLog.database`) | archive counts |
| `SELECT` on `SystemInfo` (`database`) | FastStats builds |
| `ALTER` on `JourneyHistory` | JourneyHistory truncate |
| `SELECT`/`UPDATE` on `DeliveryActionState`/`DeliveryJobSummary` (`deliveryMessages.database`, the web service database) | delivery message shortening |
| `SELECT`/`DELETE` on `DeletionControl` | DeletionControl duplicates |
| `SELECT` on `CheckPoint`, `DELETE` on `Deletions` (`stagingDeletions.database`) | staging Deletions cleanup |
| `ALTER` on the tables | index reorganization |
| Access to the databases, and `SELECT` on the tables to be listed (e.g. `db_datareader`) | database and table sizes |
| `VIEW DATABASE STATE` | index reorganization |
| `VIEW SERVER STATE` | unused indexes |

  The job queue cleanups run `CHECKPOINT` between their batches only when the database uses SIMPLE recovery and the account is `db_owner`, `db_backupoperator` or sysadmin; otherwise they leave it out (no extra rights needed, SQL Server checkpoints on its own; with FULL recovery only log backups free the log).

- **Local**: write access to the folder of the settings file (or `logfile`/`csvFolder`), delete access to the Orbit log folders, the FastStats build log folders and the files in `logRotation.files`, read access to the files in `logWatch.files`.

## What changes data

| | Checks |
|---|---|
| **Changes data, active as soon as the task runs** | job queue cleanup (daily, jobs older than 30 days), orphaned job queue results/commands (weekly), Orbit log files older than `retentionDays` (daily, when `orbitLogs` is set, as in the example), dated FastStats build log files older than `retentionDays`, except the newest 3 of each kind (daily, when `faststatsBuilds` is set, as in the example), rotation of the SystemMonitor log and `logRotation.files` (weekly) |
| **Changes data, opt-in** (commented out in the example) | JourneyHistory truncate, delivery message shortening, DeletionControl duplicates, staging Deletions cleanup, index reorganization |
| **Read only** | everything else: csv histories, certificates, disk space, log watcher, unused index report |

Running single checks by hand with `-Check` changes data the same way, there is no dry run.

## Settings

All settings live in one YAML file, by default `%ProgramData%\AptecoPSModules\SystemMonitor\settings.yaml`, any other with `-SettingsFile`. `New-SystemMonitorSettings` creates `settings.yaml` in the current folder from [settings.example.yaml](SystemMonitor/settings.example.yaml), `Register-SystemMonitorTask` creates its `-SettingsFile` when it does not exist yet.

Checks with their own section only run when that section is set: `archiveLog`, `faststatsBuilds`, `sslCertificates`, `orbitLogs`, `journeyHistory`, `deliveryMessages`, `deletionControl`, `stagingDeletions`, `indexMaintenance`, `unusedIndexes`, `diskSpace`, `logWatch`. All other checks always run, `logRotation` only adjusts its defaults. To switch a check off, remove or comment out its section, e.g. `sslCertificates` on a cloud server where the certificate sits on a load balancer.

```yaml
sqlServer: localhost                  # SQL Server instance, Windows authentication of the task account
sqlUser: systemmonitor                # optional SQL Server login instead, needs sqlPassword
sqlPassword: ApSec2|Machine|...       # encrypted with Convert-PlaintextToSecure, see below
database: WS_DB01                     # FastStats web service database, used by the *.sql checks
notificationGroup: Ops                # PSNotify group informed about failed checks, empty = no notification
notifySuccess: [ Daily, Weekly ]      # optional, also send a message when all checks of these schedules are ok
logfile: D:\Monitor\systemmonitor.log  # empty = systemmonitor.log next to the settings file
csvFolder: D:\Monitor                 # all csv files, empty = folder of the logfile
includeChecks: [ "10_cleanup*", "80_*" ]   # optional, only run these checks, empty = all
excludeChecks: [ "70_*" ]             # optional, never run these checks

archiveLog:
  database: PS_DB01_Archive           # the PeopleStage archive database, on some systems AR_DB01 or similar

faststatsBuilds:                      # one entry per FastStats system
  - system: DB01                      # Name in dbo.SystemInfo
    logFolder: C:\FastStats\Build\DB01\log   # default C:\FastStats\Build\<system>\log
    maxLoadAgeDays: 1                 # notify when LoadDate is older
    retentionDays: 30                 # delete dated log files older than this
    keepLastFiles: 3                  # but keep the newest 3 dated files of each kind, even when older
    # loadDateFormat: ddMMyy, problemFiles: [ build_log.txt, DataBuilderLog.txt ],
    # problemPattern: '(?i)\t(error|fatal)\s*\t|\bbuild (process )?(failed|cancelled)\b|\bexception\b'   (single quotes!)

sslCertificates:
  warnDays: 30

orbitLogs:
  retentionDays: 30
  appSettingsFiles:
    - C:\inetpub\wwwroot\OrbitAPI\appsettings.json

journeyHistory:                       # opt-in, commented out in the example
  database: PS_DB01

deliveryMessages:                     # opt-in, commented out in the example
  database: WS_DB01                   # web service database, the delivery tables are not in PeopleStage

deletionControl:                      # opt-in, commented out in the example
  database: PS_DB01

stagingDeletions:                     # opt-in, commented out in the example
  database: PS_DB01_Staging
  keepMonths: 6                       # delete the dbo.Deletions rows of checkpoints older than this

indexMaintenance:                     # opt-in, commented out in the example
  minFragmentation: 5
  maxMinutes: 120
  databases: [ WS_DB01, RS_DB01, OB_DB01, fs_config, PS_DB01_Archive, PS_DB01 ]

unusedIndexes:                        # opt-in, commented out in the example
  minSizeMB: 100
  unusedDays: 30
  notify: false
  databases: [ WS_DB01, PS_DB01 ]

diskSpace:
  minFreeGB: 20
  remindHours: 24

logRotation:
  keep: 8
  files: []                           # further WriteLog logfiles, the SystemMonitor log is always rotated

logWatch:
  severities: [ WARNING, ERROR ]
  files:                              # WriteLog logfiles to watch, wildcards allowed
    - C:\Apteco\Scripts\*\*.log
```

### Different users for different checks

Use one settings file per user and split the checks with `includeChecks` (only these) and `excludeChecks` (all but these, also wins over `includeChecks`). Names work like `-Check`: with or without extension, wildcards allowed. They apply to all schedules, so `10_*` also means the weekly and frequent checks starting with `10_`. The log lists the checks left out, and a name that matches no check is logged as a warning.

```yaml
# D:\Monitor\admin\settings.yaml
sqlUser: monitor_admin
includeChecks: [ "10_cleanup*", "50_truncate*" ]
```

```yaml
# D:\Monitor\reader\settings.yaml
sqlUser: monitor_reader
excludeChecks: [ "10_cleanup*", "50_truncate*" ]
```

```powershell
# Without -TaskName the second task would overwrite the first one
Register-SystemMonitorTask -Schedule Daily -At "03:00" -SettingsFile D:\Monitor\admin\settings.yaml -TaskName "SystemMonitor Daily Admin"
Register-SystemMonitorTask -Schedule Daily -At "03:30" -SettingsFile D:\Monitor\reader\settings.yaml -TaskName "SystemMonitor Daily Reader"
```

Keep the settings files in separate folders (or set different `logfile`s), so the runs do not share log, csv and state files. For another Windows account add `-Credential`.

### SQL Server login

Without `sqlUser` all SQL checks use Windows authentication of the account running SystemMonitor. To use a SQL Server login instead, encrypt its password with [EncryptCredential](../EncryptCredential/) (installed with PSNotify) and put both into the settings:

```powershell
Read-Host -AsSecureString "SQL password" | ConvertFrom-SecureString -AsPlainText | Convert-PlaintextToSecure   # pwsh 7
"secret" | Convert-PlaintextToSecure                                                                           # Windows PowerShell 5.1
```

```yaml
sqlUser: systemmonitor
sqlPassword: ApSec2|Machine|AQAAANCMnd8BFdERjHoAwE...
```

Encrypt it on the machine that runs the checks and as the account of the task: the encrypted string only works on this machine and needs the keyfile of the encrypting account (`%LOCALAPPDATA%\AptecoPSModules\key.aes`). When the password cannot be decrypted, the run stops before any check. The login needs the same SQL Server permissions as listed under [Requirements](#requirements).

## Files written

Everything lands in the folder of the settings file unless `logfile`/`csvFolder` say otherwise. All csv files use `;`, UTF-8 and `.` as decimal separator; the daily ones get one row (or one row per drive/database/table) per day, a second run on the same day adds nothing.

| File | From | Content |
|---|---|---|
| `systemmonitor.log` (+ `.1.log` ... `.8.log`) | every run | WriteLog log of all checks, rotated weekly |
| `runlogs\Daily_<timestamp>.log`, `runlogs\Weekly_<timestamp>.log` | Daily, Weekly, with `notificationGroup` | log of a single run, attached to the notification. Deleted right away when nothing was sent, otherwise by the weekly log rotation after 30 days |
| `failed_delivery_jobs_daily.csv` | Daily | `Date;Jobs;AvgUncompressedLength;AvgResultMB;MaxResultMB` of `PS_LISTFAILEDDELIVERIES` jobs |
| `archivelog_daily.csv` | Daily, `archiveLog` | `Date;Archived` |
| `faststats_builds_daily.csv` | Daily, `faststatsBuilds` | `Date;System;LoadDate;LoadAgeDays;LastLogWrite;ProblemLines` |
| `disk_space_daily.csv` | Daily | `Date;Drive;SizeGB;FreeGB` |
| `database_sizes_daily.csv` | Daily | `Date;Database;DataMB;DataUsedMB;LogMB;LogUsedMB` |
| `table_sizes_daily.csv` | Daily | `Date;Database;Table;Rows;ReservedMB;DataMB;IndexMB` (tables from 10 MB) |
| `unused_indexes.csv` | Weekly, `unusedIndexes` | current list, overwritten: `Database;Index;SizeMB;Reads;Writes;LastRead` |
| `logwatch_state.json`, `diskspace_state.json`, `buildlogs_state.json` | Frequent, Daily | internal state of the log watcher, disk space reminders and scanned build logs, next to the log |

## Checks

Every `*.sql` and `*.ps1` file in `Checks/Daily`, `Checks/Weekly` or `Checks/Frequent` (every few minutes) is one check. They run in name order, so prefix them with numbers. To add a check, drop a file into the folder.

- **SQL files** run as one batch (no `GO`) against `sqlServer`/`database`. `PRINT` and `RAISERROR(..., 0, 1) WITH NOWAIT` messages go to the log while the script runs.
- **PowerShell files** run inside the module and can use `$Settings` (the parsed YAML), `$csvFolder`, `$Schedule` (empty for `-Check` without `-Schedule`) and the module's helpers. Their output goes to the log.
  - `Invoke-SqlQuery -Query -SqlServer -Database [-Parameters @{ name = value }] [-LogPrefix]` returns the rows of the first result set, `PRINT`/`RAISERROR` messages go to the log
  - `Update-DailyCsv -CsvFile -Query -SqlServer -Database -Columns` appends one row per past day; the query gets `@from` and returns `Date` plus the columns (see `20_archivelog_daily_counts.ps1`)
  - `Add-CsvSnapshot -CsvFile -Columns -Rows` appends today's snapshot once per day (see `70_disk_space_daily.ps1`)
- A check **fails** when it throws. The other checks still run, and all failures of a run are sent as one notification.

| Schedule | Check | What it does |
|---|---|---|
| Daily | `05_failed_delivery_job_sizes.ps1` | Appends `Date;Jobs;AvgUncompressedLength;AvgResultMB;MaxResultMB` per day for `PS_LISTFAILEDDELIVERIES` jobs in the job queue to `failed_delivery_jobs_daily.csv`. Growing sizes point to unshortened delivery messages (see `40_shorten_delivery_messages`). Same csv logic as the archive counts, runs before the job queue cleanup |
| Daily | `06_heartbeats.ps1` | Logs the last `LastUpdated` per system in `dbo.DeliveryHeartbeat` and `dbo.WorkflowHeartbeat` (only rows with a `MachineIdentity`) and fails when it is older than 20 minutes or missing. Compared with the local time of the SQL Server |
| Daily | `07_delivery_counts.ps1` | Logs how many deliveries in `dbo.DeliveryActionState` started today, yesterday and in the last 14 and 30 days (calendar days including today), in total and per `ActionStatus`. Only informs |
| Daily | `08_workflow_counts.ps1` | The same for `dbo.WorkflowActionState` by `LastStarted` per `ActionType`. These rows are updated with every run, so each action only counts once with its last run. Their last jobs are looked up in `dbo.JobQueue` and counted per `JobStatus`, or as "not in the job queue anymore". Repeated runs are counted from `dbo.JobQueue` by `TimeAdded` per `JobType` and `JobStatus`, only for the job types used by workflow actions. Only informs |
| Daily | `10_cleanup_old_jobqueue.sql` | Deletes jobs older than 30 days with their commands and results, up to 1,000,000 jobs per run, in batches of 5000 |
| Daily | `20_archivelog_daily_counts.ps1` | Appends `Date;Archived` per day from `dbo.ArchiveLog` (`DeletedOn`) in `archiveLog.database` to `archivelog_daily.csv`. Continues after the last date in the csv, reads the whole table when there is no csv yet, never writes today, writes 0 for a yesterday without archiving |
| Daily | `25_faststats_builds.ps1` | Per system in `faststatsBuilds`: logs the last `LoadDate` of `dbo.SystemInfo` (in `database`, format `loadDateFormat`, default `ddMMyy`) and fails when it is more than `maxLoadAgeDays` (default 1) days ago. Fails with the lines matching `problemPattern` in `problemFiles` (default `build_log.txt`, `DataBuilderLog.txt`), but only in the lines written since the last scan, so one build is reported once: `build_log.txt` keeps growing over all builds, a file seen for the first time is only read from its last `Build process starting...`; a rewritten file (`DataBuilderLog.txt`, new first line or shorter) is read from the start. `Name` in `dbo.SystemInfo` may carry trailing blanks (`char(8)`). Appends a row per system to `faststats_builds_daily.csv`. Let the Daily task start after the nightly build, otherwise it sees the build of the day before |
| Daily | `30_ssl_certificates.ps1` | Fails when a certificate bound to IIS/HTTP.sys (IP and SNI bindings) is missing or expires within `warnDays`. Only runs when the `sslCertificates` section is set |
| Daily | `40_rotate_orbit_logs.ps1` | Deletes Orbit logs older than `retentionDays`. Folder and file pattern come from the Serilog `RollingFile` sinks (`pathFormat`) in each `appsettings.json`, only files matching that pattern are deleted |
| Daily | `45_rotate_build_logs.ps1` | Per system in `faststatsBuilds`: deletes files older than `retentionDays` (default 30) in `logFolder`, but only files with a date in their name (`fs32svrMsg20261206-0000.log`, `-20261206-034143.log`, `DB01-20261206.xml`, ...). The newest `keepLastFiles` (default 3) of each kind (same name apart from the numbers) are kept even when they are older, so the logs of the last builds stay when builds stopped. `build_log.txt`, `DataBuilderLog.txt`, `designer.xml` and other files without a date are kept |
| Daily | `50_truncate_journeyhistory.ps1` | Empties `dbo.JourneyHistory` with `TRUNCATE TABLE` in `journeyHistory.database` and logs how many rows were removed. Only runs when the `journeyHistory` section is set |
| Daily | `60_delete_deletioncontrol_duplicates.ps1` | Looks for duplicate rows in `dbo.DeletionControl` (same `TableName`/`TableId`) in `deletionControl.database` and logs their number per `TableName`. Only if there are any, they are deleted and the row with the lowest `Id` is kept. Only runs when the `deletionControl` section is set |
| Daily | `70_disk_space_daily.ps1` | Appends today's `Drive;SizeGB;FreeGB` of every local fixed drive to `disk_space_daily.csv` |
| Daily | `80_database_sizes.ps1` | Appends today's `Database;DataMB;DataUsedMB;LogMB;LogUsedMB` of all online user databases on `sqlServer` this account can access to `database_sizes_daily.csv`, and `Database;Table;Rows;ReservedMB;DataMB;IndexMB` of their tables from 10 MB on to `table_sizes_daily.csv` (`DataMB` includes the clustered index, `IndexMB` is all non-clustered indexes). Databases that cannot be read are notified, the others are still written. Needs no `VIEW DATABASE STATE`, but tables the account has no permission on are missing from the csv |
| Weekly | `10_delete_orphaned_jobqueueresults.sql` | Deletes `JobQueueResults` rows whose job is gone from `JobQueue` |
| Weekly | `20_delete_orphaned_jobqueuecommands.sql` | Same for `JobQueueCommands` |
| Weekly | `30_rotate_logs.ps1` | Rotates the SystemMonitor log and `logRotation.files` with WriteLog's `Invoke-LogfileRotation` (`name.log` -> `name.1.log` ... `name.<keep>.log`) |
| Weekly | `40_shorten_delivery_messages.ps1` | Cuts `DeliveryJobSummary.Messages` to 2000 characters for `Errored`/`Cancelled` deliveries whose last summary has more than 2,000,000 characters, in `deliveryMessages.database`. Only runs when the `deliveryMessages` section is set |
| Weekly | `45_delete_old_staging_deletions.ps1` | Deletes the rows of `dbo.Deletions` in `stagingDeletions.database` whose `CheckPointId` is below the newest `dbo.[CheckPoint]` older than `keepMonths` (default 6), in batches of 50,000, and logs the progress. Nothing happens when there is no such checkpoint. Only runs when the `stagingDeletions` section is set |
| Weekly | `50_reorganize_indexes.ps1` | Reorganizes indexes with more than 100 pages and at least `minFragmentation` % (default 5) in `indexMaintenance.databases`, with `LOB_COMPACTION` for tables with MAX columns, smallest tables first. No new index is started after `maxMinutes` (default 120), the rest follows next week. Errors per index or database are collected and notified at the end. Only runs when the `indexMaintenance` section is set |
| Weekly | `60_report_unused_indexes.ps1` | Reports non-clustered indexes of at least `minSizeMB` (default 100) in `unusedIndexes.databases` that were not read (seek, scan, lookup) for `unusedDays` (default 30) or never, with size, reads, writes and last read, to the log and `unused_indexes.csv` (overwritten each run). Primary keys, unique indexes and unique constraints are left out, nothing is dropped. SQL Server resets these statistics on restart, so the log states since when they count. `notify: true` also sends the list. Needs `VIEW SERVER STATE`. Only runs when the `unusedIndexes` section is set |
| Frequent | `10_watch_logs.ps1` | Fails with the new `severities` lines (default WARNING/ERROR) in the `logWatch.files` since the last run, so they are sent to the notification group (first 20 lines). The read position per file is kept in `logwatch_state.json` next to the SystemMonitor log; a file seen for the first time is watched from its current end, so old entries are not reported, unless it was created after the last run (e.g. a log with the date in its name): then it is read from its start. Files that no longer exist drop out of the state. Only complete lines are read, the SystemMonitor log itself is skipped. Expects WriteLog's default tab-separated format |
| Frequent | `20_disk_space.ps1` | Fails when a local fixed drive has less than `minFreeGB` (default 20) free. A low drive is reported once and again every `remindHours` (default 24) while it stays low; the times are kept in `diskspace_state.json` next to the SystemMonitor log |

## Usage

Set up a PSNotify group once (as the user the task will run as), then:

```powershell
# Try it out in a folder of your own first: creates .\settings.yaml, log and csv files go next to it
New-SystemMonitorSettings
Invoke-SystemMonitor -Check "30_ssl*" -SettingsFile .\settings.yaml

# Later the tasks can use the same file
Register-SystemMonitorTask -Schedule Daily -At "03:00" -SettingsFile .\settings.yaml

# Creates the settings file on first use and the tasks "\Apteco\SystemMonitor Daily", "...Weekly" and "...Frequent"
Register-SystemMonitorTask -Schedule Daily -At "03:00"
Register-SystemMonitorTask -Schedule Weekly -DayOfWeek Sunday -At "04:00"
Register-SystemMonitorTask -Schedule Frequent -RepeatMinutes 15

# Run once by hand
Invoke-SystemMonitor -Schedule Daily

# Run single checks by name (with or without extension, wildcards allowed), from all schedules
Invoke-SystemMonitor -Check "20_archivelog_daily_counts", "30_ssl*"

# List the available checks
Get-ChildItem "$( (Get-Module SystemMonitor -ListAvailable)[0].ModuleBase )\Checks" -Recurse -File | Select-Object Directory, Name

# Remove a task again
Unregister-ScheduledTask -TaskName "SystemMonitor Daily" -Confirm:$false
```

- Daily and Weekly attach a log of only that run to the notification. Only email targets get the file, e.g. Teams gets the message and the path of the log. With `notifySuccess` there is also a message when everything is ok.
- When checks fail, one message listing them is sent to the group, and the run ends with an error, so the task's last run result shows the failure. Each failed check is an `ERROR` line in the log and a warning on the console, so the run goes on to the other checks and the notification even when the caller has `$ErrorActionPreference = 'Stop'`.
- Use another settings file with `-SettingsFile` and your own checks folder with `-ChecksPath` (with `Daily`, `Weekly` and/or `Frequent` subfolders).
- Without `-Credential`, the task runs as the current user without a stored password (S4U). That only reaches local resources: pass `-Credential` when the SQL Server is on another machine.

## Functions

`Get-Help Invoke-SystemMonitor -Full`, `Get-Help New-SystemMonitorSettings -Full` and `Get-Help Register-SystemMonitorTask -Full` show the same in the console.

**New-SystemMonitorSettings** `[-Path ./settings.yaml]` copies the example settings to `-Path` and returns the file. An existing file is never overwritten.

**Invoke-SystemMonitor**

| Parameter | Default | |
|---|---|---|
| `-Schedule` | | `Daily`, `Weekly` or `Frequent`: runs all checks of that folder. Optional with `-Check` |
| `-Check` | | Names of single checks, with or without extension, wildcards allowed. Run even when `includeChecks`/`excludeChecks` leave them out |
| `-SettingsFile` | `%ProgramData%\AptecoPSModules\SystemMonitor\settings.yaml` | Must exist, otherwise the run stops. Log and csv files go next to it unless `logfile`/`csvFolder` are set |
| `-ChecksPath` | `Checks` folder of the module | Folder with the `Daily`/`Weekly`/`Frequent` subfolders |

Returns one object per check with `Check`, `Success`, `Seconds` and `Error`.

**Register-SystemMonitorTask** creates or overwrites `\Apteco\SystemMonitor <Schedule>` (or `\Apteco\<TaskName>`), running the same PowerShell (`powershell.exe` or `pwsh.exe`) it was called from. Later runs are skipped while one is still running.

| Parameter | Default | |
|---|---|---|
| `-Schedule` | | `Daily`, `Weekly` or `Frequent` |
| `-At` | `03:00` | Start time; for `Frequent` the first run, then every `-RepeatMinutes` |
| `-DayOfWeek` | `Sunday` | Day of the weekly task |
| `-RepeatMinutes` | `15` | Interval of the frequent task |
| `-Credential` | | Account with stored password; without it the current user via S4U (local resources only) |
| `-SettingsFile` | `%ProgramData%\AptecoPSModules\SystemMonitor\settings.yaml` | Created from the example when missing |
| `-ChecksPath` | | Passed on to `Invoke-SystemMonitor` when given |
| `-TaskName` | `SystemMonitor <Schedule>` | Own name, needed for a second task with the same schedule |
