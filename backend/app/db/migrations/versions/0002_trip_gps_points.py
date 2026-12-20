from alembic import op
import sqlalchemy as sa


revision = "0002_trip_gps_points"
down_revision = "0001_trips"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "trip_gps_points",

        sa.Column(
            "id",
            sa.Integer(),
            primary_key=True,
        ),

        sa.Column(
            "trip_id",
            sa.Uuid(),
            sa.ForeignKey(
                "trips.id",
                ondelete="CASCADE",
            ),
            nullable=False,
        ),

        sa.Column(
            "latitude",
            sa.Float(),
            nullable=False,
        ),

        sa.Column(
            "longitude",
            sa.Float(),
            nullable=False,
        ),

        sa.Column(
            "accuracy_m",
            sa.Float(),
            nullable=False,
        ),

        sa.Column(
            "speed_mps",
            sa.Float(),
            nullable=True,
        ),

        sa.Column(
            "heading",
            sa.Float(),
            nullable=True,
        ),

        sa.Column(
            "recorded_at",
            sa.DateTime(timezone=True),
            nullable=False,
        ),

        sa.UniqueConstraint(
            "trip_id",
            "recorded_at",
            name="uq_trip_gps_timestamp",
        ),

        sa.CheckConstraint(
            "latitude BETWEEN -90 AND 90",
            name="ck_gps_latitude",
        ),

        sa.CheckConstraint(
            "longitude BETWEEN -180 AND 180",
            name="ck_gps_longitude",
        ),

        sa.CheckConstraint(
            "accuracy_m >= 0",
            name="ck_gps_accuracy",
        ),

        sa.CheckConstraint(
            "speed_mps >= 0",
            name="ck_gps_speed",
        ),
    )


def downgrade() -> None:
    op.drop_table("trip_gps_points")