/* =====================================================================
   GHI — 02 : zone de staging (STG_RAW -> STG_CLEAN) et tables techniques ETL
   STG_RAW : colonnes NVARCHAR, ordre identique aux CSV produits par
             02_python/extract_sources.py (aucun typage => aucun rejet au chargement)
   ===================================================================== */
USE GHI_DW;
GO
/* ------------------------- Tables techniques ETL ------------------------- */
IF OBJECT_ID('etl.LoadLog') IS NULL
CREATE TABLE etl.LoadLog (
    LogId        INT IDENTITY(1,1) PRIMARY KEY,
    RunDate      DATETIME2(0) NOT NULL DEFAULT SYSDATETIME(),
    Step         NVARCHAR(50)  NOT NULL,
    ObjectName   NVARCHAR(256) NOT NULL,
    RowsAffected INT NULL,
    Status       NVARCHAR(20) NOT NULL,
    Message      NVARCHAR(4000) NULL,
    StartTime    DATETIME2(0) NULL,
    EndTime      DATETIME2(0) NULL
);
IF OBJECT_ID('etl.DQReport') IS NULL
CREATE TABLE etl.DQReport (
    DQId       INT IDENTITY(1,1) PRIMARY KEY,
    RunDate    DATETIME2(0) NOT NULL DEFAULT SYSDATETIME(),
    SourceName NVARCHAR(100) NOT NULL,
    CheckName  NVARCHAR(200) NOT NULL,
    CheckValue DECIMAL(28,4) NULL,
    Severity   NVARCHAR(20) NOT NULL DEFAULT N'INFO'   -- INFO / AVERT / BLOQUANT
);
GO

/* ------------------------------- STG_RAW -------------------------------- */
IF OBJECT_ID('stg_raw.indicator_catalog') IS NOT NULL DROP TABLE stg_raw.indicator_catalog;
CREATE TABLE stg_raw.indicator_catalog (
    LogicalCode NVARCHAR(100), Source NVARCHAR(50), SourceCode NVARCHAR(200), SearchKeyword NVARCHAR(400),
    NameFR NVARCHAR(400), Unit NVARCHAR(100), Category NVARCHAR(100), Domain NVARCHAR(10),
    TargetMetric NVARCHAR(100), Periodicity NVARCHAR(50), FavorableDirection NVARCHAR(20),
    AggregationRule NVARCHAR(50), AntigenCode NVARCHAR(50), DiseaseCode NVARCHAR(50));

IF OBJECT_ID('stg_raw.sources_manifest') IS NOT NULL DROP TABLE stg_raw.sources_manifest;
CREATE TABLE stg_raw.sources_manifest (
    SourceCode NVARCHAR(50), Organization NVARCHAR(200), DatasetName NVARCHAR(400), URL NVARCHAR(1000),
    DataVersion NVARCHAR(100), RetrievalDate NVARCHAR(50), RowCnt NVARCHAR(50), Status NVARCHAR(400));

IF OBJECT_ID('stg_raw.gho_countries') IS NOT NULL DROP TABLE stg_raw.gho_countries;
CREATE TABLE stg_raw.gho_countries (Code NVARCHAR(20), Title NVARCHAR(400), ParentCode NVARCHAR(50), ParentTitle NVARCHAR(400));

IF OBJECT_ID('stg_raw.wb_countries') IS NOT NULL DROP TABLE stg_raw.wb_countries;
CREATE TABLE stg_raw.wb_countries (ISO3 NVARCHAR(20), ISO2 NVARCHAR(20), Name NVARCHAR(400), Region NVARCHAR(200), IncomeLevel NVARCHAR(200));

IF OBJECT_ID('stg_raw.gho_values') IS NOT NULL DROP TABLE stg_raw.gho_values;
CREATE TABLE stg_raw.gho_values (
    LogicalCode NVARCHAR(100), SourceCode NVARCHAR(200), SpatialDimType NVARCHAR(50), ISO3 NVARCHAR(20),
    Yr NVARCHAR(20), Dim1 NVARCHAR(200), Dim2 NVARCHAR(200), Dim3 NVARCHAR(200),
    Value NVARCHAR(100), Low NVARCHAR(100), High NVARCHAR(100));

IF OBJECT_ID('stg_raw.wb_values') IS NOT NULL DROP TABLE stg_raw.wb_values;
CREATE TABLE stg_raw.wb_values (LogicalCode NVARCHAR(100), SourceCode NVARCHAR(200), ISO3 NVARCHAR(20), Yr NVARCHAR(20), Value NVARCHAR(100));

IF OBJECT_ID('stg_raw.who_covid') IS NOT NULL DROP TABLE stg_raw.who_covid;
CREATE TABLE stg_raw.who_covid (
    DateReported NVARCHAR(30), ISO2 NVARCHAR(20), CountryName NVARCHAR(400), WHORegion NVARCHAR(50),
    NewCases NVARCHAR(50), CumCases NVARCHAR(50), NewDeaths NVARCHAR(50), CumDeaths NVARCHAR(50));

IF OBJECT_ID('stg_raw.owid_vacc') IS NOT NULL DROP TABLE stg_raw.owid_vacc;
CREATE TABLE stg_raw.owid_vacc (
    ISO3 NVARCHAR(20), DateValue NVARCHAR(30), TotalVaccinations NVARCHAR(50), PeopleVaccinated NVARCHAR(50),
    PeopleFullyVaccinated NVARCHAR(50), NewVaccinations NVARCHAR(50));

IF OBJECT_ID('stg_raw.flunet') IS NOT NULL DROP TABLE stg_raw.flunet;
CREATE TABLE stg_raw.flunet (
    ISO3 NVARCHAR(20), IsoYear NVARCHAR(20), IsoWeek NVARCHAR(20), WeekStartDate NVARCHAR(30), OriginSource NVARCHAR(100),
    SpecProcessed NVARCHAR(50), SpecReceived NVARCHAR(50), InfA NVARCHAR(50), InfB NVARCHAR(50), InfAll NVARCHAR(50));

IF OBJECT_ID('stg_raw.ghe_deaths') IS NOT NULL DROP TABLE stg_raw.ghe_deaths;
CREATE TABLE stg_raw.ghe_deaths (
    ISO3 NVARCHAR(20), Yr NVARCHAR(20), CauseCode NVARCHAR(100), CauseName NVARCHAR(400), CauseGroup NVARCHAR(200),
    Sex NVARCHAR(50), AgeGroup NVARCHAR(50), Deaths NVARCHAR(50), RateStd NVARCHAR(50));

IF OBJECT_ID('stg_raw.ml_models') IS NOT NULL DROP TABLE stg_raw.ml_models;
CREATE TABLE stg_raw.ml_models (
    ModelCode NVARCHAR(50), ModelName NVARCHAR(200), ModelVersion NVARCHAR(50), Algorithm NVARCHAR(200),
    FeatureSet NVARCHAR(50), TrainingPeriod NVARCHAR(100), ValidationScheme NVARCHAR(400));

IF OBJECT_ID('stg_raw.ml_features') IS NOT NULL DROP TABLE stg_raw.ml_features;
CREATE TABLE stg_raw.ml_features (
    FeatureCode NVARCHAR(100), FeatureName NVARCHAR(400), FeatureFamily NVARCHAR(100), Unit NVARCHAR(100),
    Definition NVARCHAR(1000), FeatureSet NVARCHAR(50));

IF OBJECT_ID('stg_raw.ml_results') IS NOT NULL DROP TABLE stg_raw.ml_results;
CREATE TABLE stg_raw.ml_results (
    ISO3 NVARCHAR(20), Yr NVARCHAR(20), ModelCode NVARCHAR(50), FeatureCode NVARCHAR(100), EvalSetCode NVARCHAR(50),
    MetricCode NVARCHAR(100), Value NVARCHAR(100), Lower NVARCHAR(100), Upper NVARCHAR(100));
GO

/* ------------------------------ STG_CLEAN ------------------------------- */
IF OBJECT_ID('stg_clean.country') IS NOT NULL DROP TABLE stg_clean.country;
CREATE TABLE stg_clean.country (
    ISO3 CHAR(3) NOT NULL PRIMARY KEY, ISO2 CHAR(2) NULL, CountryName NVARCHAR(200) NOT NULL,
    WHORegionCode NVARCHAR(20) NULL, WHORegionName NVARCHAR(200) NULL, WBRegion NVARCHAR(200) NULL,
    IncomeGroup NVARCHAR(100) NULL, IsAggregate BIT NOT NULL DEFAULT 0);

IF OBJECT_ID('stg_clean.indicator_catalog') IS NOT NULL DROP TABLE stg_clean.indicator_catalog;
CREATE TABLE stg_clean.indicator_catalog (
    LogicalCode NVARCHAR(100) NOT NULL PRIMARY KEY, Source NVARCHAR(50) NOT NULL, SourceCode NVARCHAR(200) NULL,
    NameFR NVARCHAR(400) NOT NULL, Unit NVARCHAR(100) NULL, Category NVARCHAR(100) NULL, Domain NVARCHAR(10) NOT NULL,
    TargetMetric NVARCHAR(100) NOT NULL, Periodicity NVARCHAR(50) NULL, FavorableDirection NVARCHAR(20) NULL,
    AggregationRule NVARCHAR(50) NULL, AntigenCode NVARCHAR(50) NULL, DiseaseCode NVARCHAR(50) NULL);

IF OBJECT_ID('stg_clean.indicator_value') IS NOT NULL DROP TABLE stg_clean.indicator_value;
CREATE TABLE stg_clean.indicator_value (
    LogicalCode NVARCHAR(100) NOT NULL, ISO3 CHAR(3) NOT NULL, Yr SMALLINT NOT NULL,
    SexCode NVARCHAR(10) NOT NULL, AgeCode NVARCHAR(50) NOT NULL,
    Value DECIMAL(28,6) NOT NULL, Low DECIMAL(28,6) NULL, High DECIMAL(28,6) NULL,
    SourceSystem NVARCHAR(20) NOT NULL,
    CONSTRAINT PK_stg_clean_indicator_value PRIMARY KEY (LogicalCode, ISO3, Yr, SexCode, AgeCode));

IF OBJECT_ID('stg_clean.pop_ref') IS NOT NULL DROP TABLE stg_clean.pop_ref;
CREATE TABLE stg_clean.pop_ref (
    ISO3 CHAR(3) NOT NULL, Yr SMALLINT NOT NULL, Population DECIMAL(28,2) NULL, SurvivingInfants DECIMAL(28,2) NULL,
    IsImputed BIT NOT NULL DEFAULT 0,
    CONSTRAINT PK_stg_clean_pop_ref PRIMARY KEY (ISO3, Yr));

IF OBJECT_ID('stg_clean.covid_weekly') IS NOT NULL DROP TABLE stg_clean.covid_weekly;
CREATE TABLE stg_clean.covid_weekly (
    ISO3 CHAR(3) NOT NULL, WeekStart DATE NOT NULL, NewCases DECIMAL(28,2) NULL, NewDeaths DECIMAL(28,2) NULL,
    CONSTRAINT PK_stg_clean_covid_weekly PRIMARY KEY (ISO3, WeekStart));

IF OBJECT_ID('stg_clean.flu_weekly') IS NOT NULL DROP TABLE stg_clean.flu_weekly;
CREATE TABLE stg_clean.flu_weekly (
    ISO3 CHAR(3) NOT NULL, WeekStart DATE NOT NULL, SpecProcessed DECIMAL(28,2) NULL, PosA DECIMAL(28,2) NULL,
    PosB DECIMAL(28,2) NULL, PosAll DECIMAL(28,2) NULL,
    CONSTRAINT PK_stg_clean_flu_weekly PRIMARY KEY (ISO3, WeekStart));

IF OBJECT_ID('stg_clean.covid_vacc_weekly') IS NOT NULL DROP TABLE stg_clean.covid_vacc_weekly;
CREATE TABLE stg_clean.covid_vacc_weekly (
    ISO3 CHAR(3) NOT NULL, WeekStart DATE NOT NULL, DosesCumul DECIMAL(28,2) NULL, PeopleVacc DECIMAL(28,2) NULL,
    PeopleFully DECIMAL(28,2) NULL, DosesNew DECIMAL(28,2) NULL,
    CONSTRAINT PK_stg_clean_covid_vacc PRIMARY KEY (ISO3, WeekStart));

IF OBJECT_ID('stg_clean.mortality') IS NOT NULL DROP TABLE stg_clean.mortality;
CREATE TABLE stg_clean.mortality (
    ISO3 CHAR(3) NOT NULL, Yr SMALLINT NOT NULL, CauseCode NVARCHAR(100) NOT NULL, CauseName NVARCHAR(400) NULL,
    CauseGroup NVARCHAR(200) NULL, SexCode NVARCHAR(10) NOT NULL, AgeCode NVARCHAR(50) NOT NULL,
    AgeMin INT NULL, AgeMax INT NULL, Deaths DECIMAL(28,4) NULL, RateStd DECIMAL(28,4) NULL,
    CONSTRAINT PK_stg_clean_mortality PRIMARY KEY (ISO3, Yr, CauseCode, SexCode, AgeCode));
GO
