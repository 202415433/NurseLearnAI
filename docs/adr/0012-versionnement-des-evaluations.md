# ADR-0012 — Versionnement des évaluations par édition

**Statut** : **proposé** (2026-11-29). Orientation acceptée sous réserve le 2026-11-29 ; reste « proposé » tant
que les décisions bloquantes (Q-D3, Q-E1, Q-V1) et l'ADR lui-même ne sont pas explicitement approuvés. Aucune mise en œuvre.
Prolonge [ADR-0009](0009-editions-figees-et-workflow-editorial.md) et [ADR-0010](0010-versions-de-modules-par-edition.md).

## Contexte

Les tables Phase 1 (`questions`, `answers`, `quizzes`, `quiz_questions`) sont modifiables, non versionnées,
non reliées aux éditions, vides et non exposées.

## Décision proposée

1. Chaîne figée : édition → version de module → version de quiz → versions de question → options.
2. Chaque ligne `questions` est une **version immuable** : `lineage_id` (id de la 1re version), `version_no`
   unique par lignée, `derived_from_id` pour une adaptation de juridiction (nouvelle lignée), empreinte SHA-256.
   FR et EN dans la même version ; toute correction crée une nouvelle version. `answers` = options figées de la
   version (identifiants jamais partagés entre versions).
3. `quizzes` = identité (colonnes de politique Phase 1 rendues inertes par garde) ; **`quiz_versions`** porte la
   politique figée (seuil 80 % par défaut, mode `training`/`assessment`, 3 tentatives par défaut, durée
   désactivée par défaut, mélange, `min_valid_questions`, règles de notation).
4. `quiz_questions` : PK remplacée par `(quiz_version_id, question_id)`.
5. **`module_version_quizzes`** : une version de module cite des versions de quiz (`required` facultatif, faux
   par défaut). Changer un quiz exige une nouvelle version de module et une nouvelle édition ; les éditions
   publiées et les inscriptions terminées ne sont jamais modifiées ni rouvertes.
6. Workflow `draft → medical_review → approved → published → archived` ; archivage interdit si une édition
   publiée cite la version.
7. **`question_safety_retractions`** (ajout seul) : exclusion des nouvelles tentatives ; neutralisation dans les
   tentatives en cours ; annulation non imputable sous `min_valid_questions` ; tentatives notées immuables et
   signalées « non fiables » (signal dérivé).
8. `form_snapshot` = formulaire apprenant **sans corrigé** ; aucun instantané interne de notation (le corrigé vit
   dans les options immuables de la version).

## Alternatives

- Tables parallèles `question_versions` / options versionnées : écartée provisoirement (redondance) — Q-D3.
- Versionnement par manifeste JSON : écartée (ADR-0010).

## Conséquences

Migration additive vérifiant que les tables Phase 1 sont vides ; contraintes de statut et PK remplacées par une
nouvelle migration (aucune réécriture de 0001–0012) ; 4 nouvelles tables dans 0013 ; `competency_evidence`
(Q-C1) et un lien figé question → objectif (Q-C2) relèveraient d'une migration de 2.3.5. Juridiction des
questions contrôlée à la validation d'édition comme pour les versions de leçon (0006).
