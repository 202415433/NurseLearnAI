"""Audit 2.3.1 (complémentaire) — fonctions SECURITY DEFINER, search_path et masquage d'objets.

Toutes les tentatives adversariales sont faites CONNECTÉES avec les vraies identités applicatives
(`nl_api`, `nl_media_scanner`) ; le superutilisateur ne sert qu'à préparer des données FICTIVES et, dans
`test_search_path_semantics_documented`, à démontrer la sémantique de PostgreSQL (jamais comme preuve de
protection d'un rôle applicatif). Aucune fonction ni migration n'est modifiée.
"""

from __future__ import annotations

import pytest
from conftest import new_id
from test_assessment_0013 import Assess, tx
from test_media_scanner_role import scanner_login
from test_postgres_roles import api_login

SECDEF_0013 = {"nl_publish_cited_quiz_versions", "nl_question_objective_set", "nl_question_retract"}
SECDEF_HISTORIQUES = {
    "nl_enroll", "nl_enrollment_transition", "nl_learning_record", "nl_media_attach", "nl_media_detach",
    "nl_media_reserve", "nl_media_scanner_audit", "nl_media_scanner_identity", "nl_media_scanner_provision",
    "nl_media_set_legal_hold", "nl_media_usage_row", "nl_program_set_enrollment_policy", "nl_release_retract",
}  # fmt: skip
DENIED = ("permission denied", "must be owner", "must be member")


def denied(out: str) -> bool:
    return any(d in out for d in DENIED)


@pytest.fixture
def a(db) -> Assess:
    return Assess(db)


@pytest.fixture
def api(db):
    return api_login(db)


@pytest.fixture
def scanner(db):
    return scanner_login(db)


def test_inventory_sixteen_security_definer_locked(db):
    rows = db.sql(
        "SELECT p.proname || '|' || pg_get_userbyid(p.proowner) || '|' || coalesce(array_to_string(p.proconfig, ';'), '') "
        "|| '|' || has_function_privilege('public', p.oid, 'EXECUTE') FROM pg_proc p "
        "WHERE p.pronamespace = 'public'::regnamespace AND p.prosecdef ORDER BY 1"
    ).splitlines()
    names = {r.split("|")[0] for r in rows}
    assert names == SECDEF_HISTORIQUES | SECDEF_0013
    for r in rows:
        _, owner, config, public = r.split("|")
        assert owner == "nl_owner" and config == "search_path=public, pg_temp" and public == "false", r
    # Aucune fonction SECURITY DEFINER n'exécute de SQL dynamique (EXECUTE) : rien à injecter.
    dyn = db.sql(
        "SELECT count(*) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND prosecdef "
        "AND prosrc ~* '\\mEXECUTE\\M\\s+(format|''|\\$|[a-z_]+\\s*(\\|\\||;))'"
    )
    assert dyn == "0"


def test_no_create_no_temp_for_application_roles(db, api, scanner):
    # Catalogue : aucun CREATE sur public ni sur la base, aucun TEMP (révoqué à PUBLIC par D14), aucun
    # privilège par défaut, aucun autre schéma que public, propriétaire nl_owner.
    for role in ("nl_api", "nl_media_scanner", "nl_assessment_owner"):
        assert (
            db.sql(
                f"SELECT has_schema_privilege('{role}', 'public', 'CREATE') OR has_database_privilege('{role}', "
                f"current_database(), 'CREATE') OR has_database_privilege('{role}', current_database(), 'TEMP')"
            )
            == "f"
        ), role
    assert db.sql("SELECT has_database_privilege('public', current_database(), 'TEMP')") == "f"
    assert db.sql("SELECT count(*) FROM pg_default_acl") == "0"
    assert db.sql("SELECT pg_get_userbyid(nspowner) FROM pg_namespace WHERE nspname = 'public'") == "nl_owner"
    # Connexions réelles : toute création est refusée.
    for who in (api, scanner):
        assert denied(who.fails("CREATE TABLE public.questions_masque (id int)"))
        assert denied(who.fails("CREATE FUNCTION public.nl_actor() RETURNS uuid LANGUAGE sql AS 'SELECT NULL::uuid'"))
        assert denied(who.fails("CREATE TEMP TABLE questions (id uuid)"))  # masquage d'une relation par pg_temp
        assert denied(who.fails("CREATE FUNCTION pg_temp.nl_actor() RETURNS uuid LANGUAGE sql AS 'SELECT NULL::uuid'"))
        assert denied(who.fails("CREATE SCHEMA masque"))
        assert denied(who.fails("CREATE OPERATOR public.=== (LEFTARG = int, RIGHTARG = int, FUNCTION = int4eq)"))
        assert denied(who.fails("CREATE VIEW public.v_answers AS SELECT 1"))


def test_session_search_path_cannot_redirect_security_definer(a, api):
    # Un search_path de session hostile n'a aucun effet : la clause SET de la fonction le remplace pendant
    # l'appel. On le vérifie en connexion nl_api réelle : la fonction contrôlée fonctionne normalement,
    # même avec pg_temp en tête et un schéma inexistant.
    au = a.user("instructor")
    mod, _ = a.module()
    obj = a.objective(mod)
    qid = a.question(au)
    out = api.sql(
        "SET search_path = pg_temp, masque, public; "
        + tx(au, f"SELECT nl_question_objective_set('{qid}', '{obj}', true)")
    )
    assert out.splitlines()[-1] == "t"
    # La session ne peut pas modifier la configuration des fonctions.
    assert denied(api.fails("ALTER FUNCTION nl_question_retract(uuid, text) SET search_path = pg_temp"))
    assert denied(api.fails("ALTER FUNCTION nl_question_retract(uuid, text) SECURITY INVOKER"))
    assert denied(api.fails("GRANT EXECUTE ON FUNCTION nl_media_scanner_provision() TO nl_api"))


def test_search_path_semantics_documented(db):
    """Démonstration (superutilisateur, base jetable) de la sémantique de PostgreSQL 16 — PAS une preuve de
    protection d'un rôle applicatif : ordre effectif de recherche selon la clause search_path."""
    for name, path in (("p_actuel", "public, pg_temp"), ("p_readiness", "pg_catalog, public"),
                       ("p_recommande", "pg_catalog, public, pg_temp")):  # fmt: skip
        db.admin(
            f"CREATE FUNCTION {name}() RETURNS text LANGUAGE sql SECURITY DEFINER SET search_path = {path} "
            "AS $$ SELECT array_to_string(current_schemas(true), ',') $$"
        )
    out = db.admin(
        "CREATE TEMP TABLE t_demo (i int); SELECT p_actuel() || ' # ' || p_readiness() || ' # ' || p_recommande()"
    ).splitlines()[-1]
    actuel, readiness, recommande = (s.strip() for s in out.split("#"))
    # public, pg_temp : pg_catalog implicite EN TÊTE, pg_temp en DERNIER (relations temporaires en dernier).
    assert actuel.startswith("pg_catalog,public,pg_temp_")
    # pg_catalog, public (sans pg_temp) : pg_temp implicite EN TÊTE pour les relations — moins sûr.
    assert readiness.startswith("pg_temp_") and readiness.endswith("pg_catalog,public")
    # pg_catalog, public, pg_temp : même ordre effectif que la configuration actuelle.
    assert recommande == actuel
    db.admin("DROP FUNCTION p_actuel(); DROP FUNCTION p_readiness(); DROP FUNCTION p_recommande()")


def test_functions_and_role_switch_refused(db, api, scanner):
    for fn in ("nl_media_scanner_provision()", "nl_media_scanner_identity()",
               "nl_media_usage_row('lesson', gen_random_uuid(), gen_random_uuid())"):  # fmt: skip
        assert denied(api.fails(f"SELECT {fn}"))
    for fn in ("nl_question_retract(gen_random_uuid(), 'motif de test')",
               "nl_question_objective_set(gen_random_uuid(), gen_random_uuid(), true)",
               "nl_publish_cited_quiz_versions(gen_random_uuid())", "nl_enroll(gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), false)"):  # fmt: skip
        assert denied(scanner.fails(f"SELECT {fn}"))
    admin = db.admin("SELECT current_user")  # superutilisateur du cluster de test (nom variable)
    for role in ("nl_assessment_owner", "nl_owner", "nl_media_scanner", admin):
        assert denied(api.fails(f"SET ROLE {role}"))
        assert denied(api.fails(f"SET SESSION AUTHORIZATION {role}")) or "permission" in api.fails(
            f"SET SESSION AUTHORIZATION {role}"
        )
    assert (
        db.sql("SELECT count(*) FROM pg_auth_members WHERE member IN ('nl_api'::regrole, 'nl_media_scanner'::regrole)")
        == "0"
    )


def test_indirect_answer_key_access_refused(a, api):
    au, rv = a.user("instructor"), a.user("medical_reviewer")
    qid = a.approved_question(au, rv)
    for query in (
        "SELECT a FROM answers a",
        "SELECT to_jsonb(a) FROM answers a",
        "COPY answers TO STDOUT",
        "COPY (SELECT is_correct FROM answers) TO STDOUT",
        "SELECT explanation_i18n FROM questions",
        "SELECT q FROM questions q",
        "TABLE answers",
        f"SELECT * FROM answers WHERE question_id = '{qid}' AND is_correct",
    ):
        assert denied(api.fails(query)), query
    # Les fonctions accessibles à nl_api ne renvoient jamais de corrigé.
    out = api.sql("SELECT nl_quiz_version_validity(gen_random_uuid())::text")
    assert "is_correct" not in out and "match_key" not in out


def test_question_objectives_writes_refused(a, api):
    au = a.user("instructor")
    mod, _ = a.module()
    obj, qid = a.objective(mod), a.question(au)
    for query in (
        f"INSERT INTO question_objectives (question_id, objective_id, linked_by) VALUES ('{qid}', '{obj}', '{au}')",
        f"UPDATE question_objectives SET linked_by = '{au}'",
        "DELETE FROM question_objectives",
        "TRUNCATE question_objectives",
        "ALTER TABLE question_objectives DISABLE TRIGGER ALL",
    ):
        assert denied(api.fails(query)), query


def test_no_escalation_through_new_security_definer_functions(a, api):
    au, rv, out = a.user("instructor"), a.user("medical_reviewer"), a.user()
    mod, _ = a.module()
    obj, qid = a.objective(mod), a.question(au)
    # Sans acteur déclaré, ou avec un acteur sans permission : refus (le contrôle d'acteur est dans la fonction).
    assert "sans acteur déclaré" in api.fails(f"SELECT nl_question_objective_set('{qid}', '{obj}', true)")
    assert "nl:" in api.fails(tx(out, f"SELECT nl_question_objective_set('{qid}', '{obj}', true)"))
    assert "nl:" in api.fails(tx(out, f"SELECT nl_question_retract('{qid}', 'motif suffisant')"))
    assert "nl:" in api.fails(tx(au, f"SELECT nl_question_retract('{qid}', 'brouillon : refus attendu')"))
    # Un appel autorisé n'ouvre aucun privilège : la session reste nl_api, sans nouvel objet ni droit.
    before = a.db.sql("SELECT count(*) FROM pg_class WHERE relnamespace = 'public'::regnamespace")
    assert api.sql(tx(au, f"SELECT nl_question_objective_set('{qid}', '{obj}', true)")).splitlines()[-1] == "t"
    assert api.sql("SELECT current_user || '|' || session_user") == "nl_api|nl_api"
    assert a.db.sql("SELECT count(*) FROM pg_class WHERE relnamespace = 'public'::regnamespace") == before
    assert denied(api.fails("INSERT INTO question_safety_retractions (id) VALUES (gen_random_uuid())"))
    # La cascade de publication est sans effet hors version de module publiée.
    a.approve_q(qid, au, rv)
    api.sql(f"SELECT nl_publish_cited_quiz_versions('{new_id()}')")
    assert a.db.sql(f"SELECT status FROM questions WHERE id = '{qid}'") == "approved"
    # Les motifs de retrait ne sont jamais recopiés dans l'audit ; un retrait n'altère aucun résultat.
    api.sql(tx(rv, f"SELECT nl_question_retract('{qid}', 'Motif confidentiel de test')"))
    assert a.db.sql("SELECT count(*) FROM audit_logs WHERE metadata::text LIKE '%Motif confidentiel%'") == "0"
    assert denied(api.fails("UPDATE exam_attempts SET passed = true"))
