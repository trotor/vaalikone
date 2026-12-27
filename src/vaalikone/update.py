"""Aineiston säännöllinen päivitys: `vaalikone update`. Ohje: docs/aineiston-paivitys.md

Haut ajetaan työkopioon. Kanta ja sovelluskanta vaihtuvat vasta, kun kaikki vaiheet ovat
onnistuneet, joten keskeytynyt ajo jättää vanhan aineiston voimaan.
"""

import os
import re
import shutil
import sqlite3
import subprocess
import sys
import time
from collections import Counter
from collections.abc import Callable
from contextlib import closing
from datetime import date, datetime
from pathlib import Path

from vaalikone import coverage as cov
from vaalikone import discover as disc
from vaalikone.export.app_db import export_app_db

DB = Path("vaalikone.db")
APP = Path("vaalikone-app.db")
IOS_APP = Path("ios/Vaalikone/Vaalikone/vaalikone-app.db")
SWIFT = Path("ios/Vaalikone/VaalikoneData")
BACKUPS = Path("../vaalikone-varmuus")
REPORTS = Path("tmp/paivitykset")
FREE_BYTES = 3_000_000_000
# Hakukomennot palauttavat 0 myös, kun osa hausta epäonnistui: tulos luetaan yhteenvedosta
_FAILED = re.compile(r"^.*(?:\[fail\]|VAROITUS: vajaat|\b[1-9]\d* (?:failed|epäonnistui)).*$", re.M)


class UpdateError(Exception):
    """Päivitys pysähtyi, vanha aineisto on voimassa."""


def steps(year: int) -> list[tuple[str, list[str]]]:
    """Edellinen vuosi on mukana, jotta vuodenvaihteen täysistunnot eivät jää väliin."""
    since = ["--since", str(year - 1)]
    return [
        ("Äänestykset", ["votes", *since, "--member-votes-since", str(year - 1)]),
        ("Äänestysasiakirjat", ["vote-documents"]),
        ("Ryhmäpuheenvuorot", ["group-speeches", *since]),
        ("Lähdeluettelon ohjelmat ja budjetit", ["programs"]),
        ("Merkityshaku", ["embed"]),
    ]


def ingest(arguments: list[str], db: Path) -> str:
    run = subprocess.run(
        [sys.executable, "-W", "ignore", "-m", "vaalikone.cli.main", "ingest", *arguments],
        env=os.environ | {"DATABASE_URL": f"sqlite+aiosqlite:///{db.resolve()}"},
        capture_output=True, text=True)
    if run.returncode:
        output = (run.stdout + run.stderr)[-1500:]
        raise UpdateError(f"{' '.join(arguments)} epäonnistui:\n{output}")
    if failed := _FAILED.findall(run.stdout):
        raise UpdateError(f"{' '.join(arguments)}: haku jäi vajaaksi\n" + "\n".join(failed[:10]))
    return run.stdout


def copy_db(source: Path, target: Path) -> None:
    with closing(sqlite3.connect(source)) as src, closing(sqlite3.connect(target)) as out:
        src.backup(out)
        if out.execute("PRAGMA integrity_check").fetchone()[0] != "ok":
            raise UpdateError(f"Kopio {target} on rikki")


def _flush(db: Path) -> None:
    """Siirrä WAL kantaan, jotta tiedoston voi korvata."""
    with closing(sqlite3.connect(db)) as con:
        if con.execute("PRAGMA wal_checkpoint(TRUNCATE)").fetchone()[0]:
            raise UpdateError(f"Toinen ohjelma käyttää kantaa {db}")


def _stamp(db: Path) -> tuple:
    wal = Path(f"{db}-wal")
    return db.stat().st_mtime_ns, wal.stat().st_size if wal.exists() else 0


def replace_db(new: Path, target: Path) -> None:
    _flush(new)
    _flush(target)
    os.replace(new, target)
    for suffix in ("-wal", "-shm"):
        for db in (new, target):
            Path(f"{db}{suffix}").unlink(missing_ok=True)


def row_counts(db: Path) -> dict[str, int]:
    """Täyden kannan taulut. Upotusten määrä saa vaihdella, kun asiakirja korvataan."""
    with closing(sqlite3.connect(f"{db.resolve().as_uri()}?mode=ro", uri=True)) as con:
        tables = [t for t, in con.execute("SELECT name FROM sqlite_master WHERE type = 'table'")
                  if t not in ("embeddings", "alembic_version") and not t.startswith("sqlite_")]
        return {t: con.execute(f'SELECT count(*) FROM "{t}"').fetchone()[0] for t in tables}


def app_content(app: Path) -> dict[str, Counter]:
    """Sovelluskannan rivit ilman juoksevia numeroita, jotka muuttuvat joka viennissä."""
    with closing(sqlite3.connect(f"{app.resolve().as_uri()}?mode=ro", uri=True)) as con:
        return {
            "documents": Counter(con.execute(
                "SELECT party, type, title, year, url, body FROM documents")),
            "votings": Counter(con.execute(
                """SELECT voting_id, voted_at, title, item_title, stage, document_ref,
                          jaa, ei, tyhja, poissa, has_result_page FROM votings""")),
            "groups": Counter(con.execute(
                """SELECT v.voting_id, g.group_code, g.party, g.jaa, g.ei, g.tyhja, g.poissa
                   FROM voting_groups g JOIN votings v ON v.id = g.voting""")),
            "parties": Counter(con.execute("SELECT * FROM parties")),
            "governments": Counter(con.execute("SELECT * FROM government_parties")),
        }


def _by_kind(content: dict[str, Counter]) -> Counter:
    counts = Counter({("äänestykset", "kaikki"): content["votings"].total()})
    for party, kind, *_ in content["documents"].elements():
        counts[kind, party or "-"] += 1
    return counts


def decreases(old: dict, new: dict) -> list[str]:
    return [f"{' '.join(key) if isinstance(key, tuple) else key}: {old[key]} → {new.get(key, 0)}"
            for key in old if new.get(key, 0) < old[key]]


def latest_voting(content: dict[str, Counter]) -> str:
    return max((row[1] or "" for row in content["votings"]), default="")[:10]


def additions(old: dict[str, Counter], new: dict[str, Counter]) -> list[str]:
    votings = len({r[0] for r in new["votings"]} - {r[0] for r in old["votings"]})
    lines = [f"Äänestyksiä {votings} lisää"] if votings else []
    known = {(kind, url, title) for _, kind, title, _, url, _ in old["documents"]}
    added = sorted((kind, party or "-", str(year or "?"), title, url or "-")
                   for party, kind, title, year, url, _ in new["documents"]
                   if (kind, url, title) not in known)
    speeches = [row for row in added if row[0] == "puheenvuoro"]
    if speeches:
        lines.append(f"Ryhmäpuheenvuoroja {len(speeches)} lisää")
    lines += [f"{party} {kind} {year}: {title} ({url})"
              for kind, party, year, title, url in added if kind != "puheenvuoro"]
    return lines or ["Aiempien rivien tietoja tarkentui, uusia rivejä ei tullut"]


def check_coverage(db: Path, app: Path) -> cov.Report:
    report = cov.check(db, app, cov.load_config(), cov.fetch_official_counts())
    if report.errors:
        raise UpdateError("\n  - ".join(["Kattavuustarkastus löysi puutteita:", *report.errors]))
    return report


def run_tests(app: Path) -> str:
    """Testit uudella sovelluskannalla. Swift-testit vain, jos koneessa on Swift."""
    commands = [[sys.executable, "-W", "ignore", "-m", "pytest", "-q"]]
    if shutil.which("swift"):
        commands.append(["swift", "test", "--package-path", str(SWIFT)])
    results = []
    for command in commands:
        run = subprocess.run(command, capture_output=True, text=True,
                             env=os.environ | {"VAALIKONE_KANTA": str(app.resolve())})
        output = run.stdout + run.stderr
        if run.returncode:
            raise UpdateError(f"Testit eivät menneet läpi:\n{output[-2000:]}")
        results += re.findall(r"\d+ passed|Test run with \d+ tests?.* passed", output)[-1:]
    return ", ".join(results)


def update(say: Callable[[str], None], backups: Path = BACKUPS, allow_decrease: bool = False,
           today: date | None = None) -> bool:
    """Palauttaa True, kun aineisto vaihtui, ja False, kun uutta ei ollut."""
    started = clock = time.monotonic()
    work, new_app = Path("vaalikone-tyo.db"), Path("vaalikone-app-tyo.db")
    stamp = datetime.now().strftime("%Y%m%d-%H%M")
    backup = backups / f"vaalikone-ennen-{stamp}.db"
    lines = [f"# Aineiston päivitys {stamp}", ""]
    timings, replaced = [], False

    def done(name: str, detail: str = "") -> None:
        nonlocal clock
        seconds, clock = time.monotonic() - clock, time.monotonic()
        timings.append(f"{name}: {seconds:.0f} s")
        say(f"✓ {name} ({seconds:.0f} s){f': {detail}' if detail else ''}")

    if shutil.disk_usage(DB.resolve().parent).free < FREE_BYTES:
        raise UpdateError("Levyllä on alle 3 Gt vapaata")
    for path in (work, new_app):
        path.unlink(missing_ok=True)
    try:
        _flush(DB)
        before = _stamp(DB)
        backups.mkdir(parents=True, exist_ok=True)
        copy_db(DB, backup)
        copy_db(backup, work)
        done("Varmuuskopio", str(backup))

        for name, arguments in steps((today or date.today()).year):
            output = ingest(arguments, work).strip().splitlines()
            done(name, output[-1].strip() if output else "")

        candidates, by_hand = disc.discover(work)
        hints = disc.describe(work, candidates)
        done("Uusien ohjelmien etsintä", f"{len(candidates)} tarkistettavaa")

        export_app_db(work, new_app)
        done("Sovelluskanta")
        old, new = app_content(APP), app_content(new_app)
        fewer = decreases(row_counts(DB), row_counts(work))
        fewer += decreases(_by_kind(old), _by_kind(new))
        if fewer and not allow_decrease:
            raise UpdateError("Määrät pienenivät:\n  - " + "\n  - ".join(fewer))
        report = check_coverage(work, new_app)
        done("Kattavuustarkastus", "ei puutteita")

        changed = old != new
        if changed:
            done("Testit", run_tests(new_app))
            if _stamp(DB) != before:
                raise UpdateError(f"{DB} muuttui ajon aikana, aja päivitys uudelleen")
            replaced = True    # tästä eteenpäin varmuuskopio jää talteen
            replace_db(work, DB)
            os.replace(new_app, APP)
            shutil.copyfile(APP, IOS_APP)
            done("Uusi aineisto käyttöön")

        if changed:
            lines += ["## Mitä tuli lisää", *(f"- {line}" for line in additions(old, new))]
        else:
            lines.append("## Ei uutta aineistoa, uutta versiota ei tarvita")
        if fewer:
            lines += ["", "## Määrät, jotka pienenivät luvalla", *(f"- {line}" for line in fewer)]
        lines += ["", f"Uusin äänestys: {latest_voting(new)} (ennen {latest_voting(old)})"]
        lines += ["", "## Mitä puuttuu tai on varmistamatta"]
        lines += [f"- {r.party} {r.year} {r.kind}: {r.reason}" for r in report.results
                  if r.state == "ei_varmistettu"]
        lines += [f"- {note}" for note in report.notes if "SELVITÄ" in note]
        lines += ["", f"## Tarkistettavat ohjelmaehdokkaat: {len(candidates)}"]
        if candidates:
            lines.append("Laji ja vuosi ovat arvauksia. Kantaan ei ole lisätty mitään.")
        lines += [f"- {c.party} {c.kind} {c.year}, {c.found_in}: {c.title}\n  {c.url}"
                  + (f"\n  {hints[c.url]}" if c.url in hints else "") for c in candidates]
        lines += [f"- Tarkista käsin: {site}" for site in by_hand]
        lines += ["", f"Kesto {time.monotonic() - started:.0f} s ({'; '.join(timings)})"]
        if changed:
            lines.append(f"Varmuuskopio: {backup}")
        REPORTS.mkdir(parents=True, exist_ok=True)
        path = REPORTS / f"{stamp}.md"
        path.write_text("\n".join(lines) + "\n")
        say("\n" + "\n".join(lines) + f"\n\nYhteenveto: {path}")
        return changed
    finally:
        if not replaced:    # voimassa oleva kanta on ennallaan, kopio olisi turha
            backup.unlink(missing_ok=True)
        for db in (work, new_app):
            for suffix in ("", "-wal", "-shm"):
                Path(f"{db}{suffix}").unlink(missing_ok=True)
