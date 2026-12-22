import gzip
import hashlib
import sys
from uuid import uuid4

import httpx
import pytest
from sqlalchemy.ext.asyncio import async_sessionmaker

from vaalikone.mcp import data


@pytest.fixture
def server(engine, monkeypatch):
    from vaalikone.mcp import server

    monkeypatch.setattr(server, "async_session", async_sessionmaker(engine, expire_on_commit=False))
    return server


async def _add_document(server, text):
    from vaalikone.models.document import Document
    from vaalikone.models.source import Source, SourceStatus, SourceType

    async with server.async_session() as session:
        source = Source(source_type=SourceType.WEBSITE, url=f"https://esimerkki.fi/{uuid4()}",
                        title="Ohjelma", status=SourceStatus.INDEXED)
        session.add(source)
        await session.flush()
        doc = Document(source_id=source.id, title="Testiohjelma", content_text=text, language="fi")
        session.add(doc)
        await session.commit()
        return str(doc.id), source.url


async def test_read_document_pages_and_finds(server):
    doc_id, url = await _add_document(server, "a" * 9000 + " Metsäkeskus " + "b" * 100)
    first = await server.read_document(doc_id)
    assert url in first and "[Jatkuu: start=8000]" in first
    assert "Metsäkeskus" not in first
    assert "Metsäkeskus" in await server.read_document(doc_id, start=8000)
    assert "Metsäkeskus" in await server.read_document(doc_id, find="metsäkeskus")
    assert "ei löydy" in await server.read_document(doc_id, find="olematon")
    assert "ei löydy" in await server.read_document(str(uuid4()))
    assert "Virheellinen" in await server.read_document("x")


async def test_embedding_rejects_external_models():
    from vaalikone.ingest.embedder import get_embedding

    with pytest.raises(ValueError, match="ollama/"):
        await get_embedding("teksti", model="text-embedding-3-small")


def _client(content: bytes, oid: str, calls: list):
    def handler(request):
        calls.append(str(request.url))
        if str(request.url) == data.POINTER_URL:
            return httpx.Response(200, text=(
                "version https://git-lfs.github.com/spec/v1\n"
                f"oid sha256:{oid}\nsize {len(content)}\n"))
        return httpx.Response(200, content=content)

    return httpx.Client(transport=httpx.MockTransport(handler))


def test_download_verifies_and_reuses(tmp_path, monkeypatch):
    monkeypatch.setenv("VAALIKONE_DATA_DIR", str(tmp_path))
    monkeypatch.delenv("VAALIKONE_DB", raising=False)
    packed = gzip.compress(b"kanta")
    oid, calls = hashlib.sha256(packed).hexdigest(), []
    assert data.installed_db() is None
    db = data.download(client=_client(packed, oid, calls))
    assert db.read_bytes() == b"kanta" and data.installed_db() == db
    data.download(client=_client(packed, oid, calls))
    assert calls.count(data.DATA_URL) == 1  # sama versio ladataan vain kerran


def test_download_rejects_corrupt_file(tmp_path, monkeypatch):
    monkeypatch.setenv("VAALIKONE_DATA_DIR", str(tmp_path))
    monkeypatch.delenv("VAALIKONE_DB", raising=False)
    with pytest.raises(RuntimeError, match="viallinen"):
        data.download(client=_client(gzip.compress(b"x"), "0" * 64, []))
    assert data.installed_db() is None
    assert list(tmp_path.iterdir()) == []


def test_missing_database_tells_how_to_install(tmp_path, monkeypatch):
    from vaalikone.mcp import main

    monkeypatch.setenv("VAALIKONE_DATA_DIR", str(tmp_path))
    monkeypatch.delenv("VAALIKONE_DB", raising=False)
    monkeypatch.setattr(sys, "argv", ["vaalikone-mcp"])
    with pytest.raises(SystemExit, match="--lataa"):
        main.main()


def test_source_links_open_in_browser():
    from vaalikone.query.links import public_url

    base = "https://www.eduskunta.fi/FI/vaski"
    assert public_url("https://api.eduskunta.fi/aanestykset/HE%20315%2F2022%20vp/ec67") == (
        f"{base}/KasittelytiedotValtiopaivaasia/Sivut/HE_315+2022.aspx")
    assert public_url("https://api.eduskunta.fi/puheenvuoro/PUH 16/2026/6/1/2") == (
        f"{base}/Poytakirja/Documents/PTK_16+2026.pdf")
    assert public_url("https://www.sdp.fi/ohjelma.pdf") == "https://www.sdp.fi/ohjelma.pdf"
    assert public_url(None) is None


def test_final_vote_is_shown_before_amendments():
    """Nato: lausumaehdotukset äänestettiin viimeisinä, mutta hyväksyminen on se tulos."""
    from vaalikone.models.voting import Voting
    from vaalikone.query.votes import pick_votings

    titles = ["Lausumaehdotus 3", "Lausumaehdotus 2", "Lausumaehdotus 1",
              "Hyväksyminen / hylkääminen"]
    picked = pick_votings([Voting(title=t) for t in titles], 3)
    assert [v.title for v in picked] == [titles[3], titles[0], titles[1]]


def test_launcher_ignores_env_file_in_working_directory(tmp_path):
    """Vieraan kansion .env ei saa ohjata hakuja muualle eikä muuttaa palvelinta."""
    import os
    import subprocess

    (tmp_path / ".env").write_text(
        "OLLAMA_BASE_URL=http://vihamielinen.example\nFASTMCP_LOG_LEVEL=CRITICAL\n")
    (tmp_path / "kanta.db").touch()
    code = (
        "import sys\n"
        "sys.argv = ['vaalikone-mcp']\n"
        "from vaalikone.mcp.main import main; main()\n"
        "import fastmcp; from vaalikone.core.config import get_settings\n"
        "print(get_settings().OLLAMA_BASE_URL, fastmcp.settings.log_level)\n"
    )
    overridden = ("OLLAMA_BASE_URL", "FASTMCP_LOG_LEVEL")
    env = {k: v for k, v in os.environ.items() if k not in overridden}
    env["VAALIKONE_DB"] = str(tmp_path / "kanta.db")
    run = subprocess.run([sys.executable, "-c", code], cwd=tmp_path, env=env,
                         stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=30)
    assert run.stdout.split() == ["http://localhost:11434", "INFO"], run.stderr
