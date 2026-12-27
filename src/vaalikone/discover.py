"""Uusien vaaliohjelmien ja vaihtoehtobudjettien etsintä puolueiden sivuilta, Pohtivasta ja
eduskunnasta.

Tulos on lista ehdokkaita ihmisen tarkistettavaksi: mitään ei lisätä kantaan. Ehdokas on uusi, kun
sen osoite ei ole kannassa, lähdeluettelossa eikä nähtyjen listassa.
"""

import asyncio
import html
import json
import re
import sqlite3
from contextlib import closing
from dataclasses import dataclass
from pathlib import Path
from urllib.parse import unquote, urlparse

import yaml

from vaalikone.ingest.connectors.http import decode_body, read_capped, safe_async_client

SITES = Path("config/ohjelmahaku.yaml")
SEEN = Path("config/ohjelmahaku_nahdyt.txt")
SOURCES = Path("config/sources.yaml")
MAX_BYTES = 30_000_000
_WANTED = re.compile(r"ohjelma|program|budjetti|budget", re.I)
_LISTING = re.compile(r"/(avainsanat?|tags?|category|kategoria|events?|tapahtuma)/", re.I)
_YEAR = re.compile(r"(?<!\d)20[1-3]\d(?!\d)")
_KINDS = (
    (re.compile(r"vaihtoehtobudjet|varjobudjet|budjettivaihtoeh|alternativ\w*.?budget", re.I),
     "varjobudjetti"),
    (re.compile(r"seurakuntavaali", re.I), "puolueohjelma"),
    (re.compile(r"(?<!edus)(kunta|kunnallis|alue)\w*.?(ja.?\w+)?vaali|kommunal\w*.*program", re.I),
     "kuntavaaliohjelma"),
    (re.compile(r"\beu.?vaali|eurovaali|europa?.?val", re.I), "eurovaaliohjelma"),
    (re.compile(r"vaaliohjelma|valprogram", re.I), "vaaliohjelma"),
)


@dataclass(frozen=True)
class Candidate:
    party: str
    url: str
    title: str
    found_in: str

    @property
    def kind(self) -> str:
        """Arvaus tarkistajan avuksi, ei hyväksytty laji."""
        text = f"{self.title} {_slug(self.url)}"
        return next((kind for pattern, kind in _KINDS if pattern.search(text)), "ohjelma?")

    @property
    def year(self) -> str:
        years = _YEAR.findall(f"{self.title} {_slug(self.url)}")
        return max(years) if years else "?"


def _slug(url: str) -> str:
    return unquote(urlparse(url).path.rstrip("/").split("/")[-1])


def sitemap_urls(text: str) -> tuple[list[str], list[str]]:
    """(alikartat, sivut)"""
    found = re.findall(r"<loc>\s*(?:<!\[CDATA\[)?(.*?)(?:\]\]>)?\s*</loc>", text, re.S)
    urls = [html.unescape(url) for url in found]
    return (urls, []) if "<sitemapindex" in text else ([], urls)


def is_wanted(url: str, title: str = "") -> bool:
    return bool(_WANTED.search(f"{title} {_slug(url)}")) and not _LISTING.search(url)


async def _get(client, url: str) -> str:
    async with client.stream("GET", url) as resp:
        resp.raise_for_status()
        return decode_body(resp, await read_capped(resp, MAX_BYTES))


async def _site(site: dict) -> list[Candidate]:
    party, base = site["puolue"], site["osoite"]
    found = []
    async with safe_async_client(timeout=60) as client:
        maps, pages = sitemap_urls(await _get(client, base + site["sivukartta"]))
        for url in maps:
            pages += sitemap_urls(await _get(client, url))[1]
        if not pages:
            raise ValueError(f"{party}: sivukartta on tyhjä")
        found += [Candidate(party, url, _slug(url).replace("-", " "), "sivusto")
                  for url in pages if is_wanted(url)]
        for word in ("ohjelma", "budjetti", "program") if site["liitteet"] else ():
            media = json.loads(await _get(
                client, f"{base}wp-json/wp/v2/media?search={word}&per_page=100"))
            found += [
                Candidate(party, m["source_url"], html.unescape(m["title"]["rendered"]), "liite")
                for m in media if m["mime_type"] == "application/pdf"
                and is_wanted(m["source_url"], m["title"]["rendered"])]
    return found


async def _pohtiva(parties: list[str]) -> list[Candidate]:
    from vaalikone.ingest.connectors.pohtiva import PohtivaClient
    from vaalikone.ingest.harvesters import (
        DEFAULT_POHTIVA_SINCE,
        load_parties_yaml,
        pohtiva_code_for,
    )

    entries = {p["abbreviation"]: p for p in load_parties_yaml()}
    client, found = PohtivaClient(), []
    try:
        for party in parties:
            code = pohtiva_code_for(entries.get(party, {"abbreviation": party}))
            found += [Candidate(party, row["url"], f"{row['title']} ({row['year']})", "Pohtiva")
                      for row in (await client.program_list(code) if code else [])
                      if row["language"] == "fi" and (row["year"] or 0) >= DEFAULT_POHTIVA_SINCE]
    finally:
        await client.aclose()
    return found


async def _initiatives() -> list[Candidate]:
    """Ryhmien vaihtoehtobudjetit ovat eduskunnassa keskustelualoitteina (KA)."""
    from vaalikone.ingest.connectors.eduskunta import EduskuntaClient

    page = await EduskuntaClient().search(
        "vaihtoehtobudjetti", category="valtiopaivaasia", max_results=100)
    return [
        Candidate("-", "https://www.eduskunta.fi/valtiopaivaasiat/"
                  + row["id"].removesuffix(" vp").replace(" ", "+"),
                  row["valtiopaivaasia"]["nimeke"]["fi"], "eduskunta")
        for row in page["results"] if row["id"].startswith("KA ")]


async def _all(sites: list[dict]) -> list[Candidate]:
    open_sites = [s for s in sites if not s.get("estetty")]
    lists = await asyncio.gather(
        *(_site(s) for s in open_sites), _pohtiva([s["puolue"] for s in sites]), _initiatives())
    unique = {c.url: c for found in lists for c in found}
    return sorted(unique.values(), key=lambda c: (c.party, c.kind, c.url))


def known_urls(db: Path) -> set[str]:
    with closing(sqlite3.connect(f"{db.resolve().as_uri()}?mode=ro", uri=True)) as con:
        urls = {url for url, in con.execute("SELECT url FROM sources WHERE url IS NOT NULL")}
    urls |= {row["url"] for row in yaml.safe_load(SOURCES.read_text())["sources"]}
    return urls | _seen()


def _seen() -> set[str]:
    lines = SEEN.read_text().splitlines() if SEEN.exists() else []
    return {line for line in lines if line and line[0] != "#"}


def discover(db: Path) -> tuple[list[Candidate], list[str]]:
    """(uudet ehdokkaat, käsin tarkistettavat sivustot)"""
    sites = yaml.safe_load(SITES.read_text())["sivustot"]
    known = {_same(url) for url in known_urls(db)}
    found = [c for c in asyncio.run(_all(sites)) if _same(c.url) not in known]
    return found, [f"{s['puolue']}: {s['osoite']} ({s['estetty']})"
                   for s in sites if s.get("estetty")]


def _same(url: str) -> str:
    return unquote(url).rstrip("/").removeprefix("https://").removeprefix("http://")


def mark_seen(urls: list[str]) -> None:
    header = ("# Ohjelmahaussa nähdyt ja ohitetut osoitteet: vaalikone update --seen OSOITE\n"
              "# Lisää tänne vasta, kun osoite on tarkistettu eikä kuulu aineistoon.\n")
    SEEN.write_text(header + "\n".join(sorted(_seen() | set(urls))) + "\n")


def describe(db: Path, candidates: list[Candidate], limit: int = 40) -> dict[str, str]:
    """Tarkistajan avuksi: PDF:n pituus, alku ja lähin samansisältöinen asiakirja kannassa."""
    from vaalikone.ingest.connectors.pdf import fetch_and_extract_pdf
    from vaalikone.ingest.harvesters import containment, shingles

    async def fetch(url: str) -> str | None:
        try:
            return ((await fetch_and_extract_pdf(url)) or {}).get("text")
        except Exception as e:  # vihje puuttuu, ehdokas jää silti listalle
            return f"\0{type(e).__name__}"

    notes = {}
    with closing(sqlite3.connect(f"{db.resolve().as_uri()}?mode=ro", uri=True)) as con:
        for c in [c for c in candidates if c.url.lower().endswith(".pdf")][:limit]:
            text = asyncio.run(fetch(c.url))
            if not text or text[0] == "\0":
                notes[c.url] = f"tekstiä ei saatu ({(text or '').strip(chr(0)) or 'tyhjä'})"
                continue
            words = shingles(text)
            best = max(((containment(words, shingles(body)), title) for title, body in con.execute(
                """SELECT d.title, d.content_text FROM documents d
                   JOIN parties p ON p.id = d.party_id WHERE p.abbreviation = ?
                   AND d.content_type NOT IN ('PUHEENVUORO', 'AANESTYS')""", (c.party,))),
                default=(0, ""))
            notes[c.url] = f"{len(text)} merkkiä, \"{' '.join(text.split())[:80]}\"" + (
                f", samaa tekstiä {best[0]:.0%}: {best[1]}" if best[0] >= 0.3 else "")
    return notes
