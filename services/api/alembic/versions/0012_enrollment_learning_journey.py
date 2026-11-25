"""2.2.4 (A) : inscriptions (états, origine, juridiction), retraits d'édition, progression, autorisation pédagogique.

Revision ID: 0012_enrollment_learning_journey
Revises: 0011_media_attach_version_lock
Create Date: 2026-11-25
"""

import sys
from pathlib import Path

# nl_sql.py est dans alembic/ (hors de versions/, qu'Alembic réserve aux révisions).
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from nl_sql import run_sql  # noqa: E402

revision = "0012_enrollment_learning_journey"
down_revision = "0011_media_attach_version_lock"
branch_labels = None
depends_on = None


def upgrade() -> None:
    run_sql("0012_enrollment_learning_journey.sql")


def downgrade() -> None:
    run_sql("0012_enrollment_learning_journey_down.sql")
