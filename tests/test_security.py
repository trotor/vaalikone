import pytest
from httpx import ASGITransport, AsyncClient

from vaalikone.ingest.url_validation import UnsafeURLError, validate_public_url
from vaalikone.query.hybrid_search import escape_ilike

# --- ILIKE escaping ---

def test_escape_ilike_escapes_wildcards():
    assert escape_ilike("100%") == "100\\%"
    assert escape_ilike("a_b") == "a\\_b"
    assert escape_ilike("c\\d") == "c\\\\d"
    assert escape_ilike("normaali") == "normaali"


# --- SSRF URL validation ---

def test_validate_public_url_accepts_https():
    assert validate_public_url("https://www.eduskunta.fi/asiat", resolve_dns=False) == (
        "https://www.eduskunta.fi/asiat"
    )


@pytest.mark.parametrize("url", [
    "file:///etc/passwd",
    "ftp://example.com/x",
    "http://localhost/admin",
    "http://127.0.0.1:8080/",
    "http://169.254.169.254/latest/meta-data",  # cloud metadata
    "http://10.0.0.5/internal",
    "http://[::1]/",
    "http://0.0.0.0/",
    "notaurl",
])
def test_validate_public_url_rejects_dangerous(url):
    with pytest.raises(UnsafeURLError):
        validate_public_url(url, resolve_dns=False)


def test_validate_public_url_rejects_localhost_dns():
    with pytest.raises(UnsafeURLError):
        validate_public_url("http://foo.localhost/", resolve_dns=False)
    with pytest.raises(UnsafeURLError):
        validate_public_url("http://localhost.localdomain/", resolve_dns=False)


# --- API key auth ---

async def test_api_key_required_when_configured(monkeypatch):
    import vaalikone.api.deps as deps
    from vaalikone.core.config import get_settings

    monkeypatch.setenv("VAALIKONE_API_KEY", "testiavain")
    get_settings.cache_clear()
    try:
        from vaalikone.api.app import app

        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
            r = await ac.get("/api/v1/stats")
            assert r.status_code == 401
            r = await ac.get("/api/v1/stats", headers={"X-API-Key": "vaara-avain"})
            assert r.status_code == 401
            r = await ac.get("/api/v1/stats", headers={"X-API-Key": "testiavain"})
            assert r.status_code == 200
            # health stays open
            r = await ac.get("/health")
            assert r.status_code == 200
    finally:
        monkeypatch.delenv("VAALIKONE_API_KEY")
        get_settings.cache_clear()
        deps.get_settings.cache_clear()


# --- Regressiot 2026-12 (katselmointi) ---

async def test_non_ascii_api_key_is_401_not_500(monkeypatch):
    from vaalikone.core.config import get_settings

    monkeypatch.setenv("VAALIKONE_API_KEY", "testiavain")
    get_settings.cache_clear()
    try:
        from vaalikone.api.app import app

        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
            r = await ac.get("/api/v1/stats", headers={"X-API-Key": "äöå".encode()})
            assert r.status_code == 401
    finally:
        monkeypatch.delenv("VAALIKONE_API_KEY")
        get_settings.cache_clear()


async def test_search_rejects_overlong_query():
    from vaalikone.api.app import app

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        r = await ac.get("/api/v1/search", params={"q": "y" * 1000})
        assert r.status_code == 422


async def test_chat_is_removed():
    from vaalikone.api.app import app

    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        assert (await ac.get("/")).headers["location"] == "/docs"
        for path in ("/api/v1/chat", "/api/v1/chat/stream", "/api/v1/suggest"):
            assert (await ac.post(path, json={"question": "x"})).status_code == 404
