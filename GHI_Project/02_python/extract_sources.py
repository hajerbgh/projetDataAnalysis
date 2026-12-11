#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
GLOBAL HEALTH INTELLIGENCE — Extraction des sources (appelé par SSIS P01)

Produit dans --out (dossier "raw") des CSV au format FIXE attendu par STG_RAW :
UTF-8 sans BOM, séparateur virgule, fin de ligne LF, 1re ligne = en-tête.

  indicator_catalog.csv  copie du catalogue (03_config)
  gho_countries.csv      référentiel pays OMS (ISO3 + région OMS)
  wb_countries.csv       référentiel pays Banque mondiale (ISO2/ISO3, région, revenu)
  gho_values.csv         indicateurs GHO (catalogue Source=GHO)
  wb_values.csv          indicateurs WDI (catalogue Source=WB)
  who_covid.csv          COVID-19 cas/décès hebdomadaires (OMS)
  owid_vacc.csv          vaccination COVID-19 (Our World in Data)
  flunet.csv             surveillance grippe (FluNet)
  ghe_deaths.csv         décès par cause (fichier manuel optionnel)
  sources_manifest.csv   traçabilité (URL, date, lignes, statut)

Surcharge manuelle : si un fichier du même nom existe dans --manual
(ex. flunet.csv téléchargé depuis le portail FluNet), il est utilisé à la place
du téléchargement (utile sans Internet ou si une URL a changé).

Usage :
  python extract_sources.py --out C:\\GHI\\data\\raw --catalog C:\\GHI\\GHI_Project\\03_config\\indicator_catalog.csv
                            --manual C:\\GHI\\data\\manual [--start-year 1990]
Code retour : 0 = OK (éventuellement avec avertissements), 1 = échec critique.
"""
import argparse
import csv
import datetime as dt
import io
import json
import logging
import math
import os
import shutil
import sys
import time

try:
    import requests
    from requests.adapters import HTTPAdapter
    from urllib3.util.retry import Retry
    import pandas as pd
except ImportError as exc:  # message clair dans le journal SSIS
    print(f"ERREUR : module Python manquant ({exc}). Lancer : pip install -r requirements.txt", file=sys.stderr)
    sys.exit(1)

GHO_BASE = "https://ghoapi.azureedge.net/api"
WB_BASE = "https://api.worldbank.org/v2"
WHO_COVID_URLS = [
    "https://srhdpeuwpubsa.blob.core.windows.net/whdh/COVID/WHO-COVID-19-global-data.csv",
    "https://covid19.who.int/WHO-COVID-19-global-data.csv",
]
OWID_URLS = [
    "https://catalog.ourworldindata.org/garden/covid/latest/compact/compact.csv",
    "https://covid.ourworldindata.org/data/owid-covid-data.csv",
    "https://raw.githubusercontent.com/owid/covid-19-data/master/public/data/vaccinations/vaccinations.csv",
]
FLUNET_URLS = [
    "https://xmart-api-public.who.int/FLUMART/VIW_FNT?$format=csv",
]
TIMEOUT = 180
LOG = logging.getLogger("ghi.extract")
MANIFEST = []


# ----------------------------------------------------------------------------- utilitaires
def session():
    s = requests.Session()
    retry = Retry(total=4, backoff_factor=2, status_forcelist=(429, 500, 502, 503, 504),
                  allowed_methods=frozenset(["GET"]))
    s.mount("https://", HTTPAdapter(max_retries=retry))
    s.headers.update({"User-Agent": "GHI-Observatoire-ETL/1.0 (projet academique)"})
    return s


def fmt(v):
    """Valeur -> texte CSV neutre (point décimal, vide si manquant)."""
    if v is None:
        return ""
    if isinstance(v, float):
        if math.isnan(v) or math.isinf(v):
            return ""
        return f"{v:.10g}"
    s = str(v).strip()
    return "" if s.lower() in ("nan", "none", "null") else s


def write_csv(path, header, rows):
    n = 0
    with open(path, "w", encoding="utf-8", newline="") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(header)
        for r in rows:
            w.writerow([fmt(x) for x in r])
            n += 1
    LOG.info("  -> %s : %d lignes", os.path.basename(path), n)
    return n


def manifest(code, org, dataset, url, rows, status, version=""):
    MANIFEST.append([code, org, dataset, url, version or dt.date.today().isoformat(),
                     dt.date.today().isoformat(), rows, status])


def manual_file(manual_dir, name):
    if manual_dir:
        p = os.path.join(manual_dir, name)
        if os.path.isfile(p):
            return p
    return None


def pick(cols, *candidates):
    """Retourne le nom de colonne réel correspondant (insensible à la casse)."""
    low = {c.lower(): c for c in cols}
    for c in candidates:
        if c.lower() in low:
            return low[c.lower()]
    return None


def project(df, cols):
    """Lignes dans l'ordre de cols ; colonne absente (None) -> vide."""
    present = [k for k in cols if k]
    for t in df[present].itertuples(index=False, name=None):
        d = dict(zip(present, t))
        yield [d[k] if k else "" for k in cols]


def download_csv(sess, urls, dest):
    last = None
    for url in urls:
        try:
            LOG.info("  téléchargement %s", url)
            with sess.get(url, timeout=TIMEOUT, stream=True) as r:
                r.raise_for_status()
                with open(dest, "wb") as f:
                    for chunk in r.iter_content(1 << 20):
                        f.write(chunk)
            if os.path.getsize(dest) > 100:
                return url
        except Exception as exc:  # noqa: BLE001
            last = exc
            LOG.warning("  échec %s : %s", url, exc)
    raise RuntimeError(f"aucune URL disponible ({last})")


# ----------------------------------------------------------------------------- catalogue
def load_catalog(path):
    with open(path, encoding="utf-8-sig", newline="") as f:
        first = f.readline()
        f.seek(0)
        delim = ";" if first.count(";") > first.count(",") else ","   # CSV ré-enregistré par Excel FR
        rows = list(csv.DictReader(f, delimiter=delim))
    return [{k.strip(): (v or "").strip() for k, v in r.items() if k} for r in rows]


# ----------------------------------------------------------------------------- pays
def extract_countries(sess, out, manual_dir):
    ok = 0
    # OMS
    try:
        mf = manual_file(manual_dir, "gho_countries.csv")
        if mf:
            shutil.copyfile(mf, os.path.join(out, "gho_countries.csv")); n = -1
        else:
            r = sess.get(f"{GHO_BASE}/DIMENSION/COUNTRY/DimensionValues", timeout=TIMEOUT)
            r.raise_for_status()
            vals = r.json().get("value", [])
            n = write_csv(os.path.join(out, "gho_countries.csv"), ["Code", "Title", "ParentCode", "ParentTitle"],
                          [[v.get("Code"), v.get("Title"), v.get("ParentCode"), v.get("ParentTitle")] for v in vals])
        manifest("GHO_COUNTRIES", "OMS", "Dimension COUNTRY (GHO)", f"{GHO_BASE}/DIMENSION/COUNTRY/DimensionValues", n, "OK")
        ok += 1
    except Exception as exc:  # noqa: BLE001
        LOG.error("Pays OMS : %s", exc)
        write_csv(os.path.join(out, "gho_countries.csv"), ["Code", "Title", "ParentCode", "ParentTitle"], [])
        manifest("GHO_COUNTRIES", "OMS", "Dimension COUNTRY (GHO)", GHO_BASE, 0, f"ERREUR {exc}")
    # Banque mondiale
    try:
        mf = manual_file(manual_dir, "wb_countries.csv")
        if mf:
            shutil.copyfile(mf, os.path.join(out, "wb_countries.csv")); n = -1
        else:
            r = sess.get(f"{WB_BASE}/country", params={"format": "json", "per_page": 400}, timeout=TIMEOUT)
            r.raise_for_status()
            data = r.json()[1]
            rows = [[c.get("id"), c.get("iso2Code"), c.get("name"),
                     (c.get("region") or {}).get("value"), (c.get("incomeLevel") or {}).get("value")] for c in data]
            n = write_csv(os.path.join(out, "wb_countries.csv"), ["ISO3", "ISO2", "Name", "Region", "IncomeLevel"], rows)
        manifest("WB_COUNTRIES", "Banque mondiale", "Liste des pays (API v2)", f"{WB_BASE}/country", n, "OK")
        ok += 1
    except Exception as exc:  # noqa: BLE001
        LOG.error("Pays Banque mondiale : %s", exc)
        write_csv(os.path.join(out, "wb_countries.csv"), ["ISO3", "ISO2", "Name", "Region", "IncomeLevel"], [])
        manifest("WB_COUNTRIES", "Banque mondiale", "Liste des pays", WB_BASE, 0, f"ERREUR {exc}")
    return ok


# ----------------------------------------------------------------------------- GHO
def gho_resolve(sess, code, keyword):
    """Vérifie le code ; sinon cherche par mots-clés (tous requis, 'total' préféré)."""
    if code:
        r = sess.get(f"{GHO_BASE}/Indicator", params={"$filter": f"IndicatorCode eq '{code}'"}, timeout=TIMEOUT)
        if r.ok and r.json().get("value"):
            return code, r.json()["value"][0].get("IndicatorName", "")
    if not keyword:
        return None, None
    terms = [t.strip().lower() for t in keyword.split("|") if t.strip()]
    first = terms[0].replace("'", "''")
    r = sess.get(f"{GHO_BASE}/Indicator", params={"$filter": f"contains(tolower(IndicatorName),'{first}')"},
                 timeout=TIMEOUT)
    r.raise_for_status()
    cands = [v for v in r.json().get("value", []) if all(t in v.get("IndicatorName", "").lower() for t in terms)]
    if not cands:
        return None, None
    cands.sort(key=lambda v: (0 if "total" in v["IndicatorName"].lower() else 1, len(v["IndicatorName"])))
    return cands[0]["IndicatorCode"], cands[0]["IndicatorName"]


def gho_fetch(sess, code, start_year):
    url = f"{GHO_BASE}/{code}"
    out = []
    while url:
        r = sess.get(url, timeout=TIMEOUT)
        r.raise_for_status()
        js = r.json()
        out.extend(js.get("value", []))
        url = js.get("@odata.nextLink")
    return [v for v in out if (v.get("SpatialDimType") or "").upper() == "COUNTRY"
            and str(v.get("TimeDim") or "0")[:4].isdigit() and int(str(v.get("TimeDim"))[:4]) >= start_year]


def extract_gho(sess, out, catalog, start_year, manual_dir):
    header = ["LogicalCode", "SourceCode", "SpatialDimType", "ISO3", "Yr", "Dim1", "Dim2", "Dim3", "Value", "Low", "High"]
    mf = manual_file(manual_dir, "gho_values.csv")
    if mf:
        shutil.copyfile(mf, os.path.join(out, "gho_values.csv"))
        manifest("GHO", "OMS", "Global Health Observatory (fichier manuel)", mf, -1, "OK")
        return 1
    rows, resolution, ok = [], [], 0
    for item in [c for c in catalog if c["Source"].strip().upper() == "GHO"]:
        logical = item["LogicalCode"].strip()
        try:
            code, name = gho_resolve(sess, item["SourceCode"].strip(), item["SearchKeyword"].strip())
            if not code:
                LOG.warning("GHO %s : code introuvable (mots-clés '%s')", logical, item["SearchKeyword"])
                resolution.append([logical, item["SourceCode"], "", "", "INTROUVABLE"])
                continue
            vals = gho_fetch(sess, code, start_year)
            for v in vals:
                rows.append([logical, code, v.get("SpatialDimType"), v.get("SpatialDim"), v.get("TimeDim"),
                             v.get("Dim1"), v.get("Dim2"), v.get("Dim3"),
                             v.get("NumericValue"), v.get("Low"), v.get("High")])
            LOG.info("GHO %-14s <- %-22s %6d lignes  (%s)", logical, code, len(vals), name)
            resolution.append([logical, item["SourceCode"], code, name, f"OK {len(vals)}"])
            ok += 1
            time.sleep(0.3)
        except Exception as exc:  # noqa: BLE001
            LOG.error("GHO %s : %s", logical, exc)
            resolution.append([logical, item["SourceCode"], "", "", f"ERREUR {exc}"])
    n = write_csv(os.path.join(out, "gho_values.csv"), header, rows)
    write_csv(os.path.join(out, "..", "logs", "gho_indicator_resolution.csv"),
              ["LogicalCode", "CodeCatalogue", "CodeUtilise", "NomOMS", "Statut"], resolution)
    manifest("GHO", "OMS", "Global Health Observatory (API OData)", GHO_BASE, n, f"OK {ok} indicateurs")
    return ok


# ----------------------------------------------------------------------------- Banque mondiale
def extract_wb(sess, out, catalog, start_year, manual_dir):
    header = ["LogicalCode", "SourceCode", "ISO3", "Yr", "Value"]
    mf = manual_file(manual_dir, "wb_values.csv")
    if mf:
        shutil.copyfile(mf, os.path.join(out, "wb_values.csv"))
        manifest("WB", "Banque mondiale", "WDI (fichier manuel)", mf, -1, "OK")
        return 1
    rows, ok = [], 0
    end_year = dt.date.today().year
    for item in [c for c in catalog if c["Source"].strip().upper() == "WB"]:
        logical, code = item["LogicalCode"].strip(), item["SourceCode"].strip()
        try:
            page, pages, cnt = 1, 1, 0
            while page <= pages:
                r = sess.get(f"{WB_BASE}/country/all/indicator/{code}",
                             params={"format": "json", "per_page": 20000, "date": f"{start_year}:{end_year}", "page": page},
                             timeout=TIMEOUT)
                r.raise_for_status()
                js = r.json()
                if not isinstance(js, list) or len(js) < 2 or js[1] is None:
                    raise RuntimeError(f"réponse inattendue : {str(js)[:200]}")
                pages = int(js[0].get("pages", 1))
                for d in js[1]:
                    iso3 = d.get("countryiso3code")
                    if iso3 and d.get("value") is not None:
                        rows.append([logical, code, iso3, d.get("date"), d.get("value")])
                        cnt += 1
                page += 1
            LOG.info("WB  %-14s <- %-22s %6d lignes", logical, code, cnt)
            ok += 1
        except Exception as exc:  # noqa: BLE001
            LOG.error("WB %s (%s) : %s", logical, code, exc)
    n = write_csv(os.path.join(out, "wb_values.csv"), header, rows)
    manifest("WB", "Banque mondiale", "World Development Indicators (API v2)", WB_BASE, n, f"OK {ok} indicateurs")
    return ok


# ----------------------------------------------------------------------------- COVID OMS
def extract_who_covid(sess, out, manual_dir, tmp):
    header = ["DateReported", "ISO2", "CountryName", "WHORegion", "NewCases", "CumCases", "NewDeaths", "CumDeaths"]
    try:
        src = manual_file(manual_dir, "who_covid_source.csv")
        url = src or download_csv(sess, WHO_COVID_URLS, os.path.join(tmp, "who_covid_source.csv"))
        src = src or os.path.join(tmp, "who_covid_source.csv")
        df = pd.read_csv(src, dtype=str, keep_default_na=False)   # 'NA' = Namibie, ne pas convertir !
        c = df.columns
        cols = [pick(c, "Date_reported"), pick(c, "Country_code"), pick(c, "Country"), pick(c, "WHO_region"),
                pick(c, "New_cases"), pick(c, "Cumulative_cases"), pick(c, "New_deaths"), pick(c, "Cumulative_deaths")]
        if None in cols[:2]:
            raise RuntimeError(f"colonnes inattendues : {list(c)[:12]}")
        df[cols[0]] = df[cols[0]].str.slice(0, 10)
        rows = project(df, cols)
        n = write_csv(os.path.join(out, "who_covid.csv"), header, rows)
        manifest("WHO_COVID", "OMS", "COVID-19 cas et décès déclarés", url, n, "OK")
        return 1
    except Exception as exc:  # noqa: BLE001
        LOG.error("COVID OMS : %s", exc)
        write_csv(os.path.join(out, "who_covid.csv"), header, [])
        manifest("WHO_COVID", "OMS", "COVID-19 cas et décès déclarés", WHO_COVID_URLS[0], 0, f"ERREUR {exc}")
        return 0


# ----------------------------------------------------------------------------- OWID vaccination
def extract_owid(sess, out, manual_dir, tmp):
    header = ["ISO3", "DateValue", "TotalVaccinations", "PeopleVaccinated", "PeopleFullyVaccinated", "NewVaccinations"]
    wanted = {"iso_code", "code", "date", "total_vaccinations", "people_vaccinated", "people_fully_vaccinated",
              "new_vaccinations", "daily_vaccinations_raw"}
    try:
        src = manual_file(manual_dir, "owid_source.csv")
        url = src or download_csv(sess, OWID_URLS, os.path.join(tmp, "owid_source.csv"))
        src = src or os.path.join(tmp, "owid_source.csv")
        df = pd.read_csv(src, dtype=str, keep_default_na=False, usecols=lambda col: col.lower() in wanted)
        c = df.columns
        iso, date = pick(c, "iso_code", "code"), pick(c, "date")
        if not iso or not date:
            raise RuntimeError(f"colonnes pays/date absentes : {list(c)}")
        cols = [iso, date, pick(c, "total_vaccinations"), pick(c, "people_vaccinated"),
                pick(c, "people_fully_vaccinated"), pick(c, "new_vaccinations", "daily_vaccinations_raw")]
        measures = [x for x in cols[2:] if x]
        if not measures:
            raise RuntimeError("aucune colonne de vaccination dans le fichier")
        df = df[df[measures].apply(lambda col: col.str.len() > 0).any(axis=1)]
        df[date] = df[date].str.slice(0, 10)
        rows = project(df, cols)
        n = write_csv(os.path.join(out, "owid_vacc.csv"), header, rows)
        manifest("OWID", "Our World in Data", "COVID-19 vaccinations (copie figée)", url, n, "OK")
        return 1
    except Exception as exc:  # noqa: BLE001
        LOG.error("OWID : %s", exc)
        write_csv(os.path.join(out, "owid_vacc.csv"), header, [])
        manifest("OWID", "Our World in Data", "COVID-19 vaccinations", OWID_URLS[0], 0, f"ERREUR {exc}")
        return 0


# ----------------------------------------------------------------------------- FluNet
def extract_flunet(sess, out, manual_dir, tmp):
    header = ["ISO3", "IsoYear", "IsoWeek", "WeekStartDate", "OriginSource", "SpecProcessed", "SpecReceived",
              "InfA", "InfB", "InfAll"]
    try:
        src = manual_file(manual_dir, "flunet.csv") or manual_file(manual_dir, "VIW_FNT.csv")
        url = src or download_csv(sess, FLUNET_URLS, os.path.join(tmp, "flunet_source.csv"))
        src = src or os.path.join(tmp, "flunet_source.csv")
        df = pd.read_csv(src, dtype=str, keep_default_na=False)
        c = df.columns
        cols = [pick(c, "COUNTRY_CODE", "ISO3", "COUNTRY_CODE_ISO3"), pick(c, "ISO_YEAR", "ISOYEAR", "YEAR"),
                pick(c, "ISO_WEEK", "ISOWEEK", "WEEK"), pick(c, "ISO_WEEKSTARTDATE", "SDATE", "WEEK_START_DATE"),
                pick(c, "ORIGIN_SOURCE"), pick(c, "SPEC_PROCESSED_NB", "SPEC_PROCESSED"),
                pick(c, "SPEC_RECEIVED_NB", "SPEC_RECEIVED"), pick(c, "INF_A", "INFA"), pick(c, "INF_B", "INFB"),
                pick(c, "INF_ALL", "ALL_INF")]
        if cols[0] is None or (cols[3] is None and (cols[1] is None or cols[2] is None)):
            raise RuntimeError(f"colonnes inattendues : {list(c)[:15]}")
        rows = list(project(df, cols))
        for r in rows:  # date ISO courte (2020-01-06T00:00:00Z -> 2020-01-06)
            r[3] = (r[3] or "")[:10]
        n = write_csv(os.path.join(out, "flunet.csv"), header, rows)
        manifest("FLUNET", "OMS", "FluNet (VIW_FNT)", url, n, "OK")
        return 1
    except Exception as exc:  # noqa: BLE001
        LOG.error("FluNet : %s", exc)
        write_csv(os.path.join(out, "flunet.csv"), header, [])
        manifest("FLUNET", "OMS", "FluNet", FLUNET_URLS[0], 0, f"ERREUR {exc}")
        return 0


# ----------------------------------------------------------------------------- GHE (manuel)
def extract_ghe(out, manual_dir):
    header = ["ISO3", "Yr", "CauseCode", "CauseName", "CauseGroup", "Sex", "AgeGroup", "Deaths", "RateStd"]
    src = manual_file(manual_dir, "ghe_deaths.csv")
    if not src:
        LOG.warning("GHE : fichier manuel ghe_deaths.csv absent -> mortalité par cause vide (optionnel)")
        write_csv(os.path.join(out, "ghe_deaths.csv"), header, [])
        manifest("GHE", "OMS", "Global Health Estimates (manuel)", "", 0, "ABSENT (optionnel)")
        return 0
    df = pd.read_csv(src, dtype=str, keep_default_na=False)
    c = df.columns
    cols = [pick(c, "ISO3"), pick(c, "Year", "Yr"), pick(c, "CauseCode"), pick(c, "CauseName"), pick(c, "CauseGroup"),
            pick(c, "Sex"), pick(c, "AgeGroup"), pick(c, "Deaths"), pick(c, "RateStd")]
    if not cols[0] or not cols[2]:
        raise RuntimeError("ghe_deaths.csv : colonnes ISO3 et CauseCode obligatoires (voir le modèle)")
    rows = project(df, cols)
    n = write_csv(os.path.join(out, "ghe_deaths.csv"), header, rows)
    manifest("GHE", "OMS", "Global Health Estimates — décès par cause (manuel)", src, n, "OK")
    return 1


# ----------------------------------------------------------------------------- main
def main():
    ap = argparse.ArgumentParser(description="Extraction des sources GHI vers le dossier raw")
    ap.add_argument("--out", required=True, help="dossier de sortie (raw)")
    ap.add_argument("--catalog", required=True, help="chemin de indicator_catalog.csv")
    ap.add_argument("--manual", default="", help="dossier des fichiers manuels (surcharge)")
    ap.add_argument("--start-year", type=int, default=1990)
    ap.add_argument("--only", default="", help="liste de sources à extraire (ex: gho,wb) ; vide = toutes")
    a = ap.parse_args()

    out = os.path.abspath(a.out)
    logs = os.path.abspath(os.path.join(out, "..", "logs"))
    tmp = os.path.abspath(os.path.join(out, "..", "tmp"))
    for d in (out, logs, tmp):
        os.makedirs(d, exist_ok=True)
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)-7s %(message)s",
                        handlers=[logging.StreamHandler(sys.stdout),
                                  logging.FileHandler(os.path.join(logs, f"extract_{dt.date.today():%Y%m%d}.log"),
                                                      encoding="utf-8")])
    only = {x.strip().lower() for x in a.only.split(",") if x.strip()}
    run = lambda name: not only or name in only  # noqa: E731

    LOG.info("=== Extraction GHI -> %s", out)
    catalog = load_catalog(a.catalog)
    with open(os.path.join(out, "indicator_catalog.csv"), "w", encoding="utf-8", newline="") as f:
        w = csv.writer(f, lineterminator="\n")
        header = ["LogicalCode", "Source", "SourceCode", "SearchKeyword", "NameFR", "Unit", "Category", "Domain",
                  "TargetMetric", "Periodicity", "FavorableDirection", "AggregationRule", "AntigenCode", "DiseaseCode"]
        w.writerow(header)
        for row in catalog:
            w.writerow([row.get(h, "") for h in header])
    LOG.info("Catalogue : %d indicateurs", len(catalog))

    sess = session()
    critical = 0
    if run("countries"):
        critical += 1 if extract_countries(sess, out, a.manual) == 0 else 0
    if run("gho"):
        critical += 1 if extract_gho(sess, out, catalog, a.start_year, a.manual) == 0 else 0
    if run("wb"):
        critical += 1 if extract_wb(sess, out, catalog, a.start_year, a.manual) == 0 else 0
    if run("covid"):
        extract_who_covid(sess, out, a.manual, tmp)
    if run("owid"):
        extract_owid(sess, out, a.manual, tmp)
    if run("flunet"):
        extract_flunet(sess, out, a.manual, tmp)
    if run("ghe"):
        extract_ghe(out, a.manual)

    write_csv(os.path.join(out, "sources_manifest.csv"),
              ["SourceCode", "Organization", "DatasetName", "URL", "DataVersion", "RetrievalDate", "RowCnt", "Status"],
              MANIFEST)
    if critical:
        LOG.error("Échec critique : pays, GHO ou Banque mondiale non extraits (voir le journal)")
        return 1
    LOG.info("=== Extraction terminée")
    return 0


if __name__ == "__main__":
    sys.exit(main())
