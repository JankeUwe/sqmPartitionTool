-- ============================================================================
-- sqm_PartitionRegistry
-- Eine Zeile pro partitionierter und zur Wartung registrierter Tabelle. Liegt in einer
-- eigenen Datenbank (Standard: sqmAdmin), je Verfuegbarkeitsgruppe eine - sie wandert
-- damit bei Failover, neuem Replikat und Restore mit und bleibt von Hersteller-Updates
-- der Anwendungsdatenbank unberuehrt. Wird IN der Registry-Datenbank ausgefuehrt.
-- ============================================================================
IF OBJECT_ID(N'dbo.sqm_PartitionRegistry', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.sqm_PartitionRegistry
    (
        RegistryId             INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_sqm_PartitionRegistry PRIMARY KEY,
        DatabaseName            SYSNAME       NOT NULL,
        SchemaName              SYSNAME       NOT NULL,
        TableName               SYSNAME       NOT NULL,
        PartitionColumn         SYSNAME       NOT NULL,
        PartitionFunctionName   SYSNAME       NOT NULL,
        PartitionSchemeName     SYSNAME       NOT NULL,
        -- Month | Quarter | Year
        Granularity             VARCHAR(10)   NOT NULL,
        -- Date (echte date/datetime2-Spalte) | Int (numerischer Surrogatschluessel) |
        -- Text (char/varchar-Surrogatschluessel mit demselben Zahlenformat als String)
        BoundaryType            VARCHAR(10)   NOT NULL,
        -- Nur relevant bei BoundaryType Int/Text: 'yyyyMMdd' oder 'yyyyMM' - NULL bei BoundaryType Date
        SurrogateDateFormat     VARCHAR(10)   NULL,
        -- Single (ein gemeinsames Filegroup) | PerPeriod (ein Filegroup je Zeitraum)
        FilegroupStrategy       VARCHAR(10)   NOT NULL,
        -- Wie viele zukuenftige, leere Perioden beim Extend-Job vorgehalten werden
        FutureBufferPeriods     INT           NOT NULL CONSTRAINT DF_sqm_PartitionRegistry_FutureBufferPeriods DEFAULT (3),
        -- Retention: NULL = keine automatische Loeschung/Archivierung fuer diese Tabelle
        RetentionValue          INT           NULL,
        -- Months | Years
        RetentionUnit           VARCHAR(10)   NULL,
        ArchiveEnabled          BIT           NOT NULL CONSTRAINT DF_sqm_PartitionRegistry_ArchiveEnabled DEFAULT (0),
        ArchiveDatabaseName     SYSNAME       NULL,
        ArchiveSchemaName       SYSNAME       NULL,
        -- Batchgroesse fuer die Kopie in die Archiv-Datenbank
        ArchiveBatchSize        INT           NOT NULL CONSTRAINT DF_sqm_PartitionRegistry_ArchiveBatchSize DEFAULT (50000),
        -- None | Row | Page - wird beim automatischen Retention-Sweep per ALTER TABLE ... REBUILD
        -- auf die Archiv-Kopie angewendet (siehe Invoke-sqmPartitionArchive); nur relevant, wenn
        -- ArchiveEnabled=1, da unkomprimiert geloeschte Partitionen keine Kompression brauchen
        DataCompression         VARCHAR(10)   NOT NULL CONSTRAINT DF_sqm_PartitionRegistry_DataCompression DEFAULT ('None'),
        -- IsActive=0: Tabelle bleibt partitioniert, wird aber von den Wartungs-Jobs ignoriert
        -- (Register-sqmPartitionTable/Remove-sqmPartitionRegistration steuern dieses Flag)
        IsActive                BIT           NOT NULL CONSTRAINT DF_sqm_PartitionRegistry_IsActive DEFAULT (1),
        CreatedBy               SYSNAME       NOT NULL CONSTRAINT DF_sqm_PartitionRegistry_CreatedBy DEFAULT (SUSER_SNAME()),
        CreatedAt                DATETIME2    NOT NULL CONSTRAINT DF_sqm_PartitionRegistry_CreatedAt DEFAULT (SYSDATETIME()),
        LastExtendedAt            DATETIME2    NULL,
        LastRetentionRunAt        DATETIME2    NULL,
        CONSTRAINT UQ_sqm_PartitionRegistry_Table UNIQUE (DatabaseName, SchemaName, TableName)
    );
END
GO
