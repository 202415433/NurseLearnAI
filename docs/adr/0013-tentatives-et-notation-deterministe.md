# ADR-0013 — Tentatives et notation déterministe côté serveur

**Statut** : **proposé** (2026-11-29). Aucune mise en œuvre.

## Contexte

`exam_attempts` / `attempt_responses` (Phase 1) n'ont ni inscription, ni édition, ni version de quiz, ni
idempotence, ni garde de transition ; `ON DELETE CASCADE` détruirait l'historique.

## Décision proposée

1. Réutiliser `exam_attempts` (ajout `enrollment_id`, `release_id`, `quiz_version_id`, `attempt_no`,
   `client_request_id`, `grading_rule`, `voided_reason`) et `attempt_responses` ; journal en ajout seul
   `attempt_status_events` ; clés étrangères en RESTRICT.
2. États conservés : `in_progress`, `submitted`, `graded`, `expired`, `voided` (« annulée » à l'écran).
3. Une seule tentative `in_progress` par (inscription, version de quiz) ; soumission sous verrou, idempotente.
4. Notation **uniquement** par une fonction SQL SECURITY DEFINER, arithmétique `numeric` exacte, réussite par
   comparaison exacte avant arrondi d'affichage, reproductible depuis `form_snapshot`.
5. Temps, expiration et score décidés par le serveur ; le navigateur n'est jamais source de vérité.
6. Révocation/suspension d'inscription ou retrait d'édition : tentatives en cours annulées ; historique noté
   conservé.

## Points ouverts

Seuil par défaut (80 % proposé vs 70 % du schéma), règle QCM, règle d'association, notation à l'expiration,
mode d'arrondi.

## Conséquences

L'API ne calcule pas le score ; tests de concurrence à deux connexions obligatoires.
