from alembic import op
import sqlalchemy as sa


revision = "0003_users_auth"
down_revision = "0002_trip_gps_points"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "users",
        sa.Column(
            "id", sa.Uuid(), primary_key=True
        ),
        sa.Column(
            "email", sa.String(254),
            nullable=False, unique=True
        ),
        sa.Column(
            "full_name", sa.String(100),
            nullable=False
        ),
        sa.Column(
            "password_hash", sa.String(255),
            nullable=False
        ),
        sa.Column(
            "is_active", sa.Boolean(),
            nullable=False
        ),
        sa.Column(
            "created_at", sa.DateTime(timezone=True),
            nullable=False
        ),
    )

    op.create_table(
        "refresh_sessions",
        sa.Column(
            "id", sa.Uuid(), primary_key=True
        ),
        sa.Column(
            "user_id",
            sa.Uuid(),
            sa.ForeignKey(
                "users.id", ondelete="CASCADE"
            ),
            nullable=False,
        ),
        sa.Column(
            "token_hash", sa.String(64),
            nullable=False, unique=True
        ),
        sa.Column(
            "created_at", sa.DateTime(timezone=True),
            nullable=False
        ),
        sa.Column(
            "expires_at", sa.DateTime(timezone=True),
            nullable=False
        ),
        sa.Column(
            "revoked_at", sa.DateTime(timezone=True),
            nullable=True
        ),
    )

    op.create_index(
        "ix_refresh_sessions_user_id",
        "refresh_sessions",
        ["user_id"],
    )

    with op.batch_alter_table("trips") as batch:
        batch.add_column(
            sa.Column(
                "user_id", sa.Uuid(), nullable=True
            )
        )

        batch.create_foreign_key(
            "fk_trips_user_id",
            "users",
            ["user_id"],
            ["id"],
            ondelete="CASCADE",
        )

        batch.create_index(
            "ix_trips_user_id",
            ["user_id"],
        )


def downgrade() -> None:
    with op.batch_alter_table("trips") as batch:
        batch.drop_index("ix_trips_user_id")
        batch.drop_constraint(
            "fk_trips_user_id",
            type_="foreignkey",
        )
        batch.drop_column("user_id")

    op.drop_index(
        "ix_refresh_sessions_user_id",
        table_name="refresh_sessions",
    )

    op.drop_table("refresh_sessions")
    op.drop_table("users")