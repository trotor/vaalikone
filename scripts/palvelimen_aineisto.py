"""Julkisen MCP-palvelun aineisto: muunto sovelluskannasta ja vertailu palvelimeen.

    python scripts/palvelimen_aineisto.py muunna vaalikone-app.db palvelin.db
    python scripts/palvelimen_aineisto.py vertaa vaalikone-app.db [--url https://…/mcp]
"""

import argparse
import asyncio
import re
import shutil
import sqlite3
import sys
from contextlib import closing
from pathlib import Path

URL = "https://vaalidata.inetor.fi/mcp"
SAMPLES = 25


def convert(app: Path, out: Path) -> None:
    """Sama aineisto rakenneversiona 1, jota palvelun nykyinen koodi lukee.

    Versio 2 vain lisäsi sarakkeen ja taulun sovellusta varten. Kun palveluun viedään versiota 2
    lukeva koodi, muunto jää pois.
    """
    shutil.copyfile(app, out)
    with closing(sqlite3.connect(out, isolation_level=None)) as db:
        version = db.execute("SELECT value FROM meta WHERE key = 'schema_version'").fetchone()[0]
        if version != "2":
            raise ValueError(f"Muunto tuntee vain rakenneversion 2, kannassa on {version}")
        db.execute("ALTER TABLE votings DROP COLUMN has_result_page")
        db.execute("DROP TABLE government_parties")
        db.execute("UPDATE meta SET value = '1' WHERE key = 'schema_version'")
        db.execute("VACUUM")


def expected(app: Path) -> tuple[dict[str, str], dict[int, str]]:
    """Tunnusluvut, jotka palvelun about kertoo, ja otos asiakirjojen otsikoista tunnuksittain."""
    with closing(sqlite3.connect(f"{app.resolve().as_uri()}?mode=ro", uri=True)) as db:
        meta = dict(db.execute("SELECT key, value FROM meta"))
        facts = {"Viimeisin äänestys": meta["latest_voting"][:10],
                 "Aineisto koottu": meta["created_at"][:10]}
        facts |= {party: str(number) for party, number in db.execute(
            """SELECT p.abbreviation, count(d.id) FROM parties p
               LEFT JOIN documents d ON d.party = p.abbreviation GROUP BY 1""")}
        ids = [i for i, in db.execute("SELECT id FROM documents ORDER BY id")]
        picked = {ids[k * (len(ids) - 1) // max(SAMPLES - 1, 1)] for k in range(SAMPLES)}
        titles = {i: db.execute("SELECT title FROM documents WHERE id = ?", (i,)).fetchone()[0]
                  for i in sorted(picked)}
    return facts, titles


def differences(app: Path, about: str, documents: dict[int, str]) -> list[str]:
    facts, titles = expected(app)
    found = dict(re.findall(r"^(Viimeisin äänestys|Aineisto koottu): (\S+)$", about, re.M))
    found |= dict(re.findall(r"^(\S+): .*?, (\d+) dokumenttia, \S+$", about, re.M))
    faults = [f"{key}: sovelluksessa {facts.get(key, '-')}, palvelimella {found.get(key, '-')}"
              for key in {**facts, **found} if facts.get(key) != found.get(key)]
    return faults + [f"Asiakirja {i}: palvelimella ei ole \"{title}\""
                     for i, title in titles.items() if title not in documents.get(i, "")]


async def fetch(url: str, ids: list[int]) -> tuple[str, dict[int, str]]:
    from mcp import ClientSession
    from mcp.client.streamable_http import streamable_http_client

    async with streamable_http_client(url) as streams, ClientSession(*streams[:2]) as session:
        await session.initialize()

        async def call(tool: str, **arguments) -> str:
            result = await session.call_tool(tool, arguments)
            return "\n".join(c.text for c in result.content)

        about = await call("about")
        return about, {i: await call("read_document", document_id=i) for i in ids}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    commands = parser.add_subparsers(dest="command", required=True)
    muunna = commands.add_parser("muunna")
    muunna.add_argument("app", type=Path)
    muunna.add_argument("out", type=Path)
    vertaa = commands.add_parser("vertaa")
    vertaa.add_argument("app", type=Path)
    vertaa.add_argument("--url", default=URL)
    args = parser.parse_args()
    if args.command == "muunna":
        convert(args.app, args.out)
        return 0
    faults = differences(args.app, *asyncio.run(fetch(args.url, list(expected(args.app)[1]))))
    print("\n".join(faults) if faults else "Palvelimella on sama aineisto kuin sovelluksessa")
    return bool(faults)


if __name__ == "__main__":
    sys.exit(main())
