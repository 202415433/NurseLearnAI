"""Phase 2.2.6-b — composition des versions de module, archivage et abandon, contre une vraie base et Redis.

Aucun point d'accès n'est ajouté par 2.2.6-b : ces tests prouvent que les points d'accès EXISTANTS, utilisés
par la nouvelle interface, tiennent les garanties exigées (B1, B2, S-01 à S-13) : recopie sans effet sur
l'original ni rattachement de quiz, If-Match et conflits, refus 401/403/404, modèle collaboratif, double
soumission, concurrence, journalisation de l'acteur réel, conséquences de l'archivage d'une édition publiée,
juridiction non contournable à la soumission, à l'approbation et à la publication.

Comptes `@example.test` seulement ; contenus fictifs et non médicaux ; aucune publication médicale.
"""

from __future__ import annotations

from collections.abc import Iterator
from concurrent.futures import ThreadPoolExecutor
from typing import Any

import pytest
from fastapi.testclient import TestClient
from sqlalchemy.engine import Engine
from test_editorial import (  # type: ignore[import-not-found]
    PASSWORD,
    Acct,
    E,
    World,
    _settings,
    account,
    approve,
    approved_chain,
    make_org,
    new_lesson,
    new_module,
    new_program,
    ok,
    para,
    problem_code,
    sql,
    submit,
)
from test_learning import L, learner, progress, publish_course  # type: ignore[import-not-found]

from app.main import create_app


@pytest.fixture(scope="module")
def api() -> Iterator[TestClient]:
    with TestClient(create_app(_settings())) as c:
        yield c


@pytest.fixture(scope="module")
def w(api: TestClient, sync_engine: Engine) -> World:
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


# ------------------------------------------------------------------------------------------ aides
def mv_create(api: TestClient, who: Acct, module_id: str, body: dict[str, Any]) -> Any:
    return api.post(f"{E}/modules/{module_id}/versions", headers=who.h, json=body)


def etag_of(api: TestClient, who: Acct, path: str) -> str:
    r = api.get(path, headers=who.h)
    assert r.status_code == 200, r.text
    return r.headers["ETag"]


def patch_mv(api: TestClient, who: Acct, mv_id: str, lessons: list[dict[str, Any]], etag: str) -> Any:
    return api.patch(
        f"{E}/module-versions/{mv_id}",
        headers={**who.h, "If-Match": etag},
        json={"lessons": lessons, "change_summary": "Composition fictive (test 2.2.6-b)"},
    )


def lv_new(api: TestClient, who: Acct, lesson: str, locale: str = "fr", jurisdiction: str | None = None) -> dict:
    body: dict[str, Any] = {
        "locale": locale,
        "title": f"Leçon fictive ({locale})",
        "body": para("Texte fictif non médical (test 2.2.6-b)"),
    }
    if jurisdiction:
        body["jurisdiction_id"] = jurisdiction
    return ok(api.post(f"{E}/lessons/{lesson}/versions", headers=who.h, json=body), 201)


def submitted_lesson(api: TestClient, w: World, mod: str, pos: int = 0, *, with_en: bool = False) -> dict:
    les = new_lesson(api, w.author, mod, pos)
    fr = lv_new(api, w.author, les["id"], "fr")
    ok(submit(api, w.author, "lesson-versions", fr["id"]))
    out = {"lesson": les["id"], "fr": fr["id"], "en": None}
    if with_en:
        en = lv_new(api, w.author, les["id"], "en")
        ok(submit(api, w.author, "lesson-versions", en["id"]))
        out["en"] = en["id"]
    return out


def line(x: dict, pos: int = 0, required: bool = True) -> dict[str, Any]:
    versions = {"fr": x["fr"]} | ({"en": x["en"]} if x.get("en") else {})
    return {"lesson_id": x["lesson"], "position": pos, "required": required, "versions": versions}


def stale_session(engine: Engine, who: Acct) -> None:
    engine_sql = "UPDATE auth_sessions SET last_seen_at = now() - interval '31 minutes' WHERE user_id = :u"
    sql(engine, engine_sql, u=who.user_id)


def decisions(api: TestClient, who: Acct, kind: str, entity: str) -> list[dict]:
    return ok(api.get(f"{E}/{kind}/{entity}/decisions", headers=who.h))


def assert_refused_reference(r: Any) -> None:
    """Refus d'une référence de version incohérente : clé étrangère composite (23503) ou règle de la base."""
    assert r.status_code == 422, r.text
    code_ = problem_code(r)
    assert code_ in ("incoherent_reference", "23503") or r.json()["type"].endswith("invalid-reference"), r.text


# ========================================================================================= B1
def test_b1_empty_draft_then_composition_fr_en_order(api: TestClient, w: World) -> None:
    mod = new_module(api, w, w.author)
    a = submitted_lesson(api, w, mod["id"], 0, with_en=True)
    b = submitted_lesson(api, w, mod["id"], 1)
    r = mv_create(api, w.author, mod["id"], {"lessons": [], "change_summary": "Brouillon vide (test)"})
    mv = ok(r, 201)
    assert mv["status"] == "draft" and mv["lessons"] == [] and mv["author_id"] == w.author.user_id
    path = f"{E}/module-versions/{mv['id']}"
    # Un brouillon vide ne se soumet pas.
    empty = submit(api, w.author, "module-versions", mv["id"])
    assert empty.status_code == 422 and problem_code(empty) == "empty_module_version"
    # Composition : B en premier, A (FR + EN) facultative en second.
    done = ok(patch_mv(api, w.author, mv["id"], [line(b, 0), line(a, 1, required=False)], etag_of(api, w.author, path)))
    got = sorted(done["lessons"], key=lambda x: x["position"])
    assert [x["lesson_id"] for x in got] == [b["lesson"], a["lesson"]]
    assert got[1]["versions"] == {"fr": a["fr"], "en": a["en"]} and got[1]["required"] is False
    assert ok(api.get(path, headers=w.author.h))["lessons"] == done["lessons"]  # relecture fidèle
    ok(submit(api, w.author, "module-versions", mv["id"]))


def test_b1_copy_preserves_original_and_copies_no_quiz(api: TestClient, w: World, sync_engine: Engine) -> None:
    chain = approved_chain(api, w)
    original = ok(api.get(f"{E}/module-versions/{chain['mv']['id']}", headers=w.author.h))
    copy = ok(mv_create(api, w.author, chain["module"]["id"], {"from_version_id": chain["mv"]["id"]}), 201)
    assert copy["status"] == "draft" and copy["version_no"] == original["version_no"] + 1
    assert [x["versions"] for x in copy["lessons"]] == [x["versions"] for x in original["lessons"]]
    # Modifier la copie ne touche jamais l'original figé.
    les2 = submitted_lesson(api, w, chain["module"]["id"], 1)
    path = f"{E}/module-versions/{copy['id']}"
    ok(patch_mv(api, w.author, copy["id"], [line(les2, 0)], etag_of(api, w.author, path)))
    after = ok(api.get(f"{E}/module-versions/{chain['mv']['id']}", headers=w.author.h))
    assert after["lessons"] == original["lessons"] and after["content_sha256"] == original["content_sha256"]
    assert after["status"] == "approved"
    # Aucun rattachement de quiz pour la copie (aucun n'existe ; 2.2.6-b n'en crée aucun).
    n = sql(sync_engine, "SELECT count(*) FROM module_version_quizzes WHERE module_version_id = :m", m=copy["id"])
    assert n.scalar() == 0
    # Une version figée ne se modifie pas.
    frozen = patch_mv(
        api,
        w.author,
        chain["mv"]["id"],
        [line(les2, 0)],
        etag_of(api, w.author, f"{E}/module-versions/{chain['mv']['id']}"),
    )
    assert frozen.status_code == 409 and problem_code(frozen) == "not_draft"


def test_b1_copy_from_another_module_is_not_found(api: TestClient, w: World) -> None:
    chain = approved_chain(api, w)
    other = new_module(api, w, w.author)
    r = mv_create(api, w.author, other["id"], {"from_version_id": chain["mv"]["id"]})
    assert r.status_code == 404


def test_b1_versions_must_match_lesson_and_locale(api: TestClient, w: World) -> None:
    mod = new_module(api, w, w.author)
    a = submitted_lesson(api, w, mod["id"], 0, with_en=True)
    b = submitted_lesson(api, w, mod["id"], 1)
    mv = ok(mv_create(api, w.author, mod["id"], {"lessons": []}), 201)
    path = f"{E}/module-versions/{mv['id']}"
    # Version d'une AUTRE leçon.
    wrong_lesson = {"lesson_id": a["lesson"], "position": 0, "versions": {"fr": b["fr"]}}
    r = patch_mv(api, w.author, mv["id"], [wrong_lesson], etag_of(api, w.author, path))
    assert_refused_reference(r)
    # Version anglaise déclarée comme française.
    wrong_locale = {"lesson_id": a["lesson"], "position": 0, "versions": {"fr": a["en"]}}
    r = patch_mv(api, w.author, mv["id"], [wrong_locale], etag_of(api, w.author, path))
    assert_refused_reference(r)
    # Français obligatoire.
    no_fr = {"lesson_id": a["lesson"], "position": 0, "versions": {"en": a["en"]}}
    assert patch_mv(api, w.author, mv["id"], [no_fr], etag_of(api, w.author, path)).status_code == 422
    # Positions uniques ; leçon d'un autre module refusée.
    dup = [line(a, 0), line(b, 0)]
    assert patch_mv(api, w.author, mv["id"], dup, etag_of(api, w.author, path)).status_code == 422
    foreign_mod = new_module(api, w, w.author)
    foreign = submitted_lesson(api, w, foreign_mod["id"])
    r = patch_mv(api, w.author, mv["id"], [line(foreign, 0)], etag_of(api, w.author, path))
    assert r.status_code in (404, 409, 422), r.text
    assert ok(api.get(path, headers=w.author.h))["lessons"] == []  # rien n'a été écrit


def test_b1_if_match_required_and_stale_refused(api: TestClient, w: World) -> None:
    mod = new_module(api, w, w.author)
    a = submitted_lesson(api, w, mod["id"])
    mv = ok(mv_create(api, w.author, mod["id"], {"lessons": []}), 201)
    path = f"{E}/module-versions/{mv['id']}"
    body = {"lessons": [line(a, 0)]}
    assert api.patch(path, headers=w.author.h, json=body).status_code == 428
    etag = etag_of(api, w.author, path)
    ok(patch_mv(api, w.author, mv["id"], [line(a, 0)], etag))
    stale = patch_mv(api, w.author, mv["id"], [line(a, 3)], etag)
    assert stale.status_code == 412 and stale.json()["type"].endswith("stale-draft")
    assert ok(api.get(path, headers=w.author.h))["lessons"][0]["position"] == 0  # aucun écrasement


# ===================================================================================== sécurité
def test_s09_refusal_codes_401_403_404(api: TestClient, w: World, sync_engine: Engine) -> None:
    mod = new_module(api, w, w.org_instr, org=w.org_a)
    a = new_lesson(api, w.org_instr, mod["id"])
    fr = lv_new(api, w.org_instr, a["id"])
    mv = ok(mv_create(api, w.org_instr, mod["id"], {"lessons": []}), 201)
    path = f"{E}/module-versions/{mv['id']}"
    # 401 : sans session ou session invalide.
    assert api.get(path).status_code == 401
    assert api.get(path, headers={"Authorization": "Bearer invalide"}).status_code == 401
    assert api.post(f"{path}/abandon", json={"reason": "Sans session"}).status_code == 401
    # 404 : hors portée (autre établissement, apprenant), existence non révélée.
    for who in (w.other_instr, w.student):
        assert api.get(path, headers=who.h).status_code == 404
        assert api.post(f"{path}/abandon", headers=who.h, json={"reason": "Hors portée"}).status_code == 404
        lines = [{"lesson_id": a["id"], "position": 0, "versions": {"fr": fr["id"]}}]
        assert patch_mv(api, who, mv["id"], lines, '"x"').status_code == 404
    assert mv_create(api, w.other_instr, mod["id"], {"lessons": []}).status_code == 404
    # 403 : relecteur de l'établissement sans content:create → abandon refusé.
    r = api.post(f"{path}/abandon", headers=w.org_rev.h, json={"reason": "Relecteur sans création"})
    assert r.status_code == 403
    # 403 réauthentification : session ancienne.
    late = account(api, sync_engine, ("instructor", w.org_a))
    stale_session(sync_engine, late)
    r = api.post(f"{path}/abandon", headers=late.h, json={"reason": "Session ancienne"})
    assert r.status_code == 403 and r.json()["type"].endswith("reauthentication-required")
    assert ok(api.get(path, headers=w.org_instr.h))["status"] == "draft"  # aucun effet


def test_s10_collaborative_model_and_real_actor(api: TestClient, w: World, sync_engine: Engine) -> None:
    mod = new_module(api, w, w.author)
    a = submitted_lesson(api, w, mod["id"])
    mv = ok(mv_create(api, w.author, mod["id"], {"lessons": []}), 201)
    path = f"{E}/module-versions/{mv['id']}"
    # Un autre auteur habilité peut modifier puis abandonner le brouillon d'autrui (modèle approuvé).
    ok(patch_mv(api, w.author2, mv["id"], [line(a, 0)], etag_of(api, w.author2, path)))
    done = ok(api.post(f"{path}/abandon", headers=w.author2.h, json={"reason": "Abandon par un co-auteur (test)"}))
    assert done["status"] == "archived" and done["decision"]["decision"] == "abandoned"
    last = decisions(api, w.author, "module-versions", mv["id"])[-1]
    assert last["actor_id"] == w.author2.user_id and last["comment"] == "Abandon par un co-auteur (test)"
    assert ok(api.get(path, headers=w.author.h))["author_id"] == w.author.user_id  # auteur inchangé
    rows = sql(
        sync_engine,
        "SELECT action, actor_user_id FROM audit_logs WHERE entity_id = :i ORDER BY id",
        i=mv["id"],
    ).all()
    actors = {r.action: str(r.actor_user_id) for r in rows}
    assert actors.get("content.created") == w.author.user_id
    assert any(str(r.actor_user_id) == w.author2.user_id for r in rows if r.action != "content.created")


def test_s11_double_submission_and_reason_bounds(api: TestClient, w: World) -> None:
    mod = new_module(api, w, w.author)
    mv = ok(mv_create(api, w.author, mod["id"], {"lessons": []}), 201)
    path = f"{E}/module-versions/{mv['id']}"
    for bad in ("x", "    ", "a" * 1001):
        assert api.post(f"{path}/abandon", headers=w.author.h, json={"reason": bad}).status_code == 422
    with ThreadPoolExecutor(max_workers=2) as pool:
        res = list(
            pool.map(
                lambda t: api.post(f"{path}/abandon", headers=w.author.h, json={"reason": t}),
                ["Abandon simultané A", "Abandon simultané B"],
            )
        )
    assert sorted(r.status_code for r in res) == [200, 409]
    assert [d["decision"] for d in decisions(api, w.author, "module-versions", mv["id"])].count("abandoned") == 1


# ==================================================================================== concurrence
def test_s13_two_edits_one_wins(api: TestClient, w: World) -> None:
    mod = new_module(api, w, w.author)
    a = submitted_lesson(api, w, mod["id"])
    mv = ok(mv_create(api, w.author, mod["id"], {"lessons": []}), 201)
    etag = etag_of(api, w.author, f"{E}/module-versions/{mv['id']}")
    with ThreadPoolExecutor(max_workers=2) as pool:
        res = list(
            pool.map(
                lambda who: patch_mv(api, who, mv["id"], [line(a, 0 if who is w.author else 5)], etag),
                [w.author, w.author2],
            )
        )
    assert sorted(r.status_code for r in res) == [200, 412]


def test_s13_edit_vs_submit_is_consistent(api: TestClient, w: World) -> None:
    mod = new_module(api, w, w.author)
    a = submitted_lesson(api, w, mod["id"])
    b = submitted_lesson(api, w, mod["id"], 1)
    mv = ok(mv_create(api, w.author, mod["id"], {"lessons": [line(a, 0)]}), 201)
    path = f"{E}/module-versions/{mv['id']}"
    etag = etag_of(api, w.author, path)
    with ThreadPoolExecutor(max_workers=2) as pool:
        edit = pool.submit(patch_mv, api, w.author2, mv["id"], [line(b, 0)], etag)
        sub = pool.submit(submit, api, w.author, "module-versions", mv["id"])
        e, s = edit.result(), sub.result()
    assert s.status_code == 200, s.text
    final = ok(api.get(path, headers=w.author.h))
    assert final["status"] == "medical_review"
    if e.status_code == 200:  # modification passée AVANT la soumission : c'est elle qui est soumise
        assert final["lessons"][0]["lesson_id"] == b["lesson"]
    else:  # soumission d'abord : la modification est refusée, rien n'est écrit après la soumission
        assert e.status_code in (409, 412) and final["lessons"][0]["lesson_id"] == a["lesson"]
    # Après soumission, toute modification est refusée.
    late = patch_mv(api, w.author, mv["id"], [line(a, 0)], etag_of(api, w.author, path))
    assert late.status_code == 409 and problem_code(late) == "not_draft"


def test_s13_edit_vs_abandon_and_archive(api: TestClient, w: World) -> None:
    mod = new_module(api, w, w.author)
    a = submitted_lesson(api, w, mod["id"])
    mv = ok(mv_create(api, w.author, mod["id"], {"lessons": []}), 201)
    path = f"{E}/module-versions/{mv['id']}"
    etag = etag_of(api, w.author, path)
    with ThreadPoolExecutor(max_workers=2) as pool:
        edit = pool.submit(patch_mv, api, w.author, mv["id"], [line(a, 0)], etag)
        ab = pool.submit(api.post, f"{path}/abandon", headers=w.author2.h, json={"reason": "Abandon concurrent"})
        e, x = edit.result(), ab.result()
    assert x.status_code == 200 and e.status_code in (200, 409, 412)
    assert ok(api.get(path, headers=w.author.h))["status"] == "archived"
    again = patch_mv(api, w.author, mv["id"], [line(a, 0)], etag_of(api, w.author, path))
    assert again.status_code == 409
    # Version approuvée : modification refusée, archivage concurrent cohérent.
    chain = approved_chain(api, w)
    p2 = f"{E}/module-versions/{chain['mv']['id']}"
    et2 = etag_of(api, w.author, p2)
    with ThreadPoolExecutor(max_workers=3) as pool:
        edit = pool.submit(patch_mv, api, w.author, chain["mv"]["id"], [line(a, 0)], et2)
        ar1 = pool.submit(api.post, f"{p2}/archive", headers=w.reviewer.h, json={"reason": "Archivage concurrent A"})
        ar2 = pool.submit(api.post, f"{p2}/archive", headers=w.reviewer2.h, json={"reason": "Archivage concurrent B"})
        e, r1, r2 = edit.result(), ar1.result(), ar2.result()
    assert e.status_code == 409
    assert sorted([r1.status_code, r2.status_code]) == [200, 409]
    assert ok(api.get(p2, headers=w.author.h))["status"] == "archived"


def test_s04_reauth_during_concurrent_change(api: TestClient, w: World, sync_engine: Engine) -> None:
    me = account(api, sync_engine, ("instructor", None))
    mod = new_module(api, w, me)
    les = new_lesson(api, me, mod["id"])
    fr = lv_new(api, me, les["id"])
    ok(submit(api, me, "lesson-versions", fr["id"]))
    x = {"lesson": les["id"], "fr": fr["id"]}
    mv = ok(mv_create(api, me, mod["id"], {"lessons": []}), 201)
    path = f"{E}/module-versions/{mv['id']}"
    etag = etag_of(api, me, path)
    stale_session(sync_engine, me)
    blocked = patch_mv(api, me, mv["id"], [line(x, 0)], etag)
    assert blocked.status_code == 403 and blocked.json()["type"].endswith("reauthentication-required")
    ok(patch_mv(api, w.author2, mv["id"], [line(x, 7)], etag_of(api, w.author2, path)))  # changement concurrent
    ok(api.post("/api/v1/auth/reauthenticate", headers=me.h, json={"password": PASSWORD}))
    # Après réauthentification : l'ancienne lecture est périmée, rien n'est rejoué ni écrasé.
    again = patch_mv(api, me, mv["id"], [line(x, 0)], etag)
    assert again.status_code == 412
    assert ok(api.get(path, headers=me.h))["lessons"][0]["position"] == 7


# ======================================================================================== B2
def test_b2_lesson_version_archive_and_in_use(api: TestClient, w: World) -> None:
    mod = new_module(api, w, w.author)
    les = new_lesson(api, w.author, mod["id"])
    lv = lv_new(api, w.author, les["id"])
    ok(submit(api, w.author, "lesson-versions", lv["id"]))
    ok(approve(api, w.reviewer, "lesson-versions", lv["id"]))
    p = f"{E}/lesson-versions/{lv['id']}"
    # L'auteur (content:create seul) ne peut pas archiver ; un relecteur le peut.
    assert api.post(f"{p}/archive", headers=w.author.h, json={"reason": "Auteur seul"}).status_code == 403
    done = ok(api.post(f"{p}/archive", headers=w.reviewer.h, json={"reason": "Version remplacée (test)"}))
    assert done["status"] == "archived"
    assert api.post(f"{p}/archive", headers=w.reviewer.h, json={"reason": "Déjà archivée"}).status_code == 409
    assert api.post(f"{p}/abandon", headers=w.author.h, json={"reason": "Déjà archivée"}).status_code == 409
    # Une version de leçon citée par une édition publiée ne s'archive pas.
    c = approved_chain(api, w)
    ok(api.post(f"{E}/releases/{c['release']['id']}/publish", headers=w.reviewer.h))
    r = api.post(f"{E}/lesson-versions/{c['lv']['id']}/archive", headers=w.reviewer.h, json={"reason": "Citée"})
    assert r.status_code == 409 and problem_code(r) == "in_use"
    ok(api.post(f"{E}/releases/{c['release']['id']}/archive", headers=w.reviewer.h, json={"reason": "Fin du test"}))


def test_b2_module_version_archive_permissions(api: TestClient, w: World, sync_engine: Engine) -> None:
    c = approved_chain(api, w)
    p = f"{E}/module-versions/{c['mv']['id']}"
    assert api.post(f"{p}/abandon", headers=w.author.h, json={"reason": "Pas un brouillon"}).status_code == 409
    assert api.post(f"{p}/archive", headers=w.author.h, json={"reason": "Auteur seul"}).status_code == 403
    assert api.post(f"{p}/archive", headers=w.other_instr.h, json={"reason": "Hors portée"}).status_code in (403, 404)
    done = ok(api.post(f"{p}/archive", headers=w.reviewer.h, json={"reason": "Version retirée (test)"}))
    assert done["status"] == "archived"
    rows = sql(
        sync_engine,
        "SELECT action, actor_user_id FROM audit_logs WHERE entity_id = :i ORDER BY id DESC LIMIT 1",
        i=c["mv"]["id"],
    ).one()
    assert str(rows.actor_user_id) == w.reviewer.user_id
    hist = decisions(api, w.author, "module-versions", c["mv"]["id"])
    assert hist[-1]["to_status"] == "archived" and hist[-1]["actor_id"] == w.reviewer.user_id
    assert len(hist) >= 3  # historique conservé (soumission, approbation, archivage)


def test_b2_release_abandon_draft(api: TestClient, w: World) -> None:
    c = approved_chain(api, w)
    draft = ok(
        api.post(
            f"{E}/programs/{c['program']['id']}/releases",
            headers=w.author.h,
            json={"modules": [{"module_version_id": c["mv"]["id"], "position": 0}], "change_summary": "Brouillon"},
        ),
        201,
    )
    p = f"{E}/releases/{draft['id']}"
    assert api.post(f"{p}/abandon", headers=w.reviewer.h, json={"reason": "Relecteur sans création"}).status_code == 403
    done = ok(api.post(f"{p}/abandon", headers=w.author2.h, json={"reason": "Édition abandonnée (test)"}))
    assert done["status"] == "archived" and done["decision"]["decision"] == "abandoned"
    assert api.post(f"{p}/submit", headers=w.author.h).status_code == 409


def test_s12_unpublished_release_citing_archived_module_version(api: TestClient, w: World) -> None:
    c = approved_chain(api, w)
    draft = ok(
        api.post(
            f"{E}/programs/{c['program']['id']}/releases",
            headers=w.author.h,
            json={"modules": [{"module_version_id": c["mv"]["id"], "position": 0}], "change_summary": "Brouillon"},
        ),
        201,
    )
    # La version n'est citée par AUCUNE édition publiée : son archivage est permis.
    ok(api.post(f"{E}/module-versions/{c['mv']['id']}/archive", headers=w.reviewer.h, json={"reason": "Retrait"}))
    got = ok(api.get(f"{E}/releases/{draft['id']}", headers=w.author.h))
    assert [m["status"] for m in got["modules"]] == ["archived"]  # visible, jamais remplacée en silence
    r = submit(api, w.author, "releases", draft["id"])
    assert r.status_code == 422, r.text
    assert ok(api.get(f"{E}/releases/{draft['id']}", headers=w.author.h))["status"] == "draft"


def test_s05_archiving_published_release_keeps_enrolled_access(api: TestClient, w: World, sync_engine: Engine) -> None:
    course = publish_course(api, w, modules=1, lessons=1, prereq=False)
    me = learner(api, sync_engine)
    eid = ok(api.post(f"{L}/programs/{course.program}/enroll", headers=me.h), 201)["enrollment_id"]
    lesson, fr, _ = course.lessons[0]
    ok(api.get(f"{L}/enrollments/{eid}/lessons/{lesson}", headers=me.h))
    ok(
        api.post(
            f"{E}/releases/{course.release}/archive", headers=w.reviewer.h, json={"reason": "Archivage (test S-05)"}
        )
    )
    # Inscrit : accès et progression conservés.
    assert ok(api.get(f"{L}/enrollments/{eid}/lessons/{lesson}", headers=me.h))["lesson_version_id"] == fr
    assert progress(api, me, eid, fr, "open").status_code in (200, 201)
    # Nouvel apprenant : inscription impossible sans édition publiée ; programme hors catalogue.
    newcomer = learner(api, sync_engine)
    r = api.post(f"{L}/programs/{course.program}/enroll", headers=newcomer.h)
    assert r.status_code == 404, r.text  # nl:not_available : aucune édition publiée
    assert sql(sync_engine, "SELECT status FROM programs WHERE id = :p", p=course.program).scalar() == "archived"
    # L'archivage n'est pas un retrait de sécurité.
    n = sql(sync_engine, "SELECT count(*) FROM program_release_retractions WHERE release_id = :r", r=course.release)
    assert n.scalar() == 0
    # Les versions de module et de leçon ne sont pas modifiées par l'archivage de l'édition.
    mv = ok(api.get(f"{E}/module-versions/{course.modules[0]['mv']}", headers=w.author.h))
    assert mv["status"] == "published"


# ==================================================================================== juridiction
def test_s06_jurisdiction_not_bypassable(api: TestClient, w: World, sync_engine: Engine) -> None:
    qc = str(sql(sync_engine, "SELECT id FROM jurisdictions WHERE code = 'CA-QC'").scalar())
    prog = new_program(api, w, w.author)  # métier de juridiction INTL
    mod = new_module(api, w, w.author)
    l1, l2 = new_lesson(api, w.author, mod["id"], 0), new_lesson(api, w.author, mod["id"], 1)
    anywhere = lv_new(api, w.author, l1["id"])  # sans juridiction : valable partout
    specific = lv_new(api, w.author, l2["id"], jurisdiction=qc)  # propre au Québec
    assert ok(api.get(f"{E}/lessons/{l2['id']}", headers=w.author.h))["versions"][0]["jurisdiction_id"] == qc
    for v in (anywhere, specific):
        ok(submit(api, w.author, "lesson-versions", v["id"]))
        ok(approve(api, w.reviewer, "lesson-versions", v["id"]))
    # Le mélange est permis dans une version de module (avertissement non bloquant côté interface).
    items = [
        {"lesson_id": l1["id"], "position": 0, "versions": {"fr": anywhere["id"]}},
        {"lesson_id": l2["id"], "position": 1, "versions": {"fr": specific["id"]}},
    ]
    mv = ok(mv_create(api, w.author, mod["id"], {"lessons": items}), 201)
    ok(submit(api, w.author, "module-versions", mv["id"]))
    ok(approve(api, w.reviewer, "module-versions", mv["id"]))
    rel = api.post(
        f"{E}/programs/{prog['id']}/releases",
        headers=w.author.h,
        json={"modules": [{"module_version_id": mv["id"], "position": 0}], "change_summary": "Juridiction"},
    )
    rid = ok(rel, 201)["id"]  # la composition est acceptée ; le contrôle porte sur les étapes du workflow
    r = submit(api, w.author, "releases", rid)
    assert r.status_code == 422 and problem_code(r) == "incoherent_reference", r.text
    # Les étapes d'approbation et de publication appliquent la même règle (fonction de la base).
    for stage in ("submit", "approve", "publish"):
        with pytest.raises(Exception) as exc:
            sql(
                sync_engine,
                "SELECT nl_validate_release_v2(CAST(:r AS uuid), :s, CAST(:u AS uuid))",
                r=rid,
                s=stage,
                u=w.reviewer.user_id,
            )
        assert "juridiction" in str(exc.value)
    assert ok(api.get(f"{E}/releases/{rid}", headers=w.author.h))["status"] == "draft"


# ==================================================================================== suppression
def test_s01_delete_endpoints_unchanged_and_limited(api: TestClient, w: World) -> None:
    """Les DELETE existants restent inchangés (risque résiduel documenté) : brouillon jamais soumis seulement."""
    mod = new_module(api, w, w.author)
    a = submitted_lesson(api, w, mod["id"])
    mv = ok(mv_create(api, w.author, mod["id"], {"lessons": [line(a, 0)]}), 201)
    ok(submit(api, w.author, "module-versions", mv["id"]))
    p = f"{E}/module-versions/{mv['id']}"
    r = api.delete(p, headers={**w.author.h, "If-Match": etag_of(api, w.author, p)})
    assert r.status_code == 409  # soumise une fois : conservée pour l'historique
    fresh = ok(mv_create(api, w.author, mod["id"], {"lessons": []}), 201)
    p2 = f"{E}/module-versions/{fresh['id']}"
    assert api.delete(p2, headers={**w.other_instr.h, "If-Match": '"x"'}).status_code == 404
