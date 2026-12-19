"""Store expiring signup email verification challenges separately from accounts."""

import sqlalchemy as sa
from alembic import op

revision = "0003_signup_email_codes"
down_revision = "0002_medicine_ocr_fields"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "signup_email_codes",
        sa.Column("email", sa.String(254), primary_key=True),
        sa.Column("code_hash", sa.String(64), nullable=False),
        sa.Column("requested_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("expires_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("attempts", sa.Integer(), nullable=False),
    )
    op.create_index("ix_signup_email_codes_expires_at", "signup_email_codes", ["expires_at"])


def downgrade() -> None:
    op.drop_index("ix_signup_email_codes_expires_at", table_name="signup_email_codes")
    op.drop_table("signup_email_codes")
