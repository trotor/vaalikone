from pathlib import Path

import click

from vaalikone import coverage as cov

_MARKS = {"mukana": "mukana", "puuttuu": "PUUTTUU", "ei_kuulu": "ei kuulu olla",
          "ei_julkaistu": "ei vielä julkaistu", "ei_varmistettu": "ei varmistettu"}


def _table(header: list, rows: list[list]) -> str:
    widths = [max(len(str(row[i])) for row in [header, *rows]) for i in range(len(header))]
    return "\n".join(
        "  " + "  ".join(str(cell).ljust(width) for cell, width in zip(row, widths)).rstrip()
        for row in [header, *rows]
    )


@click.command()
@click.option("--db", type=click.Path(exists=True, dir_okay=False, path_type=Path),
              default=Path("vaalikone.db"), show_default=True, help="Täysi kanta")
@click.option("--app", type=click.Path(exists=True, dir_okay=False, path_type=Path),
              default=Path("vaalikone-app.db"), show_default=True, help="Sovelluksen kanta")
@click.option("--config", type=click.Path(exists=True, dir_okay=False, path_type=Path),
              default=cov.CONFIG, show_default=True, help="Odotettu aineisto")
@click.option("--online", is_flag=True,
              help="Vertaa äänestysten ja ryhmäpuheenvuorojen määriä eduskunnan rajapintaan")
def coverage(db: Path, app: Path, config: Path, online: bool):
    """Tarkista, että odotettu aineisto on kannassa ja sovelluksessa (virhe, jos puuttuu)."""
    expected = cov.load_config(config)
    report = cov.check(db, app, expected, cov.fetch_official_counts() if online else None)

    for kind, title in (("vaaliohjelma", "Eduskuntavaaliohjelmat (vaalivuosi)"),
                        ("varjobudjetti", "Vaihtoehtobudjetit (budjettivuosi)")):
        rows = [r for r in report.results if r.kind == kind]
        years = sorted({r.year for r in rows})
        state = {(r.party, r.year): _MARKS[r.state] for r in rows}
        click.echo(f"\n{title}")
        click.echo(_table(["", *years], [
            [party, *(state.get((party, year), "-") for year in years)]
            for party in dict.fromkeys(r.party for r in rows)
        ]))
        for r in rows:
            if r.state in ("puuttuu", "ei_varmistettu"):
                click.echo(f"  {r.party} {r.year} {_MARKS[r.state]}: {r.reason}")

    for kind, (years, rows) in report.counts.items():
        click.echo(f"\nMäärät sovelluksessa: {kind}")
        click.echo(_table(["", *years], rows))

    if not online:
        click.echo("\nEduskunnan määriä ei verrattu (lisää --online).")
    for title, items in (("Huomiot", report.notes), ("Virheet", report.errors)):
        click.echo(f"\n{title}: {len(items)}")
        for item in items:
            click.echo(f"  - {item}")
    if report.errors:
        raise click.exceptions.Exit(1)
