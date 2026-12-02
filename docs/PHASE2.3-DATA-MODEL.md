# Phase 2.3 — Modèle de données des évaluations (audit et proposition)

> **Statut : proposition, aucune migration, aucun rôle créé.** Base : `main` `acc47ac`, migration en tête
> `0012`. Orientations acceptées sous réserve le 2026-11-29 ; ADR [0012](adr/0012-versionnement-des-evaluations.md),
> [0013](adr/0013-tentatives-et-notation-deterministe.md), [0014](adr/0014-protection-des-reponses.md),
> [0015](adr/0015-competences-evaluees.md) en statut **proposé**. Plan et décisions :
> [PHASE2.3-PLAN](PHASE2.3-PLAN.md).

## 1. Audit des entités existantes

Toutes les tables d'évaluation datent de `0001_core.sql` (Phase 1). **Aucune n'est exposée** par l'API ni
alimentée par les seeds. `nl_api` y a **SELECT au niveau table** (0009 : `GRANT SELECT ON ALL TABLES IN SCHEMA
public TO nl_api`) et aucune écriture. Seuls des déclencheurs de 0003 les concernent (relecteur ≠ auteur des
questions, vérificateur des compétences, cohérence d'établissement des questions de quiz/examen).

| Entité (nom réel) | Colonnes clés | Contraintes / index | Relations | Isolation | Éditions figées | Lacunes pour 2.3 |
|---|---|---|---|---|---|---|
| `questions` | `type` (8 formats), `specialty_id`, `competency_id`, `organization_id`, `level`, `difficulty`, `stem_i18n`, `case_context_i18n`, `explanation_i18n` (obligatoire), `media_resource_id`, `hotspot_spec`, `tags`, `origin` (`human`/`ai_generated`), `status` (`draft`,`in_review`,`approved`,`retired`), `version_no`, `author_id`, `reviewed_by/at` | approuvée ⇒ relecteur horodaté ; `ix_questions_bank`, `ix_questions_competency`, GIN `tags` ; déclencheur 0003 relecteur ≠ auteur | spécialité, compétence, établissement, `answers`, `question_references` | établissement : colonne ; **juridiction : absente** | **aucune** : ligne modifiable, pas d'empreinte, pas de `published`/`archived` ; `media_resource_id` vise l'ancienne table `learning_resources`, pas `media_assets` | filiation des versions, workflow à 5 états, empreinte, juridiction, médias sécurisés, prochaine révision |
| `answers` | `question_id`, `position`, `text_i18n`, `is_correct`, `match_key`, `correct_order`, `feedback_i18n` | `UNIQUE (question_id, position)` | → `questions` (CASCADE) | héritée | aucune | identifiant d'option exposable ; immutabilité ; **corrigé lisible par `nl_api`** |
| `question_references` | `question_id`, `reference_id`, `locator` | PK composée | → `medical_references` (RESTRICT) | — | aucune | exigence « source active et vérifiée » (comme 0006 pour les leçons) |
| `quizzes` | `module_id`, `lesson_id`, `kind` (`practice`,`lesson_check`,`module_final`), `title_i18n`, `pass_mark_pct` (défaut **70**), `shuffle`, `access_tier`, `status` | — | → `modules`, `lessons` (CASCADE) | établissement via le module | **aucune** | versions figées ; politique complète ; lien à une version de module |
| `quiz_questions` | `quiz_id`, `question_id`, `position`, `points` (numeric(6,2) > 0) | **PK (quiz_id, question_id)** ; déclencheur 0003 d'établissement | → `quizzes`, `questions` (RESTRICT) | contrôlée (0003) | aucune | la PK empêche une même version de question dans deux versions d'un même quiz |
| `exams`, `exam_questions` | examens chronométrés, ECOS | — | — | établissement | aucune | **hors périmètre** (Phase 4) |
| `exam_attempts` | `user_id`, `exam_id` XOR `quiz_id`, `status` (`in_progress`,`submitted`,`graded`,`expired`,`voided`), `form_snapshot` (jsonb obligatoire), `started_at`, `expires_at`, `submitted_at`, `score_points`, `max_points`, `score_pct`, `passed`, `graded_by/at` | cible unique ; soumise ⇒ horodatée ; notée ⇒ score ; `score_points ≤ max_points` | → `users` (**CASCADE**), `quizzes` (**CASCADE**), `exams` (CASCADE) | **aucune** | `form_snapshot` permet la reproductibilité (F3.5) | inscription, édition, version de quiz, n° de tentative, idempotence, transitions, cascades destructives |
| `attempt_responses` | `attempt_id`, `question_id`, `response` jsonb, `is_correct`, `points_awarded`, `grader_comment`, `answered_at` | PK (tentative, question) | → `exam_attempts` (**CASCADE**) | via la tentative | aucune | gel après soumission ; validation de format |
| `competencies`, `competency_scopes` | référentiel par spécialité ; portées par métier (`in_scope` … `to_verify`) | code unique | spécialité, métier, source | global | n/a | **aucune donnée** ; **pas de version du référentiel** |
| `learning_objectives`, `objective_competencies` | objectifs ↔ compétences | — | module, leçon | via le module | **non versionnés** | objectifs non figés par édition |
| `competency_assessments` | PK (`user_id`, `competency_id`), `level`, `evidence` jsonb, `verified_by/at` | `verified_in_practice` ⇒ vérificateur ≠ apprenant | → `users` (**CASCADE**), `competencies` (**CASCADE**) | **aucune** | n/a | une seule ligne par apprenant et compétence : pas de preuves multiples ni de provenance relationnelle |
| `enrollments`, `student_progress`, `learning_events` (0005–0012) | inscription (`pending`,`active`,`suspended`,`completed`,`revoked`,`withdrawn`), progression | gardes 0012 ; `user_id` RESTRICT | édition, version de module | établissement (facultatif) et juridiction via l'inscription | conformes | ignorent les quiz |
| `users` | `status` (`pending_verification`,`active`,`suspended`,`deactivated`,`anonymized`), `deleted_at` | — | — | — | — | base existante pour la désactivation et la pseudonymisation |

Constats : (1) le modèle Phase 1 est une banque **modifiable** ; il ne respecte ni les éditions figées ni la
séparation des corrigés ; (2) les tables sont **vides et non exposées** : elles peuvent évoluer par migration
additive (la migration 2.3.1 devra **vérifier qu'elles sont vides** et échouer sinon) ; (3) la réutilisation est
possible **à condition** de remplacer la PK de `quiz_questions`, les contraintes de statut de `questions` et les
cascades destructives — ce qui est une évolution par nouvelle migration, pas une réécriture d'historique.

## 2. Réutilisation : vérification des invariants

| Table réutilisée | Invariant visé | Possible sans affaiblissement ? | Condition |
|---|---|---|---|
| `questions` comme **version** immuable | contenu figé dès `approved` | oui | déclencheur d'immutabilité ; nouveaux statuts ; `lineage_id` ; empreinte |
| `answers` comme options figées | options et corrigé figés avec la version | oui | immutabilité héritée de la version ; CASCADE remplacé par RESTRICT |
| `quizzes` comme **identité** | aucune politique modifiable | oui, avec réserve | `pass_mark_pct`, `shuffle`, `status` Phase 1 deviennent **inertes** : garde refusant toute valeur autre que la valeur par défaut, pour éviter une double source |
| `quiz_questions` | contenu d'une version de quiz | oui | PK → `(quiz_version_id, question_id)` ; clé composite garantissant que la version appartient au quiz |
| `exam_attempts` | tentative liée à inscription, édition, version | oui | colonnes ajoutées, clé composite `(quiz_version_id, quiz_id)`, cascades → RESTRICT, gardes de transition |
| `attempt_responses` | réponses gelées | oui | garde (tentative `in_progress` seulement) |
| `competency_assessments` | indicateur théorique traçable | **partiellement** | PK (utilisateur, compétence) ne permet qu'une ligne : la provenance détaillée exige une table de preuves (décision **Q-C1**, § 3) |

## 3. Modèle proposé

| Élément | Proposition | Nature |
|---|---|---|
| Question (version) | **`questions`** : chaque ligne = version immuable ; `lineage_id`, `version_no`, `derived_from_id`, `jurisdiction_id` (NULL = commun), `content_sha256`, `submitted_at`, `published_at`, `archived_at`, `next_review_due`, `media_asset_id` (→ `media_assets`, rattachement contrôlé comme 2.2.3-e), `competency_framework_version` ; statuts `draft`,`medical_review`,`approved`,`published`,`archived` (Q-E1) | colonnes + contraintes |
| Options | **`answers`** : options figées ; `id` exposé (UUID opaque) ; `is_correct`, `match_key`, `correct_order`, `feedback_i18n` = **corrigé**, illisible par `nl_api` (§ 6) | privilèges + immutabilité |
| Quiz (identité) | **`quizzes`** | réutilisée |
| Quiz (version) | **`quiz_versions`** : `quiz_id`, `version_no`, statut à 5 états, auteur, relecteur, empreinte, **politique figée** (PHASE2.3-ARCHITECTURE § 4) | **nouvelle** |
| Questions d'une version | **`quiz_questions`** + `quiz_version_id`, PK remplacée | réutilisée |
| Rattachement | **`module_version_quizzes`** : `module_version_id`, `quiz_version_id`, `lesson_id` facultatif, `position`, `required` | **nouvelle** |
| Retrait de sécurité | **`question_safety_retractions`** (ajout seul) : version de question, motif, auteur, date | **nouvelle** |
| Tentative | **`exam_attempts`** + `enrollment_id`, `release_id`, `quiz_version_id`, `attempt_no`, `client_request_id`, `submit_request_id`, `grading_rule`, `voided_reason`, `quota_imputable`, `score_units` (entier exact, § 5) | colonnes + gardes |
| Réponses | **`attempt_responses`** : format validé, gel | gardes |
| Journal | **`attempt_status_events`** (ajout seul) : transitions **et** événements (`question_neutralized`, `flagged_unreliable`, `quota_restored`) | **nouvelle** |
| Preuves de compétence | **option A** : `competency_evidence` (ajout seul : apprenant, compétence, tentative, version de quiz, versions de question, juridiction, version du référentiel, résultat) ; **option B** : `competency_assessments.evidence` jsonb seulement | **décision Q-C1** (option A recommandée) |
| Examens, simulations, cartes | inchangés, hors périmètre | — |

Bilan : **5 nouvelles tables** dans 0013 (`question_objectives` approuvée le 2026-11-29, Q-V1b) : 79 → **84** tables ;
`competency_evidence` (Q-C1) en 2.3.5. Aucune table Phase 1 n'est
dupliquée. Alternative écartée (Q-D3, approuvée le 2026-11-29 : réutilisation) : tables parallèles `question_versions`/`quiz_version_options`.

### 3.1 Filiation des versions d'une même question

- `lineage_id` = identifiant de la **première** version (auto-référence pour v1) ; `UNIQUE (lineage_id, version_no)`.
- Nouvelle version : copie de la dernière version de la lignée, `version_no = max + 1` sous verrou de la lignée,
  statut `draft` ; ses options sont **de nouvelles lignes `answers`** (les identifiants d'options ne sont jamais
  partagés entre versions).
- FR et EN vivent dans la **même** version (ADR-0006) : une correction de traduction crée une nouvelle version.
- Adaptation à une autre juridiction : **nouvelle lignée** avec `derived_from_id` (traçabilité, pas d'héritage
  implicite de validation).
- Une seule version `draft` par lignée à la fois ; plusieurs versions `published` peuvent coexister (citées par
  des éditions différentes), comme pour les modules (ADR-0010).

### 3.2 `form_snapshot` : ce qu'il contient, ce qu'il ne contient pas

Le `form_snapshot` actuel est une colonne de `exam_attempts`, donc lisible par `nl_api`. Il devient le
**formulaire apprenant** et ne contient **aucun corrigé** :

```jsonc
{ "schema": 1, "quiz_version_id": "…", "seed": "…",          // graine de mélange
  "questions": [ { "question_id": "<version>", "sha256": "…", "position": 1, "points": "1.00",
                   "type": "matching", "option_order": ["<id>", …], "right_order": ["<id>", …] } ] }
```

Il ne contient ni `is_correct`, ni `match_key`, ni `correct_order`, ni explication, ni rétroaction. Aucun
**instantané interne de notation** n'est nécessaire : le corrigé vit dans les lignes `answers` **immuables** de
la version citée (l'empreinte garantit l'identité). Si un tel instantané devenait nécessaire, il serait stocké
dans une table distincte sans aucun privilège pour `nl_api` (même régime que `answers`).

## 4. Diagrammes

### 4.1 Modèle actuel (Phase 1, non exposé)

```mermaid
erDiagram
  specialties ||--o{ questions : "spécialité"
  competencies ||--o{ questions : "compétence"
  organizations ||--o{ questions : "établissement"
  questions ||--o{ answers : "options + corrigé (CASCADE)"
  questions ||--o{ question_references : "sources"
  modules ||--o{ quizzes : "module (CASCADE)"
  quizzes ||--o{ quiz_questions : "PK quiz+question"
  questions ||--o{ quiz_questions : ""
  users ||--o{ exam_attempts : "CASCADE"
  quizzes ||--o{ exam_attempts : "CASCADE"
  exam_attempts ||--o{ attempt_responses : "CASCADE"
  users ||--o{ competency_assessments : "CASCADE"
  competencies ||--o{ competency_assessments : "CASCADE"
```

### 4.2 Modèle proposé

```mermaid
erDiagram
  program_releases ||--o{ program_release_modules : "édition"
  module_versions ||--o{ program_release_modules : ""
  module_versions ||--o{ module_version_quizzes : "NOUVEAU"
  quiz_versions ||--o{ module_version_quizzes : ""
  quizzes ||--o{ quiz_versions : "NOUVEAU (politique figée)"
  quiz_versions ||--o{ quiz_questions : "PK version+question"
  questions ||--o{ quiz_questions : "version de question"
  questions ||--o{ questions : "lineage_id / derived_from_id"
  questions ||--o{ answers : "options figées, corrigé protégé (RESTRICT)"
  questions ||--o{ question_safety_retractions : "NOUVEAU"
  enrollments ||--o{ exam_attempts : "RESTRICT"
  quiz_versions ||--o{ exam_attempts : "RESTRICT"
  exam_attempts ||--o{ attempt_responses : "RESTRICT, gelées"
  exam_attempts ||--o{ attempt_status_events : "NOUVEAU, ajout seul"
  exam_attempts ||--o{ competency_evidence : "FACULTATIF (Q-C1)"
  competency_evidence }o--|| competency_assessments : "indicateur dérivé"
```

## 5. Représentation exacte des scores

Définition normative : [ADR-0013 § « Unités et formule de réussite »](adr/0013-tentatives-et-notation-deterministe.md).

- `p` = points en centièmes (1 à 999 999) ; `n` ≤ 8 éléments ; unité interne 1/84 000 de point (840 = PPCM de 1 à 8).
- Score d'une question : `p × (840 / n) × k` en **bigint** (`840 / n` : division entière exacte).
- `s` = seuil en centièmes de pour cent (80,00 % ⇒ 8 000 ; 1 ≤ `s` ≤ 10 000).
- Réussite : `max_units > 0` et `score_units × 10 000 ≥ s × max_units` (entiers ; **corrigé le 2026-11-29**, la
  version précédente multipliait par 100 à tort).
- Au plus 200 questions par version ⇒ produits ≤ 1,7 × 10¹⁵, sans dépassement de `bigint`.
- Affichage : `floor(score_units × 10 000 / max_units)` centièmes de pour cent, deux décimales (troncature).

## 6. Invariants SQL visés (2.3.1)

1. Version de question ou de quiz `approved`/`published` **immuable** (contenu, options, corrigé, barème,
   politique) ; empreinte SHA-256 ; relecteur ≠ auteur ; publication ⇒ prochaine révision datée.
2. Une version de module ne cite que des versions de quiz approuvées, composées de versions de question
   approuvées ; programme médical ⇒ chaque question cite une source **active et vérifiée**.
3. Archivage interdit si une édition publiée cite la version (`nl:in_use`, comme 0006).
4. Tentative : inscription **active** de l'apprenant, édition et version de quiz **citée** par l'édition ; une
   seule tentative `in_progress` par (inscription, version de quiz) (index unique partiel).
5. Transitions contrôlées, journal en ajout seul ; tentative close **immuable** ; réponses gelées.
6. Score, réussite, `points_awarded`, `is_correct` écrits **uniquement** par la fonction de notation.
7. `nl_api` **ne peut pas lire** les colonnes de corrigé : `REVOKE SELECT ON TABLE` puis `GRANT SELECT (colonnes
   autorisées)` (une révocation de colonne seule serait **sans effet** face au droit de table de 0009).
8. `verified_in_practice` impossible depuis une évaluation ; `theory_proficient` uniquement selon ADR-0015.
9. Aucune cascade destructive sur l'historique d'évaluation : `user_id`, `quiz_id`, `attempt_id`, compétence →
   **RESTRICT** ; suppression de compte = désactivation puis pseudonymisation (PHASE2.3-SECURITY § 6).
