"""Aineiston kattavuus: onko odotettu aineisto kannassa ja pääseekö se sovellukseen.

Odotukset luetaan tiedostosta config/kattavuus.yaml, eikä niitä päätellä kannasta. Asiakirja
tunnistetaan lähdeosoitteesta. Virheitä ovat puuttuva asiakirja ja vika sisällössä; "ei vielä
julkaistu" ja "ei varmistettu" eivät ole virheitä.
"""

import asyncio
import json
import re
import sqlite3
from collections import Counter, defaultdict
from contextlib import closing
from dataclasses import dataclass, field
from pathlib import Path
from statistics import median

import yaml

from vaalikone.export.app_db import DOCUMENT_TYPES, _year
from vaalikone.models.document import ContentType
from vaalikone.query.links import public_url

CONFIG = Path("config/kattavuus.yaml")
FIRST_YEAR = 2019
SHORT_TEXT = 3000
# MUU-tyyppi ei pääse sovellukseen. Tätä pidempi teksti, jonka otsikko tai osoite puhuu
# ohjelmasta tai budjetista, on luultavasti väärin tyypitetty asiakirja eikä uutinen.
LONG_TEXT = 10_000
_PROGRAM = re.compile(r"vaaliohjelma|vaihtoehtobudjetti|varjobudjetti|budjettivaihtoehto", re.I)

STATES = ("mukana", "ei_kuulu", "ei_julkaistu", "ei_varmistettu")
KINDS = {t.name: t.value for t in DOCUMENT_TYPES}


@dataclass
class Result:
    party: str
    year: int
    kind: str
    state: str
    reason: str = ""


@dataclass
class Report:
    results: list[Result] = field(default_factory=list)
    counts: dict[str, tuple[list, list[list]]] = field(default_factory=dict)
    notes: list[str] = field(default_factory=list)
    errors: list[str] = field(default_factory=list)


def load_config(path: Path = CONFIG) -> dict:
    config = yaml.safe_load(path.read_text())
    seen = set()
    for row in config["aineisto"]:
        key = (row["puolue"], row["vuosi"], row["laji"])
        if key in seen:
            raise ValueError(f"Sama rivi kahdesti: {key}")
        seen.add(key)
        if row["odotus"] not in STATES:
            raise ValueError(f"Tuntematon odotus: {key} {row['odotus']}")
        if not row.get("perustelu") or not row.get("lahde"):
            raise ValueError(f"Perustelu tai lähde puuttuu: {key}")
        if row["odotus"] == "mukana" and not row.get("asiakirja"):
            raise ValueError(f"Asiakirjan osoite puuttuu: {key}")
    return config


def fetch_official_counts() -> dict[str, dict[int, int]]:
    """Äänestysten ja ryhmäpuheenvuorojen määrät valtiopäivävuosittain eduskunnan rajapinnasta."""
    from datetime import date

    from vaalikone.ingest.connectors.eduskunta import EduskuntaClient

    client = EduskuntaClient()

    async def total(**query) -> int:
        page = await client.search(max_results=1, combined_search=False, **query)
        return page["searchMetadata"]["totalResultCount"]

    async def run():
        counts = {"votings": {}, "speeches": {}}
        for year in range(FIRST_YEAR, date.today().year + 1):
            counts["votings"][year] = await total(
                category="aanestys",
                expression={"property": "istuntovpvuosi", "match": str(year)})
            counts["speeches"][year] = await total(category="puheenvuoro", expression={"and": [
                {"property": "puheenvuorotyyppikoodi", "match": "R"},
                {"property": "valtiopaivavuosi", "match": str(year)}]})
        return counts

    return asyncio.run(run())


def check(db: Path, app: Path, config: dict, official: dict | None = None) -> Report:
    report = Report()
    with (
        closing(sqlite3.connect(f"{db.resolve().as_uri()}?mode=ro", uri=True)) as main,
        closing(sqlite3.connect(f"{app.resolve().as_uri()}?mode=ro", uri=True)) as small,
    ):
        docs = _documents(main)
        in_app = _in_app(small)
        _expected(report, config, docs, in_app)
        _content(report, config, docs, main, small)
        _counts(report, config, main, small, official)
    return report


def _documents(main: sqlite3.Connection) -> list[dict]:
    columns = ("id", "title", "party", "kind", "metadata", "published", "url", "body", "embedded")
    rows = main.execute(
        """SELECT d.id, d.title, p.abbreviation, d.content_type, d.metadata, d.published_at,
                  s.url, trim(coalesce(d.content_text, '')),
                  EXISTS (SELECT 1 FROM embeddings e WHERE e.document_id = d.id)
           FROM documents d
           LEFT JOIN parties p ON p.id = d.party_id LEFT JOIN sources s ON s.id = d.source_id
           WHERE d.content_type NOT IN ('PUHEENVUORO', 'AANESTYS')""")
    docs = [dict(zip(columns, row)) for row in rows]
    for doc in docs:
        metadata = (json.loads(doc["metadata"]) if doc["metadata"] else None) or {}
        doc["year"] = _year(doc["metadata"], doc["published"], doc["title"])
        doc["budget_year"] = metadata.get("budget_year")
    return docs


def _in_app(small: sqlite3.Connection) -> dict[tuple, int]:
    """(osoite, laji) -> tekstin pituus."""
    return {(url, kind): size for url, kind, size in small.execute(
        "SELECT url, type, length(body) FROM documents WHERE type != 'puheenvuoro'")}


def _name(doc: dict) -> str:
    return f"{doc['party'] or '-'} \"{doc['title']}\" ({doc['url'] or 'ei osoitetta'})"


def _expected(report: Report, config: dict, docs: list[dict], in_app: dict) -> None:
    by_url = {doc["url"]: doc for doc in docs}
    for row in config["aineisto"]:
        party, year, kind = row["puolue"], row["vuosi"], row["laji"]
        result = Result(party, year, kind, row["odotus"], row["perustelu"])
        report.results.append(result)
        if row["odotus"] == "ei_kuulu":
            for doc in docs:
                if (doc["party"], KINDS.get(doc["kind"])) == (party, kind) and year == (
                        doc["budget_year"] if kind == "varjobudjetti" else doc["year"]):
                    report.errors.append(f"{party} {year}: {kind} ei kuulu olla: {_name(doc)}")
        if row["odotus"] != "mukana":
            continue

        doc = by_url.get(row["asiakirja"])
        fault = None
        if doc is None:
            fault = f"ei kannassa: {row['asiakirja']}"
        elif doc["party"] != party:
            fault = f"väärä puolue {doc['party']}: {_name(doc)}"
        elif KINDS.get(doc["kind"]) != kind:
            fault = f"kannassa lajilla {doc['kind']}, joten ei pääse sovellukseen: {_name(doc)}"
        elif (found := doc["budget_year"] if kind == "varjobudjetti" else doc["year"]) != year:
            fault = f"väärä vuosi {found}: {_name(doc)}"
        elif len(doc["body"]) < row.get("vahintaan", SHORT_TEXT):
            fault = f"teksti vain {len(doc['body'])} merkkiä: {_name(doc)}"
        elif (public_url(doc["url"]), kind) not in in_app:
            fault = f"kannassa mutta ei sovelluksessa: {_name(doc)}"
        if fault:
            result.state, result.reason = "puuttuu", fault
            report.errors.append(f"{party} {year} {kind}: {fault}")


def _content(report: Report, config: dict, docs: list[dict],
             main: sqlite3.Connection, small: sqlite3.Connection) -> None:
    accepted = {row["osoite"]: row["perustelu"] for row in config.get("hyvaksytyt", [])}
    small_ok = {row["asiakirja"] for row in config["aineisto"] if row.get("vahintaan")}
    urls = {doc["url"] for doc in docs}
    expected = {row.get("asiakirja") for row in config["aineisto"]}
    parties = {row["puolue"] for row in config["aineisto"]}
    report.errors += [f"Hyväksytty poikkeus on turha, asiakirjaa ei ole: {url}"
                      for url in accepted if url not in urls]
    undated, texts = [], defaultdict(list)
    for doc in docs:
        faults = []
        if doc["kind"] not in KINDS:
            if len(doc["body"]) >= LONG_TEXT and _PROGRAM.search(f"{doc['title']} {doc['url']}"):
                faults.append(f"laji {doc['kind']}, ei pääse sovellukseen")
        else:
            if len(doc["body"]) < SHORT_TEXT and doc["url"] not in small_ok:
                faults.append(f"teksti vain {len(doc['body'])} merkkiä")
            if not doc["party"] and doc["kind"] != ContentType.HALLITUSOHJELMA.name:
                faults.append("puolue puuttuu")
            if doc["kind"] == ContentType.VARJOBUDJETTI.name and not doc["budget_year"]:
                faults.append("budjettivuosi puuttuu")
            # Teemaohjelma tai luettelosivu väärällä lajilla näkyisi sovelluksessa vaaliohjelmana
            if (doc["kind"] == ContentType.VAALIOHJELMA.name and doc["party"] in parties
                    and doc["url"] not in expected):
                faults.append("vaaliohjelma, jota ei ole odotuksissa")
            if doc["year"] is None:
                undated.append(doc)
            texts[doc["party"], doc["body"]].append(doc)
        if not doc["url"]:
            faults.append("lähdeosoite puuttuu")
        if doc["url"] not in accepted:
            report.errors += [f"{fault}: {_name(doc)}" for fault in faults]
        if doc["kind"] in KINDS and not doc["embedded"]:
            report.errors.append(f"ei merkityshaussa (aja ingest embed): {_name(doc)}")

    missing = main.execute(
        """SELECT count(*) FROM documents d WHERE content_type IN ('PUHEENVUORO', 'AANESTYS')
           AND trim(coalesce(content_text, '')) != ''
           AND NOT EXISTS (SELECT 1 FROM embeddings e WHERE e.document_id = d.id)""").fetchone()[0]
    if missing:
        report.errors.append(
            f"ei merkityshaussa (aja ingest embed): {missing} äänestystä tai puheenvuoroa")

    report.errors += [f"sama teksti kahdesti: {' ja '.join(map(_name, same))}"
                      for (_, body), same in texts.items() if body and len(same) > 1]
    if undated:
        report.notes.append("Vuosi puuttuu: " + "; ".join(sorted(map(_name, undated))))

    for table in ("documents", "votings"):
        rows = small.execute(f"SELECT count(*) FROM {table}").fetchone()[0]
        indexed = small.execute(f"SELECT count(*) FROM {table}_fts_docsize").fetchone()[0]
        if rows != indexed:
            report.errors.append(f"Sovelluksen hakuindeksi {table}: {indexed}/{rows} riviä")
    for name, source, target in (
        ("Äänestyksiä", "SELECT count(*) FROM votings WHERE NOT cancelled",
         "SELECT count(*) FROM votings"),
        ("Ryhmäpuheenvuoroja", """SELECT count(*) FROM documents WHERE content_type = 'PUHEENVUORO'
            AND trim(coalesce(content_text, '')) != ''""",
         "SELECT count(*) FROM documents WHERE type = 'puheenvuoro'"),
    ):
        full, app = (con.execute(sql).fetchone()[0] for con, sql in ((main, source),
                                                                    (small, target)))
        if full != app:
            report.errors.append(f"{name} kannassa {full}, sovelluksessa {app}: aja export app")


def _counts(report: Report, config: dict, main: sqlite3.Connection, small: sqlite3.Connection,
            official: dict | None) -> None:
    parties = list(dict.fromkeys(row["puolue"] for row in config["aineisto"]))
    accepted = {(row["puolue"], row["laji"], row["vuosi"]): row["perustelu"]
                for row in config.get("aukot", [])}
    counts: dict[str, Counter] = defaultdict(Counter)
    for party, kind, year, number in small.execute(
            "SELECT party, type, year, count(*) FROM documents GROUP BY 1, 2, 3"):
        counts[kind][party, year] = number
    for kind in KINDS.values():
        if kind == "hallitusohjelma" or not counts[kind]:
            continue
        years = sorted({y for _, y in counts[kind]}, key=lambda y: y or 0)
        report.counts[kind] = (["?" if y is None else y for y in years],
                               [[p, *(counts[kind][p, y] for y in years)] for p in parties])
        # Vaaliohjelmat ja budjetit tarkistetaan riveittäin, puolueohjelmia ei julkaista joka vuosi
        if kind not in ("puheenvuoro", "kuntavaaliohjelma", "eurovaaliohjelma"):
            continue
        for year in filter(None, years):
            usual = median(counts[kind][p, year] for p in parties)
            for party in parties:
                number = counts[kind][party, year]
                if usual and number < usual / 2:
                    reason = accepted.get((party, kind, year)) or accepted.get((party, kind, None))
                    report.notes.append(
                        f"{party} {year} {kind}: {number}, puolueiden mediaani {usual:g}"
                        + (f" ({reason})" if reason else " – SELVITÄ"))

    if not official:
        return
    own = {
        "votings": dict(main.execute(
            "SELECT CAST(substr(voting_id, 1, 4) AS INTEGER), count(*) FROM votings GROUP BY 1")),
        "speeches": dict(main.execute(
            """SELECT CAST(substr(json_extract(metadata, '$.valtiopaiva'), 1, 4) AS INTEGER),
                      count(*) FROM documents WHERE content_type = 'PUHEENVUORO' GROUP BY 1""")),
    }
    for kind, name in (("votings", "Äänestykset"), ("speeches", "Ryhmäpuheenvuorot")):
        for year, number in official[kind].items():
            if own[kind].get(year, 0) < number:
                report.errors.append(
                    f"{name} {year}: kannassa {own[kind].get(year, 0)}, eduskunnalla {number}")
