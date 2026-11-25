"""2.2.4 (A) : correction E1-1, verrou de la version de leçon dans nl_media_attach / nl_media_detach.

Revision ID: 0011_media_attach_version_lock
Revises: 0010_media_editorial_permissions
Create Date: 2026-11-25
"""

import sys
from pathlib import Path

# nl_sql.py est dans alembic/ (hors de versions/, qu'Alembic réserve aux révisions).
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from nl_sql import run_sql  # noqa: E402

revision = "0011_media_attach_version_lock"
down_revision = "0010_media_editorial_permissions"
branch_labels = None
depends_on = None


def upgrade() -> None:
    run_sql("0011_media_attach_version_lock.sql")


def downgrade() -> None:
    run_sql("0011_media_attach_version_lock_down.sql")
