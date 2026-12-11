/* =====================================================================
   GHI — 03 : entrepôt dimensionnel (schéma dw)
   Choix : UNE table de faits par domaine (5 au lieu de 9), au grain "long"
   (une ligne = une valeur d'une métrique). Les faits de la constellation
   initiale deviennent des valeurs de la dimension Indicateur/Métrique.
     A  dw.FactSanteAnnuelle  = FactHealthIndicator + FactMortality
     B  dw.FactEpidemie       = FactEpidemicWeekly (+ rougeole annuelle)
     C  dw.FactVaccination    = FactVaccineCoverage + FactCovidVaccination
     D  dw.FactSystemeSante   = FactHealthSystem (+ équipements médicaux)
     E  dw.FactML             = FactLifeExpectancyPrediction + FactModelMetrics
                                + FactFeatureImportance (+ valeurs des variables)
   Membres "-1 = Non applicable" pour les dimensions sans objet sur une ligne.
   ===================================================================== */
USE GHI_DW;
GO
/* Suppression dans l'ordre (faits puis dimensions) pour ré-exécution */
IF OBJECT_ID('dw.FactSanteAnnuelle') IS NOT NULL DROP TABLE dw.FactSanteAnnuelle;
IF OBJECT_ID('dw.FactEpidemie')      IS NOT NULL DROP TABLE dw.FactEpidemie;
IF OBJECT_ID('dw.FactVaccination')   IS NOT NULL DROP TABLE dw.FactVaccination;
IF OBJECT_ID('dw.FactSystemeSante')  IS NOT NULL DROP TABLE dw.FactSystemeSante;
IF OBJECT_ID('dw.FactML')            IS NOT NULL DROP TABLE dw.FactML;
IF OBJECT_ID('dw.DimDate')           IS NOT NULL DROP TABLE dw.DimDate;
IF OBJECT_ID('dw.DimCountry')        IS NOT NULL DROP TABLE dw.DimCountry;
IF OBJECT_ID('dw.DimSource')         IS NOT NULL DROP TABLE dw.DimSource;
IF OBJECT_ID('dw.DimIndicator')      IS NOT NULL DROP TABLE dw.DimIndicator;
IF OBJECT_ID('dw.DimCause')          IS NOT NULL DROP TABLE dw.DimCause;
IF OBJECT_ID('dw.DimSex')            IS NOT NULL DROP TABLE dw.DimSex;
IF OBJECT_ID('dw.DimAge')            IS NOT NULL DROP TABLE dw.DimAge;
IF OBJECT_ID('dw.DimDisease')        IS NOT NULL DROP TABLE dw.DimDisease;
IF OBJECT_ID('dw.DimVaccineAntigen') IS NOT NULL DROP TABLE dw.DimVaccineAntigen;
IF OBJECT_ID('dw.DimModel')          IS NOT NULL DROP TABLE dw.DimModel;
IF OBJECT_ID('dw.DimFeature')        IS NOT NULL DROP TABLE dw.DimFeature;
IF OBJECT_ID('dw.DimEvalSet')        IS NOT NULL DROP TABLE dw.DimEvalSet;
GO
/* ============================== DIMENSIONS ============================== */
CREATE TABLE dw.DimDate (
    DateKey         INT          NOT NULL PRIMARY KEY,      -- AAAAMMJJ ; -1 = N/A
    FullDate        DATE         NULL,
    Jour            TINYINT      NULL,
    Mois            TINYINT      NULL,
    NomMois         NVARCHAR(20) NULL,
    Trimestre       TINYINT      NULL,
    Annee           SMALLINT     NULL,
    SemaineISO      TINYINT      NULL,
    AnneeISO        SMALLINT     NULL,
    AnneeSemaine    NVARCHAR(10) NULL,                      -- ex. 2021-S07
    DebutSemaine    DATE         NULL,                      -- lundi ISO
    EstDebutSemaine BIT          NOT NULL DEFAULT 0,
    EstDebutAnnee   BIT          NOT NULL DEFAULT 0,
    SaisonHN        NVARCHAR(20) NULL,                      -- saison hémisphère nord
    PhasePandemique NVARCHAR(40) NULL
);
CREATE TABLE dw.DimCountry (
    CountryKey    INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    ISO3          CHAR(3)       NOT NULL UNIQUE,
    ISO2          CHAR(2)       NULL,
    CountryName   NVARCHAR(200) NOT NULL,
    WHORegionCode NVARCHAR(20)  NULL,
    WHORegionName NVARCHAR(200) NULL,
    WBRegion      NVARCHAR(200) NULL,
    IncomeGroup   NVARCHAR(100) NULL,
    IsAggregate   BIT NOT NULL DEFAULT 0
);
CREATE TABLE dw.DimSource (
    SourceKey     INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    SourceCode    NVARCHAR(50)   NOT NULL UNIQUE,
    Organization  NVARCHAR(200)  NULL,
    DatasetName   NVARCHAR(400)  NULL,
    URL           NVARCHAR(1000) NULL,
    DataVersion   NVARCHAR(100)  NULL,
    RetrievalDate DATE           NULL
);
CREATE TABLE dw.DimIndicator (                              -- indicateur OU métrique
    IndicatorKey        INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    IndicatorCode       NVARCHAR(100) NOT NULL UNIQUE,      -- code logique stable (utilisé en DAX)
    SourceIndicatorCode NVARCHAR(200) NULL,
    IndicatorName       NVARCHAR(400) NOT NULL,
    Unit                NVARCHAR(100) NULL,
    Category            NVARCHAR(100) NULL,
    Domain              NVARCHAR(10)  NOT NULL,             -- SA, EP, VA, SS, ML
    Periodicity         NVARCHAR(50)  NULL,
    FavorableDirection  NVARCHAR(20)  NULL,
    AggregationRule     NVARCHAR(50)  NULL,
    SourceCode          NVARCHAR(50)  NULL
);
CREATE TABLE dw.DimCause (
    CauseKey   INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    CauseCode  NVARCHAR(100) NOT NULL UNIQUE,
    CauseName  NVARCHAR(400) NOT NULL,
    CauseGroup NVARCHAR(200) NULL,
    ICDCode    NVARCHAR(100) NULL
);
CREATE TABLE dw.DimSex (
    SexKey   INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    SexCode  NVARCHAR(10) NOT NULL UNIQUE,
    SexLabel NVARCHAR(50) NOT NULL
);
CREATE TABLE dw.DimAge (
    AgeKey   INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    AgeCode  NVARCHAR(50)  NOT NULL UNIQUE,
    AgeGroup NVARCHAR(100) NOT NULL,
    AgeMin   INT NULL,
    AgeMax   INT NULL
);
CREATE TABLE dw.DimDisease (
    DiseaseKey    INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    DiseaseCode   NVARCHAR(50)  NOT NULL UNIQUE,
    DiseaseName   NVARCHAR(200) NOT NULL,
    DiseaseFamily NVARCHAR(100) NULL,
    Pathogen      NVARCHAR(200) NULL
);
CREATE TABLE dw.DimVaccineAntigen (
    AntigenKey  INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    AntigenCode NVARCHAR(50)  NOT NULL UNIQUE,
    AntigenName NVARCHAR(200) NOT NULL,
    VaccineName NVARCHAR(200) NULL,
    DoseNumber  TINYINT NULL,
    TargetPct   DECIMAL(5,2) NULL
);
CREATE TABLE dw.DimModel (
    ModelKey         INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    ModelCode        NVARCHAR(50)  NOT NULL UNIQUE,
    ModelName        NVARCHAR(200) NOT NULL,
    ModelVersion     NVARCHAR(50)  NULL,
    Algorithm        NVARCHAR(200) NULL,
    FeatureSet       NVARCHAR(50)  NULL,
    TrainingPeriod   NVARCHAR(100) NULL,
    ValidationScheme NVARCHAR(400) NULL
);
CREATE TABLE dw.DimFeature (
    FeatureKey    INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    FeatureCode   NVARCHAR(100)  NOT NULL UNIQUE,
    FeatureName   NVARCHAR(400)  NOT NULL,
    FeatureFamily NVARCHAR(100)  NULL,
    Unit          NVARCHAR(100)  NULL,
    Definition    NVARCHAR(1000) NULL,
    FeatureSet    NVARCHAR(50)   NULL
);
CREATE TABLE dw.DimEvalSet (
    EvalSetKey   INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    EvalSetCode  NVARCHAR(50)  NOT NULL UNIQUE,
    EvalSetName  NVARCHAR(200) NOT NULL,
    SplitType    NVARCHAR(100) NULL,
    PeriodLabel  NVARCHAR(100) NULL
);
GO
/* ================================ FAITS ================================= */
/* A — Santé annuelle & mortalité : pays × année × indicateur × cause × sexe × âge */
CREATE TABLE dw.FactSanteAnnuelle (
    FactKey       BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    CountryKey    INT NOT NULL REFERENCES dw.DimCountry(CountryKey),
    DateKey       INT NOT NULL REFERENCES dw.DimDate(DateKey),
    IndicatorKey  INT NOT NULL REFERENCES dw.DimIndicator(IndicatorKey),
    CauseKey      INT NOT NULL REFERENCES dw.DimCause(CauseKey),
    SexKey        INT NOT NULL REFERENCES dw.DimSex(SexKey),
    AgeKey        INT NOT NULL REFERENCES dw.DimAge(AgeKey),
    SourceKey     INT NOT NULL REFERENCES dw.DimSource(SourceKey),
    Valeur        DECIMAL(28,6) NOT NULL,
    BorneInf      DECIMAL(28,6) NULL,
    BorneSup      DECIMAL(28,6) NULL,
    PopulationRef DECIMAL(28,2) NULL,         -- dénominateur pour moyennes pondérées
    LoadDate      DATETIME2(0) NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_FactSanteAnnuelle_Grain UNIQUE (CountryKey, DateKey, IndicatorKey, CauseKey, SexKey, AgeKey)
);
/* B — Épidémies : pays × période (semaine ISO, ou année pour la rougeole) × maladie × métrique */
CREATE TABLE dw.FactEpidemie (
    FactKey       BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    CountryKey    INT NOT NULL REFERENCES dw.DimCountry(CountryKey),
    DateKey       INT NOT NULL REFERENCES dw.DimDate(DateKey),
    DiseaseKey    INT NOT NULL REFERENCES dw.DimDisease(DiseaseKey),
    IndicatorKey  INT NOT NULL REFERENCES dw.DimIndicator(IndicatorKey),
    SourceKey     INT NOT NULL REFERENCES dw.DimSource(SourceKey),
    Valeur        DECIMAL(28,4) NOT NULL,
    PopulationRef DECIMAL(28,2) NULL,
    LoadDate      DATETIME2(0) NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_FactEpidemie_Grain UNIQUE (CountryKey, DateKey, DiseaseKey, IndicatorKey)
);
/* C — Vaccination : pays × date (année ou semaine COVID) × antigène × métrique */
CREATE TABLE dw.FactVaccination (
    FactKey       BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    CountryKey    INT NOT NULL REFERENCES dw.DimCountry(CountryKey),
    DateKey       INT NOT NULL REFERENCES dw.DimDate(DateKey),
    AntigenKey    INT NOT NULL REFERENCES dw.DimVaccineAntigen(AntigenKey),
    IndicatorKey  INT NOT NULL REFERENCES dw.DimIndicator(IndicatorKey),
    SourceKey     INT NOT NULL REFERENCES dw.DimSource(SourceKey),
    Valeur        DECIMAL(28,4) NOT NULL,
    PopulationRef DECIMAL(28,2) NULL,         -- population totale
    PopCibleRef   DECIMAL(28,2) NULL,         -- nourrissons survivants (routine) ou population (COVID)
    LoadDate      DATETIME2(0) NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_FactVaccination_Grain UNIQUE (CountryKey, DateKey, AntigenKey, IndicatorKey)
);
/* D — Systèmes de santé : pays × année × indicateur */
CREATE TABLE dw.FactSystemeSante (
    FactKey       BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    CountryKey    INT NOT NULL REFERENCES dw.DimCountry(CountryKey),
    DateKey       INT NOT NULL REFERENCES dw.DimDate(DateKey),
    IndicatorKey  INT NOT NULL REFERENCES dw.DimIndicator(IndicatorKey),
    SourceKey     INT NOT NULL REFERENCES dw.DimSource(SourceKey),
    Valeur        DECIMAL(28,6) NOT NULL,
    BorneInf      DECIMAL(28,6) NULL,
    BorneSup      DECIMAL(28,6) NULL,
    PopulationRef DECIMAL(28,2) NULL,
    LoadDate      DATETIME2(0) NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_FactSystemeSante_Grain UNIQUE (CountryKey, DateKey, IndicatorKey)
);
/* E — Data Science : pays × année × modèle × variable × jeu d'évaluation × métrique
   (membres -1 quand la dimension est sans objet : ex. MAE n'a ni pays ni année) */
CREATE TABLE dw.FactML (
    FactKey      BIGINT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    CountryKey   INT NOT NULL REFERENCES dw.DimCountry(CountryKey),
    DateKey      INT NOT NULL REFERENCES dw.DimDate(DateKey),
    ModelKey     INT NOT NULL REFERENCES dw.DimModel(ModelKey),
    FeatureKey   INT NOT NULL REFERENCES dw.DimFeature(FeatureKey),
    EvalSetKey   INT NOT NULL REFERENCES dw.DimEvalSet(EvalSetKey),
    IndicatorKey INT NOT NULL REFERENCES dw.DimIndicator(IndicatorKey),
    SourceKey    INT NOT NULL REFERENCES dw.DimSource(SourceKey),
    Valeur       DECIMAL(28,6) NOT NULL,
    BorneInf     DECIMAL(28,6) NULL,
    BorneSup     DECIMAL(28,6) NULL,
    LoadDate     DATETIME2(0) NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_FactML_Grain UNIQUE (CountryKey, DateKey, ModelKey, FeatureKey, EvalSetKey, IndicatorKey)
);
GO
