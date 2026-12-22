"""Valmiin tietokannan nouto MCP-käyttöön.

Kanta ladataan julkisesta GitHub-reposta (Git LFS) käyttäjän datakansioon. Tiedoston
nimessä on sisällön tunniste, joten uusi versio ei koskaan korvaa avoinna olevaa kantaa.
"""

import gzip
import hashlib
import os
import re
import shutil
import sys
import tempfile
from collections.abc import Callable
from pathlib import Path

import httpx

POINTER_URL = "https://raw.githubusercontent.com/trotor/vaalikone/main/data/vaalikone.db.gz"
DATA_URL = "https://media.githubusercontent.com/media/trotor/vaalikone/main/data/vaalikone.db.gz"

Progress = Callable[[int, int], None]


def data_dir() -> Path:
    if custom := os.environ.get("VAALIKONE_DATA_DIR"):
        return Path(custom).expanduser()
    if sys.platform == "win32":
        base = Path(os.environ.get("LOCALAPPDATA", Path.home() / "AppData/Local"))
    elif sys.platform == "darwin":
        base = Path.home() / "Library/Application Support"
    else:
        base = Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local/share"))
    return base / "vaalikone"


def installed_db() -> Path | None:
    """Käytössä oleva kanta: VAALIKONE_DB tai viimeksi ladattu. None = ei vielä ladattu."""
    if custom := os.environ.get("VAALIKONE_DB"):
        return Path(custom).expanduser().resolve()
    current = data_dir() / "nykyinen"
    if current.exists():
        db = data_dir() / current.read_text().strip()
        if db.exists():
            return db
    return None


def parse_pointer(text: str) -> tuple[str, int]:
    """Git LFS -osoittimen sha256 ja koko."""
    oid = re.search(r"^oid sha256:([0-9a-f]{64})$", text, re.M)
    size = re.search(r"^size (\d+)$", text, re.M)
    if not oid or not size:
        raise RuntimeError("Tietokannan osoitinta ei voitu lukea GitHubista.")
    return oid.group(1), int(size.group(1))


def download(progress: Progress | None = None, client: httpx.Client | None = None) -> Path:
    """Lataa uusin kanta, tarkista sha256 ja ota käyttöön. Ei lataa, jos se on jo koneella."""
    folder = data_dir()
    folder.mkdir(parents=True, exist_ok=True)
    own_client = client is None
    client = client or httpx.Client(timeout=60, follow_redirects=True)
    try:
        response = client.get(POINTER_URL)
        response.raise_for_status()
        oid, size = parse_pointer(response.text)
        db = folder / f"vaalikone-{oid[:12]}.db"
        if not db.exists():
            with tempfile.TemporaryDirectory(dir=folder, prefix="lataus-") as tmp:
                packed, unpacked = Path(tmp) / "db.gz", Path(tmp) / "db"
                digest, done = hashlib.sha256(), 0
                with client.stream("GET", DATA_URL) as stream, packed.open("wb") as out:
                    stream.raise_for_status()
                    for chunk in stream.iter_bytes(1 << 20):
                        out.write(chunk)
                        digest.update(chunk)
                        done += len(chunk)
                        if progress:
                            progress(done, size)
                if digest.hexdigest() != oid:
                    raise RuntimeError("Ladattu tietokanta on viallinen. Yritä uudelleen.")
                with gzip.open(packed, "rb") as src, unpacked.open("wb") as dst:
                    shutil.copyfileobj(src, dst, 1 << 20)
                os.replace(unpacked, db)
        marker = folder / f"nykyinen.{os.getpid()}"
        marker.write_text(db.name)
        os.replace(marker, folder / "nykyinen")
        return db
    finally:
        if own_client:
            client.close()
