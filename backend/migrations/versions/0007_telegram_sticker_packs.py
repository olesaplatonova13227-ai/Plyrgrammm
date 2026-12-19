"""Add user-installed Telegram sticker packs and sticker files."""
from alembic import op
import sqlalchemy as sa

revision = "0007_telegram_sticker_packs"
down_revision = "0006_profile_avatar_uploads"
branch_labels = None
depends_on = None


def upgrade() -> None:
    bind = op.get_bind()
    tables = set(sa.inspect(bind).get_table_names())
    if "sticker_packs" not in tables:
        op.create_table(
            "sticker_packs",
            sa.Column("id", sa.String(length=32), primary_key=True),
            sa.Column("owner_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
            sa.Column("source_short_name", sa.String(length=64), nullable=False),
            sa.Column("title", sa.String(length=64), nullable=False),
            sa.Column("sticker_type", sa.String(length=16), nullable=False, server_default="regular"),
            sa.Column("is_installed", sa.Boolean(), nullable=False, server_default=sa.true()),
            sa.Column("created_at", sa.DateTime(), nullable=False),
            sa.UniqueConstraint("owner_id", "source_short_name", name="uq_sticker_pack_owner_source"),
        )
        op.create_index("ix_sticker_packs_owner_id", "sticker_packs", ["owner_id"])
    tables = set(sa.inspect(bind).get_table_names())
    if "sticker_pack_items" not in tables:
        op.create_table(
            "sticker_pack_items",
            sa.Column("id", sa.String(length=32), primary_key=True),
            sa.Column("pack_id", sa.String(length=32), sa.ForeignKey("sticker_packs.id", ondelete="CASCADE"), nullable=False),
            sa.Column("source_file_unique_id", sa.String(length=128), nullable=False),
            sa.Column("storage_name", sa.String(length=180), nullable=False, unique=True),
            sa.Column("content_type", sa.String(length=80), nullable=False),
            sa.Column("emoji", sa.String(length=32), nullable=False, server_default=""),
            sa.Column("position", sa.Integer(), nullable=False, server_default="0"),
            sa.UniqueConstraint("pack_id", "source_file_unique_id", name="uq_sticker_pack_item_source"),
        )
        op.create_index("ix_sticker_pack_items_pack_id", "sticker_pack_items", ["pack_id"])


def downgrade() -> None:
    bind = op.get_bind()
    tables = set(sa.inspect(bind).get_table_names())
    if "sticker_pack_items" in tables:
        op.drop_index("ix_sticker_pack_items_pack_id", table_name="sticker_pack_items")
        op.drop_table("sticker_pack_items")
    if "sticker_packs" in tables:
        op.drop_index("ix_sticker_packs_owner_id", table_name="sticker_packs")
        op.drop_table("sticker_packs")
