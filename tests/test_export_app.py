import sqlite3

import pytest
from click.testing import CliRunner
from sqlalchemy.ext.asyncio import AsyncSession

from vaalikone.cli.main import cli
from vaalikone.db.engine import create_db_engine
from vaalikone.export.app_db import SCHEMA_VERSION, Row, _language, drop_duplicates, export_app_db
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
         "https://www.eduskunta.fi/valtiopaivaasiakirjat/PTK+105/2021"),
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


async def test_no_result_page_before_a_cancelled_voting(source_db, tmp_path):
    with sqlite3.connect(source_db) as db:
        db.execute("UPDATE votings SET document_ref = 'HE 1/2026 vp', voted_at = '2026-02-0'"
                   " || substr(voting_id, -1) || ' 10:00:00'")
    export_app_db(source_db, tmp_path / "app.db")
    with sqlite3.connect(tmp_path / "app.db") as db:  # 2026-1-2 on mitätöity ja myöhempi
        assert db.execute("SELECT voting_id, has_result_page FROM votings").fetchall() == [
            ("2026-1-1", 0)
        ]


def test_swedish_text_marked_finnish():
    assert _language("Vi vill ha skolor och vägar.", "fi") == "sv"
    assert _language("Haluamme kouluja ja teitä. Yrkeshögskolan Novia och", "fi") == "fi"


async def test_export_stops_when_government_list_is_outdated(source_db, tmp_path):
    with sqlite3.connect(source_db) as db:
        db.execute("""UPDATE votings SET voted_at = '2026-05-01 10:00:00',
                      government_opposition = '{"Hallitusryhmät": {"jaa": 40, "ei": 1}}'
                      WHERE voting_id = '2026-1-1'""")
    with pytest.raises(ValueError, match="GOVERNMENTS"):  # SDP ei ole hallituksessa 2026
        export_app_db(source_db, tmp_path / "app.db")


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


TEXT = " ".join(f"sana{i}" for i in range(200))


def row(title, body=TEXT, year=2023, party="SDP", kind="vaaliohjelma"):
    return Row(title, party, kind, year, None, "fi", f"https://example.org/{title}", body)


def kept(*rows):
    return [r.title for r in drop_duplicates(list(rows))[0]]


def test_same_programme_from_two_sources_is_kept_once():
    pdf = row("pdf", TEXT.replace("sana50 ", "sa-\nna50 ").replace("sana90 ", "sa\u00ad\nna90 "))
    web = row("web")
    assert drop_duplicates([pdf, web]) == ([web], [(pdf, web)])
    assert kept(row("lyhyt"), row("pitkä", TEXT + " lisäksi johdanto")) == ["pitkä"]


def test_undated_copy_gives_way_to_dated():
    assert kept(row("vuodeton", TEXT + " rekisteri", year=None), row("2023")) == ["2023"]
    assert kept(row("a", year=None), row("b", year=None)) == ["a"]


def test_different_documents_are_kept():
    # Samat vakiokappaleet, mutta puolet tekstistä eri
    other = " ".join([*TEXT.split()[:100], *(f"muu{i}" for i in range(100))])
    # Uudistettu ohjelma: vuodeton ei saa kadota, vaikka valtaosa tekstistä on samaa
    revised = " ".join([*TEXT.split()[:150], *(f"muu{i}" for i in range(20))])
    for a, b in [
        (row("a"), row("b", other)),
        (row("a"), row("b", year=2019)),
        (row("a"), row("b", party="KOK")),
        (row("a"), row("b", kind="puolueohjelma")),
        (row("a", kind="puheenvuoro"), row("b", kind="puheenvuoro")),
        (row("a", party=None), row("b", party=None)),
        (row("a"), row("b", revised, year=None)),
        (row("a", "lyhyt"), row("b", "lyhyt")),
    ]:
        assert kept(a, b) == ["a", "b"]
    assert kept(row("a"), row("b", revised)) == ["a"]
