"""2.3.1 : évaluations — versions de question et de quiz, chaîne figée, tentatives, retraits de sécurité.

Revision ID: 0013_assessment_versioning
Revises: 0012_enrollment_learning_journey
Create Date: 2026-12-02
"""

import sys
from pathlib import Path

# nl_sql.py est dans alembic/ (hors de versions/, qu'Alembic réserve aux révisions).
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from nl_sql import run_sql  # noqa: E402

revision = "0013_assessment_versioning"
down_revision = "0012_enrollment_learning_journey"
branch_labels = None
depends_on = None


def upgrade() -> None:
    run_sql("0013_assessment_versioning.sql")


def downgrade() -> None:
    run_sql("0013_assessment_versioning_down.sql")
