"""API apprenant (2.2.4, missions 7, 9 et 11) : programmes accessibles, inscription, parcours, progression.

Toutes les routes exigent une session. Aucune écriture directe : l'inscription passe par `nl_enroll`,
la progression par `nl_learning_record` (migration 0012, SECURITY DEFINER, acteur = session). Toute
lecture d'un contenu de leçon passe par l'autorisation unique `nl_learning_access` (`access.py`).
Le client n'envoie jamais de pourcentage : la progression est calculée par le serveur à partir des
leçons de l'édition de l'inscription. « Terminé » = étape de CONSULTATION achevée, ni compétence
clinique ni qualification.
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
from app.domains.editorial.scope import not_found
from app.domains.editorial.tx import editorial_tx, record
from app.domains.identity.deps import Auth, Db
from app.domains.learning.access import access_problem, learning_access
from app.domains.reference.router import JURISDICTION, PROFESSION

router = APIRouter(prefix="/api/v1/learning", tags=["parcours apprenant"])
Locale = Annotated[str, Depends(get_locale)]
Paging = Annotated[PageParams, Depends(page_params)]
LIVE = ("pending", "active", "suspended", "withdrawn")


# =============================================================================================
# Schémas
# =============================================================================================
class EnrollmentRef(BaseModel):
    id: uuid.UUID
    status: str


class Conditions(BaseModel):
    """Conditions d'inscription, calculées par le serveur (jamais une promesse : l'inscription revérifie)."""

    self_enrollable: bool
    reason: Literal["open", "enrolled", "organization_only", "subscription_required", "jurisdiction", "unavailable"]
    access_tier: str
    jurisdiction_restricted: bool
    jurisdiction_code: str
    organization_id: uuid.UUID | None


class AccessibleProgram(BaseModel):
    id: uuid.UUID
    code: str
    title: str
    summary: str | None
    level: str
    access_tier: str
    profession_code: str
    profession_title: str
    jurisdiction_code: str
    specialty_code: str | None
    specialty_name: str | None
    locales: list[str]
    module_count: int
    release_id: uuid.UUID
    release_no: int
    private: bool
    conditions: Conditions
    enrollment: EnrollmentRef | None


class Progress(BaseModel):
    total_lessons: int
    completed_lessons: int
    percent: float


class EnrollmentOut(BaseModel):
    id: uuid.UUID
    status: str
    origin: str
    program_id: uuid.UUID
    program_code: str
    program_title: str
    level: str
    organization_id: uuid.UUID | None
    organization_name: str | None
    release_id: uuid.UUID
    release_no: int
    release_status: Literal["current", "archived", "retracted"]
    newer_release_available: bool
    enrolled_at: datetime
    activated_at: datetime | None
    completed_at: datetime | None
    suspended_at: datetime | None
    revoked_at: datetime | None
    last_activity_at: datetime
    last_lesson_id: uuid.UUID | None
    progress: Progress
    can_learn: bool
    access_reason: str


class LessonItem(BaseModel):
    lesson_id: uuid.UUID
    lesson_version_id: uuid.UUID
    code: str
    position: int
    kind: str
    estimated_minutes: int
    title: str
    locale: str
    status: Literal["not_started", "in_progress", "completed"]
    locked: bool


class ModuleItem(BaseModel):
    module_id: uuid.UUID
    module_version_id: uuid.UUID | None
    code: str
    title: str
    summary: str | None
    position: int
    required: bool
    prerequisites: list[str]
    locked: bool
    objectives: list[str]
    progress: Progress
    status: Literal["not_started", "in_progress", "completed"]
    lessons: list[LessonItem]


class ResumeTarget(BaseModel):
    lesson_id: uuid.UUID
    lesson_version_id: uuid.UUID
    block_id: str | None
    title: str


class EnrollmentDetail(EnrollmentOut):
    program_summary: str | None
    profession_title: str
    jurisdiction_code: str
    modules: list[ModuleItem]
    resume: ResumeTarget | None


class MediaItem(BaseModel):
    media_id: uuid.UUID
    kind: str
    mime_type: str
    display_name: str
    alt_text: str | None
    captions_id: uuid.UUID | None


class NavItem(BaseModel):
    lesson_id: uuid.UUID
    title: str
    locked: bool


class LessonContent(BaseModel):
    enrollment_id: uuid.UUID
    release_id: uuid.UUID
    module_id: uuid.UUID
    module_title: str
    lesson_id: uuid.UUID
    lesson_version_id: uuid.UUID
    title: str
    locale: str
    kind: str
    estimated_minutes: int
    objectives: list[str]
    blocks: list[dict[str, Any]]
    media: list[MediaItem]
    status: Literal["not_started", "in_progress", "completed"]
    last_block_id: str | None
    read_only: bool
    previous: NavItem | None
    next: NavItem | None
    program_progress: Progress
    notice: str


class ProgressIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    lesson_version_id: uuid.UUID
    action: Literal["open", "position", "complete"]
    block_id: Annotated[str | None, Field(pattern=r"^[a-z0-9][a-z0-9_-]{0,63}$")] = None
    client_event_id: uuid.UUID


class ProgressOut(BaseModel):
    result: Literal["recorded", "duplicate", "program_completed"]
    lesson_status: Literal["not_started", "in_progress", "completed"]
    module_progress: Progress
    program_progress: Progress
    enrollment_status: str


class ModuleProgress(BaseModel):
    module_id: uuid.UUID
    code: str
    title: str
    progress: Progress
    status: Literal["not_started", "in_progress", "completed"]


class ProgressSummary(BaseModel):
    enrollment_id: uuid.UUID
    enrollment_status: str
    program_progress: Progress
    modules: list[ModuleProgress]
    notice: str


NOTICE = (
    "La progression indique les étapes de consultation achevées ; elle n'atteste ni une compétence clinique "
    "ni une qualification professionnelle."
)


def _progress(total: int | None, done: int | None) -> Progress:
    total, done = int(total or 0), int(done or 0)
    return Progress(
        total_lessons=total, completed_lessons=done, percent=round(done * 100.0 / total, 2) if total else 0.0
    )


def _status_of(total: int, done: int, started: bool) -> Literal["not_started", "in_progress", "completed"]:
    if total and done >= total:
        return "completed"
    return "in_progress" if (done or started) else "not_started"


# =============================================================================================
# Programmes accessibles et conditions
# =============================================================================================
PROGRAMS_SQL = """
WITH exposable AS (@EXPOSABLE@),
     my_orgs AS (SELECT o FROM unnest(CAST(:orgs AS uuid[])) o WHERE nl_user_is_active_member(:user, o))
SELECT p.id, p.code, p.title_i18n, p.summary_i18n, p.level, p.access_tier, p.organization_id,
       pf.code AS profession_code, pf.title_i18n AS profession_title, j.code AS jurisdiction_code,
       s.code AS specialty_code, s.name_i18n AS specialty_name, r.id AS release_id, r.release_no,
       (SELECT coalesce(array_agg(DISTINCT x.locale ORDER BY x.locale), '{}')
          FROM nl_release_lessons(r.id) x) AS locales,
       (SELECT count(DISTINCT x.module_id) FROM nl_release_lessons(r.id) x) AS module_count,
       coalesce(pol.jurisdiction_restricted, false) AS restricted,
       nl_enrollment_jurisdiction_ok(p.id, :user, NULL) AS jurisdiction_ok,
       e.id AS enrollment_id, e.status AS enrollment_status
  FROM programs p
  JOIN professions pf ON pf.id = p.profession_id
  JOIN jurisdictions j ON j.id = pf.jurisdiction_id
  LEFT JOIN specialties s ON s.id = p.specialty_id
  JOIN program_releases r ON r.program_id = p.id AND r.status = 'published'
   AND NOT EXISTS (SELECT 1 FROM program_release_retractions rr WHERE rr.release_id = r.id)
  LEFT JOIN program_enrollment_policies pol ON pol.program_id = p.id
  LEFT JOIN LATERAL (SELECT x.id, x.status FROM enrollments x WHERE x.user_id = :user AND x.program_id = p.id
                      ORDER BY (x.status IN ('pending', 'active', 'suspended', 'withdrawn')) DESC, x.enrolled_at DESC
                      LIMIT 1) e ON true
 WHERE ((p.organization_id IS NULL AND r.id IN (SELECT release_id FROM exposable))
        OR (p.organization_id IN (SELECT o FROM my_orgs) AND p.status = 'published'))
   AND (CAST(:jurisdiction AS text) IS NULL OR j.code = CAST(:jurisdiction AS text))
   AND (CAST(:profession AS text) IS NULL OR pf.code = CAST(:profession AS text))
   AND (CAST(:specialty AS text) IS NULL OR s.code = CAST(:specialty AS text))
   AND (CAST(:level AS text) IS NULL OR p.level = CAST(:level AS text))
   AND (CAST(:access AS text) IS NULL OR p.access_tier = CAST(:access AS text))
   AND (CAST(:program AS uuid) IS NULL OR p.id = CAST(:program AS uuid))
   AND (CAST(:locale AS text) IS NULL
        OR EXISTS (SELECT 1 FROM nl_release_lessons(r.id) x WHERE x.locale = CAST(:locale AS text)))
   AND (CAST(:q AS text) IS NULL OR p.code ILIKE CAST(:q AS text) ESCAPE '\\'
        OR EXISTS (SELECT 1 FROM jsonb_each_text(p.title_i18n) t WHERE t.value ILIKE CAST(:q AS text) ESCAPE '\\'))
 ORDER BY p.code
""".replace("@EXPOSABLE@", EXPOSABLE_SQL)  # règle d'exposition du catalogue (2.2.2-c), statique


def _like(q: str | None) -> str | None:
    if not q:
        return None
    return "%" + q.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "%"


def _conditions(row: Any) -> Conditions:
    live = row["enrollment_status"] in (*LIVE, "completed")
    if live:
        reason = "enrolled"
    elif row["organization_id"] is not None:
        reason = "organization_only"
    elif row["access_tier"] != "free":
        reason = "subscription_required"
    elif not row["jurisdiction_ok"]:
        reason = "jurisdiction"
    else:
        reason = "open"
    return Conditions(
        self_enrollable=reason == "open",
        reason=reason,
        access_tier=row["access_tier"],
        jurisdiction_restricted=row["restricted"],
        jurisdiction_code=row["jurisdiction_code"],
        organization_id=row["organization_id"],
    )


def _program_out(row: Any, locale: str) -> AccessibleProgram:
    enr = EnrollmentRef(id=row["enrollment_id"], status=row["enrollment_status"]) if row["enrollment_id"] else None
    return AccessibleProgram(
        id=row["id"],
        code=row["code"],
        title=pick(row["title_i18n"], locale) or row["code"],
        summary=pick(row["summary_i18n"], locale),
        level=row["level"],
        access_tier=row["access_tier"],
        profession_code=row["profession_code"],
        profession_title=pick(row["profession_title"], locale) or row["profession_code"],
        jurisdiction_code=row["jurisdiction_code"],
        specialty_code=row["specialty_code"],
        specialty_name=pick(row["specialty_name"], locale),
        locales=list(row["locales"] or []),
        module_count=row["module_count"] or 0,
        release_id=row["release_id"],
        release_no=row["release_no"],
        private=row["organization_id"] is not None,
        conditions=_conditions(row),
        enrollment=enr,
    )


async def _programs(db: Db, ctx: Any, **filters: Any) -> list[Any]:
    params = {
        "user": ctx.user_id,
        "jurisdiction": None,
        "profession": None,
        "specialty": None,
        "level": None,
        "access": None,
        "program": None,
        "locale": None,
        "q": None,
        **filters,
    }
    # Établissements de l'apprenant (rôle ou cohorte) ; la requête ne retient que l'appartenance ACTIVE.
    orgs = (
        await db.execute(
            text("SELECT coalesce(array_agg(o), '{}') FROM nl_user_organizations(:u) o"), {"u": ctx.user_id}
        )
    ).scalar()
    params["orgs"] = list(orgs or [])
    return list((await db.execute(text(PROGRAMS_SQL), params)).mappings())


@router.get("/programs", response_model=Page[AccessibleProgram], summary="Programmes accessibles et conditions")
async def accessible_programs(
    db: Db,
    ctx: Auth,
    locale: Locale,
    paging: Paging,
    jurisdiction: Annotated[str | None, Query(pattern=JURISDICTION)] = None,
    profession: Annotated[str | None, Query(pattern=PROFESSION)] = None,
    specialty: Annotated[str | None, Query(pattern=r"^[a-z0-9_]{1,60}$")] = None,
    level: Annotated[
        Literal["beginner", "fundamental", "intermediate", "advanced", "professional_prep"] | None, Query()
    ] = None,
    access: Annotated[Literal["free", "premium", "organization"] | None, Query()] = None,
    language: Annotated[Literal["fr", "en"] | None, Query()] = None,
    q: Annotated[str | None, Query(max_length=100)] = None,
) -> Page[AccessibleProgram]:
    rows = await _programs(
        db,
        ctx,
        jurisdiction=jurisdiction.upper() if jurisdiction else None,
        profession=profession,
        specialty=specialty,
        level=level,
        access=access,
        locale=language,
        q=_like(q),
    )
    return paging.slice([_program_out(r, locale) for r in rows])


@router.get("/programs/{program_id}/conditions", response_model=AccessibleProgram, summary="Conditions d'inscription")
async def program_conditions(db: Db, ctx: Auth, locale: Locale, program_id: uuid.UUID) -> AccessibleProgram:
    rows = await _programs(db, ctx, program=program_id)
    if not rows:
        raise not_found("Programme")
    return _program_out(rows[0], locale)


class EnrollResult(BaseModel):
    enrollment_id: uuid.UUID
    created: bool
    status: str


@router.post("/programs/{program_id}/enroll", response_model=EnrollResult, summary="S'inscrire à un programme public")
async def self_enroll(request: Request, response: Response, db: Db, ctx: Auth, program_id: uuid.UUID) -> EnrollResult:
    rows = await _programs(db, ctx, program=program_id)
    if not rows:  # programme non exposé ou hors de portée : existence non révélée
        raise not_found("Programme")
    async with editorial_tx(db, ctx):
        row = (
            await db.execute(
                text("SELECT enrollment_id, created FROM nl_enroll(:u, :p, NULL, true)"),
                {"u": ctx.user_id, "p": program_id},
            )
        ).one()
        status: Any = (
            await db.execute(text("SELECT status FROM enrollments WHERE id = :id"), {"id": row[0]})
        ).scalar_one()
        if row[1]:
            await record(db, request, ctx, "enrollment.created", "enrollment", row[0], None, origin="self")
    response.status_code = 201 if row[1] else 200
    return EnrollResult(enrollment_id=row[0], created=bool(row[1]), status=status)


# =============================================================================================
# Mes inscriptions
# =============================================================================================
ENROLLMENTS_SQL = """
SELECT e.id, e.status, e.origin, e.program_id, p.code AS program_code, p.title_i18n, p.summary_i18n, p.level,
       e.organization_id, o.name AS organization_name, e.release_id, r.release_no, r.status AS r_status,
       nl_release_is_retracted(r.id) AS retracted,
       EXISTS (SELECT 1 FROM program_releases n WHERE n.program_id = p.id AND n.status = 'published'
                AND n.release_no > r.release_no AND NOT nl_release_is_retracted(n.id)) AS newer,
       e.enrolled_at, e.activated_at, e.completed_at, e.suspended_at, e.revoked_at, e.last_activity_at,
       e.last_lesson_id, e.last_block_id, c.total, c.done, a.allowed, a.reason,
       pf.title_i18n AS profession_title, j.code AS jurisdiction_code
  FROM enrollments e
  JOIN programs p ON p.id = e.program_id
  JOIN professions pf ON pf.id = p.profession_id
  JOIN jurisdictions j ON j.id = pf.jurisdiction_id
  JOIN program_releases r ON r.id = e.release_id
  LEFT JOIN organizations o ON o.id = e.organization_id
  CROSS JOIN LATERAL nl_enrollment_completion(e.id) c
  CROSS JOIN LATERAL nl_learning_access(e.user_id, e.release_id, NULL) a
 WHERE e.user_id = :user AND (CAST(:id AS uuid) IS NULL OR e.id = CAST(:id AS uuid))
 ORDER BY e.last_activity_at DESC, e.enrolled_at DESC
"""


def _enrollment_out(r: Any, locale: str) -> EnrollmentOut:
    release_status = "retracted" if r["retracted"] else ("current" if r["r_status"] == "published" else "archived")
    return EnrollmentOut(
        id=r["id"],
        status=r["status"],
        origin=r["origin"],
        program_id=r["program_id"],
        program_code=r["program_code"],
        program_title=pick(r["title_i18n"], locale) or r["program_code"],
        level=r["level"],
        organization_id=r["organization_id"],
        organization_name=r["organization_name"],
        release_id=r["release_id"],
        release_no=r["release_no"],
        release_status=release_status,
        newer_release_available=bool(r["newer"]) and release_status != "current",
        enrolled_at=r["enrolled_at"],
        activated_at=r["activated_at"],
        completed_at=r["completed_at"],
        suspended_at=r["suspended_at"],
        revoked_at=r["revoked_at"],
        last_activity_at=r["last_activity_at"],
        last_lesson_id=r["last_lesson_id"],
        progress=_progress(r["total"], r["done"]),
        can_learn=bool(r["allowed"]),
        access_reason=r["reason"],
    )


@router.get("/enrollments", response_model=list[EnrollmentOut], summary="Mes inscriptions")
async def my_enrollments(db: Db, ctx: Auth, locale: Locale) -> list[EnrollmentOut]:
    rows = (await db.execute(text(ENROLLMENTS_SQL), {"user": ctx.user_id, "id": None})).mappings()
    return [_enrollment_out(r, locale) for r in rows]


async def _own(db: Db, ctx: Any, enrollment_id: uuid.UUID) -> Any:
    row = (await db.execute(text(ENROLLMENTS_SQL), {"user": ctx.user_id, "id": enrollment_id})).mappings().first()
    if row is None:  # inscription d'un autre apprenant : existence non révélée
        raise not_found("Inscription")
    return row


STRUCTURE_SQL = """
SELECT x.module_id, x.module_version_id, x.module_position, x.module_required, x.lesson_id, x.lesson_position,
       x.locale, x.lesson_version_id, m.code AS module_code, m.title_i18n AS module_title,
       m.summary_i18n AS module_summary,
       l.code AS lesson_code, l.kind, l.estimated_minutes, lv.title AS lesson_title
  FROM nl_release_lessons(:release) x
  JOIN modules m ON m.id = x.module_id
  JOIN lessons l ON l.id = x.lesson_id
  JOIN lesson_versions lv ON lv.id = x.lesson_version_id
 ORDER BY x.module_position, x.lesson_position, x.locale
"""


class _Structure:
    """Structure figée de l'édition suivie, langue choisie (langue demandée si citée, sinon français)."""

    def __init__(
        self,
        rows: list[Any],
        locale: str,
        progress: dict[uuid.UUID, Any],
        module_done: set[uuid.UUID],
        prereqs: dict[uuid.UUID, list[uuid.UUID]],
        objectives: dict[uuid.UUID, list[str]],
    ):
        self.modules: dict[uuid.UUID, dict[str, Any]] = {}
        per_lesson: dict[tuple, dict[str, Any]] = {}
        for r in rows:
            m = self.modules.setdefault(
                r["module_id"],
                {"row": r, "lessons": []},
            )
            key = (r["module_id"], r["lesson_id"])
            cur = per_lesson.get(key)
            if cur is None or r["locale"] == locale or (cur["locale"] != locale and r["locale"] == "fr"):
                if cur is None:
                    m["lessons"].append(key)
                per_lesson[key] = r
        self.per_lesson = per_lesson
        self.progress, self.module_done, self.prereqs, self.objectives = progress, module_done, prereqs, objectives
        self.codes = {mid: m["row"]["module_code"] for mid, m in self.modules.items()}

    def locked(self, module_id: uuid.UUID) -> bool:
        return any(p not in self.module_done for p in self.prereqs.get(module_id, []))

    def ordered(self) -> list[tuple[uuid.UUID, Any]]:
        out = []
        for mid, m in sorted(self.modules.items(), key=lambda kv: kv[1]["row"]["module_position"]):
            for key in sorted(m["lessons"], key=lambda k: self.per_lesson[k]["lesson_position"]):
                out.append((mid, self.per_lesson[key]))
        return out

    def lesson_status(self, lesson_id: uuid.UUID) -> Literal["not_started", "in_progress", "completed"]:
        p = self.progress.get(lesson_id)
        return p["status"] if p else "not_started"


async def _structure(db: Db, enrollment: Any, locale: str) -> _Structure:
    rows = list((await db.execute(text(STRUCTURE_SQL), {"release": enrollment["release_id"]})).mappings())
    progress = {
        r["lesson_id"]: r
        for r in (
            await db.execute(
                text(
                    "SELECT lesson_id, status, last_block_id, lesson_version_id FROM student_progress "
                    "WHERE enrollment_id = :e AND lesson_id IS NOT NULL"
                ),
                {"e": enrollment["id"]},
            )
        ).mappings()
    }
    module_done = {
        r[0]
        for r in (
            await db.execute(
                text(
                    "SELECT module_id FROM student_progress WHERE enrollment_id = :e AND module_id IS NOT NULL "
                    "AND status = 'completed'"
                ),
                {"e": enrollment["id"]},
            )
        ).all()
    }
    prereqs: dict[uuid.UUID, list[uuid.UUID]] = {}
    for r in (
        await db.execute(
            text("SELECT module_id, prerequisite_module_id FROM program_release_prerequisites WHERE release_id = :r"),
            {"r": enrollment["release_id"]},
        )
    ).all():
        prereqs.setdefault(r[0], []).append(r[1])
    objectives: dict[uuid.UUID, list[str]] = {}
    module_ids = list({r["module_id"] for r in rows})
    if module_ids:
        for o in (
            await db.execute(
                text(
                    "SELECT coalesce(lesson_id, module_id) AS owner, text_i18n FROM learning_objectives "
                    "WHERE module_id = ANY(:m) ORDER BY position"
                ),
                {"m": module_ids},
            )
        ).mappings():
            objectives.setdefault(o["owner"], []).append(pick(o["text_i18n"], locale) or "")
    return _Structure(rows, locale, progress, module_done, prereqs, objectives)


def _resume(s: _Structure, enrollment: Any) -> ResumeTarget | None:
    ordered = s.ordered()
    last = enrollment["last_lesson_id"]
    for mid, r in ordered:
        if r["lesson_id"] == last and s.lesson_status(last) != "completed" and not s.locked(mid):
            return ResumeTarget(
                lesson_id=last,
                lesson_version_id=r["lesson_version_id"],
                block_id=enrollment["last_block_id"],
                title=r["lesson_title"],
            )
    for mid, r in ordered:
        if s.lesson_status(r["lesson_id"]) != "completed" and not s.locked(mid):
            p = s.progress.get(r["lesson_id"])
            return ResumeTarget(
                lesson_id=r["lesson_id"],
                lesson_version_id=r["lesson_version_id"],
                block_id=p["last_block_id"] if p else None,
                title=r["lesson_title"],
            )
    return None


@router.get("/enrollments/{enrollment_id}", response_model=EnrollmentDetail, summary="Détail d'une formation suivie")
async def enrollment_detail(db: Db, ctx: Auth, locale: Locale, enrollment_id: uuid.UUID) -> EnrollmentDetail:
    e = await _own(db, ctx, enrollment_id)
    base = _enrollment_out(e, locale)
    s = await _structure(db, e, locale)
    modules = []
    for mid, m in sorted(s.modules.items(), key=lambda kv: kv[1]["row"]["module_position"]):
        head = m["row"]
        lessons = [s.per_lesson[k] for k in sorted(m["lessons"], key=lambda k: s.per_lesson[k]["lesson_position"])]
        done = sum(1 for r in lessons if s.lesson_status(r["lesson_id"]) == "completed")
        started = any(s.lesson_status(r["lesson_id"]) != "not_started" for r in lessons)
        locked = s.locked(mid)
        modules.append(
            ModuleItem(
                module_id=mid,
                module_version_id=head["module_version_id"],
                code=head["module_code"],
                title=pick(head["module_title"], locale) or head["module_code"],
                summary=pick(head["module_summary"], locale),
                position=head["module_position"],
                required=bool(head["module_required"]),
                prerequisites=sorted(s.codes.get(p, "") for p in s.prereqs.get(mid, [])),
                locked=locked,
                objectives=s.objectives.get(mid, []),
                progress=_progress(len(lessons), done),
                status=_status_of(len(lessons), done, started),
                lessons=[
                    LessonItem(
                        lesson_id=r["lesson_id"],
                        lesson_version_id=r["lesson_version_id"],
                        code=r["lesson_code"],
                        position=r["lesson_position"],
                        kind=r["kind"],
                        estimated_minutes=r["estimated_minutes"],
                        title=r["lesson_title"],
                        locale=r["locale"],
                        status=s.lesson_status(r["lesson_id"]),
                        locked=locked,
                    )
                    for r in lessons
                ],
            )
        )
    return EnrollmentDetail(
        **base.model_dump(),
        program_summary=pick(e["summary_i18n"], locale),
        profession_title=pick(e["profession_title"], locale) or "",
        jurisdiction_code=e["jurisdiction_code"],
        modules=modules,
        resume=_resume(s, e) if base.can_learn else None,
    )


@router.get("/enrollments/{enrollment_id}/resume", response_model=ResumeTarget | None, summary="Reprendre")
async def resume(db: Db, ctx: Auth, locale: Locale, enrollment_id: uuid.UUID) -> ResumeTarget | None:
    e = await _own(db, ctx, enrollment_id)
    if not e["allowed"]:
        raise access_problem(e["reason"])
    return _resume(await _structure(db, e, locale), e)


# =============================================================================================
# Consultation d'une leçon
# =============================================================================================
MEDIA_SQL = """
SELECT m.id, m.kind, m.mime_type, m.display_name, m.alt_text_i18n,
       (SELECT c.id FROM media_assets c WHERE c.captions_for = m.id AND c.state = 'clean' AND c.deleted_at IS NULL
          AND c.purged_at IS NULL ORDER BY c.created_at DESC LIMIT 1) AS captions_id
  FROM lesson_version_media x JOIN media_assets m ON m.id = x.media_id
 WHERE x.lesson_version_id = :lv AND m.state = 'clean' AND m.deleted_at IS NULL AND m.purged_at IS NULL
   AND m.kind <> 'captions'
 ORDER BY x.attached_at, m.id
"""


@router.get(
    "/enrollments/{enrollment_id}/lessons/{lesson_id}", response_model=LessonContent, summary="Consulter une leçon"
)
async def lesson_content(
    db: Db, ctx: Auth, locale: Locale, enrollment_id: uuid.UUID, lesson_id: uuid.UUID
) -> LessonContent:
    e = await _own(db, ctx, enrollment_id)
    s = await _structure(db, e, locale)
    ordered = s.ordered()
    idx = next((i for i, (_, r) in enumerate(ordered) if r["lesson_id"] == lesson_id), None)
    if idx is None:
        raise not_found("Leçon")
    mid, r = ordered[idx]
    access = await learning_access(db, ctx.user_id, e["release_id"], r["lesson_version_id"])
    if not access.allowed:
        raise access_problem(access.reason)
    body: Any = (
        await db.execute(text("SELECT body FROM lesson_versions WHERE id = :id"), {"id": r["lesson_version_id"]})
    ).scalar_one()
    media = [
        MediaItem(
            media_id=m["id"],
            kind=m["kind"],
            mime_type=m["mime_type"],
            display_name=m["display_name"],
            alt_text=pick(m["alt_text_i18n"], locale),
            captions_id=m["captions_id"],
        )
        for m in (await db.execute(text(MEDIA_SQL), {"lv": r["lesson_version_id"]})).mappings()
    ]

    def nav(i: int) -> NavItem | None:
        if 0 <= i < len(ordered):
            m2, r2 = ordered[i]
            return NavItem(lesson_id=r2["lesson_id"], title=r2["lesson_title"], locked=s.locked(m2))
        return None

    p = s.progress.get(lesson_id)
    module_head = s.modules[mid]["row"]
    return LessonContent(
        enrollment_id=e["id"],
        release_id=e["release_id"],
        module_id=mid,
        module_title=pick(module_head["module_title"], locale) or module_head["module_code"],
        lesson_id=lesson_id,
        lesson_version_id=r["lesson_version_id"],
        title=r["lesson_title"],
        locale=r["locale"],
        kind=r["kind"],
        estimated_minutes=r["estimated_minutes"],
        objectives=s.objectives.get(lesson_id, []),
        blocks=list((body or {}).get("blocks", [])),
        media=media,
        status=s.lesson_status(lesson_id),
        last_block_id=p["last_block_id"] if p else None,
        read_only=e["status"] != "active",
        previous=nav(idx - 1),
        next=nav(idx + 1),
        program_progress=_progress(e["total"], e["done"]),
        notice=NOTICE,
    )


# =============================================================================================
# Progression
# =============================================================================================
@router.post("/enrollments/{enrollment_id}/progress", response_model=ProgressOut, summary="Enregistrer une progression")
async def record_progress(db: Db, ctx: Auth, enrollment_id: uuid.UUID, body: ProgressIn) -> ProgressOut:
    await _own(db, ctx, enrollment_id)
    async with editorial_tx(db, ctx):
        result: Any = (
            await db.execute(
                text("SELECT nl_learning_record(:e, :lv, :a, :b, :c)"),
                {
                    "e": enrollment_id,
                    "lv": body.lesson_version_id,
                    "a": body.action,
                    "b": body.block_id,
                    "c": body.client_event_id,
                },
            )
        ).scalar_one()
    lesson_row = (
        await db.execute(
            text(
                "SELECT x.module_id, x.lesson_id FROM enrollments e, nl_release_lessons(e.release_id) x "
                "WHERE e.id = :e AND x.lesson_version_id = :lv LIMIT 1"
            ),
            {"e": enrollment_id, "lv": body.lesson_version_id},
        )
    ).one()
    status: Any = (
        await db.execute(
            text("SELECT status FROM student_progress WHERE enrollment_id = :e AND lesson_id = :l"),
            {"e": enrollment_id, "l": lesson_row[1]},
        )
    ).scalar()
    mod = (
        await db.execute(
            text("SELECT total, done FROM nl_enrollment_completion(:e, :m)"), {"e": enrollment_id, "m": lesson_row[0]}
        )
    ).one()
    prog = (await db.execute(text("SELECT total, done FROM nl_enrollment_completion(:e)"), {"e": enrollment_id})).one()
    enr_status: Any = (
        await db.execute(text("SELECT status FROM enrollments WHERE id = :e"), {"e": enrollment_id})
    ).scalar_one()
    return ProgressOut(
        result=result,
        lesson_status=status or "not_started",
        module_progress=_progress(*mod),
        program_progress=_progress(*prog),
        enrollment_status=enr_status,
    )


@router.get("/enrollments/{enrollment_id}/progress", response_model=ProgressSummary, summary="Progression")
async def progress(db: Db, ctx: Auth, locale: Locale, enrollment_id: uuid.UUID) -> ProgressSummary:
    e = await _own(db, ctx, enrollment_id)
    s = await _structure(db, e, locale)
    modules = []
    for mid, m in sorted(s.modules.items(), key=lambda kv: kv[1]["row"]["module_position"]):
        ids = [k[1] for k in m["lessons"]]
        done = sum(1 for lid in ids if s.lesson_status(lid) == "completed")
        started = any(s.lesson_status(lid) != "not_started" for lid in ids)
        modules.append(
            ModuleProgress(
                module_id=mid,
                code=m["row"]["module_code"],
                title=pick(m["row"]["module_title"], locale) or m["row"]["module_code"],
                progress=_progress(len(ids), done),
                status=_status_of(len(ids), done, started),
            )
        )
    return ProgressSummary(
        enrollment_id=e["id"],
        enrollment_status=e["status"],
        program_progress=_progress(e["total"], e["done"]),
        modules=modules,
        notice=NOTICE,
    )
