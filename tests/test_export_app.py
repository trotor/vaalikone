import sqlite3

import pytest
from click.testing import CliRunner
from sqlalchemy.ext.asyncio import AsyncSession

from vaalikone.cli.main import cli
from vaalikone.db.engine import create_db_engine
from vaalikone.export.app_db import SCHEMA_VERSION, export_app_db
from vaalikone.models import Base
from vaalikone.models.document import ContentType, Document
from vaalikone.models.party import Party
from vaalikone.models.source import Source, SourceType
from vaalikone.models.voting import Voting

GROUPS = {"sd": {"name": "SDP:n ryhmä", "party": "SDP", "jaa": 40, "ei": 1, "tyhja": 0,
                 "poissa": 2}}


@pytest.fixture
async def source_db(tmp_path):
    path = tmp_path / "vaalikone.db"
    engine = create_db_engine(f"sqlite+aiosqlite:///{path}")
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    async with AsyncSession(engine) as session:
        party = Party(name="Sosialidemokraatit", abbreviation="SDP")
        source = Source(source_type=SourceType.PDF, url="https://example.org/o.pdf")
        speech = Source(source_type=SourceType.API,
                        url="https://api.eduskunta.fi/puheenvuoro/PUH 105/2021/7/1/2")
        session.add_all([party, source, speech])
        await session.flush()

        def doc(title, body, kind, **extra):
            return Document(source_id=source.id, party_id=party.id, title=title,
                            content_text=body, content_type=kind, **extra)

        session.add_all([
            doc("Vaaliohjelma", "Sää on kaunis.", ContentType.VAALIOHJELMA,
                metadata_={"year": 2027}),
            doc("Vaihtoehtobudjetti 2026", "Verotus kevenee.", ContentType.VARJOBUDJETTI),
            Document(source_id=speech.id, party_id=party.id, title="Ryhmäpuheenvuoro",
                     content_text="Arvoisa puhemies!", content_type=ContentType.PUHEENVUORO,
                     metadata_={"year": 2021}),
            doc("Uutiset", "Kopioitu uutinen", ContentType.MUU),
            doc("Tyhjä", " ", ContentType.PUOLUEOHJELMA),
            Voting(voting_id="2026-1-1", title="Mietintö", item_title="Verolaki",
                   result={"jaa": 100, "ei": 80, "tyhja": 1, "poissa": 18},
                   group_results=GROUPS),
            Voting(voting_id="2026-1-2", title="Peruttu", cancelled=True),
        ])
        await session.commit()
    await engine.dispose()
    return path


@pytest.fixture
def app_db(source_db, tmp_path):
    target = tmp_path / "app.db"
    export_app_db(source_db, target)
    connection = sqlite3.connect(target)
    yield connection
    connection.close()


def test_exports_only_political_documents_with_year(app_db):
    rows = app_db.execute("SELECT title, party, type, year, url FROM documents ORDER BY year")
    assert rows.fetchall() == [
        ("Ryhmäpuheenvuoro", "SDP", "puheenvuoro", 2021,
         "https://www.eduskunta.fi/FI/vaski/Poytakirja/Documents/PTK_105+2021.pdf"),
        ("Vaihtoehtobudjetti 2026", "SDP", "varjobudjetti", 2026, "https://example.org/o.pdf"),
        ("Vaaliohjelma", "SDP", "vaaliohjelma", 2027, "https://example.org/o.pdf"),
    ]


def test_search_keeps_finnish_letters_apart(app_db):
    count = "SELECT count(*) FROM documents_fts WHERE documents_fts MATCH ?"
    assert app_db.execute(count, ["sää"]).fetchone() == (1,)
    assert app_db.execute(count, ["saa"]).fetchone() == (0,)
    assert app_db.execute(count, ["verotu*"]).fetchone() == (1,)


def test_votings_have_totals_and_groups(app_db):
    assert app_db.execute("SELECT voting_id, jaa, ei, tyhja, poissa FROM votings").fetchall() == [
        ("2026-1-1", 100, 80, 1, 18)
    ]
    assert app_db.execute("SELECT party, jaa, ei, tyhja, poissa FROM voting_groups").fetchall() == [
        ("SDP", 40, 1, 0, 2)
    ]
    assert app_db.execute(
        "SELECT count(*) FROM votings_fts WHERE votings_fts MATCH 'verol*'"
    ).fetchone() == (1,)


def test_no_personal_data_tables(app_db):
    tables = {name for (name,) in app_db.execute("SELECT name FROM sqlite_master")}
    assert not tables & {"campaign_finances", "candidates", "votes", "embeddings", "query_log"}
    assert app_db.execute("SELECT value FROM meta WHERE key = 'schema_version'").fetchone() == (
        str(SCHEMA_VERSION),
    )


def test_failed_export_keeps_old_file(tmp_path):
    broken = tmp_path / "broken.db"
    broken.write_bytes(b"")
    target = tmp_path / "app.db"
    target.write_bytes(b"vanha")
    with pytest.raises(sqlite3.OperationalError):
        export_app_db(broken, target)
    assert target.read_bytes() == b"vanha"
    assert not (tmp_path / "app.db.tmp").exists()


def test_cli_refuses_to_overwrite_source(source_db):
    result = CliRunner().invoke(
        cli, ["export", "app", "--source", str(source_db), "--out", str(source_db)]
    )
    assert result.exit_code == 1
    assert "sama tiedosto" in result.output
