[![License](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

# Sql2Salesforce

`Invoke-Sql2SalesforceUpload.ps1` lädt Daten aus einem SQL Server und schreibt sie über die
Salesforce Bulk API v2 in mehrere, frei konfigurierbare Salesforce-Objekte (Account, Contact,
Custom Objects, ...).

Es kombiniert:

- **[SqlPipeline](https://github.com/Apteco/AptecoPSModules/tree/main/SqlPipeline)** (Wrapper um [SimplySql](https://github.com/mithrandyr/SimplySql/)) für die SQL-Server-Verbindung/Query
- **[AptecoPSFramework](https://github.com/Apteco/AptecoPSFramework)** + Plugin **[AptecoPSFramework_SalesforceSC](https://github.com/Apteco/AptecoPSFramework_SalesforceSC)** für Auth + Bulk-Upload nach Salesforce

## Paketinhalt

Dieser Ordner ist eigenständig weitergebbar (z.B. als ZIP), enthält aber nur das Upload-Skript
selbst — nicht die Apteco-Module, die es zur Laufzeit lädt:

```
Sql2Salesforce/
├── Invoke-Sql2SalesforceUpload.ps1   ← das eigentliche Skript
├── README.md                         ← diese Datei
└── LICENSE                           ← MIT-Lizenz
```

Wer dieses ZIP bekommt, braucht zusätzlich noch die drei Module aus den Links oben
(`SqlPipeline`, `AptecoPSFramework`, `AptecoPSFramework_SalesforceSC`) sowie deren Abhängigkeiten
— siehe „Einmalige Voraussetzungen" unten. Falls das Ziel keinen Zugriff auf die GitHub-Repos hat,
diese Ordner einfach mit ins ZIP packen.

## Einmalige Voraussetzungen

1. Module installieren/verfügbar machen (im `PSModulePath` oder per `Import-Module -Name <Pfad>`):
   ```powershell
   Install-Module PSOAuth, ConvertStrings, TestCredential, ConvertUnixTimestamp
   # Zusätzlich benötigt: AptecoPSFramework, SqlPipeline und AptecoPSFramework_SalesforceSC
   # (siehe Links oben, aktuell nicht auf der PowerShell Gallery)
   ```

2. Plugin registrieren und einmalig Settings erzeugen (siehe
   [AptecoPSFramework_SalesforceSC README](https://github.com/Apteco/AptecoPSFramework_SalesforceSC#readme),
   Abschnitte 1–3), z.B.:
   ```powershell
   Import-Module AptecoPSFramework
   Add-PluginFolder -Path "C:\path\to\AptecoPSFramework_SalesforceSC"
   $plugin = Get-Plugin | Where-Object { $_.name -like "Salesforce*" }
   Import-Plugin -Guid $plugin.guid

   # ... Token/Settings wie im Plugin-README beschrieben befüllen ...

   Export-Settings -Path "C:\Pfad\zu\settings.yaml"
   ```
   Die dabei erzeugte `settings.yaml` (Pfad frei wählbar) wird im Upload-Skript über
   `-SettingsFile` referenziert. Sie enthält Zugangsdaten/Token-Pfade und sollte **nicht** mit ins
   ZIP gepackt bzw. nicht ungeschützt weitergegeben werden.

3. `Install-SqlPipeline` ist **nicht** nötig, solange nur SQL Server (SimplySql) und kein DuckDB
   verwendet wird.

## Objekt-Mappings anpassen

In `Invoke-Sql2SalesforceUpload.ps1` steht oben das Array `$objectMappings`. Pro Salesforce-Objekt
ein Eintrag mit SQL-Query, Zielobjekt und Operation:

```powershell
[PSCustomObject]@{
    SFObject        = "Account"
    Query           = "SELECT AccountExternalId__c, Name, Street__c FROM dbo.vw_SF_Accounts"
    Operation       = "upsert"              # insert|update|upsert|delete|hardDelete
    ExternalIdField = "AccountExternalId__c" # nur nötig bei "upsert"
}
```

Wichtig:
- Die Spaltennamen der SQL-Query müssen 1:1 den Salesforce-Feld-API-Namen entsprechen (per `AS`
  in der Query aliasen) — das wird direkt der CSV-Header für den Bulk-Job.
- `upsert` braucht ein externes Id-Feld auf dem Salesforce-Objekt.
- `update`/`delete`/`hardDelete` brauchen stattdessen eine Spalte `Id`.
- `truncate` braucht **keine** `Query` — leert das ganze Objekt (siehe unten).

### Referenzspalten auflösen (Objekte ohne External-Id-Feld)

Manche Salesforce-Objekte — allen voran **`OpportunityContactRole`** — erlauben **kein**
External-Id-Feld. Damit ist `upsert` über die Bulk API unmöglich; solche Objekte brauchen die
echten Salesforce-Record-Ids ihrer Eltern (`OpportunityId`, `ContactId`).

Über die optionale Mapping-Eigenschaft `ReferenceLookups` lädt das Skript die Eltern-Objekte
vorher aus Salesforce (Bulk-SOQL), baut eine Map `LookupKeyField → LookupResultField`
(i.d.R. `External Id → Id`) und ersetzt in der Quell-Spalte **nur den Wert** (externe Id →
Salesforce-Id) — **der Spaltenname bleibt**. Anschließend wird per `insert` (oder `update`)
beladen.

> ⚠️ Die SQL-Spalte muss deshalb schon so heißen wie das Salesforce-Zielfeld: für
> `OpportunityContactRole` also `OpportunityId` / `ContactId` (per `AS` aliasen), **nicht**
> `Opportunity.Xxx__c`. Sonst: `InvalidBatch : Field name not found : …`.

```powershell
[PSCustomObject]@{
    SFObject   = "OpportunityContactRole"
    Query      = @"
SELECT
    OpportunityExternalId AS OpportunityId,   -- enthält die EXTERNE Id, wird ersetzt
    ContactExternalId     AS ContactId,       -- enthält die EXTERNE Id, wird ersetzt
    Role,
    IsPrimary
FROM dbo.vw_SF_OpportunityContactRoles
"@
    Operation          = "insert"
    DeleteBeforeUpload = $true                                  # bestehende Rollen vorher leeren (s.u.)
    DeleteWhere        = ""                                     # optional: SOQL-Filter, leer = alle löschen
    ReferenceLookups  = @(
        [PSCustomObject]@{
            SourceColumn      = "OpportunityId"                 # Spalte im SQL-Ergebnis mit der EXTERNEN Id
            LookupSFObject    = "Opportunity"                   # Salesforce-Objekt, das geladen wird
            LookupKeyField    = "Opportunity_External_Id__c"    # externes Id-Feld auf diesem Objekt
            LookupResultField = "Id"                            # optional (Default "Id")
            Required          = $true                           # optional (Default $true)
        }
        [PSCustomObject]@{
            SourceColumn   = "ContactId"
            LookupSFObject = "Contact"
            LookupKeyField = "ContactExternalId__c"
        }
    )
}
```

- Jedes Eltern-Objekt wird pro Lauf nur **einmal** heruntergeladen (Cache), auch wenn mehrere
  Mappings dieselbe Lookup nutzen.
- Zeilen, bei denen eine `Required`-Referenz **nicht** in Salesforce gefunden wird, landen in
  `<Objekt>_unresolved.csv` im `WorkingDirectory` und werden **nicht** hochgeladen. Am Ende
  weist die Zusammenfassung darauf hin (Spalte `Unresolved`).
- Die Auflösung läuft auch bei `-DryRun` — so sieht man die Trefferquote, bevor man wirklich lädt.
- `-SkipReferenceResolution` schaltet die Auflösung komplett ab (Mappings mit `ReferenceLookups`
  werden dann so hochgeladen, wie sie aus SQL kommen).

**Alternative ohne `ReferenceLookups`:** Ist das externe Id-Feld auf dem Elternobjekt als
*External ID* indiziert, kann die Bulk API die Eltern direkt per Beziehungs-Spalte auflösen —
dann die SQL-Spalte `Opportunity.Opportunity_External_Id__c` nennen, den **externen** Wert
(nicht die SF-Id) liefern und `ReferenceLookups` weglassen.

> Alle SQL-Ergebniszeilen werden vor dem Upload normalisiert (feste Spaltenliste, `DBNull → leer`,
> ADO.NET-Rauschspalten wie `RowError`/`RowState` raus), damit jeder Batch denselben CSV-Header
> hat. Die tatsächlichen Spalten werden mit `-Verbose` als `Spalten (= CSV-Header): …` geloggt.

### Zielobjekt vor dem Upload leeren (`DeleteBeforeUpload`)

`insert` hat **kein Dedupe** — ein zweiter Lauf würde die `OpportunityContactRole`-Zeilen
verdoppeln. Ist es kein Parameter am Skriptaufruf, sondern eine **Mapping-Eigenschaft**:

```powershell
DeleteBeforeUpload = $true
DeleteWhere        = ""    # optional, rohe SOQL-WHERE-Bedingung ohne "WHERE"
```

Ablauf pro Objekt, direkt vor dem Upload:

1. `SELECT Id FROM <SFObject> [WHERE <DeleteWhere>]` per Bulk-Query
2. Ids nach `<Objekt>_delete.csv` schreiben
3. `Add-BulkJob -Operation delete` (landet im **Recycle Bin**) — mit `HardDelete = $true`
   im Mapping stattdessen `hardDelete` (endgültig, braucht die Berechtigung *Bulk API Hard Delete*)

- **`DeleteWhere` leer / nicht gesetzt = ALLE Datensätze des Objekts werden gelöscht.** Bei einem
  gemischt befüllten Objekt also einen Filter setzen, z.B.
  `DeleteWhere = "Opportunity.Account.Owner.Name = 'Data Import'"` oder
  `DeleteWhere = "CreatedById = '0057Q00000ABCDEqAAF'"`.
- Findet die Query nichts, geht es ohne Warnung direkt zum Upload (normal beim ersten Lauf).
- Bei `-DryRun` wird nur **gezählt**, nicht gelöscht (`… würden gelöscht`).
- `-SkipDeleteBeforeUpload` schaltet das global ab.
- Schlägt die Referenzauflösung für **alle** Zeilen fehl, wird **nicht** gelöscht (kein Insert → kein Delete).
- Die Zusammenfassung zeigt die Anzahl in der Spalte `Deleted`.

### Ein Objekt komplett leeren (`Operation = "truncate"`)

Ein Mapping mit `Operation = "truncate"` **überspringt SQL komplett** und leert nur das
Salesforce-Objekt — z.B. um eine History-/Staging-Tabelle vor einem Reload zu räumen. Es
braucht **keine `Query`**.

```powershell
[PSCustomObject]@{
    SFObject    = "My_Staging__c"
    Operation   = "truncate"
    DeleteWhere = ""          # optional SOQL-Filter (ohne "WHERE"); leer = ALLE Datensätze
    HardDelete  = $false      # optional: $true = endgültig statt Recycle Bin
}
```

- Gleicher Ablauf wie `DeleteBeforeUpload` (Bulk-Query der Ids → Bulk-`delete`/`hardDelete`).
- `-DryRun` zählt nur, `-SkipDeleteBeforeUpload` überspringt auch `truncate`.
- Die gelöschte Anzahl steht in der Summary-Spalte `Deleted` (und `Processed`/`Successful`).
- ⚠️ **Salesforce-System-/History-Objekte** (`OpportunityHistory`, `OpportunityFieldHistory`,
  alle `*FieldHistory`, `LoginHistory`, …) sind meist **schreibgeschützt** und lassen sich
  per API **nicht** löschen — der Delete-Job scheitert dann oder jede Zeile bekommt einen
  Fehler in `<Objekt>_delete_failed.csv`. Vorher prüfen mit
  `Get-SFSCObjectMeta -Object OpportunityHistory` (Feld `deletable`) oder mit einem engen
  `DeleteWhere` (eine einzige `Id`) testen.

## Ausführen

```powershell
# Trockenlauf: nur SQL ziehen + CSVs schreiben, kein Upload nach Salesforce
.\Invoke-Sql2SalesforceUpload.ps1 `
    -SettingsFile "C:\Pfad\zu\settings.yaml" `
    -SqlServer "localhost" -SqlDatabase "CRM" -DryRun

# Echter Lauf, Windows-Authentifizierung gegen den SQL Server
.\Invoke-Sql2SalesforceUpload.ps1 `
    -SettingsFile "C:\Pfad\zu\settings.yaml" `
    -SqlServer "localhost" -SqlDatabase "CRM"

# Echter Lauf mit SQL-Login statt Windows-Auth
$cred = Get-Credential
.\Invoke-Sql2SalesforceUpload.ps1 `
    -SettingsFile "C:\Pfad\zu\settings.yaml" `
    -SqlServer "sql01" -SqlDatabase "CRM" -SqlCredential $cred
```

Weitere Parameter:

| Parameter | Beschreibung |
|---|---|
| `-UploadBatchSize` | Zeilen pro Bulk-Job-Datei (Default 20000). Salesforce erlaubt max. 150 MB nach Base64 pro Job — bei sehr breiten Tabellen ggf. verkleinern. |
| `-WorkingDirectory` | Verzeichnis für die temporären CSV-Dateien (Default: neuer Ordner unter `%TEMP%`). |
| `-DryRun` | Nur SQL-Query ausführen und CSVs schreiben, kein `Add-BulkJob`-Upload. Referenzauflösung läuft trotzdem, `DeleteBeforeUpload` zählt nur. |
| `-SkipReferenceResolution` | `ReferenceLookups` in den Mappings ignorieren (nichts aus Salesforce nachladen). |
| `-SkipDeleteBeforeUpload` | `DeleteBeforeUpload` in den Mappings ignorieren (nichts in Salesforce löschen). |

Während des Laufs gibt das Skript pro Objekt eine Kopfzeile `[n/m] <Objekt> (Operation: ...)`
auf der Konsole aus (plus `Write-Progress`-Leiste), damit jederzeit sichtbar ist, welches Objekt
gerade verarbeitet wird.

Fehlgeschlagene Datensätze werden pro Objekt/Batch als `<Objekt>_failed_<n>.csv`, nicht auflösbare
Referenz-Zeilen als `<Objekt>_unresolved.csv`, die vor dem Upload gelöschten Ids als
`<Objekt>_delete.csv` im `WorkingDirectory` abgelegt.

## Lizenz

MIT, siehe [LICENSE](LICENSE). Autor: florian.von.bracht@apteco.de
