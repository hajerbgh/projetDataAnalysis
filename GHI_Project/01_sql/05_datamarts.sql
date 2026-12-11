/* =====================================================================
   GHI — 05 : 5 datamarts = 5 schémas en ÉTOILE ISOLÉS (vues)
   Chaque datamart expose 1 fait + ses dimensions, filtrées sur les membres
   réellement utilisés. Les clés sont préfixées par la lettre du domaine
   (A_, B_, C_, D_, E_) : Power BI ne peut relier une table qu'à sa propre
   étoile => aucune constellation, aucune relation ambiguë.
     dm_sa (A) Santé annuelle & mortalité   -> dashboards 1 et 2 (cahier 1) / pages 1 et 3 (cahier 2)
     dm_ep (B) Épidémies                    -> dashboard 3 / page 4
     dm_va (C) Vaccination                  -> dashboard 4 / page 5
     dm_ss (D) Systèmes de santé            -> dashboard 5 / pages 1 et 2
     dm_ml (E) Profils pays & prévision     -> dashboard 6 / page 6
   ===================================================================== */
USE GHI_DW;
GO
/* =========================== A — dm_sa =========================== */
CREATE OR ALTER VIEW dm_sa.A_Fact_SanteAnnuelle AS
SELECT f.CountryKey AS A_CountryKey, f.DateKey AS A_DateKey, f.IndicatorKey AS A_IndicatorKey,
       f.CauseKey AS A_CauseKey, f.SexKey AS A_SexKey, f.AgeKey AS A_AgeKey, f.SourceKey AS A_SourceKey,
       CAST(f.Valeur AS FLOAT) AS Valeur, CAST(f.BorneInf AS FLOAT) AS BorneInf, CAST(f.BorneSup AS FLOAT) AS BorneSup,
       CAST(f.PopulationRef AS FLOAT) AS PopulationRef
FROM dw.FactSanteAnnuelle f;
GO
CREATE OR ALTER VIEW dm_sa.A_Dim_Pays AS
SELECT c.CountryKey AS A_CountryKey, c.ISO3, c.CountryName AS Pays, c.WHORegionName AS RegionOMS,
       c.WBRegion AS RegionBM, c.IncomeGroup AS GroupeRevenu
FROM dw.DimCountry c WHERE c.CountryKey IN (SELECT CountryKey FROM dw.FactSanteAnnuelle);
GO
CREATE OR ALTER VIEW dm_sa.A_Dim_Date AS
SELECT d.DateKey AS A_DateKey, d.FullDate AS DateComplete, d.Annee, d.PhasePandemique
FROM dw.DimDate d WHERE d.DateKey IN (SELECT DateKey FROM dw.FactSanteAnnuelle);
GO
CREATE OR ALTER VIEW dm_sa.A_Dim_Indicateur AS
SELECT i.IndicatorKey AS A_IndicatorKey, i.IndicatorCode AS CodeIndicateur, i.IndicatorName AS Indicateur,
       i.Unit AS Unite, i.Category AS Categorie, i.FavorableDirection AS SensFavorable, i.AggregationRule AS RegleAgregation
FROM dw.DimIndicator i WHERE i.IndicatorKey IN (SELECT IndicatorKey FROM dw.FactSanteAnnuelle);
GO
CREATE OR ALTER VIEW dm_sa.A_Dim_Cause AS
SELECT c.CauseKey AS A_CauseKey, c.CauseCode AS CodeCause, c.CauseName AS Cause, c.CauseGroup AS GroupeCause
FROM dw.DimCause c WHERE c.CauseKey IN (SELECT CauseKey FROM dw.FactSanteAnnuelle);
GO
CREATE OR ALTER VIEW dm_sa.A_Dim_Sexe AS
SELECT s.SexKey AS A_SexKey, s.SexCode AS CodeSexe, s.SexLabel AS Sexe
FROM dw.DimSex s WHERE s.SexKey IN (SELECT SexKey FROM dw.FactSanteAnnuelle);
GO
CREATE OR ALTER VIEW dm_sa.A_Dim_Age AS
SELECT a.AgeKey AS A_AgeKey, a.AgeCode AS CodeAge, a.AgeGroup AS GroupeAge, a.AgeMin, a.AgeMax
FROM dw.DimAge a WHERE a.AgeKey IN (SELECT AgeKey FROM dw.FactSanteAnnuelle);
GO
CREATE OR ALTER VIEW dm_sa.A_Dim_Source AS
SELECT s.SourceKey AS A_SourceKey, s.Organization AS Organisme, s.DatasetName AS JeuDeDonnees,
       s.URL, s.DataVersion AS VersionDonnees, s.RetrievalDate AS DateExtraction
FROM dw.DimSource s WHERE s.SourceKey IN (SELECT SourceKey FROM dw.FactSanteAnnuelle);
GO
/* =========================== B — dm_ep =========================== */
CREATE OR ALTER VIEW dm_ep.B_Fact_Epidemies AS
SELECT f.CountryKey AS B_CountryKey, f.DateKey AS B_DateKey, f.DiseaseKey AS B_DiseaseKey,
       f.IndicatorKey AS B_IndicatorKey, f.SourceKey AS B_SourceKey,
       CAST(f.Valeur AS FLOAT) AS Valeur, CAST(f.PopulationRef AS FLOAT) AS PopulationRef
FROM dw.FactEpidemie f;
GO
CREATE OR ALTER VIEW dm_ep.B_Dim_Pays AS
SELECT c.CountryKey AS B_CountryKey, c.ISO3, c.CountryName AS Pays, c.WHORegionName AS RegionOMS,
       c.WBRegion AS RegionBM, c.IncomeGroup AS GroupeRevenu
FROM dw.DimCountry c WHERE c.CountryKey IN (SELECT CountryKey FROM dw.FactEpidemie);
GO
CREATE OR ALTER VIEW dm_ep.B_Dim_Date AS
SELECT d.DateKey AS B_DateKey, d.FullDate AS DateComplete, d.Annee, d.Mois, d.NomMois, d.SemaineISO, d.AnneeISO,
       d.AnneeSemaine, d.SaisonHN, d.PhasePandemique
FROM dw.DimDate d WHERE d.DateKey IN (SELECT DateKey FROM dw.FactEpidemie);
GO
CREATE OR ALTER VIEW dm_ep.B_Dim_Maladie AS
SELECT m.DiseaseKey AS B_DiseaseKey, m.DiseaseCode AS CodeMaladie, m.DiseaseName AS Maladie,
       m.DiseaseFamily AS FamilleMaladie, m.Pathogen AS Pathogene
FROM dw.DimDisease m WHERE m.DiseaseKey IN (SELECT DiseaseKey FROM dw.FactEpidemie);
GO
CREATE OR ALTER VIEW dm_ep.B_Dim_Metrique AS
SELECT i.IndicatorKey AS B_IndicatorKey, i.IndicatorCode AS CodeMetrique, i.IndicatorName AS Metrique,
       i.Unit AS Unite, i.Category AS FamilleMetrique, i.Periodicity AS Periodicite
FROM dw.DimIndicator i WHERE i.IndicatorKey IN (SELECT IndicatorKey FROM dw.FactEpidemie);
GO
CREATE OR ALTER VIEW dm_ep.B_Dim_Source AS
SELECT s.SourceKey AS B_SourceKey, s.Organization AS Organisme, s.DatasetName AS JeuDeDonnees,
       s.URL, s.DataVersion AS VersionDonnees, s.RetrievalDate AS DateExtraction
FROM dw.DimSource s WHERE s.SourceKey IN (SELECT SourceKey FROM dw.FactEpidemie);
GO
/* =========================== C — dm_va =========================== */
CREATE OR ALTER VIEW dm_va.C_Fact_Vaccination AS
SELECT f.CountryKey AS C_CountryKey, f.DateKey AS C_DateKey, f.AntigenKey AS C_AntigenKey,
       f.IndicatorKey AS C_IndicatorKey, f.SourceKey AS C_SourceKey,
       CAST(f.Valeur AS FLOAT) AS Valeur, CAST(f.PopulationRef AS FLOAT) AS PopulationRef,
       CAST(f.PopCibleRef AS FLOAT) AS PopCibleRef
FROM dw.FactVaccination f;
GO
CREATE OR ALTER VIEW dm_va.C_Dim_Pays AS
SELECT c.CountryKey AS C_CountryKey, c.ISO3, c.CountryName AS Pays, c.WHORegionName AS RegionOMS,
       c.WBRegion AS RegionBM, c.IncomeGroup AS GroupeRevenu
FROM dw.DimCountry c WHERE c.CountryKey IN (SELECT CountryKey FROM dw.FactVaccination);
GO
CREATE OR ALTER VIEW dm_va.C_Dim_Date AS
SELECT d.DateKey AS C_DateKey, d.FullDate AS DateComplete, d.Annee, d.Mois, d.SemaineISO, d.AnneeSemaine, d.PhasePandemique
FROM dw.DimDate d WHERE d.DateKey IN (SELECT DateKey FROM dw.FactVaccination);
GO
CREATE OR ALTER VIEW dm_va.C_Dim_Antigene AS
SELECT a.AntigenKey AS C_AntigenKey, a.AntigenCode AS CodeAntigene, a.AntigenName AS Antigene,
       a.VaccineName AS Vaccin, a.DoseNumber AS NumeroDose, CAST(a.TargetPct AS FLOAT) AS CiblePct
FROM dw.DimVaccineAntigen a WHERE a.AntigenKey IN (SELECT AntigenKey FROM dw.FactVaccination);
GO
CREATE OR ALTER VIEW dm_va.C_Dim_Metrique AS
SELECT i.IndicatorKey AS C_IndicatorKey, i.IndicatorCode AS CodeMetrique, i.IndicatorName AS Metrique,
       i.Unit AS Unite, i.Category AS FamilleMetrique, i.Periodicity AS Periodicite
FROM dw.DimIndicator i WHERE i.IndicatorKey IN (SELECT IndicatorKey FROM dw.FactVaccination);
GO
CREATE OR ALTER VIEW dm_va.C_Dim_Source AS
SELECT s.SourceKey AS C_SourceKey, s.Organization AS Organisme, s.DatasetName AS JeuDeDonnees,
       s.URL, s.DataVersion AS VersionDonnees, s.RetrievalDate AS DateExtraction
FROM dw.DimSource s WHERE s.SourceKey IN (SELECT SourceKey FROM dw.FactVaccination);
GO
/* =========================== D — dm_ss =========================== */
CREATE OR ALTER VIEW dm_ss.D_Fact_SystemesSante AS
SELECT f.CountryKey AS D_CountryKey, f.DateKey AS D_DateKey, f.IndicatorKey AS D_IndicatorKey, f.SourceKey AS D_SourceKey,
       CAST(f.Valeur AS FLOAT) AS Valeur, CAST(f.BorneInf AS FLOAT) AS BorneInf, CAST(f.BorneSup AS FLOAT) AS BorneSup,
       CAST(f.PopulationRef AS FLOAT) AS PopulationRef
FROM dw.FactSystemeSante f;
GO
CREATE OR ALTER VIEW dm_ss.D_Dim_Pays AS
SELECT c.CountryKey AS D_CountryKey, c.ISO3, c.CountryName AS Pays, c.WHORegionName AS RegionOMS,
       c.WBRegion AS RegionBM, c.IncomeGroup AS GroupeRevenu
FROM dw.DimCountry c WHERE c.CountryKey IN (SELECT CountryKey FROM dw.FactSystemeSante);
GO
CREATE OR ALTER VIEW dm_ss.D_Dim_Date AS
SELECT d.DateKey AS D_DateKey, d.FullDate AS DateComplete, d.Annee
FROM dw.DimDate d WHERE d.DateKey IN (SELECT DateKey FROM dw.FactSystemeSante);
GO
CREATE OR ALTER VIEW dm_ss.D_Dim_Indicateur AS
SELECT i.IndicatorKey AS D_IndicatorKey, i.IndicatorCode AS CodeIndicateur, i.IndicatorName AS Indicateur,
       i.Unit AS Unite, i.Category AS Categorie, i.Periodicity AS Periodicite,
       i.FavorableDirection AS SensFavorable, i.AggregationRule AS RegleAgregation
FROM dw.DimIndicator i WHERE i.IndicatorKey IN (SELECT IndicatorKey FROM dw.FactSystemeSante);
GO
CREATE OR ALTER VIEW dm_ss.D_Dim_Source AS
SELECT s.SourceKey AS D_SourceKey, s.Organization AS Organisme, s.DatasetName AS JeuDeDonnees,
       s.URL, s.DataVersion AS VersionDonnees, s.RetrievalDate AS DateExtraction
FROM dw.DimSource s WHERE s.SourceKey IN (SELECT SourceKey FROM dw.FactSystemeSante);
GO
/* =========================== E — dm_ml =========================== */
CREATE OR ALTER VIEW dm_ml.E_Fact_ProfilsML AS
SELECT f.CountryKey AS E_CountryKey, f.DateKey AS E_DateKey, f.ModelKey AS E_ModelKey, f.FeatureKey AS E_FeatureKey,
       f.EvalSetKey AS E_EvalSetKey, f.IndicatorKey AS E_IndicatorKey,
       CAST(f.Valeur AS FLOAT) AS Valeur, CAST(f.BorneInf AS FLOAT) AS BorneInf, CAST(f.BorneSup AS FLOAT) AS BorneSup
FROM dw.FactML f;
GO
CREATE OR ALTER VIEW dm_ml.E_Dim_Pays AS
SELECT c.CountryKey AS E_CountryKey, c.ISO3, c.CountryName AS Pays, c.WHORegionName AS RegionOMS,
       c.WBRegion AS RegionBM, c.IncomeGroup AS GroupeRevenu
FROM dw.DimCountry c WHERE c.CountryKey IN (SELECT CountryKey FROM dw.FactML);
GO
CREATE OR ALTER VIEW dm_ml.E_Dim_Date AS
SELECT d.DateKey AS E_DateKey, d.FullDate AS DateComplete, d.Annee AS AnneeCible
FROM dw.DimDate d WHERE d.DateKey IN (SELECT DateKey FROM dw.FactML);
GO
CREATE OR ALTER VIEW dm_ml.E_Dim_Modele AS
SELECT m.ModelKey AS E_ModelKey, m.ModelCode AS CodeModele, m.ModelName AS Modele, m.ModelVersion AS Version,
       m.Algorithm AS Algorithme, m.FeatureSet AS JeuVariables, m.TrainingPeriod AS PeriodeEntrainement,
       m.ValidationScheme AS SchemaValidation
FROM dw.DimModel m WHERE m.ModelKey IN (SELECT ModelKey FROM dw.FactML);
GO
CREATE OR ALTER VIEW dm_ml.E_Dim_Variable AS
SELECT v.FeatureKey AS E_FeatureKey, v.FeatureCode AS CodeVariable, v.FeatureName AS Variable,
       v.FeatureFamily AS FamilleVariable, v.Unit AS Unite, v.Definition, v.FeatureSet AS JeuVariables
FROM dw.DimFeature v WHERE v.FeatureKey IN (SELECT FeatureKey FROM dw.FactML);
GO
CREATE OR ALTER VIEW dm_ml.E_Dim_JeuEvaluation AS
SELECT e.EvalSetKey AS E_EvalSetKey, e.EvalSetCode AS CodeJeu, e.EvalSetName AS JeuEvaluation,
       e.SplitType AS TypeDecoupage, e.PeriodLabel AS Periode
FROM dw.DimEvalSet e WHERE e.EvalSetKey IN (SELECT EvalSetKey FROM dw.FactML);
GO
CREATE OR ALTER VIEW dm_ml.E_Dim_Metrique AS
SELECT i.IndicatorKey AS E_IndicatorKey, i.IndicatorCode AS CodeMetrique, i.IndicatorName AS Metrique,
       i.Unit AS Unite, i.Category AS FamilleMetrique
FROM dw.DimIndicator i WHERE i.IndicatorKey IN (SELECT IndicatorKey FROM dw.FactML);
GO
