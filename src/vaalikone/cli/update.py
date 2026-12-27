from pathlib import Path

import click

from vaalikone import discover as disc
from vaalikone import update as upd


@click.command()
@click.option("--backups", type=click.Path(file_okay=False, path_type=Path), default=upd.BACKUPS,
              show_default=True, help="Varmuuskopioiden kansio repon ulkopuolella")
@click.option("--allow-decrease", is_flag=True,
              help="Hyväksy määrien pieneneminen (vain, kun poisto tai lajin korjaus on tarkoitus)")
@click.option("--seen", "seen", multiple=True, metavar="OSOITE",
              help="Merkitse tarkistettu ohjelmaehdokas ohitetuksi, älä päivitä (toistettava)")
def update(backups: Path, allow_decrease: bool, seen: tuple[str, ...]):
    """Päivitä aineisto: haut, tarkastukset, sovelluskanta ja yhteenveto."""
    if seen:
        disc.mark_seen(list(seen))
        click.echo(f"Merkitty ohitetuksi: {len(seen)}")
        return
    try:
        upd.update(click.echo, backups, allow_decrease)
    except Exception as e:
        reason = str(e) if isinstance(e, upd.UpdateError) else f"{type(e).__name__}: {e}"
        raise click.ClickException(
            f"Päivitys pysähtyi, vanha aineisto on voimassa.\n{reason}") from e
