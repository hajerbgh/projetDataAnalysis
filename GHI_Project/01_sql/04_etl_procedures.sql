/* =====================================================================
   GHI — 04 : fonctions et procédures ETL appelées par les packages SSIS
   P02 -> etl.usp_BulkLoad                  (STG_RAW)
   P03 -> etl.usp_Clean_*  + etl.usp_DQ_Report (STG_CLEAN)
   P04 -> etl.usp_Load_Dimensions, etl.usp_Load_Fact*, etl.usp_Check_Reconciliation (DW)
   P05 -> etl.usp_Load_FactML
   ===================================================================== */
USE GHI_DW;
GO
/* ------------------------------ Fonctions ------------------------------ */
CREATE OR ALTER FUNCTION etl.fn_Num (@s NVARCHAR(100))
RETURNS DECIMAL(28,6)
AS
BEGIN
    -- texte -> nombre ; gère '', espaces, notation scientifique, 'NaN' -> NULL
    RETURN TRY_CONVERT(DECIMAL(28,6), TRY_CONVERT(FLOAT, NULLIF(LTRIM(RTRIM(@s)), N'')));
END
GO
CREATE OR ALTER FUNCTION etl.fn_WeekStart (@d DATE)
RETURNS DATE
AS
BEGIN
    -- lundi de la semaine ISO (1900-01-01 était un lundi)
    RETURN CASE WHEN @d IS NULL THEN NULL
                ELSE DATEADD(DAY, -(DATEDIFF(DAY, '19000101', @d) % 7), @d) END;
END
GO
CREATE OR ALTER FUNCTION etl.fn_IsoWeekMonday (@IsoYear INT, @IsoWeek INT)
RETURNS DATE
AS
BEGIN
    IF @IsoYear IS NULL OR @IsoWeek IS NULL OR @IsoWeek NOT BETWEEN 1 AND 53 OR @IsoYear NOT BETWEEN 1900 AND 2100
        RETURN NULL;
    -- la semaine 1 contient le 4 janvier
    RETURN DATEADD(WEEK, @IsoWeek - 1, etl.fn_WeekStart(DATEFROMPARTS(@IsoYear, 1, 4)));
END
GO
CREATE OR ALTER FUNCTION etl.fn_DateKey (@d DATE)
RETURNS INT
AS
BEGIN
    RETURN CASE WHEN @d IS NULL THEN -1 ELSE YEAR(@d) * 10000 + MONTH(@d) * 100 + DAY(@d) END;
END
GO
CREATE OR ALTER FUNCTION etl.fn_SexCode (@d NVARCHAR(200))
RETURNS NVARCHAR(10)
AS
BEGIN
    RETURN CASE WHEN @d IN (N'SEX_BTSX', N'BTSX') THEN N'BTSX'
                WHEN @d IN (N'SEX_MLE',  N'MLE')  THEN N'MLE'
                WHEN @d IN (N'SEX_FMLE', N'FMLE') THEN N'FMLE' END;
END
GO
/* ------------------------------ Journal ------------------------------- */
CREATE OR ALTER PROCEDURE etl.usp_Log
    @Step NVARCHAR(50), @ObjectName NVARCHAR(256), @Rows INT, @Status NVARCHAR(20),
    @Message NVARCHAR(4000) = NULL, @StartTime DATETIME2(0) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    INSERT etl.LoadLog (Step, ObjectName, RowsAffected, Status, Message, StartTime, EndTime)
    VALUES (@Step, @ObjectName, @Rows, @Status, @Message, @StartTime, SYSDATETIME());
END
GO
CREATE OR ALTER PROCEDURE etl.usp_DQ
    @SourceName NVARCHAR(100), @CheckName NVARCHAR(200), @Value DECIMAL(28,4), @Severity NVARCHAR(20) = N'INFO'
AS
BEGIN
    SET NOCOUNT ON;
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (@SourceName, @CheckName, @Value, @Severity);
END
GO
/* =====================================================================
   P02 — Chargement d'un CSV dans STG_RAW (TRUNCATE + BULK INSERT)
   ===================================================================== */
CREATE OR ALTER PROCEDURE etl.usp_BulkLoad
    @FilePath  NVARCHAR(400),
    @TableName NVARCHAR(256),
    @FirstRow  INT = 2
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t0 DATETIME2(0) = SYSDATETIME(), @n INT, @sql NVARCHAR(MAX), @msg NVARCHAR(4000);

    IF @TableName NOT LIKE N'stg[_]raw.%' OR OBJECT_ID(@TableName, 'U') IS NULL
    BEGIN
        SET @msg = N'Table de staging inconnue : ' + ISNULL(@TableName, N'NULL');
        RAISERROR(@msg, 16, 1);
        RETURN;
    END

    SET @sql = N'TRUNCATE TABLE ' + @TableName + N'; '
             + N'BULK INSERT ' + @TableName + N' FROM ''' + REPLACE(@FilePath, N'''', N'''''') + N''' '
             + N'WITH (FORMAT = ''CSV'', FIRSTROW = ' + CAST(@FirstRow AS NVARCHAR(10))
             + N', FIELDTERMINATOR = '','', ROWTERMINATOR = ''0x0a'', FIELDQUOTE = ''"'', '
             + N'CODEPAGE = ''65001'', KEEPNULLS, TABLOCK);';
    BEGIN TRY
        EXEC sys.sp_executesql @sql;
        SET @sql = N'SELECT @n = COUNT(*) FROM ' + @TableName + N';';
        EXEC sys.sp_executesql @sql, N'@n INT OUTPUT', @n = @n OUTPUT;
        EXEC etl.usp_Log N'P02_BULK', @TableName, @n, N'OK', @FilePath, @t0;
        INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (@TableName, N'Lignes chargées (brut)', @n, N'INFO');
    END TRY
    BEGIN CATCH
        SET @msg = LEFT(ERROR_MESSAGE() + N' | fichier : ' + @FilePath, 4000);
        EXEC etl.usp_Log N'P02_BULK', @TableName, NULL, N'ERREUR', @msg, @t0;
        THROW;
    END CATCH
END
GO
/* =====================================================================
   P03 — Nettoyage / harmonisation (STG_RAW -> STG_CLEAN)
   ===================================================================== */
CREATE OR ALTER PROCEDURE etl.usp_Clean_Catalog
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t0 DATETIME2(0) = SYSDATETIME(), @n INT;
    TRUNCATE TABLE stg_clean.indicator_catalog;

    INSERT stg_clean.indicator_catalog
        (LogicalCode, Source, SourceCode, NameFR, Unit, Category, Domain, TargetMetric, Periodicity,
         FavorableDirection, AggregationRule, AntigenCode, DiseaseCode)
    SELECT LogicalCode, Source, SourceCode, NameFR, Unit, Category, Domain,
           COALESCE(TargetMetric, LogicalCode), Periodicity, FavorableDirection, AggregationRule, AntigenCode, DiseaseCode
    FROM (
        SELECT LogicalCode        = UPPER(LTRIM(RTRIM(LogicalCode))),
               Source             = UPPER(LTRIM(RTRIM(Source))),
               SourceCode         = NULLIF(LTRIM(RTRIM(SourceCode)), N''),
               NameFR             = COALESCE(NULLIF(LTRIM(RTRIM(NameFR)), N''), LTRIM(RTRIM(LogicalCode))),
               Unit               = NULLIF(LTRIM(RTRIM(Unit)), N''),
               Category           = NULLIF(LTRIM(RTRIM(Category)), N''),
               Domain             = UPPER(LTRIM(RTRIM(Domain))),
               TargetMetric       = UPPER(NULLIF(LTRIM(RTRIM(TargetMetric)), N'')),
               Periodicity        = NULLIF(LTRIM(RTRIM(Periodicity)), N''),
               FavorableDirection = NULLIF(LTRIM(RTRIM(FavorableDirection)), N''),
               AggregationRule    = NULLIF(LTRIM(RTRIM(AggregationRule)), N''),
               AntigenCode        = UPPER(NULLIF(LTRIM(RTRIM(AntigenCode)), N'')),
               DiseaseCode        = UPPER(NULLIF(LTRIM(RTRIM(DiseaseCode)), N'')),
               rn = ROW_NUMBER() OVER (PARTITION BY UPPER(LTRIM(RTRIM(LogicalCode))) ORDER BY (SELECT NULL))
        FROM stg_raw.indicator_catalog
        WHERE NULLIF(LTRIM(RTRIM(LogicalCode)), N'') IS NOT NULL
    ) x
    WHERE rn = 1 AND Domain IN (N'SA', N'EP', N'VA', N'SS', N'ML');
    SET @n = @@ROWCOUNT;
    EXEC etl.usp_Log N'P03_CLEAN', N'stg_clean.indicator_catalog', @n, N'OK', NULL, @t0;
    IF @n = 0
    BEGIN
        INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'catalogue', N'Catalogue des indicateurs vide', 0, N'BLOQUANT');
        RAISERROR(N'Catalogue des indicateurs vide : vérifier indicator_catalog.csv', 16, 1);
    END
END
GO
CREATE OR ALTER PROCEDURE etl.usp_Clean_Country
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t0 DATETIME2(0) = SYSDATETIME(), @n INT;
    TRUNCATE TABLE stg_clean.country;

    WITH wb AS (
        SELECT ISO3 = UPPER(LTRIM(RTRIM(ISO3))), ISO2 = UPPER(NULLIF(LTRIM(RTRIM(ISO2)), N'')),
               Name = LTRIM(RTRIM(Name)), Region = NULLIF(LTRIM(RTRIM(Region)), N''),
               IncomeLevel = NULLIF(LTRIM(RTRIM(IncomeLevel)), N''),
               rn = ROW_NUMBER() OVER (PARTITION BY UPPER(LTRIM(RTRIM(ISO3))) ORDER BY (SELECT NULL))
        FROM stg_raw.wb_countries
        WHERE LEN(LTRIM(RTRIM(ISO3))) = 3
    ),
    gho AS (
        SELECT ISO3 = UPPER(LTRIM(RTRIM(Code))), Name = LTRIM(RTRIM(Title)),
               RegCode = NULLIF(LTRIM(RTRIM(ParentCode)), N''), RegName = NULLIF(LTRIM(RTRIM(ParentTitle)), N''),
               rn = ROW_NUMBER() OVER (PARTITION BY UPPER(LTRIM(RTRIM(Code))) ORDER BY (SELECT NULL))
        FROM stg_raw.gho_countries
        WHERE LEN(LTRIM(RTRIM(Code))) = 3
    )
    INSERT stg_clean.country (ISO3, ISO2, CountryName, WHORegionCode, WHORegionName, WBRegion, IncomeGroup, IsAggregate)
    SELECT COALESCE(w.ISO3, g.ISO3),
           CASE WHEN LEN(w.ISO2) = 2 THEN w.ISO2 END,
           COALESCE(NULLIF(w.Name, N''), g.Name),          -- libellé Banque mondiale (homogène)
           g.RegCode, g.RegName, w.Region, w.IncomeLevel, 0
    FROM (SELECT * FROM wb WHERE rn = 1) w
    FULL OUTER JOIN (SELECT * FROM gho WHERE rn = 1) g ON g.ISO3 = w.ISO3
    WHERE COALESCE(w.Region, N'') <> N'Aggregates'         -- exclure les agrégats régionaux BM
      AND COALESCE(w.Name, g.Name) IS NOT NULL;
    SET @n = @@ROWCOUNT;
    EXEC etl.usp_Log N'P03_CLEAN', N'stg_clean.country', @n, N'OK', NULL, @t0;
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'pays', N'Pays dans le référentiel', @n, N'INFO');
    IF @n < 150
    BEGIN
        INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'pays', N'Référentiel pays incomplet (< 150 pays)', @n, N'BLOQUANT');
        RAISERROR(N'Référentiel pays incomplet : vérifier wb_countries.csv et gho_countries.csv', 16, 1);
    END
END
GO
CREATE OR ALTER PROCEDURE etl.usp_Clean_Indicators
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t0 DATETIME2(0) = SYSDATETIME(), @n INT, @x INT;
    TRUNCATE TABLE stg_clean.indicator_value;

    /* 1) GHO : extraction sexe / âge / autres dimensions */
    IF OBJECT_ID('tempdb..#g') IS NOT NULL DROP TABLE #g;
    SELECT LogicalCode = UPPER(LTRIM(RTRIM(r.LogicalCode))),
           ISO3        = UPPER(LTRIM(RTRIM(r.ISO3))),
           Yr          = TRY_CONVERT(INT, LEFT(LTRIM(RTRIM(r.Yr)), 4)),
           SexCode     = COALESCE(etl.fn_SexCode(n.d1), etl.fn_SexCode(n.d2), etl.fn_SexCode(n.d3), N'BTSX'),
           AgeCode     = CAST(COALESCE(CASE WHEN n.d1 LIKE N'AGEGROUP%' THEN REPLACE(n.d1, N'AGEGROUP_', N'') END,
                                       CASE WHEN n.d2 LIKE N'AGEGROUP%' THEN REPLACE(n.d2, N'AGEGROUP_', N'') END,
                                       CASE WHEN n.d3 LIKE N'AGEGROUP%' THEN REPLACE(n.d3, N'AGEGROUP_', N'') END,
                                       N'ALL') AS NVARCHAR(50)),
           OtherDim    = NULLIF(CONCAT_WS(N'|',
                              CASE WHEN etl.fn_SexCode(n.d1) IS NULL AND n.d1 NOT LIKE N'AGEGROUP%' THEN n.d1 END,
                              CASE WHEN etl.fn_SexCode(n.d2) IS NULL AND n.d2 NOT LIKE N'AGEGROUP%' THEN n.d2 END,
                              CASE WHEN etl.fn_SexCode(n.d3) IS NULL AND n.d3 NOT LIKE N'AGEGROUP%' THEN n.d3 END), N''),
           Value       = etl.fn_Num(r.Value),
           Low         = etl.fn_Num(r.Low),
           High        = etl.fn_Num(r.High)
    INTO #g
    FROM stg_raw.gho_values r
    CROSS APPLY (SELECT d1 = NULLIF(LTRIM(RTRIM(r.Dim1)), N''),
                        d2 = NULLIF(LTRIM(RTRIM(r.Dim2)), N''),
                        d3 = NULLIF(LTRIM(RTRIM(r.Dim3)), N'')) n
    WHERE COALESCE(UPPER(LTRIM(RTRIM(r.SpatialDimType))), N'COUNTRY') = N'COUNTRY';

    /* indicateur publié pour une seule tranche d'âge => considéré "tous âges" */
    UPDATE g SET AgeCode = N'ALL'
    FROM #g g
    JOIN (SELECT LogicalCode FROM #g GROUP BY LogicalCode HAVING COUNT(DISTINCT AgeCode) = 1) a
      ON a.LogicalCode = g.LogicalCode;

    /* autres ventilations (milieu, type de prestataire...) : garder le total */
    DELETE g
    FROM #g g
    JOIN (SELECT LogicalCode FROM #g WHERE OtherDim IS NOT NULL
          GROUP BY LogicalCode HAVING COUNT(DISTINCT OtherDim) > 1) o
      ON o.LogicalCode = g.LogicalCode
    WHERE g.OtherDim NOT LIKE N'%TOT%';
    SET @x = @@ROWCOUNT;
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'GHO', N'Lignes écartées : ventilation non totale', @x, N'INFO');

    SELECT @x = COUNT(*) FROM #g WHERE Value IS NULL;
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'GHO', N'Valeurs manquantes ou non numériques', @x, N'INFO');
    SELECT @x = COUNT(*) FROM #g g WHERE NOT EXISTS (SELECT 1 FROM stg_clean.country c WHERE c.ISO3 = g.ISO3);
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'GHO', N'Lignes rejetées : ISO3 hors référentiel', @x, N'INFO');

    INSERT stg_clean.indicator_value (LogicalCode, ISO3, Yr, SexCode, AgeCode, Value, Low, High, SourceSystem)
    SELECT LogicalCode, ISO3, Yr, SexCode, AgeCode, Value, Low, High, N'GHO'
    FROM (
        SELECT g.*, rn = ROW_NUMBER() OVER (PARTITION BY g.LogicalCode, g.ISO3, g.Yr, g.SexCode, g.AgeCode
                                            ORDER BY CASE WHEN g.OtherDim IS NULL THEN 0 ELSE 1 END, g.OtherDim)
        FROM #g g
        JOIN stg_clean.country c           ON c.ISO3 = g.ISO3
        JOIN stg_clean.indicator_catalog k ON k.LogicalCode = g.LogicalCode
        WHERE g.Yr BETWEEN 1990 AND 2030 AND g.Value IS NOT NULL
    ) x
    WHERE rn = 1;
    SET @n = @@ROWCOUNT;

    /* 2) Banque mondiale */
    INSERT stg_clean.indicator_value (LogicalCode, ISO3, Yr, SexCode, AgeCode, Value, Low, High, SourceSystem)
    SELECT LogicalCode, ISO3, Yr, N'BTSX', N'ALL', Value, NULL, NULL, N'WB'
    FROM (
        SELECT LogicalCode = UPPER(LTRIM(RTRIM(w.LogicalCode))),
               ISO3 = UPPER(LTRIM(RTRIM(w.ISO3))),
               Yr = TRY_CONVERT(INT, LEFT(LTRIM(RTRIM(w.Yr)), 4)),
               Value = etl.fn_Num(w.Value),
               rn = ROW_NUMBER() OVER (PARTITION BY UPPER(LTRIM(RTRIM(w.LogicalCode))), UPPER(LTRIM(RTRIM(w.ISO3))),
                                                    LEFT(LTRIM(RTRIM(w.Yr)), 4) ORDER BY (SELECT NULL))
        FROM stg_raw.wb_values w
    ) x
    WHERE rn = 1 AND Value IS NOT NULL AND Yr BETWEEN 1990 AND 2030
      AND EXISTS (SELECT 1 FROM stg_clean.country c WHERE c.ISO3 = x.ISO3)
      AND EXISTS (SELECT 1 FROM stg_clean.indicator_catalog k WHERE k.LogicalCode = x.LogicalCode)
      AND NOT EXISTS (SELECT 1 FROM stg_clean.indicator_value v
                      WHERE v.LogicalCode = x.LogicalCode AND v.ISO3 = x.ISO3 AND v.Yr = x.Yr
                        AND v.SexCode = N'BTSX' AND v.AgeCode = N'ALL');
    SET @n = @n + @@ROWCOUNT;

    /* 3) Règles de plausibilité : % entre 0 et 100, valeurs négatives interdites */
    DELETE v
    FROM stg_clean.indicator_value v
    JOIN stg_clean.indicator_catalog k ON k.LogicalCode = v.LogicalCode
    WHERE v.Value < 0 OR (k.Unit = N'%' AND v.Value > 100);
    SET @x = @@ROWCOUNT;
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'indicateurs', N'Valeurs hors bornes supprimées', @x, CASE WHEN @x > 0 THEN N'AVERT' ELSE N'INFO' END);

    /* 4) Population de référence (dénominateurs) + nourrissons survivants */
    TRUNCATE TABLE stg_clean.pop_ref;
    WITH y AS (SELECT TOP (41) Yr = 1989 + ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) FROM sys.all_objects),
         p AS (SELECT ISO3, Yr, Value FROM stg_clean.indicator_value WHERE LogicalCode = N'POP'),
         b AS (SELECT ISO3, Yr, Value FROM stg_clean.indicator_value WHERE LogicalCode = N'CBR'),
         m AS (SELECT ISO3, Yr, Value FROM stg_clean.indicator_value WHERE LogicalCode = N'IMR')
    INSERT stg_clean.pop_ref (ISO3, Yr, Population, SurvivingInfants, IsImputed)
    SELECT c.ISO3, y.Yr, pp.Value,
           CASE WHEN pp.Value IS NOT NULL AND bb.Value IS NOT NULL
                THEN pp.Value * bb.Value / 1000.0 * (1 - ISNULL(mm.Value, 0) / 1000.0) END,
           CASE WHEN pp.Yr = y.Yr THEN 0 ELSE 1 END
    FROM stg_clean.country c
    CROSS JOIN y
    OUTER APPLY (SELECT TOP (1) p.Value, p.Yr FROM p WHERE p.ISO3 = c.ISO3
                 ORDER BY CASE WHEN p.Yr <= y.Yr THEN 0 ELSE 1 END, ABS(p.Yr - y.Yr)) pp
    OUTER APPLY (SELECT TOP (1) b.Value FROM b WHERE b.ISO3 = c.ISO3 ORDER BY ABS(b.Yr - y.Yr)) bb
    OUTER APPLY (SELECT TOP (1) m.Value FROM m WHERE m.ISO3 = c.ISO3 ORDER BY ABS(m.Yr - y.Yr)) mm;

    EXEC etl.usp_Log N'P03_CLEAN', N'stg_clean.indicator_value', @n, N'OK', NULL, @t0;
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'indicateurs', N'Lignes indicateurs nettoyées', @n, N'INFO');
    IF @n = 0
    BEGIN
        INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'indicateurs', N'Aucun indicateur chargé', 0, N'BLOQUANT');
        RAISERROR(N'Aucun indicateur GHO/BM nettoyé : vérifier l''extraction', 16, 1);
    END
END
GO
CREATE OR ALTER PROCEDURE etl.usp_Clean_Covid
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t0 DATETIME2(0) = SYSDATETIME(), @n INT, @x INT;
    TRUNCATE TABLE stg_clean.covid_weekly;

    SELECT @x = COUNT(*) FROM stg_raw.who_covid
    WHERE etl.fn_Num(NewCases) < 0 OR etl.fn_Num(NewDeaths) < 0;
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'WHO_COVID', N'Valeurs négatives (corrections) neutralisées', @x, N'INFO');

    WITH r AS (
        SELECT c.ISO3,
               d  = TRY_CONVERT(DATE, LEFT(LTRIM(RTRIM(w.DateReported)), 10), 23),
               nc = etl.fn_Num(w.NewCases),
               nd = etl.fn_Num(w.NewDeaths)
        FROM stg_raw.who_covid w
        JOIN stg_clean.country c ON c.ISO2 = UPPER(LTRIM(RTRIM(w.ISO2)))
    )
    INSERT stg_clean.covid_weekly (ISO3, WeekStart, NewCases, NewDeaths)
    SELECT ISO3, etl.fn_WeekStart(d),
           SUM(CASE WHEN nc >= 0 THEN nc END),     -- non déclaré = NULL (jamais 0)
           SUM(CASE WHEN nd >= 0 THEN nd END)
    FROM r
    WHERE d BETWEEN '2020-01-01' AND '2030-12-31'
    GROUP BY ISO3, etl.fn_WeekStart(d)
    HAVING COUNT(CASE WHEN nc >= 0 THEN 1 END) > 0 OR COUNT(CASE WHEN nd >= 0 THEN 1 END) > 0;
    SET @n = @@ROWCOUNT;
    EXEC etl.usp_Log N'P03_CLEAN', N'stg_clean.covid_weekly', @n, N'OK', NULL, @t0;
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'WHO_COVID', N'Pays-semaines COVID', @n, N'INFO');
END
GO
CREATE OR ALTER PROCEDURE etl.usp_Clean_Flu
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t0 DATETIME2(0) = SYSDATETIME(), @n INT, @x INT;
    TRUNCATE TABLE stg_clean.flu_weekly;

    WITH r AS (
        SELECT ISO3 = UPPER(LTRIM(RTRIM(f.ISO3))),
               ws   = COALESCE(TRY_CONVERT(DATE, LEFT(LTRIM(RTRIM(f.WeekStartDate)), 10), 23),
                               etl.fn_IsoWeekMonday(TRY_CONVERT(INT, f.IsoYear), TRY_CONVERT(INT, f.IsoWeek))),
               sp   = etl.fn_Num(f.SpecProcessed),
               a    = etl.fn_Num(f.InfA),
               b    = etl.fn_Num(f.InfB),
               al   = etl.fn_Num(f.InfAll)
        FROM stg_raw.flunet f
    )
    INSERT stg_clean.flu_weekly (ISO3, WeekStart, SpecProcessed, PosA, PosB, PosAll)
    SELECT r.ISO3, etl.fn_WeekStart(r.ws),
           SUM(r.sp), SUM(r.a), SUM(r.b),
           SUM(COALESCE(r.al, CASE WHEN r.a IS NOT NULL OR r.b IS NOT NULL THEN ISNULL(r.a, 0) + ISNULL(r.b, 0) END))
    FROM r
    JOIN stg_clean.country c ON c.ISO3 = r.ISO3
    WHERE r.ws BETWEEN '1995-01-01' AND '2030-12-31'
    GROUP BY r.ISO3, etl.fn_WeekStart(r.ws)          -- agrégation sentinelle + non sentinelle
    HAVING COUNT(r.sp) > 0 OR COUNT(r.al) > 0 OR COUNT(r.a) > 0 OR COUNT(r.b) > 0;
    SET @n = @@ROWCOUNT;

    SELECT @x = COUNT(*) FROM stg_clean.flu_weekly WHERE PosAll > SpecProcessed;
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'FLUNET', N'Semaines positifs > spécimens traités (positivité non calculable)', @x, CASE WHEN @x > 0 THEN N'AVERT' ELSE N'INFO' END);
    UPDATE stg_clean.flu_weekly SET SpecProcessed = NULL WHERE PosAll > SpecProcessed;

    EXEC etl.usp_Log N'P03_CLEAN', N'stg_clean.flu_weekly', @n, N'OK', NULL, @t0;
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'FLUNET', N'Pays-semaines grippe', @n, N'INFO');
END
GO
CREATE OR ALTER PROCEDURE etl.usp_Clean_CovidVacc
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t0 DATETIME2(0) = SYSDATETIME(), @n INT;
    TRUNCATE TABLE stg_clean.covid_vacc_weekly;

    WITH r AS (
        SELECT ISO3 = UPPER(LTRIM(RTRIM(o.ISO3))),
               d    = TRY_CONVERT(DATE, LEFT(LTRIM(RTRIM(o.DateValue)), 10), 23),
               tv   = etl.fn_Num(o.TotalVaccinations),
               pv   = etl.fn_Num(o.PeopleVaccinated),
               pf   = etl.fn_Num(o.PeopleFullyVaccinated),
               nv   = etl.fn_Num(o.NewVaccinations)
        FROM stg_raw.owid_vacc o
    )
    INSERT stg_clean.covid_vacc_weekly (ISO3, WeekStart, DosesCumul, PeopleVacc, PeopleFully, DosesNew)
    SELECT r.ISO3, etl.fn_WeekStart(r.d), MAX(r.tv), MAX(r.pv), MAX(r.pf), SUM(CASE WHEN r.nv >= 0 THEN r.nv END)
    FROM r
    JOIN stg_clean.country c ON c.ISO3 = r.ISO3      -- exclut OWID_WRL, OWID_EUR... (agrégats)
    WHERE r.d BETWEEN '2020-01-01' AND '2030-12-31'
    GROUP BY r.ISO3, etl.fn_WeekStart(r.d)
    HAVING COUNT(r.tv) + COUNT(r.pv) + COUNT(r.pf) + COUNT(r.nv) > 0;
    SET @n = @@ROWCOUNT;
    EXEC etl.usp_Log N'P03_CLEAN', N'stg_clean.covid_vacc_weekly', @n, N'OK', NULL, @t0;
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'OWID', N'Pays-semaines vaccination COVID', @n, N'INFO');
END
GO
CREATE OR ALTER PROCEDURE etl.usp_Clean_Mortality
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t0 DATETIME2(0) = SYSDATETIME(), @n INT;
    TRUNCATE TABLE stg_clean.mortality;

    WITH r AS (
        SELECT ISO3       = UPPER(LTRIM(RTRIM(g.ISO3))),
               Yr         = TRY_CONVERT(INT, LEFT(LTRIM(RTRIM(g.Yr)), 4)),
               CauseCode  = UPPER(NULLIF(LTRIM(RTRIM(g.CauseCode)), N'')),
               CauseName  = NULLIF(LTRIM(RTRIM(g.CauseName)), N''),
               CauseGroup = NULLIF(LTRIM(RTRIM(g.CauseGroup)), N''),
               SexCode    = CASE WHEN UPPER(LTRIM(RTRIM(g.Sex))) IN (N'MALE', N'M', N'MLE', N'SEX_MLE', N'HOMMES', N'HOMME') THEN N'MLE'
                                 WHEN UPPER(LTRIM(RTRIM(g.Sex))) IN (N'FEMALE', N'F', N'FMLE', N'SEX_FMLE', N'FEMMES', N'FEMME') THEN N'FMLE'
                                 ELSE N'BTSX' END,
               AgeCode    = CAST(CASE WHEN NULLIF(LTRIM(RTRIM(g.AgeGroup)), N'') IS NULL
                                        OR UPPER(LTRIM(RTRIM(g.AgeGroup))) IN (N'ALL', N'ALL AGES', N'TOTAL', N'TOUS', N'TOUS AGES')
                                      THEN N'ALL' ELSE UPPER(REPLACE(LTRIM(RTRIM(g.AgeGroup)), N' ', N'')) END AS NVARCHAR(50)),
               Deaths     = etl.fn_Num(g.Deaths),
               RateStd    = etl.fn_Num(g.RateStd)
        FROM stg_raw.ghe_deaths g
    )
    INSERT stg_clean.mortality (ISO3, Yr, CauseCode, CauseName, CauseGroup, SexCode, AgeCode, AgeMin, AgeMax, Deaths, RateStd)
    SELECT ISO3, Yr, CauseCode, CauseName, CauseGroup, SexCode, AgeCode,
           CASE WHEN AgeCode = N'ALL' THEN NULL
                WHEN CHARINDEX(N'-', AgeCode) > 1 THEN TRY_CONVERT(INT, LEFT(AgeCode, CHARINDEX(N'-', AgeCode) - 1))
                ELSE TRY_CONVERT(INT, REPLACE(AgeCode, N'+', N'')) END,
           CASE WHEN CHARINDEX(N'-', AgeCode) > 1 THEN TRY_CONVERT(INT, SUBSTRING(AgeCode, CHARINDEX(N'-', AgeCode) + 1, 10)) END,
           Deaths, RateStd
    FROM (
        SELECT r.*, rn = ROW_NUMBER() OVER (PARTITION BY r.ISO3, r.Yr, r.CauseCode, r.SexCode, r.AgeCode ORDER BY (SELECT NULL))
        FROM r
        WHERE r.CauseCode IS NOT NULL AND r.Yr BETWEEN 1990 AND 2030
          AND (r.Deaths >= 0 OR r.RateStd >= 0)
          AND EXISTS (SELECT 1 FROM stg_clean.country c WHERE c.ISO3 = r.ISO3)
    ) x
    WHERE rn = 1;
    SET @n = @@ROWCOUNT;
    EXEC etl.usp_Log N'P03_CLEAN', N'stg_clean.mortality', @n, N'OK', NULL, @t0;
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'GHE', N'Lignes mortalité par cause (0 = fichier GHE non fourni)', @n, CASE WHEN @n = 0 THEN N'AVERT' ELSE N'INFO' END);
END
GO
/* Rapport qualité (profilage) — complète les contrôles écrits pendant le nettoyage */
CREATE OR ALTER PROCEDURE etl.usp_DQ_Report
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @v DECIMAL(28,4);

    /* couverture par indicateur : pays et années distincts */
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity)
    SELECT N'indicateur ' + LogicalCode, N'Pays couverts', COUNT(DISTINCT ISO3), N'INFO'
    FROM stg_clean.indicator_value GROUP BY LogicalCode
    UNION ALL
    SELECT N'indicateur ' + LogicalCode, N'Dernière année disponible', MAX(Yr), N'INFO'
    FROM stg_clean.indicator_value GROUP BY LogicalCode
    UNION ALL
    SELECT N'indicateur ' + LogicalCode, N'Première année disponible', MIN(Yr), N'INFO'
    FROM stg_clean.indicator_value GROUP BY LogicalCode;

    /* indicateurs du catalogue sans aucune donnée */
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity)
    SELECT N'indicateur ' + k.LogicalCode, N'Indicateur du catalogue sans donnée (code source à vérifier)', 0, N'AVERT'
    FROM stg_clean.indicator_catalog k
    WHERE k.Source IN (N'GHO', N'WB')
      AND NOT EXISTS (SELECT 1 FROM stg_clean.indicator_value v WHERE v.LogicalCode = k.LogicalCode);

    SELECT @v = 100.0 * SUM(CASE WHEN IsImputed = 1 THEN 1 ELSE 0 END) / NULLIF(COUNT(*), 0)
    FROM stg_clean.pop_ref WHERE Yr <= YEAR(GETDATE());
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'population', N'% pays-années avec population imputée (année voisine)', @v, N'INFO');

    SELECT @v = COUNT(*) FROM stg_clean.country WHERE WHORegionCode IS NULL;
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'pays', N'Pays sans région OMS', @v, N'INFO');
    SELECT @v = COUNT(*) FROM stg_clean.country WHERE IncomeGroup IS NULL;
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'pays', N'Pays sans groupe de revenu', @v, N'INFO');

    EXEC etl.usp_Log N'P03_DQ', N'etl.DQReport', NULL, N'OK', NULL, NULL;
END
GO
/* =====================================================================
   P04 — Dimensions conformes (SCD type 1, MERGE) + membres -1
   ===================================================================== */
CREATE OR ALTER PROCEDURE etl.usp_Load_DimDate
    @Start DATE = '1990-01-01', @End DATE = '2030-12-31'
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t0 DATETIME2(0) = SYSDATETIME(), @n INT;
    IF NOT EXISTS (SELECT 1 FROM dw.DimDate WHERE DateKey = -1)
        INSERT dw.DimDate (DateKey, FullDate, NomMois, AnneeSemaine, SaisonHN, PhasePandemique)
        VALUES (-1, NULL, N'N/A', N'N/A', N'N/A', N'N/A');

    WITH n AS (
        SELECT TOP (DATEDIFF(DAY, @Start, @End) + 1) i = ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1
        FROM sys.all_objects a CROSS JOIN sys.all_objects b
    ),
    d AS (SELECT dt = DATEADD(DAY, i, @Start) FROM n),
    e AS (
        SELECT dt,
               ws   = etl.fn_WeekStart(dt),
               isoy = YEAR(DATEADD(DAY, 3, etl.fn_WeekStart(dt))),   -- année du jeudi
               isow = DATEPART(ISO_WEEK, dt)
        FROM d
    )
    INSERT dw.DimDate (DateKey, FullDate, Jour, Mois, NomMois, Trimestre, Annee, SemaineISO, AnneeISO, AnneeSemaine,
                       DebutSemaine, EstDebutSemaine, EstDebutAnnee, SaisonHN, PhasePandemique)
    SELECT etl.fn_DateKey(dt), dt, DAY(dt), MONTH(dt),
           CHOOSE(MONTH(dt), N'Janvier', N'Février', N'Mars', N'Avril', N'Mai', N'Juin', N'Juillet',
                  N'Août', N'Septembre', N'Octobre', N'Novembre', N'Décembre'),
           DATEPART(QUARTER, dt), YEAR(dt), isow, isoy,
           CONCAT(isoy, N'-S', RIGHT(N'0' + CAST(isow AS NVARCHAR(2)), 2)),
           ws, CASE WHEN dt = ws THEN 1 ELSE 0 END,
           CASE WHEN MONTH(dt) = 1 AND DAY(dt) = 1 THEN 1 ELSE 0 END,
           CASE WHEN MONTH(dt) IN (12, 1, 2) THEN N'Hiver' WHEN MONTH(dt) IN (3, 4, 5) THEN N'Printemps'
                WHEN MONTH(dt) IN (6, 7, 8) THEN N'Été' ELSE N'Automne' END,
           CASE WHEN dt < '2020-03-11' THEN N'Avant COVID'
                WHEN dt <= '2023-05-05' THEN N'Pandémie COVID-19'
                ELSE N'Après l''urgence COVID' END
    FROM e
    WHERE NOT EXISTS (SELECT 1 FROM dw.DimDate x WHERE x.DateKey = etl.fn_DateKey(e.dt));
    SET @n = @@ROWCOUNT;
    EXEC etl.usp_Log N'P04_DIM', N'dw.DimDate', @n, N'OK', NULL, @t0;
END
GO
CREATE OR ALTER PROCEDURE etl.usp_Load_Dimensions
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t0 DATETIME2(0) = SYSDATETIME();

    EXEC etl.usp_Load_DimDate;

    /* ---------- DimCountry ---------- */
    IF NOT EXISTS (SELECT 1 FROM dw.DimCountry WHERE CountryKey = -1)
    BEGIN
        SET IDENTITY_INSERT dw.DimCountry ON;
        INSERT dw.DimCountry (CountryKey, ISO3, ISO2, CountryName, WHORegionCode, WHORegionName, WBRegion, IncomeGroup, IsAggregate)
        VALUES (-1, 'N/A', NULL, N'Non applicable', N'N/A', N'Non applicable', N'Non applicable', N'Non applicable', 0);
        SET IDENTITY_INSERT dw.DimCountry OFF;
    END
    MERGE dw.DimCountry AS t
    USING stg_clean.country AS s ON t.ISO3 = s.ISO3
    WHEN MATCHED THEN UPDATE SET ISO2 = s.ISO2, CountryName = s.CountryName, WHORegionCode = s.WHORegionCode,
         WHORegionName = s.WHORegionName, WBRegion = s.WBRegion, IncomeGroup = s.IncomeGroup, IsAggregate = s.IsAggregate
    WHEN NOT MATCHED BY TARGET THEN
         INSERT (ISO3, ISO2, CountryName, WHORegionCode, WHORegionName, WBRegion, IncomeGroup, IsAggregate)
         VALUES (s.ISO3, s.ISO2, s.CountryName, s.WHORegionCode, s.WHORegionName, s.WBRegion, s.IncomeGroup, s.IsAggregate);

    /* ---------- DimSource (graine + manifeste d'extraction) ---------- */
    MERGE dw.DimSource AS t
    USING (VALUES
        (N'GHO',       N'OMS',               N'Global Health Observatory (API OData)',              N'https://ghoapi.azureedge.net/api/'),
        (N'WB',        N'Banque mondiale',   N'World Development Indicators (API v2)',              N'https://api.worldbank.org/v2/'),
        (N'WHO_COVID', N'OMS',               N'Tableau de bord COVID-19 (cas et décès hebdomadaires)', N'https://data.who.int/dashboards/covid19/data'),
        (N'OWID',      N'Our World in Data', N'COVID-19 vaccinations',                              N'https://github.com/owid/covid-19-data'),
        (N'FLUNET',    N'OMS',               N'FluNet (surveillance virologique de la grippe)',     N'https://www.who.int/tools/flunet'),
        (N'GHE',       N'OMS',               N'Global Health Estimates — décès par cause',          N'https://www.who.int/data/global-health-estimates'),
        (N'ML',        N'Équipe GHI',        N'Résultats des modèles de prédiction',                N'(interne)'),
        (N'DERIVED',   N'Équipe GHI',        N'Indicateurs dérivés / métriques calculées',          N'(interne)')
    ) AS s (SourceCode, Organization, DatasetName, URL)
    ON t.SourceCode = s.SourceCode
    WHEN NOT MATCHED BY TARGET THEN INSERT (SourceCode, Organization, DatasetName, URL)
         VALUES (s.SourceCode, s.Organization, s.DatasetName, s.URL);

    UPDATE t SET DataVersion   = COALESCE(NULLIF(LTRIM(RTRIM(m.DataVersion)), N''), t.DataVersion),
                 RetrievalDate = COALESCE(TRY_CONVERT(DATE, LEFT(m.RetrievalDate, 10), 23), t.RetrievalDate),
                 URL           = COALESCE(NULLIF(LTRIM(RTRIM(m.URL)), N''), t.URL)
    FROM dw.DimSource t
    JOIN stg_raw.sources_manifest m ON UPPER(LTRIM(RTRIM(m.SourceCode))) = t.SourceCode;

    /* ---------- DimIndicator (catalogue) ---------- */
    MERGE dw.DimIndicator AS t
    USING stg_clean.indicator_catalog AS s ON t.IndicatorCode = s.LogicalCode
    WHEN MATCHED THEN UPDATE SET SourceIndicatorCode = s.SourceCode, IndicatorName = s.NameFR, Unit = s.Unit,
         Category = s.Category, Domain = s.Domain, Periodicity = s.Periodicity,
         FavorableDirection = s.FavorableDirection, AggregationRule = s.AggregationRule, SourceCode = s.Source
    WHEN NOT MATCHED BY TARGET THEN
         INSERT (IndicatorCode, SourceIndicatorCode, IndicatorName, Unit, Category, Domain, Periodicity,
                 FavorableDirection, AggregationRule, SourceCode)
         VALUES (s.LogicalCode, s.SourceCode, s.NameFR, s.Unit, s.Category, s.Domain, s.Periodicity,
                 s.FavorableDirection, s.AggregationRule, s.Source);

    /* ---------- DimCause ---------- */
    IF NOT EXISTS (SELECT 1 FROM dw.DimCause WHERE CauseKey = -1)
    BEGIN
        SET IDENTITY_INSERT dw.DimCause ON;
        INSERT dw.DimCause (CauseKey, CauseCode, CauseName, CauseGroup, ICDCode)
        VALUES (-1, N'NA', N'Non applicable (indicateur sans cause)', N'Non applicable', NULL);
        SET IDENTITY_INSERT dw.DimCause OFF;
    END
    MERGE dw.DimCause AS t
    USING (SELECT CauseCode, CauseName = MAX(COALESCE(CauseName, CauseCode)), CauseGroup = MAX(CauseGroup)
           FROM stg_clean.mortality GROUP BY CauseCode) AS s ON t.CauseCode = s.CauseCode
    WHEN MATCHED THEN UPDATE SET CauseName = s.CauseName, CauseGroup = s.CauseGroup
    WHEN NOT MATCHED BY TARGET THEN INSERT (CauseCode, CauseName, CauseGroup) VALUES (s.CauseCode, s.CauseName, s.CauseGroup);

    /* ---------- DimSex / DimAge ---------- */
    MERGE dw.DimSex AS t
    USING (VALUES (N'BTSX', N'Les deux sexes'), (N'MLE', N'Hommes'), (N'FMLE', N'Femmes')) AS s (SexCode, SexLabel)
    ON t.SexCode = s.SexCode
    WHEN NOT MATCHED BY TARGET THEN INSERT (SexCode, SexLabel) VALUES (s.SexCode, s.SexLabel);

    MERGE dw.DimAge AS t
    USING (
        SELECT AgeCode, AgeGroup = CASE WHEN AgeCode = N'ALL' THEN N'Tous âges' ELSE AgeCode END,
               AgeMin = MAX(AgeMin), AgeMax = MAX(AgeMax)
        FROM (SELECT AgeCode, AgeMin = CAST(NULL AS INT), AgeMax = CAST(NULL AS INT) FROM stg_clean.indicator_value
              UNION ALL SELECT N'ALL', NULL, NULL
              UNION ALL SELECT AgeCode, AgeMin, AgeMax FROM stg_clean.mortality) u
        GROUP BY AgeCode
    ) AS s ON t.AgeCode = s.AgeCode
    WHEN MATCHED THEN UPDATE SET AgeMin = s.AgeMin, AgeMax = s.AgeMax
    WHEN NOT MATCHED BY TARGET THEN INSERT (AgeCode, AgeGroup, AgeMin, AgeMax) VALUES (s.AgeCode, s.AgeGroup, s.AgeMin, s.AgeMax);

    /* ---------- DimDisease ---------- */
    IF NOT EXISTS (SELECT 1 FROM dw.DimDisease WHERE DiseaseKey = -1)
    BEGIN
        SET IDENTITY_INSERT dw.DimDisease ON;
        INSERT dw.DimDisease (DiseaseKey, DiseaseCode, DiseaseName, DiseaseFamily, Pathogen)
        VALUES (-1, N'NA', N'Non applicable', N'Non applicable', NULL);
        SET IDENTITY_INSERT dw.DimDisease OFF;
    END
    MERGE dw.DimDisease AS t
    USING (VALUES (N'COVID19',   N'COVID-19',             N'Respiratoire',             N'SARS-CoV-2'),
                  (N'INFLUENZA', N'Grippe (influenza)',   N'Respiratoire',             N'Influenza A / B'),
                  (N'MEASLES',   N'Rougeole',             N'À prévention vaccinale',   N'Morbillivirus')
    ) AS s (DiseaseCode, DiseaseName, DiseaseFamily, Pathogen) ON t.DiseaseCode = s.DiseaseCode
    WHEN MATCHED THEN UPDATE SET DiseaseName = s.DiseaseName, DiseaseFamily = s.DiseaseFamily, Pathogen = s.Pathogen
    WHEN NOT MATCHED BY TARGET THEN INSERT (DiseaseCode, DiseaseName, DiseaseFamily, Pathogen)
         VALUES (s.DiseaseCode, s.DiseaseName, s.DiseaseFamily, s.Pathogen);

    /* ---------- DimVaccineAntigen (cibles : 90 % DTP, 95 % rougeole, 70 % COVID) ---------- */
    IF NOT EXISTS (SELECT 1 FROM dw.DimVaccineAntigen WHERE AntigenKey = -1)
    BEGIN
        SET IDENTITY_INSERT dw.DimVaccineAntigen ON;
        INSERT dw.DimVaccineAntigen (AntigenKey, AntigenCode, AntigenName, VaccineName, DoseNumber, TargetPct)
        VALUES (-1, N'NA', N'Non applicable', NULL, NULL, NULL);
        SET IDENTITY_INSERT dw.DimVaccineAntigen OFF;
    END
    MERGE dw.DimVaccineAntigen AS t
    USING (VALUES (N'DTP1',    N'DTC – 1re dose',        N'Diphtérie-tétanos-coqueluche', 1, 90.0),
                  (N'DTP3',    N'DTC – 3e dose',         N'Diphtérie-tétanos-coqueluche', 3, 90.0),
                  (N'MCV1',    N'Rougeole – 1re dose',   N'Vaccin contenant la rougeole', 1, 95.0),
                  (N'MCV2',    N'Rougeole – 2e dose',    N'Vaccin contenant la rougeole', 2, 95.0),
                  (N'COVID19', N'COVID-19',              N'Vaccins COVID-19',             NULL, 70.0)
    ) AS s (AntigenCode, AntigenName, VaccineName, DoseNumber, TargetPct) ON t.AntigenCode = s.AntigenCode
    WHEN MATCHED THEN UPDATE SET AntigenName = s.AntigenName, VaccineName = s.VaccineName,
         DoseNumber = s.DoseNumber, TargetPct = s.TargetPct
    WHEN NOT MATCHED BY TARGET THEN INSERT (AntigenCode, AntigenName, VaccineName, DoseNumber, TargetPct)
         VALUES (s.AntigenCode, s.AntigenName, s.VaccineName, s.DoseNumber, s.TargetPct);

    /* ---------- Dimensions ML (membres -1 + jeux d'évaluation) ---------- */
    IF NOT EXISTS (SELECT 1 FROM dw.DimModel WHERE ModelKey = -1)
    BEGIN
        SET IDENTITY_INSERT dw.DimModel ON;
        INSERT dw.DimModel (ModelKey, ModelCode, ModelName) VALUES (-1, N'NA', N'Non applicable (donnée observée)');
        SET IDENTITY_INSERT dw.DimModel OFF;
    END
    IF NOT EXISTS (SELECT 1 FROM dw.DimFeature WHERE FeatureKey = -1)
    BEGIN
        SET IDENTITY_INSERT dw.DimFeature ON;
        INSERT dw.DimFeature (FeatureKey, FeatureCode, FeatureName, FeatureFamily) VALUES (-1, N'NA', N'Non applicable', N'Non applicable');
        SET IDENTITY_INSERT dw.DimFeature OFF;
    END
    IF NOT EXISTS (SELECT 1 FROM dw.DimEvalSet WHERE EvalSetKey = -1)
    BEGIN
        SET IDENTITY_INSERT dw.DimEvalSet ON;
        INSERT dw.DimEvalSet (EvalSetKey, EvalSetCode, EvalSetName) VALUES (-1, N'NA', N'Non applicable');
        SET IDENTITY_INSERT dw.DimEvalSet OFF;
    END
    MERGE dw.DimEvalSet AS t
    USING (VALUES (N'TRAIN_CV',      N'Entraînement – validation croisée temporelle', N'Temporel',  N'2000–2016'),
                  (N'TEST_PRECOVID', N'Test pré-COVID',                               N'Temporel',  N'2017–2019'),
                  (N'TEST_COVID',    N'Test COVID (stress test)',                     N'Temporel',  N'2020+'),
                  (N'OOC_GROUP5',    N'Validation hors pays (5 plis)',                N'Groupes de pays', N'2000–2019')
    ) AS s (EvalSetCode, EvalSetName, SplitType, PeriodLabel) ON t.EvalSetCode = s.EvalSetCode
    WHEN NOT MATCHED BY TARGET THEN INSERT (EvalSetCode, EvalSetName, SplitType, PeriodLabel)
         VALUES (s.EvalSetCode, s.EvalSetName, s.SplitType, s.PeriodLabel);

    EXEC etl.usp_Log N'P04_DIM', N'dimensions conformes', NULL, N'OK', NULL, @t0;
END
GO
/* Dimensions ML alimentées par les sorties du script Python (P05) */
CREATE OR ALTER PROCEDURE etl.usp_Load_DimML
AS
BEGIN
    SET NOCOUNT ON;
    MERGE dw.DimModel AS t
    USING (SELECT ModelCode = UPPER(LTRIM(RTRIM(ModelCode))), ModelName = MAX(ModelName), ModelVersion = MAX(ModelVersion),
                  Algorithm = MAX(Algorithm), FeatureSet = MAX(FeatureSet), TrainingPeriod = MAX(TrainingPeriod),
                  ValidationScheme = MAX(ValidationScheme)
           FROM stg_raw.ml_models WHERE NULLIF(LTRIM(RTRIM(ModelCode)), N'') IS NOT NULL
           GROUP BY UPPER(LTRIM(RTRIM(ModelCode)))) AS s ON t.ModelCode = s.ModelCode
    WHEN MATCHED THEN UPDATE SET ModelName = s.ModelName, ModelVersion = s.ModelVersion, Algorithm = s.Algorithm,
         FeatureSet = s.FeatureSet, TrainingPeriod = s.TrainingPeriod, ValidationScheme = s.ValidationScheme
    WHEN NOT MATCHED BY TARGET THEN INSERT (ModelCode, ModelName, ModelVersion, Algorithm, FeatureSet, TrainingPeriod, ValidationScheme)
         VALUES (s.ModelCode, s.ModelName, s.ModelVersion, s.Algorithm, s.FeatureSet, s.TrainingPeriod, s.ValidationScheme);

    MERGE dw.DimFeature AS t
    USING (SELECT FeatureCode = UPPER(LTRIM(RTRIM(FeatureCode))), FeatureName = MAX(FeatureName), FeatureFamily = MAX(FeatureFamily),
                  Unit = MAX(Unit), Definition = MAX(Definition), FeatureSet = MAX(FeatureSet)
           FROM stg_raw.ml_features WHERE NULLIF(LTRIM(RTRIM(FeatureCode)), N'') IS NOT NULL
           GROUP BY UPPER(LTRIM(RTRIM(FeatureCode)))) AS s ON t.FeatureCode = s.FeatureCode
    WHEN MATCHED THEN UPDATE SET FeatureName = s.FeatureName, FeatureFamily = s.FeatureFamily, Unit = s.Unit,
         Definition = s.Definition, FeatureSet = s.FeatureSet
    WHEN NOT MATCHED BY TARGET THEN INSERT (FeatureCode, FeatureName, FeatureFamily, Unit, Definition, FeatureSet)
         VALUES (s.FeatureCode, s.FeatureName, s.FeatureFamily, s.Unit, s.Definition, s.FeatureSet);
END
GO
/* =====================================================================
   P04 — Faits (rechargement complet, idempotent)
   ===================================================================== */
CREATE OR ALTER PROCEDURE etl.usp_Load_FactSanteAnnuelle
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t0 DATETIME2(0) = SYSDATETIME(), @n INT;
    TRUNCATE TABLE dw.FactSanteAnnuelle;

    INSERT dw.FactSanteAnnuelle (CountryKey, DateKey, IndicatorKey, CauseKey, SexKey, AgeKey, SourceKey,
                                 Valeur, BorneInf, BorneSup, PopulationRef)
    /* indicateurs annuels : pas de cause (CauseKey = -1) */
    SELECT c.CountryKey, v.Yr * 10000 + 101, i.IndicatorKey, -1, sx.SexKey, ag.AgeKey, s.SourceKey,
           v.Value, v.Low, v.High, p.Population
    FROM stg_clean.indicator_value v
    JOIN stg_clean.indicator_catalog k ON k.LogicalCode = v.LogicalCode AND k.Domain = N'SA'
    JOIN dw.DimIndicator i ON i.IndicatorCode = k.TargetMetric
    JOIN dw.DimCountry  c  ON c.ISO3 = v.ISO3
    JOIN dw.DimSex      sx ON sx.SexCode = v.SexCode
    JOIN dw.DimAge      ag ON ag.AgeCode = v.AgeCode
    JOIN dw.DimSource   s  ON s.SourceCode = k.Source
    LEFT JOIN stg_clean.pop_ref p ON p.ISO3 = v.ISO3 AND p.Yr = v.Yr
    UNION ALL
    /* mortalité par cause / sexe / âge (fichier GHE) : 2 métriques */
    SELECT c.CountryKey, m.Yr * 10000 + 101, i.IndicatorKey, ca.CauseKey, sx.SexKey, ag.AgeKey, s.SourceKey,
           x.Val, NULL, NULL, p.Population
    FROM stg_clean.mortality m
    CROSS APPLY (VALUES (N'GHE_DEATHS', m.Deaths), (N'GHE_RATE_STD', m.RateStd)) x (Code, Val)
    JOIN dw.DimIndicator i ON i.IndicatorCode = x.Code
    JOIN dw.DimCountry  c  ON c.ISO3 = m.ISO3
    JOIN dw.DimCause    ca ON ca.CauseCode = m.CauseCode
    JOIN dw.DimSex      sx ON sx.SexCode = m.SexCode
    JOIN dw.DimAge      ag ON ag.AgeCode = m.AgeCode
    JOIN dw.DimSource   s  ON s.SourceCode = N'GHE'
    LEFT JOIN stg_clean.pop_ref p ON p.ISO3 = m.ISO3 AND p.Yr = m.Yr
    WHERE x.Val IS NOT NULL;
    SET @n = @@ROWCOUNT;
    EXEC etl.usp_Log N'P04_FACT', N'dw.FactSanteAnnuelle', @n, N'OK', NULL, @t0;
END
GO
CREATE OR ALTER PROCEDURE etl.usp_Load_FactEpidemie
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t0 DATETIME2(0) = SYSDATETIME(), @n INT;
    TRUNCATE TABLE dw.FactEpidemie;

    INSERT dw.FactEpidemie (CountryKey, DateKey, DiseaseKey, IndicatorKey, SourceKey, Valeur, PopulationRef)
    /* COVID-19 hebdomadaire (OMS) */
    SELECT c.CountryKey, etl.fn_DateKey(w.WeekStart), d.DiseaseKey, i.IndicatorKey, s.SourceKey, x.Val, p.Population
    FROM stg_clean.covid_weekly w
    CROSS APPLY (VALUES (N'COVID_NEW_CASES', w.NewCases), (N'COVID_NEW_DEATHS', w.NewDeaths)) x (Code, Val)
    JOIN dw.DimIndicator i ON i.IndicatorCode = x.Code
    JOIN dw.DimCountry   c ON c.ISO3 = w.ISO3
    JOIN dw.DimDisease   d ON d.DiseaseCode = N'COVID19'
    JOIN dw.DimSource    s ON s.SourceCode = N'WHO_COVID'
    LEFT JOIN stg_clean.pop_ref p ON p.ISO3 = w.ISO3 AND p.Yr = YEAR(w.WeekStart)
    WHERE x.Val IS NOT NULL
    UNION ALL
    /* Grippe hebdomadaire (FluNet) */
    SELECT c.CountryKey, etl.fn_DateKey(f.WeekStart), d.DiseaseKey, i.IndicatorKey, s.SourceKey, x.Val, p.Population
    FROM stg_clean.flu_weekly f
    CROSS APPLY (VALUES (N'FLU_SPEC_PROCESSED', f.SpecProcessed), (N'FLU_POS_A', f.PosA),
                        (N'FLU_POS_B', f.PosB), (N'FLU_POS_ALL', f.PosAll)) x (Code, Val)
    JOIN dw.DimIndicator i ON i.IndicatorCode = x.Code
    JOIN dw.DimCountry   c ON c.ISO3 = f.ISO3
    JOIN dw.DimDisease   d ON d.DiseaseCode = N'INFLUENZA'
    JOIN dw.DimSource    s ON s.SourceCode = N'FLUNET'
    LEFT JOIN stg_clean.pop_ref p ON p.ISO3 = f.ISO3 AND p.Yr = YEAR(f.WeekStart)
    WHERE x.Val IS NOT NULL
    UNION ALL
    /* Rougeole : cas déclarés annuels (DateKey = 1er janvier, périodicité "Annuelle" dans DimIndicator) */
    SELECT c.CountryKey, v.Yr * 10000 + 101, d.DiseaseKey, i.IndicatorKey, s.SourceKey, v.Value, p.Population
    FROM stg_clean.indicator_value v
    JOIN stg_clean.indicator_catalog k ON k.LogicalCode = v.LogicalCode AND k.Domain = N'EP'
    JOIN dw.DimIndicator i ON i.IndicatorCode = k.TargetMetric
    JOIN dw.DimCountry   c ON c.ISO3 = v.ISO3
    JOIN dw.DimDisease   d ON d.DiseaseCode = COALESCE(k.DiseaseCode, N'NA')
    JOIN dw.DimSource    s ON s.SourceCode = k.Source
    LEFT JOIN stg_clean.pop_ref p ON p.ISO3 = v.ISO3 AND p.Yr = v.Yr
    WHERE v.SexCode = N'BTSX' AND v.AgeCode = N'ALL';
    SET @n = @@ROWCOUNT;
    EXEC etl.usp_Log N'P04_FACT', N'dw.FactEpidemie', @n, N'OK', NULL, @t0;
END
GO
CREATE OR ALTER PROCEDURE etl.usp_Load_FactVaccination
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t0 DATETIME2(0) = SYSDATETIME(), @n INT;
    TRUNCATE TABLE dw.FactVaccination;

    INSERT dw.FactVaccination (CountryKey, DateKey, AntigenKey, IndicatorKey, SourceKey, Valeur, PopulationRef, PopCibleRef)
    /* Couverture de routine WUENIC (via GHO) : pays × année × antigène */
    SELECT c.CountryKey, v.Yr * 10000 + 101, a.AntigenKey, i.IndicatorKey, s.SourceKey, v.Value,
           p.Population, p.SurvivingInfants
    FROM stg_clean.indicator_value v
    JOIN stg_clean.indicator_catalog k ON k.LogicalCode = v.LogicalCode AND k.Domain = N'VA'
    JOIN dw.DimIndicator      i ON i.IndicatorCode = k.TargetMetric
    JOIN dw.DimVaccineAntigen a ON a.AntigenCode = COALESCE(k.AntigenCode, N'NA')
    JOIN dw.DimCountry        c ON c.ISO3 = v.ISO3
    JOIN dw.DimSource         s ON s.SourceCode = k.Source
    LEFT JOIN stg_clean.pop_ref p ON p.ISO3 = v.ISO3 AND p.Yr = v.Yr
    WHERE v.SexCode = N'BTSX' AND v.AgeCode = N'ALL'
    UNION ALL
    /* Vaccination COVID-19 (OWID) : pays × semaine × métrique */
    SELECT c.CountryKey, etl.fn_DateKey(w.WeekStart), a.AntigenKey, i.IndicatorKey, s.SourceKey, x.Val,
           p.Population, p.Population
    FROM stg_clean.covid_vacc_weekly w
    CROSS APPLY (VALUES (N'COVID_DOSES_CUMUL', w.DosesCumul), (N'COVID_PEOPLE_VACC', w.PeopleVacc),
                        (N'COVID_PEOPLE_FULLY', w.PeopleFully), (N'COVID_DOSES_NEW', w.DosesNew)) x (Code, Val)
    JOIN dw.DimIndicator      i ON i.IndicatorCode = x.Code
    JOIN dw.DimVaccineAntigen a ON a.AntigenCode = N'COVID19'
    JOIN dw.DimCountry        c ON c.ISO3 = w.ISO3
    JOIN dw.DimSource         s ON s.SourceCode = N'OWID'
    LEFT JOIN stg_clean.pop_ref p ON p.ISO3 = w.ISO3 AND p.Yr = YEAR(w.WeekStart)
    WHERE x.Val IS NOT NULL;
    SET @n = @@ROWCOUNT;
    EXEC etl.usp_Log N'P04_FACT', N'dw.FactVaccination', @n, N'OK', NULL, @t0;
END
GO
CREATE OR ALTER PROCEDURE etl.usp_Load_FactSystemeSante
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t0 DATETIME2(0) = SYSDATETIME(), @n INT;
    TRUNCATE TABLE dw.FactSystemeSante;

    INSERT dw.FactSystemeSante (CountryKey, DateKey, IndicatorKey, SourceKey, Valeur, BorneInf, BorneSup, PopulationRef)
    SELECT c.CountryKey, v.Yr * 10000 + 101, i.IndicatorKey, s.SourceKey, v.Value, v.Low, v.High, p.Population
    FROM stg_clean.indicator_value v
    JOIN stg_clean.indicator_catalog k ON k.LogicalCode = v.LogicalCode AND k.Domain = N'SS'
    JOIN dw.DimIndicator i ON i.IndicatorCode = k.TargetMetric
    JOIN dw.DimCountry   c ON c.ISO3 = v.ISO3
    JOIN dw.DimSource    s ON s.SourceCode = k.Source
    LEFT JOIN stg_clean.pop_ref p ON p.ISO3 = v.ISO3 AND p.Yr = v.Yr
    WHERE v.SexCode = N'BTSX' AND v.AgeCode = N'ALL';
    SET @n = @@ROWCOUNT;
    EXEC etl.usp_Log N'P04_FACT', N'dw.FactSystemeSante', @n, N'OK', NULL, @t0;
END
GO
CREATE OR ALTER PROCEDURE etl.usp_Load_FactML
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t0 DATETIME2(0) = SYSDATETIME(), @n INT, @x INT;
    EXEC etl.usp_Load_DimML;
    TRUNCATE TABLE dw.FactML;

    WITH r AS (
        SELECT ISO3        = NULLIF(UPPER(LTRIM(RTRIM(ISO3))), N''),
               Yr          = TRY_CONVERT(INT, NULLIF(LTRIM(RTRIM(Yr)), N'')),
               ModelCode   = COALESCE(UPPER(NULLIF(LTRIM(RTRIM(ModelCode)), N'')), N'NA'),
               FeatureCode = COALESCE(UPPER(NULLIF(LTRIM(RTRIM(FeatureCode)), N'')), N'NA'),
               EvalSetCode = COALESCE(UPPER(NULLIF(LTRIM(RTRIM(EvalSetCode)), N'')), N'NA'),
               MetricCode  = UPPER(LTRIM(RTRIM(MetricCode))),
               Val         = etl.fn_Num(Value),
               Lo          = etl.fn_Num([Lower]),
               Hi          = etl.fn_Num([Upper])
        FROM stg_raw.ml_results
    ),
    k AS (
        SELECT CountryKey = COALESCE(c.CountryKey, -1),
               DateKey    = CASE WHEN r.Yr BETWEEN 1990 AND 2030 THEN r.Yr * 10000 + 101 ELSE -1 END,
               m.ModelKey, f.FeatureKey, e.EvalSetKey, i.IndicatorKey, r.Val, r.Lo, r.Hi
        FROM r
        LEFT JOIN dw.DimCountry c ON c.ISO3 = r.ISO3
        JOIN dw.DimModel     m ON m.ModelCode = r.ModelCode
        JOIN dw.DimFeature   f ON f.FeatureCode = r.FeatureCode
        JOIN dw.DimEvalSet   e ON e.EvalSetCode = r.EvalSetCode
        JOIN dw.DimIndicator i ON i.IndicatorCode = r.MetricCode
        WHERE r.Val IS NOT NULL AND (r.ISO3 IS NULL OR c.CountryKey IS NOT NULL)
    )
    INSERT dw.FactML (CountryKey, DateKey, ModelKey, FeatureKey, EvalSetKey, IndicatorKey, SourceKey, Valeur, BorneInf, BorneSup)
    SELECT CountryKey, DateKey, ModelKey, FeatureKey, EvalSetKey, IndicatorKey,
           (SELECT SourceKey FROM dw.DimSource WHERE SourceCode = N'ML'), Val, Lo, Hi
    FROM (SELECT k.*, rn = ROW_NUMBER() OVER (PARTITION BY CountryKey, DateKey, ModelKey, FeatureKey, EvalSetKey, IndicatorKey
                                              ORDER BY (SELECT NULL)) FROM k) z
    WHERE rn = 1;
    SET @n = @@ROWCOUNT;

    SELECT @x = COUNT(*) FROM stg_raw.ml_results;
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'ML', N'Lignes résultats ML (brut)', @x, N'INFO');
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'ML', N'Lignes chargées dans dw.FactML', @n, CASE WHEN @n = 0 THEN N'AVERT' ELSE N'INFO' END);
    EXEC etl.usp_Log N'P05_FACT', N'dw.FactML', @n, N'OK', NULL, @t0;
END
GO
/* =====================================================================
   P04 — Tests de réconciliation (sommes de contrôle, doublons, bornes)
   Lève une erreur (=> échec SSIS) si un contrôle BLOQUANT échoue
   ===================================================================== */
CREATE OR ALTER PROCEDURE etl.usp_Check_Reconciliation
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @run DATETIME2(0) = SYSDATETIME(), @a DECIMAL(28,4), @b DECIMAL(28,4), @bloq INT = 0;

    /* 1) COVID : somme des cas staging = somme des cas dans le fait */
    SELECT @a = ISNULL(SUM(NewCases), 0) FROM stg_clean.covid_weekly WHERE ISO3 IN (SELECT ISO3 FROM dw.DimCountry);
    SELECT @b = ISNULL(SUM(f.Valeur), 0) FROM dw.FactEpidemie f
           JOIN dw.DimIndicator i ON i.IndicatorKey = f.IndicatorKey WHERE i.IndicatorCode = N'COVID_NEW_CASES';
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'RECONCILIATION', N'Écart somme cas COVID (staging - DW)', @a - @b, CASE WHEN ABS(@a - @b) > 0.01 THEN N'BLOQUANT' ELSE N'INFO' END);

    /* 2) Grippe : spécimens positifs */
    SELECT @a = ISNULL(SUM(PosAll), 0) FROM stg_clean.flu_weekly;
    SELECT @b = ISNULL(SUM(f.Valeur), 0) FROM dw.FactEpidemie f
           JOIN dw.DimIndicator i ON i.IndicatorKey = f.IndicatorKey WHERE i.IndicatorCode = N'FLU_POS_ALL';
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'RECONCILIATION', N'Écart somme positifs grippe (staging - DW)', @a - @b, CASE WHEN ABS(@a - @b) > 0.01 THEN N'BLOQUANT' ELSE N'INFO' END);

    /* 3) Nombre de lignes par domaine (indicateurs annuels) */
    SELECT @a = COUNT(*) FROM stg_clean.indicator_value v
           JOIN stg_clean.indicator_catalog k ON k.LogicalCode = v.LogicalCode WHERE k.Domain = N'SS'
           AND v.SexCode = N'BTSX' AND v.AgeCode = N'ALL';
    SELECT @b = COUNT(*) FROM dw.FactSystemeSante;
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'RECONCILIATION', N'Écart lignes systèmes de santé (staging - DW)', @a - @b, CASE WHEN @a <> @b THEN N'BLOQUANT' ELSE N'INFO' END);

    SELECT @a = COUNT(*) FROM stg_clean.indicator_value v
           JOIN stg_clean.indicator_catalog k ON k.LogicalCode = v.LogicalCode WHERE k.Domain = N'SA';
    SELECT @b = COUNT(*) FROM dw.FactSanteAnnuelle WHERE CauseKey = -1;
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'RECONCILIATION', N'Écart lignes santé annuelle (staging - DW)', @a - @b, CASE WHEN @a <> @b THEN N'BLOQUANT' ELSE N'INFO' END);

    /* 4) Couvertures vaccinales dans [0 ; 100] */
    SELECT @a = COUNT(*) FROM dw.FactVaccination f JOIN dw.DimIndicator i ON i.IndicatorKey = f.IndicatorKey
           WHERE i.IndicatorCode = N'COVERAGE_PCT' AND (f.Valeur < 0 OR f.Valeur > 100);
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'RECONCILIATION', N'Couvertures hors [0-100]', @a, CASE WHEN @a > 0 THEN N'BLOQUANT' ELSE N'INFO' END);

    /* 5) Lignes sans population de référence (incidence non calculable) */
    SELECT @a = COUNT(*) FROM dw.FactEpidemie WHERE PopulationRef IS NULL;
    INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'RECONCILIATION', N'Lignes épidémies sans population', @a, CASE WHEN @a > 0 THEN N'AVERT' ELSE N'INFO' END);

    /* 6) Volumétrie des 5 faits */
    SELECT @a = COUNT(*) FROM dw.FactSanteAnnuelle; INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'DW', N'Lignes FactSanteAnnuelle', @a, N'INFO');
    SELECT @a = COUNT(*) FROM dw.FactEpidemie;      INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'DW', N'Lignes FactEpidemie', @a, N'INFO');
    SELECT @a = COUNT(*) FROM dw.FactVaccination;   INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'DW', N'Lignes FactVaccination', @a, N'INFO');
    SELECT @a = COUNT(*) FROM dw.FactSystemeSante;  INSERT etl.DQReport (SourceName, CheckName, CheckValue, Severity) VALUES (N'DW', N'Lignes FactSystemeSante', @a, N'INFO');

    SELECT @bloq = COUNT(*) FROM etl.DQReport WHERE RunDate >= @run AND Severity = N'BLOQUANT';
    DECLARE @st NVARCHAR(20) = CASE WHEN @bloq > 0 THEN N'ERREUR' ELSE N'OK' END;
    EXEC etl.usp_Log N'P04_CHECK', N'réconciliation', @bloq, @st, NULL, @run;
    IF @bloq > 0
        RAISERROR(N'Réconciliation : %d contrôle(s) bloquant(s). Voir etl.DQReport.', 16, 1, @bloq);
END
GO
