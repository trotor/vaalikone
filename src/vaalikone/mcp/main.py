"""`vaalikone-mcp`: käynnistää MCP-palvelimen mistä kansiosta tahansa.

    vaalikone-mcp --lataa    lataa tai päivittää tietokannan ja lopettaa
    vaalikone-mcp            palvelin (stdio), jonka agentti käynnistää itse
"""

import argparse
import os
import sys

from vaalikone.mcp.data import download, installed_db

INSTALL = "uvx --from git+https://github.com/trotor/vaalikone vaalikone-mcp --lataa"


def _show_progress(done: int, total: int) -> None:
    end = "\n" if done >= total else ""
    print(f"\rLadataan tietokantaa: {done / 1e6:.0f}/{total / 1e6:.0f} Mt", end=end,
          file=sys.stderr, flush=True)


def main() -> None:
    parser = argparse.ArgumentParser(
        prog="vaalikone-mcp", description="Suomen politiikan data koodausagentille (MCP)."
    )
    parser.add_argument("--lataa", action="store_true",
                        help="lataa tai päivitä tietokanta ja lopeta")
    args = parser.parse_args()

    if args.lataa:
        try:
            db = download(_show_progress)
        except Exception as error:
            sys.exit(f"Lataus epäonnistui: {error}")
        print(f"Tietokanta on valmis: {db}")
        return

    db = installed_db()
    if db is None or not db.exists():
        sys.exit(f"Tietokanta puuttuu. Lataa se ensin:\n  {INSTALL}")

    # Agentti käynnistää palvelimen omassa kansiossaan. Siellä voi olla toisen projektin
    # .env, joten sen arvot ohitetaan: ympäristömuuttuja voittaa .env-tiedoston.
    os.environ["DATABASE_URL"] = f"sqlite+aiosqlite:///{db}"
    os.environ["MCP_ALLOW_INGEST"] = "false"

    from vaalikone.mcp.server import mcp

    mcp.run(show_banner=False)


if __name__ == "__main__":
    main()
