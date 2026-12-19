"""Persist per-user chat drafts across devices."""
from alembic import op
import sqlalchemy as sa

revision = "0004_chat_drafts"
down_revision = "0003_server_gift_crafting"
branch_labels = None
depends_on = None


def upgrade() -> None:
    bind = op.get_bind()
    if "chat_drafts" in sa.inspect(bind).get_table_names():
        return
    op.create_table(
        "chat_drafts",
        sa.Column("conversation_id", sa.Integer(), nullable=False),
        sa.Column("user_id", sa.Integer(), nullable=False),
        sa.Column("content", sa.Text(), nullable=False, server_default=""),
        sa.Column("reply_to_id", sa.Integer(), nullable=True),
        sa.Column("updated_at", sa.DateTime(), nullable=False),
        sa.ForeignKeyConstraint(["conversation_id"], ["conversations.id"], ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["user_id"], ["users.id"], ondelete="CASCADE"),
        sa.PrimaryKeyConstraint("conversation_id", "user_id", name="pk_chat_drafts"),
    )


def downgrade() -> None:
    bind = op.get_bind()
    if "chat_drafts" in sa.inspect(bind).get_table_names():
        op.drop_table("chat_drafts")
