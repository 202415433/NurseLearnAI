"""Préparation des parcours Playwright du parcours apprenant (2.2.4, sous-lot D). Données ENTIÈREMENT FICTIVES.

Exécuté par scripts/validate-phase2.2.4.ps1 et par le job CI des parcours (conteneur python:3.12-slim relié
au réseau Docker de la pile ; jamais en production). Crée, par le workflow éditorial RÉEL de l'API :
  - un établissement fictif A (et B pour les refus) et des comptes `@example.test` STABLES (inscrits une
    seule fois ; mot de passe aléatoire renouvelé à chaque passage, jamais affiché ni journalisé) ;
  - des médias réellement téléversés puis analysés par le worker et ClamAV (image, vidéo MP4 H.264 avec
    sous-titres WebVTT, PDF), rattachés aux brouillons puis figés par la publication ;
  - un programme PUBLIC gratuit, NON MÉDICAL, à deux modules (le second exige le premier), FR et EN ;
  - un programme PRIVÉ de l'établissement A, à une leçon, avec une image de l'établissement.
Aucun contenu médical : textes de démonstration sans portée clinique. Aucune suppression.
Sortie : une ligne JSON (identifiants et comptes) sur la sortie standard.

`--archive-leftovers` (avant la non-régression) : archive les versions restées publiées des passages
terminés (programmes fictifs archivés), sans fichier.
`--archive <fichier JSON>` (après les parcours) : ARCHIVE les deux éditions fictives par le workflow
éditorial (relecteurs fictifs) ; elles quittent le catalogue, l'historique et les inscriptions restent.
"""

from __future__ import annotations

import json
import os
import secrets
import sys
import time
import uuid
from datetime import date, timedelta
from pathlib import Path

import psycopg

sys.path.insert(0, str(Path(__file__).resolve().parent))
from e2e_media_setup import FIXTURES, call, fixtures, must, png, upload  # noqa: E402

ADMIN = os.environ["ADMIN_DSN"]
TAG = uuid.uuid4().hex[:6]
E = "/api/v1/editorial"
DUE = (date.today() + timedelta(days=365)).isoformat()


def org(name: str) -> str:
    """Établissement fictif STABLE (réutilisé d'un passage à l'autre)."""
    slug = f"e2e-parcours-{name.lower()}"
    with psycopg.connect(ADMIN, autocommit=True) as c:
        row = c.execute("SELECT id FROM organizations WHERE slug = %s", (slug,)).fetchone()
        if row:
            return str(row[0])
        return str(
            c.execute(
                "INSERT INTO organizations (slug, name, kind) VALUES (%s, %s, 'school') RETURNING id",
                (slug, f"Établissement fictif parcours {name}"),
            ).fetchone()[0]
        )


def account(tag: str, role: str | None, organization: str | None = None) -> dict:
    """Compte fictif STABLE (voir e2e_media_setup.account) ; rôle global ou d'établissement."""
    from app.core.security import hash_password

    email = f"e2e-parcours-{tag}@example.test"
    password = f"E2e-{secrets.token_urlsafe(18)}"
    with psycopg.connect(ADMIN, autocommit=True) as c:
        exists = c.execute("SELECT 1 FROM users WHERE email = %s", (email,)).fetchone()
    if not exists:
        must(
            call(
                "POST",
                "/api/v1/auth/register",
                body={
                    "email": email,
                    "password": password,
                    "display_name": f"Apprenant fictif {tag}",
                    "locale": "fr",
                    "adult_attestation": True,
                    "accept_terms": True,
                    "accept_privacy": True,
                },
            ),
            202,
        )
    with psycopg.connect(ADMIN, autocommit=True) as c:
        c.execute(
            "UPDATE users SET status = 'active', email_verified_at = coalesce(email_verified_at, now()), "
            "password_hash = %s, failed_login_count = 0, locked_until = NULL WHERE email = %s",
            (hash_password(password), email),
        )
        user_id = str(c.execute("SELECT id FROM users WHERE email = %s", (email,)).fetchone()[0])
        if (
            role
            and not c.execute(
                "SELECT 1 FROM user_roles ur JOIN roles r ON r.id = ur.role_id WHERE ur.user_id = %s AND r.code = %s "
                "AND ur.organization_id IS NOT DISTINCT FROM %s",
                (user_id, role, organization),
            ).fetchone()
        ):
            with c.transaction():
                c.execute("SELECT set_config('nl.role_grant_bypass', 'on', true)")
                c.execute(
                    "INSERT INTO user_roles (user_id, role_id, organization_id) "
                    "SELECT %s, id, %s FROM roles WHERE code = %s",
                    (user_id, organization, role),
                )
    token = must(call("POST", "/api/v1/auth/login", body={"email": email, "password": password}), 200)["session_token"]
    return {"email": email, "password": password, "id": user_id, "_token": token}


def clean(token: str, media_id: str, timeout: float = 240) -> None:
    """Attend le verdict du worker (ClamAV réel en CI) : seul l'état « clean » est accepté."""
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        state = must(call("GET", f"{E}/media/{media_id}", token), 200)["state"]
        if state == "clean":
            return
        if state in ("infected", "scan_failed", "revoked"):
            raise SystemExit(f"Échec de préparation : média fictif {state}")
        time.sleep(1)
    raise SystemExit("Échec de préparation : analyse antivirus non terminée")


def blocks(prefix: str, n: int = 6) -> dict:
    items = [{"id": "intro", "type": "heading", "level": 2, "text": f"{prefix} — démonstration fictive"}]
    items += [
        {"id": f"p{i}", "type": "paragraph", "text": f"Paragraphe fictif {i} : démonstration sans portée clinique."}
        for i in range(1, n)
    ]
    items.append({"id": "points", "type": "key_points", "items": ["Point fictif A", "Point fictif B"]})
    return {"schema": "blocks/v1", "blocks": items}


def version(token: str, lesson: str, locale: str, title: str) -> str:
    body = {"locale": locale, "title": title, "body": blocks(title)}
    return str(must(call("POST", f"{E}/lessons/{lesson}/versions", token, body), 201)["id"])


def approve(author: str, reviewer: str, kind: str, entity: str) -> None:
    must(call("POST", f"{E}/{kind}/{entity}/submit", author), 200)
    payload = {"next_review_due": DUE} if kind == "lesson-versions" else {}
    must(call("POST", f"{E}/{kind}/{entity}/approve", reviewer, payload), 200)


def module(author: str, specialty: str, title: str, organization: str | None) -> str:
    body: dict = {
        "code": f"e2e_{uuid.uuid4().hex[:8]}",
        "specialty_id": specialty,
        "level": "beginner",
        "title": {"fr": f"Module fictif — {title}", "en": f"Fictitious module — {title}"},
    }
    if organization:
        body |= {"organization_id": organization, "access_tier": "organization"}
    return str(must(call("POST", f"{E}/modules", author, body), 201)["id"])


def course(
    author: str,
    reviewer: str,
    specialty: str,
    profession: str,
    plan: list[list[tuple[str, list[str]]]],
    organization: str | None = None,
    title: str = "Programme fictif",
) -> dict:
    """plan : modules → leçons (titre, médias à rattacher) ; FR et EN pour chaque leçon."""
    body: dict = {
        "code": f"e2e-{TAG}-{uuid.uuid4().hex[:6]}",
        "profession_id": profession,
        "title": {"fr": f"{title} {TAG}", "en": f"{title} {TAG} (EN)"},
        "summary": {
            "fr": "Programme de démonstration fictif, non médical.",
            "en": "Fictitious, non-medical demo program.",
        },
        "level": "beginner",
        "is_medical": False,
    }
    if organization:
        body |= {"organization_id": organization, "access_tier": "organization"}
    program = must(call("POST", f"{E}/programs", author, body), 201)["id"]
    built = []
    for i, lessons in enumerate(plan):
        mod = module(author, specialty, f"{title} M{i + 1}", organization)
        items, out = [], []
        for pos, (ltitle, media) in enumerate(lessons):
            code = {"code": f"e2e_{uuid.uuid4().hex[:8]}", "position": pos}
            les = must(call("POST", f"{E}/modules/{mod}/lessons", author, code), 201)["id"]
            fr = version(author, les, "fr", f"Leçon fictive — {ltitle}")
            en = version(author, les, "en", f"Fictitious lesson — {ltitle}")
            for m in media:
                for v in (fr, en):
                    must(call("PUT", f"{E}/lesson-versions/{v}/media/{m}", author), 200, 201)
            for v in (fr, en):
                approve(author, reviewer, "lesson-versions", v)
            items.append({"lesson_id": les, "position": pos, "versions": {"fr": fr, "en": en}})
            out.append({"lesson": les, "fr": fr, "en": en, "title": ltitle})
        mv = must(call("POST", f"{E}/modules/{mod}/versions", author, {"lessons": items}), 201)["id"]
        approve(author, reviewer, "module-versions", mv)
        built.append({"module": mod, "module_version": mv, "lessons": out})
    prereq = [{"module_id": built[1]["module"], "requires": built[0]["module"]}] if len(built) > 1 else []
    release = must(
        call(
            "POST",
            f"{E}/programs/{program}/releases",
            author,
            {
                "modules": [{"module_version_id": b["module_version"], "position": i} for i, b in enumerate(built)],
                "prerequisites": prereq,
                "change_summary": "Édition fictive de démonstration (parcours apprenant)",
            },
        ),
        201,
    )["id"]
    approve(author, reviewer, "releases", release)
    must(call("POST", f"{E}/releases/{release}/publish", reviewer), 200)
    return {"program": program, "release": release, "modules": built}


# Versions encore « publiées » des programmes fictifs de parcours dont plus aucune édition n'est publiée
# (archiver une édition laisse ses versions de modules et de leçons publiées, par conception de 0006) :
# passages courants ET antérieurs, programmes reconnus à leur code « e2e-<tag>- » et à leur statut archivé.
# Les versions sont INDÉPENDANTES des programmes (0006) : une version encore citée par une édition
# publiée, de n'importe quel programme, n'est jamais retenue (la base refuserait d'ailleurs son
# archivage, nl:in_use). Test : database/tests/test_fictive_leftovers_archiving.py.
LEFTOVERS = """
SELECT DISTINCT k, v, p.organization_id IS NOT NULL
FROM programs p
JOIN program_releases r ON r.program_id = p.id
CROSS JOIN LATERAL (
    SELECT 'module-versions', mv.id FROM program_release_modules prm
    JOIN module_versions mv ON mv.id = prm.module_version_id
    WHERE prm.release_id = r.id AND mv.status = 'published'
      AND NOT nl_module_version_in_published_release(mv.id)
    UNION ALL
    SELECT 'lesson-versions', lv.id FROM nl_release_lessons(r.id) x
    JOIN lesson_versions lv ON lv.id = x.lesson_version_id
    WHERE lv.status = 'published' AND NOT nl_lesson_version_in_published_release(lv.id)
) AS t(k, v)
WHERE p.code ~ '^e2e-[0-9a-f]{6}-' AND p.status = 'archived'
  AND NOT EXISTS (SELECT 1 FROM program_releases o WHERE o.program_id = p.id AND o.status = 'published')
ORDER BY 1, 2
"""


REASON = {"reason": "Fin des parcours fictifs 2.2.4"}


STALE_RELEASES = """
SELECT r.id, p.organization_id IS NOT NULL FROM program_releases r JOIN programs p ON p.id = r.program_id
WHERE p.code ~ '^e2e-[0-9a-f]{6}-' AND r.status = 'published' ORDER BY r.created_at
"""


def archive(path: str) -> int:
    """Retire du catalogue les contenus fictifs d'un passage, par le workflow éditorial (archivage motivé,
    jamais de suppression) : les deux éditions, puis les versions de modules et de leçons restées publiées."""
    data = json.loads(Path(path).read_text(encoding="utf-8"))
    tokens = {}
    for key in ("reviewer", "orgReviewer"):
        who = data["accounts"][key]
        tokens[key] = must(
            call("POST", "/api/v1/auth/login", body={"email": who["email"], "password": who["password"]}), 200
        )["session_token"]
    for course_key, reviewer_key in (("public", "reviewer"), ("private", "orgReviewer")):
        release = data[course_key]["release"]
        must(call("POST", f"{E}/releases/{release}/archive", tokens[reviewer_key], REASON), 200, 409)
    count = archive_leftovers(tokens)
    print(json.dumps({"archived": [data["public"]["release"], data["private"]["release"]], "versions_archived": count}))
    return 0


def archive_leftovers(tokens: dict | None = None) -> int:
    """Archive (workflow éditorial, relecteurs fictifs) les versions restées publiées des passages terminés.

    Sans jetons (mode « --archive-leftovers », avant la non-régression) : les relecteurs fictifs STABLES
    reçoivent un nouveau mot de passe aléatoire, comme à chaque préparation, puis se connectent.
    """
    if tokens is None:
        tokens = {
            "reviewer": account("relecteur", "medical_reviewer")["_token"],
            "orgReviewer": account("relecteur-etab-a", "medical_reviewer", org("A"))["_token"],
        }
    with psycopg.connect(ADMIN) as c:
        # Éditions fictives encore publiées (passage interrompu avant son archivage).
        stale = c.execute(STALE_RELEASES).fetchall()
    for release, private in stale:
        token = tokens["orgReviewer" if private else "reviewer"]
        must(call("POST", f"{E}/releases/{release}/archive", token, REASON), 200)
    with psycopg.connect(ADMIN) as c:
        leftovers = c.execute(LEFTOVERS).fetchall()
    for kind, entity, private in leftovers:
        token = tokens["orgReviewer" if private else "reviewer"]
        must(call("POST", f"{E}/{kind}/{entity}/archive", token, REASON), 200)
    return len(stale) + len(leftovers)


def main() -> int:
    if len(sys.argv) == 3 and sys.argv[1] == "--archive":
        return archive(sys.argv[2])
    if len(sys.argv) == 2 and sys.argv[1] == "--archive-leftovers":
        print(json.dumps({"versions_archived": archive_leftovers()}))
        return 0
    fixtures()
    org_a, org_b = org("A"), org("B")
    accounts = {
        "author": account("auteur", "instructor"),
        "reviewer": account("relecteur", "medical_reviewer"),
        "orgAuthor": account("auteur-etab-a", "instructor", org_a),
        "orgReviewer": account("relecteur-etab-a", "medical_reviewer", org_a),
        "manager": account("responsable-a", "org_admin", org_a),
        "managerB": account("responsable-b", "org_admin", org_b),
        "learner": account("apprenant", None),
        "learner2": account("apprenant2", None),
        "member": account("membre-a", "student", org_a),
        "member2": account("membre-a2", "student", org_a),
        "memberB": account("membre-b", "student", org_b),
    }
    with psycopg.connect(ADMIN) as c:
        specialty = str(c.execute("SELECT id FROM specialties ORDER BY code LIMIT 1").fetchone()[0])
        profession = str(
            c.execute(
                "SELECT p.id FROM professions p JOIN jurisdictions j ON j.id = p.jurisdiction_id "
                "WHERE j.code = 'INTL' ORDER BY p.code LIMIT 1"
            ).fetchone()[0]
        )
    author, reviewer = accounts["author"]["_token"], accounts["reviewer"]["_token"]
    files = {
        "image": ("image", "image/png", (FIXTURES / "schema-fictif.png").read_bytes(), "Schéma fictif.png"),
        "video": ("video", "video/mp4", (FIXTURES / "video-fictive.mp4").read_bytes(), "Vidéo fictive.mp4"),
        "pdf": ("document", "application/pdf", (FIXTURES / "fiche-fictive.pdf").read_bytes(), "Fiche fictive.pdf"),
    }
    media = {}
    for key, (kind, mime, data, name) in files.items():
        alt = {"fr": "Schéma fictif de démonstration", "en": "Fictitious demo diagram"}
        extra = {"alt_text": alt} if kind == "image" else {}
        media[key] = upload(author, kind, mime, data, f"{name} {TAG}", **extra)
    media["captions"] = upload(
        author,
        "captions",
        "text/vtt",
        (FIXTURES / "sous-titres-fictifs.vtt").read_bytes(),
        f"Sous-titres fictifs {TAG}.vtt",
        captions_for=media["video"],
    )
    for m in media.values():
        clean(author, m)
    org_image = upload(
        accounts["orgAuthor"]["_token"],
        "image",
        "image/png",
        png((240, 160), (120, 60, 160)),
        f"Image fictive établissement A {TAG}.png",
        organization_id=org_a,
        alt_text={"fr": "Image fictive A", "en": "Fictitious image A"},
    )
    org_token = accounts["orgAuthor"]["_token"]
    org_video = upload(
        org_token,
        "video",
        "video/mp4",
        files["video"][2],
        f"Vidéo fictive établissement A {TAG}.mp4",
        organization_id=org_a,
    )
    org_captions = upload(
        org_token,
        "captions",
        "text/vtt",
        (FIXTURES / "sous-titres-fictifs.vtt").read_bytes(),
        f"Sous-titres fictifs A {TAG}.vtt",
        captions_for=org_video,
        organization_id=org_a,
    )
    for m in (org_image, org_video, org_captions):
        clean(org_token, m)

    public = course(
        author,
        reviewer,
        specialty,
        profession,
        [
            [("Médias protégés", [media["image"], media["video"], media["pdf"]]), ("Texte seul", [])],
            [("Module verrouillé", [])],
        ],
        title="Programme public fictif",
    )
    private = course(
        accounts["orgAuthor"]["_token"],
        accounts["orgReviewer"]["_token"],
        specialty,
        profession,
        [[("Établissement A", [org_image]), ("Vidéo de l'établissement", [org_video])]],
        organization=org_a,
        title="Programme privé fictif",
    )
    for a in accounts.values():
        a.pop("_token")
    print(
        json.dumps(
            {
                "tag": TAG,
                "accounts": accounts,
                "orgA": org_a,
                "orgB": org_b,
                "public": public,
                "private": private,
                "media": {**media, "orgImage": org_image, "orgVideo": org_video, "orgCaptions": org_captions},
            }
        )
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
