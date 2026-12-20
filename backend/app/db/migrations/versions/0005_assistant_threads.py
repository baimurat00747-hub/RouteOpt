import sqlalchemy as sa
from alembic import op

revision = "0005_assistant_threads"
down_revision = "0004_admin_role"
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        "assistant_threads",
        sa.Column("id", sa.Uuid, primary_key=True),
        sa.Column(
            "user_id", sa.Uuid, sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False
        ),
        sa.Column("title", sa.String(120), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("checkpoint_id", sa.String(64), nullable=False),
    )
    op.create_index("ix_assistant_threads_owner", "assistant_threads", ["user_id", "updated_at"])


def downgrade():
    op.drop_table("assistant_threads")
