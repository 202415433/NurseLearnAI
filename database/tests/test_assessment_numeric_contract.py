"""Audit 2.3.1 (complémentaire) — contrat numérique d'ADR-0013 au niveau d'une ÉVALUATION entière.

Le test S-23 de `test_assessment_0013.py` vérifie 3 000 cas question par question (poids `p` en centièmes,
fractions d'association `k / n`, seuil `s`). Celui-ci additionne des questions de POIDS DIFFÉRENTS (1 à 200
questions), comme le fera la notation de 2.3.2, et compare les fonctions SQL à une arithmétique rationnelle exacte
(`fractions.Fraction`). Aucun moteur de notation n'est développé ici : seules les fonctions du contrat sont appelées.
"""

from __future__ import annotations

import random
import tempfile
from fractions import Fraction
from pathlib import Path

UNIT = 840  # PPCM de 1 à 8 : fractions d'association exactes


def _quizzes(seed: int, count: int):
    rnd = random.Random(seed)  # noqa: S311 — cas de propriétés, aucun usage cryptographique
    for qz in range(count):
        m = rnd.choice([1, 2, 3, 7, 20, 200]) if qz % 10 else 200
        items = []
        for _ in range(m):
            n = rnd.randint(1, 8)
            items.append((rnd.choice([1, 50, 100, 250, 999999, rnd.randint(1, 999999)]), n, rnd.randint(0, n)))
        yield qz, rnd.randint(1, 10000), items


def test_quiz_level_mixed_weights_and_matching_fractions_exact(db):
    rows, expected = [], {}
    for qz, s, items in _quizzes(2331, 300):
        rows += [f"({qz},{p},{n},{k})" for p, n, k in items]
        ratio = Fraction(sum(p * Fraction(k, n) for p, n, k in items), sum(p for p, _, _ in items))
        expected[qz] = (s, ratio * 10000 >= s, int(ratio * 10000))  # floor : ratio ≥ 0
    exp = ",".join(f"({qz},{s},{str(ok).lower()},{bp})" for qz, (s, ok, bp) in expected.items())
    sql = (
        "WITH q(qz, p, n, k) AS (VALUES " + ",".join(rows) + "), "
        "e(qz, s, ok, bp) AS (VALUES " + exp + "), "
        "t AS (SELECT qz, sum(nl_assessment_question_units(p, n, k)) AS su, "
        "             sum(nl_assessment_question_units(p, n, n)) AS mu FROM q GROUP BY qz) "
        "SELECT count(*) || '|' || count(*) FILTER (WHERE nl_assessment_passed(t.su::bigint, t.mu::bigint, e.s) "
        "IS DISTINCT FROM e.ok OR nl_assessment_display_bp(t.su::bigint, t.mu::bigint) <> e.bp) "
        "|| '|' || max(t.mu) FROM t JOIN e USING (qz);"
    )
    with tempfile.TemporaryDirectory() as tmp:  # requête trop longue pour une ligne de commande
        path = Path(tmp) / "contrat.sql"
        path.write_text(sql, encoding="utf-8")
        out = db.file(path).splitlines()[-1]
    total, bad, max_units = out.split("|")
    assert total == "300" and bad == "0", out
    assert int(max_units) <= 200 * 999999 * UNIT  # borne du contrat : 167 999 832 000


def test_contract_bounds_and_edges():
    # Rappel arithmétique documentaire (aucune base) : bornes d'ADR-0013 dans un bigint signé.
    max_q = 999999 * UNIT
    max_units = 200 * max_q
    assert max_q == 839_999_160 and max_units == 167_999_832_000
    assert max_units * 10000 < 2**63 - 1 and 10000 * max_units < 2**63 - 1


def test_edges_at_maximal_scale(db):
    m = 200 * 999999 * UNIT
    cases = {
        f"nl_assessment_passed({m}, {m}, 10000)": "t",  # 100 % exact au maximum
        f"nl_assessment_passed({m} - 1, {m}, 10000)": "f",  # une unité de moins
        f"nl_assessment_passed({m * 8000 // 10000}, {m}, 8000)": "t",  # égalité exacte au seuil
        f"nl_assessment_passed({m * 8000 // 10000} - 1, {m}, 8000)": "f",
        f"nl_assessment_passed({m * 8000 // 10000} + 1, {m}, 8000)": "t",
        f"nl_assessment_passed({m}, {m}, 0) IS NULL": "t",  # seuil 0 % interdit (ADR-0013)
        f"nl_assessment_passed({m}, {m}, 10001) IS NULL": "t",
        "nl_assessment_passed(0, 0, 1) IS NULL": "t",  # dénominateur nul : jamais réussie
        "nl_assessment_display_bp(0, 0) IS NULL": "t",
        f"nl_assessment_display_bp({m} - 1, {m})": "9999",  # troncature, jamais d'arrondi vers la réussite
        "nl_assessment_question_units(0, 1, 1) IS NULL": "t",
        "nl_assessment_question_units(1000000, 1, 1) IS NULL": "t",
        "nl_assessment_question_units(100, 0, 0) IS NULL": "t",
        "nl_assessment_question_units(100, 4, 5) IS NULL": "t",
    }
    for expr, want in cases.items():
        assert db.sql(f"SELECT {expr}") == want, expr
