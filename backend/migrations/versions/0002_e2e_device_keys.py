"""Add public device key directory for direct-chat E2E groundwork."""
from alembic import op
import sqlalchemy as sa

revision = "0002_e2e_device_keys"
down_revision = "0001_baseline"
branch_labels = None
depends_on = None


def upgrade() -> None:
    # The non-destructive baseline imports current SQLAlchemy metadata, so on a
    # fresh database this table may already exist after revision 0001.
    inspector = sa.inspect(op.get_bind())
    if "e2e_device_keys" not in inspector.get_table_names():
        op.create_table(
            "e2e_device_keys",
            sa.Column("id", sa.Integer(), primary_key=True),
            sa.Column("user_id", sa.Integer(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
            sa.Column("device_id", sa.String(length=64), nullable=False),
            sa.Column("identity_public_key", sa.String(length=128), nullable=False),
            sa.Column("signed_prekey_public", sa.String(length=128), nullable=False),
            sa.Column("signed_prekey_signature", sa.String(length=160), nullable=False),
            sa.Column("created_at", sa.DateTime(), nullable=False),
            sa.Column("updated_at", sa.DateTime(), nullable=False),
            sa.UniqueConstraint("user_id", "device_id", name="uq_e2e_user_device"),
        )
        op.create_index("ix_e2e_device_keys_user_id", "e2e_device_keys", ["user_id"])


def downgrade() -> None:
    op.drop_index("ix_e2e_device_keys_user_id", table_name="e2e_device_keys")
    op.drop_table("e2e_device_keys")
