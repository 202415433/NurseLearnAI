"""Préparation des parcours Playwright de l'interface éditoriale (2.2.6-a). Données ENTIÈREMENT FICTIVES.

Exécuté par scripts/validate-phase2.2.6a.ps1 et par le job CI des parcours (conteneur python:3.12-slim relié au
réseau Docker de la pile ; jamais en production). Crée, par le workflow éditorial RÉEL de l'API :
  - des comptes `@example.test` STABLES (mot de passe aléatoire renouvelé à chaque passage, jamais affiché ni
    journalisé) : auteur, relecteur plateforme, auteur-relecteur (auto-approbation), relecteur de
    l'établissement A, auteur de l'établissement B, apprenant, relecteur à session inactive (réauthentification) ;
  - deux sources fictives (une vérifiée par le relecteur, une non vérifiée) ;
  - un programme public NON MÉDICAL : deux modules approuvés, une édition publiée (historique), une édition
    brouillon (composition), une édition approuvée (publication fictive) ;
  - des versions de leçon en relecture (approbation, demande de correction, source non vérifiée, auto-approbation) ;
  - une version en relecture dans l'établissement B (isolation) ;
  - un programme marqué médical (`is_medical`), à contenu de démonstration, approuvé mais JAMAIS publiable
    (`medical_publication_enabled = false`) : il ne sert qu'à prouver le blocage.
Aucun contenu clinique, aucun relecteur présenté comme qualifié, aucune suppression.
Sortie : une ligne JSON (identifiants et comptes) sur la sortie standard.

`--archive <fichier JSON>` (après les parcours) : ARCHIVE les éditions fictives publiées par le workflow éditorial
(archivage motivé), puis les versions restées publiées des programmes fictifs ; l'historique reste.
"""

from __future__ import annotations

import json
import sys
import uuid
from pathlib import Path

import psycopg

sys.path.insert(0, str(Path(__file__).resolve().parent))
from e2e_learning_setup import (  # noqa: E402
    ADMIN,
    DUE,
    TAG,
    E,
    account,
    approve,
    archive_leftovers,
    module,
    org,
    version,
)
from e2e_media_setup import API, call, must  # noqa: E402

REASON = {"reason": "Fin des parcours éditoriaux fictifs 2.2.6-a"}


def submit(token: str, kind: str, entity: str) -> None:
    must(call("POST", f"{E}/{kind}/{entity}/submit", token), 200)


def lesson(author: str, mod: str, position: int) -> str:
    body = {"code": f"e2e_{uuid.uuid4().hex[:8]}", "position": position}
    return str(must(call("POST", f"{E}/modules/{mod}/lessons", author, body), 201)["id"])


def cite(author: str, version_id: str, *references: str) -> None:
    """Remplace les sources citées d'un brouillon (If-Match relu juste avant)."""
    status, headers, _ = call_with_headers("GET", f"{E}/lesson-versions/{version_id}", author)
    if status != 200:
        raise SystemExit(f"Échec de préparation : lecture de la version {status}")
    body = {"references": [{"reference_id": r, "locator": "p. 1 (fictif)"} for r in references]}
    status, _, data = call_with_headers(
        "PUT", f"{E}/lesson-versions/{version_id}/sources", author, body, {"If-Match": headers.get("etag", "")}
    )
    if status != 200:
        raise SystemExit(f"Échec de préparation : sources HTTP {status} {data.get('code', '')}")


def call_with_headers(
    method: str, path: str, token: str, body: object = None, extra: dict | None = None
) -> tuple[int, dict, dict]:
    import urllib.error
    import urllib.request

    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(f"{API}{path}", data=data, method=method)  # noqa: S310 - adresse interne fixe
    req.add_header("Authorization", f"Bearer {token}")
    req.add_header("Accept", "application/json")
    if data is not None:
        req.add_header("Content-Type", "application/json")
    for k, v in (extra or {}).items():
        req.add_header(k, v)
    try:
        with urllib.request.urlopen(req, timeout=30) as r:  # noqa: S310 - adresse interne de la pile de test
            return r.status, {k.lower(): v for k, v in r.headers.items()}, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as exc:
        return exc.code, {k.lower(): v for k, v in exc.headers.items()}, json.loads(exc.read() or b"{}")


def source(token: str, title: str, verify_with: str | None) -> str:
    body = {
        "kind": "guideline",
        "title": f"{title} {TAG}",
        "publisher": "Éditeur fictif de démonstration",
        "publication_year": 2025,
        "url": f"https://exemple.invalid/source-fictive-{TAG}-{uuid.uuid4().hex[:6]}",
    }
    ref = str(must(call("POST", f"{E}/references", token, body), 201)["id"])
    if verify_with:
        must(call("POST", f"{E}/references/{ref}/verify", verify_with), 200)
    return ref


def program(author: str, profession: str, title: str, medical: bool = False) -> str:
    body = {
        "code": f"e2e-{TAG}-{uuid.uuid4().hex[:6]}",
        "profession_id": profession,
        "title": {"fr": f"{title} {TAG}", "en": f"{title} {TAG} (EN)"},
        "summary": {"fr": "Programme de démonstration fictif.", "en": "Fictitious demo program."},
        "level": "beginner",
        "is_medical": medical,
    }
    return str(must(call("POST", f"{E}/programs", author, body), 201)["id"])


def release(author: str, prog: str, mvs: list[str], summary: str) -> str:
    body = {
        "modules": [{"module_version_id": mv, "position": i} for i, mv in enumerate(mvs)],
        "prerequisites": [],
        "change_summary": summary,
    }
    return str(must(call("POST", f"{E}/programs/{prog}/releases", author, body), 201)["id"])


def aged_session(tag: str, role: str) -> dict:
    """Compte dont la session est INACTIVE depuis plus de 30 minutes : l'API exige une réauthentification
    avant toute action sensible (règle existante, rien n'est assoupli). Le jeton reste dans le fichier de
    préparation, supprimé après les parcours, et figure dans la liste des secrets contrôlés."""
    who = account(tag, role)
    with psycopg.connect(ADMIN, autocommit=True) as c:
        c.execute(
            "UPDATE auth_sessions SET last_seen_at = now() - interval '45 minutes' "
            "WHERE id = (SELECT id FROM auth_sessions WHERE user_id = %s AND revoked_at IS NULL "
            "ORDER BY created_at DESC LIMIT 1)",
            (who["id"],),
        )
    who["session"] = who.pop("_token")
    return who


def archive(path: str) -> int:
    """Retire du catalogue les éditions fictives publiées par ce passage (archivage motivé), puis les versions
    restées publiées des programmes fictifs. Aucune suppression."""
    data = json.loads(Path(path).read_text(encoding="utf-8"))
    who = data["accounts"]["reviewer"]
    token = must(call("POST", "/api/v1/auth/login", body={"email": who["email"], "password": who["password"]}), 200)[
        "session_token"
    ]
    archived = []
    for rel in (data["releases"]["published"], data["releases"]["approved"]):
        status = must(call("GET", f"{E}/releases/{rel}", token), 200)["status"]
        if status == "published":
            must(call("POST", f"{E}/releases/{rel}/archive", token, REASON), 200)
            archived.append(rel)
    count = archive_leftovers({"reviewer": token, "orgReviewer": token})
    closed = close_leftover_drafts(data, token)
    print(json.dumps({"archived": archived, "versions_archived": count, "drafts_closed": closed}))
    return 0


def close_leftover_drafts(data: dict, reviewer: str) -> int:
    """Clôt les éléments fictifs NON publiés de ce passage par le workflow éditorial (jamais de suppression) :
    versions encore en relecture renvoyées en brouillon par le relecteur, puis brouillons abandonnés par
    l'auteur (conservés dans l'historique) ; éditions approuvées non publiées archivées. La file de relecture
    de la base de développement ne s'allonge donc pas d'un passage à l'autre."""
    who = data["accounts"]["author"]
    author = must(call("POST", "/api/v1/auth/login", body={"email": who["email"], "password": who["password"]}), 200)[
        "session_token"
    ]
    closed = 0
    items = [("lesson-versions", v) for v in data["review"].values()] + [
        ("releases", data["releases"]["draft"]),
        ("releases", data["releases"]["medical"]),
    ]
    for kind, entity in items:
        status = must(call("GET", f"{E}/{kind}/{entity}", reviewer), 200)["status"]
        if status == "medical_review":
            must(call("POST", f"{E}/{kind}/{entity}/request-changes", reviewer, {"comment": REASON["reason"]}), 200)
            status = "draft"
        if status == "draft":
            must(call("POST", f"{E}/{kind}/{entity}/abandon", author, REASON), 200)
            closed += 1
        elif status == "approved":
            must(call("POST", f"{E}/{kind}/{entity}/archive", reviewer, REASON), 200)
            closed += 1
    return closed


def main() -> int:
    if len(sys.argv) == 3 and sys.argv[1] == "--archive":
        return archive(sys.argv[2])
    org_a, org_b = org("A"), org("B")
    accounts = {
        "author": account("edition-auteur", "instructor"),
        "reviewer": account("edition-relecteur", "medical_reviewer"),
        "orgReviewer": account("edition-relecteur-a", "medical_reviewer", org_a),
        "authorB": account("edition-auteur-b", "instructor", org_b),
        "learner": account("edition-apprenant", None),
    }
    # Auteur ET relecteur : sert à prouver le refus d'auto-approbation (le second appel renouvelle le mot de passe).
    account("edition-auteur-relecteur", "instructor")
    accounts["authorReviewer"] = account("edition-auteur-relecteur", "medical_reviewer")
    stale = aged_session("edition-relecteur-inactif", "medical_reviewer")

    with psycopg.connect(ADMIN) as c:
        specialty = str(c.execute("SELECT id FROM specialties ORDER BY code LIMIT 1").fetchone()[0])
        profession = str(
            c.execute(
                "SELECT p.id FROM professions p JOIN jurisdictions j ON j.id = p.jurisdiction_id "
                "WHERE j.code = 'INTL' ORDER BY p.code LIMIT 1"
            ).fetchone()[0]
        )
    author, reviewer = accounts["author"]["_token"], accounts["reviewer"]["_token"]
    self_token, org_b_token = accounts["authorReviewer"]["_token"], accounts["authorB"]["_token"]

    sources = {
        "verified": source(author, "Guide fictif vérifié", reviewer),
        "unverified": source(author, "Référence fictive non vérifiée", None),
    }

    # Deux modules approuvés (leçons FR + EN approuvées).
    mods, mvs, lessons = [], [], []
    for i in (1, 2):
        mod = module(author, specialty, f"Édition {i}", None)
        les = lesson(author, mod, 0)
        fr = version(author, les, "fr", f"Leçon fictive {i}")
        en = version(author, les, "en", f"Fictitious lesson {i}")
        for v in (fr, en):
            approve(author, reviewer, "lesson-versions", v)
        items = [{"lesson_id": les, "position": 0, "versions": {"fr": fr, "en": en}}]
        mv = str(must(call("POST", f"{E}/modules/{mod}/versions", author, {"lessons": items}), 201)["id"])
        approve(author, reviewer, "module-versions", mv)
        mods.append(mod)
        mvs.append(mv)
        lessons.append({"lesson": les, "fr": fr, "en": en})

    prog = program(author, profession, "Programme éditorial fictif")
    published = release(author, prog, [mvs[0]], "Édition fictive historique")
    approve(author, reviewer, "releases", published)
    must(call("POST", f"{E}/releases/{published}/publish", reviewer), 200)
    draft = release(author, prog, [mvs[0]], "Brouillon fictif de composition")
    approved = release(author, prog, [mvs[0], mvs[1]], "Édition fictive approuvée")
    approve(author, reviewer, "releases", approved)

    # Versions en relecture (même leçon que la v1 approuvée : comparaison possible).
    def in_review(token: str, les: str, title: str, refs: tuple[str, ...] = ()) -> str:
        v = version(token, les, "fr", title)
        if refs:
            cite(token, v, *refs)
        submit(token, "lesson-versions", v)
        return v

    review = {
        "approvable": in_review(author, lessons[0]["lesson"], "Leçon fictive 1 — révision", (sources["verified"],)),
        "changes": in_review(author, lessons[1]["lesson"], "Leçon fictive 2 — révision"),
        "unverified": in_review(
            author, lesson(author, mods[0], 1), "Leçon fictive 3 — source non vérifiée", (sources["unverified"],)
        ),
        "own": in_review(self_token, lesson(self_token, mods[0], 2), "Leçon fictive 4 — auteur et relecteur"),
    }
    mod_b = module(org_b_token, specialty, "Établissement B", org_b)
    review["orgB"] = in_review(org_b_token, lesson(org_b_token, mod_b, 0), "Leçon fictive de l'établissement B")

    # Programme marqué médical : contenu de démonstration, édition approuvée, publication toujours bloquée.
    # Règle existante d'un programme médical : chaque leçon cite une source active et vérifiée.
    med_mod = module(author, specialty, "Démonstration marquée médicale", None)
    med_les = lesson(author, med_mod, 0)
    med_items = {}
    for loc, title in (
        ("fr", "Leçon de démonstration (aucun contenu clinique)"),
        ("en", "Demo lesson (no clinical content)"),
    ):
        v = version(author, med_les, loc, title)
        cite(author, v, sources["verified"])
        approve(author, reviewer, "lesson-versions", v)
        med_items[loc] = v
    med_mv = str(
        must(
            call(
                "POST",
                f"{E}/modules/{med_mod}/versions",
                author,
                {"lessons": [{"lesson_id": med_les, "position": 0, "versions": med_items}]},
            ),
            201,
        )["id"]
    )
    approve(author, reviewer, "module-versions", med_mv)
    medical_prog = program(author, profession, "Programme marqué médical (blocage)", medical=True)
    medical = release(author, medical_prog, [med_mv], "Édition de démonstration bloquée")
    approve(author, reviewer, "releases", medical)

    for a in accounts.values():
        a.pop("_token", None)
    print(
        json.dumps(
            {
                "tag": TAG,
                "api": API,
                "due": DUE,
                "accounts": {**accounts, "staleReviewer": stale},
                "orgA": org_a,
                "orgB": org_b,
                "sources": sources,
                "program": prog,
                "medicalProgram": medical_prog,
                "modules": mods,
                "moduleVersions": mvs,
                "lessons": lessons,
                "releases": {"published": published, "draft": draft, "approved": approved, "medical": medical},
                "review": review,
            }
        )
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
