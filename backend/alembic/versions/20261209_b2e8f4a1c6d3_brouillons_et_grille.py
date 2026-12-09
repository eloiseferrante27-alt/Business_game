"""brouillons de preuve et grille d'appréciation configurable (cahier G-MIX v1.0, EVA-02, EVA-03)

Revision ID: b2e8f4a1c6d3
Revises: a7d3c1e5f902
Create Date: 2026-12-09 09:00:00
"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision: str = "b2e8f4a1c6d3"
down_revision: str | None = "a7d3c1e5f902"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    # ajouts seulement : les appréciations existantes gardent leurs quatre colonnes (grille par défaut)
    op.create_table(
        "evidence_drafts",
        sa.Column("id", sa.UUID(), server_default=sa.text("gen_random_uuid()"), nullable=False),
        sa.Column("lobby_id", sa.UUID(), nullable=False),
        sa.Column("attempt_id", sa.String(length=32), nullable=False),
        sa.Column("author_id", sa.UUID(), nullable=False),
        sa.Column("draft_key", sa.String(length=64), nullable=False),
        sa.Column("content", postgresql.JSONB(astext_type=sa.Text()), nullable=False),
        sa.Column("revision", sa.Integer(), server_default=sa.text("1"), nullable=False),
        sa.Column("last_key", sa.String(length=64), nullable=True),
        sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.text("now()"), nullable=False),
        sa.ForeignKeyConstraint(["lobby_id"], ["lobbies.id"], ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["author_id"], ["users.id"], ondelete="CASCADE"),
        sa.PrimaryKeyConstraint("id"),
        sa.UniqueConstraint("lobby_id", "attempt_id", "author_id", "draft_key", name="uq_evidence_drafts_key"),
    )
    op.create_index(op.f("ix_evidence_drafts_lobby_id"), "evidence_drafts", ["lobby_id"], unique=False)
    op.add_column(
        "evaluations",
        sa.Column(
            "scores", postgresql.JSONB(astext_type=sa.Text()), server_default=sa.text("'{}'::jsonb"), nullable=False
        ),
    )
    op.add_column("evaluations", sa.Column("grid_revision", sa.Integer(), server_default=sa.text("0"), nullable=False))


def downgrade() -> None:
    op.drop_column("evaluations", "grid_revision")
    op.drop_column("evaluations", "scores")
    op.drop_index(op.f("ix_evidence_drafts_lobby_id"), table_name="evidence_drafts")
    op.drop_table("evidence_drafts")
