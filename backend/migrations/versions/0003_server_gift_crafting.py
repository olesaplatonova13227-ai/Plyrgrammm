"""Add server-owned gift lifecycle status and crafting audit events."""
from alembic import op
import sqlalchemy as sa

revision = "0003_server_gift_crafting"
down_revision = "0002_e2e_device_keys"
branch_labels = None
depends_on = None


def upgrade() -> None:
    bind = op.get_bind()
    inspector = sa.inspect(bind)
    tables = set(inspector.get_table_names())

    if "collectibles" in tables:
        columns = {column["name"] for column in inspector.get_columns("collectibles")}
        if "status" not in columns:
            op.add_column(
                "collectibles",
                sa.Column("status", sa.String(length=16), nullable=False, server_default="active"),
            )
        indexes = {index["name"] for index in sa.inspect(bind).get_indexes("collectibles")}
        if "ix_collectibles_status" not in indexes:
            op.create_index("ix_collectibles_status", "collectibles", ["status"])

    if "gift_craft_events" not in set(sa.inspect(bind).get_table_names()):
        op.create_table(
            "gift_craft_events",
            sa.Column("id", sa.String(length=32), primary_key=True),
            sa.Column("owner_id", sa.Integer(), sa.ForeignKey("users.id"), nullable=False),
            sa.Column("result_collectible_id", sa.String(length=36), sa.ForeignKey("collectibles.id"), nullable=False),
            sa.Column("input_collectible_ids_json", sa.Text(), nullable=False),
            sa.Column("input_serial_numbers_json", sa.Text(), nullable=False),
            sa.Column("input_count", sa.Integer(), nullable=False),
            sa.Column("from_rarity", sa.String(length=16), nullable=False),
            sa.Column("to_rarity", sa.String(length=16), nullable=False),
            sa.Column("created_at", sa.DateTime(), nullable=False),
        )
        op.create_index("ix_gift_craft_events_owner_id", "gift_craft_events", ["owner_id"])
        op.create_index("ix_gift_craft_events_result_collectible_id", "gift_craft_events", ["result_collectible_id"])
        op.create_index("ix_gift_craft_events_created_at", "gift_craft_events", ["created_at"])


    if "featured_collectibles" not in set(sa.inspect(bind).get_table_names()):
        op.create_table(
            "featured_collectibles",
            sa.Column("user_id", sa.Integer(), sa.ForeignKey("users.id"), primary_key=True),
            sa.Column("collectible_id", sa.String(length=36), sa.ForeignKey("collectibles.id"), nullable=False, unique=True),
            sa.Column("updated_at", sa.DateTime(), nullable=False),
        )


def downgrade() -> None:
    # Keep user inventory intact on downgrade; forward-only production migration.
    pass
