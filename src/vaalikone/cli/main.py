import click

from vaalikone.cli.compare_embeddings import compare_embeddings
from vaalikone.cli.coverage import coverage
from vaalikone.cli.documents import documents
from vaalikone.cli.export import export
from vaalikone.cli.ingest import ingest
from vaalikone.cli.search import search
from vaalikone.cli.seed import seed
from vaalikone.cli.sources import sources
from vaalikone.cli.stats import stats
from vaalikone.cli.update import update


@click.group()
def cli():
    """Vaalikone — Suomen poliittisen datan työkalu."""
    pass


cli.add_command(seed)
cli.add_command(ingest)
cli.add_command(sources)
cli.add_command(stats)
cli.add_command(search)
cli.add_command(documents)
cli.add_command(compare_embeddings)
cli.add_command(export)
cli.add_command(coverage)
cli.add_command(update)


if __name__ == "__main__":
    cli()
