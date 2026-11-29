"""2.2.4 (sous-lot D) — cas adversariaux complémentaires de l'API pédagogique : session révoquée, compte
désactivé, PostgreSQL et Redis indisponibles, absence de fuite de secrets. Les autres cas (inscriptions,
isolation, juridiction, éditions, concurrence, médias, Range, flux longs) sont dans test_learning.py,
test_media_delivery.py et les suites PostgreSQL (database/tests). Données FICTIVES.
"""

from __future__ import annotations

# ruff: noqa: F811 - fixtures pytest importées puis utilisées comme paramètres
import json
import uuid

from fastapi.testclient import TestClient
from sqlalchemy.engine import Engine
from test_editorial import api, ok, sql, w  # noqa: F401 - fixtures partagées
from test_learning import Course, L, archive_published, course, learner, progress  # noqa: F401

from app.core.config import Settings
from app.main import create_app

SECRETS = ("password_hash", "session_token", "token_hash", "clean_key", "quarantine_key", "X-Amz", "nl-media", "s3://")


def _settings(**overrides: object) -> Settings:
    return Settings(cors_origins=["http://localhost:3000"], rate_limit_salt=uuid.uuid4().hex, **overrides)  # type: ignore[call-arg]


def test_revoked_session_and_disabled_account_are_refused(api: TestClient, sync_engine: Engine, course: Course) -> None:
    me = learner(api, sync_engine)
    eid = ok(api.post(f"{L}/programs/{course.program}/enroll", headers=me.h), 201)["enrollment_id"]
    lesson, fr, _ = course.lessons[0]
    ok(api.get(f"{L}/enrollments/{eid}/lessons/{lesson}", headers=me.h))
    sql(sync_engine, "UPDATE users SET status = 'suspended' WHERE id = :u", u=me.user_id)
    for r in (api.get(f"{L}/enrollments/{eid}/lessons/{lesson}", headers=me.h), progress(api, me, eid, fr, "open")):
        assert r.status_code == 401
    sql(sync_engine, "UPDATE users SET status = 'active' WHERE id = :u", u=me.user_id)
    ok(api.get(f"{L}/enrollments/{eid}", headers=me.h))
    assert api.post("/api/v1/auth/logout", headers=me.h).status_code == 204
    for r in (api.get(f"{L}/enrollments", headers=me.h), progress(api, me, eid, fr, "open")):
        assert r.status_code == 401


def test_postgres_unavailable_closes_learning_without_leak(
    api: TestClient, sync_engine: Engine, course: Course
) -> None:
    me = learner(api, sync_engine)
    eid = ok(api.post(f"{L}/programs/{course.program}/enroll", headers=me.h), 201)["enrollment_id"]
    broken = _settings(database_url="postgresql+asyncpg://nobody:secret-fictif@127.0.0.1:9/none")
    with TestClient(create_app(broken), raise_server_exceptions=False) as c:
        for r in (c.get(f"{L}/enrollments/{eid}", headers=me.h), c.get(f"{L}/programs", headers=me.h)):
            assert r.status_code >= 500 and r.headers["content-type"].startswith("application/problem+json")
            assert "secret-fictif" not in r.text and "asyncpg" not in r.text and "127.0.0.1:9" not in r.text
        assert c.get("/ready").status_code == 503


def test_redis_unavailable_does_not_open_or_break_learning(
    api: TestClient, sync_engine: Engine, course: Course
) -> None:
    """Redis ne porte aucune décision d'accès pédagogique : sans lui, les mêmes contrôles s'appliquent."""
    me, other = learner(api, sync_engine), learner(api, sync_engine)
    eid = ok(api.post(f"{L}/programs/{course.program}/enroll", headers=me.h), 201)["enrollment_id"]
    _, fr, _ = course.lessons[0]
    with TestClient(create_app(_settings(redis_url="redis://127.0.0.1:9/0"))) as c:
        assert c.get(f"{L}/enrollments/{eid}", headers=me.h).status_code == 200
        assert (
            c.post(
                f"{L}/enrollments/{eid}/progress",
                headers=me.h,
                json={"lesson_version_id": fr, "action": "open", "client_event_id": str(uuid.uuid4())},
            ).status_code
            == 200
        )
        assert c.get(f"{L}/enrollments/{eid}", headers=other.h).status_code == 404  # isolation inchangée


def test_no_secret_in_learning_responses_or_audit(api: TestClient, sync_engine: Engine, w, course: Course) -> None:  # noqa: ANN001
    me = learner(api, sync_engine)
    eid = ok(api.post(f"{L}/programs/{course.program}/enroll", headers=me.h), 201)["enrollment_id"]
    lesson, fr, _ = course.lessons[0]
    bodies = [
        api.get(f"{L}/programs", headers=me.h).text,
        api.get(f"{L}/enrollments", headers=me.h).text,
        api.get(f"{L}/enrollments/{eid}", headers=me.h).text,
        api.get(f"{L}/enrollments/{eid}/lessons/{lesson}", headers=me.h).text,
        progress(api, me, eid, fr, "complete").text,
        api.post(
            f"{L}/enrollments/{uuid.uuid4()}/progress",
            headers=me.h,
            json={"lesson_version_id": fr, "action": "open", "client_event_id": str(uuid.uuid4())},
        ).text,
    ]
    for body in bodies:
        assert me.token not in body
        assert not any(s in body for s in SECRETS), body[:300]
    audit = sql(
        sync_engine, "SELECT coalesce(json_agg(metadata), '[]') FROM audit_logs WHERE entity_id = :e", e=eid
    ).scalar()
    text = json.dumps(audit)
    assert me.token not in text and "reason" not in text
