"""Sync sticker favorites and recently used stickers across devices."""
from alembic import op
import sqlalchemy as sa

revision = "0008_sticker_preferences"
down_revision = "0007_telegram_sticker_packs"
branch_labels = None
depends_on = None


def upgrade() -> None:
    bind = op.get_bind()
    if "sticker_preferences" not in set(sa.inspect(bind).get_table_names()):
        op.create_table(
            "sticker_preferences",
            sa.Column("id", sa.Integer(), primary_key=True),
            sa.Column("user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
            sa.Column("kind", sa.String(length=12), nullable=False),
            sa.Column("sticker_key", sa.String(length=200), nullable=False),
            sa.Column("position", sa.Integer(), nullable=False, server_default="0"),
            sa.Column("updated_at", sa.DateTime(), nullable=False),
            sa.UniqueConstraint("user_id", "kind", "sticker_key", name="uq_sticker_preference_user_kind_key"),
        )
        op.create_index("ix_sticker_preferences_user_id", "sticker_preferences", ["user_id"])
        op.create_index("ix_sticker_preferences_kind", "sticker_preferences", ["kind"])


def downgrade() -> None:
    bind = op.get_bind()
    if "sticker_preferences" in set(sa.inspect(bind).get_table_names()):
        op.drop_index("ix_sticker_preferences_kind", table_name="sticker_preferences")
        op.drop_index("ix_sticker_preferences_user_id", table_name="sticker_preferences")
        op.drop_table("sticker_preferences")
