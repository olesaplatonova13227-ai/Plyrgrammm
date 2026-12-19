"""Add server-scheduled chat messages."""
from alembic import op
import sqlalchemy as sa

revision = "0005_scheduled_messages"
down_revision = "0004_chat_drafts"
branch_labels = None
depends_on = None


def upgrade() -> None:
    bind = op.get_bind()
    if "scheduled_messages" in sa.inspect(bind).get_table_names():
        return
    op.create_table(
        "scheduled_messages",
        sa.Column("id", sa.Integer(), primary_key=True),
        sa.Column("conversation_id", sa.Integer(), sa.ForeignKey("conversations.id", ondelete="CASCADE"), nullable=False),
        sa.Column("sender_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("content", sa.String(length=4000), nullable=False),
        sa.Column("scheduled_at", sa.DateTime(), nullable=False),
        sa.Column("status", sa.String(length=16), nullable=False, server_default="pending"),
        sa.Column("created_at", sa.DateTime(), nullable=False),
        sa.Column("sent_message_id", sa.Integer(), nullable=True),
    )
    op.create_index("ix_scheduled_messages_conversation_id", "scheduled_messages", ["conversation_id"])
    op.create_index("ix_scheduled_messages_sender_id", "scheduled_messages", ["sender_id"])
    op.create_index("ix_scheduled_messages_scheduled_at", "scheduled_messages", ["scheduled_at"])
    op.create_index("ix_scheduled_messages_status", "scheduled_messages", ["status"])


def downgrade() -> None:
    op.drop_index("ix_scheduled_messages_status", table_name="scheduled_messages")
    op.drop_index("ix_scheduled_messages_scheduled_at", table_name="scheduled_messages")
    op.drop_index("ix_scheduled_messages_sender_id", table_name="scheduled_messages")
    op.drop_index("ix_scheduled_messages_conversation_id", table_name="scheduled_messages")
    op.drop_table("scheduled_messages")
