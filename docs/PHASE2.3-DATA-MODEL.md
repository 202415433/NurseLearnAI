# Phase 2.3 — Modèle de données des évaluations (audit et proposition)

> **Statut : proposition, aucune migration.** Base : `main` `acc47ac`, tête 0012 (79 tables). Décisions
> associées : [ADR-0012](adr/0012-versionnement-des-evaluations.md),
> [ADR-0013](adr/0013-tentatives-et-notation-deterministe.md),
> [ADR-0014](adr/0014-protection-des-reponses.md), [ADR-0015](adr/0015-competences-evaluees.md) (toutes
> **proposées**). Plan : [PHASE2.3-PLAN](PHASE2.3-PLAN.md).

## 1. Audit des entités existantes

Toutes les tables d'évaluation datent de `0001_core.sql` (Phase 1). **Aucune n'est exposée** par l'API, aucune
n'est alimentée par les seeds, `nl_api` n'y a que **SELECT** (0009, « tables des phases futures : chaque phase
accordera ses droits dans sa propre migration »). Seuls des déclencheurs de 0003 les concernent (relecteur des
questions, vérificateur de compétences, cohérence d'établissement des questions de quiz/examen).

| Entité (nom réel) | Colonnes clés | Contraintes / index | Relations | Isolation | Éditions figées | Lacunes pour 2.3 |
|---|---|---|---|---|---|---|
| `questions` | `type` (8 formats), `specialty_id`, `competency_id`, `organization_id`, `level`, `difficulty`, `stem_i18n`, `case_context_i18n`, `explanation_i18n` (obligatoire), `media_resource_id`, `hotspot_spec`, `tags`, `origin` (`human`/`ai_generated`), `status` (`draft`,`in_review`,`approved`,`retired`), `version_no`, `author_id`, `reviewed_by/at` | approuvée ⇒ relecteur horodaté ; `ix_questions_bank`, `ix_questions_competency`, GIN `tags` ; déclencheur 0003 relecteur ≠ auteur | spécialité, compétence, établissement, `answers`, `question_references` | établissement : colonne présente ; **juridiction : absente** | **aucune** : une ligne est modifiable, pas d'empreinte, pas d'état `published`/`archived`, `media_resource_id` vise l'ancienne table `learning_resources` et non `media_assets` | identité stable des versions, workflow à 5 états, empreinte, juridiction, médias sécurisés, date de prochaine révision |
| `answers` | `question_id`, `position`, `text_i18n`, `is_correct`, `match_key`, `correct_order`, `feedback_i18n` | `UNIQUE (question_id, position)` | → `questions` (CASCADE) | héritée de la question | aucune | identifiant d'option stable exposable ; immutabilité ; **colonnes de corrigé lisibles par `nl_api`** |
| `question_references` | `question_id`, `reference_id`, `locator` | PK composée | → `medical_references` (RESTRICT) | — | aucune | exigence « source active et vérifiée » pour un contenu médical (comme 0006 pour les leçons) |
| `quizzes` | `module_id`, `lesson_id`, `kind` (`practice`,`lesson_check`,`module_final`), `title_i18n`, `pass_mark_pct` (défaut **70**), `shuffle`, `access_tier`, `status` (`draft`,`published`,`archived`) | — | → `modules`, `lessons` (CASCADE) | établissement via le module | **aucune** : seuil et mélange modifiables ; pas de version | versions figées ; politique de tentative complète ; lien à une **version de module** |
| `quiz_questions` | `quiz_id`, `question_id`, `position`, `points` (numeric(6,2) > 0) | PK (quiz, question) ; déclencheur 0003 d'établissement | → `quizzes`, `questions` (RESTRICT) | contrôlée (0003) | aucune | rattachement à une version de quiz, pas à un quiz modifiable |
| `exams`, `exam_questions` | examens chronométrés, plan de tirage, barème ECOS | — | programme, module, établissement | établissement | aucune | **hors périmètre 2.3** (Phase 4, F3.4/F3.8) : non utilisés |
| `exam_attempts` | `user_id`, `exam_id` XOR `quiz_id`, `status` (`in_progress`,`submitted`,`graded`,`expired`,`voided`), `form_snapshot` (obligatoire), `started_at`, `expires_at`, `submitted_at`, `score_points`, `max_points`, `score_pct`, `passed`, `graded_by/at` | cible unique ; soumise ⇒ horodatée ; notée ⇒ score et réussite ; `score_points ≤ max_points` ; index utilisateur / quiz | → `users` (**CASCADE**), `quizzes` (**CASCADE**) | **aucune** (ni inscription, ni édition, ni établissement) | `form_snapshot` permet la reproductibilité (F3.5) ; aucune immutabilité après notation | inscription, édition, version de quiz, numéro de tentative, idempotence, garde de transitions, suppression en cascade incompatible avec la conservation |
| `attempt_responses` | `attempt_id`, `question_id`, `response` (jsonb), `is_correct`, `points_awarded`, `grader_comment`, `answered_at` | PK (tentative, question) | → `exam_attempts` (CASCADE), `questions` | via la tentative | aucune | gel après soumission ; validation du format ; pas de journal des modifications |
| `competencies`, `competency_scopes` | référentiel par spécialité ; `domain` (`knowledge`,`skill`,`attitude`), `risk_level`, `is_regulated_act` ; portée par métier (`in_scope` … `to_verify`) | code unique | spécialité, métier, source | référentiel global | n/a | **aucune donnée** (portées PAB proposées « to_verify », non insérées) |
| `learning_objectives`, `objective_competencies` | objectifs de module/leçon (taxonomie de Bloom) ↔ compétences | — | module, leçon | via le module | **non versionnés** (globaux) | objectifs d'une version de module/quiz ; aujourd'hui non figés par édition |
| `competency_assessments` | `user_id`, `competency_id`, `level` (`not_assessed`,`emerging`,`developing`,`theory_proficient`,`verified_in_practice`), `evidence` jsonb, `verified_by/at` | `verified_in_practice` ⇒ vérificateur ≠ apprenant (CHECK + déclencheur 0003) | utilisateur, compétence | **aucune** (ni établissement, ni juridiction) | n/a | provenance des preuves, distinction théorie / pratique, isolation des lecteurs |
| `review_cards` | répétition espacée | — | question | — | — | **hors périmètre** (Phase 3, F2.7) |
| `student_progress`, `learning_events`, `enrollments` (0005–0012) | progression par inscription, module, version de leçon ; `nl_enrollment_completion` | gardes 0012 | édition, version de module | établissement et juridiction via l'inscription (0012) | conformes | ne connaissent pas les quiz : complétion de module = leçons obligatoires seulement |
| `module_versions` et liens (0006) | versions immuables de modules, citées par les éditions | gardes 0006, `nl_module_version_in_published_release` | édition | établissement du module | conformes | ne citent pas de quiz |

**Constats** : (1) le modèle Phase 1 est un modèle « banque de questions modifiable » ; il ne respecte ni les
éditions figées (ADR-0009/0010) ni la séparation des corrigés ; (2) les tables sont **vides et non exposées** :
on peut les faire évoluer par migrations additives (colonnes, contraintes, déclencheurs, privilèges de colonne)
**sans réécrire de données** ; (3) aucune table nouvelle n'est nécessaire pour les quiz et les questions
eux-mêmes ; trois tables de liaison et deux journaux le sont (ci-dessous).

## 2. Modèle proposé (réutilisation maximale, aucune table redondante)

Principe : **réutiliser les tables Phase 1 comme tables de versions immuables**, à l'image de `lesson_versions`,
et ne créer que les liens indispensables vers les éditions (ADR-0012).

| Élément | Proposition | Nature |
|---|---|---|
| Question (version) | **`questions`** : chaque ligne devient une **version immuable** ; ajout de `lineage_id` (identité stable = id de la 1re version), `jurisdiction_id` (NULL = commun), `content_sha256`, `submitted_at`, `published_by/at`, `archived_at`, `next_review_due`, `media_asset_id` (→ `media_assets`, rattachement contrôlé comme 2.2.3-e) ; statuts alignés sur le workflow à 5 états (`draft`,`medical_review`,`approved`,`published`,`archived`) — `in_review` et `retired` remplacés **par une migration additive** (table vide) | colonnes + contraintes |
| Options de réponse | **`answers`** = options **figées** de la version de question ; `id` = identifiant exposé (opaque) ; `is_correct`, `match_key`, `correct_order`, `feedback_i18n` = **corrigé** (privilège de colonne retiré à `nl_api`, ADR-0014) | privilèges + garde d'immutabilité |
| Quiz (identité) | **`quizzes`** = identité stable (module, leçon, nature) ; les colonnes de politique Phase 1 (`pass_mark_pct`, `shuffle`, `status`) deviennent **sans effet** (documentées, non supprimées) | réutilisée |
| Quiz (version) | **`quiz_versions`** (nouvelle) : `quiz_id`, `version_no`, workflow à 5 états, auteur ≠ relecteur, empreinte, **politique figée** (§ 4 de PHASE2.3-ARCHITECTURE) | **nouvelle** (justifiée : une version de politique ne peut pas vivre dans la ligne d'identité) |
| Questions d'une version | **`quiz_questions`** réutilisée en **`quiz_version_id`** + `question_id` (version) + `position` + `points` (numeric exact) — la colonne `quiz_id` reste pour l'identité | colonne ajoutée |
| Rattachement pédagogique | **`module_version_quizzes`** (nouvelle) : `module_version_id`, `quiz_version_id`, `lesson_id` facultatif, `position`, `required` | **nouvelle** (même logique que `module_version_lessons`) |
| Retrait de sécurité | **`question_safety_retractions`** (nouvelle, ajout seul) : version de question retirée, motif, auteur | **nouvelle** (comme `program_release_retractions`) |
| Tentative | **`exam_attempts`** réutilisée : ajout `enrollment_id`, `release_id`, `quiz_version_id`, `attempt_no`, `client_request_id`, `grading_rule`, `voided_reason` ; `user_id` et `quiz_id` passent en **RESTRICT** par contrainte additive (nouvelle clé étrangère, l'ancienne étant remplacée dans une migration documentée) ; statuts conservés (`voided` = annulée) | colonnes + gardes |
| Réponses | **`attempt_responses`** réutilisée : `response` validé par format ; gel après soumission ; `points_awarded` exact | gardes |
| Journal des tentatives | **`attempt_status_events`** (nouvelle, ajout seul) : comme `enrollment_status_events` | **nouvelle** |
| Compétences | `competency_assessments` réutilisée ; preuves théoriques **calculées** et tracées (ADR-0015) ; `verified_in_practice` **jamais** alimenté par un quiz | gardes |
| Objectifs | `learning_objectives` + `objective_competencies` réutilisées ; un quiz/question cite des objectifs et compétences ; la version de question fige `competency_id` | réutilisées |
| Examens, simulations, cartes de révision | **inchangés, hors périmètre** | — |

Bilan : **4 nouvelles tables** (`quiz_versions`, `module_version_quizzes`, `question_safety_retractions`,
`attempt_status_events`) au lieu d'une refonte complète ; aucune table Phase 1
dupliquée. Alternative écartée (à confirmer, décision **Q-D3**) : tables parallèles `question_versions` /
`quiz_version_options`, qui laisseraient `questions` et `answers` redondantes.

## 3. Diagramme — modèle actuel (Phase 1, non exposé)

```mermaid
erDiagram
  specialties ||--o{ questions : "spécialité"
  competencies ||--o{ questions : "compétence (facultatif)"
  organizations ||--o{ questions : "établissement (facultatif)"
  questions ||--o{ answers : "options + corrigé"
  questions ||--o{ question_references : "sources"
  modules ||--o{ quizzes : "module"
  quizzes ||--o{ quiz_questions : ""
  questions ||--o{ quiz_questions : ""
  users ||--o{ exam_attempts : "CASCADE"
  quizzes ||--o{ exam_attempts : "CASCADE"
  exam_attempts ||--o{ attempt_responses : ""
  competencies ||--o{ competency_assessments : ""
  users ||--o{ competency_assessments : ""
  learning_objectives ||--o{ objective_competencies : ""
  competencies ||--o{ objective_competencies : ""
```

## 4. Diagramme — modèle proposé (2.3, après approbation)

```mermaid
erDiagram
  program_releases ||--o{ program_release_modules : "édition"
  module_versions ||--o{ program_release_modules : ""
  module_versions ||--o{ module_version_quizzes : "NOUVEAU"
  quiz_versions ||--o{ module_version_quizzes : ""
  quizzes ||--o{ quiz_versions : "NOUVEAU : versions figées + politique"
  quiz_versions ||--o{ quiz_questions : "quiz_version_id (ajouté)"
  questions ||--o{ quiz_questions : "version de question"
  questions ||--o{ answers : "options figées ; corrigé protégé"
  questions ||--o{ question_safety_retractions : "NOUVEAU"
  enrollments ||--o{ exam_attempts : "enrollment_id (ajouté)"
  quiz_versions ||--o{ exam_attempts : "quiz_version_id (ajouté)"
  exam_attempts ||--o{ attempt_responses : "gelées après soumission"
  exam_attempts ||--o{ attempt_status_events : "NOUVEAU, ajout seul"
  exam_attempts ||..o{ competency_assessments : "preuve théorique calculée"
```

## 5. Invariants SQL visés (2.3.1)

1. Une version de question ou de quiz `approved`/`published` est **immuable** (contenu, options, corrigé,
   barème, politique) ; empreinte SHA-256 ; relecteur ≠ auteur ; publication ⇒ prochaine révision datée.
2. Une version de module ne cite que des versions de quiz **approuvées** dont toutes les versions de question
   sont approuvées ; pour un programme médical, chaque question cite une source **active et vérifiée**.
3. Une version de question ou de quiz n'est archivable que si **aucune** édition publiée ne la cite
   (fonctions `nl_*_in_published_release`, comme 0006).
4. Une tentative cite une inscription **active** de l'apprenant, une édition et une version de quiz **citée par
   cette édition** ; une seule tentative `in_progress` par (inscription, version de quiz).
5. Transitions de tentative contrôlées (garde, journal en ajout seul) ; tentative soumise/notée/expirée/annulée
   **immuable** ; réponses gelées après soumission.
6. Score calculé **uniquement** par une fonction SECURITY DEFINER ; `nl_api` n'écrit jamais `score_*`,
   `passed`, `points_awarded`, `is_correct`.
7. `nl_api` ne lit jamais les colonnes de corrigé (`answers.is_correct`, `match_key`, `correct_order`,
   `feedback_i18n`, `questions.explanation_i18n`) : privilèges de colonne ; restitution par fonction après
   soumission selon la politique.
8. `competency_assessments.level = 'verified_in_practice'` **impossible** depuis une évaluation (déclencheur
   d'origine) ; un quiz ne produit au plus que `theory_proficient`.
9. Suppressions : aucune ; tentatives et réponses conservées (RESTRICT), rétention à définir (AIPD, L5).
