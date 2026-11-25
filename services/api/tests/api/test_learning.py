"""API pédagogique (2.2.4, sous-lot B) : inscriptions, parcours, progression, gestion par l'établissement.

Tests contre la vraie base migrée (rôle `nl_api`) : l'API n'écrit que par les fonctions contrôlées de 0012
et toute lecture d'un contenu passe par l'autorisation unique `nl_learning_access`. Contenus FICTIFS et
non médicaux, comptes `@example.test`.
"""

# ruff: noqa: F811 - fixtures pytest importées de test_editorial puis utilisées comme paramètres

from __future__ import annotations

import re
import uuid
from collections.abc import Iterator
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import pytest
from fastapi.testclient import TestClient
from sqlalchemy.engine import Engine
from test_editorial import (  # noqa: F401 - fixtures partagées
    DUE,
    SQL_LEAK,
    Acct,
    E,
    World,
    account,
    api,
    approve,
    make_org,
    new_lesson,
    new_module,
    new_program,
    ok,
    para,
    sql,
    submit,
    w,
)

from app.domains.editorial.errors import CODES

L = "/api/v1/learning"
ORG = "/api/v1/organizations"
SCHEMA_DIR = Path(__file__).resolve().parents[4] / "database" / "schema"


def code_of(r: Any) -> str | None:
    assert r.headers["content-type"].startswith("application/problem+json"), (r.status_code, r.text)
    body = r.json()
    assert not SQL_LEAK.search(body.get("detail", "")), body
    return body.get("code")


def blocks(n: int = 3) -> dict[str, Any]:
    return {
        "schema": "blocks/v1",
        "blocks": [{"id": f"b{i}", "type": "paragraph", "text": f"Paragraphe fictif {i}"} for i in range(n)],
    }


@dataclass
class Course:
    program: str
    release: str
    modules: list[dict[str, Any]] = field(default_factory=list)  # {id, lessons: [(lesson, fr, en)]}

    @property
    def lessons(self) -> list[tuple[str, str, str]]:
        return [x for m in self.modules for x in m["lessons"]]


PUBLISHED: list[tuple[str, Acct]] = []


@pytest.fixture(scope="module", autouse=True)
def archive_published(api: TestClient) -> Iterator[None]:
    yield
    while PUBLISHED:
        rid, reviewer = PUBLISHED.pop()
        api.post(f"{E}/releases/{rid}/archive", headers=reviewer.h, json={"reason": "Fin du test pédagogique"})


def version(api: TestClient, who: Acct, lesson: str, locale: str) -> str:
    r = api.post(
        f"{E}/lessons/{lesson}/versions",
        headers=who.h,
        json={"locale": locale, "title": f"Leçon fictive ({locale})", "body": blocks()},
    )
    return ok(r, 201)["id"]


def publish_course(
    api: TestClient,
    w: World,
    *,
    org: str | None = None,
    author: Acct | None = None,
    reviewer: Acct | None = None,
    modules: int = 2,
    lessons: int = 2,
    prereq: bool = True,
    tier: str | None = None,
    engine: Engine | None = None,
) -> Course:
    author, reviewer = author or w.author, reviewer or w.reviewer
    prog = new_program(api, w, author, org=org)
    if tier and engine is not None:
        sql(engine, "UPDATE programs SET access_tier = :t WHERE id = :p", t=tier, p=prog["id"])
    built = []
    for _ in range(modules):
        mod = new_module(api, w, author, org=org)
        items, trio = [], []
        for pos in range(lessons):
            les = new_lesson(api, author, mod["id"], pos)
            fr, en = version(api, author, les["id"], "fr"), version(api, author, les["id"], "en")
            for v in (fr, en):
                ok(submit(api, author, "lesson-versions", v))
                ok(approve(api, reviewer, "lesson-versions", v))
            items.append({"lesson_id": les["id"], "position": pos, "versions": {"fr": fr, "en": en}})
            trio.append((les["id"], fr, en))
        mv = ok(api.post(f"{E}/modules/{mod['id']}/versions", headers=author.h, json={"lessons": items}), 201)
        ok(submit(api, author, "module-versions", mv["id"]))
        ok(approve(api, reviewer, "module-versions", mv["id"]))
        built.append({"id": mod["id"], "mv": mv["id"], "lessons": trio})
    pre = [{"module_id": built[1]["id"], "requires": built[0]["id"]}] if prereq and modules > 1 else []
    rel = ok(
        api.post(
            f"{E}/programs/{prog['id']}/releases",
            headers=author.h,
            json={
                "modules": [{"module_version_id": m["mv"], "position": i} for i, m in enumerate(built)],
                "prerequisites": pre,
                "change_summary": "Édition fictive (test pédagogique)",
            },
        ),
        201,
    )
    ok(submit(api, author, "releases", rel["id"]))
    ok(approve(api, reviewer, "releases", rel["id"]))
    ok(api.post(f"{E}/releases/{rel['id']}/publish", headers=reviewer.h))
    PUBLISHED.append((rel["id"], reviewer))
    return Course(prog["id"], rel["id"], built)


@pytest.fixture(scope="module")
def course(api: TestClient, w: World) -> Course:
    return publish_course(api, w)


def learner(api: TestClient, engine: Engine, org: str | None = None) -> Acct:
    """Compte apprenant (rôle « student » global donné à l'inscription), membre d'un établissement si demandé."""
    return account(api, engine, ("student", org)) if org else account(api, engine)


def progress(api: TestClient, who: Acct, eid: str, lv: str, action: str, block: str | None = None, cid=None) -> Any:
    body = {"lesson_version_id": lv, "action": action, "client_event_id": cid or str(uuid.uuid4())}
    if block:
        body["block_id"] = block
    return api.post(f"{L}/enrollments/{eid}/progress", headers=who.h, json=body)


# =============================================================================================
# 1. Parcours public complet
# =============================================================================================
def test_public_learning_journey(api: TestClient, w: World, sync_engine: Engine, course: Course) -> None:
    me = learner(api, sync_engine)
    assert api.get(f"{L}/programs").status_code == 401
    listed = ok(api.get(f"{L}/programs", headers=me.h, params={"q": "fictif", "language": "en"}))
    mine = next(p for p in listed["items"] if p["id"] == course.program)
    assert mine["conditions"] == {
        "self_enrollable": True,
        "reason": "open",
        "access_tier": "free",
        "jurisdiction_restricted": False,
        "jurisdiction_code": "INTL",
        "organization_id": None,
    }
    assert mine["locales"] == ["en", "fr"] and mine["enrollment"] is None and not mine["private"]

    r = api.post(f"{L}/programs/{course.program}/enroll", headers=me.h)
    eid = ok(r, 201)["enrollment_id"]
    again = ok(api.post(f"{L}/programs/{course.program}/enroll", headers=me.h))
    assert again == {"enrollment_id": eid, "created": False, "status": "active"}  # idempotente
    assert ok(api.get(f"{L}/programs/{course.program}/conditions", headers=me.h))["conditions"]["reason"] == "enrolled"

    detail = ok(api.get(f"{L}/enrollments/{eid}", headers=me.h, params={"lang": "en"}))
    assert detail["release_id"] == course.release and detail["release_status"] == "current"
    assert [m["locked"] for m in detail["modules"]] == [False, True]  # prérequis figé de l'édition
    assert detail["modules"][1]["prerequisites"] and detail["modules"][0]["lessons"][0]["locale"] == "en"
    assert detail["progress"] == {"total_lessons": 4, "completed_lessons": 0, "percent": 0.0}
    first = detail["resume"]
    assert first["lesson_id"] == course.lessons[0][0] and first["lesson_version_id"] == course.lessons[0][2]

    (l1, fr1, _), (l2, fr2, _), (l3, fr3, _), (l4, fr4, _) = course.lessons
    lesson = ok(api.get(f"{L}/enrollments/{eid}/lessons/{l1}", headers=me.h))
    assert lesson["lesson_version_id"] == fr1 and [b["id"] for b in lesson["blocks"]] == ["b0", "b1", "b2"]
    assert lesson["previous"] is None and lesson["next"]["lesson_id"] == l2 and "compétence" in lesson["notice"]
    assert code_of(api.get(f"{L}/enrollments/{eid}/lessons/{l3}", headers=me.h)) == "prerequisite"

    assert ok(progress(api, me, eid, fr1, "open"))["lesson_status"] == "in_progress"
    out = ok(progress(api, me, eid, fr1, "position", "b1"))
    assert out["program_progress"]["percent"] == 0.0  # une position n'achève jamais la leçon
    resume = ok(api.get(f"{L}/enrollments/{eid}/resume", headers=me.h))
    assert (resume["lesson_id"], resume["block_id"]) == (l1, "b1")
    assert ok(progress(api, me, eid, fr1, "complete"))["module_progress"]["percent"] == 50.0
    out = ok(progress(api, me, eid, fr2, "complete"))
    assert out["module_progress"]["percent"] == 100.0 and out["program_progress"]["percent"] == 50.0
    assert ok(api.get(f"{L}/enrollments/{eid}/lessons/{l3}", headers=me.h))["lesson_id"] == l3  # déverrouillé
    ok(progress(api, me, eid, fr3, "complete"))
    out = ok(progress(api, me, eid, fr4, "complete"))
    assert out["result"] == "program_completed" and out["enrollment_status"] == "completed"

    summary = ok(api.get(f"{L}/enrollments/{eid}/progress", headers=me.h))
    assert summary["program_progress"]["percent"] == 100.0 and {m["status"] for m in summary["modules"]} == {
        "completed"
    }
    # Formation terminée : consultable, lecture seule, aucune nouvelle progression.
    again = ok(api.get(f"{L}/enrollments/{eid}/lessons/{l1}", headers=me.h))
    assert again["read_only"] is True and again["status"] == "completed"
    assert code_of(progress(api, me, eid, fr1, "open")) == "inactive_enrollment"
    mine = ok(api.get(f"{L}/enrollments", headers=me.h))
    assert mine[0]["id"] == eid and mine[0]["status"] == "completed" and mine[0]["progress"]["percent"] == 100.0


def test_progress_contract_is_strict_and_server_computed(api: TestClient, sync_engine: Engine, course: Course) -> None:
    me = learner(api, sync_engine)
    eid = ok(api.post(f"{L}/programs/{course.program}/enroll", headers=me.h), 201)["enrollment_id"]
    _, fr1, _ = course.lessons[0]
    forged = {"lesson_version_id": fr1, "action": "complete", "client_event_id": str(uuid.uuid4()), "percent": 100}
    assert api.post(f"{L}/enrollments/{eid}/progress", headers=me.h, json=forged).status_code == 422
    assert progress(api, me, eid, fr1, "position").status_code == 422  # position sans bloc
    assert code_of(progress(api, me, eid, fr1, "position", "b99")) in ("incoherent_progress", "incoherent_event")
    cid = str(uuid.uuid4())
    assert ok(progress(api, me, eid, fr1, "complete", cid=cid))["result"] == "recorded"
    assert ok(progress(api, me, eid, fr1, "complete", cid=cid))["result"] == "duplicate"


def test_concurrent_progress_requests(api: TestClient, sync_engine: Engine, w: World) -> None:
    c = publish_course(api, w, modules=1, lessons=3, prereq=False)
    me = learner(api, sync_engine)
    eid = ok(api.post(f"{L}/programs/{c.program}/enroll", headers=me.h), 201)["enrollment_id"]
    lvs = [fr for _, fr, _ in c.lessons]
    with ThreadPoolExecutor(6) as pool:
        responses = list(pool.map(lambda lv: progress(api, me, eid, lv, "complete"), lvs * 2))
    codes = [r.status_code for r in responses]
    assert codes.count(200) >= 3 and set(codes) <= {200, 409}, [
        (r.status_code, r.json().get("code")) for r in responses if r.status_code != 200
    ]
    summary = ok(api.get(f"{L}/enrollments/{eid}/progress", headers=me.h))
    assert summary["program_progress"] == {"total_lessons": 3, "completed_lessons": 3, "percent": 100.0}


# =============================================================================================
# 2. Conditions d'inscription : privé, abonnement, juridiction, édition indisponible
# =============================================================================================
def test_self_enrollment_conditions(api: TestClient, w: World, sync_engine: Engine) -> None:
    private = publish_course(api, w, org=w.org_a, author=w.org_instr, reviewer=w.org_rev, modules=1, lessons=1)
    premium = publish_course(api, w, modules=1, lessons=1, tier="premium", engine=sync_engine)
    outsider, member = learner(api, sync_engine), learner(api, sync_engine, w.org_a)
    # Programme privé : invisible hors de l'établissement, visible mais non auto-inscriptible pour un membre.
    assert api.get(f"{L}/programs/{private.program}/conditions", headers=outsider.h).status_code == 404
    assert api.post(f"{L}/programs/{private.program}/enroll", headers=outsider.h).status_code == 404
    cond = ok(api.get(f"{L}/programs/{private.program}/conditions", headers=member.h))["conditions"]
    assert cond["reason"] == "organization_only" and not cond["self_enrollable"]
    assert code_of(api.post(f"{L}/programs/{private.program}/enroll", headers=member.h)) == "private_program"
    # Abonnement : aucune inscription (aucun paiement en 2.2.4).
    cond = ok(api.get(f"{L}/programs/{premium.program}/conditions", headers=outsider.h))["conditions"]
    assert cond["reason"] == "subscription_required"
    assert code_of(api.post(f"{L}/programs/{premium.program}/enroll", headers=outsider.h)) == "premium"


def test_jurisdiction_policy_and_retraction(api: TestClient, w: World, sync_engine: Engine) -> None:
    c = publish_course(api, w, modules=1, lessons=1)
    assert (
        api.put(
            f"{E}/programs/{c.program}/enrollment-policy", headers=w.author.h, json={"jurisdiction_restricted": True}
        ).status_code
        == 404
    )
    ok(
        api.put(
            f"{E}/programs/{c.program}/enrollment-policy", headers=w.reviewer.h, json={"jurisdiction_restricted": True}
        )
    )
    abroad = learner(api, sync_engine)
    sql(
        sync_engine,
        "UPDATE profiles SET jurisdiction_id = (SELECT id FROM jurisdictions WHERE code = 'FR') WHERE user_id = :u",
        u=abroad.user_id,
    )
    assert (
        ok(api.get(f"{L}/programs/{c.program}/conditions", headers=abroad.h))["conditions"]["reason"] == "jurisdiction"
    )
    assert code_of(api.post(f"{L}/programs/{c.program}/enroll", headers=abroad.h)) == "jurisdiction"
    ok(
        api.put(
            f"{E}/programs/{c.program}/enrollment-policy", headers=w.reviewer.h, json={"jurisdiction_restricted": False}
        )
    )
    eid = ok(api.post(f"{L}/programs/{c.program}/enroll", headers=abroad.h), 201)["enrollment_id"]
    lesson = c.lessons[0][0]
    ok(api.get(f"{L}/enrollments/{eid}/lessons/{lesson}", headers=abroad.h))
    # Retrait pour raison de sécurité : sensible, motivé, irréversible, prime sur l'accès conservé.
    assert api.post(
        f"{E}/releases/{c.release}/retract", headers=w.author.h, json={"reason": "Erreur de sécurité fictive"}
    ).status_code in (403, 404)
    assert api.post(f"{E}/releases/{c.release}/retract", headers=w.reviewer.h, json={"reason": "x"}).status_code == 422
    ok(
        api.post(
            f"{E}/releases/{c.release}/retract", headers=w.reviewer.h, json={"reason": "Erreur de sécurité fictive"}
        )
    )
    assert code_of(api.get(f"{L}/enrollments/{eid}/lessons/{lesson}", headers=abroad.h)) == "retracted"
    assert ok(api.get(f"{L}/enrollments/{eid}", headers=abroad.h))["release_status"] == "retracted"
    assert api.get(f"/api/v1/programs/{c.program}").status_code == 404  # retiré du catalogue public
    newcomer = learner(api, sync_engine)
    assert api.post(f"{L}/programs/{c.program}/enroll", headers=newcomer.h).status_code == 404


# =============================================================================================
# 3. Inscriptions privées gérées par l'établissement
# =============================================================================================
def test_org_enrollment_management(api: TestClient, w: World, sync_engine: Engine) -> None:
    c = publish_course(api, w, org=w.org_a, author=w.org_instr, reviewer=w.org_rev, modules=1, lessons=2)
    member = learner(api, sync_engine, w.org_a)
    outsider = learner(api, sync_engine)
    eligible = ok(api.get(f"{ORG}/{w.org_a}/eligible-learners", headers=w.org_admin.h))
    assert member.user_id in {x["user_id"] for x in eligible} and outsider.user_id not in {
        x["user_id"] for x in eligible
    }
    programs = ok(api.get(f"{ORG}/{w.org_a}/enrollable-programs", headers=w.org_admin.h))
    assert c.program in {p["id"] for p in programs}
    # Ni un apprenant ni un responsable d'un autre établissement n'accèdent à la gestion.
    for intruder in (member, w.other_instr):
        assert api.get(f"{ORG}/{w.org_a}/enrollments", headers=intruder.h).status_code == 404
        assert (
            api.post(
                f"{ORG}/{w.org_a}/enrollments",
                headers=intruder.h,
                json={"user_id": member.user_id, "program_id": c.program},
            ).status_code
            == 404
        )
    assert (
        code_of(
            api.post(
                f"{ORG}/{w.org_a}/enrollments",
                headers=w.org_admin.h,
                json={"user_id": outsider.user_id, "program_id": c.program},
            )
        )
        == "not_member"
    )
    r = api.post(
        f"{ORG}/{w.org_a}/enrollments",
        headers=w.org_admin.h,
        json={"user_id": member.user_id, "program_id": c.program, "activate": False},
    )
    created = ok(r, 201)
    eid = created["enrollment_id"]
    assert created["status"] == "pending"
    (l1, fr1, _), _ = c.lessons
    assert code_of(api.get(f"{L}/enrollments/{eid}/lessons/{l1}", headers=member.h)) == "enrollment_pending"
    st = f"{ORG}/{w.org_a}/enrollments/{eid}/status"
    assert ok(api.post(st, headers=w.org_admin.h, json={"status": "active"}))["status"] == "active"
    ok(api.get(f"{L}/enrollments/{eid}/lessons/{l1}", headers=member.h))
    assert code_of(api.post(st, headers=w.org_admin.h, json={"status": "suspended"})) == "reason_required"
    ok(api.post(st, headers=w.org_admin.h, json={"status": "suspended", "reason": "Absence administrative fictive"}))
    assert code_of(api.get(f"{L}/enrollments/{eid}/lessons/{l1}", headers=member.h)) == "enrollment_suspended"
    assert code_of(progress(api, member, eid, fr1, "open")) == "enrollment_suspended"
    ok(api.post(st, headers=w.org_admin.h, json={"status": "active"}))
    ok(api.post(st, headers=w.org_admin.h, json={"status": "revoked", "reason": "Fin de contrat fictive"}))
    assert code_of(api.post(st, headers=w.org_admin.h, json={"status": "active"})) == "transition_forbidden"
    assert code_of(api.get(f"{L}/enrollments/{eid}/lessons/{l1}", headers=member.h)) == "enrollment_revoked"
    listed = ok(api.get(f"{ORG}/{w.org_a}/enrollments", headers=w.org_admin.h, params={"status": "revoked"}))
    assert eid in {x["id"] for x in listed["items"]}
    one = ok(api.get(f"{ORG}/{w.org_a}/enrollments/{eid}", headers=w.org_admin.h))
    assert one["status"] == "revoked" and one["learner_email"] == member.email
    assert api.get(f"{ORG}/{w.org_b}/enrollments/{eid}", headers=w.other_instr.h).status_code == 404
    history = ok(api.get(f"{ORG}/{w.org_a}/enrollments/{eid}/history", headers=w.org_admin.h))
    assert [h["to_status"] for h in history] == ["pending", "active", "suspended", "active", "revoked"]
    assert history[-1]["reason"] == "Fin de contrat fictive"
    assert api.get(f"{ORG}/{w.org_b}/enrollments/{eid}/history", headers=w.other_instr.h).status_code == 404
    # Le motif reste hors du journal d'audit (texte libre interdit).
    leaked = sql(sync_engine, "SELECT count(*) FROM audit_logs WHERE metadata::text LIKE '%contrat fictive%'").scalar()
    assert leaked == 0
    # Une nouvelle inscription explicite est possible après révocation (l'ancienne reste dans l'historique).
    again = ok(
        api.post(
            f"{ORG}/{w.org_a}/enrollments",
            headers=w.org_admin.h,
            json={"user_id": member.user_id, "program_id": c.program},
        ),
        201,
    )
    assert again["enrollment_id"] != eid


def test_membership_and_role_withdrawal_cut_access(api: TestClient, w: World, sync_engine: Engine) -> None:
    c = publish_course(api, w, org=w.org_a, author=w.org_instr, reviewer=w.org_rev, modules=1, lessons=1)
    member = learner(api, sync_engine, w.org_a)
    eid = ok(
        api.post(
            f"{ORG}/{w.org_a}/enrollments",
            headers=w.org_admin.h,
            json={"user_id": member.user_id, "program_id": c.program},
        ),
        201,
    )["enrollment_id"]
    lesson = c.lessons[0][0]
    ok(api.get(f"{L}/enrollments/{eid}/lessons/{lesson}", headers=member.h))
    sql(sync_engine, "DELETE FROM user_roles WHERE user_id = :u AND organization_id = :o", u=member.user_id, o=w.org_a)
    assert code_of(api.get(f"{L}/enrollments/{eid}/lessons/{lesson}", headers=member.h)) in ("role", "membership")


# =============================================================================================
# 4. Isolation : jamais la formation ou la progression d'un autre apprenant
# =============================================================================================
def test_other_learners_enrollments_are_invisible(api: TestClient, sync_engine: Engine, course: Course) -> None:
    a, b = learner(api, sync_engine), learner(api, sync_engine)
    eid = ok(api.post(f"{L}/programs/{course.program}/enroll", headers=a.h), 201)["enrollment_id"]
    lesson, fr, _ = course.lessons[0]
    for path in ("", "/progress", "/resume", f"/lessons/{lesson}"):
        assert api.get(f"{L}/enrollments/{eid}{path}", headers=b.h).status_code == 404, path
    assert progress(api, b, eid, fr, "complete").status_code == 404
    assert api.get(f"{L}/enrollments/{uuid.uuid4()}", headers=a.h).status_code == 404
    foreign_lesson = str(uuid.uuid4())
    assert api.get(f"{L}/enrollments/{eid}/lessons/{foreign_lesson}", headers=a.h).status_code == 404


def test_lesson_version_outside_the_release_is_refused(
    api: TestClient, w: World, sync_engine: Engine, course: Course
) -> None:
    me = learner(api, sync_engine)
    eid = ok(api.post(f"{L}/programs/{course.program}/enroll", headers=me.h), 201)["enrollment_id"]
    other = publish_course(api, w, modules=1, lessons=1)
    assert code_of(progress(api, me, eid, other.lessons[0][1], "open")) == "lesson_not_in_release"


# =============================================================================================
# 5. Moindre privilège et codes d'erreur stables
# =============================================================================================
def test_api_connection_cannot_write_learning_tables(sync_engine: Engine) -> None:
    for table in (
        "enrollments",
        "student_progress",
        "learning_events",
        "enrollment_status_events",
        "program_release_retractions",
        "program_enrollment_policies",
    ):
        for priv in ("INSERT", "UPDATE", "DELETE"):
            assert sql(sync_engine, f"SELECT has_table_privilege('nl_api', '{table}', '{priv}')").scalar() is False


def test_every_learning_database_rule_has_a_stable_code() -> None:
    s12 = (SCHEMA_DIR / "0012_enrollment_learning_journey.sql").read_text(encoding="utf-8")
    hints = set(re.findall(r"HINT = 'nl:([a-z_]+)'", s12))
    reasons = set(re.findall(r"SELECT false, '([a-z_]+)'::text", s12))
    states = {f"enrollment_{s}" for s in ("pending", "suspended", "revoked", "withdrawn")}
    assert hints and reasons
    missing = sorted((hints | reasons | states) - set(CODES))
    assert missing == []
