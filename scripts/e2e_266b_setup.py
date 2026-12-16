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
import re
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


# ------------------------------------------------------------------------------------- clôture (--archive)
# Marqueurs de provenance des données fictives 2.2.6-b (TOUS exigés, jamais le seul nom d'un compte) :
#   module : code « e2e_<8 hex> », titre « Module fictif — <titre 2.2.6-b> », créé par un compte @example.test ;
#   version : auteur @example.test ; édition : programme « e2e-<6 hex>- » (sinon : référence inattendue, arrêt).
MODULE_TITLES = (
    "Module fictif — Composition 2.2.6-b",
    "Module fictif — Publication 2.2.6-b",
    "Module fictif — Archivage 2.2.6-b",
    "Module fictif — Établissement B 2.2.6-b",
)
FICTIVE_MODULES = """
SELECT m.id::text, m.code, m.title_i18n->>'fr', coalesce(m.organization_id::text, 'globale'), u.email
FROM modules m JOIN users u ON u.id = m.created_by
WHERE m.code ~ '^e2e_[0-9a-f]{8}$' AND m.title_i18n->>'fr' = ANY(%s) AND u.email LIKE '%%@example.test'
"""
MODULE_VERSIONS = """
SELECT mv.id::text, mv.status, coalesce(u.email, '?'), nl_module_version_in_published_release(mv.id),
       coalesce((SELECT json_agg(json_build_object('release', r.id, 'status', r.status, 'program', p.code))
                 FROM program_release_modules prm JOIN program_releases r ON r.id = prm.release_id
                 JOIN programs p ON p.id = r.program_id WHERE prm.module_version_id = mv.id), '[]'::json)
FROM module_versions mv LEFT JOIN users u ON u.id = mv.author_id
WHERE mv.module_id = ANY(%s::uuid[]) ORDER BY mv.created_at
"""
LESSON_VERSIONS = """
SELECT lv.id::text, lv.status, coalesce(u.email, '?'), nl_lesson_version_in_published_release(lv.id),
       coalesce((SELECT json_agg(json_build_object('module_version', mv.id, 'status', mv.status,
                                                   'module', mv.module_id))
                 FROM module_version_lesson_versions x JOIN module_versions mv ON mv.id = x.module_version_id
                 WHERE x.lesson_version_id = lv.id), '[]'::json)
FROM lesson_versions lv JOIN lessons l ON l.id = lv.lesson_id LEFT JOIN users u ON u.id = lv.author_id
WHERE l.module_id = ANY(%s::uuid[]) ORDER BY lv.created_at
"""
RELEASES = """
SELECT DISTINCT r.id::text, r.status, p.code, coalesce(u.email, '?')
FROM program_releases r JOIN programs p ON p.id = r.program_id
LEFT JOIN users u ON u.id = r.author_id
LEFT JOIN program_release_modules prm ON prm.release_id = r.id
WHERE r.id = ANY(%s::uuid[]) OR prm.module_version_id = ANY(%s::uuid[])
"""
# État courant relu juste avant chaque transition (requêtes fixes, paramétrées).
CURRENT = {
    "releases": "SELECT status, false FROM program_releases WHERE id = %s",
    "module-versions": "SELECT status, nl_module_version_in_published_release(id) FROM module_versions WHERE id = %s",
    "lesson-versions": "SELECT status, nl_lesson_version_in_published_release(id) FROM lesson_versions WHERE id = %s",
}
PROGRAM_MARK = re.compile(r"^e2e-[0-9a-f]{6}-")


def inventory(manifest: dict) -> dict:
    """Inventaire en LECTURE SEULE (aucune écriture) des objets fictifs 2.2.6-b : passage courant (manifeste)
    et passages antérieurs reconnus à leurs marqueurs. Aucun mot de passe ni jeton n'y figure."""
    with psycopg.connect(ADMIN) as c:
        c.read_only = True
        mods = c.execute(FICTIVE_MODULES, (list(MODULE_TITLES),)).fetchall()
        mod_ids = [m[0] for m in mods]
        manifest_mods = set(manifest.get("modules", {}).values())
        stray = sorted(manifest_mods - set(mod_ids))  # module du manifeste sans marqueurs : jamais traité
        mvs = c.execute(MODULE_VERSIONS, (mod_ids,)).fetchall()
        lvs = c.execute(LESSON_VERSIONS, (mod_ids,)).fetchall()
        rels = c.execute(RELEASES, (list(manifest.get("releases", {}).values()), [v[0] for v in mvs])).fetchall()
    by_mod = {m[0]: {"code": m[1], "titre": m[2], "portee": m[3], "createur": m[4]} for m in mods}
    origin = lambda mid: "manifeste du passage" if mid in manifest_mods else "passage antérieur (marqueurs)"  # noqa: E731
    items: list[dict] = []
    for r in rels:
        fictive = bool(PROGRAM_MARK.match(r[2] or ""))
        items.append(
            {
                "type": "releases",
                "id": r[0],
                "etat": r[1],
                "auteur": r[3],
                "portee": f"programme {r[2]}",
                "references": [],
                "provenance": "programme e2e-<tag>-" if fictive else "AUCUNE",
                "hors_perimetre": not fictive,
            }
        )
    for v in mvs:
        refs = v[4] or []
        foreign = [x for x in refs if not PROGRAM_MARK.match(x.get("program") or "")]
        items.append(
            {
                "type": "module-versions",
                "id": v[0],
                "etat": v[1],
                "auteur": v[2],
                "publiee_citee": v[3],
                "references": refs,
                "hors_perimetre": bool(foreign),
                "_auteur_fictif": v[2].endswith("@example.test"),
            }
        )
    for v in lvs:
        refs = v[4] or []
        foreign = [x for x in refs if x.get("module") not in by_mod]
        items.append(
            {
                "type": "lesson-versions",
                "id": v[0],
                "etat": v[1],
                "auteur": v[2],
                "publiee_citee": v[3],
                "references": refs,
                "hors_perimetre": bool(foreign),
                "_auteur_fictif": v[2].endswith("@example.test"),
            }
        )
    # Module de rattachement et provenance de chaque version.
    with psycopg.connect(ADMIN) as c:
        c.read_only = True
        owner = dict(
            c.execute(
                "SELECT mv.id::text, mv.module_id::text FROM module_versions mv "
                "WHERE mv.module_id = ANY(%s::uuid[]) UNION ALL "
                "SELECT lv.id::text, l.module_id::text FROM lesson_versions lv "
                "JOIN lessons l ON l.id = lv.lesson_id WHERE l.module_id = ANY(%s::uuid[])",
                (mod_ids, mod_ids),
            ).fetchall()
        )
    for it in items:
        if it["type"] == "releases":
            continue
        mid = owner.get(it["id"])
        m = by_mod.get(mid or "", {})
        it["portee"] = m.get("portee", "?")
        it["provenance"] = f"{origin(mid)} : module {m.get('code')} « {m.get('titre')} » créé par {m.get('createur')}"
        if not it.pop("_auteur_fictif"):
            it["hors_perimetre"] = True
            it["provenance"] += " ; AUTEUR NON FICTIF"
    return {"modules": len(mod_ids), "modules_sans_marqueurs": stray, "objets": items}


def transition(kind: str, item: dict, author: str, reviewer: str) -> tuple[str, str]:
    """Clôture par le workflow officiel ; un refus n'est JAMAIS contourné. Rend (résultat, détail)."""
    status = item["etat"]
    if status == "archived":
        return "deja_archive", "aucune transition (idempotence)"
    if item.get("publiee_citee"):
        return "protege", "citée par une édition publiée : non archivée"
    if status == "medical_review":
        r = call("POST", f"{E}/{kind}/{item['id']}/request-changes", reviewer, {"comment": REASON["reason"]})
        if r[0] != 200:
            return "refus", f"request-changes HTTP {r[0]} {r[1].get('code', '')}"
        status = "draft"
    verb, who = ("abandon", author) if status == "draft" else ("archive", reviewer)
    if status not in ("draft", "approved", "published"):
        return "refus", f"état {status} sans transition de clôture"
    r = call("POST", f"{E}/{kind}/{item['id']}/{verb}", who, REASON)
    if r[0] == 200:
        return ("abandonne" if verb == "abandon" else "archive"), f"{status} → archived"
    return "refus", f"{verb} HTTP {r[0]} {r[1].get('code', '')}"


def archive(path: str) -> int:
    """Après les parcours : inventaire en lecture seule, PUIS clôture par le workflow dans l'ordre des
    dépendances (éditions, versions de module, versions de leçon). Aucune suppression ; historique conservé ;
    exécution répétable (un objet déjà archivé n'est pas retouché). Objet hors périmètre ou référence
    inattendue : aucun traitement de cet objet, rapport."""
    data = json.loads(Path(path).read_text(encoding="utf-8"))
    reviewer, author = login(data["accounts"]["reviewer"]), login(data["accounts"]["author"])
    author_b = login(data["accounts"]["authorB"])
    inv = inventory(data)
    org_b = None
    with psycopg.connect(ADMIN) as c:
        c.read_only = True
        row = c.execute(
            "SELECT organization_id::text FROM modules WHERE id = %s", (data["modules"]["orgB"],)
        ).fetchone()
        org_b = row[0] if row else None
    report: dict = {"inventaire": [], "resultats": {}, "hors_perimetre": [], "refus": [], "protege": []}
    for it in inv["objets"]:
        report["inventaire"].append(
            {k: it[k] for k in ("type", "id", "auteur", "portee", "etat", "references", "provenance")}
        )
    for kind in ("releases", "module-versions", "lesson-versions"):
        for it in [x for x in inv["objets"] if x["type"] == kind]:
            if it["hors_perimetre"]:
                report["hors_perimetre"].append({"type": kind, "id": it["id"], "provenance": it["provenance"]})
                continue
            # État relu juste avant la transition (une clôture précédente a pu le changer).
            with psycopg.connect(ADMIN) as c:
                c.read_only = True
                row = c.execute(CURRENT[kind], (it["id"],)).fetchone()
            it["etat"] = row[0]
            it["publiee_citee"] = bool(row[1])
            owner = author_b if org_b and it.get("portee") == org_b else author
            outcome, detail = transition(kind, it, owner, reviewer)
            report["resultats"].setdefault(outcome, 0)
            report["resultats"][outcome] += 1
            if outcome == "refus":
                report["refus"].append({"type": kind, "id": it["id"], "detail": detail})
            if outcome == "protege":
                report["protege"].append({"type": kind, "id": it["id"], "detail": detail})
    closed = sum(report["resultats"].get(k, 0) for k in ("archive", "abandonne"))
    print(
        json.dumps(
            {"closed": closed, **report, "modules_sans_marqueurs": inv["modules_sans_marqueurs"]}, ensure_ascii=False
        )
    )
    return 0 if not report["refus"] and not report["hors_perimetre"] and not inv["modules_sans_marqueurs"] else 3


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
