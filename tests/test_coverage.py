import json
import sqlite3

import pytest
import yaml
from click.testing import CliRunner
from sqlalchemy.ext.asyncio import AsyncSession

from vaalikone.cli.main import cli
from vaalikone.coverage import FIRST_YEAR, check, load_config
from vaalikone.db.engine import create_db_engine
from vaalikone.export.app_db import GOVERNMENTS, export_app_db
from vaalikone.models import Base
from vaalikone.models.document import ContentType, Document
from vaalikone.models.embedding import Embedding
from vaalikone.models.party import Party
from vaalikone.models.source import Source, SourceType
from vaalikone.models.voting import Voting

URL = "https://example.org/budjetti.pdf"
TEXT = "Esitämme verotuksen keventämistä. " * 200


def row(state="mukana", **extra):
    base = {"puolue": "SDP", "vuosi": 2026, "laji": "varjobudjetti", "odotus": state,
            "perustelu": "Oppositiossa", "lahde": "https://example.org"}
    return {"aineisto": [base | ({"asiakirja": URL} if state == "mukana" else {}) | extra]}


@pytest.fixture
async def dbs(tmp_path):
    main = tmp_path / "vaalikone.db"
    engine = create_db_engine(f"sqlite+aiosqlite:///{main}")
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    async with AsyncSession(engine) as session:
        party = Party(name="Sosialidemokraatit", abbreviation="SDP")
        source = Source(source_type=SourceType.PDF, url=URL)
        session.add_all([party, Party(name="Kokoomus", abbreviation="KOK"), source])
        await session.flush()
        doc = Document(source_id=source.id, party_id=party.id, title="Vaihtoehtobudjetti 2026",
                       content_text=TEXT, content_type=ContentType.VARJOBUDJETTI,
                       metadata_={"year": 2025, "budget_year": 2026})
        session.add_all([doc, Voting(voting_id="2026-1-1", title="Mietintö")])
        await session.flush()
        session.add(Embedding(document_id=doc.id, chunk_index=0, chunk_text="x", model_name="m"))
        await session.commit()
    await engine.dispose()
    return main, tmp_path / "app.db"


def run(dbs, config, sql=None, official=None):
    main, app = dbs
    if sql:
        with sqlite3.connect(main) as con:
            con.execute(*sql)
    export_app_db(main, app)
    return check(main, app, config, official)


def test_expected_document_is_found(dbs):
    report = run(dbs, row())
    assert [r.state for r in report.results] == ["mukana"]
    assert report.errors == []


@pytest.mark.parametrize(("sql", "message"), [
    (("UPDATE documents SET content_type = 'MUU'",), "lajilla MUU"),
    (("UPDATE documents SET metadata = ?", (json.dumps({"budget_year": 2025}),)), "väärä vuosi"),
    (("UPDATE documents SET content_text = 'Lue lisää'",), "teksti vain 9"),
    (("UPDATE documents SET content_text = ''",), "teksti vain 0"),
    (("UPDATE documents SET party_id = (SELECT id FROM parties WHERE abbreviation = 'KOK')",),
     "väärä puolue KOK"),
    (("UPDATE sources SET url = 'https://example.org/muu.pdf'",), "ei kannassa"),
])
def test_missing_or_broken_document_is_an_error(dbs, sql, message):
    report = run(dbs, row(), sql)
    assert report.results[0].state == "puuttuu"
    assert any(message in error for error in report.errors)


def test_document_missing_only_from_app(dbs):
    main, app = dbs
    export_app_db(main, app)
    with sqlite3.connect(app) as con:
        con.execute("DELETE FROM documents")
    errors = check(main, app, row()).errors
    assert any("ei sovelluksessa" in error for error in errors)
    assert any("hakuindeksi" in error for error in errors)


def test_unverified_and_unpublished_are_not_errors(dbs):
    for state in ("ei_varmistettu", "ei_julkaistu"):
        report = run(dbs, row(state))
        assert (report.results[0].state, report.errors) == (state, [])


def test_unexpected_budget_of_government_party(dbs):
    assert any("ei kuulu olla" in error for error in run(dbs, row("ei_kuulu")).errors)


def test_content_faults(dbs):
    assert any("merkityshaussa" in error
               for error in run(dbs, row(), ("DELETE FROM embeddings",)).errors)
    assert any("lähdeosoite puuttuu" in error
               for error in run(dbs, row(), ("UPDATE sources SET url = NULL",)).errors)


def test_unlisted_election_programme(dbs):
    config = row(asiakirja="https://example.org/muu.pdf")
    report = run(dbs, config, ("UPDATE documents SET content_type = 'VAALIOHJELMA'",))
    assert any("ei ole odotuksissa: SDP" in error for error in report.errors)


def test_speech_without_embedding(dbs):
    speech = ("INSERT INTO documents (id, title, party_id, source_id, content_type, content_text, "
              "language) SELECT 'p', 'Puhe', party_id, source_id, 'PUHEENVUORO', 'Arvoisa', "
              "language FROM documents",)
    assert any("1 äänestystä tai puheenvuoroa" in error
               for error in run(dbs, row(), speech).errors)


def test_same_text_twice(dbs):
    copy = ("INSERT INTO documents (id, title, party_id, source_id, content_type, content_text, "
            "language, metadata) SELECT 'b', title, party_id, source_id, content_type, "
            "content_text, language, metadata FROM documents")
    assert any("sama teksti kahdesti" in error for error in run(dbs, row(), (copy,)).errors)


def test_official_counts(dbs):
    enough = {"votings": {2026: 1}, "speeches": {2026: 0}}
    assert run(dbs, row(), official=enough).errors == []
    more = {"votings": {2026: 3}, "speeches": {2026: 0}}
    assert run(dbs, row(), official=more).errors == [
        "Äänestykset 2026: kannassa 1, eduskunnalla 3"]


def test_command_exit_code(dbs, tmp_path):
    main, app = dbs
    export_app_db(main, app)
    config = tmp_path / "kattavuus.yaml"
    args = ["coverage", "--db", str(main), "--app", str(app), "--config", str(config)]
    config.write_text(yaml.safe_dump(row()))
    assert CliRunner().invoke(cli, args).exit_code == 0
    config.write_text(yaml.safe_dump(row(asiakirja="https://example.org/puuttuu.pdf")))
    result = CliRunner().invoke(cli, args)
    assert result.exit_code == 1
    assert "PUUTTUU" in result.output


def test_config_needs_reason_and_source(tmp_path):
    path = tmp_path / "k.yaml"
    path.write_text(yaml.safe_dump(row(perustelu="")))
    with pytest.raises(ValueError, match="Perustelu"):
        load_config(path)


PARTIES = {"KOK", "PS", "SDP", "KESK", "VIHR", "VAS", "RKP", "KD", "LIIK"}


def test_expectations_cover_every_party_and_year():
    rows = {(r["puolue"], r["vuosi"], r["laji"]) for r in load_config()["aineisto"]}
    assert {(p, y, "vaaliohjelma") for p in PARTIES for y in (2019, 2023, 2027)} <= rows
    assert {(p, y, "varjobudjetti") for p in PARTIES
            for y in range(FIRST_YEAR + 1, 2028)} <= rows


def test_budgets_are_expected_only_from_opposition():
    for r in load_config()["aineisto"]:
        if r["laji"] != "varjobudjetti":
            continue
        autumn = f"{r['vuosi'] - 1}-11-15"
        government = next(p for first, end, p in GOVERNMENTS if first <= autumn < end)
        assert (r["odotus"] == "ei_kuulu") == (r["puolue"] in government), (r["puolue"], r["vuosi"])
