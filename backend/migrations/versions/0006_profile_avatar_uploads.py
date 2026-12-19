"""Store uploaded profile avatar files."""
from alembic import op
import sqlalchemy as sa

revision = "0006_profile_avatar_uploads"
down_revision = "0005_scheduled_messages"
branch_labels = None
depends_on = None


def upgrade() -> None:
    columns = {column["name"] for column in sa.inspect(op.get_bind()).get_columns("users")}
    if "avatar_storage_name" not in columns:
        op.add_column("users", sa.Column("avatar_storage_name", sa.String(length=80), nullable=True))


def downgrade() -> None:
    columns = {column["name"] for column in sa.inspect(op.get_bind()).get_columns("users")}
    if "avatar_storage_name" in columns:
        op.drop_column("users", "avatar_storage_name")
