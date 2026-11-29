# Phase 2.3.1 — Préparation de la migration 0013 (audit, plan, protection des corrigés, tests)

> **Statut : préparation seulement.** La migration 0013 n'est **ni écrite ni exécutée** ; aucun rôle PostgreSQL
> n'est créé ; aucun moteur de notation n'est implémenté. Base : `main` `b13d1b2`, tête Alembic
> `0012_enrollment_learning_journey`. Modèle cible : [PHASE2.3-DATA-MODEL](PHASE2.3-DATA-MODEL.md) ; décisions :
> [PHASE2.3-DECISIONS-REMAINING](PHASE2.3-DECISIONS-REMAINING.md) ; sécurité : [PHASE2.3-SECURITY](PHASE2.3-SECURITY.md).

## 1. Méthode de l'audit

Le catalogue a été lu sur une **base jetable** (PostgreSQL 16.15 + pgvector, environnement de travail de
l'assistant) construite exactement comme le job CI « Alembic réel » : `alembic upgrade head` (0001 → 0012) puis
`database/seeds/0001_reference_data.sql`. Aucune base du poste Windows n'a été lue ni modifiée.

Limite : les données de la base de **développement Windows** n'ont pas été lues (l'outil de commande du poste
n'atteint pas Docker). Vérification **en lecture seule** des **douze** tables (condition 5 de 2.3.1), à exécuter
dans PowerShell depuis `C:\NurseLearnAI-git`, pile démarrée ; elle utilise les variables du conteneur et
n'affiche aucun secret :

```powershell
docker compose exec -T postgres sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -X -At -F " " -c "SELECT t, n FROM (SELECT ''questions'' t, count(*) n FROM questions UNION ALL SELECT ''answers'', count(*) FROM answers UNION ALL SELECT ''question_references'', count(*) FROM question_references UNION ALL SELECT ''quizzes'', count(*) FROM quizzes UNION ALL SELECT ''quiz_questions'', count(*) FROM quiz_questions UNION ALL SELECT ''exam_attempts'', count(*) FROM exam_attempts UNION ALL SELECT ''attempt_responses'', count(*) FROM attempt_responses UNION ALL SELECT ''competencies'', count(*) FROM competencies UNION ALL SELECT ''competency_scopes'', count(*) FROM competency_scopes UNION ALL SELECT ''learning_objectives'', count(*) FROM learning_objectives UNION ALL SELECT ''objective_competencies'', count(*) FROM objective_competencies UNION ALL SELECT ''competency_assessments'', count(*) FROM competency_assessments) x; SELECT ''alembic'', version_num FROM alembic_version;"'
```

Résultat attendu : `0` pour chacune des douze tables et `alembic 0012_enrollment_learning_journey`. **Une seule
ligne ⇒ arrêt de 2.3.1** et présentation d'une stratégie de conservation (Q-D3) ; aucune suppression.

## 2. Résultats de l'audit

| Point | Constat (base 0012 + seed de référence) |
|---|---|
| Données | **0 ligne** dans `questions`, `answers`, `question_references`, `quizzes`, `quiz_questions`, `exam_attempts`, `attempt_responses`, `competencies`, `competency_scopes`, `learning_objectives`, `objective_competencies`, `competency_assessments`. Aucun seed ni fixture n'y écrit (`0002_pilot_pab_structure.sql` : programmes, modules, leçons et versions **en brouillon** seulement) |
| Contraintes | statut des questions `draft, in_review, approved, retired` ; types : 8 formats ; approuvée ⇒ relecteur et date ; explication obligatoire (langue de base) ; `quizzes.pass_mark_pct` 0–100 (défaut 70) ; `quiz_questions.points > 0` ; tentatives : cible unique examen XOR quiz, statuts `in_progress, submitted, graded, expired, voided`, cohérence soumission/notation, `0 ≤ score ≤ max` ; compétences : `verified_in_practice` ⇒ vérificateur ≠ apprenant |
| Clés étrangères **en cascade** | `answers → questions`, `attempt_responses → exam_attempts`, `exam_attempts → users`, `exam_attempts → quizzes`, `exam_attempts → exams`, `quizzes → modules`, `quizzes → lessons`, `quiz_questions → quizzes`, `questions → organizations`, `question_references → questions`, `competency_assessments → users`, `competency_assessments → competencies`, `competency_scopes → competencies/professions`, `learning_objectives → modules/lessons`, `objective_competencies → *` |
| Chaînes destructives | supprimer un module supprimerait ses quiz, puis leurs tentatives, puis les réponses ; supprimer un établissement supprimerait ses questions et options ; supprimer un utilisateur supprimerait tentatives et compétences |
| Index | PK ; `answers (question_id, position)` unique ; `ix_questions_bank` partiel `WHERE status = 'approved'` ; `ix_questions_tags` (GIN) ; `ix_exam_attempts_user/quiz/exam` ; `quiz_questions_pkey (quiz_id, question_id)` ; **aucun index d'unicité de tentative en cours** |
| Déclencheurs | `trg_questions_reviewer` (relecteur ≠ auteur, `content:review`), `trg_quiz_questions_org` (établissement), `trg_competency_verifier`, horodatages `updated_at` ; **aucune garde d'immutabilité ni de transition** |
| Permissions | `nl_api` : **SELECT de table** sur toutes ces tables (0009, `GRANT SELECT ON ALL TABLES`), aucune écriture ; `has_column_privilege('nl_api','answers','is_correct','SELECT')` = **vrai** ; `has_column_privilege('nl_api','questions','explanation_i18n','SELECT')` = **vrai** ; PUBLIC : aucun droit de table |
| Rôles | `nl_owner`, `nl_api`, `nl_media_scanner` : `NOLOGIN` en base de référence, `NOINHERIT`, ni superutilisateur ni `BYPASSRLS`, **aucune appartenance** entre rôles ; aucun RLS ; aucun privilège par défaut (`pg_default_acl` vide) |
| Schémas temporaires | `TEMP` refusé à `nl_api` et à PUBLIC ; `CREATE` sur `public` refusé à `nl_api` |
| SECURITY DEFINER | 13 fonctions, toutes propriété de `nl_owner`, toutes avec `search_path` fixé, aucune exécutable par PUBLIC, 9 exécutables par `nl_api` ; **aucune** ne lit `answers`, `is_correct`, `match_key`, `correct_order` ni `explanation_i18n` |
| Vues | une seule (`media_usage_totals`, propriétaire `nl_owner`), sans lien avec les évaluations |
| Identité de l'acteur | `nl_actor()` lit le paramètre de session `nl.actor_id`, **positionné par l'API** : la base fait confiance à l'identité déclarée |
| Corrigés | `answers.is_correct`, `match_key`, `correct_order`, `feedback_i18n` ; `questions.explanation_i18n` (et `case_context_i18n` sans valeur de corrigé) |
| Instantanés | `exam_attempts.form_snapshot` jsonb **obligatoire**, sans schéma imposé : un futur code pourrait y copier un corrigé |
| Référentiels de compétences | `competencies` sans organisation, sans juridiction, **sans version** ; vide |
| Inscriptions | **aucun lien** entre tentatives et `enrollments` |
| Éditions | **aucun lien** entre quiz et `program_releases` / `module_versions` |
| Versions pédagogiques | `quizzes` cite `modules`/`lessons` (identités), pas `module_versions`/`lesson_versions` ; `learning_objectives` non versionnés |
| Juridiction | `questions` sans `jurisdiction_id` ; les éditions contrôlent déjà la juridiction des **versions de leçon** (0006 : refus si `lv.jurisdiction_id` ≠ juridiction du métier du programme) — même règle à reproduire pour les questions |
| Médias | `questions.media_resource_id` → `learning_resources` (ancienne table), pas `media_assets` (chaîne antivirus) |

## 3. Les quatre nouvelles tables suffisent-elles ?

| Besoin | Couvert par | Suffisant pour 2.3.1–2.3.4 ? |
|---|---|---|
| Politique figée | `quiz_versions` | oui |
| Lien version de module → version de quiz | `module_version_quizzes` | oui |
| Retrait de sécurité | `question_safety_retractions` | oui |
| Journal et événements de tentative | `attempt_status_events` | oui |
| Preuves de compétence multiples et traçables | — | **non** : `competency_evidence` (Q-C1) — **migration de 2.3.5**, pas 0013 |
| Couverture des objectifs (Q-C2) | — | **non** : lien figé question → objectif (`question_objectives`) et immutabilité des objectifs cités ; **migration de 2.3.5** |
| Rôle `results_viewer` | ligne de la table `roles` (donnée de référence) | pas de table ; **2.3.5** |
| Politique de rétention par juridiction | — | **hors 0013** ; avant production (Q-R1) |

Mise à jour du 2026-11-29 : Q-V1b approuvée, **5 tables** et **84 tables** au total. Conclusion d'origine : les **4 tables** suffisent pour 0013 et les sous-lots 2.3.1 à 2.3.4 (79 → **83** tables), **à
l'exception** de la couverture des objectifs essentiels exigée par Q-V1 (approuvée sous conditions le 2026-11-29),
qui demande un lien figé question → objectif : décision **Q-V1b** (recommandé : table `question_objectives` dans
0013, **84** tables ; **périmètre modifié, approbation requise**). Deux tables supplémentaires
seraient nécessaires en 2.3.5 si Q-C1 et Q-C2 sont approuvées ; elles iront dans une migration ultérieure pour
garder 0013 ciblée.

## 4. Protection des corrigés

### 4.1 Comparaison

| Critère | A. Fonctions SQL contrôlées | B. Identité PostgreSQL dédiée à la notation | C. Service de notation isolé |
|---|---|---|---|
| Lecture directe par `nl_api` | impossible (§ 4.2) | impossible | impossible |
| Notation hors tentative (oracle) | impossible : aucune fonction n'accepte de réponses en paramètre | idem | idem si l'interface du service est conçue ainsi |
| Propriétaire des fonctions | `nl_owner` (tous droits) | rôle `NOLOGIN` dédié, SELECT sur les seules tables nécessaires | identité de connexion propre au service |
| Effet d'un défaut dans une fonction | large | **limité** | limité |
| API compromise (identité déclarée) | peut se faire passer pour un éditeur et lire un corrigé via la fonction éditoriale | **même limite** | protège seulement si le service authentifie lui-même l'utilisateur |
| Sauvegardes | contiennent les corrigés (comme aujourd'hui) | idem | idem |
| D14 | inventaire étendu, aucun rôle | **+1 rôle**, tests de rôles étendus | rôle + secret + conteneur |
| R2 | réduit pour les corrigés, **reste ouvert** | idem | réduit davantage, reste ouvert pour les autres tables |
| Complexité | faible | modérée | élevée (mémoire du poste L8, réseau, supervision) |

**Recommandation : A pour 2.3.1** (votre préférence initiale), avec deux règles qui préparent B sans le créer :
les fonctions de notation ne lisent que les tables nécessaires, et l'inventaire D14 les isole dans une catégorie
« lecture du corrigé ». B est réexaminé (Q-S3) avant la production ; C seulement si l'audit externe l'exige.

### 4.2 Mesures communes

1. **Révocation de table puis privilèges de colonne** : `REVOKE SELECT ON TABLE answers, questions FROM nl_api;`
   puis `GRANT SELECT (id, question_id, position, text_i18n) ON answers TO nl_api;` et l'équivalent pour les colonnes
   non sensibles de `questions`. Une révocation de colonne seule serait sans effet tant que le droit de table existe.
2. **Écritures** : aucune écriture directe de `nl_api` sur `answers` (un `UPDATE … WHERE is_correct` exige aussi
   le SELECT de la colonne) ; création et modification des brouillons d'options par fonctions SECURITY DEFINER.
3. **`search_path`** fixé (`pg_catalog, public`) sur chaque nouvelle fonction ; `REVOKE EXECUTE … FROM PUBLIC` ;
   `GRANT EXECUTE` à `nl_api` fonction par fonction.
4. **Rôles hérités** : aucun `GRANT nl_owner TO …` ; test vérifiant `pg_auth_members` vide pour `nl_api`.
5. **Schémas temporaires** : `TEMP` reste refusé (empêche de masquer une fonction ou une table par
   `pg_temp`) ; test.
6. **Vues** : aucune vue lisible par `nl_api` ne dépend d'une colonne de corrigé ; test sur `pg_depend` ; toute vue
   future en `security_invoker = true`.
7. **Instantanés** : `form_snapshot` validé par une contrainte (`jsonb` sans clés `is_correct`, `match_key`,
   `correct_order`, `explanation`, `feedback` à aucun niveau) ; aucun instantané de corrigé.
8. **Journaux** : `audit_logs.details` et `attempt_status_events` sans corrigé ni réponse.
9. **Sauvegardes** : `pg_dump` (rôle de sauvegarde) contient les corrigés : c'est du contenu éditorial non
   personnel, protégé comme le reste de la sauvegarde (E3-1, E3-2) ; aucune exportation séparée.
10. **Non-régression** : un test échoue si `has_table_privilege('nl_api','answers','SELECT')` redevient vrai (risque
    A14 : une future migration réexécutant `GRANT SELECT ON ALL TABLES`).

### 4.3 Accès éditorial aux corrigés sans accès global pour `nl_api`

Les auteurs et relecteurs doivent voir les corrigés **dans leur périmètre**, sans que le rôle SQL `nl_api`
retrouve un accès global :

| Élément | Règle |
|---|---|
| Lecture | fonction `nl_editorial_question_key(question_version uuid)` SECURITY DEFINER : vérifie `nl_user_has_permission(nl_actor(), 'content:create' / 'content:review' / 'content:publish', établissement de la question)` (la même règle que `scope.py`) ; renvoie le corrigé d'**une** version à la fois |
| Pas de lecture en masse | aucune fonction « lister les corrigés » ; la banque de questions affiche énoncés et options sans corrigé ; le corrigé s'ouvre question par question |
| Journalisation | chaque appel écrit `audit_logs` (`question.key_viewed`, acteur, version) : fonction `VOLATILE` |
| Écriture | `nl_editorial_question_save(...)` : brouillon seulement, auteur `content:create` dans la portée |
| Apprenant | aucune de ces fonctions n'accepte un acteur sans permission éditoriale ; un apprenant obtient une erreur `insufficient_privilege` |
| Limites | ces contrôles reposent sur `nl_actor()` déclaré par l'API (§ 4.4) |

### 4.4 Identité déclarée par l'API (R2 reste ouvert)

`nl_actor()` lit `nl.actor_id`, que l'API positionne. Une API compromise peut déclarer l'identité d'un éditeur et
lire des corrigés par la fonction éditoriale, ou soumettre la tentative d'un autre apprenant (dans les limites des
gardes : tentative en cours, accès valide, quota). Les options A et B ne corrigent pas ce point. Piste à étudier
(**Q-S5**, futur lot de sécurité ; aucune mise en production avant traitement) : faire **prouver** l'acteur à la base, par exemple en transmettant le jeton de session
brut, que la fonction hache et compare à `sessions` (l'API ne possède le jeton brut que des utilisateurs qui lui
envoient une requête). **R2 et A13 restent ouverts** tant que ce point n'est pas traité ; la restriction du SELECT **n'est pas** une
protection complète contre une API compromise capable d'usurper un acteur éditorial.

### 4.5 Q-S3 — Propriétaire dédié `nl_assessment_owner` (étude avancée à 2.3.1)

Proposition : rôle `nl_assessment_owner` **NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION
NOBYPASSRLS**, créé par la migration (même schéma de création idempotente que `nl_media_scanner` en 0008), membre
d'**aucun** rôle et dont **aucun** rôle n'est membre ; propriétaire des **seules** fonctions sensibles
d'évaluation (tentatives, notation, expiration, neutralisation, restitution, lecture/écriture éditoriale du
corrigé). Les **tables restent la propriété de `nl_owner`** : le nouveau rôle n'en est pas propriétaire, donc les
déclencheurs et contraintes s'appliquent aussi à ses fonctions et il ne peut ni modifier ni désactiver une table.

| Objet | `nl_assessment_owner` | `nl_api` | `nl_owner` |
|---|---|---|---|
| `answers` | SELECT, INSERT, UPDATE (colonnes de brouillon) | SELECT (id, question_id, position, text_i18n) | propriétaire |
| `questions` | SELECT, INSERT, UPDATE (colonnes de brouillon et de statut) | SELECT colonnes non sensibles | propriétaire |
| `quiz_versions`, `quiz_questions`, `module_version_quizzes` | SELECT, INSERT, UPDATE (brouillon) | SELECT | propriétaire |
| `question_safety_retractions` | SELECT, INSERT | SELECT | propriétaire |
| `exam_attempts` | SELECT, INSERT, UPDATE (colonnes d'état, de score, de clôture) | SELECT | propriétaire |
| `attempt_responses` | SELECT, INSERT, UPDATE | SELECT (`response` de l'apprenant via l'API seulement) | propriétaire |
| `attempt_status_events` | SELECT, INSERT | SELECT | propriétaire |
| `enrollments`, `program_release_*`, `module_version_*`, `lesson_versions`, `learning_objectives` | SELECT | SELECT (inchangé) | propriétaire |
| `audit_logs` | INSERT | INSERT (inchangé) | propriétaire |
| `nl_learning_access`, `nl_user_has_permission`, `nl_actor` | EXECUTE | EXECUTE (inchangé) | propriétaire |
| Fonctions sensibles d'évaluation | **propriétaire** | EXECUTE sur les seules fonctions d'entrée (pas la notation interne) | — |
| TEMP, CREATE sur `public`, LOGIN | refusés | refusés | refusés (NOLOGIN) |

Comparaison avec `nl_owner` comme propriétaire : un défaut dans une fonction SECURITY DEFINER possédée par
`nl_owner` s'exécute avec **tous** les droits (y compris `ALTER TABLE`, désactivation de déclencheurs) ; avec
`nl_assessment_owner`, il est borné aux droits ci-dessus. Coût : un rôle de plus à créer (rôles de cluster, création
idempotente), inventaire D14 et `test_postgres_roles.py` étendus, downgrade qui supprime le rôle seulement s'il ne
possède plus rien. **Q-S3 APPROUVÉE le 2026-11-29** : 0013 créera ce rôle (aucun mot de passe, aucun `SET ROLE` possible depuis
`nl_api`, aucun privilège global, aucun `CREATE` sur les schémas applicatifs à l'exécution, aucun `TEMP`). **Rôle
non créé à ce jour.**
Elle ne change rien à R2/A13 : la confiance dans `nl.actor_id` demeure (§ 4.4).

## 5. Plan de la migration 0013 (non écrite)

Fichiers prévus : `database/schema/0013_assessment_versioning.sql`, `…_down.sql`,
`services/api/alembic/versions/0013_assessment_versioning.py`, `database/checks/verify_head.sql` (mis à jour).

| Étape | Contenu | Principe |
|---|---|---|
| 0 | Garde d'entrée : `RAISE EXCEPTION` si l'une des **douze** tables d'évaluation et de compétences contient une ligne | préservation des données : la migration ne convertit rien et refuse de s'appliquer sur des données inattendues |
| 1 | Cascades → RESTRICT : `exam_attempts.user_id`, `exam_attempts.quiz_id`, `attempt_responses.attempt_id`, `answers.question_id`, `question_references.question_id`, `quiz_questions.quiz_id`, `quizzes.module_id/lesson_id`, `questions.organization_id`, `competency_assessments.user_id/competency_id` | suppression des cascades destructives (nouvelles contraintes nommées ; anciennes supprimées dans la même transaction) |
| 2 | `questions` : `lineage_id`, `derived_from_id`, `jurisdiction_id`, `content_sha256`, `submitted_at`, `published_at`, `archived_at`, `next_review_due`, `media_asset_id`, `competency_framework_version` ; statuts à 5 états (Q-E1) ; `UNIQUE (lineage_id, version_no)` ; index partiel « un seul brouillon par lignée » ; `ix_questions_bank` recréé | versionnement |
| 3 | `quiz_versions` (politique figée, statut, auteur, relecteur, empreinte, `UNIQUE (quiz_id, version_no)`, `UNIQUE (id, quiz_id)`, seuil 1–10 000 centièmes, `min_valid_questions` ≤ nombre de questions, 1 à 200 questions, `essential_objective_ids`) ; garde rendant inertes `quizzes.pass_mark_pct`, `shuffle`, `status` | versionnement |
| 4 | `quiz_questions` : `quiz_version_id` + clé composite vers `quiz_versions (id, quiz_id)` ; PK → `(quiz_version_id, question_id)` | versionnement |
| 5 | `module_version_quizzes` ; **Q-M1 (approuvée)** : déclencheur « `required` ⇒ version en mode `assessment` », mode immuable dès l'approbation ; si Q-V1b (a) : `question_objectives` et garde d'immutabilité des objectifs cités | rattachement aux éditions |
| 6 | Gardes d'immutabilité : version de question/quiz `approved`/`published` ⇒ aucune modification de la question, des options, des points, de la politique ; archivage refusé si citée par une édition publiée (`nl:in_use`, comme 0006) | protection des éditions |
| 7 | Validation d'édition étendue : versions de quiz approuvées, questions approuvées, sources actives et vérifiées si programme médical, **juridiction** des questions = juridiction du métier du programme ou NULL (même règle que 0006 pour les leçons), établissement cohérent | isolation juridictionnelle et d'établissement |
| 8 | `exam_attempts` : `enrollment_id` (+ clé composite `(enrollment_id, user_id)` vers `enrollments`, comme `student_progress`), `release_id`, `quiz_version_id`, `attempt_no`, `client_request_id`, `submit_request_id`, `grading_rule`, `voided_reason`, `quota_imputable`, `score_units` ; `UNIQUE (user_id, client_request_id)` ; **index unique partiel** `(enrollment_id, quiz_version_id) WHERE status = 'in_progress'` ; contrainte `form_snapshot` sans clés de corrigé | protection des résultats historiques |
| 9 | `attempt_status_events` (ajout seul : déclencheur refusant UPDATE/DELETE) ; garde de transitions de `exam_attempts` (graphe ARCHITECTURE § 6, Q-A2) ; tentative close immuable ; réponses gelées hors `in_progress` | contrôle des transitions |
| 10 | `question_safety_retractions` (ajout seul) | retrait de sécurité |
| 11 | Fonctions SECURITY DEFINER (propriétaire : `nl_assessment_owner` si Q-S3 approuvée, sinon `nl_owner`) : création/reprise de tentative, enregistrement de réponse, soumission (`SELECT … FOR UPDATE` sur la tentative, idempotence par `submit_request_id`), notation interne (non exécutable par `nl_api`), expiration, neutralisation, restitution, lecture/écriture éditoriale du corrigé | verrouillage concurrent, moteur (en 2.3.2 pour la logique complète, si vous le décidez) |
| 12 | Privilèges : révocation de table + privilèges de colonne (§ 4.2) ; `EXECUTE` ciblés ; aucun élargissement | moindre privilège |
| 13 | `verify_head.sql` et inventaire D14 mis à jour | contrôle CI |

**Downgrade sécurisé** (`0013_…_down.sql`) : refuse de s'exécuter si `quiz_versions`, `module_version_quizzes`,
`question_safety_retractions`, `attempt_status_events` ou une colonne ajoutée contiennent des données (aucune
suppression de données) ; sinon supprime les objets ajoutés, rétablit les contraintes et privilèges de 0012
(y compris le SELECT de table de 0009, dans l'état exact d'origine) et la PK d'origine. Validé par le job CI
« Alembic réel (upgrade / downgrade / upgrade) » et `verify_base.sql`.

## 6. Tests SQL proposés pour 0013 (non écrits)

Fichier prévu : `database/tests/test_assessment_0013.py` (pytest + psycopg, base réelle, deux connexions pour la
concurrence, rôle `nl_api` en LOGIN de test comme `test_postgres_roles.py`).

| # | Cas | Attendu |
|---|---|---|
| S-01 | `nl_api` : `SELECT is_correct, match_key, correct_order, feedback_i18n FROM answers` ; `SELECT explanation_i18n FROM questions` ; `SELECT * FROM answers` | `permission denied` |
| S-02 | `has_table_privilege` / `has_column_privilege` sur chaque colonne de corrigé | faux ; colonnes non sensibles vraies |
| S-03 | Lecture indirecte : sous-requête, `EXISTS (… WHERE is_correct)`, `UPDATE … RETURNING`, `COPY`, `row_to_json(answers)` | refusées |
| S-04 | Contournement par vue : création de vue refusée (pas de `CREATE`) ; test `pg_depend` sur les vues existantes | aucune vue exposant le corrigé |
| S-05 | Contournement par fonction : `pg_temp` (TEMP refusé), fonction homonyme dans un autre schéma (`search_path` fixé), appel d'une fonction interne de notation | refusés |
| S-06 | Accès éditorial : auteur `content:create` de l'établissement A lit le corrigé d'une question de A ; auteur de B, relecteur sans portée, apprenant | A : autorisé et journalisé ; autres : refus |
| S-07 | Deux créations de tentative concurrentes (même inscription, même version) | une seule `in_progress` |
| S-08 | Double soumission concurrente (deux connexions) ; rejeu du même `submit_request_id` | un résultat ; rejeu = même résultat ; autre clé = refus |
| S-09 | Modification de `score_points`, `passed`, `status`, `points_awarded` par `nl_api` ; modification d'une tentative close par fonction | refusées |
| S-10 | Modification d'un quiz figé (politique, seuil, mode, tentatives) | refusée |
| S-11 | Modification des options figées (texte, corrigé, ordre, ajout, suppression) | refusée |
| S-12 | Modification du barème (`quiz_questions.points`) d'une version approuvée | refusée |
| S-13 | Suppression d'un utilisateur, d'un module, d'un quiz, d'un établissement ayant un historique | refusée (RESTRICT) |
| S-14 | Retrait d'une question : nouvelle tentative sans la question ; tentative en cours neutralisée ; sous le minimum ⇒ annulée non imputable ; tentative notée inchangée | conforme |
| S-15 | Isolation inter-établissements : question de B dans un quiz de A ; tentative sur une inscription d'un autre établissement | refusée |
| S-16 | Isolation juridictionnelle : question `CA-QC` dans un programme d'une autre juridiction | refusée à la validation d'édition |
| S-17 | Tentative hors inscription, sur une version de quiz non citée par l'édition, sur une édition retirée | refusée |
| S-18 | Accès après révocation ou suspension de l'inscription | création, réponse et soumission refusées ; tentative en cours annulée |
| S-19 | Appel arbitraire du moteur : notation sans tentative, sur la tentative d'un autre, sur une tentative close, avec des réponses passées en paramètre | impossible ou refusé |
| S-20 | Élévation de privilèges : `SET ROLE nl_owner`, `SET SESSION AUTHORIZATION`, `ALTER ROLE`, `GRANT`, `CREATE FUNCTION` par `nl_api` | refusés |
| S-21 | `form_snapshot` contenant une clé de corrigé | refusé par contrainte |
| S-22 | Journal en ajout seul (`attempt_status_events`, `question_safety_retractions`) : UPDATE/DELETE | refusés |
| S-23 | Arithmétique : seuils exacts, fractions d'association 1/3, 2/7, 5/8 ; affichage tronqué | réussite exacte, aucun flottant |
| S-24 | Downgrade avec données | refusé, aucune suppression |
| S-25 | Non-régression : réexécution de `GRANT SELECT ON ALL TABLES` dans un test | le test S-02 échoue (garde-fou A14) |

Ces cas complètent la matrice T-01 à T-66 de [PHASE2.3-TEST-PLAN](PHASE2.3-TEST-PLAN.md).

## 7. Validation Windows et contrôle de sauvegarde en attente

Le contrôle `sauvegarde_worker_arrete_non_redemarre` (script `validate-phase2.2.4.ps1`) n'a jamais été exécuté
dans un **passage Windows complet**. Il sera exécuté dans le **prochain passage complet pertinent** — celui de
2.2.6-a4 s'il intervient avant 2.3.1, sinon celui de 2.3.1 — et non reporté à 2.3.6. Préalable :
`scripts/preflight-phase2.2.4.ps1` (mémoire) sans contournement ; aucun passage lourd en parallèle. **E3-3 reste
ouvert.**

## 8. Conditions préalables (mission 23 du 2026-11-29)

| # | Condition | État au 2026-11-29 |
|---|---|---|
| 1 | PR documentaire intégrée | **fait** (PR #24, `e30be74`) ; la présente révision documentaire reste locale |
| 2 | CI 8/8 sur `main` après fusion | **fait** (8/8 sur `e30be74`) |
| 3 | ADR 0012 à 0014 actualisés et approuvés | **fait** (approuvés le 2026-11-29, conformité § 5 de DECISIONS-REMAINING) |
| 4 | Formule de notation corrigée | **fait** (ADR-0013) |
| 5 | Douze tables vérifiées sur la base Windows réelle | **fait** (2026-11-29) |
| 6 | Zéro ligne confirmé | **fait** : 0 ligne dans les douze tables |
| 7 | Sauvegarde préalable vérifiée | à faire avant la migration (`scripts/backup-restore-media.ps1`, vérification de restauration) |
| 8 | Migration 0012 confirmée | **fait** : `0012_enrollment_learning_journey` sur la base Windows |
| 9 | Audit des permissions | **fait** sur base jetable (§ 2) ; à confirmer sur Windows au passage complet |
| 10 | Propriétaire SQL choisi | **fait** : `nl_assessment_owner` (Q-S3 approuvée) |
| — | Q-V1b / Q-V2 | **approuvées** : 5 tables, 84 au total ; blocage pédagogique sécurisé |

Si une condition échoue, le lot 2.3.1 s'arrête.

## 9. GO/NO-GO pour 2.3.1

**NO-GO** tant que les conditions du § 8 ne sont pas toutes satisfaites (notamment 1, 5–7, 10 et Q-V1b). Ensuite :
**GO** pour `phase-2.3.1-assessment-model`, limitée à 0013, ses fonctions d'invariants et ses tests SQL (aucun
frontend, aucun point d'accès de tentative, aucun moteur complet de 2.3.2).
