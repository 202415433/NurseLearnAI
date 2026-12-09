"""Migration 0012 — inscriptions pédagogiques, retraits d'édition, progression, autorisation unique (2.2.4, A).

Tests sur PostgreSQL RÉEL, avec la vraie connexion de l'API (`nl_api`) : l'API n'écrit QUE par les
fonctions contrôlées (`nl_enroll`, `nl_enrollment_transition`, `nl_learning_record`, `nl_release_retract`,
`nl_program_set_enrollment_policy`), qui exigent un acteur, verrouillent et sont idempotentes ; la garde
des inscriptions et `nl_learning_access` portent les invariants. Comptes et contenus FICTIFS.
"""

from __future__ import annotations

import os
import threading
import time
import uuid
from dataclasses import dataclass, field
from typing import Any

import psycopg
import pytest
from conftest import SCHEMA, Db, build_db, new_id
from editorial import EditorialV2
from test_postgres_roles import ApiDb, api_login
from test_program_versions import World

UP = SCHEMA / "0012_enrollment_learning_journey.sql"
DOWN = SCHEMA / "0012_enrollment_learning_journey_down.sql"
REASON = "Motif administratif fictif (test)"


# =============================================================================================
# Outils
# =============================================================================================
def connect(api: ApiDb) -> psycopg.Connection:
    return psycopg.connect(
        host=os.environ.get("NL_TEST_PGHOST", "localhost"),
        port=int(os.environ.get("NL_TEST_PGPORT", "5432")),
        dbname=api.name,
        user="nl_api",
        password=api.password,
    )


class Api:
    """Appels de l'API : une transaction par appel, acteur déclaré (comme `editorial_tx`)."""

    def __init__(self, api: ApiDb):
        self.api = api

    def call(self, actor: str, sql: str, *params: Any) -> Any:
        with connect(self.api) as conn:
            conn.execute("SELECT set_config('nl.actor_id', %s, true)", (actor,))
            row = conn.execute(sql, params).fetchone()
            return row[0] if row and len(row) == 1 else row

    def refused(self, actor: str, sql: str, *params: Any) -> str:
        with pytest.raises(psycopg.Error) as exc:
            self.call(actor, sql, *params)
        return f"{exc.value.diag.message_hint or ''} {exc.value.diag.message_primary or ''} {exc.value}"

    # --------------------------------------------------------------- fonctions contrôlées
    def enroll(self, actor: str, user: str, program: str, org: str | None = None, activate: bool = True) -> tuple:
        return self.call(actor, "SELECT * FROM nl_enroll(%s, %s, %s, %s)", user, program, org, activate)

    def transition(self, actor: str, enrollment: str, to: str, reason: str | None = REASON) -> str:
        return self.call(actor, "SELECT nl_enrollment_transition(%s, %s, %s)", enrollment, to, reason)

    def record(self, actor: str, enrollment: str, lv: str, action: str, block: str | None = None, cid=None) -> str:
        return self.call(
            actor,
            "SELECT nl_learning_record(%s, %s, %s, %s, %s)",
            enrollment,
            lv,
            action,
            block,
            cid or str(uuid.uuid4()),
        )

    def access(self, user: str, release: str, lv: str | None = None) -> str:
        with connect(self.api) as conn:
            row = conn.execute("SELECT reason FROM nl_learning_access(%s, %s, %s)", (user, release, lv)).fetchone()
            return row[0]


@dataclass
class Course:
    program: str
    release: str
    org: str | None
    modules: list[tuple[str, str, list[tuple[str, str, str]]]] = field(default_factory=list)

    @property
    def lessons(self) -> list[tuple[str, str, str]]:  # (leçon, version fr, version en), dans l'ordre
        return [lesson for _, _, lessons in self.modules for lesson in lessons]


class Env:
    def __init__(self, db: Db):
        self.db, self.w, self.ed = db, World(db), EditorialV2(db)
        self.api = Api(api_login(db))
        self.author = self.w.user("instructor")
        self.reviewer = self.w.user("medical_reviewer")
        self.admin = self.w.user("admin")

    def course(
        self, org: str | None = None, modules: int = 2, lessons: int = 2, prereq: bool = True, tier: str | None = None
    ) -> Course:
        author = self.w.user("instructor", org=org) if org else self.author
        program = self.w.program(org)
        if tier:
            self.db.sql(f"UPDATE programs SET access_tier = '{tier}' WHERE id = '{program}'")
        built = []
        for _ in range(modules):
            module, ls = self.w.module(org, lessons=lessons)
            versions = []
            for lesson in ls:
                fr = self.ed.approved_version(lesson, author, self.reviewer, "fr")
                en = self.ed.approved_version(lesson, author, self.reviewer, "en")
                versions.append((lesson, fr, en))
            mv = self.ed.approved_module_version(
                module, author, self.reviewer, [(lesson, {"fr": fr, "en": en}) for lesson, fr, en in versions]
            )
            built.append((module, mv, versions))
        pre = [(built[1][0], built[0][0])] if prereq and modules > 1 else []
        release = self.ed.release_v2(program, author, [(m, mv) for m, mv, _ in built], pre)
        self.ed.publish_release(release, author, self.reviewer)
        return Course(program, release, org, built)

    def learner(self, org: str | None = None) -> str:
        return self.w.user("student", org=org)

    def enrollment(self, user: str, program: str) -> dict[str, str]:
        row = self.db.sql(
            "SELECT id || '|' || status || '|' || origin || '|' || coalesce(enrolled_by::text, '-') || '|' || release_id "
            f"FROM enrollments WHERE user_id = '{user}' AND program_id = '{program}' ORDER BY enrolled_at DESC LIMIT 1"
        )
        keys = ("id", "status", "origin", "by", "release")
        return dict(zip(keys, row.split("|"), strict=True))


@pytest.fixture
def env(db) -> Env:
    return Env(db)


@pytest.fixture
def pub(env) -> Course:
    return env.course()


# =============================================================================================
# 1. Moindre privilège : aucune écriture directe de l'API
# =============================================================================================
TABLES = (
    "enrollments",
    "student_progress",
    "learning_events",
    "enrollment_status_events",
    "program_release_retractions",
    "program_enrollment_policies",
)


def test_api_has_no_direct_write_on_learning_tables(db, env, pub):
    for table in TABLES:
        for priv in ("INSERT", "UPDATE", "DELETE", "TRUNCATE"):
            assert db.sql(f"SELECT has_table_privilege('nl_api', '{table}', '{priv}')") == "f", (table, priv)
        assert db.sql(f"SELECT has_table_privilege('nl_api', '{table}', 'SELECT')") == "t", table
    user = env.learner()
    msg = env.api.api.fails(
        f"INSERT INTO enrollments (user_id, program_id, release_id) VALUES ('{user}', '{pub.program}', '{pub.release}')"
    )
    assert "permission denied" in msg
    for fn in (
        "nl_enroll",
        "nl_enrollment_transition",
        "nl_learning_record",
        "nl_release_retract",
        "nl_program_set_enrollment_policy",
    ):
        row = db.sql(
            f"SELECT prosecdef || '|' || array_to_string(proconfig, ';') || '|' || pg_get_userbyid(proowner) || '|' || "
            f"has_function_privilege('public', oid, 'EXECUTE') FROM pg_proc WHERE proname = '{fn}'"
        )
        assert row == "true|search_path=public, pg_temp|nl_owner|false", fn
    assert db.sql("SELECT prosecdef FROM pg_proc WHERE proname = 'nl_learning_access'") == "f"  # lecture seule


def test_functions_require_a_declared_actor(env, pub):
    learner = env.learner()
    with connect(env.api.api) as conn, pytest.raises(psycopg.Error) as exc:
        conn.execute("SELECT * FROM nl_enroll(%s, %s, NULL, true)", (learner, pub.program))
    assert "nl.actor_id" in str(exc.value)


# =============================================================================================
# 2. Inscription publique (auto-inscription) : idempotente, sans contournement
# =============================================================================================
def test_self_enrollment_to_a_free_public_program(env, pub):
    learner = env.learner()
    eid, created = env.api.enroll(learner, learner, pub.program)
    assert created is True
    e = env.enrollment(learner, pub.program)
    assert (e["status"], e["origin"], e["by"], e["release"]) == ("active", "self", learner, pub.release)
    assert (
        env.db.sql(
            f"SELECT jurisdiction_id = (SELECT pf.jurisdiction_id FROM programs p JOIN professions pf "
            f"ON pf.id = p.profession_id WHERE p.id = '{pub.program}') FROM enrollments WHERE id = '{eid}'"
        )
        == "t"
    )
    # Idempotence : la même demande renvoie l'inscription existante.
    again, created = env.api.enroll(learner, learner, pub.program)
    assert (str(again), created) == (str(eid), False)
    assert env.db.sql(f"SELECT count(*) FROM enrollments WHERE user_id = '{learner}'") == "1"


def test_self_enrollment_refusals(env, pub):
    org = env.w.org()
    private = env.course(org=org, modules=1, lessons=1)
    premium = env.course(modules=1, lessons=1, tier="premium")
    learner = env.learner()
    member = env.learner(org=org)
    assert "nl:private_program" in env.api.refused(
        member, "SELECT * FROM nl_enroll(%s, %s, NULL, true)", member, private.program
    )
    # Un apprenant ne peut pas s'attribuer l'accès privé en se déclarant de l'établissement.
    assert "nl:forbidden" in env.api.refused(
        member, "SELECT * FROM nl_enroll(%s, %s, %s, true)", member, private.program, org
    )
    assert "nl:premium" in env.api.refused(
        learner, "SELECT * FROM nl_enroll(%s, %s, NULL, true)", learner, premium.program
    )
    # Inscrire un tiers sans être responsable : refusé.
    other = env.learner()
    assert "nl:forbidden" in env.api.refused(learner, "SELECT * FROM nl_enroll(%s, %s, NULL, true)", other, pub.program)
    # Compte suspendu : refusé.
    env.db.sql(f"UPDATE users SET status = 'suspended' WHERE id = '{other}'")
    admin_msg = env.api.refused(env.admin, "SELECT * FROM nl_enroll(%s, %s, NULL, true)", other, pub.program)
    assert "nl:account_inactive" in admin_msg


def test_unpublished_or_retracted_editions_are_not_enrollable(env):
    draft_program = env.w.program()
    learner = env.learner()
    assert "nl:not_available" in env.api.refused(
        learner, "SELECT * FROM nl_enroll(%s, %s, NULL, true)", learner, draft_program
    )
    c = env.course(modules=1, lessons=1)
    env.api.call(env.reviewer, "SELECT nl_release_retract(%s, %s)", c.release, REASON)
    assert "nl:not_available" in env.api.refused(
        learner, "SELECT * FROM nl_enroll(%s, %s, NULL, true)", learner, c.program
    )


def test_concurrent_duplicate_enrollments_create_one_row(env, pub):
    learner = env.learner()
    results: list[Any] = []

    def go() -> None:
        try:
            results.append(env.api.enroll(learner, learner, pub.program))
        except psycopg.Error as exc:  # pragma: no cover - ne doit pas arriver
            results.append(exc)

    threads = [threading.Thread(target=go) for _ in range(6)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    assert all(isinstance(r, tuple) for r in results), results
    assert sorted(created for _, created in results) == [False] * 5 + [True]
    assert len({str(eid) for eid, _ in results}) == 1
    assert env.db.sql(f"SELECT count(*) FROM enrollments WHERE user_id = '{learner}'") == "1"


# =============================================================================================
# 3. Inscriptions privées (établissement)
# =============================================================================================
def test_private_enrollment_by_an_authorized_manager(env):
    org_a, org_b = env.w.org(), env.w.org()
    c = env.course(org=org_a, modules=1, lessons=1)
    manager_a = env.w.user("org_admin", org=org_a)
    manager_b = env.w.user("org_admin", org=org_b)
    member = env.learner(org=org_a)
    outsider = env.learner()
    eid, created = env.api.enroll(manager_a, member, c.program, org_a, activate=False)
    e = env.enrollment(member, c.program)
    assert created and (e["status"], e["origin"], e["by"]) == ("pending", "organization", manager_a)
    assert env.api.access(member, c.release) == "enrollment_pending"
    assert env.api.transition(manager_a, str(eid), "active") == "active"
    assert env.api.access(member, c.release) == "ok"
    # Non-membre, autre établissement, autre responsable : refusés.
    assert "nl:not_member" in env.api.refused(
        manager_a, "SELECT * FROM nl_enroll(%s, %s, %s, true)", outsider, c.program, org_a
    )
    assert "nl:forbidden" in env.api.refused(
        manager_b, "SELECT * FROM nl_enroll(%s, %s, %s, true)", member, c.program, org_a
    )
    assert "nl:organization_scope" in env.api.refused(
        manager_b, "SELECT * FROM nl_enroll(%s, %s, %s, true)", env.learner(org=org_b), c.program, org_b
    )
    # Le responsable B ne voit ni ne gère l'inscription de A (aucune information gratuite).
    assert "nl:not_found" in env.api.refused(
        manager_b, "SELECT nl_enrollment_transition(%s, %s, %s)", str(eid), "suspended", REASON
    )


def test_an_instructor_scoped_to_another_org_cannot_manage(env):
    org_a, org_b = env.w.org(), env.w.org()
    c = env.course(org=org_a, modules=1, lessons=1)
    member = env.learner(org=org_a)
    eid, _ = env.api.enroll(env.w.user("instructor", org=org_a), member, c.program, org_a)
    stranger = env.w.user("instructor", org=org_b)
    assert "nl:not_found" in env.api.refused(
        stranger, "SELECT nl_enrollment_transition(%s, %s, %s)", str(eid), "revoked", REASON
    )
    assert env.enrollment(member, c.program)["status"] == "active"


# =============================================================================================
# 4. États et transitions
# =============================================================================================
def test_transition_matrix_and_terminal_revocation(env, pub):
    learner = env.learner()
    eid, _ = env.api.enroll(env.admin, learner, pub.program, None, False)
    eid = str(eid)
    assert env.enrollment(learner, pub.program)["origin"] == "platform"
    assert "nl:transition_forbidden" in env.api.refused(
        env.admin, "SELECT nl_enrollment_transition(%s, %s, %s)", eid, "suspended", REASON
    )  # pending → suspended
    assert env.api.transition(env.admin, eid, "active") == "active"
    assert "nl:reason_required" in env.api.refused(
        env.admin, "SELECT nl_enrollment_transition(%s, %s, %s)", eid, "suspended", ""
    )
    assert env.api.transition(env.admin, eid, "active") == "active"  # idempotente
    assert env.api.transition(env.admin, eid, "suspended") == "suspended"
    assert env.api.access(learner, pub.release) == "enrollment_suspended"
    assert env.api.transition(env.admin, eid, "active") == "active"  # réactivation explicite
    assert env.api.transition(env.admin, eid, "revoked") == "revoked"
    for to in ("active", "suspended"):  # jamais de réactivation d'une révocation
        assert "nl:transition_forbidden" in env.api.refused(
            env.admin, "SELECT nl_enrollment_transition(%s, %s, %s)", eid, to, REASON
        )
    assert "interdite" in env.db.fails(f"UPDATE enrollments SET status = 'active' WHERE id = '{eid}'")
    assert "non supprimable" in env.db.fails(f"DELETE FROM enrollments WHERE id = '{eid}'")
    # Le titulaire ne gère pas son inscription ; un nouvel accès = NOUVELLE inscription explicite.
    assert "nl:forbidden" in env.api.refused(
        learner, "SELECT * FROM nl_enroll(%s, %s, NULL, true)", env.learner(), pub.program
    )
    new, created = env.api.enroll(learner, learner, pub.program)
    assert created and str(new) != eid
    assert env.db.sql(f"SELECT count(*) FROM enrollments WHERE user_id = '{learner}'") == "2"
    journal = env.db.sql(
        f"SELECT string_agg(coalesce(from_status, '∅') || '>' || to_status || ':' || (reason IS NOT NULL), ',' "
        f"ORDER BY created_at) FROM enrollment_status_events WHERE enrollment_id = '{eid}'"
    )
    assert journal == (
        "∅>pending:false,pending>active:true,active>suspended:true,suspended>active:true,active>revoked:true"
    )


def test_learner_cannot_manage_his_own_enrollment(env, pub):
    learner = env.learner()
    eid, _ = env.api.enroll(learner, learner, pub.program)
    assert "nl:not_found" in env.api.refused(
        learner, "SELECT nl_enrollment_transition(%s, %s, %s)", str(eid), "suspended", REASON
    )


def test_enrollment_identity_and_edition_are_immutable(env, pub):
    learner = env.learner()
    eid, _ = env.api.enroll(learner, learner, pub.program)
    for change in (f"user_id = '{env.learner()}'", "origin = 'platform'", f"enrolled_by = '{env.admin}'"):
        assert "non modifiables" in env.db.fails(f"UPDATE enrollments SET {change} WHERE id = '{eid}'")


def test_journal_and_retractions_are_append_only(env, pub):
    learner = env.learner()
    eid, _ = env.api.enroll(learner, learner, pub.program)
    for sql in (
        f"UPDATE enrollment_status_events SET reason = 'falsifié' WHERE enrollment_id = '{eid}'",
        f"DELETE FROM enrollment_status_events WHERE enrollment_id = '{eid}'",
        "TRUNCATE enrollment_status_events",
    ):
        assert env.db.fails(sql)
    assert "permission denied" in env.api.api.fails(
        f"INSERT INTO enrollment_status_events (enrollment_id, to_status) VALUES ('{eid}', 'active')"
    )


# =============================================================================================
# 5. Éditions : nouvelle édition ≠ retrait de sécurité
# =============================================================================================
def _republish(env: Env, c: Course) -> str:
    module, _, versions = c.modules[0]
    lesson, fr, en = versions[0]
    fr2 = env.ed.approved_version(lesson, env.author, env.reviewer, "fr")
    mv2 = env.ed.approved_module_version(
        module,
        env.author,
        env.reviewer,
        [(lesson, {"fr": fr2, "en": en})] + [(ls, {"fr": f, "en": e}) for ls, f, e in versions[1:]],
    )
    rest = [(m, mv) for m, mv, _ in c.modules[1:]]
    r2 = env.ed.release_v2(c.program, env.author, [(module, mv2)] + rest)
    env.ed.publish_release(r2, env.author, env.reviewer)
    return r2


def test_new_edition_keeps_learners_on_theirs_without_silent_migration(env, pub):
    learner = env.learner()
    eid, _ = env.api.enroll(learner, learner, pub.program)
    lesson, fr, _ = pub.lessons[0]
    r2 = _republish(env, pub)
    assert env.ed.status("program_releases", pub.release) == "archived"
    e = env.enrollment(learner, pub.program)
    assert e["release"] == pub.release  # aucune bascule silencieuse
    assert env.api.access(learner, pub.release, fr) == "ok"  # l'accès à l'édition suivie est conservé
    assert env.api.record(learner, str(eid), fr, "open") == "recorded"
    assert env.api.access(learner, r2) == "not_enrolled"
    # La bascule n'est jamais faite par un acteur applicatif.
    with connect(env.api.api) as conn:
        conn.execute("SELECT set_config('nl.actor_id', %s, true)", (env.admin,))
        with pytest.raises(psycopg.Error):
            conn.execute("UPDATE enrollments SET release_id = %s WHERE id = %s", (r2, eid))
    # Un nouvel apprenant s'inscrit à la nouvelle édition.
    newcomer = env.learner()
    env.api.enroll(newcomer, newcomer, pub.program)
    assert env.enrollment(newcomer, pub.program)["release"] == r2


def test_security_retraction_overrides_kept_access(env, pub):
    learner = env.learner()
    eid, _ = env.api.enroll(learner, learner, pub.program)
    _, fr, _ = pub.lessons[0]
    _republish(env, pub)  # l'édition suivie est archivée…
    assert env.api.access(learner, pub.release, fr) == "ok"
    assert "nl:not_found" in env.api.refused(learner, "SELECT nl_release_retract(%s, %s)", pub.release, REASON)
    assert "nl:reason_required" in env.api.refused(env.reviewer, "SELECT nl_release_retract(%s, %s)", pub.release, "")
    assert env.api.call(env.reviewer, "SELECT nl_release_retract(%s, %s)", pub.release, REASON) is True
    assert env.api.call(env.reviewer, "SELECT nl_release_retract(%s, %s)", pub.release, REASON) is False  # idempotent
    # …puis retirée : le retrait prime, pour l'accès comme pour la progression.
    assert env.api.access(learner, pub.release, fr) == "retracted"
    assert "nl:retracted" in env.api.refused(
        learner, "SELECT nl_learning_record(%s, %s, 'open', NULL, %s)", str(eid), fr, new_id()
    )
    assert env.enrollment(learner, pub.program)["status"] == "active"  # l'inscription n'est pas effacée


# =============================================================================================
# 6. Juridiction
# =============================================================================================
def _jur(db: Db, code: str) -> str:
    return db.sql(f"SELECT id FROM jurisdictions WHERE code = '{code}'")


def test_jurisdiction_rule_when_the_program_requires_it(env):
    c = env.course(modules=1, lessons=1)  # programme du métier PAB, juridiction CA-QC (données de test)
    assert "nl:not_found" in env.api.refused(env.author, "SELECT nl_program_set_enrollment_policy(%s, true)", c.program)
    env.api.call(env.reviewer, "SELECT nl_program_set_enrollment_policy(%s, true)", c.program)
    abroad, local, unknown = env.learner(), env.learner(), env.learner()
    for user, code in ((abroad, "FR"), (local, "CA-QC")):
        env.db.sql(
            f"INSERT INTO profiles (user_id, display_name, jurisdiction_id) VALUES ('{user}', 'Fictif', "
            f"'{_jur(env.db, code)}')"
        )
    assert "nl:jurisdiction" in env.api.refused(
        abroad, "SELECT * FROM nl_enroll(%s, %s, NULL, true)", abroad, c.program
    )
    assert "nl:jurisdiction" in env.api.refused(
        unknown, "SELECT * FROM nl_enroll(%s, %s, NULL, true)", unknown, c.program
    )
    eid, _ = env.api.enroll(local, local, c.program)
    assert env.api.access(local, c.release) == "ok"
    # La règle s'applique aussi à l'accès : un profil déplacé hors juridiction perd l'accès.
    env.db.sql(f"UPDATE profiles SET jurisdiction_id = '{_jur(env.db, 'FR')}' WHERE user_id = '{local}'")
    assert env.api.access(local, c.release) == "jurisdiction"
    del eid


def test_without_rule_the_platform_stays_international(env):
    c = env.course(modules=1, lessons=1)
    abroad = env.learner()
    env.db.sql(
        f"INSERT INTO profiles (user_id, display_name, jurisdiction_id) VALUES ('{abroad}', 'Fictif', "
        f"'{_jur(env.db, 'SN')}')"
    )
    env.api.enroll(abroad, abroad, c.program)
    assert env.api.access(abroad, c.release) == "ok"


# =============================================================================================
# 7. Autorisation pédagogique unique : chaque condition retire l'accès
# =============================================================================================
def test_access_reasons(env):
    org = env.w.org()
    c = env.course(org=org, modules=2, lessons=1)
    manager = env.w.user("org_admin", org=org)
    member = env.learner(org=org)
    eid, _ = env.api.enroll(manager, member, c.program, org)
    (l1, fr1, _), (l2, fr2, _) = c.lessons
    assert env.api.access(member, c.release, fr1) == "ok"
    assert env.api.access(member, c.release, fr2) == "prerequisite"  # module 2 exige le module 1
    foreign = env.course(modules=1, lessons=1)
    assert env.api.access(member, c.release, foreign.lessons[0][1]) == "lesson_not_in_release"
    assert env.api.access(env.learner(org=org), c.release, fr1) == "not_enrolled"
    # Retrait du rôle (appartenance) : plus d'accès.
    env.db.sql(f"DELETE FROM user_roles WHERE user_id = '{member}'")
    assert env.api.access(member, c.release, fr1) in ("role", "membership")
    env.w.db.sql(
        "BEGIN; SELECT set_config('nl.role_grant_bypass', 'on', true); INSERT INTO user_roles (user_id, "
        f"role_id, organization_id) SELECT '{member}', id, '{org}' FROM roles WHERE code = 'student'; COMMIT;"
    )
    assert env.api.access(member, c.release, fr1) == "ok"
    env.db.sql(f"UPDATE organizations SET is_active = false WHERE id = '{org}'")
    assert env.api.access(member, c.release, fr1) == "membership"
    env.db.sql(f"UPDATE organizations SET is_active = true WHERE id = '{org}'")
    env.db.sql(f"UPDATE users SET status = 'suspended' WHERE id = '{member}'")
    assert env.api.access(member, c.release, fr1) == "account_inactive"
    del eid, l1, l2


# =============================================================================================
# 8. Progression : calcul serveur, idempotence, concurrence, isolation
# =============================================================================================
def test_progress_is_computed_by_the_server(env):
    c = env.course(modules=2, lessons=2)
    learner = env.learner()
    eid, _ = env.api.enroll(learner, learner, c.program)
    eid = str(eid)
    (a, a_fr, a_en), (b, b_fr, _), (c1, c1_fr, _), (_, c2_fr, _) = c.lessons
    assert env.api.record(learner, eid, a_fr, "open") == "recorded"
    assert env.api.record(learner, eid, a_fr, "position", "b1") == "recorded"
    row = env.db.sql(
        f"SELECT status || '|' || percent_complete || '|' || (first_viewed_at IS NOT NULL) || '|' || "
        f"last_block_id FROM student_progress WHERE enrollment_id = '{eid}' AND lesson_id = '{a}'"
    )
    assert row == "in_progress|99.00|true|b1"  # position : jamais « terminé » par un pourcentage client
    assert env.api.record(learner, eid, a_en, "complete") == "recorded"  # autre langue, même leçon
    assert env.api.record(learner, eid, b_fr, "complete") == "recorded"
    module_pct = env.db.sql(
        f"SELECT status || '|' || percent_complete FROM student_progress WHERE enrollment_id = '{eid}' "
        f"AND module_id = '{c.modules[0][0]}'"
    )
    program_pct = env.db.sql(
        f"SELECT percent_complete FROM student_progress WHERE enrollment_id = '{eid}' AND program_id = '{c.program}'"
    )
    assert (module_pct, program_pct) == ("completed|100.00", "50.00")
    assert env.api.access(learner, c.release, c1_fr) == "ok"  # prérequis levé
    assert env.api.record(learner, eid, c1_fr, "complete") == "recorded"
    assert env.api.record(learner, eid, c2_fr, "complete") == "program_completed"
    e = env.enrollment(learner, c.program)
    assert e["status"] == "completed"
    # Formation terminée : historique conservé, consultation possible, aucune nouvelle progression.
    assert env.api.access(learner, c.release, a_fr) == "ok"
    assert "nl:inactive_enrollment" in env.api.refused(
        learner, "SELECT nl_learning_record(%s, %s, 'open', NULL, %s)", eid, a_fr, new_id()
    )
    assert env.db.sql(f"SELECT count(*) FROM learning_events WHERE enrollment_id = '{eid}'") == "7"
    del b, c1


def test_progress_is_idempotent_and_never_regresses(env):
    c = env.course(modules=1, lessons=2)
    learner = env.learner()
    eid, _ = env.api.enroll(learner, learner, c.program)
    (lesson, fr, _), _ = c.lessons
    cid = new_id()
    assert env.api.record(learner, str(eid), fr, "complete", cid=cid) == "recorded"
    assert env.api.record(learner, str(eid), fr, "complete", cid=cid) == "duplicate"
    assert env.api.record(learner, str(eid), fr, "position", "b0") == "recorded"  # revenir en arrière…
    row = env.db.sql(
        f"SELECT status || '|' || percent_complete FROM student_progress WHERE enrollment_id = '{eid}' "
        f"AND lesson_id = '{lesson}'"
    )
    assert row == "completed|100.00"  # …ne défait jamais la consultation achevée


def test_concurrent_progress_is_serialized(env):
    c = env.course(modules=1, lessons=2)
    learner = env.learner()
    eid, _ = env.api.enroll(learner, learner, c.program)
    (_, fr1, _), (_, fr2, _) = c.lessons
    out: list[Any] = []

    def go(lv: str) -> None:
        try:
            out.append(env.api.record(learner, str(eid), lv, "complete"))
        except psycopg.Error as exc:  # pragma: no cover
            out.append(exc)

    threads = [threading.Thread(target=go, args=(lv,)) for lv in (fr1, fr2, fr1, fr2)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    # Sérialisées par le verrou de l'inscription : une seule fin de formation ; les appels arrivés APRÈS
    # elle sont refusés proprement (lecture seule), jamais en erreur d'intégrité ni en interblocage.
    errors = [o for o in out if not isinstance(o, str)]
    assert all((e.diag.message_hint or "") == "nl:inactive_enrollment" for e in errors), errors
    assert out.count("program_completed") == 1
    assert env.enrollment(learner, c.program)["status"] == "completed"
    assert (
        env.db.sql(
            f"SELECT percent_complete FROM student_progress WHERE enrollment_id = '{eid}' "
            f"AND program_id = '{c.program}'"
        )
        == "100.00"
    )


def test_no_progress_on_unauthorized_lessons_or_for_others(env, pub):
    learner, other = env.learner(), env.learner()
    eid, _ = env.api.enroll(learner, learner, pub.program)
    env.api.enroll(other, other, pub.program)
    (_, fr1, _), _, (_, fr3, _), _ = pub.lessons
    foreign = env.course(modules=1, lessons=1).lessons[0][1]
    assert "nl:not_found" in env.api.refused(
        other, "SELECT nl_learning_record(%s, %s, 'open', NULL, %s)", str(eid), fr1, new_id()
    )
    assert "nl:lesson_not_in_release" in env.api.refused(
        learner, "SELECT nl_learning_record(%s, %s, 'open', NULL, %s)", str(eid), foreign, new_id()
    )
    assert "nl:prerequisite" in env.api.refused(
        learner, "SELECT nl_learning_record(%s, %s, 'open', NULL, %s)", str(eid), fr3, new_id()
    )
    assert "nl:invalid" in env.api.refused(
        learner, "SELECT nl_learning_record(%s, %s, 'position', NULL, %s)", str(eid), fr1, new_id()
    )
    env.api.transition(env.admin, str(eid), "revoked")
    assert "nl:enrollment_revoked" in env.api.refused(
        learner, "SELECT nl_learning_record(%s, %s, 'open', NULL, %s)", str(eid), fr1, new_id()
    )
    assert env.db.sql(f"SELECT count(*) FROM student_progress WHERE user_id = '{other}'") == "0"


# =============================================================================================
# 9. Migration : additive, retour arrière non destructif
# =============================================================================================
def test_down_migration_refuses_to_destroy_learning_data(db, env, pub):
    learner = env.learner()
    env.api.enroll(learner, learner, pub.program)
    assert "0012 refusé" in db.fails(DOWN.read_text(encoding="utf-8"))


def test_up_down_up_on_an_empty_base() -> None:
    # Cycle propre à 0012 : base arrêtée à 0012 (depuis 0013, la tête dépend d'objets de 0012).
    d = build_db(f"nl_0012_cycle_{os.getpid()}", upto="0012_enrollment_learning_journey")
    try:
        d.file(DOWN)
        assert d.sql("SELECT to_regclass('public.enrollment_status_events') IS NULL") == "t"
        assert d.sql("SELECT count(*) FROM pg_constraint WHERE conname = 'enrollments_user_id_program_id_key'") == "1"
        assert "nl_enrollment_guard" in d.sql(
            "SELECT string_agg(proname, ',') FROM pg_proc WHERE proname LIKE 'nl_enrollment%'"
        )
        d.file(UP)
        assert d.sql("SELECT to_regprocedure('nl_learning_access(uuid,uuid,uuid)') IS NOT NULL") == "t"
    finally:
        d.admin(f"DROP DATABASE IF EXISTS {d.name} WITH (FORCE)")


def test_a_transaction_opened_earlier_never_writes_an_older_timestamp(env):
    """Course réelle (API, 2.2.4) : une transaction ouverte AVANT une autre, mais servie après le verrou de
    l'inscription, enregistrait now() (début de transaction) < first_viewed_at déjà écrit."""
    c = env.course(modules=1, lessons=2, prereq=False)
    learner = env.learner()
    eid, _ = env.api.enroll(learner, learner, c.program)
    (_, fr1, _), (_, fr2, _) = c.lessons
    early = connect(env.api.api)
    try:
        early.execute("SELECT set_config('nl.actor_id', %s, true)", (learner,))
        early.execute("SELECT now()")  # la transaction commence ici…
        time.sleep(0.2)
        assert env.api.record(learner, str(eid), fr1, "open") == "recorded"  # …une autre écrit entre-temps
        row = early.execute(
            "SELECT nl_learning_record(%s, %s, 'complete', NULL, %s)", (str(eid), fr2, new_id())
        ).fetchone()
        early.commit()
        assert row[0] == "recorded"
    finally:
        early.close()
    assert (
        env.db.sql(
            f"SELECT bool_and(first_viewed_at <= last_activity_at) FROM student_progress WHERE enrollment_id = '{eid}'"
        )
        == "t"
    )
