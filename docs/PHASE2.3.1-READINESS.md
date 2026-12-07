# Phase 2.3.1 — Préparation de la migration 0013 (audit, plan, protection des corrigés, tests)

> **Mise à jour du 2026-12-06** : garde d'entrée verrouillée et validation stricte d'un rôle `nl_assessment_owner`
> préexistant ajoutées à 0013 (même schéma final) ; tests privilégiés isolés (EV-3). Voir VALIDATION § 6 ter.
>
> **Statut (mis à jour) : migration 0013 écrite et testée localement** sur la branche non poussée
> `phase-2.3.1-assessment-model` ; validation Windows complète réussie le 2026-12-03 (0 échec). Le
> présent document reste la **préparation** (audit, plan, matrice cible) ; l'état **effectif** après 0013 est au
> § 4.6, les écarts au plan dans [PHASE2.3.1-TRACEABILITY § 5](PHASE2.3.1-TRACEABILITY.md), la validation dans
> [VALIDATION-PHASE2.3.1](VALIDATION-PHASE2.3.1.md). Audit initial sur `main` `b13d1b2`, actualisé sur `dc66f83`
> puis `57f9b87` (tête `0012_enrollment_learning_journey`, 79 tables). Modèle cible :
> [PHASE2.3-DATA-MODEL](PHASE2.3-DATA-MODEL.md) ; décisions : [PHASE2.3-DECISIONS-REMAINING](PHASE2.3-DECISIONS-REMAINING.md) ;
> sécurité : [PHASE2.3-SECURITY](PHASE2.3-SECURITY.md).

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

## 3. Tables nouvelles de 0013 (périmètre approuvé)

**Cinq nouvelles tables** (Q-V1b approuvée le 2026-11-29) : 79 → **84** tables.

| # | Table | Rôle | Couvert pour 2.3.1–2.3.4 |
|---|---|---|---|
| 1 | `quiz_versions` | politique figée d'une version de quiz, objectifs essentiels | oui |
| 2 | `module_version_quizzes` | rattachement version de module → version de quiz (`required`, Q-M1) | oui |
| 3 | `question_safety_retractions` | retraits de sécurité (ajout seul, Q-V1) | oui |
| 4 | `attempt_status_events` | journal des transitions et événements de tentative (ajout seul) | oui |
| 5 | `question_objectives` | lien figé version de question → objectif pédagogique (Q-V1b) | oui (réutilisé par Q-C2 en 2.3.5) |

Hors 0013 : `competency_evidence` (Q-C1, migration de 2.3.5) ; rôle `results_viewer` (donnée de référence, 2.3.5) ;
politique de rétention par juridiction (Q-R1, avant production). Tables Phase 1 **réutilisées** (Q-D3) : `questions`,
`answers`, `quizzes`, `quiz_questions`, `exam_attempts`, `attempt_responses`, `learning_objectives`.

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

**Décision** : recommandation initiale A ; **Q-S3 approuvée le 2026-11-29** ⇒ option **B** retenue pour 2.3.1
(propriétaire dédié `nl_assessment_owner`, § 4.5), avec les mesures communes du § 4.2. C seulement si l'audit externe
l'exige.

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

### 4.5 Q-S3 (approuvée) — Propriétaire dédié `nl_assessment_owner`

Décision (Q-S3, approuvée le 2026-11-29) : rôle `nl_assessment_owner` **NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION
NOBYPASSRLS**, créé par la migration (même schéma de création idempotente que `nl_media_scanner` en 0008), membre
d'**aucun** rôle et dont **aucun** rôle n'est membre ; propriétaire des **seules** fonctions sensibles
d'évaluation (tentatives, notation, expiration, neutralisation, restitution, lecture/écriture éditoriale du
corrigé). Les **tables restent la propriété de `nl_owner`** : le nouveau rôle n'en est pas propriétaire, donc les
déclencheurs et contraintes s'appliquent aussi à ses fonctions et il ne peut ni modifier ni désactiver une table.

#### Matrice exacte des privilèges (référence normative, complétée le 2026-12-02)

Noms de fonctions **provisoires** (fixés à l'implémentation) : F1 `nl_attempt_start` (création ou reprise),
F2 `nl_attempt_save_response`, F3 `nl_attempt_submit`, F4 `nl_attempt_grade` (interne), F5 `nl_attempt_expire_due`
(balayage), F6 `nl_question_retract` (retrait et neutralisation), F7 `nl_attempt_result` (restitution selon le mode),
F8 `nl_editorial_question_key` (lecture d'un corrigé), F9 `nl_editorial_question_save` (brouillon de question et
options). Toutes : SECURITY DEFINER, propriétaire `nl_assessment_owner`, `SET search_path = pg_catalog, public`,
`REVOKE EXECUTE … FROM PUBLIC`. **Contrôle d'accès commun** : `nl_actor()` (identité déclarée, R2/A13) puis
`nl_quiz_access` / `nl_learning_access` (apprenant) ou `nl_user_has_permission` dans la portée de l'établissement
(éditorial). Aucun droit n'est accordé `WITH GRANT OPTION`. Tout droit absent de cette matrice est **refusé**.

| Objet | Opération | Fonctions | Justification | Contrôle d'accès | Test positif | Test négatif |
|---|---|---|---|---|---|---|
| Schéma `public` | USAGE | toutes | résolution des objets qualifiés | — | S-44 | S-41 : CREATE refusé |
| Base | CONNECT, TEMP, CREATE | **aucune** | rôle NOLOGIN ; `pg_temp` interdit (masquage) | — | — | S-40, S-41 : refusés |
| `answers` | SELECT (toutes colonnes) | F4, F7, F8 | notation et restitution du corrigé | F4 interne ; F7 selon le mode et la clôture ; F8 portée éditoriale et journal | S-06, S-23 | S-01 (pour `nl_api`) |
| `answers` | INSERT, UPDATE (options de **brouillon**) | F9 | `nl_api` ne peut écrire des options sans lire le corrigé (`UPDATE … WHERE is_correct`) | `content:create` dans la portée ; garde : question `draft` | S-44 | S-11 (version figée) |
| `answers` | DELETE, TRUNCATE | **aucune** | une option de version n'est jamais supprimée ; un brouillon est corrigé par mise à jour | — | — | S-41 |
| `questions` | SELECT (toutes colonnes) | F1, F4, F6, F7, F8 | composition de la tentative, notation, retrait, restitution | idem | S-44 | — |
| `questions` | INSERT, UPDATE (colonnes de brouillon et de statut) | F9 | `explanation_i18n` est un corrigé : écriture par fonction seulement | `content:create` ; garde : `draft` seulement ; transitions par garde Q-E1 | S-28, S-29 | S-11, S-29 |
| `questions` | DELETE, TRUNCATE | **aucune** | historique conservé | — | — | S-41 |
| `quizzes`, `quiz_versions`, `quiz_questions`, `module_version_quizzes` | SELECT | F1, F3, F4, F6, F7 | politique figée, barème, rattachement, citation par l'édition | idem | S-44 | — |
| `quiz_versions`, `quiz_questions`, `module_version_quizzes` | INSERT, UPDATE, DELETE | **aucune en 2.3.1** | aucune fonction sensible ne les écrit ; l'écriture éditoriale de leurs brouillons relève de 2.3.3 (droit à décider alors ; aucun corrigé en jeu) | — | — | S-41 |
| `question_objectives` | **SELECT** | F4, F6 | couverture des objectifs essentiels (neutralisation, annulation, Q-V1 et Q-V2) | interne aux fonctions | S-36, S-39 | — |
| `question_objectives` | INSERT, UPDATE, DELETE, TRUNCATE, ALTER, délégation | **refusés** | orientation approuvée le 2026-12-02 ; les liens ne sont pas un corrigé | — | — | S-41 |
| `learning_objectives` | SELECT | F4, F6 | objectifs essentiels et couverture | — | S-36 | — |
| `question_safety_retractions` | SELECT, INSERT | F1, F6 | exclusion des questions retirées ; enregistrement d'un retrait | F6 : permission éditoriale de retrait dans la portée | S-14 | S-22 (UPDATE/DELETE) |
| `exam_attempts` | SELECT ; INSERT ; UPDATE (colonnes d'état, de score, de clôture, `quota_imputable`) | F1–F7 | cycle de vie de la tentative | `nl_quiz_access` ; verrou `FOR UPDATE` | S-07, S-08 | S-09 (pour `nl_api`), S-38 |
| `attempt_responses` | SELECT, INSERT, UPDATE | F2, F4, F7 | enregistrement des réponses, notation, restitution | tentative `in_progress` de l'acteur | S-08 | T-10 (réponses gelées) |
| `attempt_status_events` | SELECT, INSERT | F1–F6 | journal des transitions et événements | — | S-38 | S-22 |
| `enrollments`, `programs`, `modules`, `program_releases`, `program_release_modules`, `program_release_prerequisites`, `module_versions`, `module_version_lessons`, `module_version_lesson_versions`, `lesson_versions` | SELECT | F1, F3, F6 (par `nl_quiz_access`) | inscription active, édition, citation, juridiction, établissement | — | S-37 | S-17, S-18 |
| `audit_logs` | INSERT | F6, F8, F9 | journalisation (`question.key_viewed`, retraits, alertes éditoriales) | — | S-06, S-49 | S-49 (contenu) |
| `nl_actor`, `nl_user_has_permission`, `nl_learning_access`, `nl_quiz_access` | EXECUTE | toutes | contrôle d'accès sans dupliquer les règles | — | S-44 | — |
| Fonctions F1–F9 | propriétaire | — | seules fonctions sensibles d'évaluation | — | S-42 | S-42 |
| Tables, vues, séquences, types, schémas | propriété | **aucune** | tables sous gouvernance D14 (`nl_owner`) | — | S-42 | S-42 |

**Différences avec la matrice résumée du 2026-11-29** (signalées) : ajout de la ligne `question_objectives`
(SELECT seul) et de `learning_objectives` (SELECT) ; **retrait** des droits INSERT/UPDATE de brouillon sur
`quiz_versions`, `quiz_questions` et `module_version_quizzes`, qu'aucune fonction sensible de 2.3.1 n'utilise
(réduction de privilège ; à réexaminer en 2.3.3) ; refus explicites de DELETE et TRUNCATE ; fonctions nommées et
tests associés.

**Accès de `nl_api`** (rappel) : SELECT de **colonnes** non sensibles sur `answers` (`id`, `question_id`,
`position`, `text_i18n`) et `questions` (toutes sauf `explanation_i18n`) ; SELECT de table inchangé ailleurs ;
EXECUTE sur F1, F2, F3, F5, F6, F7, F8, F9 seulement (**jamais F4**) ; aucune écriture sur `answers`, `questions`,
`exam_attempts`, `attempt_responses`, `attempt_status_events`, `question_safety_retractions`.

**Proposition à confirmer à l'autorisation de 2.3.1 (non approuvée)** : les liens `question_objectives` d'une
version **en brouillon** sont écrits par `nl_api` (INSERT, DELETE), comme les autres tables de liens éditoriales
de 0009 (`lesson_version_references`, `module_version_lessons`), une garde refusant toute écriture dès que la version
quitte `draft`. Alternative : les écrire par F9, ce qui exigerait INSERT et DELETE pour `nl_assessment_owner`,
contraires à l'orientation approuvée.

**Séquences, fonctions appelées, schémas.** Aucune séquence nouvelle : les nouvelles tables utilisent des
identifiants `uuid` (`gen_random_uuid()`, fonction intégrée). `audit_logs.id` est une colonne `GENERATED ALWAYS AS
IDENTITY` : l'insertion ne devrait exiger aucun droit sur sa séquence implicite ; **à confirmer par S-44** (si
PostgreSQL l'exige, `USAGE` sur cette seule séquence). `sha256()` et les fonctions jsonb sont intégrées. Les
**déclencheurs** existants s'exécutent avec les droits de l'appelant (ici `nl_assessment_owner`) : ceux qui lisent
d'autres tables (validation d'édition, établissement, audit chaîné) seront inventoriés à l'implémentation ; S-44
exécute chaque fonction de bout en bout avec les seuls droits ci-dessus, et tout droit supplémentaire nécessaire sera
ajouté à cette matrice **avec sa justification**, jamais par un droit global. Le changement de propriétaire des
fonctions est fait par la connexion de migration (privilégiée), sans `CREATE` pour `nl_assessment_owner`.

Comparaison avec `nl_owner` comme propriétaire : un défaut dans une fonction SECURITY DEFINER possédée par
`nl_owner` s'exécute avec **tous** les droits (y compris `ALTER TABLE`, désactivation de déclencheurs) ; avec
`nl_assessment_owner`, il est borné aux droits ci-dessus. Coût : un rôle de plus à créer (rôles de cluster, création
idempotente), inventaire D14 et `test_postgres_roles.py` étendus, downgrade qui supprime le rôle seulement s'il ne
possède plus rien. **Q-S3 APPROUVÉE le 2026-11-29** : 0013 créera ce rôle (aucun mot de passe, aucun `SET ROLE` possible depuis
`nl_api`, aucun privilège global, aucun `CREATE` sur les schémas applicatifs à l'exécution, aucun `TEMP`). **Rôle
non créé à ce jour.**
Elle ne change rien à R2/A13 : la confiance dans `nl.actor_id` demeure (§ 4.4).

> **Correctif (audit du 2026-12-03)** : la valeur `SET search_path = pg_catalog, public` mentionnée ci-dessus est
> abandonnée ; sans `pg_temp` explicite, PostgreSQL recherche `pg_temp` **en premier** pour les relations. Les
> fonctions utilisent `public, pg_temp`, effectivement identique à `pg_catalog, public, pg_temp`
> ([AUDIT § 3](AUDIT-PHASE2.3.1-SECURITE.md)).

### 4.6 Privilèges EFFECTIFS après 0013 (2.3.1) — distincts de la matrice future du § 4.5

La matrice du § 4.5 décrit les privilèges **futurs** de `nl_assessment_owner`, liés aux fonctions F1–F9. Aucune de
ces fonctions n'est créée en 2.3.1 (autorisation du 2026-12-02 : invariants seulement, aucun privilège anticipé).
Les privilèges effectifs après 0013 sont donc :

| Rôle | Objet | Privilège effectif | Vérification |
|---|---|---|---|
| `nl_assessment_owner` | — | **aucun** : NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS, sans mot de passe, sans appartenance, ne possède aucun objet, aucun privilège reçu | `test_s40_s41_s42`, `verify_head`, `post_2_3_1.sql` |
| `nl_api` | `answers` | SELECT de colonnes `id`, `question_id`, `position`, `text_i18n` seulement (plus de SELECT de table) | `test_s01_s02`, `verify_head` |
| `nl_api` | `questions` | SELECT de toutes les colonnes **sauf** `explanation_i18n` | idem |
| `nl_api` | 5 nouvelles tables | SELECT seulement | `post_2_3_1.sql` |
| `nl_api` | `questions`, `answers`, `question_references`, `quizzes`, `quiz_questions`, `exam_attempts`, `attempt_responses`, 5 nouvelles tables | **aucune** écriture (INSERT, UPDATE, DELETE, TRUNCATE) | `test_s09`, `post_2_3_1.sql` |
| `nl_api` | `nl_question_objective_set(uuid, uuid, boolean)` | EXECUTE (M1 : liens de brouillon, contrôlés et journalisés) | `test_s34_s35` |
| `nl_api` | `nl_question_retract(uuid, text)` | EXECUTE (`content:review` ou `content:publish` dans la portée ; ne lit aucun corrigé) | `test_s14_s39` |
| `nl_api` | `nl_publish_cited_quiz_versions(uuid)` | EXECUTE (appelée par le déclencheur de publication ; sans effet hors version de module publiée) | `test_api_connection_publishes_…` |
| `nl_api` | `nl_quiz_version_validity(uuid)` | EXECUTE (SECURITY INVOKER : ne contourne aucun droit) | `test_s14_s39` |
| PUBLIC | les 4 fonctions | **aucun** EXECUTE | `test_postgres_roles`, `post_2_3_1.sql` |

Les trois nouvelles fonctions SECURITY DEFINER appartiennent à `nl_owner`, avec `SET search_path = public, pg_temp`
(convention D14) : elles portent sur des données sans corrigé. La première fonction lisant un corrigé (F4, 2.3.2)
appartiendra à `nl_assessment_owner` ; `nl_enforce_ownership()` (exécutée à la fin de chaque migration) devra alors
l'exclure explicitement, sinon elle la réattribuerait à `nl_owner`. R2, A13 et Q-S5 restent **ouverts**.

## 5. Plan de la migration 0013 (écrite en 2.3.1 ; écarts : TRACEABILITY § 5)

Fichiers prévus : `database/schema/0013_assessment_versioning.sql`, `…_down.sql`,
`services/api/alembic/versions/0013_assessment_versioning.py`, `database/checks/verify_head.sql` (mis à jour).

| Étape | Contenu | Principe |
|---|---|---|
| 0 | Garde d'entrée : `RAISE EXCEPTION` si l'une des **douze** tables d'évaluation et de compétences contient une ligne | préservation des données : la migration ne convertit rien et refuse de s'appliquer sur des données inattendues |
| 1 | Cascades → RESTRICT : `exam_attempts.user_id`, `exam_attempts.quiz_id`, `attempt_responses.attempt_id`, `answers.question_id`, `question_references.question_id`, `quiz_questions.quiz_id`, `quizzes.module_id/lesson_id`, `questions.organization_id`, `competency_assessments.user_id/competency_id` | suppression des cascades destructives (nouvelles contraintes nommées ; anciennes supprimées dans la même transaction) |
| 2 | `questions` : `lineage_id`, `derived_from_id`, `jurisdiction_id`, `content_sha256`, `submitted_at`, `published_at`, `archived_at`, `next_review_due`, `media_asset_id`, `competency_framework_version` ; statuts à 5 états (Q-E1) ; `UNIQUE (lineage_id, version_no)` ; index partiel « un seul brouillon par lignée » ; `ix_questions_bank` recréé | versionnement |
| 3 | `quiz_versions` (politique figée, statut, auteur, relecteur, empreinte, `UNIQUE (quiz_id, version_no)`, `UNIQUE (id, quiz_id)`, seuil 1–10 000 centièmes, `min_valid_questions` ≤ nombre de questions, 1 à 200 questions, `essential_objective_ids`) ; garde rendant inertes `quizzes.pass_mark_pct`, `shuffle`, `status` | versionnement |
| 4 | `quiz_questions` : `quiz_version_id` + clé composite vers `quiz_versions (id, quiz_id)` ; PK → `(quiz_version_id, question_id)` | versionnement |
| 5 | `module_version_quizzes` ; **Q-M1 (approuvée)** : déclencheur « `required` ⇒ version en mode `assessment` », mode immuable dès l'approbation ; **Q-V1b (approuvée)** : `question_objectives` (RESTRICT, `UNIQUE (question_id, objective_id)`, objectif du module concerné, juridiction et établissement compatibles, immuable dès l'approbation) et garde d'immutabilité des objectifs cités par une version de question **ou** par `quiz_versions.essential_objective_ids` | rattachement aux éditions |
| 6 | Gardes d'immutabilité : version de question/quiz `approved`/`published` ⇒ aucune modification de la question, des options, des points, de la politique ; archivage refusé si citée par une édition publiée (`nl:in_use`, comme 0006) | protection des éditions |
| 7 | Validation d'édition étendue : versions de quiz approuvées, questions approuvées, sources actives et vérifiées si programme médical, **juridiction** des questions = juridiction du métier du programme ou NULL (même règle que 0006 pour les leçons), établissement cohérent | isolation juridictionnelle et d'établissement |
| 8 | `exam_attempts` : `enrollment_id` (+ clé composite `(enrollment_id, user_id)` vers `enrollments`, comme `student_progress`), `release_id`, `quiz_version_id`, `attempt_no`, `client_request_id`, `submit_request_id`, `grading_rule`, `voided_reason`, `quota_imputable`, `score_units` ; `UNIQUE (user_id, client_request_id)` ; **index unique partiel** `(enrollment_id, quiz_version_id) WHERE status = 'in_progress'` ; contrainte `form_snapshot` sans clés de corrigé | protection des résultats historiques |
| 9 | `attempt_status_events` (ajout seul : déclencheur refusant UPDATE/DELETE) ; garde de transitions de `exam_attempts` (graphe ARCHITECTURE § 6, Q-A2) ; tentative close immuable ; réponses gelées hors `in_progress` | contrôle des transitions |
| 10 | `question_safety_retractions` (ajout seul) | retrait de sécurité |
| 11 | Fonctions SECURITY DEFINER F1–F9 (propriétaire : `nl_assessment_owner`, Q-S3 approuvée ; matrice § 4.5) : création/reprise de tentative, enregistrement de réponse, soumission (`SELECT … FOR UPDATE` sur la tentative, idempotence par `submit_request_id`), notation interne (non exécutable par `nl_api`), expiration, neutralisation, restitution, lecture/écriture éditoriale du corrigé | verrouillage concurrent ; la notation est livrée **en SQL dans 2.3.1** (plan 2.3 § 2 : « fonctions de tentative et de notation ») ; 2.3.2 livre les routes API |
| 12 | Privilèges : révocation de table + privilèges de colonne (§ 4.2) ; `EXECUTE` ciblés ; aucun élargissement | moindre privilège |
| 13 | `verify_head.sql` et inventaire D14 mis à jour | contrôle CI |

**Downgrade sécurisé** (`0013_…_down.sql`) : refuse de s'exécuter si `quiz_versions`, `module_version_quizzes`,
`question_safety_retractions`, `attempt_status_events` ou une colonne ajoutée contiennent des données (aucune
suppression de données) ; sinon supprime les objets ajoutés, rétablit les contraintes et privilèges de 0012
(y compris le SELECT de table de 0009, dans l'état exact d'origine), la PK d'origine, et supprime
`nl_assessment_owner` seulement s'il ne possède plus aucun objet (S-46). Validé par le job CI
« Alembic réel (upgrade / downgrade / upgrade) » et `verify_base.sql`.

### 5.1 Cohérence du modèle (vérification du 2026-12-02, sur le schéma 0001–0012)

| Point | Constat | Traitement prévu |
|---|---|---|
| Clés étrangères | les cascades destructives listées à l'étape 1 sont converties en RESTRICT | conforme |
| **Clés Phase 1 en `SET NULL` ou `CASCADE` vers une version figée** (constat nouveau) | `questions.competency_id`, `author_id`, `media_resource_id` (SET NULL) ; `learning_objectives.module_id`, `lesson_id` et `objective_competencies` (CASCADE) : la suppression du parent tenterait de **modifier** ou de supprimer une ligne figée ; la garde d'immutabilité ou une clé RESTRICT l'empêcherait, mais la règle resterait implicite | **à ajouter à l'étape 1** : conversion en RESTRICT (S-48). Complément de l'étape 1, sans table ni colonne nouvelle |
| Unicité | `(lineage_id, version_no)`, `(quiz_id, version_no)`, `(question_id, objective_id)`, `(user_id, client_request_id)`, tentative en cours unique | conforme |
| Index | index partiels (brouillon unique par lignée, tentative en cours), `ix_questions_bank` recréé sur les statuts Q-E1, index des nouvelles clés étrangères | conforme |
| Versions indépendantes et éditions figées | chaîne figée, immutabilité dès `approved`, `nl:in_use` | conforme |
| Inscriptions | clé composite `(enrollment_id, user_id)` ; aucun transfert, aucune réouverture | conforme |
| Juridictions et établissements | validation d'édition étendue aux questions et aux liens d'objectifs | conforme |
| Tentatives et réponses | graphe de transitions, gel, verrou `FOR UPDATE` | conforme |
| Objectifs pédagogiques | `learning_objectives` n'est pas versionnée : le référentiel est **figé par l'immutabilité des objectifs cités** (version de question approuvée ou objectif essentiel d'une version de quiz approuvée) | conforme (S-36) |
| Journaux | ajout seul, sans corrigé ni réponse | conforme |
| Droits PostgreSQL | matrice § 4.5 ; écriture des liens d'objectifs en brouillon **à confirmer** | proposition |
| Verrous | `FOR UPDATE` sur la tentative, `clock_timestamp()` après verrou, `SKIP LOCKED` pour le balayage | conforme |
| Downgrade | refus si données ; retour exact à 0012 | conforme |

Aucune autre modification du périmètre approuvé (5 tables, 84 au total, réutilisation Phase 1).

## 6. Tests SQL de 0013 (écrits : `database/tests/test_assessment_0013.py`, 37 tests regroupant les cas)

Fichier prévu : `database/tests/test_assessment_0013.py` (pytest + psycopg, base réelle, deux connexions pour la
concurrence, rôle `nl_api` en LOGIN de test comme `test_postgres_roles.py`). Correspondance avec les exigences :
[PHASE2.3.1-TRACEABILITY](PHASE2.3.1-TRACEABILITY.md).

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
| S-26 | Garde d'entrée : une ligne dans chacune des douze tables, tour à tour | migration refusée, base intacte |
| S-27 | Base 0012 sans données d'évaluation | migration appliquée ; `verify_head` : 84 tables |
| S-28 | Versionnement des questions : doublon `(lineage_id, version_no)`, second brouillon d'une lignée, adaptation (`derived_from_id`), empreinte | refusés / nouvelle lignée / empreinte reproductible |
| S-29 | Workflow Q-E1 (question et quiz) : transitions hors graphe, auto-approbation, archivage d'une version citée par une édition publiée | refusés |
| S-30 | Version de quiz : seuil 0 et 10 001, 0 et 201 questions, `min_valid_questions` invalide ; écriture de `quizzes.pass_mark_pct`, `shuffle`, `status` | refusés |
| S-31 | Options : identifiant d'option partagé entre deux versions ; nouvelle version ⇒ nouvelles options | refusé / conforme |
| S-32 | Chaîne : version de quiz non approuvée rattachée ; question non approuvée dans une version de quiz approuvée ; média de question non `clean` | refusés |
| S-34 | `question_objectives` valide sur un brouillon ; couverture calculée | accepté ; couverture exacte |
| S-35 | `question_objectives` : doublon ; objectif d'un autre module ; autre établissement ; juridiction incompatible ; modification ou suppression après approbation ; modification ou suppression d'un objectif cité | refusés |
| S-36 | Objectifs essentiels non couverts à l'approbation ; modification d'un objectif essentiel cité | refusées |
| S-37 | Tentative sur l'inscription d'un autre utilisateur ; inscription terminée ou retirée | refusées (clé composite, accès) |
| S-38 | Transitions de tentative hors graphe Q-A2 ; nombre d'événements par transition | refusées ; exactement un événement |
| S-39 | Q-V2 : quiz `required` invalide ⇒ création refusée, tentatives en cours annulées non imputables, aucune réussite ni complétion de module, prérequis verrouillés, leçons indépendantes accessibles, inscription terminée non rouverte, édition de l'inscription inchangée, événement d'audit | conforme (traçabilité § 4) |
| S-40 | Attributs de `nl_assessment_owner` (`pg_roles`, `pg_authid.rolpassword`), appartenances (`pg_auth_members`) | exacts ; aucune appartenance |
| S-41 | Énumération des privilèges effectifs de `nl_assessment_owner` (tables, colonnes, fonctions, schémas, base) et des options de délégation | identiques à la matrice § 4.5 |
| S-42 | Propriété : F1–F9 à `nl_assessment_owner`, SECURITY DEFINER, `search_path` fixé ; aucune table, vue, séquence, type ou schéma possédé par ce rôle | conforme |
| S-43 | Depuis `nl_api` : `SET ROLE nl_assessment_owner`, `ALTER FUNCTION`, `CREATE OR REPLACE` d'une fonction sensible, `GRANT EXECUTE … TO PUBLIC`, appel de F4 | refusés |
| S-44 | Chaque fonction F1–F9 exécutée de bout en bout (déclencheurs et fonctions appelées compris) avec les seuls droits de la matrice | aucune erreur de privilège |
| S-45 | Retrait de sécurité concurrent à une soumission ; balayage `SKIP LOCKED` | règle ADR-0013 respectée ; un seul résultat |
| S-46 | Upgrade → downgrade → upgrade sans données : comparaison du catalogue (privilèges 0009, PK, contraintes, rôles) avec 0012 | identique ; rôle supprimé |
| S-47 | Non-régression : `test_postgres_roles.py`, inventaire SECURITY DEFINER, `verify_base`/`verify_head`, suite complète, `validate-phase2.2.4.ps1` complet | 0 échec |
| S-48 | Suppression d'une compétence, d'un auteur, d'une ressource, d'un module ou d'une leçon référencés par une version figée | refusée (RESTRICT), version intacte |
| S-49 | Contenu de `audit_logs` (`question.key_viewed`, retraits) et de `attempt_status_events` | aucun corrigé ni réponse |

Ces cas complètent la matrice T-01 à T-78 de [PHASE2.3-TEST-PLAN](PHASE2.3-TEST-PLAN.md). Le numéro S-33 n'est pas attribué (le cas Q-M1 est T-75) : **48 cas SQL** nommés (S-01 à S-49, sauf S-33).

## 7. Contrôle de sauvegarde

`sauvegarde_worker_arrete_non_redemarre` a été **exécuté et réussi en passage Windows complet** le 2026-12-01
(validation 2.2.6-a, 57/57) : il quitte les validations en attente et **reste obligatoire** dans toutes les
non-régressions futures, dont celle de 2.3.1. **E3-3 reste ouvert** (sauvegarde non atomique entre PostgreSQL et
RustFS).

## 8. Conditions avant la migration 0013 (actualisées le 2026-12-02)

### 8.1 Conditions documentaires

| # | Condition | État |
|---|---|---|
| D-1 | ADR 0012, 0013, 0014 conformes et approuvés ; ADR-0015 proposé | **satisfaite** (DECISIONS-REMAINING § 5) |
| D-2 | Q-S3 intégrée | **satisfaite** (ADR-0014, § 4.5) |
| D-3 | Q-V1b intégrée | **satisfaite** (ADR-0012 déc. 9, § 3, § 5 étape 5) |
| D-4 | Q-V2 intégrée | **satisfaite** (ADR-0013 ; répartition SQL/ultérieur : traçabilité § 4) |
| D-5 | Matrice des privilèges complète | **satisfaite sous réserve** : § 4.5 complète, dont `question_objectives` ; écriture des liens de brouillon par `nl_api` **à confirmer** ; droits des déclencheurs à démontrer par S-44 |
| D-6 | Matrice de traçabilité complète | **satisfaite** : 39 exigences, toutes avec tests prévus ([traçabilité](PHASE2.3.1-TRACEABILITY.md)) |
| D-7 | Plan de tests actualisé | **satisfaite** : 48 cas SQL (§ 6), T-01 à T-78 |
| D-8 | Dépendances 2.2.6-b documentées | **satisfaite** (plan 2.3 § 4, feuille de route) |

Ces conditions ne deviennent effectives qu'après **fusion** de la PR documentaire.

### 8.2 Conditions opérationnelles (à reconfirmer **immédiatement avant** la migration)

Les vérifications antérieures (douze tables vides et migration 0012 constatées le 2026-11-29) **ne suffisent pas** :
elles seront refaites juste avant 0013.

| # | Condition | État |
|---|---|---|
| O-1 | PR documentaire fusionnée | à faire (fusion manuelle) |
| O-2 | CI de `main` 8/8 après cette fusion | à faire |
| O-3 | Branche principale synchronisée (poste et dépôt) | à faire |
| O-4 | Copie de travail propre, aucun verrou Git | à faire |
| O-5 | Contrôle préalable Windows (`scripts/preflight-phase2.2.4.ps1`), sans contournement | à faire |
| O-6 | Vérification **réelle** des douze tables (commande du § 1) | à faire |
| O-7 | **Zéro ligne** dans chacune | à faire ; une seule ligne ⇒ **arrêt** et stratégie de conservation, **aucune suppression** |
| O-8 | Migration 0012 confirmée sur la base Windows | à faire |
| O-9 | Sauvegarde préalable vérifiée (`scripts/backup-restore-media.ps1`, restauration isolée conforme) | à faire, juste avant la migration |
| O-10 | Audit des privilèges PostgreSQL sur la base Windows (rôles, appartenances, ACL, SECURITY DEFINER) | à faire |
| O-11 | Autorisation explicite d'implémentation | à donner par le porteur de projet |

Si une condition échoue, le lot 2.3.1 s'arrête.

## 9. GO/NO-GO pour 2.3.1

Conditions O-1 à O-11 : porte `scripts/gate-phase2.3.1.ps1` réussie sous Windows le 2026-12-02 (29/29 ; douze
tables vides, 0012, une tête, 79 tables), sauvegarde vérifiée et restauration isolée conformes ; autorisation
conditionnelle d'implémentation donnée le 2026-12-02 ; question des liens `question_objectives` tranchée (M1).
**GO limité** : migration 0013, invariants et tests SQL, sur la branche locale ; l'application à la base Windows
est faite par `scripts/validate-phase2.3.1.ps1` après re-confirmation immédiate. **Aucun push, aucune PR, aucune
fusion** sans autorisation explicite ; aucun point d'accès API, aucun écran, aucune publication médicale.
