"""Garde de destination des tests PostgreSQL privilégiés (EV-3, Phase 2.3.1).

Les suites `database/tests` et `services/api/tests` exécutent des migrations et des instructions de cluster
(`CREATE/ALTER ROLE`, mots de passe, attributs, appartenances) avec une connexion d'administration. Les rôles
PostgreSQL étant GLOBAUX au cluster, ces suites ne doivent JAMAIS viser le cluster applicatif. Cette garde,
appelée avant toute instruction de test, refuse l'exécution (fail-closed) sauf si CHAQUE destination
d'administration prouve qu'elle est un cluster de test jetable provisionné pour CE passage :

1. jeton `NL_TEST_CLUSTER_TOKEN` (≥ 24 caractères) fourni par la procédure de provisionnement ;
2. base témoin `nl_isolated_test_cluster` contenant une seule ligne `nl_isolation_marker` dont le jeton est égal
   (comparaison à temps constant) ;
3. identifiant système du cluster (`pg_control_system()`) égal à celui enregistré au provisionnement (un marqueur
   copié dans un autre cluster est refusé) ;
4. identifiant système DIFFÉRENT de celui du cluster applicatif (`NL_TEST_FORBIDDEN_SYSTEM_ID`, fourni par les
   scripts Windows) ;
5. absence de la base applicative (`NL_TEST_FORBIDDEN_DATABASE`, défaut `nurselearn`) ;
6. toute connexion non administrative (`DATABASE_URL`) doit viser une destination vérifiée.

Les vérifications sont en LECTURE SEULE. En cas de doute (variable absente, connexion impossible, catalogue
illisible), la garde refuse. Aucun mot de passe n'est affiché.
"""

from __future__ import annotations

import hmac
import os
import sys
from collections.abc import Callable, Mapping
from typing import Any
from urllib.parse import unquote, urlsplit

MARKER_DB = "nl_isolated_test_cluster"
REFUSAL_EXIT_CODE = 3


class IsolationError(RuntimeError):
    """La destination des tests n'est pas un cluster de test isolé prouvé."""


def _url_target(url: str) -> dict[str, str]:
    parts = urlsplit(
        url.replace("postgresql+asyncpg://", "postgresql://").replace("postgresql+psycopg://", "postgresql://")
    )
    return {
        "host": parts.hostname or "localhost",
        "port": str(parts.port or 5432),
        "user": unquote(parts.username or ""),
        "password": unquote(parts.password or ""),
    }


def admin_targets(env: Mapping[str, str], *, include_pg_defaults: bool) -> list[dict[str, str]]:
    """Destinations d'administration utilisées par les suites (mêmes défauts que les fixtures)."""
    targets: list[dict[str, str]] = []
    if include_pg_defaults or env.get("NL_TEST_PGHOST"):
        targets.append(
            {
                "host": env.get("NL_TEST_PGHOST", "localhost"),
                "port": env.get("NL_TEST_PGPORT", "5432"),
                "user": env.get("NL_TEST_PGUSER", "postgres"),
                "password": env.get("PGPASSWORD", ""),
            }
        )
    if env.get("NL_TEST_ADMIN_DATABASE_URL"):
        targets.append(_url_target(env["NL_TEST_ADMIN_DATABASE_URL"]))
    return targets


def _default_connect(target: Mapping[str, str]) -> Any:
    import psycopg

    conn = psycopg.connect(
        host=target["host"],
        port=int(target["port"]),
        user=target["user"],
        password=target["password"] or None,
        dbname=MARKER_DB,
        connect_timeout=5,
        autocommit=True,
        application_name="nl_test_isolation_guard",
    )
    conn.execute("SET default_transaction_read_only = on")
    return conn


def _verify_one(target: Mapping[str, str], env: Mapping[str, str], connect: Callable[[Mapping[str, str]], Any]) -> str:
    where = f"{target['host']}:{target['port']}"
    try:
        conn = connect(target)
    except Exception as exc:  # noqa: BLE001 — toute impossibilité de prouver l'isolation est un refus
        raise IsolationError(f"{where} : base témoin {MARKER_DB} injoignable ({type(exc).__name__})") from None
    try:
        try:
            rows = conn.execute("SELECT token, system_identifier FROM nl_isolation_marker").fetchall()
            sysid = str(conn.execute("SELECT system_identifier FROM pg_control_system()").fetchone()[0])
            forbidden_db = env.get("NL_TEST_FORBIDDEN_DATABASE", "nurselearn")
            app_db = conn.execute("SELECT count(*) FROM pg_database WHERE datname = %s", (forbidden_db,)).fetchone()[0]
        except Exception as exc:  # noqa: BLE001
            raise IsolationError(f"{where} : marqueur illisible ({type(exc).__name__})") from None
    finally:
        conn.close()
    if len(rows) != 1:
        raise IsolationError(f"{where} : marqueur absent ou multiple")
    token, stored_sysid = rows[0]
    if not hmac.compare_digest(str(token), env["NL_TEST_CLUSTER_TOKEN"]):
        raise IsolationError(f"{where} : jeton du marqueur différent de NL_TEST_CLUSTER_TOKEN")
    if str(stored_sysid) != sysid:
        raise IsolationError(f"{where} : marqueur copié depuis un autre cluster (identifiant système différent)")
    forbidden_sysid = env.get("NL_TEST_FORBIDDEN_SYSTEM_ID", "").strip()
    if forbidden_sysid and forbidden_sysid == sysid:
        raise IsolationError(f"{where} : identifiant système du cluster APPLICATIF")
    if app_db:
        raise IsolationError(
            f"{where} : la base applicative « {env.get('NL_TEST_FORBIDDEN_DATABASE', 'nurselearn')} » existe"
        )
    return sysid


def check(
    env: Mapping[str, str] | None = None,
    *,
    include_pg_defaults: bool,
    connect: Callable[[Mapping[str, str]], Any] = _default_connect,
) -> str:
    """Vérifie toutes les destinations ; lève IsolationError au moindre doute. Renvoie un résumé sans secret."""
    env = dict(os.environ if env is None else env)
    token = env.get("NL_TEST_CLUSTER_TOKEN", "")
    if len(token) < 24:
        raise IsolationError("NL_TEST_CLUSTER_TOKEN absent ou trop court : cluster de test non provisionné")
    targets = admin_targets(env, include_pg_defaults=include_pg_defaults)
    if not targets:
        raise IsolationError("aucune destination d'administration à vérifier")
    verified: set[tuple[str, str]] = set()
    for t in targets:
        _verify_one(t, env, connect)
        verified.add((t["host"], t["port"]))
    if env.get("DATABASE_URL"):
        app = _url_target(env["DATABASE_URL"])
        if (app["host"], app["port"]) not in verified:
            raise IsolationError(f"DATABASE_URL vise {app['host']}:{app['port']}, destination non vérifiée")
    return f"{len(verified)} destination(s) vérifiée(s) : " + ", ".join(f"{h}:{p}" for h, p in sorted(verified))


def refuse_unless_isolated(*, include_pg_defaults: bool) -> str:
    """À appeler avant toute instruction de test : arrête pytest (code 3) si l'isolation n'est pas prouvée."""
    import pytest

    try:
        return check(include_pg_defaults=include_pg_defaults)
    except IsolationError as exc:
        pytest.exit(
            f"REFUS (EV-3) : tests PostgreSQL privilégiés hors d'un cluster de test isolé — {exc}", REFUSAL_EXIT_CODE
        )
        raise  # pragma: no cover — pytest.exit lève toujours


if __name__ == "__main__":  # python testing/nl_test_isolation.py : diagnostic en lecture seule
    try:
        print("ISOLATION PROUVÉE —", check(include_pg_defaults=True))
    except IsolationError as exc:
        print("REFUS (EV-3) —", exc)
        sys.exit(REFUSAL_EXIT_CODE)
