"""add structured OCR fields to medicine_records

Revision ID: 0002_medicine_ocr_fields
Revises: 148e182823c0
Create Date: 2026-12-16 02:05:00.000000
"""
from alembic import op
import sqlalchemy as sa


revision = "0002_medicine_ocr_fields"
down_revision = "148e182823c0"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("medicine_records", sa.Column("administered_dose", sa.String(length=100), nullable=True))
    op.add_column("medicine_records", sa.Column("dosage_form", sa.String(length=80), nullable=True))
    op.add_column("medicine_records", sa.Column("frequency", sa.String(length=100), nullable=True))
    op.add_column("medicine_records", sa.Column("route", sa.String(length=80), nullable=True))
    op.add_column("medicine_records", sa.Column("duration", sa.String(length=100), nullable=True))
    op.add_column("medicine_records", sa.Column("ocr_metadata", sa.JSON(), nullable=True))


def downgrade() -> None:
    op.drop_column("medicine_records", "ocr_metadata")
    op.drop_column("medicine_records", "duration")
    op.drop_column("medicine_records", "route")
    op.drop_column("medicine_records", "frequency")
    op.drop_column("medicine_records", "dosage_form")
    op.drop_column("medicine_records", "administered_dose")
