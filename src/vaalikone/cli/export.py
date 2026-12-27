from pathlib import Path

import click

from vaalikone.export.app_db import export_app_db


@click.group()
def export():
    """Vie data muihin sovelluksiin."""


@export.command("app")
@click.option(
    "--source",
    type=click.Path(exists=True, dir_okay=False, path_type=Path),
    default=Path("vaalikone.db"),
    show_default=True,
    help="Täysi SQLite-kanta",
)
@click.option(
    "--out",
    type=click.Path(dir_okay=False, path_type=Path),
    default=Path("vaalikone-app.db"),
    show_default=True,
)
def export_app(source: Path, out: Path):
    """Kevyt vain luettava kanta mobiilisovellukselle (tekstihaku FTS5:llä)."""
    try:
        counts = export_app_db(source, out)
    except ValueError as error:
        raise click.ClickException(str(error)) from error
    click.echo(
        f"{out}: {counts['parties']} puoluetta, {counts['documents']} dokumenttia, "
        f"{counts['votings']} äänestystä, {out.stat().st_size / 1e6:.1f} Mt"
    )
