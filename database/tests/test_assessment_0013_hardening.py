"""Phase 2.3.1 — corrections autorisées le 2026-12-06 : garde d'entrée verrouillée et rôle préexistant strict.

Concurrence : connexions PostgreSQL INDÉPENDANTES (psycopg), la migration étant exécutée exactement comme par
Alembic (`run_sql` : tout le fichier dans UNE transaction de la connexion de migration). Rôle : altérations
volontaires du rôle de cluster `nl_assessment_owner` — uniquement possibles ici parce que la garde EV-3 a prouvé
que ce cluster est un cluster de test jetable ; le rôle est remis en conformité après chaque cas.
"""

from __future__ import annotations

import os
import threading
import time

import psycopg
import pytest
from conftest import SCHEMA, Db, build_db
from test_program_versions import _signature

UP = SCHEMA / "0013_assessment_versioning.sql"
UP_SQL = UP.read_text(encoding="utf-8")


def dsn(d: Db) -> str:
    return (
        f"host={os.environ.get('NL_TEST_PGHOST', 'localhost')} port={os.environ.get('NL_TEST_PGPORT', '5432')} "
        f"user={os.environ.get('NL_TEST_PGUSER', 'postgres')} dbname={d.name}"
    )


@pytest.fixture
def d0012():
    made: list[Db] = []

    def _make(tag: str) -> Db:
        d = build_db(f"nl_hard_{tag}_{os.getpid()}", upto="0012_enrollment_learning_journey")
        made.append(d)
        return d

    yield _make
    for d in made:
        d.admin(f"DROP DATABASE IF EXISTS {d.name} WITH (FORCE)")


def competency_sql(d: Db) -> str:
    spec = d.sql("SELECT id FROM specialties ORDER BY code LIMIT 1")
    return (
        "INSERT INTO competencies (code, specialty_id, title_i18n, domain) "
        f"VALUES ('c-{time.time_ns()}', '{spec}', '{{\"fr\":\"C\"}}', 'knowledge')"
    )


def tables(d: Db) -> str:
    return d.sql("SELECT count(*) FROM pg_tables WHERE schemaname = 'public' AND tablename <> 'alembic_version'")


def migration_conn(d: Db, lock_timeout: str | None = None) -> psycopg.Connection:
    c = psycopg.connect(dsn(d), autocommit=False)
    if lock_timeout:
        c.execute(f"SET nl.migration_lock_timeout = '{lock_timeout}'")
    return c


def run_migration(c: psycopg.Connection, box: dict) -> None:
    try:
        with c.cursor() as cur:
            cur.execute(UP_SQL)  # comme alembic/nl_sql.run_sql : un seul appel, transaction de la migration
        box["ok"] = True
    except psycopg.Error as exc:
        box["error"] = exc
        c.rollback()


def waiting_on_lock(d: Db, app: str) -> bool:
    return (
        d.sql(f"SELECT count(*) FROM pg_stat_activity WHERE application_name = '{app}' AND wait_event_type = 'Lock'")
        != "0"
    )


# --------------------------------------------------------------------------- garde d'entrée (EX-44)


def test_guard_empty_tables_migrates_in_a_single_transaction(d0012):
    d = d0012("empty")
    c = migration_conn(d)
    box: dict = {}
    run_migration(c, box)
    assert box.get("ok"), box.get("error")
    assert tables(d) == "79"  # rien n'est visible avant la validation de la transaction de migration
    c.commit()
    c.close()
    assert tables(d) == "84"


def test_guard_refuses_non_empty_table_with_full_rollback_and_released_locks(d0012):
    d = d0012("nonempty")
    d.sql(f"BEGIN; {competency_sql(d)}; COMMIT;")
    before = _signature(d)
    c = migration_conn(d)
    box: dict = {}
    run_migration(c, box)
    err = box["error"]
    assert err.sqlstate == "55006" and "competencies=1" in str(err) and err.diag.message_hint == "nl:data_present"
    c.close()
    assert _signature(d) == before and tables(d) == "79"  # aucune migration partielle
    assert d.sql("SELECT count(*) FROM competencies") == "1"  # aucune perte, aucune suppression
    d.sql(f"BEGIN; SET LOCAL lock_timeout = '1s'; {competency_sql(d)}; COMMIT;")  # verrous libérés


def test_write_transaction_open_before_the_lock_is_seen_after_it_commits(d0012):
    """Insertion concurrente AVANT l'acquisition : la migration attend le verrou, puis voit la ligne et refuse."""
    d = d0012("before")
    writer = psycopg.connect(dsn(d), autocommit=False, application_name="nl_writer_before")
    writer.execute(competency_sql(d))  # transaction d'écriture ouverte, non validée
    c = migration_conn(d, lock_timeout="20s")
    c.execute("SET application_name = 'nl_migration_before'")
    box: dict = {}
    t = threading.Thread(target=run_migration, args=(c, box))
    t.start()
    deadline = time.time() + 10
    while not waiting_on_lock(d, "nl_migration_before") and time.time() < deadline:
        time.sleep(0.1)
    assert waiting_on_lock(d, "nl_migration_before")  # la garde ATTEND : elle ne compte pas avant le verrou
    writer.commit()
    writer.close()
    t.join(30)
    assert box["error"].diag.message_hint == "nl:data_present"
    c.close()
    assert tables(d) == "79" and d.sql("SELECT count(*) FROM competencies") == "1"


def test_open_write_transaction_times_out_with_explicit_diagnostic(d0012):
    d = d0012("timeout")
    before = _signature(d)
    writer = psycopg.connect(dsn(d), autocommit=False, application_name="nl_writer_open")
    writer.execute(competency_sql(d))
    c = migration_conn(d, lock_timeout="1s")
    box: dict = {}
    run_migration(c, box)
    err = box["error"]
    assert err.sqlstate == "55P03" and err.diag.message_hint == "nl:migration_lock_timeout"
    assert "nl_writer_open" in str(err) and "après 1s" in str(err)
    c.close()
    assert _signature(d) == before and tables(d) == "79"
    writer.rollback()  # l'écriture concurrente reste maîtresse de son sort : rien n'est perdu ni forcé
    writer.close()


def test_insert_after_lock_is_blocked_until_commit_then_resumes_on_migrated_schema(d0012):
    d = d0012("after")
    c = migration_conn(d)
    box: dict = {}
    run_migration(c, box)  # garde passée, verrous tenus, transaction de migration NON validée
    assert box.get("ok")
    probe = psycopg.connect(dsn(d), autocommit=True)
    probe.execute("SET lock_timeout = '1s'")
    with pytest.raises(psycopg.errors.LockNotAvailable):
        probe.execute(competency_sql(d))  # aucune fenêtre : l'écriture est bloquée par la migration
    probe.close()
    writer = psycopg.connect(dsn(d), autocommit=True, application_name="nl_writer_after")
    done: dict = {}
    t = threading.Thread(target=lambda: (writer.execute(competency_sql(d)), done.setdefault("ok", True)))
    t.start()
    deadline = time.time() + 10
    while not waiting_on_lock(d, "nl_writer_after") and time.time() < deadline:
        time.sleep(0.1)
    assert waiting_on_lock(d, "nl_writer_after") and "ok" not in done
    c.commit()
    c.close()
    t.join(30)
    writer.close()
    assert done.get("ok") and tables(d) == "84"  # l'écriture reprend après la migration, sans perte
    assert d.sql("SELECT count(*) FROM competencies") == "1"


def test_rollback_of_a_migration_releases_all_locks(d0012):
    d = d0012("rollback")
    c = migration_conn(d)
    box: dict = {}
    run_migration(c, box)
    c.rollback()
    c.close()
    assert tables(d) == "79"
    assert (
        d.sql(
            f"SELECT count(*) FROM pg_locks l JOIN pg_database db ON db.oid = l.database WHERE db.datname = '{d.name}' AND l.locktype = 'relation' AND l.pid <> pg_backend_pid()"
        )
        == "0"
    )
    d.sql(f"BEGIN; SET LOCAL lock_timeout = '1s'; {competency_sql(d)}; COMMIT;")
