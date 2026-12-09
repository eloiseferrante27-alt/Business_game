"""preuves, feuilles et évaluations (cahier G-MIX v1.0, DAT-03)

Revision ID: a7d3c1e5f902
Revises: e0954cb90d63
Create Date: 2026-12-08 16:00:00
"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision: str = "a7d3c1e5f902"
down_revision: str | None = "e0954cb90d63"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    # tables nouvelles seulement : aucune sauvegarde existante n'est modifiée (DAT-05)
    op.create_table(
        "worksheets",
        sa.Column("id", sa.UUID(), server_default=sa.text("gen_random_uuid()"), nullable=False),
        sa.Column("lobby_id", sa.UUID(), nullable=False),
        sa.Column("attempt_id", sa.String(length=32), nullable=False),
        sa.Column("author_id", sa.UUID(), nullable=False),
        sa.Column("sheet_key", sa.String(length=64), nullable=False),
        sa.Column("mission_id", sa.String(length=40), nullable=True),
        sa.Column("cells", postgresql.JSONB(astext_type=sa.Text()), nullable=False),
        sa.Column("revision", sa.Integer(), server_default=sa.text("1"), nullable=False),
        sa.Column("last_key", sa.String(length=64), nullable=True),
        sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.text("now()"), nullable=False),
        sa.ForeignKeyConstraint(["lobby_id"], ["lobbies.id"], ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["author_id"], ["users.id"], ondelete="CASCADE"),
        sa.PrimaryKeyConstraint("id"),
        sa.UniqueConstraint("lobby_id", "attempt_id", "author_id", "sheet_key", name="uq_worksheets_key"),
    )
    op.create_index(op.f("ix_worksheets_lobby_id"), "worksheets", ["lobby_id"], unique=False)
    op.create_table(
        "evidence",
        sa.Column("id", sa.UUID(), server_default=sa.text("gen_random_uuid()"), nullable=False),
        sa.Column("lobby_id", sa.UUID(), nullable=False),
        sa.Column("attempt_id", sa.String(length=32), nullable=False),
        sa.Column("objective_id", sa.String(length=40), nullable=False),
        sa.Column("mission_id", sa.String(length=40), nullable=True),
        sa.Column("author_id", sa.UUID(), nullable=False),
        sa.Column("role_id", sa.String(length=64), nullable=True),
        sa.Column("week", sa.SmallInteger(), nullable=True),
        sa.Column("step", sa.String(length=16), nullable=True),
        sa.Column("revision", sa.Integer(), server_default=sa.text("1"), nullable=False),
        sa.Column("parent_id", sa.UUID(), nullable=True),
        sa.Column("diagnostic", sa.String(length=500), nullable=False),
        sa.Column("justification", sa.String(length=1000), nullable=False),
        sa.Column(
            "action_refs",
            postgresql.JSONB(astext_type=sa.Text()),
            server_default=sa.text("'[]'::jsonb"),
            nullable=False,
        ),
        sa.Column("sheet_extract", postgresql.JSONB(astext_type=sa.Text()), nullable=True),
        sa.Column("shared", sa.Boolean(), server_default=sa.text("false"), nullable=False),
        sa.Column("idempotency_key", sa.String(length=64), nullable=False),
        sa.Column("content_sha256", sa.String(length=64), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.text("now()"), nullable=False),
        sa.ForeignKeyConstraint(["lobby_id"], ["lobbies.id"], ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["author_id"], ["users.id"], ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["parent_id"], ["evidence.id"], ondelete="SET NULL"),
        sa.PrimaryKeyConstraint("id"),
        sa.UniqueConstraint("lobby_id", "author_id", "idempotency_key", name="uq_evidence_idempotency"),
    )
    op.create_index("ix_evidence_lobby_objective", "evidence", ["lobby_id", "objective_id"], unique=False)
    op.create_table(
        "evaluations",
        sa.Column("evidence_id", sa.UUID(), nullable=False),
        sa.Column("evaluator_id", sa.UUID(), nullable=False),
        sa.Column("diagnostic", sa.SmallInteger(), nullable=True),
        sa.Column("analyse", sa.SmallInteger(), nullable=True),
        sa.Column("decision", sa.SmallInteger(), nullable=True),
        sa.Column("reflexion", sa.SmallInteger(), nullable=True),
        sa.Column("comment", sa.String(length=1000), server_default="", nullable=False),
        sa.Column("published", sa.Boolean(), server_default=sa.text("false"), nullable=False),
        sa.Column("revision", sa.Integer(), server_default=sa.text("1"), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.text("now()"), nullable=False),
        sa.ForeignKeyConstraint(["evidence_id"], ["evidence.id"], ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["evaluator_id"], ["users.id"], ondelete="CASCADE"),
        sa.PrimaryKeyConstraint("evidence_id"),
    )


def downgrade() -> None:
    op.drop_table("evaluations")
    op.drop_index("ix_evidence_lobby_objective", table_name="evidence")
    op.drop_table("evidence")
    op.drop_index(op.f("ix_worksheets_lobby_id"), table_name="worksheets")
    op.drop_table("worksheets")
