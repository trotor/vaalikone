"""Tee sovelluksen mukana tulevat kyselyt: ios/kyselyt/*.json + äänet sovelluskannasta.

    python scripts/kyselyt_sovellukseen.py [--check]

Lähdetiedostot ovat samaa muotoa kuin palvelimen kyselyt, joissa ei ole ääniä. --check ei kirjoita
mitään, vaan kertoo, ovatko sovelluksen tiedostot ajan tasalla.
"""

import json
import sqlite3
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "ios" / "kyselyt"
TARGET = ROOT / "ios/Vaalikone/VaalikoneData/Sources/VaalikoneData/Resources"
SIDES = ("jaa", "ei", "tyhja", "poissa")


def matter_url(ref: str) -> str:
    kind, number, _ = ref.split(" ")
    return f"https://www.eduskunta.fi/valtiopaivaasiat/{kind}+{number}"


def build(source: dict, db: sqlite3.Connection) -> dict:
    questions = []
    for number, q in enumerate(source["questions"], 1):
        if q["number"] != number:
            raise ValueError(f"{source['id']}: väitteen {number} numero on {q['number']}")
        row = db.execute(
            "SELECT id, substr(voted_at, 1, 10), document_ref, title, item_title "
            "FROM votings WHERE voting_id = ?", (q["voting_id"],)).fetchone()
        if row is None:
            raise ValueError(f"{source['id']}: äänestystä {q['voting_id']} ei ole kannassa")
        votes = db.execute(
            "SELECT party, sum(jaa), sum(ei), sum(tyhja), sum(poissa) FROM voting_groups "
            "WHERE voting = ? AND party IS NOT NULL GROUP BY party ORDER BY party", (row[0],))
        questions.append(q | {
            "voted_on": row[1], "document_ref": row[2], "voting_title": row[3], "matter": row[4],
            "url": matter_url(row[2]),
            "votes": {party: dict(zip(SIDES, counts, strict=True)) for party, *counts in votes},
        })
    return source | {"questions": questions}


def main() -> int:
    check = "--check" in sys.argv[1:]
    db = sqlite3.connect(f"file:{ROOT / 'vaalikone-app.db'}?mode=ro", uri=True)
    old = 0
    for path in sorted(SOURCE.glob("*.json")):
        source = json.loads(path.read_text())
        if source["id"] != path.stem:
            raise ValueError(f"{path.name}: id on {source['id']}")
        target = TARGET / ("puoluekysely.json" if path.stem == "puoluekysely"
                           else f"kysely-{path.stem}.json")
        result = build(source, db)
        if target.exists() and json.loads(target.read_text()) == result:
            continue
        old += 1
        print(("vanhentunut: " if check else "kirjoitettu: ") + target.name)
        if not check:
            target.write_text(json.dumps(result, ensure_ascii=False, indent=1) + "\n")
    print("ajan tasalla" if not old else f"{old} tiedostoa")
    return 1 if check and old else 0


if __name__ == "__main__":
    sys.exit(main())
