"""Add an explicit administrator role to user accounts."""

import sqlalchemy as sa
from alembic import op

revision = "0004_admin_role"
down_revision = "0003_users_auth"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "users",
        sa.Column("is_admin", sa.Boolean(), nullable=False, server_default=sa.false()),
    )


def downgrade() -> None:
    op.drop_column("users", "is_admin")
