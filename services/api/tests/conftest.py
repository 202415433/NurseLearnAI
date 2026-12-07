"""Garde EV-3 des tests de l'API : aucune instruction PostgreSQL privilégiée hors d'un cluster de test isolé.

`test_migrations.py` crée des bases et exécute les migrations (rôles de cluster) avec les défauts NL_TEST_PG* ;
`tests/api` utilise une connexion d'administration (`NL_TEST_ADMIN_DATABASE_URL`) et peut modifier des rôles.
Les tests unitaires (`tests/unit`) n'utilisent aucune base. La garde s'exécute après la collecte et avant le
premier test ; elle refuse (code 3) sans preuve d'isolation.
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "testing"))
from nl_test_isolation import refuse_unless_isolated  # noqa: E402

_STATE: dict[str, bool] = {}


def _needs_guard(items: list[pytest.Item]) -> tuple[bool, bool]:
    paths = [Path(str(i.path)).as_posix() for i in items]
    migrations = any(p.endswith("/tests/test_migrations.py") for p in paths)
    api = any("/tests/api/" in p for p in paths) and bool(
        os.environ.get("DATABASE_URL") or os.environ.get("NL_TEST_ADMIN_DATABASE_URL")
    )
    return migrations or api, migrations


def pytest_collection_modifyitems(session: pytest.Session, config: pytest.Config, items: list[pytest.Item]) -> None:
    needed, defaults = _needs_guard(items)
    if needed:
        refuse_unless_isolated(include_pg_defaults=defaults)
        _STATE["checked"] = True


@pytest.fixture(scope="session", autouse=True)
def _ev3_isolation_proven(request: pytest.FixtureRequest) -> None:
    needed, defaults = _needs_guard(list(request.session.items))
    if needed and not _STATE.get("checked"):
        refuse_unless_isolated(include_pg_defaults=defaults)
        _STATE["checked"] = True
