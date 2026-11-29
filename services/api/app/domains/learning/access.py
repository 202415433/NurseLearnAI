"""Autorisation pédagogique UNIQUE (2.2.4, mission 9 ; décision DT3).

Une seule politique, portée par la fonction SQL `nl_learning_access(user, release, lesson_version)`
(migration 0012, lecture seule) et partagée par :

* l'API pédagogique (`/api/v1/learning/*`) ;
* les fonctions de progression (`nl_learning_record`, qui l'appellent sous le verrou de l'inscription) ;
* le service `media-delivery` (chaque requête, chaque requête `Range`, chaque revérification d'un flux).

Contrôles, dans l'ordre : (1) session valide et (2) compte actif — `authenticate` côté application ;
puis en SQL : compte actif, inscription du titulaire à CETTE édition, état `active` ou `completed`,
rôle `learning:participate` dans la portée, appartenance ACTIVE à l'établissement de l'inscription,
programme disponible, édition `published` ou `archived`, NON retirée pour raison de sécurité, règle
juridictionnelle éventuelle, version de leçon citée par l'édition (donc version de module exacte),
prérequis figés de l'édition. Aucune autre voie d'accès aux contenus n'existe.
"""

from __future__ import annotations

import uuid
from dataclasses import dataclass

from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.errors import ProblemError
from app.domains.editorial.errors import CODES, problem

ACCESS_SQL = text(
    "SELECT allowed, reason, enrollment_id, module_id FROM nl_learning_access(:user, :release, :lesson_version)"
)


@dataclass(frozen=True)
class Access:
    allowed: bool
    reason: str
    enrollment_id: uuid.UUID | None
    module_id: uuid.UUID | None


async def learning_access(
    db: AsyncSession, user_id: uuid.UUID, release_id: uuid.UUID, lesson_version_id: uuid.UUID | None = None
) -> Access:
    row = (
        await db.execute(ACCESS_SQL, {"user": user_id, "release": release_id, "lesson_version": lesson_version_id})
    ).one()
    return Access(bool(row[0]), str(row[1]), row[2], row[3])


def access_problem(reason: str) -> ProblemError:
    """Refus pédagogique → problème stable (`code` = raison de nl_learning_access)."""
    return problem(reason if reason in CODES else "forbidden")
