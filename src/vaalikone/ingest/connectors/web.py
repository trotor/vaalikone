import trafilatura

from vaalikone.ingest.connectors.http import decode_body, read_capped, safe_async_client
from vaalikone.ingest.url_validation import validate_public_url

# HTML-sivun maksimikoko (tavua); suuremmat hylätään ValueErrorilla.
MAX_HTML_BYTES = 10 * 1024 * 1024


async def fetch_and_extract(url: str) -> dict | None:
    """Fetch a URL and extract clean text content using trafilatura."""
    validate_public_url(url)
    # safe_async_client validoi myös jokaisen uudelleenohjauksen (SSRF)
    async with safe_async_client(timeout=30) as client:
        async with client.stream("GET", url) as resp:
            resp.raise_for_status()
            html = decode_body(resp, await read_capped(resp, MAX_HTML_BYTES))

    result = trafilatura.extract(
        html,
        include_comments=False,
        include_tables=True,
        output_format="txt",
    )

    if not result:
        return None

    title = trafilatura.extract_metadata(html)

    return {
        "text": result,
        "title": title.title if title and title.title else url,
        "url": url,
    }
