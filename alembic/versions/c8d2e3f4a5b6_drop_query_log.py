"""drop query_log (selainchatti poistettu)

Revision ID: c8d2e3f4a5b6
Revises: b7e1c2d3f4a5
Create Date: 2026-12-22 23:00:00.000000

"""

from collections.abc import Sequence

from alembic import op

revision: str = "c8d2e3f4a5b6"
down_revision: str | Sequence[str] | None = "b7e1c2d3f4a5"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.execute("DROP TABLE IF EXISTS query_log")


def downgrade() -> None:
    # Chatin kyselyloki on poistettu tarkoituksella, sitä ei palauteta
    pass
