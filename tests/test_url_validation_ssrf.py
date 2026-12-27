"""SSRF-suoja: IP-tarkistukset ja uudelleenohjausten validointi (ei verkkoa, ei DB:tä)."""

import functools
import socket

import httpx
import pymupdf
import pytest

from vaalikone.ingest.connectors import crawler, http, pdf, web
from vaalikone.ingest.url_validation import UnsafeURLError, validate_public_url

# --- _is_blocked_ip (IP-literaalit, ei DNS:ää) ---


@pytest.mark.parametrize("url", [
    "http://100.64.0.1/",            # CGNAT
    "http://100.127.255.254/",       # CGNAT
    "http://[::ffff:127.0.0.1]/",    # IPv4-mapped loopback
    "http://[::ffff:10.0.0.1]/",     # IPv4-mapped private
    "http://[::ffff:100.64.0.1]/",   # IPv4-mapped CGNAT
    "http://192.0.2.1/",             # TEST-NET-1
    "http://198.18.0.1/",            # benchmark
])
def test_non_global_ips_blocked(url):
    with pytest.raises(UnsafeURLError):
        validate_public_url(url, resolve_dns=False)


@pytest.mark.parametrize("url", ["http://8.8.8.8/", "https://[2001:4860:4860::8888]/"])
def test_global_ips_allowed(url):
    assert validate_public_url(url, resolve_dns=False) == url


def test_dns_resolving_to_cgnat_blocked(monkeypatch):
    def fake_getaddrinfo(host, port, *args, **kwargs):
        return [(socket.AF_INET, socket.SOCK_STREAM, 6, "", ("100.64.1.2", port))]

    monkeypatch.setattr(socket, "getaddrinfo", fake_getaddrinfo)
    with pytest.raises(UnsafeURLError):
        validate_public_url("http://sisainen.example/")


# --- Uudelleenohjausten validointi ---


def _redirecting_transport(seen: list[str], target: str = "http://127.0.0.1/admin"):
    def handler(request: httpx.Request) -> httpx.Response:
        seen.append(str(request.url))
        if request.url.host == "8.8.8.8":
            return httpx.Response(302, headers={"Location": target})
        return httpx.Response(200, text="<html><body>SALAISTA</body></html>")

    return httpx.MockTransport(handler)


def _patch_client(monkeypatch, module, transport):
    monkeypatch.setattr(
        module, "safe_async_client", functools.partial(http.safe_async_client, transport=transport)
    )


async def test_safe_client_blocks_redirect_to_loopback():
    seen: list[str] = []
    async with http.safe_async_client(transport=_redirecting_transport(seen)) as client:
        with pytest.raises(UnsafeURLError):
            await client.get("http://8.8.8.8/")
    assert seen == ["http://8.8.8.8/"]


async def test_safe_client_blocks_redirect_to_dns_name_resolving_private(monkeypatch):
    def fake_getaddrinfo(host, port, *args, **kwargs):
        return [(socket.AF_INET, socket.SOCK_STREAM, 6, "", ("169.254.169.254", port))]

    monkeypatch.setattr(socket, "getaddrinfo", fake_getaddrinfo)
    seen: list[str] = []
    transport = _redirecting_transport(seen, target="http://metadata.example/latest")
    async with http.safe_async_client(transport=transport) as client:
        with pytest.raises(UnsafeURLError):
            await client.get("http://8.8.8.8/")
    assert seen == ["http://8.8.8.8/"]


async def test_web_connector_blocks_redirect_to_loopback(monkeypatch):
    seen: list[str] = []
    _patch_client(monkeypatch, web, _redirecting_transport(seen))
    with pytest.raises(UnsafeURLError):
        await web.fetch_and_extract("http://8.8.8.8/")
    assert seen == ["http://8.8.8.8/"]


async def test_pdf_connector_blocks_redirect_to_loopback(monkeypatch):
    seen: list[str] = []
    _patch_client(monkeypatch, pdf, _redirecting_transport(seen))
    with pytest.raises(UnsafeURLError):
        await pdf.fetch_and_extract_pdf("http://8.8.8.8/ohjelma.pdf")
    assert seen == ["http://8.8.8.8/ohjelma.pdf"]


async def test_crawler_skips_redirect_to_loopback(monkeypatch):
    seen: list[str] = []
    _patch_client(monkeypatch, crawler, _redirecting_transport(seen))
    results = await crawler.crawl_site("http://8.8.8.8/", max_depth=0, min_content_length=1)
    assert results == []
    assert seen == ["http://8.8.8.8/"]


def test_yle_is_not_ingested():
    for url in ("https://yle.fi/a/1", "https://areena.yle.fi/1"):
        with pytest.raises(UnsafeURLError):
            validate_public_url(url, resolve_dns=False)
    assert validate_public_url("https://kyle.fi/a", resolve_dns=False)


# --- Vastauksen kokoraja ---

PAGE = (
    "<html><head><title>Ohjelma</title></head><body><article>"
    + "<p>Puolueen vaaliohjelma: verotus, koulutus ja terveydenhuolto. </p>" * 20
    + "</article></body></html>"
)


def _static_transport(body: bytes, content_type: str = "text/html; charset=utf-8"):
    def handler(request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, content=body, headers={"Content-Type": content_type})

    return httpx.MockTransport(handler)


async def test_web_connector_happy_path(monkeypatch):
    _patch_client(monkeypatch, web, _static_transport(PAGE.encode()))
    result = await web.fetch_and_extract("http://8.8.8.8/ohjelma")
    assert result is not None
    assert "vaaliohjelma" in result["text"]
    assert result["url"] == "http://8.8.8.8/ohjelma"


async def test_web_connector_rejects_oversized_body(monkeypatch):
    _patch_client(monkeypatch, web, _static_transport(PAGE.encode()))
    monkeypatch.setattr(web, "MAX_HTML_BYTES", 100)
    with pytest.raises(ValueError, match="too large"):
        await web.fetch_and_extract("http://8.8.8.8/ohjelma")


async def test_read_capped_without_content_length():
    async def gen():
        for _ in range(10):
            yield b"x" * 50

    def handler(request: httpx.Request) -> httpx.Response:
        return httpx.Response(200, content=gen())  # chunked, ei Content-Length

    async with http.safe_async_client(transport=httpx.MockTransport(handler)) as client:
        async with client.stream("GET", "http://8.8.8.8/") as resp:
            assert "content-length" not in resp.headers
            with pytest.raises(http.ResponseTooLargeError):
                await http.read_capped(resp, 200)


def _tiny_pdf() -> bytes:
    doc = pymupdf.open()
    page = doc.new_page()
    page.insert_text((72, 72), "Vaaliohjelma 2027")
    doc.set_metadata({"title": "Testiohjelma"})
    data = doc.tobytes()
    doc.close()
    return data


async def test_pdf_connector_happy_path_and_cap(monkeypatch):
    data = _tiny_pdf()
    _patch_client(monkeypatch, pdf, _static_transport(data, "application/pdf"))
    result = await pdf.fetch_and_extract_pdf("http://8.8.8.8/ohjelma.pdf")
    assert result is not None
    assert "Vaaliohjelma" in result["text"]
    assert result["title"] == "Testiohjelma"

    monkeypatch.setattr(pdf, "MAX_PDF_BYTES", len(data) - 1)
    with pytest.raises(ValueError, match="too large"):
        await pdf.fetch_and_extract_pdf("http://8.8.8.8/ohjelma.pdf")
