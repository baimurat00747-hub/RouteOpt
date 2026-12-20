"""Persist planned trips and their completion time."""

import sqlalchemy as sa
from alembic import op

revision = "0001_trips"
down_revision = None
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "trips",
        sa.Column("id", sa.Uuid(), primary_key=True),
        sa.Column("started_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("finished_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("route", sa.JSON(), nullable=False),
    )


def downgrade() -> None:
    op.drop_table("trips")
