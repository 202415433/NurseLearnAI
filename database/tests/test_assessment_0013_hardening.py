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
from conftest import SCHEMA, Db, SqlError, build_db
from test_program_versions import _signature

UP = SCHEMA / "0013_assessment_versioning.sql"
DOWN = SCHEMA / "0013_assessment_versioning_down.sql"
CHECK = SCHEMA.parent / "checks" / "role_assessment_owner.sql"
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


# --------------------------------------------------------------------------- rôle préexistant (EX-45)

CONFORM = (
    "ALTER ROLE nl_assessment_owner NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS "
    "NOINHERIT PASSWORD NULL VALID UNTIL 'infinity' CONNECTION LIMIT -1; ALTER ROLE nl_assessment_owner RESET ALL"
)


def restore_role(d: Db) -> None:
    d.admin(CONFORM)
    d.admin("UPDATE pg_authid SET rolvaliduntil = NULL WHERE rolname = 'nl_assessment_owner'")
    for grp, member in [
        r.split("|")
        for r in d.admin(
            "SELECT pg_get_userbyid(roleid) || '|' || pg_get_userbyid(member) FROM pg_auth_members "
            "WHERE roleid = 'nl_assessment_owner'::regrole OR member = 'nl_assessment_owner'::regrole"
        ).splitlines()
        if r
    ]:
        d.admin(f'REVOKE "{grp}" FROM "{member}"')


def role_state(d: Db) -> str:
    # Attributs, appartenances, réglages ; le vérificateur de mot de passe n'est comparé que par empreinte.
    return d.admin(
        "SELECT md5(row(rolcanlogin, rolsuper, rolcreatedb, rolcreaterole, rolreplication, rolbypassrls, rolinherit, "
        "rolconnlimit, rolvaliduntil, coalesce(rolpassword, ''))::text || (SELECT count(*) FROM pg_auth_members m "
        "WHERE m.roleid = a.oid OR m.member = a.oid) || (SELECT count(*) FROM pg_db_role_setting s WHERE s.setrole = a.oid)) "
        "FROM pg_authid a WHERE rolname = 'nl_assessment_owner'"
    )


def apply_fails(d: Db) -> str:
    try:
        d._run(["-1", "-f", str(UP)])
    except SqlError as exc:
        return str(exc)
    raise AssertionError("0013 aurait dû être refusée")


def check_file(d: Db) -> str:
    return [line for line in d._run(["-At", "-f", str(CHECK)]).splitlines() if line not in ("BEGIN", "ROLLBACK")][-1]


TAMPERS = {
    "login": ("ALTER ROLE nl_assessment_owner LOGIN", "LOGIN"),
    "superuser": ("ALTER ROLE nl_assessment_owner SUPERUSER", "SUPERUSER"),
    "attributs": ("ALTER ROLE nl_assessment_owner CREATEDB CREATEROLE BYPASSRLS INHERIT", "CREATEDB"),
    "mot_de_passe": ("ALTER ROLE nl_assessment_owner PASSWORD 'valeur-de-test-jetable'", "mot de passe défini"),
    "membre_d_un_role": ("GRANT nl_owner TO nl_assessment_owner", "appartenance nl_assessment_owner → nl_owner"),
    "attribue_a_nl_api": ("GRANT nl_assessment_owner TO nl_api", "appartenance nl_api → nl_assessment_owner"),
    "configuration": ("ALTER ROLE nl_assessment_owner SET work_mem = '64MB'", "configuration de rôle"),
    "validite": ("ALTER ROLE nl_assessment_owner VALID UNTIL '2099-01-01'", "VALID UNTIL"),
}


@pytest.mark.parametrize("case", sorted(TAMPERS))
def test_incompatible_preexisting_role_stops_migration_without_silent_change(d0012, case):
    d = d0012(f"role_{case}")
    stmt, expected = TAMPERS[case]
    try:
        d.admin(stmt)
        state, before = role_state(d), _signature(d)
        err = apply_fails(d)
        assert "nl:role_incompatible" in err or "rôle nl_assessment_owner préexistant incompatible" in err, err
        assert expected in err, err
        assert "valeur-de-test-jetable" not in err  # aucun secret dans le diagnostic
        assert role_state(d) == state  # AUCUNE normalisation silencieuse
        assert _signature(d) == before and tables(d) == "79"  # transaction annulée
        assert expected in check_file(d)  # même verdict en lecture seule (contrôle Windows)
    finally:
        restore_role(d)
    assert check_file(d) == "conforme"


def test_direct_indirect_privileges_and_owned_objects_refused(d0012):
    d = d0012("role_privs")
    cases = [
        (
            "GRANT SELECT ON users TO nl_assessment_owner",
            "REVOKE SELECT ON users FROM nl_assessment_owner",
            "privilège(s) reçu(s)",
        ),
        ("GRANT SELECT ON users TO PUBLIC", "REVOKE SELECT ON users FROM PUBLIC", "users (SELECT)"),
        (
            "CREATE TABLE intrus (i int); ALTER TABLE intrus OWNER TO nl_assessment_owner",
            "DROP TABLE intrus",
            "objet(s) possédé(s)",
        ),
        ("GRANT TEMP ON DATABASE {db} TO PUBLIC", "REVOKE TEMP ON DATABASE {db} FROM PUBLIC", "TEMP sur la base"),
    ]
    for grant, revoke, expected in cases:
        d.sql(grant.format(db=d.name))
        try:
            before = tables(d)
            err = apply_fails(d)
            assert expected in err, (grant, err)
            assert tables(d) == before  # transaction annulée, aucune révocation automatique
        finally:
            d.sql(revoke.format(db=d.name))
    # Dépendance dans une AUTRE base du cluster (les rôles sont globaux) : refus aussi.
    other = build_db(f"nl_hard_other_{os.getpid()}", upto="0001_core", seeds=False)
    try:
        other.sql("CREATE TABLE dep (i int); GRANT SELECT ON dep TO nl_assessment_owner")
        err = apply_fails(d)
        assert f"privilège(s) reçu(s) dans {other.name}" in err
    finally:
        other.admin(f"DROP DATABASE IF EXISTS {other.name} WITH (FORCE)")
    d.file(UP)  # rôle redevenu conforme : migration appliquée
    assert tables(d) == "84" and check_file(d) == "conforme"


def test_absent_role_created_conformant_then_downgrade_keeps_it_inert_and_upgrade_again(d0012):
    d = d0012("role_cycle")
    if d.admin("SELECT count(*) FROM pg_shdepend WHERE refobjid = 'nl_assessment_owner'::regrole") == "0":
        d.admin("DROP ROLE nl_assessment_owner")  # cluster de test jetable : rôle absent
    assert d.admin("SELECT count(*) FROM pg_roles WHERE rolname = 'nl_assessment_owner'") in ("0", "1")
    d.file(UP)
    assert check_file(d) == "conforme"
    d.file(DOWN)
    assert tables(d) == "79" and check_file(d) == "conforme"  # conservé, inerte : aucun objet ni privilège
    assert d.sql("SELECT pg_has_role('nl_api', 'nl_assessment_owner', 'MEMBER')") == "f"
    d.file(UP)  # nouvel upgrade avec le rôle conservé et inerte
    assert tables(d) == "84" and check_file(d) == "conforme"
