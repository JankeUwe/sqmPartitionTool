-- ============================================================================
-- master.dbo.sqm_ExtendPartitionWindow - Verteiler
-- Die Registry liegt nicht in master, sondern in eigenen Datenbanken (Basisname in der
-- Extended Property sqm_PartitionRegistryDatabase von master, Standard sqmAdmin, je AG
-- ggf. <Basis>_<AGName>). Diese Prozedur ruft die gleichnamige Prozedur jeder lokal
-- beschreibbaren Registry-Datenbank auf. Secondaries werden still uebersprungen.
-- ============================================================================
CREATE OR ALTER PROCEDURE dbo.sqm_ExtendPartitionWindow
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @Base SYSNAME = ISNULL(CONVERT(SYSNAME, (SELECT value FROM master.sys.extended_properties
        WHERE class = 0 AND name = N'sqm_PartitionRegistryDatabase')), N'sqmAdmin');
    DECLARE @Like NVARCHAR(300) = REPLACE(REPLACE(REPLACE(@Base, N'[', N'[[]'), N'_', N'[_]'), N'%', N'[%]') + N'[_]%';
    DECLARE @Db SYSNAME, @Proc NVARCHAR(400), @Errors NVARCHAR(MAX) = N'';

    DECLARE db_cursor CURSOR LOCAL FAST_FORWARD FOR
        SELECT name FROM sys.databases
        WHERE (name = @Base OR name LIKE @Like) AND state = 0;

    OPEN db_cursor;
    FETCH NEXT FROM db_cursor INTO @Db;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        IF CONVERT(NVARCHAR(60), DATABASEPROPERTYEX(@Db, N'Updateability')) = N'READ_WRITE'
        BEGIN
            SET @Proc = QUOTENAME(@Db) + N'.dbo.sqm_ExtendPartitionWindow';
            IF OBJECT_ID(@Proc) IS NOT NULL
            BEGIN
                BEGIN TRY
                    EXEC @Proc;
                END TRY
                BEGIN CATCH
                    SET @Errors = @Errors + N'[' + @Db + N'] ' + ERROR_MESSAGE() + N' ';
                END CATCH
            END
        END
        FETCH NEXT FROM db_cursor INTO @Db;
    END
    CLOSE db_cursor;
    DEALLOCATE db_cursor;

    -- Noch nicht uebernommene Alt-Eintraege in master, deren Datenbank hier beschreibbar ist
    IF OBJECT_ID(N'master.dbo.sqm_PartitionRegistry', N'U') IS NOT NULL
    BEGIN
        DECLARE @Legacy INT = 0;
        EXEC sp_executesql N'SELECT @n = COUNT(*) FROM master.dbo.sqm_PartitionRegistry
            WHERE IsActive = 1 AND CONVERT(NVARCHAR(60), DATABASEPROPERTYEX(DatabaseName, ''Updateability'')) = N''READ_WRITE''',
            N'@n INT OUTPUT', @n = @Legacy OUTPUT;
        IF @Legacy > 0
            SET @Errors = @Errors + N'master.dbo.sqm_PartitionRegistry enthaelt noch nicht uebernommene Eintraege - Move-sqmPartitionRegistry ausfuehren. ';
    END

    IF @Errors <> N''
        RAISERROR(N'sqm_ExtendPartitionWindow: %s', 16, 1, @Errors);
END
GO
