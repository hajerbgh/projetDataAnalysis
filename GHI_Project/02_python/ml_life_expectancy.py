#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
GLOBAL HEALTH INTELLIGENCE — Data Science (appelé par SSIS P05)

Prédiction de l'espérance de vie à la naissance (pays × année) à partir
d'indicateurs publics lus dans le DW. Analyse ASSOCIATIVE, jamais causale.

Entrée  : dw.FactSanteAnnuelle, dw.FactSystemeSante, dw.FactVaccination (via ODBC)
          ou --csv-input (export CSV long ISO3,IncomeGroup,Yr,Code,Valeur) pour tester sans SQL Server
Sorties (dans --out, chargées dans STG_RAW puis dw.FactML par SSIS) :
  ml_models.csv    ModelCode,ModelName,ModelVersion,Algorithm,FeatureSet,TrainingPeriod,ValidationScheme
  ml_features.csv  FeatureCode,FeatureName,FeatureFamily,Unit,Definition,FeatureSet
  ml_results.csv   ISO3,Yr,ModelCode,FeatureCode,EvalSetCode,MetricCode,Value,Lower,Upper (format long)

Protocole (cahier de spécification) :
  Baselines B0 moyenne globale, B1 tendance par groupe de revenu (référence), B2 année précédente
  M1 Ridge, M2 Random Forest, M3 Gradient Boosting, M4 Gradient Boosting optimisé (jeu A)
  M3B Gradient Boosting jeu B (proxys de mortalité : plafond circulaire, présenté à part)
  Entraînement 2000–2016 (validation croisée temporelle), test pré-COVID 2017–2019,
  test COVID 2020+ (modèle ré-entraîné 2000–2019), validation hors pays (GroupKFold 5).
  Découpage aléatoire interdit.
"""
import argparse
import csv
import math
import os
import sys
import warnings

import numpy as np
import pandas as pd
from sklearn.compose import TransformedTargetRegressor  # noqa: F401  (disponible pour extensions)
from sklearn.ensemble import HistGradientBoostingRegressor, RandomForestRegressor
from sklearn.impute import SimpleImputer
from sklearn.inspection import permutation_importance
from sklearn.linear_model import LinearRegression, RidgeCV
from sklearn.metrics import mean_absolute_error, mean_squared_error, r2_score
from sklearn.model_selection import GridSearchCV, GroupKFold
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import StandardScaler

warnings.filterwarnings("ignore")
SEED = 42
TARGET = "LE_BIRTH"

FEATURES = {  # code -> (libellé, famille, unité, jeu)
    "LOG_GDP_PC_PPP": ("PIB/hab. PPA (log)", "Socio-économique", "log($ PPA)", "A"),
    "CHE_GDP":        ("Dépenses de santé (% PIB)", "Financement", "%", "A"),
    "LOG_CHE_PC":     ("Dépenses de santé par habitant (log)", "Financement", "log(US$)", "A"),
    "OOP_CHE":        ("Paiements directs (% dépenses de santé)", "Financement", "%", "A"),
    "UHC_SCI":        ("Indice de couverture des services", "Couverture", "0-100", "A"),
    "PHYS":           ("Médecins pour 1 000 hab.", "Ressources humaines", "‰", "A"),
    "NURSES":         ("Infirmiers/sages-femmes pour 1 000 hab.", "Ressources humaines", "‰", "A"),
    "BEDS":           ("Lits pour 1 000 hab.", "Ressources matérielles", "‰", "A"),
    "COV_DTP3":       ("Couverture DTC3", "Vaccination", "%", "A"),
    "COV_MCV1":       ("Couverture rougeole 1re dose", "Vaccination", "%", "A"),
    "TOBACCO":        ("Prévalence du tabagisme", "Facteurs de risque", "%", "A"),
    "ALCOHOL":        ("Alcool pur par habitant", "Facteurs de risque", "litres", "A"),
    "OBESITY":        ("Prévalence de l'obésité", "Facteurs de risque", "%", "A"),
    "U5MR":           ("Mortalité < 5 ans (proxy)", "Proxy de mortalité", "‰", "B"),
    "IMR":            ("Mortalité infantile (proxy)", "Proxy de mortalité", "‰", "B"),
    "ADULT_MORT":     ("Mortalité adulte (proxy)", "Proxy de mortalité", "‰", "B"),
    "NCD_PREM":       ("Décès prématuré MNT (proxy)", "Proxy de mortalité", "%", "B"),
}
SET_A = [k for k, v in FEATURES.items() if v[3] == "A"]
SET_B = SET_A + [k for k, v in FEATURES.items() if v[3] == "B"]

SQL = """
SELECT c.ISO3, c.IncomeGroup, d.Annee AS Yr, i.IndicatorCode AS Code, CAST(f.Valeur AS FLOAT) AS Valeur
FROM dw.FactSanteAnnuelle f
JOIN dw.DimCountry c ON c.CountryKey = f.CountryKey
JOIN dw.DimDate d ON d.DateKey = f.DateKey
JOIN dw.DimIndicator i ON i.IndicatorKey = f.IndicatorKey
JOIN dw.DimSex s ON s.SexKey = f.SexKey
JOIN dw.DimAge a ON a.AgeKey = f.AgeKey
WHERE f.CauseKey = -1 AND s.SexCode = 'BTSX' AND a.AgeCode = 'ALL'
  AND i.IndicatorCode IN ('LE_BIRTH','U5MR','IMR','ADULT_MORT','NCD_PREM','TOBACCO','ALCOHOL','OBESITY')
UNION ALL
SELECT c.ISO3, c.IncomeGroup, d.Annee, i.IndicatorCode, CAST(f.Valeur AS FLOAT)
FROM dw.FactSystemeSante f
JOIN dw.DimCountry c ON c.CountryKey = f.CountryKey
JOIN dw.DimDate d ON d.DateKey = f.DateKey
JOIN dw.DimIndicator i ON i.IndicatorKey = f.IndicatorKey
WHERE i.IndicatorCode IN ('GDP_PC_PPP','CHE_GDP','CHE_PC','OOP_CHE','UHC_SCI','PHYS','NURSES','BEDS')
UNION ALL
SELECT c.ISO3, c.IncomeGroup, d.Annee, 'COV_' + a.AntigenCode, CAST(f.Valeur AS FLOAT)
FROM dw.FactVaccination f
JOIN dw.DimCountry c ON c.CountryKey = f.CountryKey
JOIN dw.DimDate d ON d.DateKey = f.DateKey
JOIN dw.DimIndicator i ON i.IndicatorKey = f.IndicatorKey
JOIN dw.DimVaccineAntigen a ON a.AntigenKey = f.AntigenKey
WHERE i.IndicatorCode = 'COVERAGE_PCT' AND a.AntigenCode IN ('DTP3','MCV1')
"""


# ----------------------------------------------------------------------------- données
def load_long(args):
    if args.csv_input:
        return pd.read_csv(args.csv_input)
    import pyodbc  # import tardif : inutile en mode CSV
    with pyodbc.connect(args.conn) as cn:
        cur = cn.cursor()
        cur.execute(SQL)
        cols = [c[0] for c in cur.description]
        return pd.DataFrame.from_records(cur.fetchall(), columns=cols)


def build_dataset(long_df, ffill_limit=5):
    wide = long_df.pivot_table(index=["ISO3", "Yr"], columns="Code", values="Valeur", aggfunc="first").reset_index()
    inc = long_df.dropna(subset=["IncomeGroup"]).groupby("ISO3")["IncomeGroup"].first()
    wide["IncomeGroup"] = wide["ISO3"].map(inc).fillna("Inconnu")
    # grille complète pays × années pour permettre le report de dernière valeur
    years = range(2000, int(wide["Yr"].max()) + 1)
    grid = pd.MultiIndex.from_product([wide["ISO3"].unique(), years], names=["ISO3", "Yr"]).to_frame(index=False)
    df = grid.merge(wide, on=["ISO3", "Yr"], how="left")
    df["IncomeGroup"] = df["ISO3"].map(inc).fillna("Inconnu")
    for raw in ["GDP_PC_PPP", "CHE_PC"]:
        if raw in df:
            df["LOG_" + raw] = np.log(df[raw].where(df[raw] > 0))
    for f in SET_B:
        if f not in df:
            df[f] = np.nan
    if TARGET not in df:
        raise SystemExit("Cible LE_BIRTH absente du DW : vérifier le chargement GHO (WHOSIS_000001).")
    raw_obs = df[SET_B].notna()
    df = df.sort_values(["ISO3", "Yr"])
    # imputation limitée : report de la dernière valeur connue du pays (max 5 ans), puis valeur suivante (max 2 ans)
    df[SET_B] = df.groupby("ISO3")[SET_B].transform(lambda s: s.ffill(limit=ffill_limit).bfill(limit=2))
    df["_imputed_cells"] = (df[SET_B].notna() & ~raw_obs.values).sum(axis=1)
    df["LE_PREV"] = df.groupby("ISO3")[TARGET].shift(1)
    df = df[df[TARGET].notna()].reset_index(drop=True)
    return df, raw_obs


# ----------------------------------------------------------------------------- modèles
def ridge():
    return make_pipeline(SimpleImputer(strategy="median"), StandardScaler(), RidgeCV(alphas=np.logspace(-3, 3, 13)))


def rf():
    return make_pipeline(SimpleImputer(strategy="median"),
                         RandomForestRegressor(n_estimators=300, min_samples_leaf=2, n_jobs=-1, random_state=SEED))


def hgb(**kw):
    p = dict(max_iter=400, learning_rate=0.05, max_leaf_nodes=31, min_samples_leaf=20, random_state=SEED)
    p.update(kw)
    return HistGradientBoostingRegressor(**p)          # gère nativement les valeurs manquantes


def tuned_hgb(X, y, groups):
    grid = {"learning_rate": [0.03, 0.08], "max_leaf_nodes": [15, 31], "min_samples_leaf": [10, 30], "l2_regularization": [0.0, 1.0]}
    gs = GridSearchCV(hgb(), grid, cv=GroupKFold(n_splits=5), scoring="neg_mean_absolute_error", n_jobs=-1)
    gs.fit(X, y, groups=groups)
    return hgb(**gs.best_params_), gs.best_params_


MODELS = {  # code -> (nom, algorithme, jeu)
    "B0": ("B0 — Moyenne globale", "Baseline", "-"),
    "B1": ("B1 — Tendance par groupe de revenu", "Baseline (régression linéaire sur l'année)", "-"),
    "B2": ("B2 — Valeur de l'année précédente", "Baseline temporelle", "-"),
    "M1": ("M1 — Régression Ridge", "Ridge (sklearn RidgeCV)", "A"),
    "M2": ("M2 — Random Forest", "RandomForestRegressor", "A"),
    "M3": ("M3 — Gradient Boosting", "HistGradientBoostingRegressor", "A"),
    "M4": ("M4 — Gradient Boosting optimisé", "HistGradientBoostingRegressor + GridSearch (GroupKFold)", "A"),
    "M3B": ("M3B — Gradient Boosting jeu B (plafond, circulaire)", "HistGradientBoostingRegressor", "B"),
}


class Baselines:
    def fit(self, tr):
        self.mean = tr[TARGET].mean()
        self.trend = {}
        for g, d in tr.groupby("IncomeGroup"):
            if d["Yr"].nunique() > 1:
                self.trend[g] = LinearRegression().fit(d[["Yr"]], d[TARGET])
        self.glob = LinearRegression().fit(tr[["Yr"]], tr[TARGET])
        return self

    def predict(self, code, te):
        if code == "B0":
            return np.full(len(te), self.mean)
        b1 = np.array([self.trend.get(g, self.glob).predict(pd.DataFrame({"Yr": [y]}))[0]
                       for g, y in zip(te["IncomeGroup"], te["Yr"])])
        if code == "B1":
            return b1
        prev = te["LE_PREV"].to_numpy(dtype=float)
        return np.where(np.isnan(prev), b1, prev)       # B2, repli sur B1 si pas d'année précédente


def fit_predict(code, tr, te, best=None):
    if code.startswith("B"):
        return Baselines().fit(tr).predict(code, te)
    feats = SET_B if code == "M3B" else SET_A
    if code == "M1":
        m = ridge()
    elif code == "M2":
        m = rf()
    elif code == "M4":
        m = hgb(**(best or {}))
    else:
        m = hgb()
    m.fit(tr[feats], tr[TARGET])
    return m.predict(te[feats])


def metrics(y, p, rng):
    err = p - y
    mae = mean_absolute_error(y, p)
    boot = [np.mean(np.abs(rng.choice(err, size=len(err), replace=True))) for _ in range(200)] if len(err) > 1 else [mae]
    return {
        "MAE": (mae, np.percentile(boot, 2.5), np.percentile(boot, 97.5)),
        "RMSE": (math.sqrt(mean_squared_error(y, p)), None, None),
        "R2": (r2_score(y, p) if len(y) > 1 else float("nan"), None, None),
        "MAPE": (float(np.mean(np.abs(err) / y) * 100), None, None),
        "PCT_WITHIN_1Y": (float(np.mean(np.abs(err) <= 1) * 100), None, None),
        "N_OBS": (len(y), None, None),
    }


# ----------------------------------------------------------------------------- main
def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--conn", default="Driver={ODBC Driver 17 for SQL Server};Server=localhost;Database=GHI_DW;Trusted_Connection=yes;")
    ap.add_argument("--csv-input", default="", help="test sans SQL Server : CSV long ISO3,IncomeGroup,Yr,Code,Valeur")
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    rng = np.random.default_rng(SEED)

    long_df = load_long(a)
    print(f"Lignes lues : {len(long_df)}")
    df, raw_obs = build_dataset(long_df)
    print(f"Dataset ML : {len(df)} pays-années, {df['ISO3'].nunique()} pays, {int(df['Yr'].min())}-{int(df['Yr'].max())}")

    out = []  # ISO3,Yr,Model,Feature,EvalSet,Metric,Value,Lower,Upper
    add = lambda iso, yr, mo, fe, ev, me, v, lo=None, hi=None: out.append([iso, yr, mo, fe, ev, me, v, lo, hi])  # noqa: E731

    # -- taille et couverture du dataset (KPI 6-12)
    add("", "", "NA", "NA", "NA", "N_OBS", len(df))
    add("", "", "NA", "NA", "NA", "N_COUNTRIES", df["ISO3"].nunique())
    add("", "", "NA", "NA", "NA", "PCT_IMPUTED", 100.0 * df["_imputed_cells"].sum() / (len(df) * len(SET_B)))

    # -- profils pays : valeurs observées des variables (non imputées) + cible
    prof = df[["ISO3", "Yr", TARGET] + SET_B].copy()
    for _, r in prof.iterrows():
        add(r["ISO3"], int(r["Yr"]), "NA", "NA", "NA", "LE_ACTUAL", r[TARGET])
    obs_wide = long_df.pivot_table(index=["ISO3", "Yr"], columns="Code", values="Valeur", aggfunc="first")
    for f in SET_B:
        src = f.replace("LOG_", "") if f.startswith("LOG_") else f
        if src in obs_wide:
            s = obs_wide[src].dropna()
            for (iso, yr), v in s.items():
                if yr >= 2000:
                    if f.startswith("LOG_"):
                        if v <= 0:
                            continue
                        v = math.log(v)
                    add(iso, int(yr), "NA", f, "NA", "FEATURE_VALUE", v)

    train = df[(df.Yr >= 2000) & (df.Yr <= 2016)]
    pre = df[(df.Yr >= 2017) & (df.Yr <= 2019)]
    upto19 = df[(df.Yr >= 2000) & (df.Yr <= 2019)]
    covid = df[df.Yr >= 2020]

    best, best_params = None, {}
    if len(train) > 50:
        _, best_params = tuned_hgb(train[SET_A], train[TARGET], train["ISO3"])
        best = best_params
        print(f"M4 meilleurs hyperparamètres : {best_params}")

    eval_mae = {}

    def evaluate(code, evalset, tr, te, keep_pred=True):
        if len(te) == 0 or len(tr) == 0:
            return
        p = fit_predict(code, tr, te, best)
        y = te[TARGET].to_numpy(dtype=float)
        m = metrics(y, p, rng)
        eval_mae[(code, evalset)] = m["MAE"][0]
        for k, (v, lo, hi) in m.items():
            add("", "", code, "NA", evalset, k, v, lo, hi)
        add("", "", code, "NA", evalset, "N_COUNTRIES", te["ISO3"].nunique())
        if keep_pred:
            for iso, yr, yy, pp in zip(te["ISO3"], te["Yr"], y, p):
                add(iso, int(yr), code, "NA", evalset, "LE_ACTUAL", yy)
                add(iso, int(yr), code, "NA", evalset, "LE_PREDICTED", pp)
                add(iso, int(yr), code, "NA", evalset, "PRED_ERROR", pp - yy)
                add(iso, int(yr), code, "NA", evalset, "ABS_ERROR", abs(pp - yy))

    for code in MODELS:
        print(f"  évaluation {code}")
        # validation croisée temporelle (fenêtre croissante) sur 2000-2016
        ys, ps = [], []
        for t in (2009, 2011, 2013, 2015):
            tr, va = train[train.Yr < t], train[(train.Yr >= t) & (train.Yr <= t + 1)]
            if len(tr) and len(va):
                ps.append(fit_predict(code, tr, va, best)); ys.append(va[TARGET].to_numpy(dtype=float))
        if ys:
            y, p = np.concatenate(ys), np.concatenate(ps)
            m = metrics(y, p, rng)
            eval_mae[(code, "TRAIN_CV")] = m["MAE"][0]
            for k, (v, lo, hi) in m.items():
                add("", "", code, "NA", "TRAIN_CV", k, v, lo, hi)
        evaluate(code, "TEST_PRECOVID", train, pre)
        evaluate(code, "TEST_COVID", upto19, covid)
        # hors pays : prédictions hors échantillon par groupes de pays (B2 exclu : utilise la cible du pays)
        if code != "B2" and upto19["ISO3"].nunique() >= 5:
            oof = np.full(len(upto19), np.nan)
            for tri, tei in GroupKFold(n_splits=5).split(upto19, groups=upto19["ISO3"]):
                oof[tei] = fit_predict(code, upto19.iloc[tri], upto19.iloc[tei], best)
            y = upto19[TARGET].to_numpy(dtype=float)
            m = metrics(y, oof, rng)
            eval_mae[(code, "OOC_GROUP5")] = m["MAE"][0]
            for k, (v, lo, hi) in m.items():
                add("", "", code, "NA", "OOC_GROUP5", k, v, lo, hi)
            if code in ("B1", "M4"):
                for iso, yr, yy, pp in zip(upto19["ISO3"], upto19["Yr"], y, oof):
                    add(iso, int(yr), code, "NA", "OOC_GROUP5", "LE_ACTUAL", yy)
                    add(iso, int(yr), code, "NA", "OOC_GROUP5", "LE_PREDICTED", pp)
                    add(iso, int(yr), code, "NA", "OOC_GROUP5", "PRED_ERROR", pp - yy)
                    add(iso, int(yr), code, "NA", "OOC_GROUP5", "ABS_ERROR", abs(pp - yy))

    # gain par rapport à la baseline B1 (critère principal)
    for (code, ev), mae in list(eval_mae.items()):
        base = eval_mae.get(("B1", ev))
        if base and base > 0:
            add("", "", code, "NA", ev, "GAIN_VS_B1", (1 - mae / base) * 100)

    # importance par permutation (M4 et M2, test pré-COVID)
    if len(pre) and len(train):
        for code in ("M4", "M2"):
            m = hgb(**best) if code == "M4" else rf()
            m.fit(train[SET_A], train[TARGET])
            pi = permutation_importance(m, pre[SET_A], pre[TARGET], n_repeats=10, random_state=SEED,
                                        scoring="neg_mean_absolute_error", n_jobs=-1)
            order = np.argsort(-pi.importances_mean)
            for rank, j in enumerate(order, start=1):
                f = SET_A[j]
                mean, sd = pi.importances_mean[j], pi.importances_std[j]
                add("", "", code, f, "TEST_PRECOVID", "IMPORTANCE", mean, mean - 1.96 * sd, mean + 1.96 * sd)
                add("", "", code, f, "TEST_PRECOVID", "IMPORTANCE_RANK", rank)

    # ---------------------------------------------------------------- écriture
    def w(name, header, rows):
        with open(os.path.join(a.out, name), "w", encoding="utf-8", newline="") as fh:
            cw = csv.writer(fh, lineterminator="\n")
            cw.writerow(header)
            for r in rows:
                cw.writerow(["" if (x is None or (isinstance(x, float) and (math.isnan(x) or math.isinf(x))))
                             else (f"{x:.10g}" if isinstance(x, float) else x) for x in r])
        print(f"  -> {name} : {len(rows)} lignes")

    tuned = ", ".join(f"{k}={v}" for k, v in best_params.items())
    w("ml_models.csv", ["ModelCode", "ModelName", "ModelVersion", "Algorithm", "FeatureSet", "TrainingPeriod", "ValidationScheme"],
      [[k, v[0], "1.0", v[1] + (f" ({tuned})" if k == "M4" and tuned else ""), v[2], "2000-2016 (2000-2019 pour le test COVID)",
        "CV temporelle ; test 2017-2019 ; test 2020+ ; GroupKFold(5) par pays"] for k, v in MODELS.items()])
    w("ml_features.csv", ["FeatureCode", "FeatureName", "FeatureFamily", "Unit", "Definition", "FeatureSet"],
      [[k, v[0], v[1], v[2], v[0] + (" — variable circulaire (jeu B uniquement)" if v[3] == "B" else ""), v[3]]
       for k, v in FEATURES.items()])
    w("ml_results.csv", ["ISO3", "Yr", "ModelCode", "FeatureCode", "EvalSetCode", "MetricCode", "Value", "Lower", "Upper"], out)
    print("Terminé. Rappel : ces résultats décrivent des associations, pas des effets causaux.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
