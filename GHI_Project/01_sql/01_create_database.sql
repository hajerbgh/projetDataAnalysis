/* =====================================================================
   GLOBAL HEALTH INTELLIGENCE — 01 : base de données et schémas
   Cible : SQL Server 2017+ (BULK INSERT FORMAT='CSV')
   ===================================================================== */
IF DB_ID(N'GHI_DW') IS NULL
    CREATE DATABASE GHI_DW;
GO
ALTER DATABASE GHI_DW SET RECOVERY SIMPLE;
GO
USE GHI_DW;
GO
/* stg_raw   : copie brute, tout en texte (traçabilité)
   stg_clean : données typées, harmonisées, dédoublonnées
   dw        : entrepôt dimensionnel (dimensions conformes + 5 faits, 1 par domaine)
   etl       : procédures, journal, rapport qualité
   dm_sa / dm_ep / dm_va / dm_ss / dm_ml : 5 datamarts = 5 étoiles isolées (vues) */
DECLARE @s TABLE (name SYSNAME);
INSERT @s VALUES (N'stg_raw'),(N'stg_clean'),(N'dw'),(N'etl'),
                 (N'dm_sa'),(N'dm_ep'),(N'dm_va'),(N'dm_ss'),(N'dm_ml');
DECLARE @n SYSNAME, @sql NVARCHAR(200);
DECLARE c CURSOR LOCAL FAST_FORWARD FOR SELECT name FROM @s;
OPEN c; FETCH NEXT FROM c INTO @n;
WHILE @@FETCH_STATUS = 0
BEGIN
    IF SCHEMA_ID(@n) IS NULL
    BEGIN
        SET @sql = N'CREATE SCHEMA ' + QUOTENAME(@n) + N' AUTHORIZATION dbo;';
        EXEC (@sql);
    END
    FETCH NEXT FROM c INTO @n;
END
CLOSE c; DEALLOCATE c;
GO
