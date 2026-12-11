# Global Health Intelligence (GHI)

**Observatoire interactif Power BI pour l'exploration de la santé mondiale, du fardeau des maladies, de la vaccination, des ressources des systèmes de santé et de la prédiction de l'espérance de vie.**

> **Auteure :** Hajer Benghazi  
> **Dépôt GitHub :** [https://github.com/hajerbgh/projetDataAnalysis](https://github.com/hajerbgh/projetDataAnalysis)

---

## Présentation du projet

**Global Health Intelligence (GHI)** est un projet d'analyse de données et de Business Intelligence de bout en bout. Il rassemble des jeux de données publics de santé mondiale issus de sources internationales, les nettoie et les structure dans un entrepôt de données dimensionnel (Data Warehouse), puis les restitue à travers un tableau de bord Power BI interactif et un pipeline de Machine Learning.

Ce projet permet de comparer les pays et les régions de l'OMS, de suivre l'évolution des indicateurs dans le temps et d'identifier les disparités en matière de santé publique et d'infrastructures médicales.

---

## Points forts du projet

- **Pipeline de données multi-sources :** extraction automatisée en Python, staging et nettoyage sous SQL Server, orchestration via SSIS, entrepôt dimensionnel (`dw`) et data marts (`dm_*`).
- **Cinq domaines analytiques :** santé mondiale et mortalité, équipements et ressources de santé, maladies chroniques, vaccination, et prévisions par Machine Learning.
- **Modèle dimensionnel :** tables de faits dédiées par domaine reliées aux dimensions pays, date, indicateur, source et autres axes d'analyse.
- **Mesures DAX :** indicateurs clés de performance (espérance de vie, taux de mortalité, couverture vaccinale, ressources hospitalières, métriques de performance ML).
- **Rapport Power BI interactif :** filtres dynamiques (Région OMS, Groupe de revenu, Pays, Année, Indicateur), cartes KPI, classements, graphiques comparatifs et cartes géographiques.

---

## Aperçu du tableau de bord Power BI

Le rapport Power BI ([`GHI_Observatoire_v2.pbix`](GHI_Project/05_powerbi/GHI_Observatoire_v2.pbix)) s'articule autour des vues suivantes :

1. **Panorama santé mondiale — Repères globaux et disparités**  
   Espérance de vie, taux brut de mortalité, mortalité des moins de 5 ans par groupe de revenu et évolution temporelle par région OMS.
2. **Équipements — Ressources matérielles et humaines**  
   Lits d'hôpital pour 1 000 habitants, imagerie lourde (CT, IRM, radiothérapie, TEP), personnel médical/paramédical, répartition géographique et dépenses de santé par habitant.
3. **Maladies chroniques — Fardeau et facteurs de risque**  
   Probabilité de décès prématuré par MNT (30-70 ans), répartition des décès par grand groupe de causes, prévalence du tabagisme et de l'obésité, taux de suicide.
4. **Vaccination — Populations sous-vaccinées et rattrapage vaccinal**  
   Couverture vaccinale de routine (DTC1, DTC3, Rougeole), enfants zéro dose par région, évolution temporelle et couverture COVID-19 complète.
5. **Prévision — Facteurs associés à l'espérance de vie (Machine Learning)**  
   Évaluation du modèle *Gradient Boosting optimisé (M4)* (MAE, R², gain vs baseline), importance des variables (indice de couverture, dépenses de santé, médecins, PIB/hab.) et comparaison entre espérance de vie observée et prédite.

> **Remarque sur les cartes :** Power BI Desktop peut désactiver les visuels de carte par défaut. Pour les activer : **Fichier > Options et paramètres > Options > Global > Sécurité**.

---

## Sources de données

Le catalogue des indicateurs ([`indicator_catalog.csv`](GHI_Project/03_config/indicator_catalog.csv)) définit les codes logiques, unités, domaines, périodicités et règles d'agrégation.

| Source | Données utilisées | Fichiers bruts |
|---|---|---|
| **OMS — Global Health Observatory (GHO)** | Espérance de vie, mortalité, facteurs de risque, vaccination de routine, référentiel pays | `gho_values.csv`, `gho_countries.csv` |
| **Banque mondiale (WDI)** | Population, dépenses de santé, lits d'hôpital, personnel de santé, contexte économique | `wb_values.csv`, `wb_countries.csv` |
| **OMS — COVID-19** | Cas et décès déclarés | `who_covid.csv` |
| **Our World in Data (OWID)** | Vaccination COVID-19 | `owid_vacc.csv` |
| **OMS — FluNet** | Surveillance de la grippe | `flunet.csv` |
| **GHE (Global Health Estimates)** | Décès et taux de mortalité par cause | `ghe_deaths.csv` |
| **Pipeline ML du projet** | Prédictions d'espérance de vie, métriques des modèles, importance des variables | `ml_results.csv`, `ml_models.csv`, `ml_features.csv` |

Les fichiers CSV bruts se trouvent dans [`data/raw/`](data/raw/) et les scripts d'extraction dans [`extract_sources.py`](GHI_Project/02_python/extract_sources.py).

---

## Architecture des données

```mermaid
flowchart LR
    A[OMS GHO & FluNet] --> E[Extraction Python]
    B[Banque mondiale WDI] --> E
    C[OMS COVID-19] --> E
    D[Our World in Data] --> E
    F[Données mortalité GHE] --> E
    E --> G[Fichiers CSV bruts]
    G --> H[Staging SQL : stg_raw]
    H --> I[Nettoyage & Contrôle qualité : stg_clean]
    I --> J[Entrepôt dimensionnel : dw]
    J --> K[Data Marts : dm_*]
    K --> L[Modèle sémantique & Rapport Power BI]
    M[Pipeline ML Python] --> H
```

### Nettoyage et modélisation

- Le nettoyage est implémenté dans les procédures stockées SQL ([`04_etl_procedures.sql`](GHI_Project/01_sql/04_etl_procedures.sql)) et orchestré par SSIS ([`P03_Clean_Staging.dtsx`](GHI_Project/04_ssis/P03_Clean_Staging.dtsx)) : harmonisation des codes pays, normalisation du catalogue, conversion numérique, gestion des doublons, filtrage des valeurs invalides et journalisation de la qualité dans `etl.DQReport`.
- Le schéma de l'entrepôt est défini dans [`03_dw_schema.sql`](GHI_Project/01_sql/03_dw_schema.sql) et les vues exposées à Power BI dans [`05_datamarts.sql`](GHI_Project/01_sql/05_datamarts.sql).
- Les mesures DAX sont documentées dans [`Mesures_DAX.dax`](GHI_Project/05_powerbi/Mesures_DAX.dax).

---

## Structure du dépôt

```text
.
├── data/
│   ├── logs/                 # Journaux d'extraction et de résolution des indicateurs
│   ├── raw/                  # Jeux de données CSV bruts et résultats ML
│   └── tmp/                  # Fichiers temporaires d'extraction
├── GHI_Project/
│   ├── 01_sql/               # Base de données, staging, DW, ETL, data marts
│   ├── 02_python/            # Extraction des sources et pipeline Machine Learning
│   ├── 03_config/            # Catalogue des indicateurs et fichiers de configuration
│   ├── 04_ssis/              # Packages SSIS d'orchestration
│   ├── 05_powerbi/           # Fichiers PBIX, PBIP, modèle sémantique et mesures DAX
│   ├── 06_scripts/           # Scripts PowerShell d'installation et d'exécution
│   └── docs/                 # Documentation et rapport du projet
└── README.md
```

---

## Exécution et reproductibilité

### 1. Ouvrir le rapport Power BI
Ouvrir directement [`GHI_Observatoire_v2.pbix`](GHI_Project/05_powerbi/GHI_Observatoire_v2.pbix) dans **Power BI Desktop**.  
*(Le rafraîchissement des données nécessite une instance locale SQL Server configurée avec la base `GHI_DW`.)*

### 2. Reconstruire le pipeline complet (Windows)
Prérequis : **SQL Server + SSIS**, **SSMS**, **Python 3.10+** (dépendances dans [`requirements.txt`](GHI_Project/02_python/requirements.txt)), **ODBC Driver 17 for SQL Server**, et **Power BI Desktop**.

1. Exécuter [`setup_local.ps1`](GHI_Project/06_scripts/setup_local.ps1) en PowerShell (administrateur) pour créer les dossiers et installer les dépendances Python.
2. Dans SSMS (mode **SQLCMD**), exécuter [`00_install_all.sql`](GHI_Project/01_sql/00_install_all.sql) pour créer la base, les tables de staging, le Data Warehouse, les procédures ETL et les data marts.
3. Alimenter `data/raw/` via les scripts d'extraction Python ou les CSV fournis.
4. Exécuter les packages SSIS ([`P00_Master.dtsx`](GHI_Project/04_ssis/P00_Master.dtsx) ou [`run_ssis_all.ps1`](GHI_Project/06_scripts/run_ssis_all.ps1)).
5. Vérifier les chargements avec [`06_verification.sql`](GHI_Project/01_sql/06_verification.sql) puis actualiser le rapport Power BI.

---

**Fait par Hajer Benghazi**  
[https://github.com/hajerbgh/projetDataAnalysis](https://github.com/hajerbgh/projetDataAnalysis)
