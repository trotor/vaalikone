"""Kevyt, vain luettava SQLite-kanta mobiilisovellukselle.

Täydestä kannasta otetaan puolueet, ohjelmat, budjetit, ryhmäpuheenvuorot ja
äänestykset ryhmäjakaumineen. Pois jäävät upotukset, edustajakohtaiset äänet,
ehdokkaat ja vaalirahoitus (lahjoittajien nimet) sekä MUU-tyyppiset dokumentit,
joiden joukossa on crawlerin keräämiä uutis- ja listasivuja. Samasta ohjelmasta
otetaan vain yksi versio, vaikka lähteinä olisivat sekä verkkosivu että PDF.
"""

import json
import logging
import re
import sqlite3
from contextlib import closing
from datetime import UTC, datetime
from pathlib import Path
from typing import NamedTuple

from vaalikone.models.document import ContentType
from vaalikone.query.links import public_url

logger = logging.getLogger(__name__)

# Kasvata, kun taulut tai sarakkeet muuttuvat: sovellus tarkistaa tämän ennen käyttöä
SCHEMA_VERSION = 2

# Hallituspuolueet: ensimmäinen päivä, päättymispäivä (ei mukana) ja puolueet. Vienti vertaa
# näitä eduskunnan omiin hallitus–oppositio-lukuihin, joten uusi hallitus pitää lisätä tähän.
# Pääministerin valinnasta 6.6.2019 eduskunta ei anna jakoa, joten alku on seuraava päivä.
GOVERNMENTS = (
    ("2019-06-07", "2019-12-04", ("SDP", "KESK", "VIHR", "VAS", "RKP")),
    # Hallitus vaihtui: eduskunta ei merkitse 4.–10.12.2019 äänestyksiin hallitusryhmiä
    ("2019-12-11", "2023-06-20", ("SDP", "KESK", "VIHR", "VAS", "RKP")),
    ("2023-06-20", "9999", ("KOK", "PS", "RKP", "KD")),
)

DOCUMENT_TYPES = (
    ContentType.VAALIOHJELMA,
    ContentType.PUOLUEOHJELMA,
    ContentType.VARJOBUDJETTI,
    ContentType.HALLITUSOHJELMA,
    ContentType.KUNTAVAALIOHJELMA,
    ContentType.EUROVAALIOHJELMA,
    ContentType.PUHEENVUORO,
)

# remove_diacritics 0: suomessa a/ä ja o/ö ovat eri kirjaimia (saa ≠ sää)
SCHEMA = """
CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
CREATE TABLE parties (
    abbreviation TEXT PRIMARY KEY, name TEXT NOT NULL, website TEXT
) WITHOUT ROWID;
CREATE TABLE documents (
    id INTEGER PRIMARY KEY, title TEXT, party TEXT REFERENCES parties(abbreviation),
    type TEXT NOT NULL, year INTEGER, published_at TEXT, language TEXT NOT NULL,
    url TEXT, body TEXT NOT NULL
);
CREATE INDEX ix_documents_party ON documents(party, type, year);
CREATE VIRTUAL TABLE documents_fts USING fts5(
    title, body, content='documents', content_rowid='id',
    tokenize="unicode61 remove_diacritics 0"
);
CREATE TABLE votings (
    id INTEGER PRIMARY KEY, voting_id TEXT NOT NULL UNIQUE, voted_at TEXT, title TEXT,
    item_title TEXT, stage TEXT, document_ref TEXT,
    jaa INTEGER, ei INTEGER, tyhja INTEGER, poissa INTEGER,
    has_result_page INTEGER NOT NULL
);
CREATE INDEX ix_votings_voted_at ON votings(voted_at);
CREATE VIRTUAL TABLE votings_fts USING fts5(
    title, item_title, content='votings', content_rowid='id',
    tokenize="unicode61 remove_diacritics 0"
);
CREATE TABLE voting_groups (
    voting INTEGER NOT NULL REFERENCES votings(id), group_code TEXT NOT NULL,
    group_name TEXT, party TEXT,
    jaa INTEGER NOT NULL, ei INTEGER NOT NULL, tyhja INTEGER NOT NULL, poissa INTEGER NOT NULL,
    PRIMARY KEY (voting, group_code)
) WITHOUT ROWID;
CREATE TABLE government_parties (
    first_day TEXT NOT NULL, end_day TEXT NOT NULL, party TEXT NOT NULL,
    PRIMARY KEY (first_day, party)
) WITHOUT ROWID;
"""

_CHOICES = ("jaa", "ei", "tyhja", "poissa")

# Sama ohjelma eri lähteistä. Mitattu 27.12.2026: samat ohjelmat 0,57–1,0, eri ohjelmat alle 0,3.
# Vuodettomalta vaaditaan enemmän, jottei uudistettu ohjelma katoa edellisen tuplana.
SAME_TEXT = 0.5
SAME_TEXT_UNDATED = 0.85
_HYPHENATED = re.compile(r"(?<=\w)[-\u00ad][ \t]*\n\s*(?=\w)")


class Row(NamedTuple):
    title: str | None
    party: str | None
    type: str
    year: int | None
    published_at: str | None
    language: str
    url: str | None
    body: str


def _phrases(body: str) -> set[tuple[str, ...]]:
    words = re.findall(r"\w+", _HYPHENATED.sub("", body).replace("\u00ad", "").lower())
    return {tuple(words[i:i + 5]) for i in range(len(words) - 4)}


def _intact_words(body: str) -> int:
    """Hakuun kelpaavat sanat: PDF:n rivinvaihdossa tavuttama sana ei löydy haulla."""
    return len(re.findall(r"\w+", body)) - 2 * len(_HYPHENATED.findall(body))


def drop_duplicates(rows: list[Row]) -> tuple[list[Row], list[tuple[Row, Row]]]:
    """Jätä samasta ohjelmasta paras versio: vuosi tiedossa, sitten eniten ehjiä sanoja.

    Palauttaa säilyvät rivit alkuperäisessä järjestyksessä ja parit (pudotettu, säilytetty).
    Puheenvuorot ja puolueettomat asiakirjat säilyvät aina, samoin eri vuosien ohjelmat.
    """
    kept: dict[tuple, list[tuple[Row, set]]] = {}
    dropped: list[tuple[Row, Row]] = []
    for row in sorted(rows, key=lambda r: (r.year is None, -_intact_words(r.body))):
        if row.party is None or row.type == ContentType.PUHEENVUORO.value:
            continue
        phrases = _phrases(row.body)
        others = kept.setdefault((row.party, row.type), [])
        for other, other_phrases in others:
            if row.year is not None and row.year != other.year:
                continue
            limit = SAME_TEXT if row.year is not None else SAME_TEXT_UNDATED
            union = len(phrases | other_phrases)
            if union and len(phrases & other_phrases) / union >= limit:
                dropped.append((row, other))
                break
        else:
            others.append((row, phrases))
    gone = {id(row) for row, _ in dropped}
    return [row for row in rows if id(row) not in gone], dropped


def _year(metadata: str | None, published_at: str | None, title: str | None) -> int | None:
    """Vuosi metatiedoista, julkaisupäivästä tai otsikon ensimmäisestä vuosiluvusta."""
    year = (json.loads(metadata) or {}).get("year") if metadata else None
    if year:
        return int(year)
    if published_at:
        return int(published_at[:4])
    match = re.search(r"(?<!\d)20\d\d(?!\d)", title or "")
    return int(match.group()) if match else None


def export_app_db(source: Path, target: Path) -> dict[str, int]:
    """Kirjoita sovelluskanta. Vanha kohde korvataan vasta, kun uusi on valmis."""
    if source.resolve() == target.resolve():
        raise ValueError("Kohde ei voi olla sama tiedosto kuin lähdekanta")
    tmp = target.with_name(target.name + ".tmp")
    tmp.unlink(missing_ok=True)
    try:
        with (
            closing(sqlite3.connect(f"{source.resolve().as_uri()}?mode=ro", uri=True)) as src,
            closing(sqlite3.connect(tmp)) as out,
        ):
            counts = _copy(src, out)
            out.commit()
            out.execute("VACUUM")
        tmp.replace(target)
    finally:
        tmp.unlink(missing_ok=True)
    return counts


def _language(body: str, stored: str) -> str:
    """Lähteissä ruotsinkielisiäkin tekstejä on merkitty suomeksi: verrataan sanoja ja/och."""
    words = body.lower().split()
    return "sv" if words.count("och") > words.count("ja") else stored


def _check_government(voting_id: str, voted_at: str | None, groups: dict, sides: dict) -> None:
    """Hallitusryhmien äänet laskettuna GOVERNMENTS-listasta = eduskunnan ilmoittama summa."""
    official = sides.get("Hallitusryhmät")
    if not official or not voted_at:
        return
    parties = next((p for first, end, p in GOVERNMENTS if first <= voted_at < end), ())
    for choice in _CHOICES:
        votes = sum(g.get(choice, 0) for g in groups.values() if g.get("party") in parties)
        if votes != (official.get(choice) or 0):
            raise ValueError(
                f"Äänestys {voting_id} ({voted_at[:10]}): hallitusryhmien äänet eivät täsmää. "
                "Tarkista GOVERNMENTS."
            )


def _copy(src: sqlite3.Connection, out: sqlite3.Connection) -> dict[str, int]:
    out.executescript(SCHEMA)
    out.executemany(
        "INSERT INTO parties VALUES (?, ?, ?)",
        src.execute("SELECT abbreviation, name, website FROM parties"),
    )

    marks = ", ".join("?" * len(DOCUMENT_TYPES))
    documents = src.execute(
        f"""SELECT d.title, p.abbreviation, d.content_type, d.metadata, d.published_at,
                   d.language, s.url, d.content_text
            FROM documents d
            LEFT JOIN parties p ON p.id = d.party_id
            LEFT JOIN sources s ON s.id = d.source_id
            WHERE d.content_type IN ({marks}) AND trim(coalesce(d.content_text, '')) != ''
            ORDER BY d.id""",
        [t.name for t in DOCUMENT_TYPES],
    )
    rows, dropped = drop_duplicates([
        Row(title, party, ContentType[kind].value, _year(meta, published, title),
            published and published[:10], _language(body, language), public_url(url), body)
        for title, party, kind, meta, published, language, url, body in documents
    ])
    for row, other in dropped:
        logger.warning("Tupla pois: %s %s (%s). Jää: %s (%s)",
                       row.party, row.title, row.url, other.title, other.url)
    out.executemany(
        """INSERT INTO documents (title, party, type, year, published_at, language, url, body)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?)""",
        rows,
    )

    votings = src.execute(
        """SELECT voting_id, voted_at, title, item_title, stage, document_ref, result,
                  group_results, government_opposition,
                  -- Eduskunnan tulossivu avaa väärän äänestyksen, jos samassa asiassa on
                  -- myöhemmin mitätöity äänestys (tarkistettu selaimessa 27.12.2026)
                  NOT EXISTS (SELECT 1 FROM votings c WHERE c.cancelled
                              AND c.document_ref = v.document_ref AND c.voted_at > v.voted_at)
           FROM votings v WHERE NOT cancelled ORDER BY voted_at, voting_id"""
    )
    for number, (*columns, result, groups, sides, page) in enumerate(votings, start=1):
        totals = (json.loads(result) if result else None) or {}
        groups = (json.loads(groups) if groups else None) or {}
        _check_government(*columns[:2], groups, (json.loads(sides) if sides else None) or {})
        out.execute(
            "INSERT INTO votings VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (number, *columns, *(totals.get(c) for c in _CHOICES), page),
        )
        out.executemany(
            "INSERT INTO voting_groups VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
            (
                (number, code, g.get("name"), g.get("party"), *(g.get(c, 0) for c in _CHOICES))
                for code, g in groups.items()
            ),
        )

    out.executemany(
        "INSERT INTO government_parties VALUES (?, ?, ?)",
        ((first, end, party) for first, end, parties in GOVERNMENTS for party in parties),
    )

    for table in ("documents_fts", "votings_fts"):
        out.execute(f"INSERT INTO {table}({table}) VALUES ('rebuild')")
        out.execute(f"INSERT INTO {table}({table}) VALUES ('optimize')")

    counts = {
        table: out.execute(f"SELECT count(*) FROM {table}").fetchone()[0]
        for table in ("parties", "documents", "votings")
    }
    latest = out.execute("SELECT max(voted_at) FROM votings").fetchone()[0]
    out.executemany(
        "INSERT INTO meta VALUES (?, ?)",
        [
            ("schema_version", str(SCHEMA_VERSION)),
            ("created_at", datetime.now(UTC).isoformat(timespec="seconds")),
            ("latest_voting", latest or ""),
        ],
    )
    return counts
