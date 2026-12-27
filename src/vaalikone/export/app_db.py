"""Kevyt, vain luettava SQLite-kanta mobiilisovellukselle.

Täydestä kannasta otetaan puolueet, ohjelmat, budjetit, ryhmäpuheenvuorot ja
äänestykset ryhmäjakaumineen. Pois jäävät upotukset, edustajakohtaiset äänet,
ehdokkaat ja vaalirahoitus (lahjoittajien nimet) sekä MUU-tyyppiset dokumentit,
joiden joukossa on crawlerin keräämiä uutis- ja listasivuja.
"""

import json
import re
import sqlite3
from contextlib import closing
from datetime import UTC, datetime
from pathlib import Path

from vaalikone.models.document import ContentType
from vaalikone.query.links import public_url

# Kasvata, kun taulut tai sarakkeet muuttuvat: sovellus tarkistaa tämän ennen käyttöä
SCHEMA_VERSION = 1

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
    jaa INTEGER, ei INTEGER, tyhja INTEGER, poissa INTEGER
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
"""

_CHOICES = ("jaa", "ei", "tyhja", "poissa")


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
    out.executemany(
        """INSERT INTO documents (title, party, type, year, published_at, language, url, body)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?)""",
        (
            (title, party, ContentType[kind].value, _year(meta, published, title),
             published and published[:10], language, public_url(url), body)
            for title, party, kind, meta, published, language, url, body in documents
        ),
    )

    votings = src.execute(
        """SELECT voting_id, voted_at, title, item_title, stage, document_ref, result, group_results
           FROM votings WHERE NOT cancelled ORDER BY voted_at, voting_id"""
    )
    for number, (*columns, result, groups) in enumerate(votings, start=1):
        totals = (json.loads(result) if result else None) or {}
        out.execute(
            "INSERT INTO votings VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (number, *columns, *(totals.get(c) for c in _CHOICES)),
        )
        out.executemany(
            "INSERT INTO voting_groups VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
            (
                (number, code, g.get("name"), g.get("party"), *(g.get(c, 0) for c in _CHOICES))
                for code, g in ((json.loads(groups) if groups else None) or {}).items()
            ),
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
