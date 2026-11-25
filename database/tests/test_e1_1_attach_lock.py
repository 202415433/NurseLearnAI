"""Correction E1-1 (migration 0011) : verrou de la version de leçon dans le rattachement des médias.

Tests de CONCURRENCE sur PostgreSQL réel, avec plusieurs connexions simultanées ouvertes par le rôle de
l'API (`nl_api`) : un gel (soumission) et un rattachement / détachement concurrents sont sérialisés par
le verrou de la version (ordre version → média). Une base arrêtée à 0010 sert de preuve négative : la
même course y aboutissait à un média rattaché à une version déjà gelée.
Comptes et contenus FICTIFS (`@example.test`).
"""

from __future__ import annotations

import os
import threading
import time
from collections.abc import Callable, Iterator
from contextlib import contextmanager
from typing import Any

import psycopg
import pytest
from conftest import Db, build_db
from editorial import EditorialV2
from test_media_editorial_permissions import clean, draft
from test_media_foundation import Media
from test_media_scanner_role import Scanner, scanner_login
from test_postgres_roles import ApiDb, api_login
from test_program_versions import World

WAIT = 1.0  # délai d'observation d'une attente de verrou (s)


def connect(api: ApiDb) -> psycopg.Connection:
    return psycopg.connect(
        host=os.environ.get("NL_TEST_PGHOST", "localhost"),
        port=int(os.environ.get("NL_TEST_PGPORT", "5432")),
        dbname=api.name,
        user="nl_api",
        password=api.password,
        autocommit=False,
    )


@contextmanager
def tx(api: ApiDb, actor: str) -> Iterator[psycopg.Connection]:
    """Transaction de l'API ouverte (non validée) avec l'acteur déclaré, comme `editorial_tx`."""
    conn = connect(api)
    try:
        conn.execute("SELECT set_config('nl.actor_id', %s, true)", (actor,))
        yield conn
    finally:
        conn.close()


class Background:
    """Exécute une opération dans une autre connexion et enregistre son issue."""

    def __init__(self, api: ApiDb, actor: str, sql: str, params: tuple[Any, ...]):
        self.result: Any = None
        self.error: psycopg.Error | None = None
        self.pid: int | None = None
        self.done = threading.Event()
        self._t = threading.Thread(target=self._run, args=(api, actor, sql, params), daemon=True)
        self._t.start()

    def _run(self, api: ApiDb, actor: str, sql: str, params: tuple[Any, ...]) -> None:
        conn = connect(api)
        try:
            self.pid = conn.info.backend_pid
            conn.execute("SELECT set_config('nl.actor_id', %s, true)", (actor,))
            self.result = conn.execute(sql, params).fetchone()[0]
            conn.commit()
        except psycopg.Error as exc:
            self.error = exc
            conn.rollback()
        finally:
            conn.close()
            self.done.set()

    def join(self, timeout: float = 20.0) -> None:
        assert self.done.wait(timeout), "opération concurrente bloquée"


def waiting_on_lock(db: Db, bg: Background) -> bool:
    deadline = time.monotonic() + WAIT
    while time.monotonic() < deadline:
        pid = bg.pid  # relu à chaque tour : la connexion concurrente s'ouvre en parallèle
        if pid is not None and db.sql(f"SELECT wait_event_type FROM pg_stat_activity WHERE pid = {pid}") == "Lock":
            return True
        time.sleep(0.05)
    return False


def hint(err: psycopg.Error | None) -> str:
    assert err is not None, "l'opération aurait dû être refusée"
    return (err.diag.message_hint or "") + " " + (err.diag.message_primary or "")


SUBMIT = "UPDATE lesson_versions SET status = 'medical_review' WHERE id = %s"
ATTACH = "SELECT nl_media_attach(%s, %s)"
DETACH = "SELECT nl_media_detach(%s, %s)"


def attached(db: Db, lv: str, mid: str) -> bool:
    q = f"SELECT count(*) FROM lesson_version_media WHERE lesson_version_id = '{lv}' AND media_id = '{mid}'"
    return db.sql(q) == "1"


# =============================================================================================
# Monde de test
# =============================================================================================
class Setup:
    def __init__(self, db: Db):
        self.db = db
        self.w, self.m, self.ed = World(db), Media(db), EditorialV2(db)
        self.sc = Scanner(scanner_login(db))
        self.api = api_login(db)
        self.author = self.w.user("instructor")
        self.reviewer = self.w.user("medical_reviewer")

    def submittable_draft(self, org: str | None = None, author: str | None = None) -> str:
        lv = draft(self.db, self.w, author or self.author, org)
        self.ed.verified_source(lv, self.reviewer)  # une source vérifiée : la soumission est recevable
        return lv

    def clean_image(self, uploader: str | None = None, org: str | None = None) -> str:
        return clean(self.m, self.sc, uploader or self.author, org=org)


@pytest.fixture
def s(db) -> Setup:
    return Setup(db)


def race(s: Setup, first: Callable[[psycopg.Connection], None], second_sql: str, params: tuple) -> Background:
    """`first` s'exécute et garde ses verrous ; `second_sql` part en parallèle ; puis `first` valide."""
    with tx(s.api, s.author) as conn:
        first(conn)
        other = Background(s.api, s.author, second_sql, params)
        blocked = waiting_on_lock(s.db, other)
        conn.commit()
    other.join()
    other.blocked = blocked  # type: ignore[attr-defined]
    return other


# =============================================================================================
# 1. Rattachement simultané au gel
# =============================================================================================
def test_attach_racing_a_freeze_waits_then_is_refused(s: Setup) -> None:
    lv, mid = s.submittable_draft(), s.clean_image()
    other = race(s, lambda c: c.execute(SUBMIT, (lv,)), ATTACH, (lv, mid))
    assert other.blocked, "le rattachement doit attendre le verrou de la version"  # type: ignore[attr-defined]
    assert "nl:not_draft" in hint(other.error)
    assert not attached(s.db, lv, mid)
    assert s.ed.status("lesson_versions", lv) == "medical_review"


def test_freeze_racing_an_attach_waits_and_sees_the_attachment(s: Setup) -> None:
    lv = s.submittable_draft()
    pending = s.m.received(s.author)  # média reçu, pas encore analysé
    with tx(s.api, s.author) as conn:
        assert conn.execute(ATTACH, (lv, pending)).fetchone()[0] is True
        submit = Background(s.api, s.author, SUBMIT + " RETURNING 1", (lv,))
        assert waiting_on_lock(s.db, submit), "la soumission doit attendre le rattachement en cours"
        conn.commit()
    submit.join()
    # La soumission relit l'état à jour : le média rattaché n'est pas sain → gel refusé (0007).
    assert "nl:media_not_clean" in hint(submit.error)
    assert s.ed.status("lesson_versions", lv) == "draft" and attached(s.db, lv, pending)


# =============================================================================================
# 2. Détachement simultané au gel
# =============================================================================================
def test_detach_racing_a_freeze_waits_then_is_refused(s: Setup) -> None:
    lv, mid = s.submittable_draft(), s.clean_image()
    with tx(s.api, s.author) as conn:
        conn.execute(ATTACH, (lv, mid))
        conn.commit()
    other = race(s, lambda c: c.execute(SUBMIT, (lv,)), DETACH, (lv, mid))
    assert other.blocked  # type: ignore[attr-defined]
    assert "nl:not_draft" in hint(other.error)
    assert attached(s.db, lv, mid) and s.ed.status("lesson_versions", lv) == "medical_review"


# =============================================================================================
# 3. Deux rattachements concurrents
# =============================================================================================
def test_two_concurrent_attaches_are_serialized_and_idempotent(s: Setup) -> None:
    lv, mid = s.submittable_draft(), s.clean_image()
    other = race(s, lambda c: c.execute(ATTACH, (lv, mid)), ATTACH, (lv, mid))
    assert other.blocked  # type: ignore[attr-defined]
    assert other.error is None and other.result is False  # déjà rattaché : aucune erreur de clé, aucun doublon
    assert attached(s.db, lv, mid)


def test_concurrent_attaches_of_two_media_both_succeed(s: Setup) -> None:
    lv, a, b = s.submittable_draft(), s.clean_image(), s.clean_image()
    other = race(s, lambda c: c.execute(ATTACH, (lv, a)), ATTACH, (lv, b))
    assert other.error is None and other.result is True
    assert attached(s.db, lv, a) and attached(s.db, lv, b)


# =============================================================================================
# 4. Rattachement inter-établissements (sous le verrou)
# =============================================================================================
def test_cross_establishment_attach_is_refused_under_lock(s: Setup) -> None:
    org_a, org_b = s.w.org(), s.w.org()
    author_a = s.w.user("instructor", org=org_a)
    lv = s.submittable_draft(org=org_a, author=author_a)
    foreign = s.clean_image(uploader=s.w.user("instructor", org=org_b), org=org_b)
    with tx(s.api, author_a) as conn, pytest.raises(psycopg.Error) as exc:
        conn.execute(ATTACH, (lv, foreign))
    assert "nl:organization_scope" in hint(exc.value)
    assert not attached(s.db, lv, foreign)


# =============================================================================================
# 5. Tentative de modification après publication
# =============================================================================================
def test_published_version_attachments_are_frozen(s: Setup) -> None:
    w, ed = s.w, s.ed
    program = w.program()
    module, (lesson,) = w.module()
    lv = ed.lesson_version(lesson, s.author)
    mid = s.clean_image()
    with tx(s.api, s.author) as conn:
        conn.execute(ATTACH, (lv, mid))
        conn.commit()
    ed.verified_source(lv, s.reviewer)
    ed.submit(lv, s.author)
    ed.approve(lv, s.reviewer)
    mv = ed.approved_module_version(module, s.author, s.reviewer, [(lesson, {"fr": lv})])
    release = ed.release_v2(program, s.author, [(module, mv)])
    ed.publish_release(release, s.author, s.reviewer)
    assert ed.status("lesson_versions", lv) == "published"
    other = s.clean_image()
    for sql, params in ((ATTACH, (lv, other)), (DETACH, (lv, mid))):
        with tx(s.api, s.author) as conn, pytest.raises(psycopg.Error) as exc:
            conn.execute(sql, params)
        assert "nl:not_draft" in hint(exc.value)
    assert attached(s.db, lv, mid) and not attached(s.db, lv, other)


# =============================================================================================
# 6. Annulation transactionnelle
# =============================================================================================
def test_rolled_back_attach_leaves_nothing_and_releases_the_lock(s: Setup) -> None:
    lv, mid = s.submittable_draft(), s.clean_image()
    with tx(s.api, s.author) as conn:
        assert conn.execute(ATTACH, (lv, mid)).fetchone()[0] is True
        submit = Background(s.api, s.author, SUBMIT + " RETURNING 1", (lv,))
        assert waiting_on_lock(s.db, submit)
        conn.rollback()
    submit.join()
    assert submit.error is None  # verrou libéré par l'annulation ; aucun rattachement fantôme
    assert not attached(s.db, lv, mid) and s.ed.status("lesson_versions", lv) == "medical_review"


# =============================================================================================
# 7. Aucune écriture directe par nl_api
# =============================================================================================
def test_api_cannot_write_attachments_directly(s: Setup) -> None:
    lv, mid = s.submittable_draft(), s.clean_image()
    for sql in (
        f"INSERT INTO lesson_version_media (lesson_version_id, media_id, attached_by) VALUES ('{lv}', '{mid}', '{s.author}')",
        f"DELETE FROM lesson_version_media WHERE lesson_version_id = '{lv}'",
        f"UPDATE lesson_version_media SET attached_at = now() WHERE lesson_version_id = '{lv}'",
    ):
        assert "permission denied" in s.api.fails(sql)
    assert s.db.sql("SELECT has_function_privilege('public', 'nl_media_attach(uuid,uuid)', 'EXECUTE')") == "f"
    assert s.db.sql("SELECT prosecdef FROM pg_proc WHERE proname = 'nl_media_attach'") == "t"


def test_functions_take_the_version_lock_first(db: Db) -> None:
    for fn in ("nl_media_attach", "nl_media_detach"):
        body = db.sql(f"SELECT prosrc FROM pg_proc WHERE proname = '{fn}'")
        lock = body.index("FOR NO KEY UPDATE")
        assert lock < body.index("lesson_version_media"), fn  # verrou avant toute lecture/écriture du lien


# =============================================================================================
# Preuve négative : sans 0011, la même course rattache un média à une version gelée
# =============================================================================================
def test_without_0011_the_race_froze_an_attached_version() -> None:
    old = build_db(f"nl_e11_proof_{os.getpid()}", upto="0010_media_editorial_permissions")
    try:
        s = Setup(old)
        lv, mid = s.submittable_draft(), s.clean_image()
        other = race(s, lambda c: c.execute(SUBMIT, (lv,)), ATTACH, (lv, mid))
        assert not other.blocked  # type: ignore[attr-defined]
        assert other.error is None and other.result is True
        # Défaut E1-1 démontré : média rattaché APRÈS le gel, sans passer par la revérification.
        assert attached(old, lv, mid) and s.ed.status("lesson_versions", lv) == "medical_review"
    finally:
        old.admin(f"DROP DATABASE IF EXISTS {old.name} WITH (FORCE)")
