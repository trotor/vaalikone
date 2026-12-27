"""Kannan sisäisistä lähdetunnisteista ihmisen avattavat osoitteet.

Äänestysdokumenttien ja puheenvuorojen `sources.url` on yksilöivä tunniste
(api.eduskunta.fi/...), ei sivu. Käyttäjälle näytetään eduskunnan asia- tai pöytäkirjasivu.
Vanhat /FI/vaski/-osoitteet antavat 404:n (tarkistettu 27.12.2026).
"""

import re
from urllib.parse import unquote

_MATTER = re.compile(r"^https://api\.eduskunta\.fi/aanestykset/([A-ZÄÖ]+) (\d+)/(\d{4}) vp/")
_SPEECH = re.compile(r"^https://api\.eduskunta\.fi/puheenvuoro/PUH (\d+)/(\d{4})/")


def matter_url(document_ref: str | None) -> str | None:
    """'HE 315/2022 vp' -> asian käsittelytiedot eduskunta.fi:ssä."""
    m = re.match(r"^([A-ZÄÖ]+) (\d+)/(\d{4})", document_ref or "")
    if not m:
        return None
    return f"https://www.eduskunta.fi/valtiopaivaasiat/{m[1]}+{m[2]}/{m[3]}"


def public_url(url: str | None) -> str | None:
    plain = unquote(url or "")
    if m := _MATTER.match(plain):
        return matter_url(f"{m[1]} {m[2]}/{m[3]}")
    if m := _SPEECH.match(plain):  # puheenvuoron täysistunnon pöytäkirja
        return f"https://www.eduskunta.fi/valtiopaivaasiakirjat/PTK+{m[1]}/{m[2]}"
    return url
