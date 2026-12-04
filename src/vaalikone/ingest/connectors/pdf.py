import pymupdf  # PyMuPDF

from vaalikone.ingest.connectors.http import read_capped, safe_async_client
from vaalikone.ingest.url_validation import validate_public_url

# PDF:n maksimikoko (tavua); suuremmat hylätään ValueErrorilla.
MAX_PDF_BYTES = 60 * 1024 * 1024


async def fetch_and_extract_pdf(url: str) -> dict | None:
    """Download a PDF from URL and extract text using PyMuPDF."""
    validate_public_url(url)
    # safe_async_client validoi myös jokaisen uudelleenohjauksen (SSRF)
    async with safe_async_client(timeout=60) as client:
        async with client.stream("GET", url) as resp:
            resp.raise_for_status()
            pdf_bytes = await read_capped(resp, MAX_PDF_BYTES)

    return extract_pdf_bytes(pdf_bytes, url)


def extract_pdf_bytes(pdf_bytes: bytes, source_url: str = "") -> dict | None:
    """Extract text from PDF bytes."""
    text_parts = []
    with pymupdf.open(stream=pdf_bytes, filetype="pdf") as doc:
        for page in doc:
            text = page.get_text()
            if text.strip():
                text_parts.append(text)
        metadata = doc.metadata

    full_text = "\n\n".join(text_parts)
    if not full_text.strip():
        return None

    # Try to get title from metadata
    title = metadata.get("title", "") if metadata else ""
    if not title:
        title = source_url.split("/")[-1].replace(".pdf", "").replace("-", " ").replace("_", " ")

    return {
        "text": full_text,
        "title": title,
        "url": source_url,
        "pages": len(text_parts),
    }
