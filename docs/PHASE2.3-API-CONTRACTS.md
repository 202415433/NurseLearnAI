# Phase 2.3 — Contrats d'API des évaluations (proposition, non implémentés)

> **Statut : proposition** (actualisée le 2026-11-29 : arbitrages Q-F1, Q-P1 à Q-P4, quota, modes de restitution).
> Préfixe `/api/v1`. Conventions existantes : session par cookie, CSRF sur les
> mutations, erreurs `{"error": {"code", "message_key", "details"}}`, textes i18n `{"fr", "en"}`,
> `Cache-Control: no-store` sur toute route apprenant d'évaluation. `client_request_id` (UUID v4) obligatoire
> sur les mutations non idempotentes par nature. Les noms prévus par `docs/07-plan-phase-2.md`
> (`POST /quizzes/{id}/attempts`, `PUT /attempts/{id}/responses/{question_id}`, `POST /attempts/{id}/submit`)
> sont conservés.

## 1. Apprenant (`learning:participate`, inscription active)

| Méthode et chemin | Rôle | Corps / réponse (résumé) | Erreurs |
|---|---|---|---|
| `GET /enrollments/{enrollment_id}/quizzes` | liste des quiz de l'édition suivie | `[{quiz_version_id, title, kind, module_id, lesson_id?, required, question_count, pass_mark_pct, feedback_mode, max_attempts, attempts_counted, attempts_remaining, best_result?, status: locked/available/in_progress/passed/failed/closed, unlock_reason?}]` | 401, 403 `enrollment_inactive`, 404 |
| `GET /enrollments/{eid}/quizzes/{quiz_version_id}` | conditions avant de commencer | règles affichables (seuil, règles QCM et association, tentatives restantes **imputables**, délai, limite de temps, mode `training`/`assessment` et règle de clôture), **jamais** le contenu | 403 `access_denied` (raison issue de `nl_learning_access`), 404 |
| `POST /quizzes/{quiz_version_id}/attempts` | créer ou reprendre | `{enrollment_id, client_request_id}` → 201 `{attempt_id, attempt_no, status, started_at, expires_at?, server_now, questions: [LearnerQuestion]}` ; si une tentative `in_progress` existe : 200 avec celle-ci | 403 `access_denied`, 409 `max_attempts_reached`, 409 `quiz_closed` (réussi en mode `assessment`), 409 `cooldown_active` (+`retry_after`), 409 `quiz_unavailable` (retrait, version bloquée), 422 |
| `GET /attempts/{attempt_id}` | reprise | état, `server_now`, `expires_at`, questions (`LearnerQuestion`), réponses enregistrées | 404 (aussi pour la tentative d'autrui : pas d'énumération) |
| `PUT /attempts/{attempt_id}/responses/{question_id}` | enregistrer / remplacer une réponse | `{response: {...format...}}` → 200 `{saved_at}` ; **aucune** indication de justesse | 409 `attempt_closed`, 409 `attempt_expired`, 422 `invalid_response`, 404 `question_not_in_attempt` |
| `POST /attempts/{attempt_id}/submit` | soumettre | `{client_request_id}` → 200 `AttemptResult` ; rejeu identique → même résultat | 409 `attempt_closed` (autre clé), 409 `attempt_expired` (résultat de l'expiration renvoyé si noté), 403 `access_denied` |
| `GET /attempts/{attempt_id}/result` | résultat et restitution | `AttemptResult` ; `feedback[]` (justesse, explication, corrigé) **seulement** si le mode l'autorise : `training` après soumission, `assessment` après clôture ; sinon `feedback: null, feedback_available_when: "closure"` | 404, 409 `not_graded` |
| `GET /enrollments/{eid}/quizzes/{quiz_version_id}/attempts` | historique personnel | liste `{attempt_no, status, voided_reason?, counted, submitted_at, score_pct, passed, unreliable}` | 404 |
| `POST /attempts/{attempt_id}/abandon` | annuler sa propre tentative en cours | `{client_request_id}` → `voided` / `learner_abandoned`, **imputée** | 409 `attempt_closed` |

Schémas :

```jsonc
// LearnerQuestion — ne contient JAMAIS is_correct, match_key, correct_order, explanation, feedback
{ "question_id": "uuid", "position": 1, "type": "single_choice|multiple_choice|true_false|matching",
  "stem": {"fr": "…", "en": "…"}, "points": "1.00",
  "options": [{"option_id": "uuid", "text": {"fr": "…", "en": "…"}}],          // QCU, QCM, V/F
  "left": [{"item_id": "uuid", "text": {…}}], "right": [{"item_id": "uuid", "text": {…}}], // association
  "media": {"asset_id": "uuid"} | null, "retracted": false }
// AttemptResult
{ "attempt_id": "uuid", "status": "graded", "score_points": "8.50", "max_points": "10.00",
  "score_pct": "85.00", "passed": true, "pass_mark_pct": "80.00",
  "grading_rule": {"multiple_choice": "exact_set", "matching": "proportional"},
  "feedback_mode": "assessment", "closed": false, "unreliable": false,
  "submitted_at": "…", "graded_at": "…", "neutralized_questions": 0,
  "notice": "Résultat d'une évaluation de connaissances théoriques — n'atteste aucune compétence clinique" }
```

Les montants sont des **chaînes décimales tronquées à deux décimales** (aucun flottant JSON ; aucun calcul côté navigateur). Champs inconnus refusés (`extra="forbid"`) :
envoyer `score`, `passed`, `points` ⇒ 422.

## 2. Éditorial

| Méthode et chemin | Permission | Remarques |
|---|---|---|
| `GET/POST /editorial/questions` ; `GET /editorial/questions/{id}` | `content:create` (lecture aussi `content:review`) | liste filtrable (statut, compétence, juridiction) ; corrigé visible ici seulement |
| `POST /editorial/questions/{lineage_id}/versions` | `content:create` | nouvelle version brouillon depuis la dernière |
| `PATCH /editorial/question-versions/{id}` | `content:create`, auteur, état `draft` | énoncé, options, corrigé, explication, sources, compétence, juridiction, média (rattachement contrôlé) ; 409 `version_frozen` sinon |
| `POST /editorial/question-versions/{id}/submit` | auteur | `draft → medical_review` ; validations de format et de traduction |
| `POST /editorial/question-versions/{id}/review` | `content:review`, ≠ auteur | `{decision: approve/request_changes/reject, comment, translation_reviewed: bool}` ; 403 `self_review` |
| `POST /editorial/question-versions/{id}/retract` | `content:review` | retrait de sécurité, motif obligatoire, ajout seul |
| `GET/POST /editorial/quizzes`, `POST /editorial/quizzes/{id}/versions`, `PATCH /editorial/quiz-versions/{id}` | `content:create` | politique, questions (versions approuvées seulement), points |
| `POST /editorial/quiz-versions/{id}/submit` / `review` | auteur / `content:review` ≠ auteur | idem questions |
| `POST /editorial/module-versions/{mvid}/quizzes` | `content:publish`, version de module en brouillon | `{quiz_version_id, lesson_id?, required, position}` ; publication via l'édition (ADR-0010) |
| `GET /editorial/quiz-versions/{id}/preview` | `content:create`/`review` | prévisualisation **éditoriale** (avec corrigé), jamais accessible à `learning:participate` seul |

Erreurs : 409 `version_frozen`, 409 `in_use` (`nl:in_use`), 422 `invalid_question` (+ détails par champ),
422 `unverified_source`, 403 `self_review`, 403 `medical_publication_blocked` (D9/D10 non satisfaits pour un
programme médical réel).

## 3. Établissement

| Méthode et chemin | Permission | Réponse |
|---|---|---|
| `GET /organizations/{org}/releases/{rid}/quiz-results` | `assessment:view_results` (rôle `results_viewer`, même établissement) | agrégats par version de quiz : inscrits, ayant tenté, réussis, médiane ; **masqués si effectif < 5** |
| `GET /organizations/{org}/enrollments/{eid}/attempts` | idem | score, réussite, n° et dates des tentatives (pas les réponses détaillées) ; lecture tracée dans `audit_logs` |
| `GET /organizations/{org}/enrollments/{eid}/progress` | `student:view_progress` (existante) | statuts de progression seulement (quiz obligatoire réussi : oui/non), **sans** score |
| `PUT/DELETE /organizations/{org}/users/{uid}/roles/results_viewer` | `org:manage` du même établissement ou admin | attribution/révocation tracée ; refus si l'utilisateur n'a pas `instructor`/`org_admin` dans l'établissement |
| `GET /organizations/{org}/competencies/theory` | idem | compétences **théoriques** évaluées (niveau max `theory_proficient`), libellé d'avertissement obligatoire |
| `POST /attempts/{id}/void` | `cohort:manage`, même établissement | `{reason, incident_ref?, comment}` (reason ∈ `technical_incident`, `administrative`) ; tentative `in_progress` seulement ; `technical_incident` exige une référence d'incident et rend la tentative non imputable |

Toute requête vers un autre établissement renvoie **404** (pas d'énumération).

## 4. Idempotence et concurrence

- Création : clé `(user, client_request_id)` unique ; même clé ⇒ même tentative.
- Soumission : clé `submit_request_id` enregistrée sur la tentative ; même clé ⇒ même `AttemptResult` ; clé différente sur une
  tentative close ⇒ 409.
- `PUT` de réponse : idempotent par nature (dernière écriture gagnante tant que `in_progress`).
- Toutes les mutations dans une transaction ; verrou de ligne de la tentative.

## 5. Points d'accès volontairement absents

- Aucun point d'accès ne note des réponses fournies hors d'une tentative (anti-oracle).
- Aucun export de résultats en 2.3.
- Aucune route apprenant ne renvoie `is_correct`, `match_key`, `correct_order`, `explanation` ou `feedback` avant l'autorisation du mode.
