"""Adopt/create the current PlyrGram schema and legacy additive columns.

This baseline is intentionally non-destructive: existing user data and tables are
retained. New installations receive the complete SQLAlchemy metadata schema.
"""
from alembic import op

revision = "0001_baseline"
down_revision = None
branch_labels = None
depends_on = None


def upgrade() -> None:
    # Import lazily so Alembic can load metadata without application startup side effects.
    from app.main import Base, migrate_legacy_user_columns

    Base.metadata.create_all(bind=op.get_bind(), checkfirst=True)
    # Preserve compatibility with databases created by earlier 1.0.0 builds.
    migrate_legacy_user_columns(op.get_bind())


def downgrade() -> None:
    # Baseline downgrade deliberately preserves production data. Create a new
    # forward migration for schema changes; never drop all user tables here.
    pass
