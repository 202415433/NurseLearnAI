# Phase 2.3.1 — Matrice de traçabilité des exigences (modèle SQL et invariants, migration 0013)

> **Statut : implémentée et validée sous Windows** sur la branche locale `phase-2.3.1-assessment-model`
> (non poussée). Passage officiel `scripts/validate-phase2.3.1.ps1` du 2026-12-03 (16 h 46 – 18 h 05, commit
> `649dd70`) : **46 / 46 contrôles 2.3.1 et 0 échec dans toute la chaîne 2.2.6-a → 1.2** (566 contrôles au total).
> La phase 2.3.1 n'est **ni poussée ni fusionnée**. **Audit complémentaire du 2026-12-03**
> ([AUDIT-PHASE2.3.1-SECURITE](AUDIT-PHASE2.3.1-SECURITE.md)) : trois écarts (EX-44 à EX-46) ; corrections
> **autorisées le 2026-12-06**, développées et testées en isolation ; **nouvelle validation Windows complète en
> attente** — le processus reste arrêté avant le push jusqu'à ce passage.
>
> Règle (approuvée le 2026-12-02, [plan 2.3](PHASE2.3-PLAN.md) § 6) : chaque ligne reçoit un statut parmi
> **Livrée et testée**, **Livrée mais non testée**, **Reportée avec approbation**, **Non livrée**, **Bloquée**.
> Toute ligne autre que « Livrée et testée » ou « Reportée avec approbation » arrête le processus avant le push.
> Aucune exigence ne disparaît : les exigences réduites ou reportées restent listées avec leur motif.

## 1. Sources de référence

| Décision | Document normatif |
|---|---|
| Versionnement, chaîne figée, Q-D3, Q-E1, Q-V1, Q-V1b | [ADR-0012](adr/0012-versionnement-des-evaluations.md) |
| Tentatives, quota, Q-A2, Q-M1, Q-V2, notation exacte, courses | [ADR-0013](adr/0013-tentatives-et-notation-deterministe.md) |
| Protection des corrigés, Q-S3 | [ADR-0014](adr/0014-protection-des-reponses.md) ; matrice [READINESS § 4.5](PHASE2.3.1-READINESS.md) |
| Plan de 0013, conditions O-1 à O-11 | [PHASE2.3.1-READINESS](PHASE2.3.1-READINESS.md) §§ 5, 8 |
| **Arbitrages M1 et M2** et périmètre de l'implémentation | autorisation conditionnelle du 2026-12-02 (« Autorisation conditionnelle d'implémentation — Phase 2.3.1 ») |

## 2. Arbitrages de l'autorisation du 2026-12-02

### 2.1 M1 — écriture des liens `question_objectives` des brouillons

Retenu : **fonction SQL contrôlée** `nl_question_objective_set(question, objectif, attacher)`, SECURITY DEFINER,
propriétaire `nl_owner`, `SET search_path = public, pg_temp`, EXECUTE révoqué à PUBLIC et accordé à `nl_api`
seulement. `nl_api` n'a **aucun** droit d'écriture direct sur la table.

| Exigence M1 | Réalisation | Preuve (test) |
|---|---|---|
| INSERT seulement sur une version modifiable | verrou `FOR UPDATE` de la question, refus hors `draft` (`nl:not_draft`) ; garde de table `trg_question_objectives_guard` (même règle pour toute écriture) | `test_s34_s35_question_objectives_controlled_function` |
| DELETE seulement pour détacher un lien de brouillon | `p_attach = false` ; refus hors `draft` | idem |
| Aucune modification des versions figées | garde de table + `trg_learning_objectives_frozen` (objectif cité immuable) | idem ; `test_s36_…` |
| Aucune incohérence de juridiction ou d'établissement | objectif du même module, portée d'établissement, même spécialité | idem |
| Aucun doublon | PK `(question_id, objective_id)` ; fonction idempotente (renvoie `false` sans effet) | idem |
| Aucun contournement SQL direct | aucun INSERT/UPDATE/DELETE/TRUNCATE pour `nl_api` ; UPDATE refusé par la garde ; TRUNCATE refusé par déclencheur | `test_s34_…`, `test_s09_direct_writes_refused_to_api`, `post_2_3_1.sql` |
| Verrou transactionnel, protection des courses | `FOR UPDATE` sur la question ; la garde prend `FOR SHARE` | `test_race_link_versus_approval` (deux connexions) |
| Audit des mutations | `audit_logs` `question.objective_linked` / `question.objective_unlinked` | `test_s34_…` |
| Table possédée par `nl_owner` | `nl_enforce_ownership()` en fin de migration | `test_s40_s41_s42_assessment_owner_role`, `post_2_3_1.sql` |
| `nl_assessment_owner` en lecture seule, sans écriture éditoriale | **aucun droit accordé en 2.3.1** (plus restrictif que la lecture seule prévue : aucune fonction de ce rôle n'existe encore) | `test_s40_…` (aucun objet, aucun privilège) |
| Aucun TRUNCATE, ALTER ni délégation pour les rôles applicatifs | catalogue | `test_s20_s43_…`, `post_2_3_1.sql` |
| Matrices de privilèges et de traçabilité à jour | READINESS § 4.6 ; ce document | — |
| Arrêt si extension substantielle de privilège | aucune extension : un EXECUTE ciblé remplace un INSERT/DELETE de table | — |

### 2.2 M2 — clés étrangères vers l'historique : RESTRICT ciblé

Toutes les modifications sont dans 0013 ; 0001 à 0012 sont inchangées. Les noms de contraintes sont conservés.
Légende : `c` CASCADE, `n` SET NULL, `r` RESTRICT/NO ACTION.

| Table | Contrainte | Table référencée | Avant | Après | Justification | Impact | Test |
|---|---|---|---|---|---|---|---|
| `answers` | `answers_question_id_fkey` | `questions` | c | **RESTRICT** | options d'une version figée = preuve | supprimer une question ayant des options exige de supprimer les options d'abord (brouillon seulement) | S-13 |
| `question_references` | `question_references_question_id_fkey` | `questions` | c | **RESTRICT** | sources médicales d'une version | idem | S-13 |
| `questions` | `questions_organization_id_fkey` | `organizations` | c | **RESTRICT** | un établissement ne peut effacer des versions citées | suppression d'établissement refusée s'il a des questions | S-48 |
| `questions` | `questions_competency_id_fkey` | `competencies` | n | **RESTRICT** | SET NULL modifierait une version figée | idem pour une compétence citée | S-48 |
| `questions` | `questions_author_id_fkey` | `users` | n | **RESTRICT** | auteur = traçabilité éditoriale | compte d'auteur non supprimable (désactivation à utiliser) | S-48 |
| `questions` | `questions_media_resource_id_fkey` | `learning_resources` | n | **RESTRICT** | colonne Phase 1 inerte ; SET NULL modifierait une version | ressource citée non supprimable | S-48 |
| `quizzes` | `quizzes_module_id_fkey`, `quizzes_lesson_id_fkey` | `modules`, `lessons` | c | **RESTRICT** | le quiz porte les versions de quiz et les tentatives | module/leçon ayant des quiz non supprimable | S-13 |
| `quiz_questions` | `quiz_questions_quiz_id_fkey` | `quizzes` | c | **RESTRICT** | composition d'une version figée | — | S-13 |
| `exam_attempts` | `exam_attempts_user_id_fkey` | `users` | c | **RESTRICT** | résultats historiques | compte ayant des tentatives non supprimable | S-13 |
| `exam_attempts` | `exam_attempts_quiz_id_fkey` | `quizzes` | c | **RESTRICT** | idem | — | S-13 |
| `exam_attempts` | `exam_attempts_exam_id_fkey` | `exams` | c | **RESTRICT** | idem (colonne Phase 1) | — | S-13 |
| `exam_attempts` | `exam_attempts_graded_by_fkey` | `users` | n | **RESTRICT** | SET NULL modifierait une tentative close | — | S-48 |
| `attempt_responses` | `attempt_responses_attempt_id_fkey` | `exam_attempts` | c | **RESTRICT** | réponses = preuve | — | S-13 |
| `learning_objectives` | `…_module_id_fkey`, `…_lesson_id_fkey` | `modules`, `lessons` | c | **RESTRICT** | objectifs figés (Q-V1b) | — | S-48 |
| `objective_competencies` | `…_objective_id_fkey`, `…_competency_id_fkey` | `learning_objectives`, `competencies` | c | **RESTRICT** | référentiel figé | — | S-48 |
| `competency_assessments` | `…_user_id_fkey`, `…_competency_id_fkey` | `users`, `competencies` | c | **RESTRICT** | preuves d'évaluation | — | S-13 |
| `competency_scopes` | `…_competency_id_fkey`, `…_profession_id_fkey` | `competencies`, `professions` | c | **inchangé** | configuration du référentiel, pas une preuve ; la compétence elle-même est protégée par les RESTRICT ci-dessus | aucun | — |
| `competency_scopes` | `…_reference_id_fkey` | `medical_references` | n | **inchangé** | configuration ; aucune version figée ne lit cette colonne | aucun | — |
| clés déjà RESTRICT (`attempt_responses.question_id`, `quiz_questions.question_id`, `questions.reviewed_by`, `specialty_id`, `competencies.specialty_id`, `question_references.reference_id`, `competency_assessments.verified_by`) | — | — | r | inchangé | déjà conformes | aucun | — |

Nouvelles tables : toutes leurs clés sont RESTRICT, sauf `module_version_quizzes → module_versions` (CASCADE,
même règle que `module_version_lessons` en 0006 : seule une version de module **brouillon** est supprimable, ses
gardes l'imposent). `verify_head.sql` et `post_2_3_1.sql` refusent toute clé `c`/`n` restante sur les tables
protégées.

## 3. Matrice des exigences

Colonnes demandées : Id · Exigence · Source (ADR/décision) · Table · Colonne · Contrainte · Fonction · Déclencheur ·
Test positif · Test adversarial · Critère d'acceptation · Résultat · Preuve · Statut.
Abréviations : `0013` = `database/schema/0013_assessment_versioning.sql` ; tests = `database/tests/test_assessment_0013.py`
(nom abrégé) ; « Local » = suite complète exécutée dans le conteneur (258 tests SQL, 167 tests API, 0 échec).
« Windows » = passage officiel du 2026-12-03 (journal `phase2.3.1-20261203-164633.log`, 0 échec).

| Id | Exigence | Source | Table | Colonne | Contrainte | Fonction | Déclencheur | Test positif | Test adversarial | Critère | Résultat | Preuve | Statut |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| EX-01 | Réutiliser les tables Phase 1, exactement 5 nouvelles tables (84) | ADR-0012 ; Q-D3 | 5 nouvelles | — | — | — | — | `s27_structure` | — | 84 tables ; aucune table parallèle | Local et Windows : réussi | `verify_head` « OK : 84 tables » | Livrée et testée |
| EX-02 | Garde d'entrée : refus si l'une des 12 tables a une ligne ; aucune conversion ni suppression | READINESS § 5 ét. 0 | 12 tables | — | — | bloc `DO` (`nl:data_present`) | — | `s27` | `s26_entry_guard` | une ligne ⇒ migration refusée, base intacte | Local et Windows : réussi | test | Livrée et testée |
| EX-03 | Version de question : lignée, numéro unique, filiation, juridiction, SHA-256, un brouillon par lignée | ADR-0012 d.2 | `questions` | `lineage_id`, `version_no`, `derived_from_id`, `jurisdiction_id`, `content_sha256` | `uq_questions_lineage_version`, `ux_questions_one_draft_per_lineage`, `ck_questions_derivation` | `nl_question_sha256` | `trg_questions_10_insert` (verrou consultatif) | `s28_lineage` | `s28`, `s11_s31` | doublon et 2e brouillon refusés ; empreinte reproductible | Local et Windows : réussi | test | Livrée et testée |
| EX-04 | Workflow 5 états, relecteur ≠ auteur | ADR-0012 d.6 ; Q-E1 | `questions` | `status`, `reviewed_by`, `submitted_at`, `published_*`, `archived_at`, `next_review_due` | `ck_questions_status`, `…_reviewed`, `…_reviewer`, `…_published`, `…_archived` | `nl_transition_allowed`, `nl_check_transition_actor` (0005) | `trg_questions_20_workflow`, `trg_questions_90_log` | `s29_workflow` | `s29_workflow` (auto-relecture, trace forgée) | graphe respecté | Local et Windows : réussi | test ; `test_business_rules` adapté | Livrée et testée |
| EX-04b | Formats QCU, QCM, Vrai/Faux, Association (≤ 8 paires) ; réponse courte reportée | M16 | `questions`, `answers` | `type`, `match_key` | — | `nl_question_validate`, `nl_question_type_open` | `trg_questions_20_workflow` | `s29_formats` | `s29_formats`, `matching_and_multiple_choice` | structure invalide refusée à la soumission | Local et Windows : réussi | test | Livrée et testée ; réponse courte : reportée (autorisation du 2026-12-02) |
| EX-05 | Politique figée de version de quiz ; colonnes Phase 1 de `quizzes` inertes | ADR-0012 d.3 ; Q-V1 | `quiz_versions`, `quizzes` | `pass_threshold_bp`, `max_attempts`, `time_limit_seconds`, `min_valid_questions`, … | `ck_quiz_versions_*`, `UNIQUE (quiz_id, version_no)` | `nl_quiz_version_validate` | `nl_quiz_identity_guard` | `s30_policy` | `s30_policy` | bornes ; écriture inerte refusée | Local et Windows : réussi | test | Livrée et testée |
| EX-06 | Options figées propres à chaque version | ADR-0012 d.2 | `answers` | — | — | — | `trg_answers_guard` | `s11_s31` | `s11_s31` | version figée non modifiable | Local et Windows : réussi | test | Livrée et testée |
| EX-07 | Chaîne figée édition → module → quiz → questions → options, versions approuvées seulement | ADR-0012 d.1, 5 | `module_version_quizzes`, `quiz_questions` | `quiz_version_id` | FK composites `(id, quiz_id)`, `(id, module_id)` | `nl_module_version_assessments`, `nl_release_assessments`, `nl_publish_cited_quiz_versions` | `trg_module_version_quizzes_*`, `trg_program_releases_30_assessments`, trig. 95 | `s32_chain`, `api_connection_publishes` | `s32_chain` | version non approuvée refusée ; publication en connexion `nl_api` réelle | Local et Windows : réussi | tests | Livrée et testée |
| EX-08 | Immutabilité des versions figées | ADR-0012 d.6bis, 9 | questions, answers, quiz_versions, quiz_questions, question_objectives | — | — | — | gardes de mise à jour | `s11_s31` | `s11_s31`, `race_option_edit_versus_submission` | toute modification refusée | Local et Windows : réussi | tests | Livrée et testée |
| EX-09 | Archivage refusé si cité par une édition publiée ; publication en cascade | ADR-0012 d.6ter | questions, quiz_versions | — | — | `nl_quiz_version_in_published_release` | workflow | `s29_versions_in_use` | idem | `nl:in_use` | Local et Windows : réussi | test | Livrée et testée |
| EX-10 | Juridiction des questions compatible | ADR-0012 | `questions` | `jurisdiction_id` | — | `nl_release_assessments` | trig. 30 édition | `s15_s16` | `s15_s16` | autre juridiction refusée | Local et Windows : réussi | test | Livrée et testée |
| EX-11 | Isolation entre établissements | READINESS ét. 7 | questions, quiz_questions | `organization_id` | — | `nl_quiz_org` | `trg_quiz_questions_05_guard` | `s15_s16` | `s15_question_of_another_org` | référence croisée refusée | Local et Windows : réussi | tests | Livrée et testée |
| EX-12 | Tentative liée à une inscription active, citée par l'édition | DATA-MODEL § 6.4 | `exam_attempts` | `enrollment_id`, `release_id`, `quiz_version_id` | `fk_exam_attempts_enrollment`, `ck_exam_attempts_quiz_context` | `nl_learning_access` | `trg_exam_attempts_10_guard` | `s17_s18_t45` | idem | hors inscription, autre utilisateur, édition retirée : refusés | Local et Windows : réussi | test | Livrée et testée |
| EX-13 | Graphe des transitions, tentative close immuable, réponses gelées | ADR-0013 ; Q-A2 | exam_attempts, attempt_responses | `status` | `ck_exam_attempts_*` | `nl_response_shape_ok` | guard, `nl_attempt_response_guard`, `nl_exam_attempt_journal` | `s38_transitions` | `s38`, `responses_shape_freeze` | hors graphe refusé ; un événement par transition | Local et Windows : réussi | tests | Livrée et testée |
| EX-14 | Une seule tentative en cours ; idempotence | ADR-0013 d.3 | exam_attempts | `client_request_id` | `ux_exam_attempts_one_in_progress`, `uq_exam_attempts_client_request` | — | guard (verrou `FOR UPDATE` de l'inscription) | `s07` | `s07` (concurrence) | une seule tentative | Local et Windows : réussi | test 2 connexions | Livrée et testée |
| EX-15 | Historique en ajout seul | ADR-0013 d.1 | attempt_status_events, question_safety_retractions | — | — | `nl_attempt_events_origin` | append-only, no-truncate | `s38` | `s14_s39` (UPDATE/DELETE refusés) | refus | Local et Windows : réussi | tests | Livrée et testée |
| EX-16 | Retrait de sécurité : exclusion des nouvelles tentatives, validité recalculée, motif, audit sans motif | ADR-0013 d.8 ; Q-V1 | question_safety_retractions | `reason`, `retracted_by` | `UNIQUE (question_id)` | `nl_question_retract`, `nl_quiz_version_validity` | append-only | `s41_quiz_with_retraction_stays_valid` | `s14_s39` | résultat noté intact ; quiz bloqué sous le minimum | Local et Windows : réussi | tests | **Livré et testé** : enregistrement du retrait, motif, audit sans motif, ajout seul, validité recalculée, blocage des nouvelles tentatives. **Reporté avec approbation (2026-12-03) à 2.3.2** : annulation non imputable des tentatives en cours, neutralisation dans la notation, restitution du quota |
| EX-17 | Lien question → objectif (M1) | ADR-0012 d.9 ; Q-V1b ; M1 | question_objectives | — | PK, FK RESTRICT | `nl_question_objective_set` | `trg_question_objectives_guard`, no-truncate | `s34_s35` | `s34_s35`, `race_link_versus_approval` | voir § 2.1 | Local et Windows : réussi | tests | Livrée et testée |
| EX-18 | Couverture des objectifs essentiels sur référentiel figé | ADR-0012 d.9 | quiz_versions, learning_objectives | `essential_objective_ids` | ≤ 50 | `nl_quiz_version_validity` | `trg_learning_objectives_frozen` | `s36` | `s36` | perte de couverture ⇒ quiz bloqué ; objectif cité immuable | Local et Windows : réussi | test | Livrée et testée |
| EX-19 | Quiz obligatoire ⇒ mode `assessment` | ADR-0013 d.5 ; Q-M1 | module_version_quizzes | `required` | — | — | `nl_module_version_quizzes_guard`, garde de quiz_versions | `t75` | `t75` | refus | Local et Windows : réussi | test | Livrée et testée |
| EX-20 | Q-V2 : invariants SQL du blocage pédagogique | ADR-0013 ; Q-V2 | exam_attempts, enrollments | — | — | guard (`nl:quiz_blocked`) | guard | `s14_s39` | `s14_s39` | aucune tentative, réussite, complétion, transfert ni réouverture | Local et Windows : réussi | test | **Livré et testé** : règles 1, 4, 5, 7, 8, 9, 10, 14, 15. **Reporté avec approbation (2026-12-03) à 2.3.2** : règles 2, 3, 6 (neutralisation, annulation, signalement des tentatives existantes) ; règles 11 à 13 : 2.3.2 à 2.3.4 |
| EX-21 | Corrigés illisibles par `nl_api` (révocation de table, privilèges de colonne) | ADR-0014 p.1–2 | answers, questions | `is_correct`, `match_key`, `correct_order`, `feedback_i18n`, `explanation_i18n` | — | — | — | `s01_s02` | `s01_s02`, `s19_s25`, sondes Windows | `has_column_privilege` faux | Local et Windows : réussi | test ; `post_2_3_1.sql` | Livrée et testée |
| EX-22 | Aucun accès indirect | ADR-0014 p.3, 7, 8 | — | — | — | — | — | — | `s03`, `s04_s05` | toutes voies refusées | Local et Windows : réussi | tests | Livrée et testée |
| EX-23 | `form_snapshot` sans corrigé | ADR-0012 d.8 | exam_attempts | `form_snapshot` | `ck_exam_attempts_snapshot` | `nl_jsonb_has_answer_key` | — | `s21` | `s21` | clé de corrigé refusée à toute profondeur | Local et Windows : réussi | test | Livrée et testée |
| EX-24 | Accès éditorial au corrigé une version à la fois, journalisé (F8) | ADR-0014 d.2bis | — | — | — | **aucune** (F8 non créée) | — | — | `s06` (absence de toute lecture en masse) | aucune voie de lecture du corrigé par `nl_api` | Local et Windows : réussi (absence vérifiée) | test | **Reportée avec approbation (2026-12-03) à 2.3.2/2.3.3** (F8/F9) ; livré : absence de toute voie de lecture du corrigé par `nl_api` (testée) ; R2, A13 ouverts |
| EX-25 | Aucun oracle de notation | ADR-0013 d.6 | — | — | — | — | — | — | `s19_s25` | aucune fonction ne note des réponses fournies | Local et Windows : réussi | test | Livrée et testée |
| EX-26 | SECURITY DEFINER verrouillées | ADR-0014 p.5–7 | — | — | — | 3 nouvelles | — | `test_postgres_roles` (inventaire) | `s04_s05`, `s20_s43` | `search_path` fixé, PUBLIC révoqué | Local et Windows : réussi | tests ; D14 `$secdef0013` | Livrée et testée |
| EX-27 | Rôle `nl_assessment_owner` aux attributs exacts, sans appartenance | ADR-0014 d.2 ; Q-S3 ; M20 | rôle | — | — | — | — | `s40_s41_s42` | `s20_s43` | attributs exacts | Local et Windows : réussi | test ; `verify_head` | Livrée et testée |
| EX-28 | Privilèges effectifs de `nl_assessment_owner` = matrice | READINESS § 4.5 | — | — | — | — | — | `s40_s41_s42` (aucun privilège) | idem | matrice **effective 2.3.1 = vide** (§ 4.6) ; matrice future documentée séparément | Local et Windows : réussi | test | **Livré et testé** : matrice effective 2.3.1 vide (aucun privilège). **Reporté avec approbation (2026-12-03) à 2.3.2** : privilèges minimaux de F1–F9 |
| EX-29 | Propriété des seules fonctions sensibles par `nl_assessment_owner` | ADR-0014 d.2 | — | — | — | — | — | `s40_s41_s42` | idem | aucune fonction sensible en 2.3.1 ⇒ le rôle ne possède rien | Local et Windows : réussi | test | **Reportée avec approbation (2026-12-03) à 2.3.2** : aucune fonction sensible n'existe ; EV-1 à traiter avant la première |
| EX-30 | Aucune élévation depuis `nl_api` | ADR-0014 | — | — | — | — | — | — | `s20_s43`, sondes Windows | toutes refusées | Local et Windows : réussi | test | Livrée et testée |
| EX-31 | Score et réussite jamais écrits directement | DATA-MODEL § 6.6 | exam_attempts, attempt_responses | `score_units`, `passed`, `points_awarded` | `ck_exam_attempts_graded_units` | `nl_assessment_passed`, `nl_assessment_display_bp` | guard (cohérence de la formule) | — | `s09` | écriture directe refusée ; état `graded` incohérent refusé | Local et Windows : réussi | test | Livrée et testée |
| EX-32 | Notation exacte (PPCM 840, bigint, règle de décision) | ADR-0013 ; Q-P2, Q-P3 ; M23 | exam_attempts | `score_units`, `max_units` | `ck_exam_attempts_units` (≤ 168 000 000 000) | `nl_assessment_passed`, `nl_assessment_display_bp`, `nl_assessment_question_units` | guard | `s23_t67_t72` (3 000 cas aléatoires + limites) | idem | 0 écart ; égalité = réussite ; −1 unité = échec | Local et Windows : réussi | test | **Livré et testé** : contrat numérique (S-23, 3 000 cas ; évaluations à poids différents, 300 cas, audit complémentaire). **Reporté avec approbation (2026-12-03) à 2.3.2** : fonction de notation F4 |
| EX-33 | Verrouillage concurrent ; double soumission ; balayage | ADR-0013 § Courses | exam_attempts | `submit_request_id` | — | — | guard | `s08` | `s08`, `race_*` | un seul résultat | Local et Windows : réussi | tests 2 connexions | **Livré et testé** : verrous de création et de soumission. **Reporté avec approbation (2026-12-03) à 2.3.2** : balayage d'expiration F5 (`SKIP LOCKED`) |
| EX-34 | Quota figé, compté dès la création ; motifs non imputables réservés | ADR-0013 d.4 | exam_attempts | `attempt_no`, `quota_imputable`, `voided_reason` | `uq_exam_attempts_no`, `ck_exam_attempts_quota`, `ck_exam_attempts_voided` | — | guard | `s17_s18_t45` | idem | quota respecté | Local et Windows : réussi | test | Livrée et testée |
| EX-35 | Aucune cascade destructive sur l'historique (M2) | DATA-MODEL § 6.9 ; M2 | § 2.2 | — | FK RESTRICT | — | — | `s13_s48` | idem | suppression d'un parent avec historique refusée | Local et Windows : réussi | test ; `verify_head` | Livrée et testée |
| EX-36 | Downgrade sûr : refus si données ; retour exact à 0012 | READINESS § 5 | — | — | — | `0013_…_down.sql` | — | `s24_s46` | `s24_s46` | catalogue identique à 0012 ; refus avec données | Local et Windows : réussi (comparaison `pg_dump` identique) | test ; cycle Alembic CI reproduit | Livrée et testée (descente, refus avec données, remontée identique). Rôle de cluster conservé : **approuvé le 2026-12-03** ; normalisation silencieuse d'un rôle préexistant à la remontée : voir EX-45 |
| EX-37 | Non-régression D14 et générale | ADR-0014 ; plan 2.3 § 5 | — | — | — | — | — | suite complète | `s19_s25` | 0 échec local ; passage Windows complet | Local : 258 SQL + 167 API ; Windows : chaîne complète 0 échec (pytest 538, Playwright 29 + 22 + 24, ClamAV/EICAR, D14, R3) | journaux | Livrée et testée |
| EX-38 | `verified_in_practice` impossible depuis une évaluation | ADR-0015 | competency_assessments | — | — | — | `trg_competency_verifier` (0003, inchangé) | `test_business_rules` | idem | refus | Local et Windows : réussi | tests existants | Livrée et testée (local, garde existante) |
| EX-39 | Médias des questions par la chaîne antivirus | DATA-MODEL § 3 | questions | `media_asset_id` | FK RESTRICT | `nl_question_validate` | workflow | `s32_chain` | `s32_chain` (média non `clean`) | refus | Local et Windows : réussi | test | Livrée et testée |
| EX-40 | M1 — fonction contrôlée des liens d'objectifs | M1 | voir § 2.1 | | | | | | | | Local et Windows : réussi | tests | Livrée et testée |
| EX-41 | M2 — matrice des clés RESTRICT | M2 | voir § 2.2 | | | | | | | | Local et Windows : réussi | tests | Livrée et testée |
| EX-42 | M7 — sauvegarde vérifiée avant 0013, aucune écriture concurrente entre la vérification finale et la migration | M7, M9 | — | — | — | — | — | `validate-phase2.3.1.ps1` § 3 | — | écrivains arrêtés ; compteurs identiques avant/après sauvegarde | Windows : réussi (sauvegarde `…-174819.nlbk`, compteurs identiques, 0 session) | `phase2.3.1-20261202-174736.log` | Livrée et testée |
| EX-43 | M28 — sauvegarde et restauration après 0013, privilèges restaurés sans excès | M28 | — | — | — | — | — | `validate-phase2.3.1.ps1` § 7 (`verify_head` 0013 dans la base restaurée) | — | restauration conforme | Windows : réussi (`…-180034.nlbk`, `verify_head` 84 tables dans la base restaurée, D14 conservé) | `phase2.3.1-20261203-164633.log` | Livrée et testée |
| EX-44 | Garde d'entrée protégée contre les écritures concurrentes (verrou transactionnel) | M13 (audit 2026-12-03) | 12 tables | — | — | garde de 0013 | — | — | démonstration à deux connexions (cluster isolé) | aucune écriture entre la garde et les modifications | Isolé : 6 / 6 tests à connexions indépendantes (vide, non vide, écriture ouverte avant le verrou, délai dépassé, écriture après le verrou bloquée puis reprise, annulation) | AUDIT § 6 | **Livrée, testée en isolation et validée sous Windows le 2026-12-07** (verrous SHARE ROW EXCLUSIVE dans un ordre déterministe, délai `nl.migration_lock_timeout`, diagnostic `nl:migration_lock_timeout`) |
| EX-45 | Rôle `nl_assessment_owner` préexistant non conforme ⇒ arrêt explicite, sans normalisation | M3 (audit 2026-12-03) | rôle | — | — | bloc DO de 0013 | — | — | rôle préexistant privilégié (cluster isolé) | arrêt `nl:role_incompatible` | Isolé : 10 / 10 tests (8 altérations, privilèges directs/indirects/objets/autre base, cycle absent → montée → descente → montée) | AUDIT § 5.3 | **Livrée, testée en isolation et validée sous Windows le 2026-12-07** (arrêt `nl:role_incompatible`, aucune normalisation, dépendances dans toutes les bases) |
| EX-46 | Isolation structurelle des tests modifiant les rôles (EV-3) | M8–M11 (audit 2026-12-03) | — | — | — | — | — | — | reproduction de l'incident en isolation | tests jamais exécutés sur le cluster de la pile | Isolé : 13 / 13 tests de la garde ; refus réel d'un cluster de type applicatif sans aucune mutation ; suites complètes sur cluster isolé | AUDIT § 9 | **Livrée, testée en isolation et validée sous Windows le 2026-12-07** (cluster jetable, garde fail-closed, CI et 9 scripts redirigés) |

Exigences recensées : **46** (EX-01 à EX-39, EX-04b, EX-40 à EX-46). Aucune n'a disparu ; les réductions
(EX-16, EX-20, EX-24, EX-28, EX-29, EX-32, EX-33) restent listées avec leur motif.

## 4. Q-V2 — répartition entre invariants SQL et comportements ultérieurs

| Règle (ADR-0013, 15 points) | 2.3.1 | Plus tard |
|---|---|---|
| 1. Nouvelle tentative interdite | **livré** (`nl:quiz_blocked`) | 2.3.2 : erreur API |
| 2. Neutralisation tant que l'évaluation reste valide | validité recalculée (livré) ; effet sur la note : — | **2.3.2** (notation) |
| 3. Tentatives en cours annulées, non imputables | colonnes et contraintes livrées | **2.3.2** (fonction) |
| 4. Réponses et historique conservés | **livré** (RESTRICT, ajout seul) | — |
| 5. Résultats notés jamais modifiés | **livré** (tentative close immuable) | — |
| 6. Non-fiabilité signalée | type d'événement `flagged_unreliable` prévu | **2.3.2** (écriture) ; 2.3.4 (affichage) |
| 7. Aucune réussite automatique | **livré** | — |
| 8. Aucune validation automatique du module | **livré** (règle de complétion inchangée) | 2.3.5 |
| 9. Prérequis non contournés | **livré** | — |
| 10. Activités indépendantes accessibles | **livré** | 2.3.4 |
| 11. Apprenant informé | — | 2.3.2, 2.3.4 |
| 12. Équipe éditoriale alertée | **livré** : `audit_logs` `question.safety_retracted` | 2.3.3 |
| 13. Nouvelle version et nouvelle édition | circuit existant | 2.3.3 et 2.2.6-b |
| 14. Aucun transfert silencieux | **livré** | à approuver séparément |
| 15. Aucune réouverture d'inscription terminée | **livré** | — |

## 5. Écarts par rapport aux documents de préparation — décisions du 2026-12-03

1. **F1–F9 reportées à 2.3.2 : APPROUVÉ.** Parties livrées et reportées distinguées ci-dessus (EX-16, 20, 24, 28,
   29, 32, 33) ; aucune n'est présentée comme entièrement livrée.
2. **`nl_question_retract` propriété de `nl_owner` : APPROUVÉ PROVISOIREMENT** (audit : AUDIT § 4) ; EV-1 à traiter
   avant toute fonction sensible de `nl_assessment_owner`.
3. **`search_path = public, pg_temp`** : maintenu après audit (AUDIT § 3) — effectivement identique à
   `pg_catalog, public, pg_temp` ; la valeur `pg_catalog, public` du § 4.5 de READINESS aurait placé `pg_temp` en tête
   et est abandonnée.
4. **Rôle de cluster conservé après descente : APPROUVÉ** ; écart trouvé à la remontée (EX-45).
5. Règle existante conservée : `trg_questions_reviewer` (0003) exige `content:review` global ; types Phase 1 hors des
   4 formats restent en brouillon.

## 6. Obligations transférées à 2.3.2 (aucune mise en œuvre en 2.3.1)

Aucune tentative réelle ne sera accessible aux apprenants avant la livraison de ces mécanismes.

| # | Obligation | Exigences d'origine |
|---|---|---|
| O2-1 | Création et gestion sécurisée des tentatives (fonction F1, verrou d'inscription, quota, idempotence, instantané sans corrigé) | EX-12 à EX-14, EX-34 |
| O2-2 | Enregistrement des réponses (F2/F3 : forme, gel, fenêtre de temps) | EX-13 |
| O2-3 | Notation déterministe (F4) selon le contrat numérique livré | EX-31, EX-32 |
| O2-4 | Expiration (F5, balayage `SKIP LOCKED`) | EX-33 |
| O2-5 | Annulation non imputable après retrait de sécurité, signalement de non-fiabilité | EX-16, EX-20 (règles 2, 3, 6) |
| O2-6 | Restitution du quota lorsque applicable (motifs non imputables) | EX-34, EX-16 |
| O2-7 | Lecture éditoriale contrôlée des corrigés (F8/F9, une version à la fois, journalisée) | EX-24 |
| O2-8 | Privilèges minimaux de `nl_assessment_owner` et propriété des seules fonctions sensibles ; **EV-1** (`nl_enforce_ownership()`) avant la première | EX-28, EX-29 |
| O2-9 | Protection contre les oracles de notation (aucune fonction notant des réponses fournies, aucun écart observable) | EX-25, A14 |
| O2-10 | Levée d'EV-2 : écritures de tentatives par les seules fonctions de 2.3.2 | EX-31 |

## 7. Risques propres à 2.3.1

| Risque | Statut |
|---|---|
| EV-1 — `nl_enforce_ownership()` réattribuerait à `nl_owner` toute fonction de `nl_assessment_owner` | ouvert ; à traiter en 2.3.2 avant la première fonction sensible |
| EV-2 — écritures de tentatives réservées aux sessions privilégiées tant que F1–F5 n'existent pas | ouvert ; sans voie applicative en 2.3.1 |
| EV-3 — isolation insuffisante des tests modifiant les rôles PostgreSQL | **résolu sur l'ensemble du périmètre inventorié et testé** (2026-12-07) : cluster jetable, garde fail-closed, preuve négative, comptes comparés ; 9 / 9 scripts de l'inventaire validés sous Windows (chaîne sur `c52262c` : 587 / 587 ; 1.1 sur `c6534bc` : 50 / 50). Hors preuve Windows : `test-db.ps1` ; CI exécutée au premier push. Protections à conserver dans toutes les validations futures ; aucune garantie automatique pour une infrastructure modifiée |
| Exception `minimatch` GHSA-3924-r96c-gp9w | temporaire, acceptée le 2026-12-07 ; expire à l'intégration de 2.3.1, avant 2.2.6-b (VALIDATION § 6 septies) |

## Opérations privilégiées : tests, provisionnement et re-salage (EV-3)

| Catégorie | Où | Opérations | Statut |
|---|---|---|---|
| Tests privilégiés | cluster PostgreSQL **jetable** uniquement (conteneur `nl-tests-pg-*` ou service CI) | `CREATE/ALTER ROLE`, `CREATE DATABASE`, migrations up/down, mots de passe de **test** (`app.seed` sur une base de test), adversariaux | garde fail-closed avant toute mutation ; refus démontré contre la pile ; cluster supprimé en fin d'étape |
| Provisionnement légitime | cluster **applicatif** (conteneur `migrate` lancé par `docker compose up`) | `alembic upgrade head` ; `python -m app.seed` : `ALTER ROLE nl_api / nl_media_scanner LOGIN PASSWORD` depuis `.env` | comportement applicatif existant, **non modifié en 2.3.1** |
| Re-salage des vérificateurs | effet du provisionnement ci-dessus | le vérificateur SCRAM change, le mot de passe ne change pas | accepté par les validations **seulement** pour ces deux comptes **et** si la connexion avec le mot de passe de `.env` réussit ; tout autre écart échoue |
