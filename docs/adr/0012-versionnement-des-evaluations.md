# ADR-0012 — Versionnement des évaluations par édition

**Statut** : **proposé** (2026-11-29). Aucune mise en œuvre ; approbation requise avant la Phase 2.3.1.
Prolonge [ADR-0009](0009-editions-figees-et-workflow-editorial.md) et [ADR-0010](0010-versions-de-modules-par-edition.md).

## Contexte

Les tables Phase 1 (`questions`, `answers`, `quizzes`, `quiz_questions`) sont modifiables, non versionnées et
non reliées aux éditions. Une édition publiée doit rester figée (ADR-0009/0010), y compris pour ses quiz,
seuils, barèmes et politiques de tentative.

## Décision proposée

1. Chaque ligne `questions` devient une **version immuable** (`lineage_id`, `version_no`, empreinte) ;
   `answers` = options figées de cette version.
2. `quizzes` = identité ; nouvelle table `quiz_versions` portant la politique figée ; `quiz_questions` reçoit
   `quiz_version_id`.
3. Nouvelle table `module_version_quizzes` : une version de module cite des versions de quiz (obligatoire ou
   non pour la complétion). Ajouter ou changer un quiz exige une nouvelle version de module et une nouvelle
   édition.
4. Workflow à cinq états `draft → medical_review → approved → published → archived` ; archivage interdit si
   une édition publiée cite la version.
5. Retrait de sécurité par ajout (`question_safety_retractions`) : exclusion des nouvelles tentatives,
   neutralisation dans les tentatives en cours (option à confirmer), aucune modification des tentatives notées.

## Alternatives

- Tables parallèles `question_versions` / `quiz_version_options` : écartée (redondance avec `questions`/`answers`).
- Versionnement par JSON dans le manifeste d'édition : écartée (ADR-0010 a quitté le manifeste JSON).

## Conséquences

Migrations additives sur des tables vides ; aucune réécriture de 0001–0012 ; les colonnes Phase 1 de
politique de `quizzes` deviennent sans effet (documentées, conservées).
