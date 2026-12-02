"""Points d'accès ajoutés par 2.2.6-a (M1, M3, M5) contre une vraie base et Redis.

M1 : filtres de la file de relecture (ne font que RESTREINDRE la portée).
M3 : contrôles de publication en lecture seule (aucun effet de bord, aucune publication).
M5 : filtres des sources (type, juridiction) ; « vérifiée » ne dépend jamais de l'adresse.

Comptes de test `@example.test` seulement ; contenus fictifs et non médicaux, sauf le programme
`is_medical` qui ne sert qu'à prouver que la publication médicale reste bloquée.
"""

from __future__ import annotations

import uuid
from collections.abc import Iterator
from typing import Any

import pytest
from fastapi.testclient import TestClient
from sqlalchemy.engine import Engine
from test_editorial import (  # type: ignore[import-not-found]
    E,
    World,
    _settings,
    account,
    approve,
    approved_chain,
    code,
    make_org,
    new_lesson,
    new_module,
    new_program,
    new_version,
    ok,
    problem_code,
    sql,
    submit,
)

from app.main import create_app


@pytest.fixture(scope="module")
def api() -> Iterator[TestClient]:
    with TestClient(create_app(_settings())) as c:
        yield c


@pytest.fixture(scope="module")
def w(api: TestClient, sync_engine: Engine) -> World:
    """Même monde de test que test_editorial.py (comptes `@example.test`, rôles de test)."""
    prof = str(
        sql(
            sync_engine,
            "SELECT p.id FROM professions p JOIN jurisdictions j ON j.id = p.jurisdiction_id "
            "WHERE j.code = 'INTL' AND p.code = 'care_assistant_generic'",
        ).scalar()
    )
    spec = str(sql(sync_engine, "SELECT id FROM specialties WHERE code = 'care_assistant_core'").scalar())
    org_a, org_b = make_org(sync_engine), make_org(sync_engine)
    return World(
        prof=prof,
        spec=spec,
        org_a=org_a,
        org_b=org_b,
        author=account(api, sync_engine, ("instructor", None)),
        author2=account(api, sync_engine, ("instructor", None)),
        reviewer=account(api, sync_engine, ("medical_reviewer", None)),
        reviewer2=account(api, sync_engine, ("medical_reviewer", None), ("instructor", None)),
        org_instr=account(api, sync_engine, ("instructor", org_a)),
        org_rev=account(api, sync_engine, ("medical_reviewer", org_a)),
        other_instr=account(api, sync_engine, ("instructor", org_b)),
        org_admin=account(api, sync_engine, ("org_admin", org_a)),
        student=account(api, sync_engine),
    )


def _in_review_lesson(api: TestClient, w: World, *, org: str | None = None, author: Any = None) -> dict[str, Any]:
    author = author or (w.org_instr if org else w.author)
    mod = new_module(api, w, author, org=org)
    les = new_lesson(api, author, mod["id"])
    lv = ok(new_version(api, author, les["id"]), 201)
    ok(submit(api, author, "lesson-versions", lv["id"]))
    return {"module": mod, "lesson": les, "lv": lv}


def _queue(api: TestClient, who: Any, **params: str) -> Any:
    return api.get(f"{E}/review-queue", headers=who.h, params=params)


# ------------------------------------------------------------------------------------------- M1
def test_m1_queue_filters_by_kind_and_keeps_author_flag(api: TestClient, w: World) -> None:
    item = _in_review_lesson(api, w)
    rows = ok(_queue(api, w.reviewer, kind="lesson-versions"))
    assert all(r["kind"] == "lesson-versions" for r in rows)
    mine = [r for r in rows if r["id"] == item["lv"]["id"]]
    assert len(mine) == 1 and mine[0]["can_review"] is True
    assert not [r for r in ok(_queue(api, w.reviewer, kind="releases")) if r["id"] == item["lv"]["id"]]
    # Un relecteur qui est aussi l'auteur voit l'élément mais ne peut pas le relire (E-05).
    own = _in_review_lesson(api, w, author=w.reviewer2)
    flagged = [r for r in ok(_queue(api, w.reviewer2)) if r["id"] == own["lv"]["id"]]
    assert flagged and flagged[0]["can_review"] is False


def test_m1_filters_only_restrict_scope(api: TestClient, w: World) -> None:
    item = _in_review_lesson(api, w, org=w.org_a)
    # Relecteur de l'établissement A : voit l'élément, filtré ou non par son établissement.
    assert any(r["id"] == item["lv"]["id"] for r in ok(_queue(api, w.org_rev)))
    assert any(r["id"] == item["lv"]["id"] for r in ok(_queue(api, w.org_rev, organization=w.org_a)))
    # Filtre sur un autre établissement : liste vide, sans erreur révélatrice (pas d'élargissement).
    assert ok(_queue(api, w.org_rev, organization=w.org_b)) == []
    assert ok(_queue(api, w.org_rev, organization=str(uuid.uuid4()))) == []


def test_m1_filters_by_profession_specialty_jurisdiction(api: TestClient, w: World, sync_engine: Engine) -> None:
    chain = approved_chain(api, w)
    # Nouvelle version de module soumise, rattachée au programme par l'édition existante.
    mv2 = ok(
        api.post(
            f"{E}/modules/{chain['module']['id']}/versions",
            headers=w.author.h,
            json={"from_version_id": chain["mv"]["id"]},
        ),
        201,
    )
    ok(submit(api, w.author, "module-versions", mv2["id"]))
    prof_code = sql(sync_engine, "SELECT code FROM professions WHERE id = :p", p=w.prof).scalar()
    spec_code = sql(sync_engine, "SELECT code FROM specialties WHERE id = :s", s=w.spec).scalar()
    ids = lambda rows: {r["id"] for r in rows}  # noqa: E731
    assert mv2["id"] in ids(ok(_queue(api, w.reviewer, profession=prof_code)))
    assert mv2["id"] in ids(ok(_queue(api, w.reviewer, specialty=spec_code)))
    assert mv2["id"] in ids(ok(_queue(api, w.reviewer, jurisdiction="intl")))
    assert mv2["id"] not in ids(ok(_queue(api, w.reviewer, jurisdiction="CA-QC")))
    assert mv2["id"] not in ids(ok(_queue(api, w.reviewer, specialty="geriatrics")))
    assert mv2["id"] not in ids(ok(_queue(api, w.reviewer, profession="inexistant")))


def test_m1_invalid_filters_and_non_reviewers(api: TestClient, w: World) -> None:
    for params in (
        {"kind": "questions"},
        {"organization": "pas-un-uuid"},
        {"profession": "DROP TABLE"},
        {"jurisdiction": "x" * 30},
        {"specialty": "a'b"},
    ):
        r = _queue(api, w.reviewer, **params)
        assert r.status_code == 422, (params, r.text)
    # Auteur sans permission de relecture, apprenant : refus (E-02).
    r = _queue(api, w.author, kind="lesson-versions")
    assert r.status_code == 403 and problem_code(r) == "reviewer_required"
    assert _queue(api, w.student).status_code == 403
    assert api.get(f"{E}/review-queue").status_code == 401


# ------------------------------------------------------------------------------------------- M3
def _state(engine: Engine, release_id: str) -> tuple[Any, ...]:
    status = sql(engine, "SELECT status FROM program_releases WHERE id = :r", r=release_id).scalar()
    decisions = sql(engine, "SELECT count(*) FROM editorial_decisions WHERE entity_id = :r", r=release_id).scalar()
    audits = sql(engine, "SELECT count(*) FROM audit_logs WHERE entity_id = CAST(:r AS text)", r=release_id).scalar()
    return status, decisions, audits


def test_m3_checks_draft_release_without_side_effect(api: TestClient, w: World, sync_engine: Engine) -> None:
    prog = new_program(api, w, w.author)
    mod = new_module(api, w, w.author)
    les = new_lesson(api, w.author, mod["id"])
    lv = ok(new_version(api, w.author, les["id"]), 201)
    mv = ok(
        api.post(
            f"{E}/modules/{mod['id']}/versions",
            headers=w.author.h,
            json={"lessons": [{"lesson_id": les["id"], "position": 0, "versions": {"fr": lv["id"]}}]},
        ),
        201,
    )
    rel = ok(
        api.post(
            f"{E}/programs/{prog['id']}/releases",
            headers=w.author.h,
            json={"modules": [{"module_version_id": mv["id"], "position": 0}], "change_summary": "Brouillon"},
        ),
        201,
    )
    before = _state(sync_engine, rel["id"])
    got = ok(api.get(f"{E}/releases/{rel['id']}/checks", headers=w.author.h))
    assert got["publishable"] is False and got["status"] == "draft"
    issues = {b["issue"] for b in got["blockers"]}
    assert {"release_not_approved", "module_version_state", "lesson_version_state"} <= issues
    assert "medical_publication_disabled" not in issues
    # Rappel deux fois : aucun effet de bord (état, décisions, audit inchangés).
    ok(api.get(f"{E}/releases/{rel['id']}/checks", headers=w.reviewer.h))
    assert _state(sync_engine, rel["id"]) == before


def test_m3_checks_approved_release_is_publishable_but_not_published(
    api: TestClient, w: World, sync_engine: Engine
) -> None:
    chain = approved_chain(api, w)
    rid = chain["release"]["id"]
    before = _state(sync_engine, rid)
    got = ok(api.get(f"{E}/releases/{rid}/checks", headers=w.reviewer.h))
    assert got == {**got, "publishable": True, "blockers": [], "status": "approved", "is_medical": False}
    assert _state(sync_engine, rid) == before
    assert before[0] == "approved"


def test_m3_medical_release_always_blocked(api: TestClient, w: World, sync_engine: Engine) -> None:
    chain = approved_chain(api, w, medical=True)
    got = ok(api.get(f"{E}/releases/{chain['release']['id']}/checks", headers=w.reviewer.h))
    blocker = [b for b in got["blockers"] if b["issue"] == "medical_publication_disabled"]
    assert got["publishable"] is False and blocker
    assert set(blocker[0]["conditions"]) == {
        "D9_mfa_reviewers",
        "D10_qualified_medical_reviewer",
        "medical_publication_enabled",
    }
    assert _state(sync_engine, chain["release"]["id"])[0] == "approved"
    # La publication elle-même reste refusée (E-15).
    r = api.post(f"{E}/releases/{chain['release']['id']}/publish", headers=w.reviewer.h)
    assert r.status_code == 403 and problem_code(r) == "medical_publication_disabled"


def test_m3_scope_and_idor(api: TestClient, w: World) -> None:
    chain = approved_chain(api, w, org=w.org_a, author=w.org_instr, reviewer=w.org_rev)
    rid = chain["release"]["id"]
    assert ok(api.get(f"{E}/releases/{rid}/checks", headers=w.org_instr.h))["status"] == "approved"
    for who in (w.other_instr, w.student):  # autre établissement, apprenant : 404 (existence non révélée)
        assert api.get(f"{E}/releases/{rid}/checks", headers=who.h).status_code == 404
    assert api.get(f"{E}/releases/{uuid.uuid4()}/checks", headers=w.reviewer.h).status_code == 404
    assert api.get(f"{E}/releases/pas-un-id/checks", headers=w.reviewer.h).status_code == 404
    assert api.get(f"{E}/releases/{rid}/checks").status_code == 401
    # Méthode d'écriture refusée : le contrôle n'existe qu'en lecture.
    assert api.post(f"{E}/releases/{rid}/checks", headers=w.org_instr.h).status_code == 405


# ------------------------------------------------------------------------------------------- M5
def _ref(api: TestClient, who: Any, **extra: Any) -> dict[str, Any]:
    body = {"kind": "guideline", "title": f"Source fictive {code()}", "url": "https://example.test/doc"} | extra
    return ok(api.post(f"{E}/references", headers=who.h, json=body), 201)


def test_m5_filters_kind_and_jurisdiction(api: TestClient, w: World, sync_engine: Engine) -> None:
    jur = str(sql(sync_engine, "SELECT id FROM jurisdictions WHERE code = 'CA'").scalar())
    marker = code()
    a = _ref(api, w.author, title=f"Guide fictif {marker}", jurisdiction_id=jur)
    b = _ref(api, w.author, kind="textbook", title=f"Manuel fictif {marker}")
    rows = ok(api.get(f"{E}/references", headers=w.author.h, params={"q": marker}))
    assert {r["id"] for r in rows} == {a["id"], b["id"]}
    by_kind = ok(api.get(f"{E}/references", headers=w.author.h, params={"q": marker, "kind": "textbook"}))
    assert [r["id"] for r in by_kind] == [b["id"]]
    by_jur = ok(api.get(f"{E}/references", headers=w.author.h, params={"q": marker, "jurisdiction": "ca"}))
    assert [r["id"] for r in by_jur] == [a["id"]] and by_jur[0]["jurisdiction_code"] == "CA"
    assert ok(api.get(f"{E}/references", headers=w.author.h, params={"q": marker, "jurisdiction": "FR"})) == []
    for params in ({"kind": "blog"}, {"jurisdiction": "x" * 30}):
        assert api.get(f"{E}/references", headers=w.author.h, params=params).status_code == 422


def test_m5_url_never_proves_verification(api: TestClient, w: World) -> None:
    ref = _ref(api, w.author, url="https://www.who.int/fictive-page")
    assert ref["verified"] is False and ref["verified_by"] is None and ref["last_verified_at"] is None
    listed = ok(api.get(f"{E}/references", headers=w.author.h, params={"verified": "false", "q": ref["title"]}))
    assert [r["id"] for r in listed] == [ref["id"]]
    # Vérification : relecteur GLOBAL seulement (E-13).
    for who in (w.author, w.org_rev):
        r = api.post(f"{E}/references/{ref['id']}/verify", headers=who.h)
        assert r.status_code == 403 and problem_code(r) == "reviewer_required", who.email
    done = ok(api.post(f"{E}/references/{ref['id']}/verify", headers=w.reviewer.h))
    assert done["verified"] is True and done["verified_by"] == w.reviewer.user_id
    # Apprenant : aucune lecture des sources (E-02).
    assert api.get(f"{E}/references", headers=w.student.h).status_code == 403


def test_review_actions_remain_server_side(api: TestClient, w: World) -> None:
    """E-27 : un bouton masqué n'autorise rien ; l'API refuse chaque action directe hors permission."""
    item = _in_review_lesson(api, w)
    lv = item["lv"]["id"]
    r = approve(api, w.author, "lesson-versions", lv)  # auteur : pas relecteur
    assert r.status_code in (403, 404)
    r = approve(api, w.student, "lesson-versions", lv)
    assert r.status_code == 404
    r = api.post(f"{E}/lesson-versions/{lv}/request-changes", headers=w.other_instr.h, json={"comment": "Motif fictif"})
    assert r.status_code in (403, 404)
    r = api.post(f"{E}/lesson-versions/{lv}/request-changes", headers=w.reviewer.h, json={"comment": "x"})
    assert r.status_code == 422
    ok(api.post(f"{E}/lesson-versions/{lv}/request-changes", headers=w.reviewer.h, json={"comment": "Motif fictif"}))
    hist = ok(api.get(f"{E}/lesson-versions/{lv}/decisions", headers=w.author.h))
    assert [d["to_status"] for d in hist][-1] == "draft" and hist[-1]["comment"] == "Motif fictif"


# ------------------------------------------------------------------------------------------- E-14


def test_e14_cross_jurisdiction_lesson_version_is_refused_in_release(
    api: TestClient, w: World, sync_engine: Engine
) -> None:
    """Règle existante (0006) vérifiée par la composition de 2.2.6-a : une version de leçon propre à une autre
    juridiction que celle du métier du programme (INTL) est refusée dans une édition, même approuvée."""
    other = str(sql(sync_engine, "SELECT id FROM jurisdictions WHERE code = 'CA-QC'").scalar())
    mod = new_module(api, w, w.author)
    les = new_lesson(api, w.author, mod["id"])
    body = {
        "locale": "fr",
        "jurisdiction_id": other,
        "title": "Leçon fictive propre au Québec",
        "body": {"schema": "blocks/v1", "blocks": [{"id": "p1", "type": "paragraph", "text": "Texte fictif."}]},
    }
    lv = ok(api.post(f"{E}/lessons/{les['id']}/versions", headers=w.author.h, json=body), 201)
    assert lv["jurisdiction_id"] == other
    ok(submit(api, w.author, "lesson-versions", lv["id"]))
    ok(approve(api, w.reviewer, "lesson-versions", lv["id"]))
    mv = ok(
        api.post(
            f"{E}/modules/{mod['id']}/versions",
            headers=w.author.h,
            json={"lessons": [{"lesson_id": les["id"], "position": 0, "versions": {"fr": lv["id"]}}]},
        ),
        201,
    )
    ok(submit(api, w.author, "module-versions", mv["id"]))
    ok(approve(api, w.reviewer, "module-versions", mv["id"]))
    prog = new_program(api, w, w.author)  # métier de la juridiction INTL
    # Le brouillon d'édition est accepté (composition de travail) ; la règle de 0006 s'applique dès la
    # soumission, puis à l'approbation et à la publication : l'édition ne quitte jamais le brouillon.
    rel = ok(
        api.post(
            f"{E}/programs/{prog['id']}/releases",
            headers=w.author.h,
            json={"modules": [{"module_version_id": mv["id"], "position": 0}], "change_summary": "Composition"},
        ),
        201,
    )
    # M3 annonce le refus AVANT la soumission (règle de la base, en lecture seule).
    checks = ok(api.get(f"{E}/releases/{rel['id']}/checks", headers=w.author.h))
    assert {"issue": "incoherent_reference", "entity_id": rel["id"], "source": "database_rule"} in checks["blockers"]
    r = submit(api, w.author, "releases", rel["id"])
    assert r.status_code == 422, r.text
    assert problem_code(r) == "incoherent_reference"
    assert ok(api.get(f"{E}/releases/{rel['id']}", headers=w.author.h))["status"] == "draft"


def test_e11_prerequisite_cycle_reported_by_checks_and_refused_at_submission(
    api: TestClient, w: World, sync_engine: Engine
) -> None:
    """Le brouillon d'édition accepte une composition de travail ; un cycle de prérequis est annoncé par M3
    (règle de la base) et refusé à la soumission. M3 n'a aucun effet de bord."""
    chain_a, chain_b = approved_chain(api, w), approved_chain(api, w)
    prog = new_program(api, w, w.author)
    mods = [chain_a["module"]["id"], chain_b["module"]["id"]]
    mvs = [chain_a["mv"]["id"], chain_b["mv"]["id"]]
    rel = ok(
        api.post(
            f"{E}/programs/{prog['id']}/releases",
            headers=w.author.h,
            json={
                "modules": [{"module_version_id": mv, "position": i} for i, mv in enumerate(mvs)],
                "prerequisites": [
                    {"module_id": mods[0], "requires": mods[1]},
                    {"module_id": mods[1], "requires": mods[0]},
                ],
                "change_summary": "Cycle de prérequis (brouillon)",
            },
        ),
        201,
    )
    before = _state(sync_engine, rel["id"])
    checks = ok(api.get(f"{E}/releases/{rel['id']}/checks", headers=w.reviewer.h))
    assert checks["publishable"] is False
    assert any(b["issue"] == "prerequisite_cycle" for b in checks["blockers"])
    assert _state(sync_engine, rel["id"]) == before
    r = submit(api, w.author, "releases", rel["id"])
    assert r.status_code == 422, r.text
    assert problem_code(r) == "prerequisite_cycle"
