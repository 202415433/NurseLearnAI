# Phase 2.3 — Contrats d'API des évaluations (proposition, non implémentés)

> **Statut : proposition.** Préfixe `/api/v1`. Conventions existantes : session par cookie, CSRF sur les
> mutations, erreurs `{"error": {"code", "message_key", "details"}}`, textes i18n `{"fr", "en"}`,
> `Cache-Control: no-store` sur toute route apprenant d'évaluation. `client_request_id` (UUID v4) obligatoire
> sur les mutations non idempotentes par nature. Les noms prévus par `docs/07-plan-phase-2.md`
> (`POST /quizzes/{id}/attempts`, `PUT /attempts/{id}/responses/{question_id}`, `POST /attempts/{id}/submit`)
> sont conservés.

## 1. Apprenant (`learning:participate`, inscription active)

| Méthode et chemin | Rôle | Corps / réponse (résumé) | Erreurs |
|---|---|---|---|
| `GET /enrollments/{enrollment_id}/quizzes` | liste des quiz de l'édition suivie | `[{quiz_version_id, title, kind, module_id, lesson_id?, required, question_count, pass_mark_pct, max_attempts, attempts_used, best_result?, status: locked/available/in_progress/passed/failed, unlock_reason?}]` | 401, 403 `enrollment_inactive`, 404 |
| `GET /enrollments/{eid}/quizzes/{quiz_version_id}` | conditions avant de commencer | règles affichables (seuil, règle de notation, tentatives restantes, délai, limite de temps, politique de restitution), **jamais** le contenu | 403 `access_denied` (raison issue de `nl_learning_access`), 404 |
| `POST /quizzes/{quiz_version_id}/attempts` | créer ou reprendre | `{enrollment_id, client_request_id}` → 201 `{attempt_id, attempt_no, status, started_at, expires_at?, server_now, questions: [LearnerQuestion]}` ; si une tentative `in_progress` existe : 200 avec celle-ci | 403 `access_denied`, 409 `max_attempts_reached`, 409 `cooldown_active` (+`retry_after`), 409 `quiz_unavailable` (retrait), 422 |
| `GET /attempts/{attempt_id}` | reprise | état, `server_now`, `expires_at`, questions (`LearnerQuestion`), réponses enregistrées | 404 (aussi pour la tentative d'autrui : pas d'énumération) |
| `PUT /attempts/{attempt_id}/responses/{question_id}` | enregistrer / remplacer une réponse | `{response: {...format...}}` → 200 `{saved_at}` ; **aucune** indication de justesse | 409 `attempt_closed`, 409 `attempt_expired`, 422 `invalid_response`, 404 `question_not_in_attempt` |
| `POST /attempts/{attempt_id}/submit` | soumettre | `{client_request_id}` → 200 `AttemptResult` ; rejeu identique → même résultat | 409 `attempt_closed` (autre clé), 409 `attempt_expired` (résultat de l'expiration renvoyé si noté), 403 `access_denied` |
| `GET /attempts/{attempt_id}/result` | résultat et restitution | `AttemptResult` + `feedback[]` selon `feedback_policy` | 404, 409 `not_graded` |
| `GET /enrollments/{eid}/quizzes/{quiz_version_id}/attempts` | historique personnel | liste `{attempt_no, status, submitted_at, score_pct, passed}` | 404 |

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
  "score_pct": "85.00", "passed": true, "pass_mark_pct": "80.00", "grading_rule": "all_or_nothing",
  "submitted_at": "…", "graded_at": "…", "neutralized_questions": 0,
  "notice": "Résultat d'une évaluation de connaissances théoriques — n'atteste aucune compétence clinique" }
```

Les montants sont des **chaînes décimales** (aucun flottant JSON). Champs inconnus refusés (`extra="forbid"`) :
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
| `GET /organizations/{org}/releases/{rid}/quiz-results` | `assessment:view_results` (proposée, Q-S1), même établissement | agrégats par version de quiz : inscrits, ayant tenté, réussis, médiane ; **masqués si effectif < 5** |
| `GET /organizations/{org}/enrollments/{eid}/attempts` | idem | tentatives d'un apprenant de l'établissement (consultation tracée dans `audit_logs`) |
| `GET /organizations/{org}/competencies/theory` | idem | compétences **théoriques** évaluées (niveau max `theory_proficient`), libellé d'avertissement obligatoire |
| `POST /attempts/{id}/void` | `cohort:manage`, même établissement | `{reason}` ; tentative `in_progress` seulement |

Toute requête vers un autre établissement renvoie **404** (pas d'énumération).

## 4. Idempotence et concurrence

- Création : clé `(user, client_request_id)` unique ; même clé ⇒ même tentative.
- Soumission : clé enregistrée sur la tentative ; même clé ⇒ même `AttemptResult` ; clé différente sur une
  tentative close ⇒ 409.
- `PUT` de réponse : idempotent par nature (dernière écriture gagnante tant que `in_progress`).
- Toutes les mutations dans une transaction ; verrou de ligne de la tentative.
