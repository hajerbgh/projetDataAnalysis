/* =====================================================================
   GHI — Installation complète de la base (à exécuter UNE fois)
   SSMS : menu Requête > Mode SQLCMD (activer), puis F5.
   Adapter le chemin ci-dessous au dossier où se trouvent les scripts.
   ===================================================================== */
:setvar SqlDir "C:\GHI\GHI_Project\01_sql"
:r $(SqlDir)\01_create_database.sql
:r $(SqlDir)\02_staging.sql
:r $(SqlDir)\03_dw_schema.sql
:r $(SqlDir)\04_etl_procedures.sql
:r $(SqlDir)\05_datamarts.sql
PRINT N'Base GHI_DW installée : lancer maintenant le package SSIS P00_Master.dtsx';
