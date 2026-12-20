from datetime import UTC, datetime
from uuid import uuid4

from sqlalchemy import (
    JSON,
    Column,
    DateTime,
    Integer,
    Uuid,
    Float,
    ForeignKey,
    UniqueConstraint,
    CheckConstraint,
    String,
    Boolean,
)

from sqlalchemy.orm import declarative_base


Base = declarative_base()


class RoadSegment(Base):
    __tablename__ = "road_segments"

    id = Column(Integer, primary_key=True)


class TrafficReading(Base):
    __tablename__ = "traffic_readings"

    id = Column(Integer, primary_key=True)


class Arterial(Base):
    __tablename__ = "arterials"

    id = Column(Integer, primary_key=True)


class User(Base):
    __tablename__ = "users"

    id = Column(
        Uuid,
        primary_key=True,
        default=uuid4,
    )

    email = Column(
        String(254),
        unique=True,
        nullable=False,
    )

    full_name = Column(
        String(100),
        nullable=False,
    )

    is_admin = Column(Boolean, nullable=False, default=False)

    password_hash = Column(
        String(255),
        nullable=False,
    )

    is_active = Column(
        Boolean,
        nullable=False,
        default=True,
    )

    created_at = Column(
        DateTime(timezone=True),
        nullable=False,
        default=lambda: datetime.now(UTC),
    )


class RefreshSession(Base):
    __tablename__ = "refresh_sessions"

    id = Column(
        Uuid,
        primary_key=True,
        default=uuid4,
    )

    user_id = Column(
        Uuid,
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )

    token_hash = Column(
        String(64),
        unique=True,
        nullable=False,
    )

    created_at = Column(
        DateTime(timezone=True),
        nullable=False,
        default=lambda: datetime.now(UTC),
    )

    expires_at = Column(
        DateTime(timezone=True),
        nullable=False,
    )

    revoked_at = Column(
        DateTime(timezone=True),
        nullable=True,
    )


class Trip(Base):
    __tablename__ = "trips"

    id = Column(Uuid, primary_key=True)

    user_id = Column(
        Uuid,
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=True,
        index=True,
    )

    started_at = Column(
        DateTime(timezone=True),
        nullable=False,
    )

    finished_at = Column(
        DateTime(timezone=True),
        nullable=True,
    )

    route = Column(JSON, nullable=False)


class TripGPSPoint(Base):
    __tablename__ = "trip_gps_points"

    __table_args__ = (
        UniqueConstraint(
            "trip_id",
            "recorded_at",
            name="uq_trip_gps_timestamp",
        ),
        CheckConstraint(
            "latitude BETWEEN -90 AND 90",
            name="ck_gps_latitude",
        ),
        CheckConstraint(
            "longitude BETWEEN -180 AND 180",
            name="ck_gps_longitude",
        ),
        CheckConstraint(
            "accuracy_m >= 0",
            name="ck_gps_accuracy",
        ),
        CheckConstraint(
            "speed_mps >= 0",
            name="ck_gps_speed",
        ),
    )

    id = Column(Integer, primary_key=True)

    trip_id = Column(
        Uuid,
        ForeignKey("trips.id", ondelete="CASCADE"),
        nullable=False,
    )

    latitude = Column(Float, nullable=False)
    longitude = Column(Float, nullable=False)

    accuracy_m = Column(Float, nullable=False)

    speed_mps = Column(Float, nullable=True)
    heading = Column(Float, nullable=True)

    recorded_at = Column(
        DateTime(timezone=True),
        nullable=False,
    )

class AssistantThread(Base):
    __tablename__ = "assistant_threads"

    id = Column(Uuid, primary_key=True)
    user_id = Column(Uuid, ForeignKey("users.id", ondelete="CASCADE"), nullable=False)
    title = Column(String(120), nullable=False)
    updated_at = Column(DateTime(timezone=True), nullable=False)
    checkpoint_id = Column(String(64), nullable=False)
