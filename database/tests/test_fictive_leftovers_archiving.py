"""2.2.4 — archivage des contenus fictifs de parcours : les versions INDÉPENDANTES restent protégées.

Les versions de modules et de leçons sont indépendantes des programmes (0006, ADR-0010) : une même
version peut être citée par les éditions de plusieurs programmes. L'archivage de fin de passage
(scripts/e2e_learning_setup.py, requête LEFTOVERS) ne doit donc jamais retenir une version encore citée
par une édition publiée d'un AUTRE programme ; et l'archivage d'une édition ne modifie ni les versions
qu'elle cite ni les éditions figées qui les citent aussi.

Vérifié sur PostgreSQL réel, avec la requête exacte du script (lue dans le fichier, non recopiée).
"""

from __future__ import annotations

import ast
from pathlib import Path

import pytest
from conftest import Db
from editorial import EditorialV2
from test_program_versions import World

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "e2e_learning_setup.py"


def _script_constant(name: str) -> str:
    """Valeur littérale d'une constante du script (évite de l'importer : il exige l'environnement e2e)."""
    tree = ast.parse(SCRIPT.read_text(encoding="utf-8"))
    for node in tree.body:
        if isinstance(node, ast.Assign) and any(isinstance(t, ast.Name) and t.id == name for t in node.targets):
            value = ast.literal_eval(node.value)
            assert isinstance(value, str)
            return value
    raise AssertionError(f"{name} absent de {SCRIPT}")


LEFTOVERS = _script_constant("LEFTOVERS")
STALE_RELEASES = _script_constant("STALE_RELEASES")


def _rows(db: Db, sql: str) -> set[str]:
    out = db.sql(f"SELECT string_agg(r::text, ';') FROM ({sql}) AS r")
    return set(out.split(";")) if out else set()


@pytest.fixture
def shared(db: Db):
    """Deux programmes publiés citant la MÊME version de module (et donc les mêmes versions de leçon).

    Le premier porte un code de programme fictif de parcours (« e2e-<tag>- ») ; le second est un
    programme ordinaire qui doit rester intact.
    """
    w, ed = World(db), EditorialV2(db)
    a, r = w.user("instructor"), w.user("medical_reviewer")
    fictive, other = w.program(medical=False), w.program(medical=False)
    db.sql(f"UPDATE programs SET code = 'e2e-abc123-{fictive[:8]}' WHERE id = '{fictive}'")
    module, (lesson,) = w.module()
    fr = ed.approved_version(lesson, a, r, "fr")
    en = ed.approved_version(lesson, a, r, "en")
    mv = ed.approved_module_version(module, a, r, [(lesson, {"fr": fr, "en": en})])
    rel_fictive = ed.release_v2(fictive, a, [(module, mv)])
    ed.publish_release(rel_fictive, a, r)
    rel_other = ed.release_v2(other, a, [(module, mv)])
    ed.publish_release(rel_other, a, r)
    return {
        "ed": ed,
        "reviewer": r,
        "fictive": fictive,
        "other": other,
        "rel_fictive": rel_fictive,
        "rel_other": rel_other,
        "mv": mv,
        "fr": fr,
        "en": en,
    }


def test_published_fictive_release_is_found_and_shared_versions_are_kept(db, shared):
    s = shared
    assert _rows(db, STALE_RELEASES) >= {f"({s['rel_fictive']},f)"}
    assert s["rel_other"] not in ";".join(_rows(db, STALE_RELEASES))
    # Édition fictive encore publiée : aucune de ses versions n'est retenue.
    assert not {x for x in _rows(db, LEFTOVERS) if s["mv"] in x or s["fr"] in x or s["en"] in x}


def test_archiving_the_fictive_release_never_touches_versions_cited_elsewhere(db, shared):
    s, ed = shared, shared["ed"]
    ed.set_status("program_releases", s["rel_fictive"], "archived", s["reviewer"])
    # L'archivage de l'édition ne modifie ni les versions citées ni l'autre édition (figée, publiée).
    assert ed.status("program_releases", s["rel_fictive"]) == "archived"
    assert ed.status("programs", s["fictive"]) == "archived"
    assert ed.status("program_releases", s["rel_other"]) == "published"
    assert ed.status("programs", s["other"]) == "published"
    for table, entity in (("module_versions", s["mv"]), ("lesson_versions", s["fr"]), ("lesson_versions", s["en"])):
        assert ed.status(table, entity) == "published"
    # Programme fictif archivé, mais versions encore citées par l'édition publiée de l'autre programme :
    # la requête de l'archivage de fin de passage ne les retient PAS.
    assert not {x for x in _rows(db, LEFTOVERS) if s["mv"] in x or s["fr"] in x or s["en"] in x}
    # Et la base refuserait de toute façon leur archivage (protection 0006, nl:in_use).
    assert "archivage refusé" in ed.fails(
        s["reviewer"], f"UPDATE module_versions SET status = 'archived' WHERE id = '{s['mv']}'"
    )
    assert "archivage refusé" in ed.fails(
        s["reviewer"], f"UPDATE lesson_versions SET status = 'archived' WHERE id = '{s['fr']}'"
    )


def test_versions_are_retained_only_once_no_published_release_cites_them(db, shared):
    s, ed = shared, shared["ed"]
    ed.set_status("program_releases", s["rel_fictive"], "archived", s["reviewer"])
    ed.set_status("program_releases", s["rel_other"], "archived", s["reviewer"])
    found = _rows(db, LEFTOVERS)
    assert f"(module-versions,{s['mv']},f)" in found
    assert {f"(lesson-versions,{s['fr']},f)", f"(lesson-versions,{s['en']},f)"} <= found


def test_ordinary_programs_are_never_selected(db):
    w, ed = World(db), EditorialV2(db)
    a, r = w.user("instructor"), w.user("medical_reviewer")
    program = w.program(medical=False)
    module, (lesson,) = w.module()
    fr = ed.approved_version(lesson, a, r, "fr")
    mv = ed.approved_module_version(module, a, r, [(lesson, {"fr": fr})])
    rel = ed.release_v2(program, a, [(module, mv)])
    ed.publish_release(rel, a, r)
    ed.set_status("program_releases", rel, "archived", r)
    assert not {x for x in _rows(db, LEFTOVERS) if mv in x or fr in x}
    assert rel not in ";".join(_rows(db, STALE_RELEASES))
