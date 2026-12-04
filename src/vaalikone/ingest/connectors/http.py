"""Yhteiset HTTP-asetukset puolueiden sivuja hakeville konnektoreille."""

import httpx

from vaalikone.ingest.url_validation import validate_public_url

# Osa puolueiden sivuista (esim. avoinpuolue.fi) palauttaa 403 httpx:n oletus-UA:lle.
HARVESTER_HEADERS = {"User-Agent": "Mozilla/5.0 (compatible; vaalikone-harvester/1.0)"}


async def _validate_request_url(request: httpx.Request) -> None:
    """SSRF-suoja jokaiselle pyynnölle, myös uudelleenohjausten jokaiselle hypylle."""
    validate_public_url(str(request.url))


def safe_async_client(**kwargs) -> httpx.AsyncClient:
    """httpx.AsyncClient, joka validoi jokaisen pyynnön URL:n (myös redirectit).

    Oletuksena seuraa uudelleenohjauksia ja käyttää HARVESTER_HEADERS-otsakkeita;
    muut kwargs (timeout, transport, ...) välitetään sellaisenaan.
    """
    kwargs.setdefault("follow_redirects", True)
    kwargs.setdefault("headers", HARVESTER_HEADERS)
    hooks = dict(kwargs.pop("event_hooks", None) or {})
    hooks["request"] = [_validate_request_url, *hooks.get("request", [])]
    return httpx.AsyncClient(event_hooks=hooks, **kwargs)


class ResponseTooLargeError(ValueError):
    """Vastauksen runko ylittää sallitun koon."""


async def read_capped(resp: httpx.Response, max_bytes: int) -> bytes:
    """Lue streamatun vastauksen runko, mutta enintään max_bytes tavua.

    Nostaa ResponseTooLargeError, jos Content-Length tai luettu data ylittää rajan.
    aiter_bytes() palauttaa puretun datan, joten myös gzip-pommi rajautuu.
    """
    declared = resp.headers.get("content-length")
    if declared and declared.isdigit() and int(declared) > max_bytes:
        raise ResponseTooLargeError(
            f"Response too large: Content-Length {declared} > {max_bytes} bytes ({resp.url})"
        )
    parts: list[bytes] = []
    total = 0
    async for chunk in resp.aiter_bytes():
        total += len(chunk)
        if total > max_bytes:
            raise ResponseTooLargeError(
                f"Response too large: over {max_bytes} bytes ({resp.url})"
            )
        parts.append(chunk)
    return b"".join(parts)


def decode_body(resp: httpx.Response, body: bytes) -> str:
    """Dekoodaa runko kuten resp.text: otsakkeen charset, muuten utf-8."""
    encoding = resp.charset_encoding or "utf-8"
    try:
        return body.decode(encoding, errors="replace")
    except LookupError:
        return body.decode("utf-8", errors="replace")
