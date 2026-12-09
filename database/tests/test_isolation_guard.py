"""EV-3 — tests de la garde de destination (`testing/nl_test_isolation.py`).

Les refus sont vérifiés avec des connexions simulées (aucune instruction envoyée à un cluster réel) ; la preuve
sur clusters réels (cluster applicatif refusé AVANT toute mutation, cluster jetable accepté) est faite par
`scripts/validate-phase2.3.1.ps1` et consignée dans VALIDATION-PHASE2.3.1.
"""

from __future__ import annotations

import pytest
from nl_test_isolation import IsolationError, admin_targets, check

TOKEN = "t" * 40
SYSID = "7400000000000000001"


class FakeConn:
    def __init__(self, marker, sysid=SYSID, app_db=0, fail_on=None):
        self.marker, self.sysid, self.app_db, self.fail_on = marker, sysid, app_db, fail_on
        self.statements: list[str] = []

    def execute(self, sql, params=None):
        self.statements.append(sql)
        if self.fail_on and self.fail_on in sql:
            raise RuntimeError("relation does not exist")
        rows = {
            "nl_isolation_marker": self.marker,
            "pg_control_system": [(self.sysid,)],
            "pg_database": [(self.app_db,)],
        }
        key = next(k for k in rows if k in sql)
        return type("R", (), {"fetchall": lambda _s: rows[key], "fetchone": lambda _s: rows[key][0]})()

    def close(self):
        pass


def env(**over):
    base = {"NL_TEST_CLUSTER_TOKEN": TOKEN, "NL_TEST_PGHOST": "nl-tests-pg", "PGPASSWORD": "x"}
    base.update(over)
    return {k: v for k, v in base.items() if v is not None}


def run(e, conn=None, *, defaults=True):
    conns = []

    def connect(target):
        c = conn or FakeConn([(TOKEN, SYSID)])
        conns.append(c)
        return c

    return check(e, include_pg_defaults=defaults, connect=connect), conns


def test_valid_isolated_cluster_accepted_and_read_only():
    summary, conns = run(env())
    assert "nl-tests-pg:5432" in summary
    assert all(s.lstrip().upper().startswith("SELECT") for c in conns for s in c.statements)


@pytest.mark.parametrize(
    ("environment", "conn", "reason"),
    [
        (env(NL_TEST_CLUSTER_TOKEN=None), None, "NL_TEST_CLUSTER_TOKEN absent"),
        (env(NL_TEST_CLUSTER_TOKEN="court"), None, "NL_TEST_CLUSTER_TOKEN absent"),
        (env(), FakeConn([]), "marqueur absent"),
        (env(), FakeConn([(TOKEN, SYSID), (TOKEN, SYSID)]), "marqueur absent ou multiple"),
        (env(), FakeConn([("u" * 40, SYSID)]), "jeton du marqueur différent"),
        (env(), FakeConn([(TOKEN, "123")]), "marqueur copié"),
        (env(NL_TEST_FORBIDDEN_SYSTEM_ID=SYSID), None, "cluster APPLICATIF"),
        (env(), FakeConn([(TOKEN, SYSID)], app_db=1), "base applicative"),
        (env(), FakeConn([(TOKEN, SYSID)], fail_on="nl_isolation_marker"), "marqueur illisible"),
        (env(DATABASE_URL="postgresql+asyncpg://nl_api:x@postgres:5432/nurselearn"), None, "destination non vérifiée"),
    ],
)
def test_refusals(environment, conn, reason):
    with pytest.raises(IsolationError, match=reason):
        run(environment, conn)


def test_unreachable_marker_database_refused():
    def connect(_t):
        raise OSError("connection refused")

    with pytest.raises(IsolationError, match="injoignable"):
        check(env(), include_pg_defaults=True, connect=connect)


def test_defaults_are_checked_like_the_fixtures():
    # Sans NL_TEST_PGHOST, les fixtures visent localhost:5432 : la garde vérifie donc aussi cette destination.
    targets = admin_targets({"NL_TEST_CLUSTER_TOKEN": TOKEN}, include_pg_defaults=True)
    assert targets[0]["host"] == "localhost" and targets[0]["port"] == "5432"
    # Une URL d'administration supplémentaire est vérifiée elle aussi (les deux doivent prouver l'isolation).
    targets = admin_targets(
        {"NL_TEST_ADMIN_DATABASE_URL": "postgresql+psycopg://u:p%40ss@postgres:5432/x"}, include_pg_defaults=False
    )
    assert targets == [{"host": "postgres", "port": "5432", "user": "u", "password": "p@ss"}]
