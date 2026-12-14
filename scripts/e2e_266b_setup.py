"""Préparation des parcours Playwright de la phase 2.2.6-b (composition des versions de module, archivage et
abandon). Données ENTIÈREMENT FICTIVES et non médicales, créées par le workflow éditorial RÉEL de l'API.

Exécuté par scripts/validate-phase2.2.6b.ps1 (conteneur relié au réseau Docker de la pile ; jamais en
production). Crée :
  - des comptes `@example.test` STABLES (mot de passe aléatoire renouvelé à chaque passage, jamais affiché) :
    auteur, co-auteur, relecteur, apprenant, auteur de l'établissement B, auteur à session inactive ;
  - un module « composition » : trois leçons, versions FR/EN approuvées, dont deux versions propres à deux
    juridictions spécifiques différentes (avertissement de mélange) et une version approuvée (recopie, lecture
    seule) ;
  - un module de l'établissement B avec un brouillon (isolation) ;
  - un programme NON MÉDICAL : une édition publiée (archivage motivé), une édition brouillon citant une version
    de module approuvée destinée à être archivée (avertissement) ;
  - une version de leçon approuvée non citée (archivage depuis la relecture).
Aucune suppression. Sortie : une ligne JSON sur la sortie standard.

`--archive <fichier JSON>` (après les parcours) : archive l'édition fictive restée publiée et abandonne ou
archive les éléments fictifs non publiés de ce passage (workflow éditorial, historique conservé).
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

import psycopg

sys.path.insert(0, str(Path(__file__).resolve().parent))
from e2e_editorial_setup import aged_session, lesson, program, release  # noqa: E402
from e2e_learning_setup import ADMIN, DUE, TAG, E, account, approve, module, org, version  # noqa: E402
from e2e_media_setup import API, call, must  # noqa: E402

REASON = {"reason": "Fin des parcours fictifs 2.2.6-b"}


def jur_version(token: str, les: str, title: str, jurisdiction: str) -> str:
    body = {
        "locale": "fr",
        "title": title,
        "jurisdiction_id": jurisdiction,
        "body": {"schema": "blocks/v1", "blocks": [{"id": "p1", "type": "paragraph", "text": f"{title} (fictif)"}]},
    }
    return str(must(call("POST", f"{E}/lessons/{les}/versions", token, body), 201)["id"])


def login(who: dict) -> str:
    return must(call("POST", "/api/v1/auth/login", body={"email": who["email"], "password": who["password"]}), 200)[
        "session_token"
    ]


def close(kind: str, entity: str, author: str, reviewer: str) -> bool:
    """Clôt un élément fictif par le workflow (abandon d'un brouillon, archivage d'un élément approuvé ou publié)."""
    got = call("GET", f"{E}/{kind}/{entity}", reviewer)
    if got[0] != 200:
        got = call("GET", f"{E}/{kind}/{entity}", author)
    if got[0] != 200:
        return False
    status = got[1].get("status")
    if status == "medical_review":
        must(call("POST", f"{E}/{kind}/{entity}/request-changes", reviewer, {"comment": REASON["reason"]}), 200)
        status = "draft"
    if status == "draft":
        return call("POST", f"{E}/{kind}/{entity}/abandon", author, REASON)[0] == 200
    if status in ("approved", "published"):
        return call("POST", f"{E}/{kind}/{entity}/archive", reviewer, REASON)[0] == 200
    return False


def archive(path: str) -> int:
    """Après les parcours : éditions d'abord (publiée puis brouillon), puis TOUTES les versions des modules fictifs
    de ce passage (y compris les brouillons créés par les parcours). Aucune suppression ; historique conservé."""
    data = json.loads(Path(path).read_text(encoding="utf-8"))
    reviewer, author = login(data["accounts"]["reviewer"]), login(data["accounts"]["author"])
    author_b = login(data["accounts"]["authorB"])
    closed = sum(close("releases", r, author, reviewer) for r in data["releases"].values())
    for key, mod in data["modules"].items():
        owner = author_b if key == "orgB" else author
        got = call("GET", f"{E}/modules/{mod}", owner)
        if got[0] != 200:
            continue
        for v in got[1].get("versions", []):
            closed += close("module-versions", v["id"], owner, reviewer)
    closed += close("lesson-versions", data["lessonVersions"]["toArchive"], author, reviewer)
    print(json.dumps({"closed": closed}))
    return 0


def main() -> int:
    if len(sys.argv) == 3 and sys.argv[1] == "--archive":
        return archive(sys.argv[2])
    org_a, org_b = org("A"), org("B")
    accounts = {
        "author": account("266b-auteur", "instructor"),
        "author2": account("266b-coauteur", "instructor"),
        "reviewer": account("266b-relecteur", "medical_reviewer"),
        "learner": account("266b-apprenant", None),
        "authorB": account("266b-auteur-b", "instructor", org_b),
        "authorA": account("266b-auteur-a", "instructor", org_a),
    }
    stale = aged_session("266b-auteur-inactif", "instructor")
    with psycopg.connect(ADMIN) as c:
        specialty = str(c.execute("SELECT id FROM specialties ORDER BY code LIMIT 1").fetchone()[0])
        profession = str(
            c.execute(
                "SELECT p.id FROM professions p JOIN jurisdictions j ON j.id = p.jurisdiction_id "
                "WHERE j.code = 'INTL' ORDER BY p.code LIMIT 1"
            ).fetchone()[0]
        )
        jurs = [
            (str(r[0]), r[1])
            for r in c.execute(
                "SELECT id, code FROM jurisdictions WHERE code <> 'INTL' AND is_active ORDER BY code LIMIT 2"
            ).fetchall()
        ]
    if len(jurs) < 2:
        raise SystemExit("Échec de préparation : deux juridictions spécifiques actives sont nécessaires")
    author, reviewer = accounts["author"]["_token"], accounts["reviewer"]["_token"]

    # Module de composition : L1 (FR + EN, sans juridiction), L2 et L3 (FR propres à deux juridictions).
    mod = module(author, specialty, "Composition 2.2.6-b", None)
    l1, l2, l3 = lesson(author, mod, 0), lesson(author, mod, 1), lesson(author, mod, 2)
    fr1 = version(author, l1, "fr", "Leçon fictive A")
    en1 = version(author, l1, "en", "Fictitious lesson A")
    fr2 = jur_version(author, l2, "Leçon fictive B (juridiction 1)", jurs[0][0])
    fr3 = jur_version(author, l3, "Leçon fictive C (juridiction 2)", jurs[1][0])
    for v in (fr1, en1, fr2, fr3):
        approve(author, reviewer, "lesson-versions", v)
    items = [{"lesson_id": l1, "position": 0, "versions": {"fr": fr1, "en": en1}}]
    mv_ok = str(must(call("POST", f"{E}/modules/{mod}/versions", author, {"lessons": items}), 201)["id"])
    approve(author, reviewer, "module-versions", mv_ok)

    # Version de leçon approuvée non citée : archivage depuis la relecture.
    lv_arch = version(author, l1, "fr", "Leçon fictive A — variante à archiver")
    approve(author, reviewer, "lesson-versions", lv_arch)

    # Programme : édition publiée (module P) et brouillon citant une version approuvée (module Q) à archiver.
    mod_p = module(author, specialty, "Publication 2.2.6-b", None)
    lp = lesson(author, mod_p, 0)
    vp = version(author, lp, "fr", "Leçon fictive publiée")
    approve(author, reviewer, "lesson-versions", vp)
    mv_pub = str(
        must(
            call(
                "POST",
                f"{E}/modules/{mod_p}/versions",
                author,
                {"lessons": [{"lesson_id": lp, "position": 0, "versions": {"fr": vp}}]},
            ),
            201,
        )["id"]
    )
    approve(author, reviewer, "module-versions", mv_pub)
    mod_q = module(author, specialty, "Archivage 2.2.6-b", None)
    lq = lesson(author, mod_q, 0)
    vq = version(author, lq, "fr", "Leçon fictive à retirer")
    approve(author, reviewer, "lesson-versions", vq)
    mv_arch = str(
        must(
            call(
                "POST",
                f"{E}/modules/{mod_q}/versions",
                author,
                {"lessons": [{"lesson_id": lq, "position": 0, "versions": {"fr": vq}}]},
            ),
            201,
        )["id"]
    )
    approve(author, reviewer, "module-versions", mv_arch)
    prog = program(author, profession, "Programme fictif 2.2.6-b")
    published = release(author, prog, [mv_pub], "Édition fictive publiée (2.2.6-b)")
    approve(author, reviewer, "releases", published)
    must(call("POST", f"{E}/releases/{published}/publish", reviewer), 200)
    draft = release(author, prog, [mv_pub, mv_arch], "Brouillon fictif citant une version à archiver")

    # Établissement B : brouillon de version de module (isolation).
    author_b = accounts["authorB"]["_token"]
    mod_b = module(author_b, specialty, "Établissement B 2.2.6-b", org_b)
    mv_b = str(must(call("POST", f"{E}/modules/{mod_b}/versions", author_b, {"lessons": []}), 201)["id"])

    for a in accounts.values():
        a.pop("_token", None)
    print(
        json.dumps(
            {
                "tag": TAG,
                "api": API,
                "due": DUE,
                "accounts": {**accounts, "staleAuthor": stale},
                "jurisdictions": [j[1] for j in jurs],
                "modules": {"composition": mod, "published": mod_p, "archive": mod_q, "orgB": mod_b},
                "lessons": {"a": l1, "b": l2, "c": l3},
                "lessonVersions": {"frA": fr1, "enA": en1, "frB": fr2, "frC": fr3, "toArchive": lv_arch},
                "moduleVersions": {"approved": mv_ok, "published": mv_pub, "toArchive": mv_arch, "orgBDraft": mv_b},
                "program": prog,
                "releases": {"published": published, "draft": draft},
            }
        )
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
