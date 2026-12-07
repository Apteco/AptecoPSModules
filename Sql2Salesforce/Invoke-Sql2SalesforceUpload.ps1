<#
.SYNOPSIS
    Lädt Daten aus einem SQL Server und schreibt sie über die Salesforce Bulk API v2 in
    mehrere, einzeln konfigurierbare Salesforce-Objekte (Account, Contact, Custom Objects, ...).

.DESCRIPTION
    Nutzt folgende Apteco-Module:
      - SqlPipeline        (Wrapper um SimplySql)  -> Verbindung/Query gegen den SQL Server
      - AptecoPSFramework  + Plugin "AptecoPSFramework_SalesforceSC" -> Salesforce-Auth + Bulk-Upload

    Ablauf:
      1. Settings-Datei für das Salesforce-Plugin laden (einmalig vorher erzeugt, siehe Voraussetzungen)
      2. Verbindung zum SQL Server öffnen
      3. Pro Eintrag in $objectMappings:
           - Operation "truncate": nur das Salesforce-Objekt leeren, dann weiter zum nächsten
           - sonst: SQL-Query ausführen
           - optional: Referenzspalten (externe Ids) gegen echte Salesforce-Ids auflösen
             (siehe "ReferenceLookups" weiter unten - für Objekte ohne External-Id-Feld,
             z.B. OpportunityContactRole)
           - optional: das Zielobjekt vor dem Upload leeren (siehe "DeleteBeforeUpload")
           - Ergebnis in Batches als TAB-getrennte CSV-Dateien schreiben
           - jede Batch-Datei per Add-BulkJob (Bulk API v2) nach Salesforce hochladen
      4. Zusammenfassung ausgeben

    Fortschritt:
      Vor jedem Objekt wird eine Kopfzeile "[n/m] <Objekt> (Operation: ...)" auf der Konsole
      ausgegeben, dazu eine Write-Progress-Leiste. So ist jederzeit sichtbar, welches Objekt
      gerade verarbeitet wird.

.NOTES
    Voraussetzungen (einmalig, siehe README von AptecoPSFramework_SalesforceSC):
      1. Module installiert und im PSModulePath verfügbar:
           AptecoPSFramework, SqlPipeline, PSOAuth, ConvertStrings, TestCredential, ConvertUnixTimestamp
      2. Plugin-Ordner registriert und Settings exportiert, z.B.:
           Add-PluginFolder -Path "C:\path\to\AptecoPSFramework_SalesforceSC"
           ... (siehe Plugin-README Abschnitt "3. Basic configuration") ...
           Export-Settings -Path "C:\FastStats\Scripts\AptecoPSFramework\settings\sfnpc\settings.yaml"
         Die dabei erzeugte settings.yaml wird unten über -SettingsFile referenziert.
      3. SQL Server ist erreichbar (Windows-Auth oder SQL-Login).

    Zu OpportunityContactRole (und ähnlichen Objekten ohne External-Id-Feld):
      Salesforce erlaubt auf OpportunityContactRole kein externes Id-Feld, damit ist "upsert"
      über die Bulk API unmöglich. Solche Objekte brauchen die echten Salesforce-Record-Ids
      ihrer Eltern (OpportunityId, ContactId). Dieses Skript kann die Eltern-Objekte vorher
      aus Salesforce laden, eine Map "External Id -> Salesforce Id" bilden und die Quellzeilen
      damit umschreiben - siehe "ReferenceLookups" im Mapping. Danach wird per "insert"
      geladen. Achtung: "insert" legt bei jedem Lauf neue Datensätze an (kein Dedupe); für
      wiederholte Läufe "DeleteBeforeUpload = $true" im Mapping setzen (optional mit
      "DeleteWhere"-Filter), dann wird das Zielobjekt vor dem insert per Bulk-Delete geleert.

    Author: florian.von.bracht@apteco.de

.EXAMPLE
    # Trockenlauf: nur SQL ziehen + CSVs schreiben (Referenzauflösung läuft trotzdem, damit
    # man die Trefferquote sieht), kein Upload nach Salesforce
    .\Invoke-Sql2SalesforceUpload.ps1 -SettingsFile "C:\...\settings.yaml" -SqlServer "localhost" -SqlDatabase "CRM" -DryRun

.EXAMPLE
    # Echter Lauf mit SQL-Login statt Windows-Auth
    $cred = Get-Credential
    .\Invoke-Sql2SalesforceUpload.ps1 -SettingsFile "C:\...\settings.yaml" -SqlServer "sql01" -SqlDatabase "CRM" -SqlCredential $cred
#>

[CmdletBinding()]
param(

    # --- Salesforce ---
    [Parameter(Mandatory = $true)]
    [String]$SettingsFile

    # --- SQL Server ---
    ,[Parameter(Mandatory = $true)]
     [String]$SqlServer

    ,[Parameter(Mandatory = $true)]
     [String]$SqlDatabase

    ,[Parameter(Mandatory = $false)]
     [PSCredential]$SqlCredential            # weglassen = Windows-Authentifizierung (Integrated Security)

    # --- Verhalten ---
    ,[Parameter(Mandatory = $false)]
     [Int]$UploadBatchSize = 20000           # Zeilen pro Bulk-Job-Datei. Salesforce erlaubt max. 150 MB nach Base64 pro Job.

    ,[Parameter(Mandatory = $false)]
     [String]$WorkingDirectory = ( Join-Path -Path $Env:TEMP -ChildPath "sql2sf_$( [guid]::NewGuid().ToString('N').Substring(0,8) )" )

    ,[Parameter(Mandatory = $false)]
     [Switch]$DryRun                         # Wenn gesetzt: nur SQL-Abfrage + CSV-Schreiben, kein Add-BulkJob

    ,[Parameter(Mandatory = $false)]
     [Switch]$SkipReferenceResolution        # Wenn gesetzt: "ReferenceLookups" in den Mappings ignorieren (nichts aus SF nachladen)

    ,[Parameter(Mandatory = $false)]
     [Switch]$SkipDeleteBeforeUpload         # Wenn gesetzt: "DeleteBeforeUpload" in den Mappings ignorieren (nichts in SF löschen)

)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"


#-----------------------------------------------
# 1. OBJEKT-MAPPINGS
#-----------------------------------------------

<#
    Hier steht die eigentliche Konfiguration: pro Salesforce-Objekt eine SQL-Query.

    Hinweise:
      - Die Spaltennamen der Query müssen 1:1 den Salesforce Feld-API-Namen entsprechen
        (also gleich in der Query per "AS" aliasen), das ist der CSV-Header für den Bulk-Job.
      - Operation "upsert" braucht ein ExternalIdField (ein externes Id-Feld auf dem Salesforce-Objekt).
      - Operation "delete"/"hardDelete" braucht nur eine Spalte "Id".
      - Operation "update" braucht eine Spalte "Id" statt eines ExternalIdField.
      - Operation "truncate" leert das Objekt komplett (siehe unten) - KEINE Query nötig.

    Optional: ReferenceLookups
      Für Objekte, die KEIN External-Id-Feld erlauben (z.B. OpportunityContactRole), kann man
      Referenzspalten vor dem Upload gegen echte Salesforce-Ids auflösen. Das Skript lädt dann
      die genannten Salesforce-Objekte herunter, baut eine Map "LookupKeyField -> LookupResultField"
      und ersetzt in der Quell-Spalte NUR DEN WERT (extern gelieferte Id -> Salesforce-Id).
      Der Spaltenname bleibt unverändert!

      Deshalb: die SQL-Spalte muss schon so heißen wie das Salesforce-Zielfeld, in das die
      aufgelöste Id geschrieben wird - für OpportunityContactRole also "OpportunityId" und
      "ContactId" (per "AS" so aliasen), NICHT "Opportunity.Xxx__c" o.ä.

      ReferenceLookups = @(
          [PSCustomObject]@{
              SourceColumn      = "OpportunityId"                 # SQL-Spalte (= SF-Zielfeld!) mit der EXTERNEN Id
              LookupSFObject    = "Opportunity"                   # Salesforce-Objekt, das geladen wird
              LookupKeyField    = "Opportunity_External_Id__c"    # externes Id-Feld auf diesem Salesforce-Objekt
              LookupResultField = "Id"                            # optional (Default "Id"): womit die Spalte ersetzt wird
              Required          = $true                           # optional (Default $true): unauflösbare Zeilen -> raus + Report-CSV
          }
      )

      Zeilen, bei denen eine "Required"-Referenz nicht gefunden wird, landen in
      "<Objekt>_unresolved.csv" im WorkingDirectory und werden NICHT hochgeladen.

      Alternative OHNE ReferenceLookups: Wenn das externe Id-Feld auf dem Elternobjekt als
      "External ID" indiziert ist, kann die Bulk API die Eltern direkt per Beziehungs-Spalte
      auflösen - dann die SQL-Spalte "Opportunity.Opportunity_External_Id__c" nennen, den
      EXTERNEN Wert (nicht die SF-Id) liefern und KEINE ReferenceLookups nutzen.

    Optional: DeleteBeforeUpload / DeleteWhere
      DeleteBeforeUpload = $true  ->  vor dem eigentlichen Upload werden bestehende Datensätze
      des Zielobjekts per Bulk-Delete entfernt. Damit doppelt ein wiederholter "insert"-Lauf
      (z.B. OpportunityContactRole) die Daten nicht.

        DeleteBeforeUpload = $true
        DeleteWhere        = ""     # optional: rohe SOQL-WHERE-Bedingung (ohne "WHERE"),
                                    # z.B. "CreatedById = '0057Q...'" oder "LastModifiedDate < LAST_N_DAYS:0".
                                    # Leer/nicht gesetzt = ALLE Datensätze des Objekts werden gelöscht.

      Ablauf: SELECT Id FROM <Objekt> [WHERE <DeleteWhere>] (Bulk) -> Ids in CSV ->
      Add-BulkJob -Operation delete. Findet die Query nichts, wird ohne Warnung weiter zum
      Upload gegangen. Bei -DryRun wird nur gezählt, nicht gelöscht. -SkipDeleteBeforeUpload
      schaltet das global ab. Standardmäßig landen die Datensätze im Recycle Bin; mit
      "HardDelete = $true" im Mapping wird endgültig gelöscht (braucht die Berechtigung
      "Bulk API Hard Delete").

    Operation "truncate" (nur leeren, kein Upload)
      Ein Mapping mit Operation "truncate" überspringt SQL komplett und leert nur das
      Salesforce-Objekt - praktisch, um z.B. eine History-/Staging-Tabelle vor einem Reload
      zu räumen. Es braucht KEINE Query. "DeleteWhere" (Filter) und "HardDelete" gelten
      genauso wie oben. -DryRun zählt nur, -SkipDeleteBeforeUpload überspringt auch truncate.

        [PSCustomObject]@{
            SFObject   = "My_Staging__c"
            Operation  = "truncate"
            DeleteWhere = ""            # optional; leer = ALLE Datensätze
            HardDelete  = $false        # optional
        }

      ACHTUNG: Salesforce-System-/History-Objekte (OpportunityHistory, *FieldHistory, ...)
      sind oft schreibgeschützt und lassen sich per API NICHT löschen - der Delete-Job
      scheitert dann bzw. jede Zeile bekommt einen Fehler. Vorher mit "HardDelete = $false"
      und einem engen "DeleteWhere" (eine einzige Id) testen, oder per
      Get-SFSCObjectMeta -Object <Objekt> das Feld "deletable" prüfen.
#>

$objectMappings = @(

    [PSCustomObject]@{
        SFObject        = "Account"
        Query           = @"
SELECT
    AccountExternalId__c,
    Name,
    Street__c,
    City__c,
    PostalCode__c
FROM dbo.vw_SF_Accounts
"@
        Operation       = "upsert"
        ExternalIdField = "AccountExternalId__c"
    }

    [PSCustomObject]@{
        SFObject        = "Contact"
        Query           = @"
SELECT
    ContactExternalId__c,
    AccountExternalId__c,
    FirstName,
    LastName,
    Email
FROM dbo.vw_SF_Contacts
"@
        Operation       = "upsert"
        ExternalIdField = "ContactExternalId__c"
    }

    # Beispiel: OpportunityContactRole - verknüpft Contact <-> Opportunity, hat KEIN External-Id-Feld.
    # Die SQL-Query liefert in OpportunityId / ContactId die EXTERNEN Ids aus dem Quellsystem;
    # ReferenceLookups tauscht sie vor dem "insert" gegen die echten Salesforce-Ids.
    # [PSCustomObject]@{
    #     SFObject   = "OpportunityContactRole"
    #     Query      = @"
    # SELECT
    #     OpportunityExternalId AS OpportunityId,
    #     ContactExternalId     AS ContactId,
    #     Role,
    #     IsPrimary
    # FROM dbo.vw_SF_OpportunityContactRoles
    # "@
    #     Operation          = "insert"
    #     DeleteBeforeUpload = $true    # bestehende Rollen vorher leeren, sonst verdoppelt der insert
    #     DeleteWhere        = ""       # optional: SOQL-Filter, leer = alle OpportunityContactRole löschen
    #     ReferenceLookups  = @(
    #         [PSCustomObject]@{
    #             SourceColumn   = "OpportunityId"
    #             LookupSFObject = "Opportunity"
    #             LookupKeyField = "Opportunity_External_Id__c"
    #         }
    #         [PSCustomObject]@{
    #             SourceColumn   = "ContactId"
    #             LookupSFObject = "Contact"
    #             LookupKeyField = "ContactExternalId__c"
    #         }
    #     )
    # }

    # Beispiel: ein Objekt komplett leeren (kein Upload, keine Query).
    # [PSCustomObject]@{
    #     SFObject    = "My_Staging__c"
    #     Operation   = "truncate"
    #     DeleteWhere = ""          # optional SOQL-Filter; leer = ALLE Datensätze
    #     HardDelete  = $false      # optional: $true = endgültig (Berechtigung "Bulk API Hard Delete")
    # }

)


#-----------------------------------------------
# 2. MODULE LADEN
#-----------------------------------------------

Write-Host "Lade Module..."
Import-Module AptecoPSFramework, SqlPipeline -ErrorAction Stop


#-----------------------------------------------
# 3. SALESFORCE-VERBINDUNG HERSTELLEN
#-----------------------------------------------

Write-Host "Lade Salesforce-Settings aus '$( $SettingsFile )'..."
Import-Settings -Path $SettingsFile

# Kurzer Verbindungstest; wenn der Access Token abgelaufen/ungültig ist, neuen Token holen
try {
    [void]( Get-SFSCObject -Verbose:$false )
    Write-Log "Bestehender Salesforce-Token ist gültig." -Severity VERBOSE
} catch {
    Write-Log "Kein gültiger Salesforce-Token, hole einen neuen..." -Severity INFO
    [void]( Save-NewToken )
}


#-----------------------------------------------
# 4. SQL-SERVER-VERBINDUNG HERSTELLEN
#-----------------------------------------------

$sqlConnectionName = "sql2sf_source"

$openParams = [Hashtable]@{
    Server         = $SqlServer
    Database       = $SqlDatabase
    ConnectionName = $sqlConnectionName
}
if ( $SqlCredential ) {
    $openParams.Add( "Credential", $SqlCredential )
}

Write-Log "Verbinde mit SQL Server '$( $SqlServer )', Datenbank '$( $SqlDatabase )'..." -Severity INFO
Open-SQLConnection @openParams

[void]( New-Item -ItemType Directory -Path $WorkingDirectory -Force )
Write-Log "Arbeitsverzeichnis für CSV-Dateien: '$( $WorkingDirectory )'" -Severity VERBOSE


#-----------------------------------------------
# 5. HELPER: SQL-ERGEBNISZEILEN NORMALISIEREN
#-----------------------------------------------

<#
    Je nach Provider/Modul liefert Invoke-SqlQuery mal PSCustomObjects, mal DataRows. DataRows
    schleppen .NET-Eigenschaften mit (RowError, RowState, HasErrors, ItemArray, Table), die
    sonst als zusätzliche CSV-Spalten im Bulk-Job landen und ihn mit
    "InvalidBatch : Field name not found : RowError" abbrechen lassen.

    ConvertTo-UploadRow bestimmt EINE feste Spaltenliste (aus der ersten Zeile bzw. dem
    DataTable-Schema), wirft die Rauschspalten weg, wandelt DBNull -> $null und gibt für jede
    Zeile ein sauberes PSCustomObject mit exakt diesen Spalten zurück. Damit haben auch alle
    Batches garantiert denselben CSV-Header.
#>

function ConvertTo-UploadRow {

    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][Object[]]$Rows
    )

    if ( $Rows.Count -eq 0 ) {
        return @()
    }

    $noise = @( "RowError", "RowState", "HasErrors", "ItemArray", "Table" )

    $first = $Rows[0]
    if ( $first -is [System.Data.DataRow] ) {
        $columns = @( $first.Table.Columns | ForEach-Object { $_.ColumnName } )
    } else {
        $columns = @( $first.PSObject.Properties | ForEach-Object { $_.Name } | Where-Object { $noise -notcontains $_ } )
    }

    foreach ( $row in $Rows ) {
        $o = [ordered]@{}
        foreach ( $c in $columns ) {
            $p = $row.PSObject.Properties[$c]
            $v = if ( $null -ne $p ) { $p.Value } else { $null }
            if ( $v -is [System.DBNull] ) {
                $v = $null
            }
            $o[$c] = $v
        }
        [PSCustomObject]$o
    }

}


#-----------------------------------------------
# 5b. HELPER: REFERENZSPALTEN GEGEN SALESFORCE-IDs AUFLÖSEN
#-----------------------------------------------

<#
    Manche Salesforce-Objekte (z.B. OpportunityContactRole) erlauben kein externes Id-Feld und
    können daher nicht per "upsert" über eine External Id beladen werden. Sie brauchen die
    echten Salesforce-Record-Ids ihrer Eltern.

    Get-SFSCReferenceMap lädt ein Salesforce-Objekt (per Bulk-SOQL) und liefert ein Hashtable
    "KeyField-Wert -> ResultField-Wert" (i.d.R. "External Id -> Id"). Ergebnisse werden pro
    Lauf gecacht, damit dasselbe Elternobjekt nicht mehrfach heruntergeladen wird.
#>

$script:referenceMapCache = @{}

function Get-SFSCReferenceMap {

    param(
        [Parameter(Mandatory = $true)][String]$SFObject
        ,[Parameter(Mandatory = $true)][String]$KeyField
        ,[Parameter(Mandatory = $true)][String]$ResultField
    )

    $cacheKey = "$( $SFObject )|$( $KeyField )|$( $ResultField )"
    if ( $script:referenceMapCache.ContainsKey( $cacheKey ) ) {
        Write-Log "    Nutze gecachte Map für '$( $SFObject )' ($( $script:referenceMapCache[$cacheKey].Count ) Einträge)" -Severity VERBOSE
        return $script:referenceMapCache[$cacheKey]
    }

    Write-Log "    Lade '$( $SFObject )' ($( $KeyField ) -> $( $ResultField )) aus Salesforce für die Referenzauflösung..." -Severity INFO

    # Bulk-Query, damit auch grosse Objekte (> 2000 Records) vollständig kommen
    $data = @( Get-SFSCObjectData -Object $SFObject -Fields $KeyField, $ResultField -Where "$( $KeyField ) != null" -Limit -1 -Bulk -Verbose:$false )

    $map   = @{}
    $dupes = 0
    foreach ( $d in $data ) {
        $k = [String]$d.$KeyField
        if ( [String]::IsNullOrWhiteSpace( $k ) ) {
            continue
        }
        if ( $map.ContainsKey( $k ) ) {
            $dupes++
            continue
        }
        $map[$k] = [String]$d.$ResultField
    }

    $dupeHint = ""
    if ( $dupes -gt 0 ) {
        $dupeHint = " ($( $dupes ) mehrdeutige Schlüssel ignoriert - erster Treffer gewinnt)"
    }
    Write-Log "    $( $map.Count ) eindeutige '$( $SFObject )'-Schlüssel geladen$( $dupeHint )" -Severity INFO

    $script:referenceMapCache[$cacheKey] = $map
    return $map

}

function Resolve-ReferenceColumn {

    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][Object[]]$Rows
        ,[Parameter(Mandatory = $true)][Object[]]$Lookups
    )

    # Lookups normalisieren + Maps holen
    $prepared = [System.Collections.Generic.List[object]]::new()
    foreach ( $lu in $Lookups ) {

        $names = $lu.PSObject.Properties.Name
        if ( $names -notcontains "SourceColumn" -or $names -notcontains "LookupSFObject" -or $names -notcontains "LookupKeyField" ) {
            throw "ReferenceLookups-Eintrag braucht mindestens SourceColumn, LookupSFObject und LookupKeyField."
        }

        $resultField = "Id"
        if ( $names -contains "LookupResultField" -and -not [String]::IsNullOrWhiteSpace( $lu.LookupResultField ) ) {
            $resultField = $lu.LookupResultField
        }

        $required = $true
        if ( $names -contains "Required" ) {
            $required = [Boolean]$lu.Required
        }

        [void]$prepared.Add( [PSCustomObject]@{
            SourceColumn = $lu.SourceColumn
            Required     = $required
            ResultField  = $resultField
            Map          = ( Get-SFSCReferenceMap -SFObject $lu.LookupSFObject -KeyField $lu.LookupKeyField -ResultField $resultField )
        } )

    }

    $resolved   = [System.Collections.Generic.List[object]]::new()
    $unresolved = [System.Collections.Generic.List[object]]::new()

    foreach ( $row in $Rows ) {

        # Kopie der Zeile als geordnetes Hashtable - Spaltenreihenfolge bleibt = CSV-Header
        $copy = [ordered]@{}
        foreach ( $p in $row.PSObject.Properties ) {
            $copy[$p.Name] = $p.Value
        }

        $missing = [System.Collections.Generic.List[string]]::new()
        foreach ( $pl in $prepared ) {
            $extVal = [String]$copy[$pl.SourceColumn]
            if ( $pl.Map.ContainsKey( $extVal ) ) {
                $copy[$pl.SourceColumn] = $pl.Map[$extVal]
            } elseif ( $pl.Required ) {
                [void]$missing.Add( "$( $pl.SourceColumn )='$( $extVal )'" )
            }
        }

        if ( $missing.Count -eq 0 ) {
            [void]$resolved.Add( [PSCustomObject]$copy )
        } else {
            $copy["_UnresolvedReferences"] = ( $missing -join "; " )
            [void]$unresolved.Add( [PSCustomObject]$copy )
        }

    }

    [PSCustomObject]@{
        Resolved   = @( $resolved.ToArray() )
        Unresolved = @( $unresolved.ToArray() )
    }

}


#-----------------------------------------------
# 5c. HELPER: ZIELOBJEKT VOR DEM UPLOAD LEEREN
#-----------------------------------------------

<#
    Fragt alle Ids des Zielobjekts (optional gefiltert per SOQL-WHERE) per Bulk-Query ab und
    löscht sie in einem Bulk-Delete-Job. Genutzt von "DeleteBeforeUpload" (vor einem insert)
    und von Operation "truncate" (nur leeren, kein Upload).

    Gibt die Anzahl erfolgreich gelöschter Datensätze zurück (0, wenn nichts zu löschen war).
#>

function Clear-SFSCTargetObject {

    param(
         [Parameter(Mandatory = $true)][String]$SFObject
        ,[Parameter(Mandatory = $false)][String]$Where = ""
        ,[Parameter(Mandatory = $false)][Switch]$HardDelete  # endgültig löschen (kein Recycle Bin); braucht die Berechtigung "Bulk API Hard Delete"
        ,[Parameter(Mandatory = $false)][Switch]$CountOnly    # -DryRun: nur zählen, nicht löschen
    )

    $operation = "delete"
    if ( $HardDelete ) {
        $operation = "hardDelete"
    }

    $soql = "SELECT Id FROM $( $SFObject )"
    if ( -not [String]::IsNullOrWhiteSpace( $Where ) ) {
        $soql += " WHERE $( $Where )"
    }

    Write-Log "  Ermittle zu löschende '$( $SFObject )'-Datensätze: $( $soql )" -Severity INFO
    $existing = @( Invoke-SFSCQuery -Query $soql -Bulk -Verbose:$false )

    if ( $existing.Count -eq 0 ) {
        Write-Log "  Keine bestehenden '$( $SFObject )'-Datensätze zum Löschen gefunden" -Severity INFO
        return 0
    }

    if ( $CountOnly ) {
        Write-Log "  DryRun aktiv: $( $existing.Count ) '$( $SFObject )'-Datensätze würden gelöscht ($( $operation ))" -Severity INFO
        return 0
    }

    $deletePath = Join-Path -Path $WorkingDirectory -ChildPath "$( $SFObject )_delete.csv"
    [IO.File]::WriteAllLines( $deletePath, ( $existing | Select-Object Id | ConvertTo-Csv -NoTypeInformation -Delimiter "`t" ) )
    Write-Log "  $( $existing.Count ) Ids -> '$( $deletePath )', starte Bulk-$( $operation )..." -Severity INFO

    $deleteJob = Add-BulkJob -Object $SFObject -Operation $operation -Path $deletePath -ColumnDelimiter "TAB" -LineEnding "CRLF" `
        -DownloadFailures -FailureFilename ( Join-Path -Path $WorkingDirectory -ChildPath "$( $SFObject )_delete_failed.csv" )

    Write-Log "  Löschung: $( $deleteJob.processed ) verarbeitet, $( $deleteJob.successful ) erfolgreich, $( $deleteJob.failed ) fehlgeschlagen" -Severity INFO
    if ( $deleteJob.failed -gt 0 ) {
        Write-Log "  $( $deleteJob.failed ) Löschungen fehlgeschlagen, Details in '$( $SFObject )_delete_failed.csv'" -Severity WARNING
    }

    return $deleteJob.successful

}


#-----------------------------------------------
# 5d. HELPER: EIN OBJEKT VERARBEITEN
#-----------------------------------------------

function Invoke-ObjectUpload {

    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Mapping
    )

    $mappingNames = $Mapping.PSObject.Properties.Name

    Write-Log "=== $( $Mapping.SFObject ) ===" -Severity INFO

    $hardDelete = ( $mappingNames -contains "HardDelete" ) -and ( [Boolean]$Mapping.HardDelete )

    $deleteWhere = ""
    if ( $mappingNames -contains "DeleteWhere" -and -not [String]::IsNullOrWhiteSpace( $Mapping.DeleteWhere ) ) {
        $deleteWhere = $Mapping.DeleteWhere
    }

    #-----------------------------------------------
    # SONDERFALL: NUR LEEREN (Operation "truncate", keine SQL-Query, kein Upload)
    #-----------------------------------------------

    if ( $Mapping.Operation -eq "truncate" ) {

        if ( $SkipDeleteBeforeUpload ) {
            Write-Log "  Operation 'truncate', aber -SkipDeleteBeforeUpload gesetzt -> '$( $Mapping.SFObject )' wird NICHT geleert" -Severity WARNING
            return [PSCustomObject]@{ Object = $Mapping.SFObject; Processed = 0; Successful = 0; Failed = 0; Unresolved = 0; Deleted = 0 }
        }

        if ( $deleteWhere -eq "" ) {
            Write-Log "  truncate: leere ALLE '$( $Mapping.SFObject )'-Datensätze" -Severity WARNING
        } else {
            Write-Log "  truncate: leere '$( $Mapping.SFObject )'-Datensätze mit Filter '$( $deleteWhere )'" -Severity INFO
        }

        $truncated = Clear-SFSCTargetObject -SFObject $Mapping.SFObject -Where $deleteWhere -HardDelete:$hardDelete -CountOnly:$DryRun

        return [PSCustomObject]@{ Object = $Mapping.SFObject; Processed = $truncated; Successful = $truncated; Failed = 0; Unresolved = 0; Deleted = $truncated }

    }

    if ( $mappingNames -notcontains "Query" -or [String]::IsNullOrWhiteSpace( $Mapping.Query ) ) {
        throw "Mapping für '$( $Mapping.SFObject )' hat keine 'Query'. Nur Operation 'truncate' kommt ohne Query aus."
    }

    if ( $Mapping.Operation -eq "upsert" ) {
        if ( $mappingNames -notcontains "ExternalIdField" -or [String]::IsNullOrWhiteSpace( $Mapping.ExternalIdField ) ) {
            throw "Mapping für '$( $Mapping.SFObject )': Operation 'upsert' braucht ein 'ExternalIdField'."
        }
        if ( $Mapping.ExternalIdField -like "*.*" ) {
            throw "Mapping für '$( $Mapping.SFObject )': 'ExternalIdField' ('$( $Mapping.ExternalIdField )') darf kein Beziehungspfad sein - 'upsert' braucht ein echtes External-Id-Feld auf '$( $Mapping.SFObject )' selbst. Objekte ohne solches Feld (OpportunityContactRole, CampaignMemberStatus, ...): Operation 'insert' + ReferenceLookups nutzen."
        }
    }

    Write-Log "Lade Daten via SQL-Query..." -Severity VERBOSE

    $rows = @( ConvertTo-UploadRow -Rows @( Invoke-SqlQuery -ConnectionName $sqlConnectionName -Query $Mapping.Query ) )
    Write-Log "  $( $rows.Count ) Zeilen aus SQL Server geladen" -Severity INFO

    if ( $rows.Count -gt 0 ) {
        Write-Log "  Spalten (= CSV-Header): $( ( $rows[0].PSObject.Properties.Name ) -join ', ' )" -Severity VERBOSE
    }

    if ( $rows.Count -eq 0 ) {
        Write-Log "  Keine Daten, überspringe Upload" -Severity INFO
        return [PSCustomObject]@{ Object = $Mapping.SFObject; Processed = 0; Successful = 0; Failed = 0; Unresolved = 0; Deleted = 0 }
    }

    #-----------------------------------------------
    # OPTIONAL: REFERENZSPALTEN AUFLÖSEN
    #-----------------------------------------------

    $unresolvedCount = 0
    $deletedCount    = 0
    $hasLookups = ( $mappingNames -contains "ReferenceLookups" ) -and ( @( $Mapping.ReferenceLookups ).Count -gt 0 )

    if ( $hasLookups -and $SkipReferenceResolution ) {
        Write-Log "  ReferenceLookups konfiguriert, aber -SkipReferenceResolution gesetzt -> Referenzen werden NICHT aufgelöst" -Severity WARNING
    } elseif ( $hasLookups ) {

        Write-Log "  Löse Referenzspalten gegen Salesforce-Ids auf..." -Severity INFO
        $res = Resolve-ReferenceColumn -Rows $rows -Lookups @( $Mapping.ReferenceLookups )

        $unresolvedCount = $res.Unresolved.Count
        if ( $unresolvedCount -gt 0 ) {

            $unresolvedPath = Join-Path -Path $WorkingDirectory -ChildPath "$( $Mapping.SFObject )_unresolved.csv"
            [IO.File]::WriteAllLines( $unresolvedPath, ( $res.Unresolved | ConvertTo-Csv -NoTypeInformation -Delimiter "`t" ) )

            Write-Log "  $( $unresolvedCount ) von $( $rows.Count ) Zeilen nicht auflösbar (fehlende Eltern-Records in Salesforce). Details: '$( $unresolvedPath )'" -Severity WARNING
            $res.Unresolved | Group-Object "_UnresolvedReferences" | Sort-Object Count -Descending | Select-Object -First 10 | ForEach-Object {
                Write-Log "    $( $_.Count )x $( $_.Name )" -Severity WARNING
            }

        }

        $rows = @( $res.Resolved )
        Write-Log "  $( $rows.Count ) Zeilen mit aufgelösten Salesforce-Ids bereit für den Upload" -Severity INFO

        if ( $rows.Count -eq 0 ) {
            Write-Log "  Keine auflösbaren Zeilen, überspringe Upload (und Delete)" -Severity WARNING
            return [PSCustomObject]@{ Object = $Mapping.SFObject; Processed = 0; Successful = 0; Failed = 0; Unresolved = $unresolvedCount; Deleted = 0 }
        }

    }

    #-----------------------------------------------
    # OPTIONAL: ZIELOBJEKT VOR DEM UPLOAD LEEREN
    #-----------------------------------------------

    $wantsDelete = ( $mappingNames -contains "DeleteBeforeUpload" ) -and ( [Boolean]$Mapping.DeleteBeforeUpload )

    if ( $wantsDelete -and $SkipDeleteBeforeUpload ) {
        Write-Log "  DeleteBeforeUpload konfiguriert, aber -SkipDeleteBeforeUpload gesetzt -> es wird nichts gelöscht" -Severity WARNING
    } elseif ( $wantsDelete -and @( "delete", "hardDelete" ) -contains $Mapping.Operation ) {
        Write-Log "  DeleteBeforeUpload wird bei Operation '$( $Mapping.Operation )' ignoriert" -Severity WARNING
    } elseif ( $wantsDelete ) {

        if ( $deleteWhere -eq "" ) {
            Write-Log "  DeleteBeforeUpload: leere ALLE '$( $Mapping.SFObject )'-Datensätze vor dem Upload" -Severity WARNING
        } else {
            Write-Log "  DeleteBeforeUpload: leere '$( $Mapping.SFObject )'-Datensätze mit Filter '$( $deleteWhere )'" -Severity INFO
        }

        $deletedCount = Clear-SFSCTargetObject -SFObject $Mapping.SFObject -Where $deleteWhere -HardDelete:$hardDelete -CountOnly:$DryRun

    }

    #-----------------------------------------------
    # BATCHWEISE HOCHLADEN
    #-----------------------------------------------

    $totalProcessed  = 0
    $totalSuccessful = 0
    $totalFailed     = 0
    $batches         = [Math]::Ceiling( $rows.Count / $UploadBatchSize )

    for ( $i = 0; $i -lt $batches; $i++ ) {

        $start = $i * $UploadBatchSize
        $end   = [Math]::Min( $start + $UploadBatchSize, $rows.Count ) - 1
        $chunk = $rows[$start..$end]

        $csvPath    = Join-Path -Path $WorkingDirectory -ChildPath "$( $Mapping.SFObject )_$( $i ).csv"
        $csvContent = $chunk | ConvertTo-Csv -NoTypeInformation -Delimiter "`t"
        [IO.File]::WriteAllLines( $csvPath, $csvContent )   # schreibt UTF8 mit BOM, wie von der Bulk API erwartet

        $sizeMB = [Math]::Ceiling( ( Get-Item -Path $csvPath ).Length / [Math]::Pow(2,20) )
        if ( $sizeMB -gt 110 ) {
            Write-Log "  Batch $( $i + 1 ) ist $( $sizeMB ) MB groß, das ist nahe am 150 MB Limit (nach Base64). -UploadBatchSize reduzieren!" -Severity WARNING
        }

        Write-Log "  Batch $( $i + 1 )/$( $batches ): $( $chunk.Count ) Zeilen -> '$( $csvPath )' ($( $sizeMB ) MB)" -Severity INFO

        if ( $DryRun ) {
            Write-Log "  DryRun aktiv, überspringe Add-BulkJob" -Severity INFO
            continue
        }

        $jobParams = [Hashtable]@{
            Object           = $Mapping.SFObject
            Path             = $csvPath
            Operation        = $Mapping.Operation
            ColumnDelimiter  = "TAB"
            LineEnding       = "CRLF"
            DownloadFailures = $true
            FailureFilename  = ( Join-Path -Path $WorkingDirectory -ChildPath "$( $Mapping.SFObject )_failed_$( $i ).csv" )
        }
        if ( $Mapping.Operation -eq "upsert" ) {
            $jobParams.Add( "ExternalIdFieldName", $Mapping.ExternalIdField )
        }

        $job = Add-BulkJob @jobParams

        $totalProcessed  += $job.processed
        $totalSuccessful += $job.successful
        $totalFailed     += $job.failed

        if ( $job.failed -gt 0 ) {
            Write-Log "  $( $job.failed ) Datensätze fehlgeschlagen, Details in '$( $jobParams.FailureFilename )'" -Severity WARNING
            $job.failureObj | Group-Object "sf__Error" | Sort-Object Count -Descending | ForEach-Object {
                Write-Log "    $( $_.Count )x '$( $_.Name )'" -Severity WARNING
            }
        }

    }

    Write-Log "  Fertig: $( $totalProcessed ) verarbeitet, $( $totalSuccessful ) erfolgreich, $( $totalFailed ) fehlgeschlagen, $( $unresolvedCount ) nicht auflösbar, $( $deletedCount ) vorher gelöscht" -Severity INFO

    return [PSCustomObject]@{
        Object     = $Mapping.SFObject
        Processed  = $totalProcessed
        Successful = $totalSuccessful
        Failed     = $totalFailed
        Unresolved = $unresolvedCount
        Deleted    = $deletedCount
    }

}


#-----------------------------------------------
# 6. ALLE OBJEKTE ABARBEITEN
#-----------------------------------------------

$results   = [System.Collections.ArrayList]@()
$objIndex  = 0
$objTotal  = $objectMappings.Count

try {

    foreach ( $mapping in $objectMappings ) {

        $objIndex++

        # --- deutlich sichtbar machen, welches Objekt gerade dran ist ---
        Write-Host ""
        Write-Host "==============================================================" -ForegroundColor Cyan
        Write-Host " [$( $objIndex )/$( $objTotal )] Salesforce-Objekt: $( $mapping.SFObject )   (Operation: $( $mapping.Operation ))" -ForegroundColor Cyan
        Write-Host "==============================================================" -ForegroundColor Cyan
        Write-Progress -Activity "Sql2Salesforce Upload" -Status "[$( $objIndex )/$( $objTotal )] $( $mapping.SFObject )" -PercentComplete ( ( $objIndex - 1 ) / $objTotal * 100 )

        try {
            [void]( $results.Add( ( Invoke-ObjectUpload -Mapping $mapping ) ) )
        } catch {
            Write-Log "Fehler beim Upload von '$( $mapping.SFObject )': $( $_.Exception.Message )" -Severity ERROR
            [void]( $results.Add( [PSCustomObject]@{ Object = $mapping.SFObject; Processed = 0; Successful = 0; Failed = -1; Unresolved = 0; Deleted = 0 } ) )
        }

    }

} finally {

    Write-Progress -Activity "Sql2Salesforce Upload" -Completed
    Close-SqlConnection -ConnectionName $sqlConnectionName -ErrorAction SilentlyContinue

}


#-----------------------------------------------
# 7. ZUSAMMENFASSUNG
#-----------------------------------------------

Write-Host ""
Write-Host "=== Zusammenfassung ==="
$results | Format-Table -AutoSize

$failedObjects = @( $results | Where-Object { $_.Failed -ne 0 } )
if ( $failedObjects.Count -gt 0 ) {
    Write-Warning "Es gab Fehler bei: $( ( $failedObjects.Object ) -join ', ' ). Details siehe Logfile und CSV-Dateien in '$( $WorkingDirectory )'."
}

$unresolvedObjects = @( $results | Where-Object { $_.Unresolved -gt 0 } )
if ( $unresolvedObjects.Count -gt 0 ) {
    Write-Warning "Nicht auflösbare Referenzen bei: $( ( $unresolvedObjects.Object ) -join ', ' ). Siehe '<Objekt>_unresolved.csv' in '$( $WorkingDirectory )'."
}

$deletedObjects = @( $results | Where-Object { $_.Deleted -gt 0 } )
if ( $deletedObjects.Count -gt 0 ) {
    Write-Host "In Salesforce gelöscht (DeleteBeforeUpload / truncate): $( ( $deletedObjects | ForEach-Object { "$( $_.Object ) ($( $_.Deleted ))" } ) -join ', ' )."
}
