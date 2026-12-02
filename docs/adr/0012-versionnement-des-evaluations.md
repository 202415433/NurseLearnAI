# ADR-0012 — Versionnement des évaluations par édition

**Statut** : **approuvé** par le porteur de projet le 2026-11-29 (confirmation après intégration des réserves Q-D3,
Q-E1, Q-V1 ; conformité vérifiée : voir PHASE2.3-DECISIONS-REMAINING § 5). Q-V1b et Q-V2 approuvées le même jour et
intégrées ci-dessous. Aucune mise en œuvre à ce jour (migration 0013 non écrite).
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
6. Workflow `draft → medical_review → approved → published → archived` (Q-E1) ; aucune auto-approbation ; archivage
   interdit si une édition publiée cite la version.
6bis. **Brouillon ≠ version figée** : seule une version `draft` est modifiable (par son auteur, `content:create`) ;
   dès `medical_review`, le contenu est gelé pour la relecture ; dès `approved`, la version est **immuable**
   (question, options, corrigé, points, politique) — toute correction crée une nouvelle version `draft` de la même
   lignée. `published` signifie « citée par au moins une édition publiée » (même sens qu'ADR-0010).
6ter. **Versions partagées** : une version de question peut figurer dans plusieurs versions de quiz, une version de
   quiz dans plusieurs versions de module, une version de module dans plusieurs éditions. Comme elles sont immuables
   dès l'approbation, aucune édition ne peut être modifiée par une autre ; l'archivage est refusé tant qu'**une
   seule** édition publiée les cite (`nl:in_use`).
7. **`question_safety_retractions`** (ajout seul, Q-V1) : exclusion des nouvelles tentatives ; neutralisation dans
   les tentatives en cours (points retirés du numérateur et du dénominateur) ; annulation non imputable si le minimum
   de questions valides (`min_valid_questions`, défaut `min(5, nombre de questions)`, figé) ou la couverture des
   objectifs essentiels n'est plus assurée ; jamais de réussite avec un dénominateur nul ; tentatives notées
   immuables et signalées « non fiables » (signal dérivé), exclues des calculs futurs.
8. `form_snapshot` = formulaire apprenant **sans corrigé** ; aucun instantané interne de notation (le corrigé vit
   dans les options immuables de la version).

9. **`question_objectives`** (Q-V1b, approuvée) : lien figé entre une **version** de question et les objectifs
   pédagogiques applicables ; clés étrangères en RESTRICT ; `UNIQUE (question_id, objective_id)` ; l'objectif doit
   appartenir au module (ou à la leçon) concerné, être compatible avec la juridiction et l'établissement de la
   question ; lien immuable dès l'approbation de la version ; un objectif cité par une version approuvée devient
   immuable. Une modification de couverture pédagogique crée une **nouvelle version** de question ; elle ne modifie
   jamais une question figée.
10. **Quiz obligatoire rendu invalide par un retrait (Q-V2, approuvée)** : voir ADR-0013 § « Retrait rendant un
    quiz obligatoire invalide ».

## Alternatives

- Tables parallèles `question_versions` / options versionnées : **écartée** (Q-D3 approuvée : réutilisation de
  `questions` et `answers` ; chaque version porte filiation, numéro, juridiction, traductions, options propres,
  empreinte et protection après publication).
- Versionnement par manifeste JSON : écartée (ADR-0010).

## Conséquences

Migration additive qui **s'arrête** si une des douze tables d'évaluation et de compétences contient une ligne
(aucune suppression automatique ; stratégie de conservation présentée au porteur) ; contraintes de statut et PK remplacées par une
nouvelle migration (aucune réécriture de 0001–0012) ; **5 nouvelles tables** dans 0013 (`quiz_versions`, `module_version_quizzes`, `question_safety_retractions`,
`attempt_status_events`, `question_objectives` — Q-V1b approuvée), soit **84 tables** ; `competency_evidence`
(Q-C1) relève d'une migration de 2.3.5. Juridiction des
questions contrôlée à la validation d'édition comme pour les versions de leçon (0006).
