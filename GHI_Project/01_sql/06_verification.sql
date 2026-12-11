/* =====================================================================
   GHI — 06 : requêtes de vérification après exécution des packages SSIS
   ===================================================================== */
USE GHI_DW;
GO
-- 1) Journal du dernier chargement
SELECT TOP (60) * FROM etl.LoadLog ORDER BY LogId DESC;

-- 2) Contrôles qualité (bloquants et avertissements d'abord)
SELECT TOP (300) * FROM etl.DQReport
ORDER BY CASE Severity WHEN N'BLOQUANT' THEN 0 WHEN N'AVERT' THEN 1 ELSE 2 END, DQId DESC;

-- 3) Volumétrie des 5 étoiles
SELECT N'A_Fact_SanteAnnuelle' AS Etoile, COUNT(*) AS Lignes FROM dm_sa.A_Fact_SanteAnnuelle
UNION ALL SELECT N'B_Fact_Epidemies',     COUNT(*) FROM dm_ep.B_Fact_Epidemies
UNION ALL SELECT N'C_Fact_Vaccination',   COUNT(*) FROM dm_va.C_Fact_Vaccination
UNION ALL SELECT N'D_Fact_SystemesSante', COUNT(*) FROM dm_ss.D_Fact_SystemesSante
UNION ALL SELECT N'E_Fact_ProfilsML',     COUNT(*) FROM dm_ml.E_Fact_ProfilsML;

-- 4) Couverture par indicateur (pays, années)
SELECT i.Domain, i.IndicatorCode, i.IndicatorName, COUNT(*) AS Lignes,
       COUNT(DISTINCT f.CountryKey) AS Pays, MIN(d.Annee) AS AnneeMin, MAX(d.Annee) AS AnneeMax
FROM (SELECT CountryKey, DateKey, IndicatorKey FROM dw.FactSanteAnnuelle
      UNION ALL SELECT CountryKey, DateKey, IndicatorKey FROM dw.FactSystemeSante
      UNION ALL SELECT CountryKey, DateKey, IndicatorKey FROM dw.FactEpidemie
      UNION ALL SELECT CountryKey, DateKey, IndicatorKey FROM dw.FactVaccination) f
JOIN dw.DimIndicator i ON i.IndicatorKey = f.IndicatorKey
JOIN dw.DimDate d ON d.DateKey = f.DateKey
GROUP BY i.Domain, i.IndicatorCode, i.IndicatorName
ORDER BY i.Domain, i.IndicatorCode;

-- 5) Exemple de KPI recalculé en SQL (réconciliation avec Power BI) : espérance de vie 2019, Tunisie
SELECT c.CountryName, d.Annee, f.Valeur
FROM dw.FactSanteAnnuelle f
JOIN dw.DimCountry c ON c.CountryKey = f.CountryKey
JOIN dw.DimDate d ON d.DateKey = f.DateKey
JOIN dw.DimIndicator i ON i.IndicatorKey = f.IndicatorKey
JOIN dw.DimSex s ON s.SexKey = f.SexKey
WHERE i.IndicatorCode = N'LE_BIRTH' AND s.SexCode = N'BTSX' AND c.ISO3 = 'TUN' AND d.Annee = 2019;
GO
