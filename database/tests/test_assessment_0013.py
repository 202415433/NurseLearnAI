"""2.3.1 — migration 0013 (évaluations) sur PostgreSQL réel : S-01 à S-49 de docs/PHASE2.3.1-READINESS.md § 6.

Chaque test cite les cas qu'il couvre (correspondance : docs/PHASE2.3.1-TRACEABILITY.md). Données FICTIVES et
non médicales (sauf le test des sources, programme marqué médical mais jamais publié réellement).
Les tests adversariaux s'exécutent CONNECTÉS en `nl_api` ; les courses utilisent deux connexions réelles.
"""

from __future__ import annotations

import json
import os
import threading
import time

import psycopg
import pytest
from conftest import SCHEMA, Db, SqlError, build_db, new_id
from editorial import EditorialV2, q
from test_media_foundation import Media
from test_postgres_roles import api_login
from test_program_versions import World, _signature

UP = SCHEMA / "0013_assessment_versioning.sql"
DOWN = SCHEMA / "0013_assessment_versioning_down.sql"
TWELVE = [
    "questions",
    "answers",
    "question_references",
    "quizzes",
    "quiz_questions",
    "exam_attempts",
    "attempt_responses",
    "competencies",
    "competency_scopes",
    "learning_objectives",
    "objective_competencies",
    "competency_assessments",
]


def tx(actor: str | None, sql: str, comment: str | None = None) -> str:
    parts = ["BEGIN;"]
    if actor:
        parts.append(f"SELECT set_config('nl.actor_id', '{actor}', true);")
    if comment:
        parts.append(f"SELECT set_config('nl.decision_comment', {q(comment)}, true);")
    return " ".join(parts + [sql.rstrip(";") + ";", "COMMIT;"])


def j(value) -> str:
    return q(json.dumps(value))


class Assess(World):
    """Monde de test : programmes, modules, versions de question et de quiz, éditions, inscriptions."""

    def __init__(self, db: Db):
        super().__init__(db)
        self.ed = EditorialV2(db)

    # ------------------------------------------------------------------ versions de question
    def question(
        self,
        author: str,
        org: str | None = None,
        qtype: str = "single_choice",
        options=None,
        lineage: str | None = None,
        version_no: int = 1,
        jurisdiction: str | None = None,
        derived_from: str | None = None,
    ) -> str:
        qid = new_id()
        cols = {
            "id": qid,
            "type": qtype,
            "specialty_id": self.spec,
            "level": "beginner",
            "difficulty": 2,
            "author_id": author,
            "version_no": version_no,
        }
        sql_vals = [q(str(v)) for v in cols.values()]
        extra_cols, extra_vals = [], []
        for col, val in (
            ("organization_id", org),
            ("lineage_id", lineage),
            ("jurisdiction_id", jurisdiction),
            ("derived_from_id", derived_from),
        ):
            if val:
                extra_cols.append(col)
                extra_vals.append(q(val))
        self.db.sql(
            f"INSERT INTO questions ({', '.join(list(cols) + extra_cols)}, stem_i18n, explanation_i18n) VALUES "
            f"({', '.join(sql_vals + extra_vals)}, {j({'fr': 'Énoncé fictif ' + qid[:6]})}, {j({'fr': 'Explication'})})"
        )
        if options is None:
            options = {
                "single_choice": [("A", True, None), ("B", False, None), ("C", False, None)],
                "true_false": [("Vrai", True, None), ("Faux", False, None)],
                "multiple_choice": [("A", True, None), ("B", True, None), ("C", False, None)],
                "matching": [
                    ("G1", False, "k1"),
                    ("D1", False, "k1"),
                    ("G2", False, "k2"),
                    ("D2", False, "k2"),
                    ("G3", False, "k3"),
                    ("D3", False, "k3"),
                ],
            }.get(qtype, [("A", True, None), ("B", False, None)])
        for pos, (text, ok, key) in enumerate(options):
            self.db.sql(
                f"INSERT INTO answers (question_id, position, text_i18n, is_correct, match_key) VALUES "
                f"('{qid}', {pos}, {j({'fr': text})}, {str(ok).lower()}, {q(key) if key else 'NULL'})"
            )
        return qid

    def set_q(self, qid: str, status: str, actor: str, extra: str = "", comment: str | None = None) -> str:
        return self.db.sql(tx(actor, f"UPDATE questions SET status = '{status}'{extra} WHERE id = '{qid}'", comment))

    def approve_q(self, qid: str, author: str, reviewer: str) -> str:
        self.set_q(qid, "medical_review", author)
        self.set_q(qid, "approved", reviewer, ", next_review_due = current_date + 365")
        return qid

    def approved_question(self, author: str, reviewer: str, **kw) -> str:
        return self.approve_q(self.question(author, **kw), author, reviewer)

    # ------------------------------------------------------------------ objectifs
    def objective(self, module: str, text: str = "Objectif") -> str:
        oid = new_id()
        self.db.sql(
            f"INSERT INTO learning_objectives (id, module_id, text_i18n, bloom_level) "
            f"VALUES ('{oid}', '{module}', {j({'fr': text})}, 'understand')"
        )
        return oid

    def link(self, actor: str, qid: str, obj: str, attach: bool = True) -> str:
        return self.db.sql(
            tx(actor, f"SELECT nl_question_objective_set('{qid}', '{obj}', {str(attach).lower()})")
        ).splitlines()[-1]

    # ------------------------------------------------------------------ quiz
    def quiz(self, module: str) -> str:
        zid = new_id()
        self.db.sql(
            f"INSERT INTO quizzes (id, module_id, kind, title_i18n) VALUES ('{zid}', '{module}', 'module_final', "
            f"{j({'fr': 'Quiz fictif'})})"
        )
        return zid

    def quiz_version(
        self,
        quiz: str,
        author: str,
        questions: list[str],
        mode: str = "assessment",
        essential: list[str] = (),
        points: float = 1,
        extra: dict | None = None,
    ) -> str:
        vid = new_id()
        cols = {"mode": mode, **(extra or {})}
        names = ", ".join(cols)
        vals = ", ".join(q(str(v)) for v in cols.values())
        ess = "ARRAY[" + ",".join(q(e) for e in essential) + "]::uuid[]" if essential else "'{}'::uuid[]"
        self.db.sql(
            f"INSERT INTO quiz_versions (id, quiz_id, version_no, author_id, essential_objective_ids, {names}) "
            f"SELECT '{vid}', '{quiz}', coalesce(max(version_no), 0) + 1, '{author}', {ess}, {vals} "
            f"FROM quiz_versions WHERE quiz_id = '{quiz}'"
        )
        for pos, qid in enumerate(questions):
            self.db.sql(
                f"INSERT INTO quiz_questions (quiz_id, quiz_version_id, question_id, position, points) "
                f"VALUES ('{quiz}', '{vid}', '{qid}', {pos}, {points})"
            )
        return vid

    def set_qv(self, vid: str, status: str, actor: str, comment: str | None = None) -> str:
        return self.db.sql(tx(actor, f"UPDATE quiz_versions SET status = '{status}' WHERE id = '{vid}'", comment))

    def approve_qv(self, vid: str, author: str, reviewer: str) -> str:
        self.set_qv(vid, "medical_review", author)
        self.set_qv(vid, "approved", reviewer)
        return vid

    # ------------------------------------------------------------------ chaîne complète
    def course(
        self,
        author: str,
        reviewer: str,
        n_questions: int = 3,
        required: bool = True,
        medical: bool = False,
        org: str | None = None,
        essential: bool = False,
    ):
        program = self.program(org=org, medical=medical)
        module, (lesson,) = self.module(org=org)
        fr = self.ed.approved_version(lesson, author, reviewer, "fr")
        obj = self.objective(module)
        qids = []
        for _ in range(n_questions):
            qid = self.question(author, org=org)
            self.link(author, qid, obj)
            self.approve_q(qid, author, reviewer)
            qids.append(qid)
        quiz = self.quiz(module)
        qv = self.approve_qv(
            self.quiz_version(quiz, author, qids, essential=[obj] if essential else []), author, reviewer
        )
        mv = self.ed.module_version(module, author, [(lesson, {"fr": fr})])
        self.db.sql(
            "INSERT INTO module_version_quizzes (module_version_id, module_id, quiz_id, quiz_version_id, position, required) "
            f"VALUES ('{mv}', '{module}', '{quiz}', '{qv}', 0, {str(required).lower()})"
        )
        self.ed.set_status("module_versions", mv, "medical_review", author)
        self.ed.set_status("module_versions", mv, "approved", reviewer)
        return {
            "program": program,
            "module": module,
            "lesson": lesson,
            "fr": fr,
            "objective": obj,
            "questions": qids,
            "quiz": quiz,
            "qv": qv,
            "mv": mv,
        }

    def publish(self, c: dict, author: str, reviewer: str) -> str:
        rid = self.ed.release_v2(c["program"], author, [(c["module"], c["mv"])])
        self.ed.publish_release(rid, author, reviewer)
        c["release"] = rid
        return rid

    def attempt_sql(self, user: str, c: dict, enrollment: str, snapshot=None, crid: str | None = None) -> str:
        return (
            "INSERT INTO exam_attempts (id, user_id, quiz_id, quiz_version_id, enrollment_id, release_id, client_request_id, "
            f"form_snapshot) VALUES ('{new_id()}', '{user}', '{c['quiz']}', '{c['qv']}', '{enrollment}', '{c['release']}', "
            f"'{crid or new_id()}', {j(snapshot if snapshot is not None else {'questions': c['questions']})}) RETURNING id"
        )

    def attempt(self, user: str, c: dict, enrollment: str, **kw) -> str:
        return self.db.sql(self.attempt_sql(user, c, enrollment, **kw)).splitlines()[0]


@pytest.fixture
def a(db) -> Assess:
    return Assess(db)


@pytest.fixture
def people(a):
    return {
        "author": a.user("instructor"),
        "reviewer": a.user("medical_reviewer"),
        "reviewer2": a.user("medical_reviewer"),
        "student": a.user("student"),
        "outsider": a.user(),
    }


@pytest.fixture
def published(a, people):
    c = a.course(people["author"], people["reviewer"])
    a.publish(c, people["author"], people["reviewer"])
    c["enrollment"] = a.enroll(people["student"], c["program"], c["release"])
    return c


@pytest.fixture
def api(db):
    return api_login(db)


def conn(db: Db):
    return psycopg.connect(
        host=os.environ.get("NL_TEST_PGHOST", "localhost"),
        port=os.environ.get("NL_TEST_PGPORT", "5432"),
        user=os.environ.get("NL_TEST_PGUSER", "postgres"),
        password=os.environ.get("PGPASSWORD"),
        dbname=db.name,
        autocommit=False,
    )


# =========================================================================== structure, garde d'entrée
def test_s27_structure_84_tables_and_head_verification(db):  # S-27, EX-01
    assert (
        db.sql("SELECT count(*) FROM pg_tables WHERE schemaname = 'public' AND tablename <> 'alembic_version'") == "84"
    )
    for t in (
        "quiz_versions",
        "module_version_quizzes",
        "question_safety_retractions",
        "attempt_status_events",
        "question_objectives",
    ):
        assert db.sql(f"SELECT to_regclass('public.{t}') IS NOT NULL") == "t", t
    assert db.sql("SELECT count(*) FROM pg_tables WHERE tablename LIKE '%question_versions%'") == "0"  # Q-D3
    db.file(SCHEMA.parent / "checks" / "verify_head.sql")  # lève si un invariant de tête manque


@pytest.fixture
def scratch():
    made: list[Db] = []

    def _make(tag: str, upto: str = "0012_enrollment_learning_journey") -> Db:
        d = build_db(f"nl_a13_{tag}_{os.getpid()}", upto=upto)
        made.append(d)
        return d

    yield _make
    for d in made:
        d.admin(f"DROP DATABASE IF EXISTS {d.name} WITH (FORCE)")


def test_s26_entry_guard_refuses_any_row_in_the_twelve_tables(scratch):  # S-26, EX-02
    d = scratch("guard")
    w = World(d)
    mid, _ = w.module()
    inserts = {
        "competencies": f"INSERT INTO competencies (code, specialty_id, title_i18n, domain) VALUES ('c-x', '{w.spec}', "
        f"'{{\"fr\":\"C\"}}', 'knowledge')",
        "learning_objectives": f"INSERT INTO learning_objectives (module_id, text_i18n, bloom_level) "
        f"VALUES ('{mid}', '{{\"fr\":\"O\"}}', 'apply')",
        "quizzes": f"INSERT INTO quizzes (module_id, kind, title_i18n) VALUES ('{mid}', 'practice', '{{\"fr\":\"Q\"}}')",
    }
    for table, sql in inserts.items():
        d.sql(f"BEGIN; {sql}; COMMIT;")
        before = _signature(d)
        err = _apply_fails(d)
        assert "tables d'évaluation non vides" in err and f"{table}=1" in err
        assert _signature(d) == before  # aucune modification par 0013 (transaction annulée)
        assert d.sql(f"SELECT count(*) FROM {table}") == "1"  # données conservées, aucune suppression
        d.sql(f"DELETE FROM {table}")


def _apply_fails(d: Db) -> str:
    try:
        d._run(["-1", "-f", str(UP)])
    except SqlError as exc:
        return str(exc)
    raise AssertionError("0013 aurait dû refuser de s'appliquer")


# =========================================================================== versions de question (Q-D3, Q-E1)
def test_s28_question_lineage_numbering_and_derivation(a, people):  # S-28, EX-03
    au, rv = people["author"], people["reviewer"]
    v1 = a.approved_question(au, rv)
    assert a.db.sql(f"SELECT lineage_id = id FROM questions WHERE id = '{v1}'") == "t"
    v2 = a.question(au, lineage=v1, version_no=2)
    assert "nl:version_sequence" in a.db.fails(
        f"INSERT INTO questions (type, specialty_id, level, difficulty, author_id, version_no, lineage_id, stem_i18n, "
        f"explanation_i18n) VALUES ('single_choice', '{a.spec}', 'beginner', 1, '{au}', 5, '{v1}', "
        f'\'{{"fr":"x"}}\', \'{{"fr":"y"}}\')'
    )
    # Un seul brouillon par lignée (v2 l'est déjà).
    err = a.db.fails(
        f"INSERT INTO questions (type, specialty_id, level, difficulty, author_id, version_no, lineage_id, stem_i18n, "
        f"explanation_i18n) VALUES ('single_choice', '{a.spec}', 'beginner', 1, '{au}', 3, '{v1}', "
        f'\'{{"fr":"x"}}\', \'{{"fr":"y"}}\')'
    )
    assert "ux_questions_one_draft_per_lineage" in err
    # Version suivante : même juridiction, établissement, format (adaptation = nouvelle lignée).
    qc = a.db.sql("SELECT id FROM jurisdictions WHERE code = 'CA-QC'")
    a.db.sql(f"DELETE FROM answers WHERE question_id = '{v2}'; DELETE FROM questions WHERE id = '{v2}'")  # brouillon
    assert "nl:lineage_scope" in a.db.fails(
        f"INSERT INTO questions (type, specialty_id, level, difficulty, author_id, version_no, lineage_id, jurisdiction_id, "
        f"stem_i18n, explanation_i18n) VALUES ('single_choice', '{a.spec}', 'beginner', 1, '{au}', 2, '{v1}', '{qc}', "
        f'\'{{"fr":"x"}}\', \'{{"fr":"y"}}\')'
    )
    adapt = a.question(au, jurisdiction=qc, derived_from=v1)
    assert a.db.sql(f"SELECT lineage_id = id AND version_no = 1 FROM questions WHERE id = '{adapt}'") == "t"
    # Empreinte reproductible.
    assert a.db.sql(f"SELECT content_sha256 = nl_question_sha256(id) FROM questions WHERE id = '{v1}'") == "t"
    assert v2


def test_s29_question_workflow_transitions_and_self_review(a, people):  # S-29, EX-04
    au, rv = people["author"], people["reviewer"]
    qid = a.question(au)
    assert "Transition interdite" in a.db.fails(tx(rv, f"UPDATE questions SET status = 'approved' WHERE id = '{qid}'"))
    assert "Transition interdite" in a.db.fails(tx(au, f"UPDATE questions SET status = 'published' WHERE id = '{qid}'"))
    a.set_q(qid, "medical_review", au)
    # Auto-approbation : l'auteur détient aussi content:review.
    a.db.sql(
        "BEGIN; SELECT set_config('nl.role_grant_bypass', 'on', true); INSERT INTO user_roles (user_id, role_id) "
        f"SELECT '{au}', id FROM roles WHERE code = 'medical_reviewer'; COMMIT;"
    )
    assert "Auto-approbation" in a.db.fails(
        tx(au, f"UPDATE questions SET status = 'approved', next_review_due = current_date + 365 WHERE id = '{qid}'")
    )
    assert "motif obligatoire" in a.db.fails(tx(rv, f"UPDATE questions SET status = 'draft' WHERE id = '{qid}'"))
    a.set_q(qid, "draft", rv, comment="Corriger l'option B")
    a.approve_q(qid, au, rv)
    assert (
        a.db.sql(
            f"SELECT count(*) FROM editorial_decisions WHERE entity_type = 'question_version' AND entity_id = '{qid}'"
        )
        == "4"
    )
    assert "brouillon" in a.db.fails(
        f"INSERT INTO questions (type, specialty_id, level, difficulty, stem_i18n, explanation_i18n, "
        f"status) VALUES ('true_false', '{a.spec}', 'beginner', 1, '{{\"fr\":\"x\"}}', "
        f"'{{\"fr\":\"y\"}}', 'approved')"
    )


def test_s29_formats_open_and_structures(a, people):  # S-29/EX-04, M16 (formats), EX-06
    au, rv = people["author"], people["reviewer"]
    for qtype in ("single_choice", "true_false", "multiple_choice", "matching"):
        a.approved_question(au, rv, qtype=qtype)
    # Formats reportés : restent dans le modèle, ne quittent pas le brouillon.
    short = a.question(au, qtype="short_answer", options=[("Réponse", True, None)])
    assert "non ouvert" in a.db.fails(tx(au, f"UPDATE questions SET status = 'medical_review' WHERE id = '{short}'"))
    bad = {
        "single_choice": [("A", True, None), ("B", True, None)],
        "true_false": [("Vrai", True, None), ("Faux", False, None), ("?", False, None)],
        "multiple_choice": [("A", False, None), ("B", False, None)],
        "matching": [("G1", False, "k1"), ("D1", False, "k1"), ("G2", False, "k2")],
    }
    for qtype, opts in bad.items():
        qid = a.question(au, qtype=qtype, options=opts)
        assert "nl:invalid_structure" in a.db.fails(
            tx(au, f"UPDATE questions SET status = 'medical_review' WHERE id = '{qid}'")
        ), qtype
    nine = [(f"x{i}", False, f"k{i // 2}") for i in range(18)]  # 9 paires > 8
    qid = a.question(au, qtype="matching", options=nine)
    assert "nl:invalid_structure" in a.db.fails(
        tx(au, f"UPDATE questions SET status = 'medical_review' WHERE id = '{qid}'")
    )
    dup = a.question(au, options=[("A", True, None), ("A", False, None)])
    assert "nl:duplicate_option" in a.db.fails(
        tx(au, f"UPDATE questions SET status = 'medical_review' WHERE id = '{dup}'")
    )


def test_s11_s31_frozen_options_and_content(a, people):  # S-11, S-31, EX-06, EX-08
    au, rv = people["author"], people["reviewer"]
    qid = a.approved_question(au, rv)
    opt = a.db.sql(f"SELECT id FROM answers WHERE question_id = '{qid}' ORDER BY position LIMIT 1")
    for sql in (
        f"UPDATE answers SET is_correct = false WHERE id = '{opt}'",
        f"UPDATE answers SET text_i18n = '{{\"fr\":\"Autre\"}}' WHERE id = '{opt}'",
        f"DELETE FROM answers WHERE id = '{opt}'",
        f"INSERT INTO answers (question_id, position, text_i18n) VALUES ('{qid}', 9, '{{\"fr\":\"Z\"}}')",
        f"UPDATE questions SET stem_i18n = '{{\"fr\":\"Modifié\"}}' WHERE id = '{qid}'",
        f"UPDATE questions SET explanation_i18n = '{{\"fr\":\"Modifié\"}}' WHERE id = '{qid}'",
    ):
        assert "nl:not_draft" in a.db.fails(sql), sql
    draft = a.question(au)
    other = a.db.sql(f"SELECT id FROM answers WHERE question_id = '{draft}' LIMIT 1")
    assert "nl:immutable" in a.db.fails(f"UPDATE answers SET question_id = '{qid}' WHERE id = '{other}'")
    # Une nouvelle version a ses propres options (identifiants jamais partagés).
    v2 = a.question(au, lineage=qid, version_no=2)
    assert (
        a.db.sql(
            f"SELECT count(*) FROM answers a JOIN answers b ON a.id = b.id "
            f"WHERE a.question_id = '{qid}' AND b.question_id = '{v2}'"
        )
        == "0"
    )
    # Transition : aucune modification de contenu.
    a.set_q(v2, "medical_review", au)
    assert "nl:immutable" in a.db.fails(
        tx(
            rv,
            f"UPDATE questions SET status = 'approved', next_review_due = current_date + 1, "
            f"stem_i18n = '{{\"fr\":\"glissé\"}}' WHERE id = '{v2}'",
        )
    )


# =========================================================================== versions de quiz (politique figée)
def test_s30_quiz_version_policy_bounds_and_inert_phase1_columns(a, people):  # S-30, S-10, EX-05
    au, rv = people["author"], people["reviewer"]
    mod, _ = a.module()
    quiz = a.quiz(mod)
    for extra, frag in (
        ({"pass_threshold_bp": 0}, "pass_threshold_bp"),
        ({"pass_threshold_bp": 10001}, "pass_threshold_bp"),
        ({"max_attempts": 0}, "max_attempts"),
        ({"time_limit_seconds": 10}, "time_limit_seconds"),
    ):
        assert frag in a.db.fails(
            f"INSERT INTO quiz_versions (quiz_id, version_no, author_id, {list(extra)[0]}) "
            f"VALUES ('{quiz}', 1, '{au}', {list(extra.values())[0]})"
        )
    v = a.quiz_version(quiz, au, [])
    assert (
        a.db.sql(
            f"SELECT pass_threshold_bp || ':' || max_attempts || ':' || mode || ':' || (time_limit_seconds IS NULL) "
            f"FROM quiz_versions WHERE id = '{v}'"
        )
        == "8000:3:assessment:true"
    )
    assert "1 à 200" in a.db.fails(tx(au, f"UPDATE quiz_versions SET status = 'medical_review' WHERE id = '{v}'"))
    qs = [a.approved_question(au, rv) for _ in range(3)]
    for pos, qid in enumerate(qs):
        a.db.sql(
            f"INSERT INTO quiz_questions (quiz_id, quiz_version_id, question_id, position) VALUES ('{quiz}', '{v}', '{qid}', {pos})"
        )
    a.db.sql(f"UPDATE quiz_versions SET min_valid_questions = 4 WHERE id = '{v}'")
    assert "nl:invalid_min_valid" in a.db.fails(
        tx(au, f"UPDATE quiz_versions SET status = 'medical_review' WHERE id = '{v}'")
    )
    a.db.sql(f"UPDATE quiz_versions SET min_valid_questions = NULL WHERE id = '{v}'")
    a.approve_qv(v, au, rv)
    assert a.db.sql(f"SELECT min_valid_questions FROM quiz_versions WHERE id = '{v}'") == "3"  # défaut min(5, n)
    for sql in (
        f"UPDATE quiz_versions SET pass_threshold_bp = 5000 WHERE id = '{v}'",
        f"UPDATE quiz_versions SET mode = 'training' WHERE id = '{v}'",
        f"UPDATE quiz_versions SET max_attempts = 9 WHERE id = '{v}'",
        f"UPDATE quiz_questions SET points = 5 WHERE quiz_version_id = '{v}'",  # S-12
        f"DELETE FROM quiz_questions WHERE quiz_version_id = '{v}'",
    ):
        assert "nl:not_draft" in a.db.fails(sql), sql
    for sql in (
        f"UPDATE quizzes SET pass_mark_pct = 50 WHERE id = '{quiz}'",
        f"UPDATE quizzes SET shuffle = false WHERE id = '{quiz}'",
        f"UPDATE quizzes SET status = 'published' WHERE id = '{quiz}'",
    ):
        assert "nl:immutable" in a.db.fails(sql), sql
    assert "nl:history" in a.db.fails(f"DELETE FROM quizzes WHERE id = '{quiz}'")


def test_s32_chain_requires_approved_components(a, people):  # S-32, EX-07, EX-39
    au, rv = people["author"], people["reviewer"]
    mod, (les,) = a.module()
    quiz = a.quiz(mod)
    draft_q = a.question(au)
    v = a.quiz_version(quiz, au, [draft_q])
    assert "nl:unsubmitted_component" in a.db.fails(
        tx(au, f"UPDATE quiz_versions SET status = 'medical_review' WHERE id = '{v}'")
    )
    a.set_q(draft_q, "medical_review", au)
    a.set_qv(v, "medical_review", au)
    assert "nl:unapproved_component" in a.db.fails(
        tx(rv, f"UPDATE quiz_versions SET status = 'approved' WHERE id = '{v}'")
    )
    # Version de module citant une version de quiz non approuvée : refusée à la soumission.
    fr = a.ed.approved_version(les, au, rv, "fr")
    mv = a.ed.module_version(mod, au, [(les, {"fr": fr})])
    a.db.sql(
        f"INSERT INTO module_version_quizzes (module_version_id, module_id, quiz_id, quiz_version_id, position) "
        f"VALUES ('{mv}', '{mod}', '{quiz}', '{v}', 0)"
    )
    # Quiz d'un autre module : refusé par construction (clé composée).
    other, _ = a.module()
    other_quiz = a.quiz(other)
    ov = a.quiz_version(other_quiz, au, [])
    assert (
        "foreign key"
        in a.db.fails(
            f"INSERT INTO module_version_quizzes (module_version_id, module_id, quiz_id, quiz_version_id, position) "
            f"VALUES ('{mv}', '{mod}', '{other_quiz}', '{ov}', 1)"
        ).lower()
    )
    a.ed.set_status("module_versions", mv, "medical_review", au)
    assert "nl:unapproved_component" in a.ed.fails(
        rv, f"UPDATE module_versions SET status = 'approved' WHERE id = '{mv}'"
    )
    # Média non sain sur une question : soumission refusée.
    mq = a.question(au)
    asset = Media(a.db).reserve(au)  # média réservé (état pending_upload : non sain)
    a.db.sql(f"UPDATE questions SET media_asset_id = '{asset}' WHERE id = '{mq}'")
    assert "nl:media_not_clean" in a.db.fails(
        tx(au, f"UPDATE questions SET status = 'medical_review' WHERE id = '{mq}'")
    )


def test_t75_required_quiz_must_be_in_assessment_mode(a, people):  # T-75, EX-19 (Q-M1)
    au, rv = people["author"], people["reviewer"]
    mod, (les,) = a.module()
    quiz = a.quiz(mod)
    v = a.quiz_version(quiz, au, [a.approved_question(au, rv)], mode="training")
    fr = a.ed.approved_version(les, au, rv, "fr")
    mv = a.ed.module_version(mod, au, [(les, {"fr": fr})])
    ins = (
        f"INSERT INTO module_version_quizzes (module_version_id, module_id, quiz_id, quiz_version_id, position, required) "
        f"VALUES ('{mv}', '{mod}', '{quiz}', '{v}', 0, true)"
    )
    assert "nl:required_needs_assessment" in a.db.fails(ins)
    a.db.sql(ins.replace(", true)", ", false)"))  # facultatif en entraînement : accepté
    assert "nl:required_needs_assessment" in a.db.fails(
        f"UPDATE module_version_quizzes SET required = true WHERE module_version_id = '{mv}'"
    )
    a.db.sql(f"DELETE FROM module_version_quizzes WHERE module_version_id = '{mv}'")
    a.db.sql(f"UPDATE quiz_versions SET mode = 'assessment' WHERE id = '{v}'")
    a.db.sql(ins)
    assert "nl:required_needs_assessment" in a.db.fails(f"UPDATE quiz_versions SET mode = 'training' WHERE id = '{v}'")


def test_s29_versions_in_use_cannot_be_archived_and_publication_cascades(a, people, published):  # S-29, EX-09
    au, rv = people["author"], people["reviewer"]
    c = published
    assert a.db.sql(f"SELECT status FROM quiz_versions WHERE id = '{c['qv']}'") == "published"
    assert (
        a.db.sql(
            f"SELECT string_agg(DISTINCT status, ',') FROM questions WHERE id IN "
            f"({','.join(q(x) for x in c['questions'])})"
        )
        == "published"
    )
    assert "nl:in_use" in a.db.fails(tx(rv, f"UPDATE quiz_versions SET status = 'archived' WHERE id = '{c['qv']}'"))
    assert "nl:in_use" in a.db.fails(
        tx(rv, f"UPDATE questions SET status = 'archived' WHERE id = '{c['questions'][0]}'")
    )
    assert (
        a.db.sql(
            f"SELECT count(*) FROM editorial_decisions WHERE entity_type = 'quiz_version' AND entity_id = '{c['qv']}' "
            f"AND decision = 'published'"
        )
        == "1"
    )
    # Empreinte des versions de module sans quiz : inchangée (compatibilité des éditions existantes).
    mod, (les,) = a.module()
    fr = a.ed.approved_version(les, au, rv, "fr")
    mv = a.ed.approved_module_version(mod, au, rv, [(les, {"fr": fr})])
    assert (
        a.db.sql(f"SELECT content_sha256 = nl_module_version_sha256(id) FROM module_versions WHERE id = '{mv}'") == "t"
    )


# =========================================================================== juridictions, établissements, sources
def test_s15_s16_jurisdiction_organization_and_medical_sources(a, people):  # S-15, S-16, EX-10, EX-11
    au, rv = people["author"], people["reviewer"]
    on = a.db.sql("SELECT id FROM jurisdictions WHERE code <> 'CA-QC' AND parent_id IS NULL LIMIT 1")
    c = a.course(au, rv)
    rel = a.ed.release_v2(c["program"], au, [(c["module"], c["mv"])])
    a.ed.set_status("program_releases", rel, "medical_review", au)
    # Question d'une autre juridiction dans une nouvelle chaîne : refusée à la validation d'édition.
    foreign = a.course(au, rv)
    a.db.sql(
        "BEGIN; ALTER TABLE questions DISABLE TRIGGER trg_questions_20_workflow; "
        f"UPDATE questions SET jurisdiction_id = '{on}' WHERE id = '{foreign['questions'][0]}'; "
        "ALTER TABLE questions ENABLE TRIGGER trg_questions_20_workflow; COMMIT;"
    )  # donnée forgée (exploitation)
    rel2 = a.ed.release_v2(foreign["program"], au, [(foreign["module"], foreign["mv"])])
    assert "nl:incoherent_reference" in a.ed.fails(
        au, f"UPDATE program_releases SET status = 'medical_review' WHERE id = '{rel2}'"
    )
    # Programme médical : chaque question doit citer une source active et vérifiée.
    med = a.course(au, rv, medical=True)
    rel3 = a.ed.release_v2(med["program"], au, [(med["module"], med["mv"])])
    a.ed.set_status("program_releases", rel3, "medical_review", au)
    assert "nl:missing_source" in a.ed.fails(rv, f"UPDATE program_releases SET status = 'approved' WHERE id = '{rel3}'")


def test_s15_question_of_another_organization_refused_in_quiz(a, people):  # S-15, EX-11
    org_a, org_b = a.org(), a.org()
    au_b = a.user("instructor", org=org_b)
    qb = a.question(au_b, org=org_b)
    mod_a, _ = a.module(org=org_a)
    quiz_a = a.quiz(mod_a)
    v = a.quiz_version(quiz_a, people["author"], [])
    err = a.db.fails(
        f"INSERT INTO quiz_questions (quiz_id, quiz_version_id, question_id, position) "
        f"VALUES ('{quiz_a}', '{v}', '{qb}', 0)"
    )
    assert "check" in err.lower() or "établissement" in err.lower()


# =========================================================================== objectifs (Q-V1b, arbitrage 1)
def test_s34_s35_question_objectives_controlled_function(a, people, api):  # S-34, S-35, EX-17
    au, rv, out = people["author"], people["reviewer"], people["outsider"]
    mod, _ = a.module()
    obj = a.objective(mod)
    qid = a.question(au)
    assert a.link(au, qid, obj) == "t"
    assert a.link(au, qid, obj) == "f"  # idempotent, aucun doublon
    assert (
        a.db.sql(f"SELECT count(*) FROM audit_logs WHERE action = 'question.objective_linked' AND entity_id = '{qid}'")
        == "1"
    )
    assert "nl:not_found" in a.db.fails(tx(out, f"SELECT nl_question_objective_set('{qid}', '{obj}', true)"))
    assert "question_objectives_pkey" in a.db.fails(
        f"INSERT INTO question_objectives (question_id, objective_id, linked_by) VALUES ('{qid}', '{obj}', '{au}')"
    )
    # Autre établissement, autre spécialité : refusés.
    org = a.org()
    mod_org, _ = a.module(org=org)
    assert "nl:organization_scope" in a.db.fails(
        tx(au, f"SELECT nl_question_objective_set('{qid}', '{a.objective(mod_org)}', true)")
    )
    other_spec = a.db.sql("SELECT id FROM specialties WHERE id <> '" + a.spec + "' LIMIT 1")
    mod_x = new_id()
    a.db.sql(
        f"INSERT INTO modules (id, code, specialty_id, level, title_i18n) VALUES ('{mod_x}', 'm-{mod_x[:8]}', "
        f"'{other_spec}', 'beginner', '{{\"fr\":\"X\"}}')"
    )
    assert "nl:incompatible_objective" in a.db.fails(
        tx(au, f"SELECT nl_question_objective_set('{qid}', '{a.objective(mod_x)}', true)")
    )
    # Détachement en brouillon ; aucune modification ; gel après soumission.
    assert a.link(au, qid, obj, attach=False) == "t"
    assert a.link(au, qid, obj) == "t"
    assert "nl:immutable" in a.db.fails(
        f"UPDATE question_objectives SET objective_id = objective_id WHERE question_id = '{qid}'"
    )
    a.approve_q(qid, au, rv)
    assert "nl:not_draft" in a.db.fails(tx(au, f"SELECT nl_question_objective_set('{qid}', '{obj}', false)"))
    assert "nl:not_draft" in a.db.fails(f"DELETE FROM question_objectives WHERE question_id = '{qid}'")
    # Objectif cité par une version figée : ni modifiable ni supprimable (référentiel figé).
    assert "nl:in_use" in a.db.fails(
        f"UPDATE learning_objectives SET text_i18n = '{{\"fr\":\"Autre\"}}' WHERE id = '{obj}'"
    )
    assert "nl:in_use" in a.db.fails(f"DELETE FROM learning_objectives WHERE id = '{obj}'")
    # Aucun contournement par SQL direct depuis l'API : aucune écriture directe, aucun TRUNCATE.
    assert "permission denied" in api.fails(
        f"INSERT INTO question_objectives (question_id, objective_id, linked_by) VALUES ('{qid}', '{obj}', '{au}')"
    )
    assert "permission denied" in api.fails(f"DELETE FROM question_objectives WHERE question_id = '{qid}'")
    assert "permission denied" in api.fails("TRUNCATE question_objectives")
    assert "ajout seul" in a.db.fails("TRUNCATE question_objectives")  # même pour le propriétaire


def test_s36_essential_objectives_coverage_on_frozen_referential(a, people):  # S-36, EX-18
    au, rv = people["author"], people["reviewer"]
    mod, _ = a.module()
    obj, uncovered = a.objective(mod), a.objective(mod, "Non couvert")
    qs = []
    for _ in range(2):
        qid = a.question(au)
        a.link(au, qid, obj)
        qs.append(a.approve_q(qid, au, rv))
    quiz = a.quiz(mod)
    bad = a.quiz_version(quiz, au, qs, essential=[obj, uncovered])
    a.set_qv(bad, "medical_review", au)
    assert "nl:quiz_invalid" in a.db.fails(tx(rv, f"UPDATE quiz_versions SET status = 'approved' WHERE id = '{bad}'"))
    other_mod, _ = a.module()
    a.set_qv(bad, "draft", rv, comment="Objectif hors périmètre")
    a.db.sql(
        f"UPDATE quiz_versions SET essential_objective_ids = ARRAY['{a.objective(other_mod)}']::uuid[] WHERE id = '{bad}'"
    )
    assert "nl:incompatible_objective" in a.db.fails(
        tx(au, f"UPDATE quiz_versions SET status = 'medical_review' WHERE id = '{bad}'")
    )
    a.db.sql(f"UPDATE quiz_versions SET essential_objective_ids = ARRAY['{obj}']::uuid[] WHERE id = '{bad}'")
    a.approve_qv(bad, au, rv)
    assert a.db.sql(f"SELECT valid FROM nl_quiz_version_validity('{bad}')") == "t"
    assert "nl:in_use" in a.db.fails(f"UPDATE learning_objectives SET bloom_level = 'apply' WHERE id = '{obj}'")


# =========================================================================== protection des corrigés (ADR-0014)
def test_s01_s02_api_cannot_read_answer_keys(db, api):  # S-01, S-02, T-07, T-53, EX-21
    for sql in (
        "SELECT is_correct FROM answers",
        "SELECT match_key FROM answers",
        "SELECT correct_order FROM answers",
        "SELECT feedback_i18n FROM answers",
        "SELECT explanation_i18n FROM questions",
        "SELECT * FROM answers",
        "SELECT * FROM questions",
    ):
        assert "permission denied" in api.fails(sql), sql
    api.sql("SELECT id, question_id, position, text_i18n FROM answers LIMIT 1")
    api.sql("SELECT id, stem_i18n, status, lineage_id FROM questions LIMIT 1")
    for col in ("is_correct", "match_key", "correct_order", "feedback_i18n"):
        assert db.sql(f"SELECT has_column_privilege('nl_api', 'answers', '{col}', 'SELECT')") == "f", col
    assert db.sql("SELECT has_column_privilege('nl_api', 'questions', 'explanation_i18n', 'SELECT')") == "f"
    assert (
        db.sql(
            "SELECT has_table_privilege('nl_api', 'answers', 'SELECT') OR has_table_privilege('nl_api', 'questions', 'SELECT')"
        )
        == "f"
    )
    assert (
        db.sql(
            "SELECT count(*) FROM information_schema.role_column_grants WHERE grantee = 'PUBLIC' "
            "AND table_name IN ('answers', 'questions')"
        )
        == "0"
    )


def test_s03_indirect_reads_refused(a, people, api):  # S-03, EX-22
    qid = a.approved_question(people["author"], people["reviewer"])
    for sql in (
        "SELECT count(*) FROM answers WHERE is_correct",
        f"SELECT EXISTS (SELECT 1 FROM answers WHERE is_correct AND question_id = '{qid}')",
        "SELECT row_to_json(x) FROM answers x LIMIT 1",
        "COPY answers TO STDOUT",
        f"UPDATE answers SET position = position WHERE question_id = '{qid}' RETURNING is_correct",
        "SELECT id FROM answers ORDER BY is_correct LIMIT 1",
    ):
        assert "permission denied" in api.fails(sql), sql


def test_s04_s05_views_functions_temp_create(db, api):  # S-04, S-05, T-55, EX-22, EX-30
    assert "permission denied" in api.fails("CREATE VIEW v_keys AS SELECT 1")
    assert "permission denied" in api.fails("CREATE TEMP TABLE t (x int)")
    assert "permission denied" in api.fails("CREATE FUNCTION pg_temp.f() RETURNS int LANGUAGE sql AS 'SELECT 1'")
    assert "permission denied" in api.fails(
        "CREATE FUNCTION public.nl_actor() RETURNS uuid LANGUAGE sql AS 'SELECT NULL::uuid'"
    )
    deps = db.sql(
        "SELECT count(*) FROM pg_depend d JOIN pg_rewrite r ON r.oid = d.objid JOIN pg_class v ON v.oid = r.ev_class "
        "JOIN pg_attribute att ON att.attrelid = d.refobjid AND att.attnum = d.refobjsubid "
        "WHERE d.refobjid IN ('answers'::regclass, 'questions'::regclass) "
        "AND att.attname IN ('is_correct', 'match_key', 'correct_order', 'feedback_i18n', 'explanation_i18n')"
    )
    assert deps == "0"


def test_s21_form_snapshot_never_contains_answer_keys(a, people, published):  # S-21, EX-23
    c = published
    for snap in (
        {"questions": [{"id": "x", "options": [{"id": "o", "is_correct": True}]}]},
        {"q": {"deep": {"deeper": [{"explanation_i18n": {"fr": "x"}}]}}},
        {"pairs": [{"match_key": "k1"}]},
        {"feedback": "x"},
    ):
        assert "ck_exam_attempts_snapshot" in a.db.fails(
            a.attempt_sql(people["student"], c, c["enrollment"], snapshot=snap)
        )
    a.attempt(people["student"], c, c["enrollment"], snapshot={"questions": [{"id": "x", "text": "is_correct"}]})


def test_s06_editorial_key_access_and_bulk_read_absent(db):  # S-06 (partiel), EX-24
    # 2.3.1 ne crée AUCUNE fonction de lecture du corrigé (F8 : 2.3.3) : aucune voie de lecture en masse, et le
    # rôle nl_assessment_owner ne détient aucun privilège (privilèges futurs documentés).
    assert (
        db.sql(
            "SELECT count(*) FROM pg_proc WHERE proname IN ('nl_editorial_question_key', 'nl_attempt_grade', "
            "'nl_attempt_result')"
        )
        == "0"
    )
    assert (
        db.sql("SELECT count(*) FROM information_schema.role_table_grants WHERE grantee = 'nl_assessment_owner'") == "0"
    )
    assert (
        db.sql("SELECT count(*) FROM information_schema.role_column_grants WHERE grantee = 'nl_assessment_owner'")
        == "0"
    )


def test_s19_s25_no_grading_oracle_and_regression_guard(db, scratch):  # S-19, S-25, T-52, T-54, EX-25, EX-21
    rows = db.sql(
        "SELECT string_agg(p.oid::regprocedure::text, ',') FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace "
        "WHERE n.nspname = 'public' AND has_function_privilege('nl_api', p.oid, 'EXECUTE') "
        "AND (p.proname LIKE '%grade%' OR p.proname LIKE '%score%' OR p.proname LIKE '%correct%')"
    )
    assert rows == ""
    # Garde-fou A14 : une future migration qui réexécute GRANT SELECT ON ALL TABLES ferait échouer S-02 et verify_head.
    d = scratch("a14", upto="0013_assessment_versioning")
    d.sql("GRANT SELECT ON ALL TABLES IN SCHEMA public TO nl_api")
    assert d.sql("SELECT has_column_privilege('nl_api', 'answers', 'is_correct', 'SELECT')") == "t"
    assert "Migration 0013 non appliquée" in _verify_fails(d)


def _verify_fails(d: Db) -> str:
    try:
        d.file(SCHEMA.parent / "checks" / "verify_head.sql")
    except SqlError as exc:
        return str(exc)
    raise AssertionError("verify_head aurait dû échouer")


# =========================================================================== rôle nl_assessment_owner (Q-S3)
def test_s40_s41_s42_assessment_owner_role(db):  # S-40, S-41, S-42, EX-27, EX-28, EX-29
    attrs = db.sql(
        "SELECT rolcanlogin::text || rolsuper || rolcreatedb || rolcreaterole || rolreplication || rolbypassrls "
        "|| rolinherit FROM pg_roles WHERE rolname = 'nl_assessment_owner'"
    )
    assert attrs == "falsefalsefalsefalsefalsefalsefalse"
    assert db.sql("SELECT rolpassword IS NULL FROM pg_authid WHERE rolname = 'nl_assessment_owner'") == "t"
    assert (
        db.sql(
            "SELECT count(*) FROM pg_auth_members WHERE roleid = 'nl_assessment_owner'::regrole "
            "OR member = 'nl_assessment_owner'::regrole"
        )
        == "0"
    )
    for priv in ("CONNECT", "TEMP", "CREATE"):
        assert db.sql(f"SELECT has_database_privilege('nl_assessment_owner', current_database(), '{priv}')") == "f", (
            priv
        )
    assert (
        db.sql(
            "SELECT has_schema_privilege('nl_assessment_owner', 'public', 'USAGE') "
            "OR has_schema_privilege('nl_assessment_owner', 'public', 'CREATE')"
        )
        == "f"
    )
    assert (
        db.sql(
            "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' "
            "AND has_table_privilege('nl_assessment_owner', c.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE')"
        )
        == "0"
    )
    assert db.sql("SELECT count(*) FROM pg_proc WHERE proowner = 'nl_assessment_owner'::regrole") == "0"
    assert db.sql("SELECT count(*) FROM pg_class WHERE relowner = 'nl_assessment_owner'::regrole") == "0"
    assert (
        db.sql(
            "SELECT count(*) FROM pg_shdepend WHERE refobjid = 'nl_assessment_owner'::regrole "
            "AND dbid = (SELECT oid FROM pg_database WHERE datname = current_database())"
        )
        == "0"
    )
    # Les tables restent à nl_owner (D14).
    assert (
        db.sql(
            "SELECT string_agg(DISTINCT pg_get_userbyid(relowner), ',') FROM pg_class WHERE relname IN "
            "('quiz_versions','module_version_quizzes','question_safety_retractions','attempt_status_events',"
            "'question_objectives','questions','answers')"
        )
        == "nl_owner"
    )


def test_s20_s43_no_privilege_escalation_from_api(db, api):  # S-20, S-43, EX-30
    for sql in (
        "SET ROLE nl_assessment_owner",
        "SET ROLE nl_owner",
        "SET SESSION AUTHORIZATION nl_assessment_owner",
        "ALTER ROLE nl_api SUPERUSER",
        "ALTER ROLE nl_assessment_owner LOGIN",
        "GRANT nl_assessment_owner TO nl_api",
        "ALTER FUNCTION nl_question_retract(uuid, text) OWNER TO nl_api",
        "CREATE OR REPLACE FUNCTION nl_question_retract(uuid, text) RETURNS uuid LANGUAGE sql AS 'SELECT NULL::uuid'",
        "ALTER TABLE answers ENABLE ROW LEVEL SECURITY",
        "ALTER TABLE question_safety_retractions DISABLE TRIGGER ALL",
    ):
        err = api.fails(sql)
        assert "permission denied" in err or "must be" in err or "owner" in err, (sql, err)
    # GRANT par un non-propriétaire : PostgreSQL l'ignore (avertissement) ; vérifier l'absence d'effet.
    api.sql("GRANT EXECUTE ON FUNCTION nl_question_retract(uuid, text) TO PUBLIC")
    assert db.sql("SELECT has_function_privilege('public', 'nl_question_retract(uuid,text)', 'EXECUTE')") == "f"
    assert db.sql("SELECT count(*) FROM pg_auth_members WHERE member = 'nl_api'::regrole") == "0"


# =========================================================================== écritures directes interdites
def test_s09_direct_writes_refused_to_api(a, people, published, api):  # S-09, T-09, EX-31
    c = published
    att = a.attempt(people["student"], c, c["enrollment"])
    for sql in (
        f"UPDATE exam_attempts SET score_points = 99, passed = true WHERE id = '{att}'",
        f"UPDATE exam_attempts SET status = 'graded' WHERE id = '{att}'",
        a.attempt_sql(people["student"], c, c["enrollment"]),
        f"INSERT INTO attempt_responses (attempt_id, question_id, response) VALUES ('{att}', '{c['questions'][0]}', '{{}}')",
        f"UPDATE attempt_responses SET points_awarded = 9 WHERE attempt_id = '{att}'",
        f"INSERT INTO attempt_status_events (attempt_id, kind, to_status) VALUES ('{att}', 'transition', 'graded')",
        f"INSERT INTO question_safety_retractions (question_id, reason, retracted_by) VALUES "
        f"('{c['questions'][0]}', 'motif fictif', '{people['reviewer']}')",
        f"UPDATE answers SET is_correct = true WHERE question_id = '{c['questions'][0]}'",
        f"INSERT INTO quiz_versions (quiz_id, version_no, author_id) VALUES ('{c['quiz']}', 9, '{people['author']}')",
        f"DELETE FROM exam_attempts WHERE id = '{att}'",
    ):
        assert "permission denied" in api.fails(sql), sql


# =========================================================================== tentatives (ADR-0013, Q-A2)
def test_s07_one_in_progress_attempt_even_concurrently(a, people, published):  # S-07, EX-14
    c, st = published, people["student"]
    c1, c2 = conn(a.db), conn(a.db)
    try:
        c1.execute(a.attempt_sql(st, c, c["enrollment"]))
        errors: list[str] = []

        def second():
            try:
                c2.execute(a.attempt_sql(st, c, c["enrollment"]))
                c2.commit()
            except psycopg.Error as exc:
                errors.append(str(exc))
                c2.rollback()

        t = threading.Thread(target=second)
        t.start()
        time.sleep(0.5)
        assert t.is_alive()  # bloquée par le verrou de l'inscription
        c1.commit()
        t.join(10)
        assert errors and "ux_exam_attempts_one_in_progress" in errors[0]
    finally:
        c1.close()
        c2.close()
    assert (
        a.db.sql(
            f"SELECT count(*) FROM exam_attempts WHERE enrollment_id = '{c['enrollment']}' AND status = 'in_progress'"
        )
        == "1"
    )
    # Même client_request_id : refusé (idempotence par la contrainte).
    crid = a.db.sql(f"SELECT client_request_id FROM exam_attempts WHERE enrollment_id = '{c['enrollment']}'")
    assert "uq_exam_attempts_client_request" in a.db.fails(a.attempt_sql(st, c, c["enrollment"], crid=crid))


def test_s08_double_submission_concurrent_and_replay(a, people, published):  # S-08, T-11, EX-33
    c, st = published, people["student"]
    att = a.attempt(st, c, c["enrollment"])
    c1, c2 = conn(a.db), conn(a.db)
    try:
        c1.execute(
            f"UPDATE exam_attempts SET status = 'submitted', submit_request_id = '{new_id()}' WHERE id = '{att}'"
        )
        errors: list[str] = []

        def second():
            try:
                c2.execute(
                    f"UPDATE exam_attempts SET status = 'submitted', submit_request_id = '{new_id()}' WHERE id = '{att}'"
                )
                c2.commit()
            except psycopg.Error as exc:
                errors.append(str(exc))
                c2.rollback()

        t = threading.Thread(target=second)
        t.start()
        time.sleep(0.5)
        c1.commit()
        t.join(10)
        assert errors and "nl:immutable" in errors[0]
    finally:
        c1.close()
        c2.close()
    assert (
        a.db.sql(f"SELECT count(*) FROM attempt_status_events WHERE attempt_id = '{att}' AND to_status = 'submitted'")
        == "1"
    )


def test_s38_attempt_transitions_closed_attempts_and_journal(a, people, published):  # S-38, T-10, EX-13, EX-15
    c, st = published, people["student"]
    att = a.attempt(st, c, c["enrollment"])
    row = a.db.sql(
        f"SELECT status || ':' || attempt_no || ':' || grading_rule || ':' || quota_imputable FROM exam_attempts WHERE id = '{att}'"
    )
    assert row == "in_progress:1:exact_v1:true"
    for bad in ("graded", "in_progress"):
        assert "nl:" in a.db.fails(f"UPDATE exam_attempts SET status = '{bad}' WHERE id = '{att}'")
    assert "nl:not_expired" in a.db.fails(f"UPDATE exam_attempts SET status = 'expired' WHERE id = '{att}'")
    assert "nl:invalid" in a.db.fails(f"UPDATE exam_attempts SET status = 'submitted' WHERE id = '{att}'")
    assert "nl:immutable" in a.db.fails(
        f"UPDATE exam_attempts SET started_at = started_at - interval '1 day' WHERE id = '{att}'"
    )
    assert "nl:immutable" in a.db.fails(f"UPDATE exam_attempts SET form_snapshot = '{{}}' WHERE id = '{att}'")
    a.db.sql(f"UPDATE exam_attempts SET status = 'submitted', submit_request_id = '{new_id()}' WHERE id = '{att}'")
    # Notation incohérente avec le contrat numérique : refusée ; cohérente : acceptée ; puis immuable.
    assert "nl:forged_result" in a.db.fails(
        f"UPDATE exam_attempts SET status = 'graded', score_units = 168000, max_units = 252000, passed = true, "
        f"score_pct = 66.66 WHERE id = '{att}'"
    )
    assert "nl:no_valid_question" in a.db.fails(
        f"UPDATE exam_attempts SET status = 'graded', score_units = 0, max_units = 0, passed = false, score_pct = 0 WHERE id = '{att}'"
    )
    a.db.sql(
        f"UPDATE exam_attempts SET status = 'graded', score_units = 201600, max_units = 252000, passed = true, "
        f"score_pct = 80.00 WHERE id = '{att}'"
    )
    assert "nl:attempt_closed" in a.db.fails(
        f"UPDATE exam_attempts SET status = 'voided', voided_reason = 'technical_incident' WHERE id = '{att}'"
    )
    assert "nl:history" in a.db.fails(f"DELETE FROM exam_attempts WHERE id = '{att}'")
    assert (
        a.db.sql(
            f"SELECT string_agg(coalesce(from_status, '-') || '>' || to_status, ',' ORDER BY created_at) "
            f"FROM attempt_status_events WHERE attempt_id = '{att}'"
        )
        == "->in_progress,in_progress>submitted,submitted>graded"
    )
    ev = a.db.sql(f"SELECT id FROM attempt_status_events WHERE attempt_id = '{att}' LIMIT 1")
    assert "ajout seul" in a.db.fails(f"UPDATE attempt_status_events SET reason_code = 'xyz' WHERE id = '{ev}'")
    assert "ajout seul" in a.db.fails(f"DELETE FROM attempt_status_events WHERE id = '{ev}'")
    assert "ajout seul" in a.db.fails("TRUNCATE attempt_status_events")
    # Réussite ⇒ plus de nouvelle tentative.
    assert "nl:already_passed" in a.db.fails(a.attempt_sql(st, c, c["enrollment"]))


def test_s17_s18_t45_quota_access_and_enrollment_integrity(
    a, people, published
):  # S-17, S-18, S-37, T-45–T-49, EX-12, EX-34
    c, st = published, people["student"]
    other = a.user("student")
    assert "nl:not_enrolled" in a.db.fails(a.attempt_sql(other, c, c["enrollment"]))  # inscription d'un autre
    for i in range(3):  # quota 3, consommé au démarrage
        att = a.attempt(st, c, c["enrollment"])
        reason, imputable = ("learner_abandoned", "true") if i < 2 else ("technical_incident", "false")
        if imputable == "false":
            assert "nl:quota" in a.db.fails(
                f"UPDATE exam_attempts SET status = 'voided', voided_reason = 'learner_abandoned', "
                f"quota_imputable = false WHERE id = '{att}'"
            )
        a.db.sql(
            f"UPDATE exam_attempts SET status = 'voided', voided_reason = '{reason}', quota_imputable = {imputable} "
            f"WHERE id = '{att}'"
        )
    att = a.attempt(st, c, c["enrollment"])  # 3e imputable (incident non imputé)
    a.db.sql(f"UPDATE exam_attempts SET status = 'voided', voided_reason = 'learner_abandoned' WHERE id = '{att}'")
    assert "nl:max_attempts_reached" in a.db.fails(a.attempt_sql(st, c, c["enrollment"]))
    assert (
        a.db.sql(
            f"SELECT string_agg(attempt_no::text, ',' ORDER BY attempt_no) FROM exam_attempts "
            f"WHERE enrollment_id = '{c['enrollment']}'"
        )
        == "1,2,3,4"
    )
    # Inscription suspendue : création refusée.
    st2 = a.user("student")
    e2 = a.enroll(st2, c["program"], c["release"])
    a.db.sql(f"UPDATE enrollments SET status = 'suspended' WHERE id = '{e2}'")
    assert "nl:not_enrolled" in a.db.fails(a.attempt_sql(st2, c, e2))


def test_responses_shape_freeze_and_grading_bounds(a, people, published):  # M16, T-04, T-10, EX-13
    c, st = published, people["student"]
    att = a.attempt(st, c, c["enrollment"])
    q0 = c["questions"][0]
    opts = a.db.sql(
        f"SELECT string_agg(id::text, ',' ORDER BY position) FROM answers WHERE question_id = '{q0}'"
    ).split(",")
    other_q = a.approved_question(people["author"], people["reviewer"])

    def ins(qid, resp):
        return f"INSERT INTO attempt_responses (attempt_id, question_id, response) VALUES ('{att}', '{qid}', {j(resp)})"

    assert "nl:question_not_in_attempt" in a.db.fails(ins(other_q, {"option": opts[0]}))
    for bad in ({"option": new_id()}, {"options": [opts[0]]}, {"option": opts[0], "x": 1}, {}, {"option": 3}):
        assert "nl:invalid_response" in a.db.fails(ins(q0, bad)), bad
    assert "nl:forged_result" in a.db.fails(
        f"INSERT INTO attempt_responses (attempt_id, question_id, response, is_correct) VALUES ('{att}', '{q0}', "
        f"{j({'option': opts[0]})}, true)"
    )
    a.db.sql(ins(q0, {"option": opts[0]}))
    a.db.sql(f"UPDATE attempt_responses SET response = {j({'option': opts[1]})} WHERE attempt_id = '{att}'")
    assert "nl:attempt_closed" in a.db.fails(
        f"UPDATE attempt_responses SET points_awarded = 1, is_correct = true WHERE attempt_id = '{att}'"
    )  # aucune notation en cours de tentative
    a.db.sql(f"UPDATE exam_attempts SET status = 'submitted', submit_request_id = '{new_id()}' WHERE id = '{att}'")
    assert "nl:attempt_closed" in a.db.fails(
        f"UPDATE attempt_responses SET response = {j({'option': opts[0]})} WHERE attempt_id = '{att}'"
    )
    assert "nl:forged_result" in a.db.fails(
        f"UPDATE attempt_responses SET is_correct = true, points_awarded = 5 WHERE attempt_id = '{att}'"
    )  # au-delà du barème (1)
    a.db.sql(f"UPDATE attempt_responses SET is_correct = false, points_awarded = 0 WHERE attempt_id = '{att}'")
    assert "nl:history" in a.db.fails(f"DELETE FROM attempt_responses WHERE attempt_id = '{att}'")
    assert "ajout seul" in a.db.fails("TRUNCATE attempt_responses")


def test_matching_and_multiple_choice_response_shapes(a, people):  # M16 (association ≤ 8, doublons)
    au = people["author"]
    m = a.question(au, qtype="matching")
    ids = a.db.sql(f"SELECT string_agg(id::text, ',' ORDER BY position) FROM answers WHERE question_id = '{m}'").split(
        ","
    )
    ok = {"pairs": [[ids[0], ids[1]], [ids[2], ids[3]]]}
    assert a.db.sql(f"SELECT nl_response_shape_ok('{m}', {j(ok)})") == "t"
    for bad in (
        {"pairs": [[ids[0], ids[1]], [ids[0], ids[3]]]},  # option réutilisée
        {"pairs": [[ids[0], ids[0]]]},
        {"pairs": [[ids[0]]]},
        {"pairs": [[ids[0], new_id()]]},
        {"pairs": [[ids[0], ids[1]]] * 9},
    ):
        assert a.db.sql(f"SELECT nl_response_shape_ok('{m}', {j(bad)})") == "f", bad
    mc = a.question(au, qtype="multiple_choice")
    mids = a.db.sql(
        f"SELECT string_agg(id::text, ',' ORDER BY position) FROM answers WHERE question_id = '{mc}'"
    ).split(",")
    assert a.db.sql(f"SELECT nl_response_shape_ok('{mc}', {j({'options': mids[:2]})})") == "t"
    assert a.db.sql(f"SELECT nl_response_shape_ok('{mc}', {j({'options': [mids[0], mids[0]]})})") == "f"


# =========================================================================== retraits de sécurité (Q-V1, Q-V2)
def test_s14_s39_safety_retraction_and_pedagogical_block(a, people, published):  # S-14, S-22, S-39, EX-16, EX-20
    c, st, rv = published, people["student"], people["reviewer"]
    att = a.attempt(st, c, c["enrollment"])
    a.db.sql(f"UPDATE exam_attempts SET status = 'submitted', submit_request_id = '{new_id()}' WHERE id = '{att}'")
    a.db.sql(
        f"UPDATE exam_attempts SET status = 'graded', score_units = 252000, max_units = 252000, passed = true, "
        f"score_pct = 100 WHERE id = '{att}'"
    )  # résultat noté AVANT le retrait
    graded_before = a.db.sql(
        f"SELECT status || ':' || passed || ':' || score_units || ':' || graded_at FROM exam_attempts "
        f"WHERE id = '{att}'"
    )
    q0 = c["questions"][0]
    sha = a.db.sql(f"SELECT content_sha256 FROM questions WHERE id = '{q0}'")
    assert "nl:reason_required" in a.db.fails(tx(rv, f"SELECT nl_question_retract('{q0}', 'x')"))
    assert "nl:not_found" in a.db.fails(
        tx(people["outsider"], f"SELECT nl_question_retract('{q0}', 'Erreur de dosage fictive')")
    )
    rid = a.db.sql(tx(rv, f"SELECT nl_question_retract('{q0}', 'Erreur de dosage fictive')")).splitlines()[-1]
    assert "nl:already_retracted" in a.db.fails(tx(rv, f"SELECT nl_question_retract('{q0}', 'Encore une fois')"))
    # Ajout seul, version intacte, résultats intacts, aucune suppression de réponse.
    assert "ajout seul" in a.db.fails(
        f"UPDATE question_safety_retractions SET reason = 'autre motif' WHERE id = '{rid}'"
    )
    assert "ajout seul" in a.db.fails(f"DELETE FROM question_safety_retractions WHERE id = '{rid}'")
    assert (
        a.db.sql(f"SELECT status || ':' || (content_sha256 = '{sha}') FROM questions WHERE id = '{q0}'")
        == "published:true"
    )
    assert (
        a.db.sql(
            f"SELECT status || ':' || passed || ':' || score_units || ':' || graded_at FROM exam_attempts "
            f"WHERE id = '{att}'"
        )
        == graded_before
    )  # résultat historique intact
    assert (
        a.db.sql(
            f"SELECT retracted_by = '{rv}' AND length(reason) > 4 FROM question_safety_retractions WHERE id = '{rid}'"
        )
        == "t"
    )
    assert (
        a.db.sql(
            f"SELECT count(*) FROM audit_logs WHERE action = 'question.safety_retracted' AND entity_id = '{q0}' "
            "AND NOT (metadata ? 'reason')"
        )
        == "1"
    )
    # Validité restante : 2 questions valides ≥ min 3 ? non ⇒ quiz bloqué (Q-V2).
    v = a.db.sql(
        f"SELECT valid_questions || ':' || min_valid || ':' || valid FROM nl_quiz_version_validity('{c['qv']}')"
    )
    assert v == "2:3:false"
    st2 = a.user("student")
    e2 = a.enroll(st2, c["program"], c["release"])
    assert "nl:quiz_blocked" in a.db.fails(a.attempt_sql(st2, c, e2))
    # Aucune réussite, aucune complétion de module, inscription inchangée (aucun transfert ni réouverture).
    assert (
        a.db.sql(f"SELECT count(*) FROM exam_attempts WHERE enrollment_id = '{e2}'") == "0"
    )  # aucune réussite attribuée
    assert (
        a.db.sql(f"SELECT release_id = '{c['release']}' AND status = 'active' FROM enrollments WHERE id = '{e2}'")
        == "t"
    )
    assert (
        a.db.sql(f"SELECT count(*) FROM student_progress WHERE enrollment_id = '{e2}' AND status = 'completed'") == "0"
    )
    # Non retirable : version en brouillon.
    draft = a.question(people["author"])
    assert "nl:not_retractable" in a.db.fails(tx(rv, f"SELECT nl_question_retract('{draft}', 'Motif fictif')"))


def test_s41_quiz_with_retraction_stays_valid_when_above_minimum(a, people):  # S-14 (neutralisation), EX-16
    au, rv = people["author"], people["reviewer"]
    c = a.course(au, rv, n_questions=6)
    a.publish(c, au, rv)
    a.db.sql(tx(rv, f"SELECT nl_question_retract('{c['questions'][0]}', 'Motif fictif de sécurité')"))
    assert (
        a.db.sql(
            f"SELECT valid_questions || ':' || min_valid || ':' || valid FROM nl_quiz_version_validity('{c['qv']}')"
        )
        == "5:5:true"
    )
    st = a.user("student")
    e = a.enroll(st, c["program"], c["release"])
    a.attempt(st, c, e)


# =========================================================================== notation exacte (ADR-0013)
def test_s23_t67_t72_numeric_contract_exact(db):  # S-23, T-67–T-72, EX-32
    import random

    rnd = random.Random(2312)  # noqa: S311 — génération de cas de propriétés, aucun usage cryptographique
    rows = []
    for _ in range(3000):
        n = rnd.randint(1, 8)
        k = rnd.randint(0, n)
        p = rnd.randint(1, 999999)
        s = rnd.randint(1, 10000)
        rows.append((p, n, k, s))
    values = ",".join(f"({p},{n},{k},{s})" for p, n, k, s in rows)
    bad = db.sql(
        "SELECT count(*) FROM (VALUES " + values + ") t(p, n, k, s), "
        "LATERAL (SELECT nl_assessment_question_units(p, n, k) AS su, nl_assessment_question_units(p, n, n) AS mu) u "
        "WHERE nl_assessment_passed(su, mu, s) IS DISTINCT FROM ((k::numeric / n) * 100 >= s::numeric / 100) "
        "OR (nl_assessment_passed(su, mu, s) AND nl_assessment_display_bp(su, mu) < s) "
        "OR (NOT nl_assessment_passed(su, mu, s) AND nl_assessment_display_bp(su, mu) >= s)"
    )
    assert bad == "0"
    checks = {
        "nl_assessment_passed(8000, 10000, 8000)": "t",  # égalité exacte : réussite
        "nl_assessment_passed(7999, 10000, 8000)": "f",  # une unité de moins : échec
        "nl_assessment_passed(8001, 10000, 8000)": "t",
        "nl_assessment_passed(0, 0, 8000) IS NULL": "t",  # dénominateur nul : jamais de réussite
        "nl_assessment_passed(5, 4, 8000) IS NULL": "t",  # score > max : rejeté
        "nl_assessment_passed(-1, 4, 8000) IS NULL": "t",  # score négatif : rejeté
        "nl_assessment_passed(4, 4, 0) IS NULL": "t",  # seuil 0 % interdit
        "nl_assessment_passed(4, 4, 10000)": "t",  # 100 % : seulement le maximum
        "nl_assessment_passed(3, 4, 10000)": "f",
        "nl_assessment_display_bp(79996, 100000)": "7999",  # 79,996 % ⇒ 79,99 % (troncature, échec)
        "nl_assessment_question_units(100, 3, 1)": "28000",  # 1/3 d'un point = 28 000 / 84 000
        "nl_assessment_question_units(999999, 8, 8)": "839999160",
        "nl_assessment_question_units(1, 9, 1) IS NULL": "t",
        "200::bigint * 839999160 * 10000 > 0": "t",  # produit maximal en bigint sans dépassement
    }
    for expr, expected in checks.items():
        assert db.sql(f"SELECT {expr}") == expected, expr
    assert "out of range" in db.fails("SELECT 999999 * 840 * 8 * 1000")  # integer : dépassement (d'où bigint)


# =========================================================================== RESTRICT (arbitrage 2)
def test_s13_s48_restrict_protects_history(a, people, published):  # S-13, S-48, T-35, T-62, EX-35
    c, st = published, people["student"]
    att = a.attempt(st, c, c["enrollment"])
    comp = a.db.sql(
        f"INSERT INTO competencies (code, specialty_id, title_i18n, domain) VALUES ('c-{new_id()[:8]}', "
        f"'{a.spec}', '{{\"fr\":\"C\"}}', 'knowledge') RETURNING id"
    ).splitlines()[0]
    a.db.sql(f"INSERT INTO objective_competencies (objective_id, competency_id) VALUES ('{c['objective']}', '{comp}')")
    q_author = a.user("instructor")  # n'a écrit qu'un brouillon de question (ni leçon, ni décision)
    a.question(q_author)
    assert "questions_author_id_fkey" in a.db.fails(f"DELETE FROM users WHERE id = '{q_author}'")
    for sql in (
        f"DELETE FROM users WHERE id = '{st}'",
        f"DELETE FROM modules WHERE id = '{c['module']}'",
        f"DELETE FROM lessons WHERE id = '{c['lesson']}'",
        f"DELETE FROM learning_objectives WHERE id = '{c['objective']}'",
        f"DELETE FROM competencies WHERE id = '{comp}'",
        f"DELETE FROM quizzes WHERE id = '{c['quiz']}'",
        f"DELETE FROM questions WHERE id = '{c['questions'][0]}'",
    ):
        err = a.db.fails(sql)
        assert "foreign key" in err.lower() or "nl:" in err or "supprim" in err, sql
    assert a.db.sql(f"SELECT count(*) FROM exam_attempts WHERE id = '{att}'") == "1"
    assert (
        a.db.sql(
            "SELECT count(*) FROM pg_constraint WHERE contype = 'f' AND confdeltype IN ('c', 'n') AND conrelid::regclass::text "
            "IN ('questions','answers','question_references','quizzes','quiz_questions','exam_attempts','attempt_responses',"
            "'learning_objectives','objective_competencies','competency_assessments')"
        )
        == "0"
    )
    # Non modifiées (hors périmètre de l'arbitrage) : competency_scopes.
    assert (
        a.db.sql(
            "SELECT count(*) FROM pg_constraint WHERE conrelid = 'competency_scopes'::regclass AND contype = 'f' "
            "AND confdeltype = 'c'"
        )
        == "2"
    )


# =========================================================================== courses de gel
def test_race_link_versus_approval(a, people):  # M24 (course rattachement / gel), EX-17, EX-33
    au, rv = people["author"], people["reviewer"]
    mod, _ = a.module()
    obj = a.objective(mod)
    qid = a.question(au)
    a.set_q(qid, "medical_review", au)
    a.set_q(qid, "draft", rv, comment="Ajouter un objectif")
    c1, c2 = conn(a.db), conn(a.db)
    try:
        c1.execute(f"SELECT set_config('nl.actor_id', '{au}', true)")
        c1.execute(f"SELECT nl_question_objective_set('{qid}', '{obj}', true)")  # verrou de la version
        errors: list[str] = []

        def submit():
            try:
                c2.execute(f"SELECT set_config('nl.actor_id', '{au}', true)")
                c2.execute(f"UPDATE questions SET status = 'medical_review' WHERE id = '{qid}'")
                c2.commit()
            except psycopg.Error as exc:
                errors.append(str(exc))
                c2.rollback()

        t = threading.Thread(target=submit)
        t.start()
        time.sleep(0.5)
        assert t.is_alive()  # la soumission attend la fin du rattachement
        c1.commit()
        t.join(10)
        assert not errors
    finally:
        c1.close()
        c2.close()
    a.set_q(qid, "approved", rv, ", next_review_due = current_date + 365")
    assert a.db.sql(f"SELECT content_sha256 = nl_question_sha256(id) FROM questions WHERE id = '{qid}'") == "t"
    assert a.db.sql(f"SELECT count(*) FROM question_objectives WHERE question_id = '{qid}'") == "1"
    # Ordre inverse : la soumission tient le verrou, le rattachement concurrent est refusé (version figée).
    q2 = a.question(au)
    c1, c2 = conn(a.db), conn(a.db)
    try:
        c1.execute(f"SELECT set_config('nl.actor_id', '{au}', true)")
        c1.execute(f"UPDATE questions SET status = 'medical_review' WHERE id = '{q2}'")
        errors = []

        def link():
            try:
                c2.execute(f"SELECT set_config('nl.actor_id', '{au}', true)")
                c2.execute(f"SELECT nl_question_objective_set('{q2}', '{obj}', true)")
                c2.commit()
            except psycopg.Error as exc:
                errors.append(str(exc))
                c2.rollback()

        t = threading.Thread(target=link)
        t.start()
        time.sleep(0.5)
        c1.commit()
        t.join(10)
        assert errors and "nl:not_draft" in errors[0]
    finally:
        c1.close()
        c2.close()


def test_race_option_edit_versus_submission(a, people):  # M24 (course approbation / modification), EX-08
    au = people["author"]
    qid = a.question(au)
    opt = a.db.sql(f"SELECT id FROM answers WHERE question_id = '{qid}' ORDER BY position DESC LIMIT 1")
    c1, c2 = conn(a.db), conn(a.db)
    try:
        c1.execute(f"SELECT set_config('nl.actor_id', '{au}', true)")
        c1.execute(f"UPDATE questions SET status = 'medical_review' WHERE id = '{qid}'")
        errors: list[str] = []

        def edit():
            try:
                c2.execute(f"UPDATE answers SET text_i18n = '{{\"fr\":\"Tardive\"}}' WHERE id = '{opt}'")
                c2.commit()
            except psycopg.Error as exc:
                errors.append(str(exc))
                c2.rollback()

        t = threading.Thread(target=edit)
        t.start()
        time.sleep(0.5)
        assert t.is_alive()
        c1.commit()
        t.join(10)
        assert errors and "nl:not_draft" in errors[0]
    finally:
        c1.close()
        c2.close()


# =========================================================================== retour arrière
def test_s24_s46_up_down_up_exact_and_downgrade_refused_with_data(scratch):  # S-24, S-46, EX-36
    d = scratch("cycle")
    before = _signature(d)
    grants_before = d.sql(
        "SELECT md5(string_agg(grantee || table_name || privilege_type, ',' ORDER BY grantee, table_name, privilege_type)) "
        "FROM information_schema.role_table_grants WHERE table_schema = 'public'"
    )
    d.file(UP)
    after = _signature(d)
    d.file(DOWN)
    assert _signature(d) == before
    assert (
        d.sql(
            "SELECT md5(string_agg(grantee || table_name || privilege_type, ',' ORDER BY grantee, table_name, privilege_type)) "
            "FROM information_schema.role_table_grants WHERE table_schema = 'public'"
        )
        == grants_before
    )
    assert d.sql("SELECT has_table_privilege('nl_api', 'answers', 'SELECT')") == "t"  # état 0009 restauré
    assert (
        d.sql("SELECT count(*) FROM pg_roles WHERE rolname = 'nl_assessment_owner'") == "1"
    )  # rôle de cluster conservé
    d.file(UP)
    assert _signature(d) == after
    w = World(d)
    mid, _ = w.module()
    d.sql(f"INSERT INTO quizzes (module_id, kind, title_i18n) VALUES ('{mid}', 'practice', '{{\"fr\":\"Q\"}}')")
    err = _down_fails(d)
    assert "Retour arrière 0013 refusé" in err and "quizzes=1" in err
    assert d.sql("SELECT to_regclass('public.quiz_versions') IS NOT NULL") == "t"


def _down_fails(d: Db) -> str:
    try:
        d._run(["-1", "-f", str(DOWN)])
    except SqlError as exc:
        return str(exc)
    raise AssertionError("le retour arrière aurait dû être refusé")


def test_api_connection_publishes_a_release_with_quizzes(a, people, api):  # EX-07, EX-26 (droits réels de nl_api)
    """L'API (nl_api) publie les éditions : la cascade vers les versions de quiz et de question passe par la fonction
    contrôlée nl_publish_cited_quiz_versions, sans droit d'écriture de nl_api sur ces tables."""
    au, rv = people["author"], people["reviewer"]
    c = a.course(au, rv)
    rid = a.ed.release_v2(c["program"], au, [(c["module"], c["mv"])])
    api.sql(tx(au, f"UPDATE program_releases SET status = 'medical_review' WHERE id = '{rid}'"))
    api.sql(tx(rv, f"UPDATE program_releases SET status = 'approved' WHERE id = '{rid}'"))
    api.sql(tx(rv, f"UPDATE program_releases SET status = 'published' WHERE id = '{rid}'"))
    assert a.db.sql(f"SELECT status FROM quiz_versions WHERE id = '{c['qv']}'") == "published"
    assert (
        a.db.sql(
            "SELECT string_agg(DISTINCT status || ':' || (published_by = '"
            + rv
            + "'), ',') FROM questions WHERE id IN ("
            + ",".join(q(x) for x in c["questions"])
            + ")"
        )
        == "published:true"
    )
    # La fonction est sans effet hors d'une version de module publiée, et nl_api ne peut toujours rien écrire.
    mod, (les,) = a.module()
    mv = a.ed.module_version(mod, au, [(les, {"fr": a.ed.approved_version(les, au, rv, "fr")})])
    assert api.sql(tx(rv, f"SELECT nl_publish_cited_quiz_versions('{mv}')")).splitlines()[-1] == "0"
    assert "permission denied" in api.fails(f"UPDATE quiz_versions SET status = 'archived' WHERE id = '{c['qv']}'")
