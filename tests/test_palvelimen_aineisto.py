import importlib.util
import sqlite3
from pathlib import Path

import pytest

from vaalikone.export.app_db import SCHEMA

spec = importlib.util.spec_from_file_location(
    "palvelimen_aineisto", Path(__file__).parent.parent / "scripts/palvelimen_aineisto.py")
script = importlib.util.module_from_spec(spec)
spec.loader.exec_module(script)

ABOUT = """Viimeisin äänestys: 2026-12-18
Aineisto koottu: 2026-12-27

KD: Kristillisdemokraatit, 1 dokumenttia, https://www.kd.fi"""
DOCUMENTS = {1: "Budjetti 2021 [KD, varjobudjetti, 2020]"}


@pytest.fixture
def app(tmp_path):
    path = tmp_path / "app.db"
    with sqlite3.connect(path) as db:
        db.executescript(SCHEMA)
        db.executemany("INSERT INTO meta VALUES (?, ?)", [
            ("schema_version", "2"), ("latest_voting", "2026-12-18 12:00"),
            ("created_at", "2026-12-27T20:00")])
        db.execute("INSERT INTO parties (abbreviation, name) VALUES ('KD', 'KD')")
        db.execute("INSERT INTO documents (id, title, party, type, language, body) "
                   "VALUES (1, 'Budjetti 2021', 'KD', 'varjobudjetti', 'fi', 'teksti')")
        db.execute("INSERT INTO votings (id, voting_id, has_result_page) VALUES (1, '2026-1-1', 1)")
    return path


def test_convert_keeps_the_data(app, tmp_path):
    out = tmp_path / "out.db"
    script.convert(app, out)
    with sqlite3.connect(out) as db:
        assert db.execute("SELECT value FROM meta WHERE key='schema_version'").fetchone() == ("1",)
        assert db.execute("SELECT count(*) FROM documents").fetchone() == (1,)
        assert db.execute("SELECT voting_id FROM votings").fetchall() == [("2026-1-1",)]
        assert "has_result_page" not in [r[1] for r in db.execute("PRAGMA table_info(votings)")]
    with pytest.raises(ValueError, match="rakenneversion"):
        script.convert(out, tmp_path / "again.db")


def test_same_data(app):
    assert script.differences(app, ABOUT, DOCUMENTS) == []


@pytest.mark.parametrize(("about", "documents", "message"), [
    (ABOUT.replace("12-18", "12-04"), DOCUMENTS, "Viimeisin äänestys"),
    (ABOUT.replace("1 dokumenttia", "2 dokumenttia"), DOCUMENTS, "KD: sovelluksessa 1"),
    (ABOUT, {1: "Puoluelehti"}, "Asiakirja 1"),
    ("", {}, "palvelimella -"),
])
def test_old_data_is_noticed(app, about, documents, message):
    assert any(message in fault for fault in script.differences(app, about, documents))
