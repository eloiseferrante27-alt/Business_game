"""documents du formateur

Revision ID: e0954cb90d63
Revises: b4e1f6a2c903
Create Date: 2026-11-28 12:24:46.313217
"""

from collections.abc import Sequence

import pgvector.sqlalchemy
import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision: str = "e0954cb90d63"
down_revision: str | None = "b4e1f6a2c903"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    # doc_status existe déjà (knowledge_documents) : create_type=False ; le downgrade ne le supprime pas

    op.create_table(
        "trainer_documents",
        sa.Column("id", sa.UUID(), server_default=sa.text("gen_random_uuid()"), nullable=False),
        sa.Column("owner_id", sa.UUID(), nullable=False),
        sa.Column("title", sa.String(length=120), nullable=False),
        sa.Column("media_type", sa.String(length=32), nullable=False),
        sa.Column("size", sa.Integer(), nullable=False),
        sa.Column("sha256", sa.String(length=64), nullable=False),
        sa.Column("object_key", sa.String(length=255), nullable=False),
        sa.Column(
            "status",
            postgresql.ENUM("pending", "ingested", "failed", name="doc_status", create_type=False),
            server_default="pending",
            nullable=False,
        ),
        sa.Column("error", sa.String(length=300), nullable=True),
        sa.Column("chars", sa.Integer(), server_default=sa.text("0"), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.text("now()"), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.text("now()"), nullable=False),
        sa.ForeignKeyConstraint(["owner_id"], ["users.id"], ondelete="CASCADE"),
        sa.PrimaryKeyConstraint("id"),
        sa.UniqueConstraint("owner_id", "sha256", name="uq_trainer_documents_owner_sha256"),
    )
    op.create_index(op.f("ix_trainer_documents_owner_id"), "trainer_documents", ["owner_id"], unique=False)
    op.create_table(
        "game_documents",
        sa.Column("game_id", sa.UUID(), nullable=False),
        sa.Column("document_id", sa.UUID(), nullable=False),
        sa.ForeignKeyConstraint(["document_id"], ["trainer_documents.id"], ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["game_id"], ["business_games.id"], ondelete="CASCADE"),
        sa.PrimaryKeyConstraint("game_id", "document_id"),
    )
    op.create_table(
        "trainer_document_excerpts",
        sa.Column("document_id", sa.UUID(), nullable=False),
        sa.Column("n", sa.SmallInteger(), autoincrement=False, nullable=False),
        sa.Column("page", sa.SmallInteger(), nullable=True),
        sa.Column("text", sa.String(length=600), nullable=False),
        sa.Column("validated", sa.Boolean(), server_default="false", nullable=False),
        sa.Column("validated_by", sa.UUID(), nullable=True),
        sa.Column("validated_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("embedding", pgvector.sqlalchemy.vector.VECTOR(dim=768), nullable=False),
        sa.Column(
            "tsv", postgresql.TSVECTOR(), sa.Computed("to_tsvector('french', text)", persisted=True), nullable=False
        ),
        sa.ForeignKeyConstraint(["document_id"], ["trainer_documents.id"], ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["validated_by"], ["users.id"], ondelete="SET NULL"),
        sa.PrimaryKeyConstraint("document_id", "n"),
    )


def downgrade() -> None:

    op.drop_table("trainer_document_excerpts")
    op.drop_table("game_documents")
    op.drop_index(op.f("ix_trainer_documents_owner_id"), table_name="trainer_documents")
    op.drop_table("trainer_documents")
