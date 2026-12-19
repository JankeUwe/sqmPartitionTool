# sqmPartitionTool — Changelog

## [1.21.0.0] — 2026-12-19

### Registry moves from master into its own database

`master` is not replicated by AlwaysOn, and a table inside the application database could be removed
by a vendor update. The registry now lives in its own database (default `sqmAdmin`, changeable with
`-RegistryDatabase`, stored per instance). For a table in an availability group the database is added
to that group, with one database per group (`sqmAdmin_<AG>`); non-AG databases on such an instance
use `sqmAdmin_local`.

- **Upgrade:** update the module on all nodes, then run `Move-sqmPartitionRegistry` (also done by
  `Register-sqmPartitionTable` and the job functions) and recreate the jobs with `-Update`. The old
  table in `master` is renamed, not deleted, once everything has been taken over.
- New `Move-sqmPartitionRegistry`. `Sync-sqmPartitionRegistry` is deprecated and calls it.
- `master.dbo.sqm_ExtendPartitionWindow` is now a dispatcher over all writable registry databases.
- The extend procedure reports registered tables that are no longer partitioned on their scheme.
- GUI step 6 has a prefilled `Registry Database` field.
- `-LocalOnly` on `Register-` / `Remove-sqmPartitionRegistration` has no effect any more.
- Automatic seeding is required to add the registry database to an AG; otherwise it has to be
  created and added manually.
- Tested: SQL Server 2025 container (PowerShell 7 and 5.1) and a clusterless AG with two SQL 2022
  containers (two AGs, local database, later AG join, forced failover). Not tested: WSFC and
  listener, distributed AG, manual seeding, the retention sweep job under SQL Agent.

## [1.20.1.0] — 2026-12-19

### Retention without archive uses TRUNCATE; SWITCH with compressed partitions fixed

- Fix: `Invoke-sqmPartitionArchive` / `Invoke-sqmPartitionRetention` / retention job failed with
  `SWITCH PARTITION ... different values for the DATA_COMPRESSION option` on ROW/PAGE compressed
  partitions. The staging table now takes over the compression of the source partition.
- Without an archive database the partition is emptied with `TRUNCATE TABLE ... WITH (PARTITIONS (n))`
  (no staging table, no SWITCH), then `MERGE RANGE` as before. SQL Server older than 2016 and
  replicated or CDC tables keep using SWITCH.

## [1.20.0.0] — 2026-12-11

### AlwaysOn: automatic distribution to all replicas

Before, the retention/extend job and registry changes had to be distributed to every node by hand
(`-AllReplicas`, `Sync-sqmPartitionRegistry`). A forgotten node meant: no job, or an old registry,
after a failover. This is now automatic when the instance belongs to an availability group
(listener or any replica as `-SqlInstance`).

- `New-sqmPartitionRetentionJob` / `New-sqmPartitionExtendJob`: create the job on EVERY replica and
  sync the registry without `-AllReplicas`. New `-LocalOnly` switch restores the old single-instance
  behaviour. `-AllReplicas` stays for compatibility (only adds a warning if there is no AG).
- `Register-sqmPartitionTable`: after the registry MERGE the registry is synced to all replicas
  (`Sync-sqmPartitionRegistry -NoDelete`, upsert only). A failed replica produces a warning. New `-LocalOnly`.
- `Remove-sqmPartitionRegistration`: the same deactivate/purge statement is executed on all other
  replicas (targeted, no full sync that could overwrite entries of other AGs). A failed replica
  produces a warning, because that replica would keep applying retention after a failover. New `-LocalOnly`.
- `Invoke-sqmPartitionRetention -WhatIf` (and the `-Confirm` prompt) now lists every partition that
  would be removed (number, boundary, rows, MB); the result object has a new `Partitions` property.

## [1.19.1.0] — 2026-11-05

### Start menu entry for the GUI

- `Install.ps1` creates a Start menu entry `sqmPartitionTool` after a successful import test
  (`Show-sqmPartitionToolGui`, no console window, own icon `Assets\sqmPartitionTool.ico`).
  AllUsers: Start menu of all users, CurrentUser: the user's own Start menu. The other shortcut is
  removed so no duplicate entry appears. Same pattern as sqmSQLTool, sqmOlaBackupBuilder and
  sqmRobocopyGui.

## [1.19.0.0] — 2026-11-05

### AlwaysOn / availability groups

The maintenance jobs and the registry were written for a single instance. In an availability group
they broke in three ways: Agent jobs and `master` (registry) are not replicated, so a failover left
the new primary without job and without registry; on a secondary the database is not writable, so
the jobs failed there; and `ADD FILE` is replayed on the secondaries at the identical path, which
suspends the database on a replica where the directory is missing.

- `sqm_ExtendPartitionWindow` and `jobs/Invoke-sqmPartitionRetentionSweep.ps1` skip a database that
  is not locally `ONLINE` and `READ_WRITE` (secondary replica, `RESTORING`, log shipping standby,
  `READ_ONLY`) without an error and report the count (`uebersprungen (nicht schreibbar/Secondary)`).
  The same job can therefore run on every replica, only the current primary works. A database that
  does not exist locally is still an error.
- New `-AllReplicas` on `New-sqmPartitionExtendJob` and `New-sqmPartitionRetentionJob`: creates the
  job on every replica of the availability groups of `-SqlInstance` (the listener is fine), each
  with its own instance name, then syncs the registry. The retention job copies the sweep script
  to remote hosts via `\\<Host>\C$` (before, it was always copied locally). Without AlwaysOn the
  switch is ignored with a warning.
- New `Sync-sqmPartitionRegistry`: copies `master.dbo.sqm_PartitionRegistry` from the source
  (primary/listener) to the other replicas or to explicit `-TargetInstance` values via MERGE
  (insert, update, delete of rows missing on the source, `-NoDelete`, `-WhatIf`).
  `LastExtendedAt`/`LastRetentionRunAt` are not overwritten.
- `New-sqmPartitionFilegroupPlan` (and with it the conversion and `Copy-sqmPartitionedTable`)
  checks before `ADD FILE` that the directory exists on all other replicas of the database's
  availability group and aborts naming the replica. New `-SkipReplicaPathCheck`.
- New private helpers `Get-sqmAgReplica` and `Test-sqmAgReplicaPath`.
- Docs: new section 4a in the admin handbook, new English handbook `docs/AdminHandbook.en.md`
  (PDF via `Tools/Build-AdminHandbookPdf.py --lang en`).
- Tested in the lab (SQL Server 2025 container): skip logic with a `READ_ONLY` database in the
  procedure and in the sweep script (and not skipped when `READ_WRITE`), registry sync between two
  instances (insert, update, delete, `-NoDelete`, apostrophe in a table name, preserved
  `LastExtendedAt`), non-AG behavior of the new functions. Not tested: replica detection and the
  path check across real secondaries (no availability group in the lab).

## [1.18.1.0] — 2026-10-17

### Development: duplicate parameter binding check extended

- `Tools/Test-DuplicateParameterBinding.ps1` (runs in the pre-push hook) now checks **every key** of a splatted
  hashtable, not just common parameters. Trigger: sqmSQLTool 1.9.178.0 had
  `$connParams = @{ SqlInstance; SqlCredential; Database }` plus `Invoke-DbaQuery @connParams -Database 'master'`,
  which throws `ParameterAlreadyBound` under Windows PowerShell 5.1 while PowerShell 7 silently lets the explicit
  value win.
- Keys are tracked per function in text order up to the call: hashtable literals (also `[ordered]`),
  `$p['X'] =`, `$p.X =`, `.Add()`, `+= @{}`, copies via `.Clone()` or assignment. `.Remove()` before the call,
  an unconditional reassignment and `.Clear()` prevent false positives; assignments in an if branch do not
  count for the else branch.
- Abbreviations: common parameters via alias (`-ea`) and unique prefix; functions defined in the repository via
  their `param()` block including `[Alias()]`. Foreign commands (dbatools) only by exact name, so `-Query` next
  to `QueryTimeout` is no hit.
- New switch `-PassThru`. 13 Pester tests in `tests/Test-DuplicateParameterBinding.Tests.ps1`, including a run
  under `powershell.exe` 5.1 confirming the old pattern fails and the `.Clone()` fix works.
- Run over this repository: no hits. No module code changed.

## [1.18.0.0] — 2026-10-07

### `Remove-sqmTablePartitioning -TruncateData`: empty an archived table, then unpartition it

For the table left behind by an archive migration cutover (`<X>_Original`, data already in the
archive database, `<X>` is a view onto it): instead of rebuilding terabytes onto one filegroup,
the table is emptied with `TRUNCATE TABLE` first, the unpartitioning then takes seconds and the
partition filegroups become free.

- Checked before anything changes, from metadata only (no scan): the archive table exists, is not
  the table itself and has at least as many rows as the table to be emptied. Without
  `-ArchiveTable 'Db.Schema.Table'` it is derived from the view `<X>` for a table named
  `<X>_Original`. `-SkipArchiveCheck` turns the comparison off (warning).
- Blocked with a clear message when TRUNCATE would fail: foreign keys from other tables, indexed
  views, replication, CDC.
- On top of the normal confirmation, a separate prompt before the TRUNCATE that
  `-Confirm:$false` does not suppress; only `-Force` does (unattended runs). In a non-interactive
  session without `-Force` the call stops with a clear message, nothing changed.
- GUI: *Delete ALL data first (TRUNCATE)* in the *Remove partitioning* dialog (never pre-selected),
  optional archive table field, own warning dialog.

### Space check before unpartitioning

Without `-TruncateData` the function now checks before any change whether the table (all indexes,
reserved pages) fits into the target filegroup: free space inside its files plus possible
autogrowth up to the volume (`sys.dm_os_volume_stats`) or file limit. Not enough: error with the
numbers. Tight (less than 20 % margin for sort space) or growth needed: warning. FULL recovery
model and more than 1 GB: warning about log volume. `-SkipSpaceCheck` turns it off. Result object:
`SpaceNeededMB`, `SpaceAvailableMB`.

### Registry entries pointing to the dropped scheme are removed too

After a cutover the registry entry is listed under the view name `<X>`, not under `<X>_Original`.
Every entry of the same database that points to a now dropped partition scheme is deleted as well
(unless `-KeepRegistration`); new result property `UnregisteredTables`.

Verified on SQL Server 2022 (Docker) under PS 5.1: cutover scenario with archive derived from the
view, truncate + unpartition + 9 filegroups removed + registry entry under the view name removed,
view still returns all rows; abort on incomplete archive (rows unchanged), on an incoming foreign
key, and non-interactive without `-Force`; space check blocks an 8 MB filegroup without growth for
a 39 MB table and passes PRIMARY with autogrowth; GUI truncate path end to end.

## [1.17.0.0] — 2026-10-07

### Remove partitioning from a table (`Remove-sqmTablePartitioning`)

New counterpart to `Invoke-sqmTablePartitionConversion`: turns a partitioned table back into a
plain table on one filegroup and removes the partitioning objects.

- Clustered index / PRIMARY KEY / UNIQUE constraint and every nonclustered index on the partition
  scheme are rebuilt with `CREATE ... WITH (DROP_EXISTING = ON) ON [<filegroup>]`, definition
  unchanged (keys, INCLUDE, filter, uniqueness, fill factor, lock options, compression).
  Constraints survive, including ones referenced by foreign keys; LOB data moves along; disabled
  indexes are moved and disabled again.
- A partitioned heap is moved via a temporary clustered index (`sqmUnpartitionTmp`), created on
  the target filegroup and dropped again; heap compression is kept.
- Columnstore: on a partitioned table SQL Server requires every columnstore index to be
  partition-aligned and rejects any `DROP_EXISTING` move (also via a rowstore step or
  `DROP INDEX ... MOVE TO`). A nonclustered columnstore index, and with a clustered columnstore
  index all nonclustered indexes, are dropped first and recreated afterwards with the same
  definition (PK/UNIQUE via `ALTER TABLE ... ADD CONSTRAINT`; aborts before any change if a foreign
  key references such a constraint). A clustered columnstore index is dropped, the heap moved, and
  the index recreated on the target filegroup. If a run stops in between, the error message
  contains the DDL of the indexes still missing.
- Partition scheme and function are dropped once nothing else uses them (shared ones stay, with a
  warning). `-RemoveEmptyFilegroups` also removes the scheme's now empty filegroups with their files
  (never PRIMARY, the default or the target filegroup).
- The `sqm_PartitionRegistry` entry is deleted so the maintenance jobs skip the table
  (`-KeepRegistration` keeps it). `-WhatIf` returns the planned DDL, `-Online` uses ONLINE index
  operations on Enterprise/Developer (not possible with a columnstore index, falls back with a
  warning).
- Re-runnable: continues with the indexes still on the scheme, cleans up a leftover temporary
  index, and finds the scheme/function through the registry entry when the table itself is already
  unpartitioned.
- Not reverted: a PRIMARY KEY/UNIQUE constraint extended by the partition column during conversion
  (`-AllowKeyChange`) keeps that column.

GUI step 1 (*Select Table*) has a **Remove partitioning...** button for already partitioned tables
(dialog: target filegroup, remove empty filegroups, ONLINE); the table list reloads afterwards.

Verified on SQL Server 2022 (Developer, Docker) under PS 5.1: clustered PK with incoming foreign
key, LOB column, PAGE compression, NC index with INCLUDE and fill factor, disabled index
and nonclustered columnstore, 21 PerPeriod filegroups removed, registry entry deleted; partitioned
heap with ROW compression; clustered columnstore with nonclustered index and nonclustered PK
(`-Online`, falls back); shared scheme kept until its last table; leftover temporary index; repeated
call returns `NotPartitioned`; the GUI button path end to end. Row counts unchanged in all cases.

## [1.16.0.0] — 2026-10-02

### New filegroup on a drive of choice (`-FilePath`)

New filegroups always landed in the instance's default data path. `Invoke-sqmTablePartitionConversion`,
`Invoke-sqmTableArchiveMigration` and `Copy-sqmPartitionedTable` now take `-FilePath`, a folder
**on the SQL Server** (e.g. `G:\SQLData\Partitions`), passed through to
`New-sqmPartitionFilegroupPlan`. A missing folder is created with `xp_create_subdir`; a drive that
does not exist on the server fails before anything is created, with a clear message. Applies to
newly created filegroups only: an existing filegroup is reused and not moved (warning if its files
live elsewhere). GUI step 4 has a *Data file folder (server)* field listing the server's drives with
their free space (`xp_fixeddrives`); empty = instance default.

Fixed on the way: `New-sqmPartitionFilegroupPlan` built the file name with `Join-Path`, which
resolves the drive letter on the **local** machine. For a server data path on a drive the client
does not have, that produced an empty file name. Server paths are now concatenated as strings.

### `Copy-sqmPartitionedTable -CreateTableOnly`

Creates only the newly partitioned target table (filegroups, partition function/scheme, table with
indexes), copies no data and does not register it. A later call without the switch copies the data
into the existing table and registers it. If the target already exists, nothing happens (status
`TargetTableExists`). GUI step 6 (copy mode) offers *create the target table only* or *create and
copy*, like the archive migration already did with `-CreateArchiveTableOnly`.

### Fix: archive migration of a heap without `-KeyColumn` failed

Since 1.15.0.0 the archive migration needs no key, but the derived (empty) key list of a heap was
still assigned to `-KeyColumn`, whose `[ValidateCount(1, 5)]` aborted the call with a
`ValidateSetFailure`. Same for tables with more than five clustered key columns. The key is now only
taken over when it has 1 to 5 columns.

Verified on DEV01 (PS 5.1): conversion, copy (create only, then copy 20,000 rows into it, then
create-only again) and archive migration of a heap, with filegroup folders on C: and D: created on
the fly; an invalid drive fails without leaving a table behind.

## [1.15.1.0] — 2026-10-01

### Archive migration and re-partitioned copy read each chunk by index seek

Each month (archive migration) or target partition (copy) is read with
`SELECT * FROM <source> WHERE <range>`. On a heap, or a clustered index that does not lead with the
date/partition column, SQL Server answers that with a full table scan on large tables, even when a
nonclustered index on the column exists: every month read the whole source table, and while the
scan passed other months' rows the archive's INSERT BULK session waited on `ASYNC_NETWORK_IO`.
Same rule as sqmDataTransfer 0.1.23.0 `-SourceAccess Auto`: with an index leading with the column
and at least 4 chunks, each chunk is read `WITH (FORCESEEK)` (after a `TOP (0)` probe, otherwise
scan with a warning). `Copy-sqmPartitionedTable` only does this when the new partition column
differs from the source's (otherwise partition elimination already limits the read).
Verified on DEV01: archive migration of a heap with an index on the date column, all month reads
with FORCESEEK, source and archive identical; copy with the same partition column correctly
without hint.

### Requires sqmDataTransfer >= 0.1.23.0 (connection leak)

The copy engine left one connection open per chunk until the process ended; after about 100
chunks (months or partitions) the connection pool was exhausted and further chunks failed after a
15-second wait. Fixed in sqmDataTransfer 0.1.23.0, now the minimum version (manifest and
installer check).

## [1.15.0.0] — 2026-10-01

### Datenuebertragung ueber die Kopierroutinen von sqmDataTransfer

Archiv-Migration, Kopie bereits partitionierter Tabellen und Relocation kopierten mit eigener
T-SQL-Batchlogik (MERGE-Batches per `sqm_ArchiveMonthBatch` bzw. Keyset-`INSERT ... SELECT TOP`).
Ohne passenden Index las jeder Batch die ganze Tabelle, und auf der Konsole kam stundenlang keine
Rueckmeldung. Jetzt laufen alle drei ueber dieselbe, im Produktivbetrieb bewaehrte Strecke wie der
Chunk-Transfer von sqmDataTransfer (`Copy-sqmTableData -SourceQuery` / `Invoke-sqmChunkedTableTransfer`:
SqlBulkCopy, Namens-Mapping, Abbruch per Cancel, Columnstore-Deckel, Fortschritt).

- **`Invoke-sqmTableArchiveMigration`**: ein Chunk pro Monat. Je EIN GROUP BY-Scan zaehlt die Zeilen
  pro Monat in Quelle und Archiv; ein Monat mit gleicher Zahl wird uebersprungen, ein Monat mit
  abweichender Zahl (Rest eines Abbruchs) im Archiv geleert und neu kopiert. 'Completed' im Log erst
  nach der Zeilenzahl-Pruefung; offene Monate (`-IncludeOpenPeriods`) bleiben 'InProgress' und
  werden bei jedem Lauf neu kopiert (erfasst auch geaenderte Zeilen). Konsole: Zeilen, Dauer und
  Zeilen/s je Monat. Ein Schluessel ist nur noch fuer den atomaren Cutover mit
  `-IncludeOpenPeriods` noetig; ein Heap ohne Schluessel ist sonst kein Abbruchgrund mehr.
- **`Copy-sqmPartitionedTable`**: ein Chunk pro Partition der neuen Zieltabelle, Zaehlung per
  `$PARTITION` der Ziel-Function, Fortsetzen wie oben. `-KeyColumn` wird ignoriert (Warnung) -
  die zusammengesetzten Schluessel aus 1.13.0.0 sind fuer diesen Modus nicht mehr noetig;
  GUI-Schluesselauswahl im Copy-Modus und `Get-sqmCopyKeyColumn` entfernt.
- **`Invoke-sqmTableRelocation`**: `Invoke-sqmChunkedTableTransfer` mit automatisch erkannter
  Chunk-Spalte (Datum/Periode/yyyyMMdd, monatsweise); ohne geeignete Spalte die ganze Tabelle in
  einem `Copy-sqmTableData`-Durchgang. `-MaxDurationMinutes` wird ignoriert (Lauf ist pro Chunk
  fortsetzbar), `-KeyColumn` dient nur noch dem Clustered Index der neuen Zieltabelle.
- `-BatchSize` ohne Angabe: Standard von sqmDataTransfer (500000) statt 50000.
- Neue Abhaengigkeit **sqmDataTransfer >= 0.1.22.0** (RequiredModules, Install.ps1 prueft
  Vorhandensein und Version wie bei sqmSQLTool).

Bewusst unveraendert: `Invoke-sqmPartitionArchive` (Staging -> Archiv derselben Instanz per
`DELETE ... OUTPUT INTO`, transaktional je Batch, laeuft unbeaufsichtigt im Retention-Job) und die
In-Place-Umwandlung `NewTableSwap` (`INSERT ... WITH (TABLOCK)` innerhalb derselben Datenbank).
Ueber den Client per SqlBulkCopy waeren beide nur ein zusaetzlicher Netzweg.

Live-verifiziert auf DEV01 (PS 5.1), Inhaltsvergleich per EXCEPT in beide Richtungen jeweils 0:
Archiv-Migration Bookings (10 Monate, simulierter Abbruch im Maerz -> nur Maerz neu, Nachzuegler
und Aenderung im Oktober uebernommen), Purge + atomarer Cutover auf einer Kopie, Copy einer
partitionierten Tabelle in Quartals-Partitionen inkl. Fortsetzen nach Teilverlust, Relocation mit
Chunk-Spalte und im Ein-Durchgang-Fallback (IDENTITY erhalten).

## [1.14.0.0] — 2026-10-01

### `Invoke-sqmTableArchiveMigration -IncludeOpenPeriods`: transfer ALL data, including the current month

Until now the migration always stopped at the previous month; the current month stayed in the
source (and, after a cutover, in the renamed table).

- New `-IncludeOpenPeriods`: without `-EndPeriod` the migration runs up to the latest month in the
  source data, at least the current month.
- Open months (current and later) are re-synced completely on EVERY run (idempotent MERGE from the
  start of the month), so rows written into the still active source after the first run follow,
  including late rows with a smaller key and changed rows. Before, a month marked "Completed" was
  never touched again.
- Open months are never deleted by `-PurgeSourceAfterArchive` (rows arriving between the row-count
  check and the DELETE would be lost).
- With `-CutoverToArchiveView`: final MERGE of the open months, rename and CREATE VIEW run in ONE
  transaction under TABLOCKX; no row can slip in between the last batch and the rename.
- GUI, mode "Migrate to archive database now": new checkbox "Include the current month",
  pre-selected; summary shows the effect on purge and cutover. Step 6 panel scrolls if needed.

Live-verified on DEV01: Sales.dbo.Bookings -> SalesArchive including October (6,000 rows), a late row
and a changed row were picked up by the next run; purge + atomic cutover on a copy of Bookings:
all 6,001 rows in the archive, open month kept in Bookings_Original, inserts via the view land in
the archive.

## [1.13.0.0] — 2026-10-01

### `Copy-sqmPartitionedTable` + GUI copy mode: composite keys with up to 5 columns

Copying an already partitioned table into another database accepted only ONE key column; a table
whose unique key has several columns could not be copied at all (GUI: "Please check exactly ONE Key
Column").

- `-KeyColumn` now takes 1 to 5 columns. Batches page through the key tuple
  `(K1, K2, ...) > (v1, v2, ...)`; the resume point is the last real row (in key order) in the target,
  not a column-wise MAX.
- Without `-KeyColumn` the key is derived from a unique clustered index, PK or unique index with 1-5
  NOT NULL columns (new private `Get-sqmCopyKeyColumn`, used by the GUI too). A single-column
  non-unique clustered index still works as before, with a warning.
- Key columns that contain NULL are rejected up front (those rows would never be copied).
- The key is validated BEFORE the target table is created, so a wrong key leaves no empty target table.
- Key literals are typed correctly: `datetime` (3 fractional digits, before: conversion error 241),
  `bit`, `binary`, `nvarchar` (N''), `float`, culture-independent numbers.
- GUI: the copy-mode key list allows 1-5 checked columns and passes all of them.

### `Invoke-sqmTableArchiveMigration`: stale month log no longer skips months

If the archive table had been dropped after an earlier run, `dbo.sqm_ArchiveMonthLog` still listed
those months as "Completed" and they were silently NOT transferred into the newly created archive
table (found on DEV01: 30 stale months, 3,620 test rows missing). If the archive table does not
exist, all log rows for this table/archive database are now reset before it is created.

### `New-sqmPartitionSchemeSet`: unused leftover function/scheme is recreated

An existing partition function/scheme with the same name was always reused, whatever its
boundaries. A leftover from an earlier run (2024-01..2025-03) put all 2026 rows into the last
partition. If no index uses the function/scheme, it is now dropped and recreated with the current
boundaries; one that is in use is still kept unchanged.

## [1.12.1.0] — 2026-09-28

### GUI: module version and load path in the window title

The title now reads "sqmPartitionTool <version> - Partitioning Wizard | <module folder> | ...",
so it is visible at a glance which installed copy is actually running.

## [1.12.0.0] — 2026-09-28

### GUI: "Finish" no longer closes silently

Execution was bound to the separate "Execute Now" button; "Finish" in the last step simply closed
the wizard, without a message and without doing anything. If nothing has been executed yet,
"Finish" now asks: Yes = execute now (the wizard stays open so the result and log stay visible,
a second "Finish" closes it), No = close without executing, Cancel = stay.

### GUI + `Invoke-sqmTableArchiveMigration`: create the archive table only, or create and transfer

- New `-CreateArchiveTableOnly`: creates the partitioned archive copy and stops, no data transfer.
  A later call without the switch transfers into the then existing table. Not combinable with
  `-PurgeSourceAfterArchive`/`-CutoverToArchiveView`.
- New `-PrimaryKeyFromUniqueIndex`: `SELECT INTO` does not copy indexes, so the archive copy so far
  had no unique key at all (only a non-unique clustered index on the date column). The named unique
  index of the source is now recreated on the empty copy and turned into the clustered PRIMARY KEY
  on the partition scheme. Without `-KeyColumn` its key columns are used as key columns.
- If creating/partitioning the archive copy fails, the just created empty copy is dropped again;
  before, a rerun saw it as "existing" and filled it unpartitioned. An existing archive table that is
  not partitioned is now rejected with a clear message.
- GUI step "Archive & Retention", mode "Migrate to archive database now": radio buttons "Create the
  partitioned archive table only" / "Create the archive table AND transfer the data"; the primary
  key option (pre-selected in this mode, the table is new); "delete archived months from the source"
  and "cutover to a view" are now visible, deselectable checkboxes instead of being always on.
  The summary warns when the archive table would get no unique key.

### GUI: other fixes

- Key column lists are larger (360 x 200 instead of 300 x 84).
- Summary lists all checked key columns (verified with 5 columns by driving the real wizard).
- Status lines showed " table(s) found." without a number when exactly one table, database or
  column was found (PowerShell 5.1: a single object has no `.Count`).

Verified on DEV01 by running the unmodified wizard code with scripted input (message boxes
answered automatically) against a Bookings-shaped heap: create-only with PK, create + transfer with
5 explicitly checked key columns (900/900 rows), and "Finish" -> "No".

## [1.11.0.0] — 2026-09-28

### New: `-PrimaryKeyFromUniqueIndex` — turn a heap's unique index into the clustered PK on the partition scheme

For a heap, `Invoke-sqmTablePartitionConversion` so far added a new, non-unique clustered index on
the partition column only. A heap that already has a unique nonclustered key (e.g.
`Sales.dbo.Bookings` with `UX_Bookings` on `BOOKDATE, BOOKCODE, ID1, ID2, SEQ`) ended up with that
unique index next to the new clustered one. `-PrimaryKeyFromUniqueIndex <name>` instead creates
`PRIMARY KEY CLUSTERED` with exactly the same key columns and order directly on the partition
scheme and drops the then redundant index, rewriting the table only once. Uniqueness semantics do
not change.

All preconditions are checked before any filegroup, partition function or scheme is created:
heap, no existing PK, index unique/unfiltered/nonclustered, all key columns NOT NULL, partition
column part of the key, no foreign key referencing that exact index, PK name free
(`-PrimaryKeyName`, default `PK_<table>`). Offline the old index is dropped first inside one
transaction (so it is not rebuilt for nothing); with `-Online` the PK is created first so
uniqueness is enforced throughout.

The GUI offers this as an opt-in checkbox in step 6 when the selected table is a heap and such an
index exists for the chosen partition column (re-evaluated after step 2).

### Non-aligned indexes are reported after every conversion

Nonclustered indexes stay on their filegroup when a table is converted. They block
`SWITCH PARTITION`, so `Invoke-sqmPartitionArchive` and retention refuse to run later. The
conversion now checks alignment afterwards, logs a warning naming the indexes and returns them in
`NonAlignedIndexes` (GUI: shown in the log). They are not rebuilt automatically: filters, INCLUDE
columns and unique indexes without the partition column need a deliberate decision.

### Composite keys with up to 5 columns (was 4)

`Invoke-sqmTableArchiveMigration -KeyColumn`, `sqm_ArchiveMonthBatch` and the GUI now accept 5 key
columns. `sqm_ArchiveMonthLog` gets `LastKeyProcessed5`, added idempotently to existing
installations on the next run. Reason, verified on DEV01 with Bookings-shaped test data: the
4-column tuple `BOOKCODE, ID1, ID2, SEQ` repeats on different days within a month, so the MERGE
failed with "attempted to update the same row more than once" from the second month on (600 of
900 rows missing). With `BOOKDATE` as fifth column all 900 rows were archived.

### Fix: conversion errors could be reported as success

The final DDL of `-Method Default`/`NewTableSwap` ran through `Invoke-DbaQuery` without
`-EnableException`; a SQL error was swallowed and the step logged as successful.

## [1.10.1.0] — 2026-09-28

### Fix: GUI ignored the checked Key Column(s) when executing

The key column lists in step 6 were read via `.Visible` when the Execute button in step 7 was
clicked. WinForms reports `.Visible = $false` for every control whose parent panel is hidden, and
the step 6 panel is always hidden in step 7. Result: the checked columns were never passed as
`-KeyColumn`. For a heap (e.g. a table with only a unique NONCLUSTERED key) the migration then fell
back to auto-derivation and stopped with "'-KeyColumn' ist Pflicht". The step 7 summary was not
affected because it is built while step 6 is still shown, so it looked correct. Now both lists are
evaluated from the wizard state instead of `.Visible`.

- **Migrate to archive now:** 1 to 4 checked columns are passed as a composite `-KeyColumn`; 0 or
  more than 4 is rejected with a message. The label now says to check ALL columns of the unique
  key instead of "pick one".
- **Copy of an already partitioned table:** `Copy-sqmPartitionedTable` pages through a single
  column. Previously, with several checked columns, only the first one was used silently (and only
  that one was shown in the summary). Now exactly one checked column is required; otherwise the
  wizard says so and explains that composite keys are not supported in copy mode.

## [1.10.0.0] — 2026-08-29

### New: `Invoke-sqmPartitionRetention` — ad-hoc "remove everything older than X months/years" for one table

`New-sqmPartitionRetentionJob`'s weekly sweep already applies `-RetentionValue`/`-RetentionUnit`
from `sqm_PartitionRegistry` across every registered table, but only on its own schedule, and the
per-table loop logic lived inline in the private job script - there was no way to run it on demand
for one table with a value chosen right now (testing before enabling the job, an emergency
"we need space now" cleanup, or a one-off table that isn't registered at all).

`Invoke-sqmPartitionRetention -SqlInstance ... -Database ... -Schema ... -Table ... -RetentionValue
120 -RetentionUnit Months` removes every partition whose data is older than the cutoff - repeatedly
calling the existing, already-tested `Invoke-sqmPartitionArchive` (SWITCH PARTITION + optional
`-ArchiveDatabaseName` + MERGE RANGE), oldest first, until nothing left is older than the cutoff.
Removes the partition itself (boundary gone, partition count shrinks) - deliberately not SQL
Server's `ALTER TABLE ... TRUNCATE PARTITION`, which only empties the data and leaves the boundary/
partition slot in place; that would be a different, simpler but less complete operation and isn't
what this module's existing retention mechanism does anywhere else.

No registry dependency: the cutoff comparison reads each partition's boundary value directly by its
.NET runtime type from `Get-sqmPartitionStatus` (a `[datetime]` compared directly; a string/int
surrogate key parsed by digit length - 6 = `yyyyMM`, 8 = `yyyyMMdd`) instead of looking up
`BoundaryType`/`SurrogateDateFormat` from `sqm_PartitionRegistry` - works on a table regardless of
whether it's registered. One `ShouldProcess` confirmation for the whole run (with the pre-counted
number of partitions about to be removed), not one per partition.

Live-verified against DEV01 (5000 rows across 28 monthly partitions, 24 months of data,
`-RetentionValue 12 -RetentionUnit Months`): correctly identified and removed exactly the 12
partitions older than the cutoff (2289 rows), left the remaining 16 partitions untouched, `-WhatIf`
correctly removed nothing, and a second run correctly reported nothing left to do.

Re-verified 2026-10-06 with 1.16.0.0 under Windows PowerShell 5.1 on a realistic table: a copy of
CORO_DB `dbo.GARCHIVE` (100,000 rows, heap with a `text` column, `int` yyyyMMdd surrogate key
`VTDAT`), backdated to cover 2012-01 to 2026-12, converted to 184 monthly partitions, then
`-RetentionValue 10 -RetentionUnit Years` without archive (cutoff 2016-10-06). `-WhatIf` announced
58 partitions and changed nothing; the real run removed exactly those 58 partitions (31,687 rows,
124 s), no row older than 2016-10-01 left, the checksum of the 68,313 kept rows (including `VDATA`)
unchanged, boundaries 183 -> 125, no staging table left behind, a second run `NothingToDo`.
Removal is per whole partition: the month that contains the cutoff (2016-10) stays until its upper
boundary has passed, and after the MERGE the lowest remaining partition holds everything below
20161101.

## [1.9.1.0] — 2026-08-29

### Doc fix: `-ViewCutover` read-consistency claim, after live verification against DEV01

v1.9.0.0's changelog entry claimed the bridge view gives a "complete, always-consistent dataset"
throughout migration - live-tested against a 60,000-row table on DEV01 (~110s run), that's very
slightly too strong. `COUNT(*)` through the view never dropped below the full row count (good -
that's the property that actually matters), but occasionally read `+1 BatchSize` transiently: under
`READ COMMITTED`, if a batch commits between the view's scan of the old table and its scan of the
new table within the same `SELECT`, that batch's rows can be counted in both for the instant of that
one query. Never missing rows, occasionally a momentary duplicate. Documented in the function's
`.DESCRIPTION`/`-ViewCutover` help; no code change, no functional change from v1.9.0.0.

## [1.9.0.0] — 2026-08-29

### New: `Invoke-sqmTablePartitionConversion -Method BatchedSwap -ViewCutover` — read continuity during the whole migration

Prompted by comparing our approach against
[db-berater.de's "Partition a big table with zero downtime"](https://www.db-berater.de/2026/08/partition-a-big-table-with-zero-downtime/),
which we already matched closely (new partitioned table built in parallel, batched
`DELETE ... OUTPUT ... INTO`, final rename swap) but with one real gap: `BatchedSwap` deleted rows
straight out of the still-originally-named table for the whole (potentially hours-long) segment
loop, so `SELECT`s against the table name mid-migration saw a shrinking subset of the data, not the
full current dataset.

`-ViewCutover` closes that gap. Immediately after the new empty partitioned table is created (a
seconds-wide window, not the full migration), the original table is renamed to `..._sqmPartOld` and
a `UNION ALL` view is created under the original name over `..._sqmPartOld` and the new table. From
that point on, `SELECT`s against the original name see the complete, always-consistent dataset for
the entire segment loop - including while a boundary period is mid-move and its rows are split
across both tables (each batch's `DELETE ... OUTPUT ... INTO` is atomic, so a row is never in both
or neither). At the end: view dropped, new table renamed into place, the now-empty
`..._sqmPartOld` stays (same as the non-cutover path).

Deliberately **read-only**: a plain `UNION ALL` view isn't natively writable, and true automatic
`INSERT`/`UPDATE`/`DELETE` routing (SQL Server's "updatable partitioned view") needs disjoint
CHECK-CONSTRAINT value ranges between the member tables - which doesn't hold here while a period is
actively being migrated (its rows are on both sides for the duration). Building that with
`INSTEAD OF` triggers was considered and deliberately deferred - real complexity and a real place to
introduce a data-loss bug, for a codebase that would need thorough testing before being trusted
against a real table. Writes against the table name fail while the view exists; only use
`-ViewCutover` where write traffic can tolerate that for the migration's duration.

## [1.8.1.0] — 2026-08-27

### Fix: `Invoke-sqmTableRelocation -TargetSchemaName` created the schema in the SOURCE database, not the target

Spotted while building `Copy-sqmPartitionedTable` (v1.8.0.0, see below), which needed the same
"create target schema if missing" logic and got it right by comparison. Root cause:

```powershell
Invoke-DbaQuery @connParams -Database $Database -Query "IF SCHEMA_ID(N'$TargetSchemaName') IS NULL EXEC(N'CREATE SCHEMA [$TargetSchemaName]');" ...
```

`-Database $Database` is the SOURCE database - `CREATE SCHEMA` ran there instead of in
`$TargetDatabaseName`, where the very next statement (`SELECT * INTO
[$TargetDatabaseName].[$TargetSchemaName].[$Table] ...`) actually needs it. Latent bug: since
`-TargetSchemaName` defaults to the source `-Schema` (usually `dbo`, which already exists
everywhere), it only surfaces when a caller explicitly passes a `-TargetSchemaName` that doesn't
yet exist in the target database - then `SELECT INTO` would fail with an invalid-schema error
instead of the schema being auto-created as intended.

- Fix: changed `-Database $Database` to `-Database $TargetDatabaseName` on that line.
- Verified live against DEV01: `Invoke-sqmTableRelocation` from `PartitionTestDB.dbo.sqmRelocSrc`
  to `ArchiveTestDB.sqmRelocFixTest.sqmRelocSrc` (schema `sqmRelocFixTest` did not exist in either
  database beforehand) - after the fix, the schema was created only in `ArchiveTestDB` (never in
  `PartitionTestDB`), and the relocation completed successfully (50 rows, cutover done).

## [1.8.0.0] — 2026-08-27

### Feature: `Copy-sqmPartitionedTable` — copy an already-partitioned table into another database with a NEW partitioning scheme

User request: enable turning an already-partitioned table into a new partitioned table in a
different database, with a new (independent) partitioning scheme, exposed via the GUI wizard.
Until now, every existing cross-database path (`Invoke-sqmTableRelocation`,
`Invoke-sqmTableArchiveMigration`) assumed a NOT-yet-partitioned source and ended with a cutover
(source renamed + replaced by a view) - there was no way to keep an already-partitioned source
fully active while also producing an independent, differently-partitioned copy elsewhere. The GUI
wizard's Step 1 actively rejected already-partitioned tables ("This table is already partitioned -
please select another one").

- Added `Public/Copy-sqmPartitionedTable.ps1`: auto-derives the source's existing partitioning
  column from its partition scheme (`sys.index_columns.partition_ordinal = 1`) unless
  `-PartitionColumn` overrides it, computes a brand-new boundary list for the requested
  `-Granularity` from the source's live data range, builds the new filegroups/partition
  scheme/function in the target database, creates a structurally identical target table on that
  scheme (reusing `Get-sqmTableDefinitionSql`), and copies all rows via the same resumable
  keyset-pagination batch pattern as `Invoke-sqmTableRelocation` (`-KeyColumn`, `-BatchSize`,
  `-MaxDurationMinutes`). The source table is NEVER renamed, dropped, or replaced by a view - this
  is a pure copy, not a migration. Registers the new table in `sqm_PartitionRegistry` unless
  `-NoRegister`. A second call against an already-existing target table resumes the copy instead of
  re-creating the scheme.
- Extended `Private/Get-sqmTableDefinitionSql.ps1` with an optional `-TargetSchema` parameter
  (defaults to `-Schema`, so the existing `Invoke-sqmTablePartitionConversion -Method BatchedSwap`
  caller is unaffected) - needed because the target table can now live in a different schema than
  the source, which the function's `CREATE TABLE`/index DDL previously always qualified with the
  SOURCE schema regardless of `-TargetTable`.
- Verified live against DEV01: `PartitionTestDB.dbo.sqmCopyTestSrc` (Month-partitioned via
  `Invoke-sqmTablePartitionConversion`, 2600 rows, composite PK after `-AllowKeyChange`) copied to
  `ArchiveTestDB.dbo.sqmCopyTestDst` with `-Granularity Year`: source scheme/row count unchanged
  after the copy, target showed correct Year boundaries (2024/2025/2026/2027/2028/2029) and matching
  row counts (2600/2600), `sqm_PartitionRegistry` entry created, and a second (resume) call
  correctly copied 0 additional rows.
- Wired into `Show-sqmPartitionToolGui.ps1`: Step 1 no longer rejects an already-partitioned table
  ("This table is already partitioned - please select another one" is gone) - selecting one instead
  sets a `SourceIsPartitioned` wizard flag. Steps 2-5 (column, min/max, granularity/filegroups,
  boundary preview) are reused unchanged, since they already describe the NEW partitioning
  regardless of the source's current state. Step 6 shows a dedicated "Copy to another database"
  panel instead of the Migrate-now/Retention/Archive controls (mutually exclusive via
  `Set-Step6Mode`), with its own single-column key-picker (`Test-Step6CopyKeyColumnNeed` -
  deliberately a separate check function from the existing `Test-Step6KeyColumnNeed`, since
  `Copy-sqmPartitionedTable` only auto-derives a single-column key, unlike
  `Invoke-sqmTableArchiveMigration`'s up-to-4-column rule). Step 7 execute calls
  `Copy-sqmPartitionedTable` instead of the conversion/migration functions when the flag is set.
  Only the core engine function was exercised live against DEV01 (see above) - the GUI glue code
  itself was verified by static parse check (`[System.Management.Automation.Language.Parser]`),
  the repo's own `Tools/Test-DuplicateParameterBinding.ps1` (clean, 29 files), and a full module
  import/export check, consistent with this module having no automated GUI tests (see
  `Show-sqmPartitionToolGui.ps1` `.NOTES`) - an interactive click-through was not performed.

## [1.7.2.0] — 2026-08-03

### Fix: GUI wizard crashes at Step 4 "Data Compression" with "property ... cannot be found"

User-reported error (German UI): `Ausnahme beim Festlegen von "DataCompression": "Die Eigenschaft
"DataCompression" wurde fuer dieses Objekt nicht gefunden. Ueberpruefen Sie, dass die Eigenschaft
vorhanden ist und festgelegt werden kann."` when clicking "Next" on Step 4.

Root cause: `Show-sqmPartitionToolGui.ps1` keeps wizard state in `$script:wiz`, a
`[PSCustomObject]@{...}` literal. Unlike a hashtable, a `[PSCustomObject]` literal does NOT
support adding a new property via dot-notation after creation - `$obj.NewProp = value` throws
exactly this "property cannot be found" `SetValueInvocationException` unless `NewProp` was already
present in the original literal (verified directly: `[PSCustomObject]@{A=1}; $o.B = 2` throws the
identical message on real PS 5.1). The Step 4 handler at line 661 does
`$script:wiz.DataCompression = ...`, but `DataCompression` was missing from the initial
`$script:wiz` property list (every other property later assigned - `Boundaries`, `MinValue`,
`FilegroupStrategy`, etc. - was already declared there) - so this one assignment reliably crashed
the wizard every time Step 4 was completed.

- Fix: added `DataCompression = 'None'` to the initial `$script:wiz` literal so the later
  assignment just updates an existing property instead of trying to create a new one.

### Fix: `-DataCompression` silently ignored for `-Method Default`/`NewTableSwap`

Bug report from the GUI wizard (Step 4 "Data Compression"): the conversion reported success, but
the resulting table's partitions were never actually compressed. Root cause: `-DataCompression`
was only ever applied inside the `-Method BatchedSwap` branch of `Invoke-sqmTablePartitionConversion`
(`ALTER TABLE ... REBUILD PARTITION = ALL WITH (DATA_COMPRESSION = ...)` right after building the
new swap table). The `Default` and `NewTableSwap` branches (the ones the GUI wizard actually uses -
it never sets `-Method`) built the partitioned table via `CREATE (CLUSTERED) INDEX ... WITH
(DROP_EXISTING = ON) ON <scheme>` and never referenced `$DataCompression` at all, so the parameter
was silently a no-op there - no error, no warning, `Status = 'Success'`.

- Verified against DEV01 (`PartitionTestDB.dbo.sqmTestCompress`, 400 rows, `-Method Default
  -DataCompression Row`): before the fix, all 18 partitions came back `data_compression_desc =
  NONE` despite `Status = Success`; after the fix, all 18 show `ROW`.
- Fix: apply the same `ALTER TABLE ... REBUILD PARTITION = ALL WITH (DATA_COMPRESSION = ...)`
  (in the same non-fatal try/catch as the BatchedSwap branch - a compression failure, e.g. an
  edition without compression support, logs a WARNING and lets the conversion complete rather
  than aborting an otherwise-successful partitioning run) right after the `CREATE (CLUSTERED)
  INDEX`/heap DDL in the `Default`/`NewTableSwap` branch too, so `-DataCompression` now behaves
  identically across all three `-Method` values.

## [1.7.0.0] — 2026-07-06

### Merged two changes developed in parallel (DEV02/DEV03)

While this machine (DEV03, completely rebuilt) was working on `Invoke-sqmTableArchiveMigration`,
DEV02 (since gone offline) had independently already developed and pushed `BoundaryType 'Text'`
+ `-SurrogateDateFormat` for the partitioning side - both sides solved the same problem
(VARCHAR/CHAR surrogate key columns) under a different name (`Varchar` vs. `Text`) and with
different scope (DEV03: YYYYMMDD only; DEV02: configurable YYYYMMDD/YYYYMM, also carried through
into `sqm_ExtendPartitionWindow` and the retention sweep job).

- The DEV02 design (`Text`/`-SurrogateDateFormat`) is the more complete one and is adopted as
  canonical. `Invoke-sqmTableArchiveMigration` and `sqm_ArchiveMonthBatch` (previously `Varchar`,
  YYYYMMDD only) have been switched accordingly to `Text` + `-SurrogateDateFormat`, so there is
  now only ONE naming scheme for date surrogate keys across the whole module.
- No loss of capability on either side: the capabilities developed on DEV03 (composite keys,
  cutover view, Write-Progress, `-Method BatchedSwap`, GUI rework) and the ones developed on
  DEV02 (`Text`/`SurrogateDateFormat` carried through to Extend/Retention) are both fully
  preserved.

## [1.6.6.0] — 2026-07-06

### `Invoke-sqmTableArchiveMigration`: visible progress (Write-Progress + console output)

User feedback: for a very large table (several 100GB-TB), a migration runs for hours to days -
but `Invoke-sqmLogging` writes EXCLUSIVELY to a log file, never to the console. An admin who
started the run directly via PowerShell (the realistic way for a migration of this scale - not
through the GUI wizard, which nobody would want to keep open for hours) previously saw no sign
of life at all until the function returned at the very end - indistinguishable from a hung run.

- New: `Write-Progress` with a percentage display (months processed / months total) - updated
  after every batch, not just after every completed month, so that progress remains visible even
  within a very large month with many batches.
- Additionally one `Write-Host` line each at the start and completion of every month (e.g.
  "Archiving period 202401 (1 of 30) ...", "Period 202401 done: 12345 row(s) archived (running
  total: 12345)."), so progress remains visible in a transcript or redirected output too (e.g. a
  scheduled task, `Start-Transcript`), where `Write-Progress` isn't rendered.
- Verified live against DEV01: console output shows progress period-by-period exactly as
  intended.

## [1.6.5.0] — 2026-07-05

### GUI feedback: misleading key-column field + retention section applying where it shouldn't

User feedback on the GUI from [1.6.3.0]: "if I don't need this it's absolutely confusing when
it's shown. If I need it, a text field is unusable" (key column), plus "once the archive
database is set up, only the backward-pointing view gets written to from then on - 'When
partitions expire later' doesn't make sense at that point".

- **Key Column(s)** is no longer an always-visible free-text field. Step 6 now checks (once per
  table selection, live against the DB) the same clustered index/PK key that
  `Invoke-sqmTableArchiveMigration` would also derive automatically itself - if the table has a
  usable 1-4 column key, the whole section stays completely hidden (not just disabled). Only for
  an actual heap or a key with more than 4 columns is it shown - then as a `CheckedListBox` with
  the table's ACTUAL columns (no free text, no more risk of a typo in a column name).
- The **"Set up automatic maintenance" section** (including the nested "Copy to an archive
  database before removal" checkbox) is now completely hidden when "Migrate to archive database
  now" is active, instead of merely being grayed out with an explanation - the previous
  explanatory text is thereby obsolete and was removed. A valid point: after a cutover to the
  archive DB, every access goes only through the backward-pointing view - "when partitions expire
  later" refers to a concept that no longer makes sense for the source (which by then doesn't
  even exist anymore as a standalone table). The "Archive Database" field remains visible
  (still shared by both modes) and is repositioned depending on the mode.
- Verified live against DEV01: a heap table (0 key columns) and a fresh 4-column composite PK
  table produce the expected "needed"/"not needed" result via the same query that's actually used
  in the GUI.

## [1.6.4.0] — 2026-07-05

### `Invoke-sqmTableArchiveMigration`: YYYYMMDD integer/string date columns (BoundaryType)

During the live test of [1.6.3.0] against the real `Sales.dbo.Bookings` table (the original
trigger for the composite key), the migration still failed afterwards: `BOOKDATE` is stored as
`INT` in YYYYMMDD format (e.g. `20240115`), not as a real DATE/DATETIME - but the function blindly
cast the source value range via `[datetime]`, and the SQL procedure directly compared
DATE-typed period boundaries against the column ("date is incompatible with int"). A separate,
pre-existing gap - independent of the composite key, but necessary to be able to play through the
original bug report end-to-end at all.

The partitioning side of the module (`Invoke-sqmTablePartitionConversion`/
`Get-sqmPartitionBoundaryList`) already knows this convention (`-BoundaryType Int`/`Varchar` for
a YYYYMMDD surrogate) - `Invoke-sqmTableArchiveMigration` now adopts the same convention instead
of reinventing it.

- **`Invoke-sqmTableArchiveMigration`**: `-BoundaryType` (an already-existing parameter, so far
  only passed through to `Invoke-sqmTablePartitionConversion`) is now additionally evaluated
  locally - without it being specified, it's automatically derived from the SQL column type of
  `-DateColumn` (Date/Datetime types -> `Date`, Varchar/Nvarchar/Char/Nchar -> `Varchar`,
  otherwise -> `Int`, same derivation as in `Invoke-sqmTablePartitionConversion`). The
  Start/EndPeriod derivation from the source value range now parses `MinValue` for `Int`/`Varchar`
  as a YYYYMMDD string instead of via a direct `[datetime]` cast. The period boundaries for
  `-PurgeSourceAfterArchive`'s row-count cross-check/deletion are now formatted appropriately per
  `BoundaryType` (Int: raw integer, Varchar: quoted string, Date: quoted ISO date) instead of
  always as a date literal.
- **`sqm_ArchiveMonthBatch`**: new parameter `@BoundaryType` (Date/Int/Varchar, default `Date`
  for backward compatibility with direct procedure calls that don't pass this parameter). The
  period boundaries (`@PeriodStart`/`@PeriodEnd`) still only serve calendar arithmetic from
  `@YYYYMM` - for the actual comparison with `@DateColumn` they are additionally converted into
  `SQL_VARIANT` parameters with the integer/string/date value matching `@BoundaryType` (the same,
  already-proven principle as the `@pLastKeyN` key parameters from [1.6.3.0]).
- Verified live against the REAL `Sales.dbo.Bookings` table (30 months processed, 12 of them
  with actual data - Jan-Dec 2024, 60000/60000 rows, source unchanged afterwards): the checksum
  over all 34 non-`text` columns as well as the total length of the `text` column (`PAYLOAD`) match
  exactly between source and archive copy. This fully verifies the original bug report (composite
  key + YYYYMMDD integer column together) end-to-end, not just with synthetic test tables.

## [1.6.3.0] — 2026-07-05

### Composite keys for `Invoke-sqmTableArchiveMigration` + GUI clarifications

A show-stopper from a live test against the real table `Sales.dbo.Bookings` (multi-terabyte in
production): `-KeyColumn` so far only supported ONE column, used both as the MERGE match
condition and for keyset pagination within a month - but `Bookings` has a composite 4-column
clustered PK (`BOOKCODE, ID1, ID2, SEQ`), none of these columns is unique on its own. Since
everything aborted BEFORE the actual archiving (key-column determination is the very first step),
nothing had been created in `Sales` either (neither the archive table nor
`sqm_ArchiveMonthLog`/`sqm_ArchiveMonthBatch`) - which explained three reported symptoms at once
("KeyColumn required", "no new table in the archive DB", "where is the merge procedure/helper
table we already discussed") as ONE shared root cause.

- **`Invoke-sqmTableArchiveMigration`**: `-KeyColumn` now accepts 1-4 columns (`[string[]]`,
  `ValidateCount(1,4)`) instead of only one. Automatic derivation (without `-KeyColumn`) now
  takes ALL columns of a composite clustered index/PK in `key_ordinal` order, instead of aborting
  for more than one column - only an actual heap or a key with more than 4 columns still requires
  explicit specification. New, non-blocking warning before the migration run if no index has
  `$DateColumn` as its leading column (otherwise potentially a full scan per batch on very large
  tables) - recommends an index on `($DateColumn, <key>)`, but doesn't create it automatically
  (admin's decision).
- **`sqm_ArchiveMonthBatch`**: `@KeyColumn SYSNAME` replaced with `@KeyColumns NVARCHAR(400)`
  (comma-separated, `key_ordinal` order). The MERGE ON clause, UPDATE SET exclusion, ORDER BY and
  the keyset pagination condition are now built dynamically for 1-4 columns. Two correctness
  points that are NOT trivial with a composite key (documented in detail in the file header):
  (1) the pagination condition is the true lexicographic tuple ">" evaluation as a nested
  OR/AND expression, NOT individually AND-combined column ">" comparisons (that would incorrectly
  skip rows); (2) the new resume point after a batch is determined via a
  `ROW_NUMBER() OVER (ORDER BY <key>)` sequence number per batch row (the row with the highest
  sequence number), NOT via the column-wise maximum (which for composite keys can produce a tuple
  combination that never exists and thereby silently and permanently skip real rows later - data
  loss on a multi-terabyte table would have been the consequence).
- **`sqm_ArchiveMonthLog`**: new columns `LastKeyProcessed1`..`LastKeyProcessed4` (resume point as
  a tuple), added additively via an idempotent `ALTER TABLE ... ADD` (the old single column
  `LastKeyProcessed` remains, unused). The upgrade path wasn't optional for this session - DEV01's
  test database already had the old schema deployed from earlier tests.
- **`Show-sqmPartitionToolGui`**: new optional "Key Column(s)" field in step 6 (only active with
  "Migrate to archive database now", empty = automatic derivation). Also two clarifications from
  the same bug report: an explanatory hint appears when "Migrate now" is active ("Automated
  maintenance for the archive copy is registered automatically...") - previously the maintenance
  section was simply grayed out without comment; and the nested "Copy to an archive database
  before removal" checkbox was reworded ("When partitions expire later, move their data to an
  archive database first...") plus a tooltip, to clarify that it refers to the OTHER, ongoing
  automated retention - not the immediate migration above.
- Verified live against DEV01: a purpose-built test table with a real 4-column composite key (no
  subset of the 4 columns unique on its own, to specifically test the maximum-per-column risk),
  `-BatchSize 137` forces ~4-6 batches per month - 2000/2000 rows archived, source/archive
  checksums identical, no duplicate/skipped rows, resume-point tuple advanced plausibly per month
  in the log. Tested both with an explicit `-KeyColumn` and with automatic derivation. Regression
  test with a single-column IDENTITY table (unchanged behavior) passed.
  **A known, separate limitation** (not part of this change, discovered live against the real
  `Sales.dbo.Bookings` table): `-DateColumn` is internally treated as a real DATE/DATETIME type
  (cast + DATE-typed batch parameters) - a date column stored as `INT` in YYYYMMDD format (like
  `Bookings.BOOKDATE`) is therefore NOT supported ("date is incompatible with int"). This limitation
  already existed before this change and is not part of the composite-key fix - to be addressed
  separately if needed.

## [1.6.2.0] — 2026-07-05

### `Invoke-sqmTableArchiveMigration`: cutover to the archive view + GUI "Migrate now"

A show-stopper from a live test: with "Archive Database" set, the GUI so far only configured a
LATER, automated retention (individual, expired partitions only move to the archive after their
retention period expires) - the source table itself was partitioned in-place immediately and
stayed there. The customer requirement instead was an immediate, complete move: copy +
partitioning in the archive DB, data transfer via the existing MERGE procedure, resume-point
tracking in the source database, and finally renaming the source table + a compatibility view
under the old name pointing to the archive copy - exactly the cutover pattern already established
for `Invoke-sqmTableRelocation`, now also for the monthly, partitioned archive path.

- **`Invoke-sqmTableArchiveMigration`**: new switches `-CutoverToArchiveView` and
  `-RenamedTableSuffix` (default `_Original`, same convention as `Invoke-sqmTableRelocation`).
  Once all requested months (`-StartPeriod`..`-EndPeriod`) have been archived (whether in this
  call or an earlier one), the source table is renamed (fully preserved, no automatic drop) and
  replaced under its old name by a view onto the partitioned archive copy - existing application
  code keeps running unchanged. Idempotent (cutover is skipped if the renamed table already
  exists) and can be guarded via `-WhatIf`/`-Confirm`. The current, still-open month is never
  migrated automatically and therefore remains as a residual in the renamed table - explicitly
  reported in the log so the admin can review/follow up before deleting it. The return object was
  extended with `CutoverPerformed`.
- **`Show-sqmPartitionToolGui`**: new checkbox "Migrate to archive database now" in step 6 -
  mutually exclusive with the existing "later automated retention" option (both are exclusive for
  a single wizard run). In step 7 calls `Invoke-sqmTableArchiveMigration` with
  `-PurgeSourceAfterArchive -CutoverToArchiveView` instead of `Invoke-sqmTablePartitionConversion`
  + `Register-sqmPartitionTable`. `-KeyColumn` is not asked separately - automatic derivation from
  a single-column clustered index/PK as before; for a composite key/heap the function aborts with
  a clear error message.
- Tested live against a real SQL Server (DEV01) - two cases found and fixed there that wouldn't
  have surfaced from a pure code review: (1) a follow-up call on a source table already fully
  emptied (via `-PurgeSourceAfterArchive`) previously already failed when reading the source value
  range ("table is empty"), even though this is exactly the case where `-CutoverToArchiveView`
  should sensibly be applied retroactively - Start/EndPeriod are now derived from
  `dbo.sqm_ArchiveMonthLog` when the source is empty but history already exists. (2) a repeat call
  AFTER a cutover had already happened failed with a misleading "-KeyColumn is required" message
  (the source table is now a view without a clustered index) - this is now detected right at the
  start and treated as a clean no-op ("already completed").

## [1.6.1.0] — 2026-07-05

### `Show-sqmPartitionToolGui`: SQL Server authentication + certificate trust

A show-stopper from a live test against a workgroup machine (no domain trust, only SQL logins
configured): in step 0 ("Connection") the GUI only supported Windows authentication - no
login/password field, no way to connect via SQL auth.

- New fields in step 0: Windows/SQL Server Authentication (radio buttons) + login/password
  (only active with SQL auth). `$script:connParams['SqlCredential']` is built from this and
  reused by ALL following steps (table/column selection, boundary preview, execution) -
  unchanged, already-proven splat pattern.
- **An additional bug found while testing**: the `Get-DbaDatabase` call in step 0 (raw instance
  as a string) does NOT fail with an exception on a self-signed certificate (the normal case for a
  fresh SQL Server install), but only logs a warning and SILENTLY returns 0 databases - in the GUI
  this would have incorrectly shown as "0 database(s) found (OK)", without the actual error
  becoming visible. Fix: connect explicitly for this one call via
  `Connect-DbaInstance -TrustServerCertificate` and use the resulting object for
  `Get-DbaDatabase` (NOT passed on to later steps - passing a connected object with a differing
  `-Database` to another function unexpectedly fell back to Windows auth during testing; the raw
  instance name + `-SqlCredential`, which all sqmPartitionTool functions use themselves, doesn't
  need this and already works fine with a self-signed certificate).

## [1.6.0.0] — 2026-07-05

### Space-friendly, segment-wise migration (source cleanup + shrink)

Customer request: on SAN/storage with little free space, space during a migration keeps getting
tighter, because source and copy both need space at the same time, and previously nothing could
be freed until the migration was fully complete. Two independent, purely additive extensions
(default behavior unchanged):

- **`Invoke-sqmTableArchiveMigration`**: new switches `-PurgeSourceAfterArchive` (deletes, after
  every month confirmed complete, its rows from the source table - only after a row-count
  cross-check against `dbo.sqm_ArchiveMonthLog`, in batches like the existing MERGE-batch
  mechanism), `-ShrinkAfterEveryNPeriods` and `-AggressiveShrink`. No change to
  `sqm_ArchiveMonthBatch.proc.sql` needed - the purge runs entirely in PowerShell after the
  procedure call, using the same month boundary as the MERGE.
- **`Invoke-sqmTablePartitionConversion`**: new `-Method BatchedSwap` (in addition to
  `Default`/`NewTableSwap`) for very large tables without a separate archive database - builds a
  new, empty partitioned copy and moves the data segment by segment (per boundary period, further
  subdivided by `-BatchSize`) via an atomic `DELETE ... OUTPUT ... INTO` (source and target in the
  same database - no separate verify step needed, unlike the cross-archive-database variant
  above). Applies to both heap AND indexed/PK tables (the previous `NewTableSwap` only for
  heaps). Optional `-DataCompression` and periodic shrinking
  (`-ShrinkAfterEveryNSegments`/`-AggressiveShrink`) of the source table while it empties out.
  Finally an `sp_rename` swap (old, now-empty table -> `..._sqmPartOld`, new table -> original
  name) - the source is never automatically dropped, same as with `NewTableSwap`.
  **V1 limitation**: aborts with an error if the table has incoming foreign keys or triggers (for
  these cases keep using `-Method Default`/`NewTableSwap`) - automatic FK/trigger/permission
  carry-over is deliberately not part of this version.
- New private helper function `Get-sqmTableDefinitionSql` (column/index/PK DDL reconstruction),
  extracted from the logic previously duplicated inline in `Invoke-sqmPartitionArchive.ps1`
  (behavior there unchanged, now just reused instead of duplicated).
- New private helper function `Invoke-sqmFileSpaceShrink` (used by both features): by default
  `DBCC SHRINKFILE(..., TRUNCATEONLY)` (fast, no page movement/fragmentation, only returns free
  space at the end of the file), with `-Aggressive` (`-AggressiveShrink` on the calling functions)
  a full shrink instead (more space reclaimed, fragments the remaining indexes - a rebuild is
  recommended afterwards).

## [1.5.1.0] — 2026-07-05

### `-DataCompression` and `-ConfirmArchiveTable` for `Invoke-sqmTableArchiveMigration` / `Invoke-sqmPartitionArchive`

Customer request: some customers insist on a specific compression setting for archive tables,
and an admin should be able to check the empty archive table before the actual
partitioning/data-copy step, instead of the process running through without a pause.

- **`-DataCompression`** (`None`/`Row`/`Page`, default `None`) on both functions. Only applied
  when the archive table is NEWLY created in this call - `SELECT INTO` has no compression clause,
  so it's applied as a separate `ALTER TABLE ... REBUILD` afterwards:
  - `Invoke-sqmTableArchiveMigration`: `REBUILD PARTITION = ALL WITH (DATA_COMPRESSION = ...)`
    AFTER partitioning (applies to all partitions).
  - `Invoke-sqmPartitionArchive`: `REBUILD WITH (DATA_COMPRESSION = ...)` directly after the
    `SELECT INTO` (the archive table here is not partitioned).
- **`-ConfirmArchiveTable`** (switch, off by default) on both functions. Pauses via `Read-Host`
  AFTER creating the empty archive table, BEFORE proceeding with partitioning
  (`Invoke-sqmTableArchiveMigration`) or copying the partition data (`Invoke-sqmPartitionArchive`).
  On rejection: a clean abort, nothing is lost (with `Invoke-sqmPartitionArchive` the partition
  has at this point already been moved into the staging table via SWITCH and stays there for
  manual review).
- Both parameters are purely additive (default values = previous behavior unchanged) - no
  breaking changes for existing calls/jobs.
- **Note**: no existing "handful of rows" test function was found in this module (researched
  before implementation) - if that exists elsewhere, it wasn't part of this module.

## [1.5.0.0] — 2026-07-04

### New function: `Invoke-sqmTableArchiveMigration`

Addition for the case where a not-yet-partitioned, still-active table should NOT be partitioned
in the actual database (that remains the job of `Invoke-sqmTablePartitionConversion`), but
instead moved step by step as a partitioned copy into a separate archive database already set up
by the admin - month by month (YYYYMM) via T-SQL `MERGE`, without touching or deleting the source
table:

- Creates an empty structural copy of the table in the archive database if needed and partitions
  it via the existing `Invoke-sqmTablePartitionConversion` logic (`-ManualStartValue`/
  `-ManualEndValue` from the source's actual value range, since the copy itself is empty) - no
  duplication of the partitioning logic.
- New, dedicated infrastructure **in the source database** (deliberately not in `master`, since
  it's tied to a single migration project): `dbo.sqm_ArchiveMonthLog` (progress log, one row per
  month with a resume point `LastKeyProcessed`) and `dbo.sqm_ArchiveMonthBatch` (batch procedure,
  `MERGE` with `WHEN MATCHED THEN UPDATE` / `WHEN NOT MATCHED THEN INSERT`). New, dedicated
  installer `Install-sqmArchiveMigrationInfra` (reads `sql\archive\*.sql`, deploys to `-Database`
  instead of `master` - separate from the existing `Install-sqmPartitionMaintenanceProcs`, which
  serves `master` exclusively).
- Every batch call is repeatable any number of times via `MERGE` (no duplicates, even for rows
  already archived and since changed in the source). The resume point lives permanently in
  `sqm_ArchiveMonthLog`, not in the function call - an abort at any point (network, process kill)
  loses nothing, a repeat call resumes exactly there.
- The current (still "open") calendar month is NOT migrated by default (`-EndPeriod` default:
  previous month), to avoid a month being logged as "complete" while the source is still actively
  writing to it.
- Deleting the source data is deliberately NOT part of this function - that remains a later,
  manual admin decision after the migration is fully complete.

## [1.4.1.0] — 2026-07-04

### Text support for YYYYMMDD format (DEV03 side, later replaced by [1.4.0.0]/DEV02)

- **`Get-sqmPartitionBoundaryList`**: new BoundaryType `Text` for VARCHAR/NVARCHAR columns with a
  YYYYMMDD string format (e.g. '20240115'). Returns boundaries as strings instead of Int/DateTime.
- **`Invoke-sqmTablePartitionConversion`**: validation and automatic type detection extended
  (varchar/nvarchar -> BoundaryType 'Text'). Warning if BoundaryType doesn't match the column
  type.
- **`Register-sqmPartitionTable`**: BoundaryType parameter updated.
- **All functions**: fully tested on DEV03 with Text/Int/Date examples.
- Developed independently of [1.4.0.0] (DEV02), before the two lines of changes were merged (see
  [1.7.0.0]) - only covered YYYYMMDD, no configurable `-SurrogateDateFormat`.

## [1.4.0.0] — 2026-07-03

### Varchar surrogate keys (BoundaryType 'Text') + configurable yyyyMM format

- So far `BoundaryType 'Int'` only covered numeric YYYYMMDD surrogate keys. Some projects use the
  same date format but as a `char`/`varchar` column, and/or only at month granularity (YYYYMM
  instead of YYYYMMDD). Both are now supported:
  - New `BoundaryType` value `'Text'` (in addition to `'Date'`/`'Int'`) for
    `char`/`varchar`/`nchar`/`nvarchar` surrogate keys.
  - New parameter `-SurrogateDateFormat` (`'yyyyMMdd'` default or `'yyyyMM'`) for
    `Get-sqmPartitionBoundaryList`, `Invoke-sqmTablePartitionConversion` and
    `Register-sqmPartitionTable` - controls whether the surrogate key has day or only month
    precision.
  - `Invoke-sqmTablePartitionConversion` still automatically detects `BoundaryType` from the
    column type when not specified: date types -> `Date`, `int`/`bigint`/`smallint`/`tinyint` ->
    `Int`, `char`/`varchar`/`nchar`/`nvarchar` -> `Text`. The `SqlDataType` that flows into the
    `CREATE PARTITION FUNCTION` DDL is now built with the actual column length for text types
    (e.g. `varchar(6)`); previously an unlength-specified `varchar` (implicitly `varchar(1)`)
    would have been used.
  - `New-sqmPartitionSchemeSet` now quotes `[string]` boundary values as `N'...'` literals in the
    `CREATE PARTITION FUNCTION ... VALUES (...)` DDL.
  - `sqm_ExtendPartitionWindow` (T-SQL maintenance procedure): now reads `SurrogateDateFormat`
    from the registry and parses/builds boundary values depending on format and type (yyyyMM has
    no matching `CONVERT` style and is manually assembled from year/month; `Text` literals are
    quoted, `Int` literals are not).
  - `Invoke-sqmPartitionRetentionSweep.ps1` (retention job): the cutoff comparison previously cast
    the raw boundary value blindly as `[datetime]` - correct for `BoundaryType 'Date'`, but a
    miscast for `'Int'`/`'Text'` (a value like `20240115` interpreted as `[datetime]` ends up as
    an OLE Automation date serial, not as Jan 15, 2024). Now parses depending on format via
    `[datetime]::ParseExact`.
  - `Invoke-sqmPartitionArchive` (`MERGE RANGE` DDL): `[string]` boundary values are now quoted as
    `N'...'` literals instead of relying on implicit int->varchar conversion.
  - `Show-sqmPartitionToolGui`: step 4 (granularity) additionally shows a `Surrogate Date Format`
    selector (`yyyyMMdd`/`yyyyMM`) for non-date columns.
  - `sqm_PartitionRegistry`: new column `SurrogateDateFormat` (with an `ALTER TABLE ... ADD`
    migration path for already-existing installations).
- Verified end-to-end on DEV02: one test table each with a `varchar(6)` column (`BoundaryType
  Text`) and an `int` column (`BoundaryType Int`), both in `yyyyMM` format - the full cycle
  conversion -> `sqm_ExtendPartitionWindow` (including an idempotency re-run) -> retention sweep
  (`Invoke-sqmPartitionRetentionSweep.ps1`) ran through without errors in both cases; boundary
  values and retired partitions were spot-checked against `sys.partition_range_values`.

## [1.3.0.0] — 2026-07-03

### Switched the GUI to English

- **`Show-sqmPartitionToolGui`**: all visible GUI text (step titles, window title, field labels,
  buttons, grid column headers, status messages, confirmation/error dialogs) switched from German
  to English - the earlier "de-DE instead of en-US" fix (1.2.1.0) only affected number/date
  formatting, not the GUI's actual language. Code comments and `Invoke-sqmLogging` messages
  remain deliberately German (consistent with the rest of the project - only the visible
  interface was switched).
- Internal column `Name` identifiers (for `$row.Cells['...']` access in code) left unchanged,
  only the displayed `HeaderText` values were translated - no logic change needed. Cell values
  used as comparison values in code (e.g. status "already partitioned" instead of "bereits
  partitioniert", the compatible column "Yes" instead of "Ja") were updated consistently in both
  places (display AND comparison).
- Clicked through interactively on DEV02 (connection -> select table -> summary): all text
  correctly in English, decimal values still with a dot (e.g. "0.42" MB).

## [1.2.1.0] — 2026-07-03

### Fixes after further feedback

- **Enforced a minimum version of `sqmSQLTool.psd1`**: `RequiredModules` now explicitly requires
  `sqmSQLTool >= 1.9.2.0` (the version in which `Get-sqmSaLogin` was exported, which
  `New-sqmPartitionExtendJob`/`-RetentionJob` need). Previously an older, already-installed
  sqmSQLTool version was loaded without complaint and the error only became visible later with a
  confusing "Get-sqmSaLogin not recognized" message (the root cause of the previously reported
  "step 2 shows no tables" case). `Install.ps1` now also explicitly checks the installed
  sqmSQLTool version and warns with clear guidance if it's too old.
- **Fix `Show-sqmPartitionToolGui`**: `SizeMB` (a decimal value) was passed directly to the
  table-selection grid - .NET renders `[decimal]` values without explicit formatting using the
  thread culture's decimal separator, so under de-DE with a comma instead of a dot (e.g. "12,34"
  instead of "12.34"), even though the rest of the GUI display should be unambiguous.
  `_FormatDisplayValue` now also explicitly formats decimal values with `InvariantCulture`, not
  just date values as before. Verified: under a simulated de-DE culture, `(12.34).ToString()`
  still returns "12,34", the fix correctly returns "12.34".

## [1.2.0.0] — 2026-07-03

### New function: `Invoke-sqmTableRelocation`

Addition after feedback on the existing archive functionality: `Invoke-sqmPartitionArchive`
continuously moves only EXPIRED PARTITIONS of a still-active, partitioned table. For the
one-time, complete relocation of an entire (typically very large) table into a separate database,
there is now `Invoke-sqmTableRelocation`:

- Batch-wise, NON-destructive copy (the source table remains fully unchanged until completion,
  each batch its own small transaction - the transaction log doesn't grow uncontrollably).
- Resumable: on every call reads the actual progress (MAX of the key column in the target) and
  continues from there - `-MaxDurationMinutes` allows deliberately splitting very large tables
  across multiple maintenance windows.
- Cutover only after a complete, verified row-count reconciliation: the original table is renamed
  (a safety net, fully preserved), then a view is created under the original table name that
  points to the target table via a cross-DB query - existing queries/reports keep running
  unchanged.
- Verified on DEV02: 275 rows moved in batches of 100, the view transparently returns the same
  data, the renamed original table remains completely untouched (275 rows).
- Two bugs found and fixed during testing: (1) `MAX()` over an empty target table returns
  `[System.DBNull]::Value`, not PowerShell's `$null` - without special handling this produced an
  empty, syntactically invalid `WHERE` clause (`WHERE [Id] > `). (2) a single-row
  `Invoke-DbaQuery` result is a single `System.Data.DataRow` object instead of an array -
  `$result[0]` then invokes the DataRow's OWN column indexer (returns the value of the first
  column instead of the object itself); `.ColumnName` on that silently returned `$null` instead
  of an error. Fix: explicitly force the result into array context with `@(...)` before indexing.

## [1.1.1.0] — 2026-07-03

### Feedback from the GUI review implemented

- **Fix `Show-sqmPartitionToolGui`**: date values (Min/Max preview, boundary preview) were shown
  with the default `ToString()`, whose format depends on the session/system culture (e.g.
  `06/16/2026` in en-US style vs. `16.06.2026` in de-DE style) - actually misread once while
  clicking through this session (confused with a different date). A new `_FormatDisplayValue`
  helper function now always shows date values unambiguously as `yyyy-MM-dd` (invariant culture).
- **Enhancement `Invoke-sqmPartitionArchive`**: `-ArchiveBatchSize` was previously an ineffective
  parameter - the archive copy always ran as a single `INSERT...SELECT` in one transaction (risk
  for very large partitions: transaction-log growth, long locks, timeouts). Now copies in batches
  (`DELETE TOP (@BatchSize) ... OUTPUT INTO`, each its own transaction) once the partition
  contains more rows than `-ArchiveBatchSize`. Verified on DEV02 (31 rows, ArchiveBatchSize=15 ->
  3 batches, all rows including IDENTITY values correctly carried over).

## [1.1.0.0] — 2026-07-03

### GUI wizard built, critical quarter-boundary bug found and fixed

- `Public/Show-sqmPartitionToolGui.ps1` - new 8-step wizard (Connection -> Table -> Column ->
  Min/Max -> Granularity/Filegroups -> Boundary preview -> Archive/Retention ->
  Summary/Execute), a pure wrapper around existing core functions, dark theme identical to
  `Show-sqmBackupExcludeForm` (sqmSQLTool). Clicked through interactively on DEV02.
- **Critical fix `Get-sqmPartitionBoundaryList`**: `Granularity Quarter` computed incorrect
  quarter boundaries while clicking through the GUI (step 6, boundary preview) - for the test
  table date 2026-06-16 (Q2), the first future buffer period was incorrectly flagged as only
  starting at Q4/2026 instead of Q3/2026. Cause: `[int](($date.Month - 1) / 3)` - PowerShell's `/`
  is ALWAYS floating-point division (unlike T-SQL/C with int operands) and the `[int]` cast
  ROUNDS (instead of truncating), e.g. `[int](5/3)` gives `2`, not `1`. Affected the last month of
  every quarter (March/June/September/December) - for December, this would even have produced
  month 13 (`[datetime]::new(...,13,1)` throws an exception). Fix:
  `[math]::Floor(($date.Month-1)/3.0)` instead of `[int](...)`. Affected both `_PeriodStart` AND
  `_PeriodLabel` (same bug in both places). Verified: the original case (2026-06-16) now
  correctly returns Q3/2026 as the first buffer, the December edge case (previously a potential
  exception) now runs through without error. **Note**: conversions already performed in this
  session (TestOrdersPK, TestOrdersHeap) used `Granularity Month`, not `Quarter` - not affected by
  the bug, no rework needed.
- **Second critical fix `Get-sqmPartitionStatus`**: the `LowerBoundaryValue` column actually
  contained the UPPER boundary of every partition (SQL join `prv.boundary_id =
  p.partition_number` instead of `p.partition_number - 1`) - partition 1 incorrectly showed a
  value instead of NULL/infinity. `Invoke-sqmPartitionArchive`'s `MERGE RANGE` used this column
  for the boundary value and only worked correctly by coincidence, because the (mis-named) value
  happened to be the one actually needed for MERGE RANGE. The retention sweep logic
  (`Invoke-sqmPartitionRetentionSweep.ps1`), on the other hand, read
  `$status[i+1].LowerBoundaryValue` assuming correct semantics - with the buggy column, one
  boundary too far, which could lead to incorrect retire decisions for cutoffs sitting close to a
  period boundary (not visible so far due to the generous test margins used in this session's
  previous tests). Fix: `Get-sqmPartitionStatus` now explicitly returns both
  `LowerBoundaryValue` (the true lower boundary, NULL for partition 1) and `UpperBoundaryValue`
  (the true upper boundary, NULL for the last/future partition) as separate columns - no caller
  needs to infer this from neighboring rows anymore. `Invoke-sqmPartitionArchive` now uses
  `UpperBoundaryValue` for MERGE RANGE, the retention sweep uses `$oldest.UpperBoundaryValue`
  directly. Verified on DEV02: correct boundaries for all 14 partitions (partition 1 now
  correctly shows NO lower boundary), retiring partition 2 merges the correct boundary (269 of
  300 rows correctly retained).

### Maintenance jobs implemented

- `sql/sqm_ExtendPartitionWindow.proc.sql` - instance-wide procedure, extends the sliding window
  of all active registry entries (only FilegroupStrategy 'Single' automatically, see the comment
  in the file). Fix: `EXEC()` doesn't accept an expression that inlines `QUOTENAME()` directly via
  string concatenation (a syntax error despite a valid expression for SELECT) - it must first be
  written into a variable. Fix: an off-by-one - the next period to add is one period AFTER the
  existing max boundary, not at it (otherwise "duplicate range boundary values"). Verified on
  DEV02 (28 boundaries added, second run correctly a no-op).
- `jobs/Invoke-sqmPartitionRetentionSweep.ps1` - a PowerShell script (deliberately not a T-SQL
  procedure, see the comment in the file) for the weekly retention/archiving, uses the
  already-tested `Invoke-sqmPartitionArchive`. Fix: `Where-Object { $_.RetentionValue }` alone
  doesn't filter out NULL values (returned from SQL Server as `[DBNull]::Value`) - explicitly
  checks `-isnot [System.DBNull]`. Fix: partition numbers shift after every MERGE RANGE (all
  subsequent partitions move down one number) - a list of PartitionNumber values planned ahead of
  time becomes invalid after the first removal; the status is now re-read on every iteration.
  Verified on DEV02 (13 partitions removed, all 2000 original rows correctly found again in the
  archive).
- `Public/New-sqmPartitionExtendJob.ps1`, `Public/New-sqmPartitionRetentionJob.ps1` - create the
  two instance-wide SQL Agent jobs (daily/weekly), `-Update` switch idempotent. Verified on DEV02
  (Create/AlreadyExists/Update for both jobs).
- Added the export of `Get-sqmSaLogin` from sqmSQLTool (see its CHANGELOG 1.9.2.0) - the same
  cross-module visibility restriction as with `Invoke-sqmLogging`.

### Core conversion functions completed

- `Get-sqmPartitionCandidateTable`, `Get-sqmPartitionColumnCandidate`,
  `Get-sqmPartitionColumnRange`, `Get-sqmPartitionBoundaryList`,
  `Test-sqmPartitionReadiness`, `Test-sqmPartitionIndexAlignment`,
  `New-sqmPartitionFilegroupPlan`, `New-sqmPartitionSchemeSet`,
  `Invoke-sqmTablePartitionConversion`, `Register-sqmPartitionTable`,
  `Get-sqmPartitionRegistry`, `Get-sqmPartitionStatus`,
  `Remove-sqmPartitionRegistration`, `Invoke-sqmPartitionArchive`
  implemented and verified on DEV02 against PK and heap test tables.
- Fix `Invoke-sqmPartitionArchive`: SWITCH PARTITION failed with "no matching
  index", even though the staging table's columns/uniqueness were structurally
  identical. Root cause (verified empirically via a minimal repro): if the
  source index is defined as a PRIMARY KEY/UNIQUE CONSTRAINT, SQL Server
  requires a constraint on the staging table too (not just a structurally
  identical plain index). This now applies to all indexes of the source table
  (not just the clustered index).
- Fix `Invoke-sqmPartitionArchive`: the IDENTITY property wasn't carried over
  when creating the staging table (also required for SWITCH PARTITION).
- Fix `Invoke-sqmPartitionArchive`: the archive copy failed with an
  "IDENTITY_INSERT" error for IDENTITY columns - the copy now uses an
  explicit column list and `SET IDENTITY_INSERT ON/OFF` where needed.
- Fix `Invoke-sqmPartitionArchive`: `Invoke-DbaQuery -ErrorAction Stop` didn't
  throw a terminating exception on real SQL Server execution errors
  (execution continued with just a warning) - added `-EnableException`
  everywhere as well.
- Fix `Get-sqmPartitionStatus`: invalid `return foreach (...)` syntax.

## [1.0.0.0] — 2026-07-03

### Initial project

- Basic module scaffold created (psd1/psm1, Public/Private/sql/Docs/jobs/tests
  structure, RequiredModules `dbatools` + `sqmSQLTool`).
- Concept: `master.dbo.sqm_PartitionRegistry` as a central metadata table
  (one row per registered table), two instance-wide SQL Agent jobs
  (`sqm_ExtendPartitionWindow`, `sqm_RetirePartitionWindow`) instead of a
  job per table.
- Further functionality (core conversion, maintenance jobs, GUI wizard)
  follows in subsequent versions — see the project plan.
