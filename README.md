# sqmPartitionTool

Teil der [powershelldba.de](https://www.powershelldba.de) SQL-Server-Tools von [Uwe Janke](https://www.powershelldba.de) — Projektseite: [powershelldba.de/sqmpartitiontool](https://www.powershelldba.de/sqmpartitiontool/)

Automatische SQL-Server-Tabellen-Partitionierung — GUI und CLI.

Baut auf [dbatools](https://dbatools.io) und [sqmSQLTool](https://github.com/JankeUwe/sqmSQLTool)
auf (Logging, Konfiguration, WinForms-Theme werden von sqmSQLTool wiederverwendet). Daten werden
mit den Kopierroutinen von [sqmDataTransfer](https://github.com/JankeUwe/sqmDataTransfer) uebertragen
(SqlBulkCopy, chunkweise, fortsetzbar).

## Funktionsumfang

- Bestehende (nicht partitionierte) Tabelle in eine partitionierte Tabelle
  umwandeln — Partitionsspalte wählen, Min/Max der vorhandenen Daten erkennen,
  Granularität (Monat/Quartal/Jahr) und Filegroup-Strategie festlegen.
- Automatische Sliding-Window-Erweiterung (neue, leere Partitionen im Voraus
  anlegen) über einen SQL-Agent-Job.
- Automatisches Entfernen alter Partitionen nach konfigurierbarer Aufbewahrung
  (Monate/Jahre), optional mit Auslagerung in eine Archiv-Datenbank auf
  derselben Instanz — über einen zweiten SQL-Agent-Job.
- Ad-hoc-Retention (`Invoke-sqmPartitionRetention`) — dieselbe Aufbewahrungslogik
  sofort und fuer eine einzelne Tabelle ausloesen, ohne auf den Job zu warten
  oder die Tabelle vorher zu registrieren.
- Vollstaendige Migration einer aktiven Tabelle in eine separate Archiv-Datenbank
  (`Invoke-sqmTableArchiveMigration`) — monatsweise per MERGE, fortsetzbar, mit
  optionalem Cutover (Quelltabelle wird durch eine View auf die Archiv-Kopie
  ersetzt, bestehender Anwendungscode laeuft unveraendert weiter).
- Bereits partitionierte Tabelle als neue, eigenstaendige Kopie mit ANDERER
  Partitionierung (Granularitaet/Filegroup-Strategie) in eine andere Datenbank
  kopieren (`Copy-sqmPartitionedTable`) — resumable, ohne Cutover, die
  Quelltabelle bleibt vollstaendig unveraendert aktiv. Wahlweise nur die leere,
  neu partitionierte Zieltabelle anlegen (`-CreateTableOnly`) und spaeter kopieren.
- Neue Filegroups auf einem Laufwerk der Wahl anlegen (`-FilePath`, Verzeichnis
  auf dem Server, wird bei Bedarf angelegt), bei Konvertierung, Archiv-Migration
  und Kopie, in der GUI mit Laufwerksliste und freiem Platz.
- Partitionierung einer Tabelle vollstaendig wieder entfernen
  (`Remove-sqmTablePartitioning`) — alle Indizes zurueck auf eine Filegroup,
  Partition Scheme/Function droppen, optional die leeren Filegroups samt Dateien
  entfernen, Wartungsregistrierung loeschen. Vorher Platzpruefung der Ziel-Filegroup.
  Mit `-TruncateData` fuer bereits archivierte Tabellen (`<X>_Original` nach dem
  Cutover): erst leeren (nach Abgleich mit der Archiv-Tabelle), dann entpartitionieren.
  In der GUI ueber *Remove partitioning...* in der Tabellenauswahl.
- WinForms-GUI-Assistent (`Show-sqmPartitionToolGui`) und vollständige CLI
  (alle Kernfunktionen sind eigenständig aus der PowerShell-Konsole nutzbar).

## Voraussetzungen

- PowerShell 5.1+
- Modul `dbatools`
- Modul `sqmSQLTool`
- Modul `sqmDataTransfer` (ab 0.1.23.0)

## Installation

```powershell
Import-Module "C:\CCM\SQL-Tools\sqmPartitionTool\sqmPartitionTool.psd1"
```

## Schnellstart

```powershell
# GUI-Assistent
Show-sqmPartitionToolGui -SqlInstance "SQL01"

# CLI: bestehende Tabelle partitionieren
Invoke-sqmTablePartitionConversion -SqlInstance "SQL01" -Database "Sales" `
    -Schema "dbo" -Table "OrderHistory" -PartitionColumn "OrderDate" `
    -Granularity Month

# Wartungs-Jobs anlegen (Erweiterung + Retention)
New-sqmPartitionExtendJob -SqlInstance "SQL01"
New-sqmPartitionRetentionJob -SqlInstance "SQL01"

# AlwaysOn: wird automatisch erkannt - Job auf allen Replikaten
# Registry: eigene Datenbank sqmAdmin (-RegistryDatabase), in einer AG Mitglied der Gruppe
# (-LocalOnly = nur diese Instanz)
New-sqmPartitionExtendJob    -SqlInstance "AGLISTENER01"
New-sqmPartitionRetentionJob -SqlInstance "AGLISTENER01"

# Partitionierung wieder entfernen (erst ansehen, dann ausfuehren)
Remove-sqmTablePartitioning -SqlInstance "SQL01" -Database "Sales" `
    -Schema "dbo" -Table "OrderHistory" -RemoveEmptyFilegroups -WhatIf
```

Siehe [docs/AdminHandbuch.md](docs/AdminHandbuch.md) (English: [docs/AdminHandbook.en.md](docs/AdminHandbook.en.md)) für detaillierte Ablaufplaene je Szenario
und [CHANGELOG.md](CHANGELOG.md) für die Versionshistorie.

## Lizenz

MIT — siehe [LICENSE](LICENSE).
