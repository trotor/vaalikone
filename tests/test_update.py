import os
import sqlite3
from collections import Counter
from datetime import date

import pytest

from vaalikone import coverage as cov
from vaalikone import discover as disc
from vaalikone import update as upd
from vaalikone.discover import Candidate, is_wanted, sitemap_urls
from vaalikone.export.app_db import SCHEMA


def content(votings=("2026-1-1",), documents=()):
    return {"votings": Counter((v, f"{v[:4]}-12-0{v[-1]} 12:00") for v in votings),
            "documents": Counter(documents)}


def test_sitemap_index_and_pages():
    index = "<sitemapindex><sitemap><loc>https://x.fi/a.xml</loc></sitemap></sitemapindex>"
    assert sitemap_urls(index) == (["https://x.fi/a.xml"], [])
    pages = "<urlset><url><loc><![CDATA[https://x.fi/?a=1&amp;b=2]]></loc></url></urlset>"
    assert sitemap_urls(pages) == ([], ["https://x.fi/?a=1&b=2"])


@pytest.mark.parametrize(("url", "kind", "year"), [
    ("https://x.fi/Eduskuntavaaliohjelma-2027.pdf", "vaaliohjelma", "2027"),
    ("https://x.fi/kunta-ja-aluevaaliohjelma-2025/", "kuntavaaliohjelma", "2025"),
    ("https://x.fi/vaihtoehtobudjetti2028.pdf", "varjobudjetti", "2028"),
    ("https://x.fi/eu-vaaliohjelma/", "eurovaaliohjelma", "?"),
    ("https://x.fi/energiaohjelma/", "ohjelma?", "?"),
    ("https://x.fi/seurakuntavaaliohjelma-2026.pdf", "puolueohjelma", "2026"),
])
def test_candidate_guess(url, kind, year):
    found = Candidate("SDP", url, "", "sivusto")
    assert (found.kind, found.year) == (kind, year)


def test_wanted_urls():
    assert is_wanted("https://x.fi/valprogram-2027/")
    assert not is_wanted("https://x.fi/avainsanat/vaaliohjelma/")
    assert not is_wanted("https://x.fi/yhteystiedot/")


def test_seen_urls_are_kept(tmp_path, monkeypatch):
    monkeypatch.setattr(disc, "SEEN", tmp_path / "seen.txt")
    disc.mark_seen(["https://x.fi/b"])
    disc.mark_seen(["https://x.fi/a"])
    assert disc._seen() == {"https://x.fi/a", "https://x.fi/b"}


@pytest.mark.parametrize(("line", "fails"), [
    ("Done: 0 stored, 115 skipped, 0 failed.", False),
    ("Done: 0 stored, 114 skipped, 1 failed.", True),
    ("VAROITUS: vajaat vuodet {2026: (300, 592)}", True),
])
def test_partial_ingest_is_noticed(line, fails):
    assert bool(upd._FAILED.search(line)) == fails


def test_decreases_and_additions():
    doc = ("SDP", "vaaliohjelma", "Ohjelma", 2027, "https://x.fi/o", "teksti")
    old, new = content(), content(("2026-1-1", "2026-1-2"), [doc])
    assert upd.decreases(upd._by_kind(old), upd._by_kind(new)) == []
    assert upd.decreases(upd._by_kind(new), upd._by_kind(old)) == [
        "äänestykset kaikki: 2 → 1", "vaaliohjelma SDP: 1 → 0"]
    assert upd.additions(old, new) == [
        "Äänestyksiä 1 lisää", "SDP vaaliohjelma 2027: Ohjelma (https://x.fi/o)"]
    assert upd.latest_voting(new) == "2026-12-02"


def app_db(path, votings):
    path.unlink(missing_ok=True)
    with sqlite3.connect(path) as con:
        con.executescript(SCHEMA)
        con.executemany("INSERT INTO votings (id, voting_id, voted_at, has_result_page) "
                        "VALUES (?, ?, '2026-12-01 12:00', 1)", enumerate(votings, 1))
    con.close()


@pytest.fixture
def workspace(tmp_path, monkeypatch):
    """Kanta, jossa on yksi äänestys. Haku lisää rivit listasta `fetched`."""
    monkeypatch.chdir(tmp_path)
    (tmp_path / upd.IOS_APP).parent.mkdir(parents=True)
    with sqlite3.connect(upd.DB) as con:
        con.execute("PRAGMA journal_mode = WAL")
        con.execute("CREATE TABLE votings (voting_id TEXT)")
        con.execute("INSERT INTO votings VALUES ('2026-1-1')")
    con.close()
    app_db(upd.APP, ["2026-1-1"])
    fetched = []

    def ingest(arguments, db):
        assert db != upd.DB
        with sqlite3.connect(db) as con:
            con.executemany("INSERT INTO votings VALUES (?)", [(v,) for v in fetched])
        con.close()
        fetched.clear()
        return "Valmis"

    def export(source, target):
        with sqlite3.connect(source) as con:
            rows = [v for v, in con.execute("SELECT voting_id FROM votings")]
        con.close()
        app_db(target, rows)

    monkeypatch.setattr(upd, "FREE_BYTES", 0)
    monkeypatch.setattr(upd, "ingest", ingest)
    monkeypatch.setattr(upd, "export_app_db", export)
    monkeypatch.setattr(upd, "check_coverage", lambda db, app: cov.Report())
    monkeypatch.setattr(upd, "run_tests", lambda app: "1 passed")
    monkeypatch.setattr(disc, "discover", lambda db: ([], []))
    return fetched


def votings():
    con = sqlite3.connect(upd.DB)
    rows = [v for v, in con.execute("SELECT voting_id FROM votings")]
    con.close()
    return rows


def run(tmp_path):
    said = []
    return upd.update(said.append, tmp_path / "kopiot", today=date(2026, 12, 27)), "\n".join(said)


def test_new_data_replaces_old_and_keeps_backup(workspace, tmp_path):
    workspace.append("2026-1-2")
    changed, said = run(tmp_path)
    assert changed and "Äänestyksiä 1 lisää" in said
    assert votings() == ["2026-1-1", "2026-1-2"]
    assert upd.IOS_APP.read_bytes() == upd.APP.read_bytes()
    assert len(os.listdir(tmp_path / "kopiot")) == 1


def test_nothing_new(workspace, tmp_path):
    before = upd.APP.read_bytes()
    changed, said = run(tmp_path)
    assert not changed and "Ei uutta aineistoa" in said
    assert upd.APP.read_bytes() == before
    assert not upd.IOS_APP.exists()


@pytest.mark.parametrize("step", ["check_coverage", "run_tests", "export_app_db"])
def test_failure_keeps_old_data(workspace, tmp_path, monkeypatch, step):
    def fail(*_):
        raise upd.UpdateError("vika")

    before = upd.APP.read_bytes()
    monkeypatch.setattr(upd, step, fail)
    workspace.append("2026-1-2")
    with pytest.raises(upd.UpdateError):
        run(tmp_path)
    assert votings() == ["2026-1-1"]
    assert upd.APP.read_bytes() == before
    assert not list(tmp_path.glob("*tyo*"))
    assert not os.listdir(tmp_path / "kopiot")


def test_decrease_stops(workspace, tmp_path):
    app_db(upd.APP, ["2026-1-1", "2026-1-9"])
    with pytest.raises(upd.UpdateError, match="pienenivät"):
        run(tmp_path)
