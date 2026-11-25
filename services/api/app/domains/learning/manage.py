"""Gestion des inscriptions par les responsables d'établissement (2.2.4, missions 8 et 16), retrait
d'édition pour raison de sécurité et règle d'admissibilité juridictionnelle (mission 4).

Portée : `cohort:manage` (« Gérer des groupes et inscriptions ») DANS l'établissement — rôles existants
`org_admin` et `instructor` d'établissement, ou administration de la plateforme. Aucun nouveau rôle.
Hors portée, l'établissement n'est pas révélé (404). Les écritures passent par `nl_enroll` et
`nl_enrollment_transition` (0012), qui revérifient appartenance ACTIVE, rôle, portée, accès de
l'établissement au programme, juridiction et édition. Le motif d'une suspension ou d'une révocation
est conservé dans le journal en ajout seul `enrollment_status_events`, jamais dans `audit_logs`.
Les contrôles des interfaces ne remplacent jamais ces autorisations.
"""

from __future__ import annotations

import uuid
from datetime import datetime
from typing import Annotated, Any, Literal

from fastapi import APIRouter, Depends, Query, Request, Response
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import text

from app.core.i18n import get_locale, pick
from app.core.pagination import Page, PageParams, page_params
from app.domains.catalog.editions import EXPOSABLE_SQL
from app.domains.editorial.errors import problem
from app.domains.editorial.scope import not_found
from app.domains.editorial.tx import editorial_tx, record
from app.domains.identity.deps import Auth, Db, SensitiveAuth

router = APIRouter(prefix="/api/v1", tags=["inscriptions (établissement)"])
Locale = Annotated[str, Depends(get_locale)]
Paging = Annotated[PageParams, Depends(page_params)]
MANAGE = "cohort:manage"
Status = Literal["pending", "active", "suspended", "completed", "revoked", "withdrawn"]


def _ensure_manager(ctx: Any, org: uuid.UUID) -> None:
    if not ctx.can(MANAGE, org):
        raise not_found("Établissement")  # existence non révélée hors portée


async def _org_exists(db: Db, org: uuid.UUID) -> None:
    found = (
        await db.execute(text("SELECT 1 FROM organizations WHERE id = :o AND deleted_at IS NULL"), {"o": org})
    ).first()
    if found is None:
        raise not_found("Établissement")


# =============================================================================================
# Schémas
# =============================================================================================
class EligibleLearner(BaseModel):
    user_id: uuid.UUID
    display_name: str
    email: str
    live_programs: list[uuid.UUID]


class EnrollableProgram(BaseModel):
    id: uuid.UUID
    code: str
    title: str
    level: str
    access_tier: str
    private: bool
    release_id: uuid.UUID
    release_no: int
    jurisdiction_code: str


class OrgEnrollment(BaseModel):
    id: uuid.UUID
    user_id: uuid.UUID
    learner_name: str
    learner_email: str
    program_id: uuid.UUID
    program_title: str
    release_no: int
    status: Status
    origin: str
    enrolled_at: datetime
    activated_at: datetime | None
    suspended_at: datetime | None
    revoked_at: datetime | None
    completed_at: datetime | None
    last_activity_at: datetime
    percent: float


class EnrollIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    user_id: uuid.UUID
    program_id: uuid.UUID
    activate: bool = True


class EnrollOut(BaseModel):
    enrollment_id: uuid.UUID
    created: bool
    status: Status


class TransitionIn(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    status: Literal["active", "suspended", "revoked"]
    reason: Annotated[str | None, Field(max_length=1000)] = None


class HistoryEvent(BaseModel):
    from_status: str | None
    to_status: str
    reason: str | None
    actor: str | None
    created_at: datetime


# =============================================================================================
# Recherche des apprenants admissibles et des programmes accessibles à l'établissement
# =============================================================================================
@router.get(
    "/organizations/{org_id}/eligible-learners",
    response_model=list[EligibleLearner],
    summary="Apprenants admissibles (membres actifs)",
)
async def eligible_learners(
    db: Db, ctx: Auth, org_id: uuid.UUID, q: Annotated[str | None, Query(max_length=100)] = None
) -> list[EligibleLearner]:
    _ensure_manager(ctx, org_id)
    await _org_exists(db, org_id)
    like = None if not q else "%" + q.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "%"
    rows = (
        await db.execute(
            text(
                "SELECT u.id, coalesce(p.display_name, '') AS name, u.email::text AS email, "
                "coalesce((SELECT array_agg(e.program_id) FROM enrollments e WHERE e.user_id = u.id "
                "AND e.status IN ('pending','active','suspended','withdrawn')), '{}') AS live "
                "FROM users u LEFT JOIN profiles p ON p.user_id = u.id "
                "WHERE nl_user_is_active_member(u.id, :o) AND nl_user_has_permission(u.id, 'learning:participate', :o) "
                "AND (CAST(:q AS text) IS NULL OR u.email ILIKE CAST(:q AS text) ESCAPE '\\' "
                "OR p.display_name ILIKE CAST(:q AS text) ESCAPE '\\') "
                "ORDER BY name, email LIMIT 100"
            ),
            {"o": org_id, "q": like},
        )
    ).all()
    return [EligibleLearner(user_id=r[0], display_name=r[1], email=r[2], live_programs=list(r[3])) for r in rows]


ENROLLABLE_SQL = """
WITH exposable AS (@EXPOSABLE@)
SELECT p.id, p.code, p.title_i18n, p.level, p.access_tier, p.organization_id, r.id AS release_id, r.release_no,
       j.code AS jurisdiction_code
  FROM programs p
  JOIN program_releases r ON r.program_id = p.id AND r.status = 'published'
   AND NOT EXISTS (SELECT 1 FROM program_release_retractions rr WHERE rr.release_id = r.id)
  JOIN professions pf ON pf.id = p.profession_id
  JOIN jurisdictions j ON j.id = pf.jurisdiction_id
 WHERE (p.organization_id = :o AND p.status = 'published')
    OR (p.organization_id IS NULL AND p.access_tier = 'free' AND r.id IN (SELECT release_id FROM exposable))
 ORDER BY (p.organization_id IS NULL), p.code
""".replace("@EXPOSABLE@", EXPOSABLE_SQL)


@router.get(
    "/organizations/{org_id}/enrollable-programs",
    response_model=list[EnrollableProgram],
    summary="Programmes accessibles à l'établissement",
)
async def enrollable_programs(db: Db, ctx: Auth, locale: Locale, org_id: uuid.UUID) -> list[EnrollableProgram]:
    _ensure_manager(ctx, org_id)
    await _org_exists(db, org_id)
    rows = (await db.execute(text(ENROLLABLE_SQL), {"o": org_id})).mappings()
    return [
        EnrollableProgram(
            id=r["id"],
            code=r["code"],
            title=pick(r["title_i18n"], locale) or r["code"],
            level=r["level"],
            access_tier=r["access_tier"],
            private=r["organization_id"] is not None,
            release_id=r["release_id"],
            release_no=r["release_no"],
            jurisdiction_code=r["jurisdiction_code"],
        )
        for r in rows
    ]


# =============================================================================================
# Inscriptions de l'établissement
# =============================================================================================
LIST_SQL = """
SELECT e.id, e.user_id, coalesce(pr.display_name, '') AS learner_name, u.email::text AS learner_email, e.program_id,
       p.title_i18n, p.code, r.release_no, e.status, e.origin, e.enrolled_at, e.activated_at, e.suspended_at,
       e.revoked_at, e.completed_at, e.last_activity_at, c.total, c.done
  FROM enrollments e
  JOIN users u ON u.id = e.user_id
  LEFT JOIN profiles pr ON pr.user_id = e.user_id
  JOIN programs p ON p.id = e.program_id
  JOIN program_releases r ON r.id = e.release_id
  CROSS JOIN LATERAL nl_enrollment_completion(e.id) c
 WHERE e.organization_id = :o
   AND (CAST(:status AS text) IS NULL OR e.status = CAST(:status AS text))
   AND (CAST(:program AS uuid) IS NULL OR e.program_id = CAST(:program AS uuid))
   AND (CAST(:id AS uuid) IS NULL OR e.id = CAST(:id AS uuid))
 ORDER BY e.last_activity_at DESC, e.id
"""


def _org_enrollment(r: Any, locale: str) -> OrgEnrollment:
    total, done = int(r["total"] or 0), int(r["done"] or 0)
    return OrgEnrollment(
        id=r["id"],
        user_id=r["user_id"],
        learner_name=r["learner_name"],
        learner_email=r["learner_email"],
        program_id=r["program_id"],
        program_title=pick(r["title_i18n"], locale) or r["code"],
        release_no=r["release_no"],
        status=r["status"],
        origin=r["origin"],
        enrolled_at=r["enrolled_at"],
        activated_at=r["activated_at"],
        suspended_at=r["suspended_at"],
        revoked_at=r["revoked_at"],
        completed_at=r["completed_at"],
        last_activity_at=r["last_activity_at"],
        percent=round(done * 100.0 / total, 2) if total else 0.0,
    )


@router.get(
    "/organizations/{org_id}/enrollments", response_model=Page[OrgEnrollment], summary="Inscriptions de l'établissement"
)
async def org_enrollments(
    db: Db,
    ctx: Auth,
    locale: Locale,
    paging: Paging,
    org_id: uuid.UUID,
    status: Annotated[Status | None, Query()] = None,
    program: Annotated[uuid.UUID | None, Query()] = None,
) -> Page[OrgEnrollment]:
    _ensure_manager(ctx, org_id)
    await _org_exists(db, org_id)
    rows = (
        await db.execute(text(LIST_SQL), {"o": org_id, "status": status, "program": program, "id": None})
    ).mappings()
    return paging.slice([_org_enrollment(r, locale) for r in rows])


@router.post(
    "/organizations/{org_id}/enrollments", response_model=EnrollOut, summary="Inscrire un apprenant de l'établissement"
)
async def org_enroll(
    request: Request, response: Response, db: Db, ctx: Auth, org_id: uuid.UUID, body: EnrollIn
) -> EnrollOut:
    _ensure_manager(ctx, org_id)
    await _org_exists(db, org_id)
    async with editorial_tx(db, ctx):
        row = (
            await db.execute(
                text("SELECT enrollment_id, created FROM nl_enroll(:u, :p, :o, :a)"),
                {"u": body.user_id, "p": body.program_id, "o": org_id, "a": body.activate},
            )
        ).one()
        status: Any = (
            await db.execute(text("SELECT status FROM enrollments WHERE id = :id"), {"id": row[0]})
        ).scalar_one()
        if row[1]:
            await record(
                db,
                request,
                ctx,
                "enrollment.created",
                "enrollment",
                row[0],
                org_id,
                origin="organization",
                state=status,
            )
    response.status_code = 201 if row[1] else 200
    return EnrollOut(enrollment_id=row[0], created=bool(row[1]), status=status)


async def _org_enrollment_row(db: Db, org: uuid.UUID, enrollment: uuid.UUID) -> Any:
    row = (
        (await db.execute(text(LIST_SQL), {"o": org, "status": None, "program": None, "id": enrollment}))
        .mappings()
        .first()
    )
    if row is None:  # inscription d'un autre établissement : existence non révélée
        raise not_found("Inscription")
    return row


@router.get(
    "/organizations/{org_id}/enrollments/{enrollment_id}",
    response_model=OrgEnrollment,
    summary="Détail d'une inscription de l'établissement",
)
async def org_enrollment(
    db: Db, ctx: Auth, locale: Locale, org_id: uuid.UUID, enrollment_id: uuid.UUID
) -> OrgEnrollment:
    _ensure_manager(ctx, org_id)
    return _org_enrollment(await _org_enrollment_row(db, org_id, enrollment_id), locale)


@router.post(
    "/organizations/{org_id}/enrollments/{enrollment_id}/status",
    response_model=OrgEnrollment,
    summary="Activer, suspendre ou révoquer (motif obligatoire pour suspendre ou révoquer)",
)
async def org_transition(
    request: Request,
    db: Db,
    ctx: SensitiveAuth,
    locale: Locale,
    org_id: uuid.UUID,
    enrollment_id: uuid.UUID,
    body: TransitionIn,
) -> OrgEnrollment:
    _ensure_manager(ctx, org_id)
    before = await _org_enrollment_row(db, org_id, enrollment_id)
    if body.status in ("suspended", "revoked") and len(body.reason or "") < 5:
        raise problem("reason_required")
    async with editorial_tx(db, ctx):
        await db.execute(
            text("SELECT nl_enrollment_transition(:e, :s, :r)"),
            {"e": enrollment_id, "s": body.status, "r": body.reason or ""},
        )
        if before["status"] != body.status:
            await record(
                db,
                request,
                ctx,
                f"enrollment.{body.status}",
                "enrollment",
                enrollment_id,
                org_id,
                previous=before["status"],
            )
    return _org_enrollment(await _org_enrollment_row(db, org_id, enrollment_id), locale)


@router.get(
    "/organizations/{org_id}/enrollments/{enrollment_id}/history",
    response_model=list[HistoryEvent],
    summary="Historique autorisé d'une inscription",
)
async def org_history(db: Db, ctx: Auth, org_id: uuid.UUID, enrollment_id: uuid.UUID) -> list[HistoryEvent]:
    _ensure_manager(ctx, org_id)
    await _org_enrollment_row(db, org_id, enrollment_id)
    rows = (
        await db.execute(
            text(
                "SELECT ev.from_status, ev.to_status, ev.reason, coalesce(p.display_name, u.email::text) AS actor, "
                "ev.created_at FROM enrollment_status_events ev LEFT JOIN users u ON u.id = ev.actor_user_id "
                "LEFT JOIN profiles p ON p.user_id = ev.actor_user_id WHERE ev.enrollment_id = :e "
                "ORDER BY ev.created_at, ev.id"
            ),
            {"e": enrollment_id},
        )
    ).mappings()
    return [HistoryEvent(**dict(r)) for r in rows]


# =============================================================================================
# Éditorial : retrait de sécurité d'une édition, règle d'admissibilité juridictionnelle
# =============================================================================================
class RetractIn(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    reason: Annotated[str, Field(min_length=5, max_length=1000)]


class RetractOut(BaseModel):
    release_id: uuid.UUID
    retracted: bool


@router.post(
    "/editorial/releases/{release_id}/retract",
    response_model=RetractOut,
    summary="Retirer une édition pour raison de sécurité (irréversible, sensible)",
)
async def retract_release(
    request: Request, db: Db, ctx: SensitiveAuth, release_id: uuid.UUID, body: RetractIn
) -> RetractOut:
    async with editorial_tx(db, ctx):
        created: Any = (
            await db.execute(text("SELECT nl_release_retract(:r, :reason)"), {"r": release_id, "reason": body.reason})
        ).scalar_one()
        org = (
            await db.execute(
                text(
                    "SELECT p.organization_id FROM program_releases r JOIN programs p ON p.id = r.program_id "
                    "WHERE r.id = :r"
                ),
                {"r": release_id},
            )
        ).scalar()
        if created:
            await record(db, request, ctx, "release.retracted", "program_release", release_id, org)
    return RetractOut(release_id=release_id, retracted=True)


class PolicyIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    jurisdiction_restricted: bool


@router.put(
    "/editorial/programs/{program_id}/enrollment-policy",
    response_model=PolicyIn,
    summary="Règle d'admissibilité juridictionnelle d'un programme",
)
async def set_policy(request: Request, db: Db, ctx: Auth, program_id: uuid.UUID, body: PolicyIn) -> PolicyIn:
    async with editorial_tx(db, ctx):
        value: Any = (
            await db.execute(
                text("SELECT nl_program_set_enrollment_policy(:p, :v)"),
                {"p": program_id, "v": body.jurisdiction_restricted},
            )
        ).scalar_one()
        org = (await db.execute(text("SELECT organization_id FROM programs WHERE id = :p"), {"p": program_id})).scalar()
        await record(db, request, ctx, "program.enrollment_policy", "program", program_id, org, restricted=value)
    return PolicyIn(jurisdiction_restricted=bool(value))
