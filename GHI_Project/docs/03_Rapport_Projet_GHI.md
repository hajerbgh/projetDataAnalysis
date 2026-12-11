# Global Health Intelligence
## Mini-rapport du tableau de bord Power BI

**Réalisé par :** À compléter  
**Sujet :** Analyse et suivi d'indicateurs mondiaux de santé  
**Livrable Power BI :** [GHI_Observatoire_v2.pbix](../05_powerbi/GHI_Observatoire_v2.pbix)

### 1. Objectif du projet

Global Health Intelligence (GHI) est un observatoire interactif consacré à la comparaison de la situation sanitaire des pays. Le tableau de bord rassemble des indicateurs de santé, de mortalité, d'épidémies, de vaccination et de capacité des systèmes de santé. Il permet d'explorer les écarts entre pays et régions, de suivre les évolutions dans le temps et d'identifier des domaines où les ressources ou la couverture sanitaire paraissent plus faibles.

Le public visé est un utilisateur qui doit comparer des territoires ou suivre des indicateurs pour éclairer une décision de santé publique. Le rapport répond notamment à ces questions : comment évoluent l'espérance de vie et la mortalité? Quelles différences observe-t-on entre régions et groupes de revenu? Comment suivent les vagues épidémiques et les couvertures vaccinales? Les pays disposent-ils de ressources sanitaires comparables?

Les résultats sont descriptifs. Ils servent à explorer des associations et des tendances; ils ne démontrent pas, à eux seuls, qu'un facteur cause un résultat sanitaire.

<div style="page-break-after: always;"></div>

### 2. Sources et jeux de données

Les fichiers bruts utilisés ou prévus par le pipeline sont conservés dans le dossier `data/raw`. Le catalogue [indicator_catalog.csv](../03_config/indicator_catalog.csv) décrit les codes, libellés, unités, périodicités et règles d'agrégation des indicateurs.

| Source | Données utilisées | Fichier principal |
|---|---|---|
| OMS, Global Health Observatory (GHO) | Espérance de vie, mortalité, facteurs de risque, vaccination de routine, rougeole et référentiel pays | `gho_values.csv`, `gho_countries.csv` |
| Banque mondiale, World Development Indicators | Population, mortalité, dépenses de santé, lits et personnel médical, ainsi que contexte économique | `wb_values.csv`, `wb_countries.csv` |
| OMS, données COVID-19 | Cas et décès déclarés par pays et date | `who_covid.csv` |
| Our World in Data (OWID) | Doses COVID-19, personnes vaccinées et vaccination complète | `owid_vacc.csv` |
| OMS, FluNet | Spécimens analysés et positifs pour la grippe | `flunet.csv` |
| Données de mortalité par cause (GHE) | Décès et taux standardisés, si le fichier source est fourni | `ghe_deaths.csv` |
| Modèles Python du projet | Prédictions d'espérance de vie, erreurs, métriques et importance des variables | `ml_results.csv`, `ml_models.csv`, `ml_features.csv` |

Les extractions automatisées sont définies dans [extract_sources.py](../02_python/extract_sources.py). Les données de mortalité GHE sont traitées comme un fichier manuel optionnel. Le fichier `sources_manifest.csv` sert à consigner la provenance et la date d'extraction; il faut le compléter avant remise si toutes les sources utilisées ne sont pas représentées dans le manifeste actuel.

<div style="page-break-after: always;"></div>

### 3. Préparation et nettoyage des données

Le flux de données est : **sources CSV/API → staging brut (`stg_raw`) → staging nettoyé (`stg_clean`) → entrepôt dimensionnel (`dw`) → vues analytiques (`dm_*`) → Power BI**. Le package SSIS `P03_Clean_Staging.dtsx` appelle les procédures SQL de nettoyage; leur code se trouve dans [04_etl_procedures.sql](../01_sql/04_etl_procedures.sql#L112-L488).

Le nettoyage comprend notamment :

- normalisation des codes et libellés et dédoublonnage du catalogue;
- rapprochement des référentiels pays OMS et Banque mondiale, avec exclusion des agrégats régionaux;
- conversion des valeurs textuelles en nombres, harmonisation des codes sexe/âge et rejet des valeurs manquantes ou non numériques;
- suppression des valeurs négatives et des pourcentages supérieurs à 100 pour les indicateurs concernés;
- conversion des dates et agrégation hebdomadaire des données COVID, grippe et vaccination;
- contrôle des doublons, des périodes, de la couverture et de certaines incohérences, consignées dans `etl.DQReport`.

Le nettoyage principal est donc réalisé dans SQL/SSIS, pas dans Power Query. Power Query importe les vues SQL et ajoute quelques colonnes dérivées pour l'analyse ou l'affichage, par exemple une saison, une année-mois ou un niveau de couverture ([model.bim](../05_powerbi/GHI_Observatoire.SemanticModel/model.bim)). Les valeurs manquantes sont généralement conservées comme manquantes ou écartées selon la règle de la source; elles ne doivent pas être interprétées automatiquement comme des zéros.

<div style="page-break-after: always;"></div>

### 4. Modèle de données et indicateurs

L'entrepôt suit un modèle dimensionnel avec cinq tables de faits, chacune destinée à un domaine : santé annuelle et mortalité, épidémies, vaccination, systèmes de santé et résultats de modélisation. Elles sont reliées à des dimensions telles que pays, date, indicateur, source, maladie, cause, sexe, âge, vaccin ou modèle. Les vues de consommation Power BI sont définies dans [05_datamarts.sql](../01_sql/05_datamarts.sql).

Le fichier [Mesures_DAX.dax](../05_powerbi/Mesures_DAX.dax) regroupe 94 mesures du rapport. Les mesures de base calculent des sommes et des moyennes pondérées; les autres appliquent des filtres d'indicateur et de période. Parmi les KPI construits :

- **Santé :** espérance de vie, espérance de vie en bonne santé, mortalité des moins de cinq ans, variation annuelle et écart à la médiane régionale;
- **Maladies chroniques :** décès par cause, part des décès dus aux maladies non transmissibles, facteurs de risque et écart à la trajectoire ODD 3.4;
- **Épidémies :** cas et décès, incidence, positivité influenza, moyenne mobile, pic et durée d'une vague;
- **Vaccination :** couverture, évolution annuelle, doses COVID-19 et pays sous une cible;
- **Ressources :** lits, médecins, infirmiers, dépenses de santé et équipements d'imagerie;
- **Prévision :** espérance de vie prédite, MAE, RMSE, R² et importance des variables.

Les mesures réagissent au contexte de filtre du rapport : sélectionner un pays, une région, une année ou un indicateur recalcule les KPI compatibles avec cette sélection.

<div style="page-break-after: always;"></div>

### 5. Pages, visuels et remise

Le rapport est organisé en six thèmes déclarés : **Panorama santé mondiale**, **Maladies chroniques et fardeau**, **Épidémies et vagues**, **Vaccination et immunité**, **Systèmes de santé et résilience**, **Profils pays et prévision**. La capture du PBIX confirme une page sur les ressources matérielles et humaines : segments Région OMS, groupe de revenu, pays, année et indicateur; cartes KPI (lits, imagerie, radiothérapie, personnel médical); comparaison par groupe de revenu; classement des pays et visuel cartographique. Les mesures permettent aussi des courbes temporelles, classements et comparaisons selon le thème.

**Interaction et limites à vérifier avant la soutenance :** les segments filtrent les visuels de la page. La carte peut être masquée si les visuels Carte/Carte remplie sont désactivés dans les options de sécurité de Power BI; l'activer dans **Fichier > Options et paramètres > Options > Global > Sécurité**. La définition PBIP présente dans le dossier déclare les six pages, mais ses conteneurs de visuels sont vides; il faut donc ouvrir et valider le fichier [GHI_Observatoire_v2.pbix](../05_powerbi/GHI_Observatoire_v2.pbix), qui est le livrable à présenter. Vérifier également l'actualisation SQL et compléter le manifeste des sources.

**Livrables du projet :** le rapport Power BI `.pbix`, les datasets CSV dans `data/raw`, le catalogue d'indicateurs, les scripts Python, les packages SSIS et les scripts SQL d'installation, de nettoyage, de modélisation et de contrôle.