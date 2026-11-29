"""2.2.4 — Révocation CIBLÉE des huit médias fictifs restés en `scan_failed` (décision du 28/11).

Les huit médias ci-dessous ont été téléversés par les parcours de validation du 27/11, pendant la pause de
publication des signatures ClamAV (daily 28194, publiée le 25/11) : chaque analyse a été refusée
(`signatures_stale`), jusqu'à épuisement des tentatives. Ils n'ont jamais été validés ni servis. Tant qu'ils
restent dans cet état, la réconciliation du worker consigne l'anomalie dans l'audit à chaque cycle.

Mécanisme OFFICIEL uniquement : POST /api/v1/editorial/media/{id}/revoke, par le relecteur plateforme
fictif, avec une justification explicite (enregistrée dans `revoked_reason`, audit `media.revoked`).
Rien n'est supprimé : fichiers, métadonnées et historique antivirus (`media_scan_events`) sont conservés ;
aucun verdict n'est créé ni modifié.

Garde-fous : liste FERMÉE de huit identifiants ; chaque média doit prouver sa provenance (état, tentatives
épuisées, date, compte de téléversement fictif, établissement fictif ou contenu public, historique antivirus
composé uniquement d'erreurs `signatures périmées` sur daily 28194) ; au moindre écart, AUCUNE révocation.

Usage (conteneur éphémère, comme e2e_learning_setup.py) :
    python scripts/revoke_failed_fictive_media.py --dry-run    # vérifications seules
    python scripts/revoke_failed_fictive_media.py              # vérifications, révocation, contrôles après
Sortie : une ligne JSON (rapport) ; code 0 seulement si tout est conforme.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import Any

import psycopg

sys.path.insert(0, str(Path(__file__).resolve().parent))
from e2e_learning_setup import ADMIN, account  # noqa: E402
from e2e_media_setup import call  # noqa: E402

ALLOWLIST = (
    "95ed28e2-5547-46fb-bacd-559bf3e30a17",
    "bd3de75a-5d03-4ade-b983-29123021cf73",
    "db557652-d4f0-4317-a442-f34587f4b906",
    "969949d4-4a18-4691-b624-ca18f1868317",
    "2ce1ec6b-0e02-4479-8809-9f1a4965ed4f",
    "4c083537-39e5-4784-aead-560f923fe063",
    "ef23a95b-f610-4d9c-91e4-995043f647bb",
    "6423356d-ccad-4c5c-9e37-7c9829144ac1",
)
REASON = (
    "Média fictif de validation (parcours du 27/11/2026) : analyse jamais concluante, signatures ClamAV "
    "périmées (daily 28194, pause de publication officielle) ; jamais validé ni servi. Révoqué pour clore "
    "l'anomalie de réconciliation — Phase 2.2.4, décision du 28/11/2026."
)
MAX_ATTEMPTS = 6
# Établissements fictifs créés par les préparations de parcours (e2e_media_setup, e2e_learning_setup).
FICTIVE_ORGS = ("Établissement fictif E2E", "Établissement fictif parcours")

FACTS = """
SELECT m.id::text, m.state, m.scan_attempt, m.created_at::date::text, m.deleted_at IS NULL, m.purged_at IS NULL,
       m.organization_id IS NULL, coalesce(o.name, ''), u.email, m.kind, m.sha256, m.quarantine_key,
       m.clean_key IS NULL, coalesce(m.revoked_reason, ''), m.access_epoch,
       (SELECT count(*) FROM media_scan_events e WHERE e.media_id = m.id),
       (SELECT count(*) FROM media_scan_events e WHERE e.media_id = m.id AND e.result IN ('clean', 'infected')),
       (SELECT count(*) FROM media_scan_events e WHERE e.media_id = m.id
         AND (e.result <> 'error' OR e.signature_version IS DISTINCT FROM '28194'
              OR e.signatures_published_at IS NULL OR e.scanned_at - e.signatures_published_at <= interval '48 hours')),
       (SELECT string_agg(e.id::text, ',' ORDER BY e.id) FROM media_scan_events e WHERE e.media_id = m.id)
  FROM media_assets m JOIN users u ON u.id = m.uploaded_by LEFT JOIN organizations o ON o.id = m.organization_id
 WHERE m.id = ANY(%s::uuid[]) ORDER BY m.created_at
"""
COLS = [
    "id",
    "state",
    "attempt",
    "created",
    "alive",
    "not_purged",
    "public",
    "org",
    "email",
    "kind",
    "sha256",
    "qkey",
    "no_clean",
    "reason",
    "epoch",
    "events",
    "verdicts",
    "bad_events",
    "event_ids",
]
# Mêmes critères que le worker : sélection pour réanalyse (Store.pending) et anomalie (Store.stuck_counts).
RETRY = (
    "SELECT count(*) FROM media_assets WHERE id = ANY(%s::uuid[]) AND deleted_at IS NULL AND purged_at IS NULL "
    "AND scan_attempt < %s AND state IN ('quarantined', 'scan_failed')"
)
EXHAUSTED = (
    "SELECT count(*) FROM media_assets WHERE state = 'scan_failed' AND scan_attempt >= %s AND deleted_at IS NULL"
)
AUDIT = (
    "SELECT count(*) FROM audit_logs WHERE action = 'media.revoked' AND entity_type = 'media_asset' "
    "AND entity_id = ANY(%s)"
)


def facts(c: psycopg.Connection, ids: tuple[str, ...]) -> dict[str, dict[str, Any]]:
    return {r[0]: dict(zip(COLS, r, strict=True)) for r in c.execute(FACTS, (list(ids),)).fetchall()}


def provenance(f: dict[str, Any]) -> list[str]:
    """Écarts à la provenance attendue (liste vide = média conforme à la décision du 28/11)."""
    gaps = []
    if f["state"] != "scan_failed":
        gaps.append(f"état {f['state']}")
    if f["attempt"] < MAX_ATTEMPTS:
        gaps.append(f"tentatives {f['attempt']}")
    if f["created"] != "2026-11-27":
        gaps.append(f"créé le {f['created']}")
    if not (f["alive"] and f["not_purged"]):
        gaps.append("supprimé ou purgé")
    if not (f["email"].startswith("e2e-") and f["email"].endswith("@example.test")):
        gaps.append("compte de téléversement non fictif")
    if not (f["public"] or f["org"].startswith(FICTIVE_ORGS)):
        gaps.append(f"établissement non fictif ({f['org']})")
    if not f["no_clean"] or f["verdicts"]:
        gaps.append("verdict antivirus ou copie saine présents")
    if f["events"] == 0 or f["bad_events"]:
        gaps.append("historique antivirus autre que des refus pour signatures périmées (daily 28194)")
    return gaps


def main() -> int:
    dry = "--dry-run" in sys.argv[1:]
    report: dict[str, Any] = {"dry_run": dry, "allowlist": len(ALLOWLIST)}
    with psycopg.connect(ADMIN) as c:
        before = facts(c, ALLOWLIST)
        exhausted_before = c.execute(EXHAUSTED, (MAX_ATTEMPTS,)).fetchone()[0]
    report["exhausted_before"] = exhausted_before
    missing = sorted(set(ALLOWLIST) - set(before))
    gaps = {i: provenance(f) for i, f in before.items()}
    report["media"] = [
        {
            "id": i,
            "kind": f["kind"],
            "etablissement": f["org"] or "contenu public",
            "tentatives": f["attempt"],
            "evenements_antivirus": f["events"],
            "conforme": not gaps[i],
            "ecarts": gaps[i],
        }
        for i, f in before.items()
    ]
    report["absents"] = missing
    # Les huit doivent être EXACTEMENT les médias qui entretiennent l'anomalie : rien d'autre n'est en cause.
    report["seuls_en_anomalie"] = exhausted_before == len(ALLOWLIST)
    if missing or any(gaps.values()) or not report["seuls_en_anomalie"]:
        report["ok"] = False
        report["revoques"] = 0
        print(json.dumps(report, ensure_ascii=False))
        return 1
    if dry:
        report["ok"] = True
        report["revoques"] = 0
        print(json.dumps(report, ensure_ascii=False))
        return 0

    token = account("relecteur", "medical_reviewer")["_token"]
    revoked = []
    for mid in ALLOWLIST:
        st, body = call("POST", f"/api/v1/editorial/media/{mid}/revoke", token, {"reason": REASON})
        if st != 200:
            report["ok"] = False
            report["erreur"] = f"révocation {mid} : HTTP {st} {str(body)[:200]}"
            report["revoques"] = len(revoked)
            print(json.dumps(report, ensure_ascii=False))
            return 1
        revoked.append(mid)

    with psycopg.connect(ADMIN) as c:
        after = facts(c, ALLOWLIST)
        retry = c.execute(RETRY, (list(ALLOWLIST), MAX_ATTEMPTS)).fetchone()[0]
        exhausted_after = c.execute(EXHAUSTED, (MAX_ATTEMPTS,)).fetchone()[0]
        audited = c.execute(AUDIT, (list(ALLOWLIST),)).fetchone()[0]
    checks = {
        "tous_revoques": all(after[i]["state"] == "revoked" for i in ALLOWLIST),
        "justification_enregistree": all(after[i]["reason"] == REASON for i in ALLOWLIST),
        "diffusion_coupee_epoch": all(after[i]["epoch"] > before[i]["epoch"] for i in ALLOWLIST),
        "fichiers_et_metadonnees_conserves": all(
            after[i]["alive"]
            and after[i]["not_purged"]
            and after[i]["sha256"] == before[i]["sha256"]
            and after[i]["qkey"] == before[i]["qkey"]
            and after[i]["kind"] == before[i]["kind"]
            for i in ALLOWLIST
        ),
        "historique_antivirus_inchange": all(
            after[i]["event_ids"] == before[i]["event_ids"] and after[i]["verdicts"] == 0 for i in ALLOWLIST
        ),
        "plus_jamais_retraites": retry == 0,
        "anomalie_de_reconciliation_close": exhausted_after == 0,
        "revocations_auditees": audited >= len(ALLOWLIST),
    }
    report.update(checks)
    report["revoques"] = len(revoked)
    report["exhausted_after"] = exhausted_after
    report["ok"] = all(checks.values())
    print(json.dumps(report, ensure_ascii=False))
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
