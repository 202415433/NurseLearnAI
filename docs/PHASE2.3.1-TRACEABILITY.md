# Phase 2.3.1 — Matrice de traçabilité des exigences (modèle SQL et invariants, migration 0013)

> **Statut : planification.** Aucune exigence n'est livrée : la migration 0013 n'est **ni écrite ni exécutée**,
> aucun rôle ni aucune table n'est créé, aucun test listé ici n'existe encore. Tous les statuts sont donc
> « Planifiée » ; **aucun test futur n'est présenté comme réussi.** Base : `main` `dc66f83` (tête `0012`, 79 tables).
>
> Règle (approuvée le 2026-12-02, [plan 2.3](PHASE2.3-PLAN.md) § 6) : la matrice part des **décisions approuvées**,
> pas du plan de test ; à la validation de 2.3.1, chaque ligne reçoit un statut parmi **Livrée et testée**,
> **Livrée mais non testée**, **Reportée avec approbation**, **Non livrée**, **Bloquée**, avec la preuve
> d'exécution (journal, test, commit). Un passage global réussi **ne suffit pas** à déclarer le périmètre complet :
> toute ligne autre que « Livrée et testée » ou « Reportée avec approbation » arrête le processus avant le push.

## 1. Sources de référence (une par décision)

| Décision | Document de référence (normatif) | Documents qui la résument seulement |
|---|---|---|
| Versionnement, chaîne figée, Q-D3, Q-E1, Q-V1, Q-V1b | [ADR-0012](adr/0012-versionnement-des-evaluations.md) | DATA-MODEL, DECISIONS-REMAINING |
| Tentatives, quota, Q-A2, Q-M1, Q-V2, notation exacte, courses | [ADR-0013](adr/0013-tentatives-et-notation-deterministe.md) | DATA-MODEL § 5, DECISIONS-REMAINING |
| Protection des corrigés, Q-S3 (principe) | [ADR-0014](adr/0014-protection-des-reponses.md) | SECURITY, READINESS § 4 |
| Matrice exacte des privilèges de `nl_assessment_owner` | [PHASE2.3.1-READINESS § 4.5](PHASE2.3.1-READINESS.md) | ADR-0014 (renvoi) |
| Plan de 0013, cohérence du modèle, conditions avant 0013 | [PHASE2.3.1-READINESS](PHASE2.3.1-READINESS.md) §§ 5, 8 | PLAN 2.3 |
| Découpage 2.3.1 à 2.3.6, dépendance 2.2.6-b | [PHASE2.3-PLAN](PHASE2.3-PLAN.md) §§ 2, 4 | feuille de route |
| Historique des arbitrages, statut de chaque question | [PHASE2.3-DECISIONS-REMAINING](PHASE2.3-DECISIONS-REMAINING.md) | — |
| Compétences évaluées (2.3.5) | [ADR-0015](adr/0015-competences-evaluees.md) (**proposé**) | — |

## 2. Cas de test SQL référencés

`S-01` à `S-25` : [PHASE2.3.1-READINESS § 6](PHASE2.3.1-READINESS.md) (existants, inchangés). `S-26` à `S-49` :
ajoutés le 2026-12-02 à partir des décisions finales (même section). `T-xx` : matrice adverse de
[PHASE2.3-TEST-PLAN](PHASE2.3-TEST-PLAN.md). Fichier prévu : `database/tests/test_assessment_0013.py`, base
PostgreSQL réelle, deux connexions pour la concurrence. Aucun plafond n'est fixé au nombre de cas.

## 3. Matrice

Colonnes : Id · Exigence · Source · Décision · Composant prévu · Objet SQL · Test positif · Test adversarial ·
Critère d'acceptation · Statut · Preuve d'exécution future · Dépendance.

| Id | Exigence | Source | Décision | Composant | Objet SQL | Test positif | Test adversarial | Critère d'acceptation | Statut | Preuve future | Dépendance |
|---|---|---|---|---|---|---|---|---|---|---|---|
| EX-01 | Réutiliser les tables Phase 1 (`questions`, `answers`, `quizzes`, `quiz_questions`, `exam_attempts`, `attempt_responses`) sans tables parallèles | ADR-0012 Alternatives | Q-D3 | migration 0013 | colonnes ajoutées ; aucune table `question_versions` | S-27 | — | `verify_head` : 84 tables, aucune table parallèle | Planifiée | journal CI « Alembic réel », `verify_head.sql` | condition opérationnelle O-6 |
| EX-02 | Garde d'entrée : refus si l'une des **douze** tables contient une ligne ; aucune conversion, aucune suppression | READINESS § 5 étape 0 | Q-D3 | migration 0013 | bloc `DO` + `RAISE EXCEPTION` | S-27 | S-26 | une ligne dans n'importe laquelle des 12 tables ⇒ migration refusée, base intacte | Planifiée | test pytest + passage Windows | O-6, O-7 |
| EX-03 | Version de question immuable : lignée, numéro unique, filiation, juridiction, empreinte SHA-256 ; un seul brouillon par lignée | ADR-0012 déc. 2 | Q-D3 | 0013 | `questions.lineage_id`, `version_no`, `derived_from_id`, `content_sha256` ; `UNIQUE (lineage_id, version_no)` ; index partiel | S-28 | S-28, S-11 | doublon de numéro, 2e brouillon refusés ; empreinte reproductible | Planifiée | pytest | — |
| EX-04 | Workflow à 5 états (`draft → medical_review → approved → published → archived`), relecteur ≠ auteur, archivage refusé si cité par une édition publiée | ADR-0012 déc. 6, 6bis | Q-E1 | 0013 | contraintes de statut ; garde de transition ; `nl:in_use` | S-29 | S-29, T-32 | seules les transitions du graphe passent ; auto-approbation refusée | Planifiée | pytest | — |
| EX-05 | Version de quiz : politique figée (seuil 1–10 000 centièmes, mode, tentatives, durée, mélange, `min_valid_questions`, 1 à 200 questions) ; colonnes Phase 1 de `quizzes` inertes | ADR-0012 déc. 3 ; ADR-0013 | Q-D3, Q-V1 | 0013 | `quiz_versions` ; `UNIQUE (quiz_id, version_no)` ; garde sur `quizzes` | S-30 | S-10, S-30, T-71, T-76 | bornes respectées ; écriture des colonnes inertes refusée | Planifiée | pytest | — |
| EX-06 | Options figées propres à chaque version (identifiants jamais partagés) | ADR-0012 déc. 2 | Q-D3 | 0013 | `answers` + garde d'immutabilité | S-31 | S-11, S-31 | options d'une version approuvée non modifiables ni supprimables | Planifiée | pytest | — |
| EX-07 | Chaîne figée édition → version de module → version de quiz → versions de question → options ; seules des versions approuvées sont citées | ADR-0012 déc. 1, 5 | — | 0013 | `module_version_quizzes`, `quiz_questions.quiz_version_id` (clé composite), validation d'édition étendue | S-32 | S-32, T-03, T-05 | version non approuvée refusée au rattachement ou à la validation d'édition | Planifiée | pytest | — |
| EX-08 | Immutabilité des versions figées (question, options, corrigé, points, politique, liens d'objectifs) | ADR-0012 déc. 6bis, 9 | Q-E1 | 0013 | déclencheurs d'immutabilité | S-10 à S-12 | S-10, S-11, S-12, T-19, T-20 | toute modification d'une version `approved`/`published` refusée | Planifiée | pytest | — |
| EX-09 | Versions partagées : réutilisation sans modification croisée ; archivage refusé tant qu'une seule édition publiée cite la version | ADR-0012 déc. 6ter | — | 0013 | `nl:in_use` | S-29 | S-29 | archivage refusé avec une citation publiée | Planifiée | pytest | — |
| EX-10 | Juridiction des questions = juridiction du métier du programme ou commune (même règle que 0006) | ADR-0012 Conséquences | — | 0013 | validation d'édition étendue | S-16 (positif) | S-16 | question `CA-QC` refusée dans un programme d'une autre juridiction | Planifiée | pytest | — |
| EX-11 | Isolation entre établissements (questions, quiz, tentatives) | READINESS § 5 étape 7 | — | 0013 | gardes d'établissement ; `trg_quiz_questions_org` | S-15 (positif) | S-15, T-02 | aucune référence inter-établissements acceptée | Planifiée | pytest | — |
| EX-12 | Intégrité des inscriptions : tentative liée à une inscription **active** de l'apprenant, à l'édition et à une version de quiz citée | DATA-MODEL § 6.4 | — | 0013 | `exam_attempts.enrollment_id` + clé composite `(enrollment_id, user_id)` ; `nl_quiz_access` | S-37 | S-17, S-18, S-37, T-01 | tentative hors inscription, d'un autre utilisateur, sur édition retirée : refusée | Planifiée | pytest | — |
| EX-13 | Transitions d'état des tentatives (graphe Q-A2), tentative close immuable, réponses gelées | ADR-0013 déc. 2, 7 | Q-A2 | 0013 | garde de transition ; `attempt_status_events` | S-38 | S-09, S-38, T-10 | transitions hors graphe refusées ; un événement par transition | Planifiée | pytest | — |
| EX-14 | Une seule tentative `in_progress` par (inscription, version de quiz) ; idempotence de création | ADR-0013 déc. 3 | — | 0013 | index unique partiel ; `UNIQUE (user_id, client_request_id)` | S-07 | S-07 | deux créations concurrentes ⇒ une seule tentative | Planifiée | pytest (2 connexions) | — |
| EX-15 | Historique en ajout seul (`attempt_status_events`, `question_safety_retractions`), sans réponse ni corrigé | ADR-0013 déc. 1 ; READINESS § 4.2.8 | — | 0013 | déclencheurs refusant UPDATE/DELETE | S-22, S-49 | S-22, S-49 | UPDATE/DELETE refusés ; contenu sans corrigé | Planifiée | pytest | — |
| EX-16 | Retrait de sécurité : exclusion des nouvelles tentatives, neutralisation (numérateur et dénominateur), annulation non imputable sous le minimum ou sans couverture, dénominateur nul ⇒ annulation | ADR-0013 déc. 8 | Q-V1 | 0013 | `question_safety_retractions` ; fonction de retrait | S-14 | S-14, T-41, T-57, T-77 | aucune réussite avec dénominateur nul ; tentative notée inchangée | Planifiée | pytest | — |
| EX-17 | Lien figé question → objectif : RESTRICT, sans doublon, objectif du module concerné, juridiction et établissement compatibles, immuable dès l'approbation ; objectif cité immuable | ADR-0012 déc. 9 | Q-V1b | 0013 | `question_objectives` ; `UNIQUE (question_id, objective_id)` ; garde sur `learning_objectives` | S-34 | S-35 | doublon, objectif hors module, autre juridiction ou établissement, modification après approbation : refusés | Planifiée | pytest | — |
| EX-18 | Couverture des objectifs essentiels déterminable sur un référentiel **figé** | ADR-0012 déc. 9 ; DECISIONS § 1.5 | Q-V1, Q-V1b | 0013 | `quiz_versions.essential_objective_ids` ⊆ objectifs couverts à l'approbation ; objectifs cités immuables | S-36 | S-36, T-77 | perte de couverture ⇒ annulation non imputable ; objectif cité non modifiable | Planifiée | pytest | — |
| EX-19 | Quiz obligatoire ⇒ mode `assessment`, mode immuable dès l'approbation | ADR-0013 déc. 5 | Q-M1 | 0013 | déclencheur sur `module_version_quizzes` | T-75 (positif) | T-75 | quiz `required` en `training` refusé | Planifiée | pytest | — |
| EX-20 | Quiz obligatoire rendu invalide : invariants SQL du blocage pédagogique (§ 4 ci-dessous) | ADR-0013 § « Retrait rendant… » | Q-V2 | 0013 | fonctions de retrait et d'accès ; `nl_learning_access` | S-39 | S-39, T-66 | aucune réussite ni complétion automatique ; prérequis verrouillés ; aucune réouverture ni transfert | Planifiée | pytest | EX-16, EX-18 |
| EX-21 | Corrigés illisibles par `nl_api` : révocation de table puis privilèges de colonne | ADR-0014 prot. 1–2 | — | 0013 | `REVOKE SELECT ON TABLE answers, questions` ; `GRANT SELECT (colonnes)` | S-02 | S-01, S-02, T-07, T-53 | `has_table_privilege` faux ; colonnes non sensibles vraies | Planifiée | pytest | — |
| EX-22 | Aucun accès indirect (sous-requêtes, `RETURNING`, `COPY`, `row_to_json`, vues, `pg_temp`, homonymes) | ADR-0014 prot. 3, 7, 8 | — | 0013 | privilèges ; `search_path` fixé ; TEMP refusé | — | S-03, S-04, S-05, T-55 | toutes les voies refusées | Planifiée | pytest | — |
| EX-23 | `form_snapshot` sans corrigé, à tout niveau d'imbrication | ADR-0012 déc. 8 ; ADR-0014 prot. 4 | — | 0013 | contrainte jsonb | S-21 (positif) | S-21 | clé de corrigé refusée | Planifiée | pytest | — |
| EX-24 | Accès éditorial au corrigé une version à la fois, dans la portée, journalisé ; aucune lecture en masse | ADR-0014 déc. 2bis, prot. 10–11 | — | 0013 | `nl_editorial_question_key` ; `audit_logs` `question.key_viewed` | S-06 | S-06, T-56 | autorisé dans la portée et journalisé ; refusé sinon | Planifiée | pytest | R2/A13 restent ouverts |
| EX-25 | Aucun oracle de notation : aucune fonction ne note des réponses fournies en paramètre | ADR-0013 déc. 6 ; ADR-0014 prot. 9 | — | 0013 | signatures des fonctions | — | S-19, T-52 | aucune fonction exposée n'accepte de réponses à noter | Planifiée | pytest + inventaire | — |
| EX-26 | Fonctions SECURITY DEFINER protégées : `search_path` fixé, EXECUTE révoqué à PUBLIC et accordé fonction par fonction | ADR-0014 prot. 5–7 | — | 0013 | `proconfig`, ACL des fonctions | S-42 | S-05, S-43 | inventaire D14 conforme | Planifiée | `test_postgres_roles.py` étendu | — |
| EX-27 | Rôle `nl_assessment_owner` : NOLOGIN, NOSUPERUSER, NOCREATEDB, NOCREATEROLE, NOREPLICATION, NOBYPASSRLS, NOINHERIT, sans mot de passe, sans appartenance | ADR-0014 déc. 2 ; READINESS § 4.5 | Q-S3 | 0013 | `CREATE ROLE` idempotent | S-40 | S-40 | attributs exacts ; `pg_auth_members` vide pour ce rôle | Planifiée | pytest | O-10 |
| EX-28 | Privilèges effectifs de `nl_assessment_owner` = matrice exacte, sans droit implicite, sans option de délégation | READINESS § 4.5 | Q-S3 | 0013 | `GRANT` ciblés | S-41, S-44 | S-41 | énumération du catalogue identique à la matrice | Planifiée | pytest | O-10 |
| EX-29 | Propriété : `nl_assessment_owner` possède les **seules** fonctions sensibles ; les tables restent à `nl_owner` | ADR-0014 déc. 2 | Q-S3, D14 | 0013 | `ALTER FUNCTION … OWNER TO` | S-42 | S-42 | aucune table, vue, séquence ou schéma possédé par le rôle | Planifiée | pytest | — |
| EX-30 | Aucune élévation depuis `nl_api` (`SET ROLE`, `SET SESSION AUTHORIZATION`, `ALTER`, `GRANT`, `CREATE FUNCTION`) | ADR-0014 ; READINESS § 4.2.4 | Q-S3 | 0013 | attributs et appartenances | — | S-20, S-43 | toutes refusées | Planifiée | pytest | — |
| EX-31 | Score, réussite, `points_awarded`, `is_correct` de réponse écrits uniquement par la fonction de notation | DATA-MODEL § 6.6 | — | 0013 | privilèges + garde | — | S-09, T-09 | écriture directe refusée | Planifiée | pytest | — |
| EX-32 | Notation exacte : `score_units × 10 000 ≥ s × max_units`, PPCM 840, `bigint`, QCM par égalité d'ensembles, association 1 à 8 éléments, aucune pénalité, troncature d'affichage après décision | ADR-0013 § Unités | Q-P2, Q-P3 | 0013 (fonction de notation) | fonction interne (non exécutable par `nl_api`) | S-23, T-67, T-69, T-70 | T-65, T-68, T-71, T-72 | 0 écart sur 10⁵ cas ; égalité = réussite ; −1 unité = échec ; `max_units = 0` ⇒ annulation | Planifiée | pytest de propriétés | — |
| EX-33 | Verrouillage concurrent : `SELECT … FOR UPDATE`, `clock_timestamp()` après verrou ; double soumission, échéance, retrait concurrent, balayage `SKIP LOCKED` | ADR-0013 § Courses | Q-A2 | 0013 | fonctions de tentative | S-08 | S-08, S-45, T-73, T-74 | un seul résultat ; journal cohérent | Planifiée | pytest (2 connexions) | — |
| EX-34 | Quota : 3 par défaut, figé, compté dès la création ; motifs non imputables réservés | ADR-0013 déc. 4 | — | 0013 | `quota_imputable`, `attempt_no` | T-45, T-46 | T-47, T-48, T-49 | l'apprenant ne déclenche aucun motif non imputable | Planifiée | pytest | — |
| EX-35 | Suppressions : aucune cascade destructive sur l'historique (RESTRICT) | DATA-MODEL § 6.9 ; READINESS § 5 étape 1 | — | 0013 | clés étrangères recréées en RESTRICT | S-13 | S-13, S-48, T-35, T-62 | suppression d'un parent ayant un historique refusée | Planifiée | pytest | — |
| EX-36 | Downgrade sécurisé : refus si données ; sinon retour exact à l'état 0012 (privilèges 0009, PK, contraintes) ; rôle supprimé seulement s'il ne possède rien | READINESS § 5 | — | `0013_…_down.sql` | — | S-46 | S-24 | comparaison de catalogue identique à 0012 | Planifiée | job CI « Alembic réel » | — |
| EX-37 | Non-régression D14 et générale : inventaires de rôles et de SECURITY DEFINER, `verify_head`, suite complète, `validate-phase2.2.4.ps1` (dont `sauvegarde_worker_arrete_non_redemarre`) | ADR-0014 ; plan 2.3 § 5 | D14 | tests, scripts | — | S-47 | S-25, T-54 | 0 échec ; 8/8 CI ; passage Windows complet | Planifiée | CI + journal Windows | O-5 |
| EX-38 | `verified_in_practice` impossible depuis une évaluation | ADR-0015 principe confirmé | — | 0013 (garde existante conservée) | `trg_competency_verifier` | — | T-25 | refus | Planifiée | pytest | — |
| EX-39 | Médias des questions : `media_asset_id` (chaîne antivirus), jamais `learning_resources` | DATA-MODEL § 3 | — | 0013 | clé étrangère vers `media_assets` | S-32 | S-32 | média non `clean` refusé au rattachement | Planifiée | pytest | — |

Exigences recensées : **39** (EX-01 à EX-39). Cas SQL prévus : **49** (S-01 à S-49), complétés par les cas
`T-xx` pertinents. Aucune exigence approuvée de 2.3.1 n'est sans test prévu.

## 4. Q-V2 — répartition entre invariants SQL (2.3.1) et comportements ultérieurs

| Règle (ADR-0013, 15 points) | 2.3.1 — invariant SQL | Plus tard |
|---|---|---|
| 1. Nouvelle tentative interdite | **oui** : la fonction de création refuse une version de quiz bloquée | 2.3.2 : erreur API |
| 2. Neutralisation tant que l'évaluation reste valide | **oui** (fonction de retrait) | — |
| 3. Tentatives en cours annulées, `quota_imputable = false` | **oui** | — |
| 4. Réponses et historique conservés | **oui** (RESTRICT, ajout seul) | — |
| 5. Résultats notés jamais modifiés | **oui** (tentative close immuable) | — |
| 6. Non-fiabilité signalée | **oui** : événement `flagged_unreliable` | 2.3.4 : affichage |
| 7. Aucune réussite automatique | **oui** | — |
| 8. Aucune validation automatique du module | **oui** (règle de complétion figée) | 2.3.5 : complétion avec quiz |
| 9. Prérequis non contournés | **oui** (`nl_learning_access` inchangé) | — |
| 10. Activités indépendantes accessibles | **oui** (aucun verrou supplémentaire) | 2.3.4 : interface |
| 11. Apprenant informé | — | 2.3.2 (statut API), 2.3.4 (message FR/EN) |
| 12. Équipe éditoriale alertée | **oui** : événement d'audit | 2.3.3 : file éditoriale |
| 13. Nouvelle version et nouvelle édition | — (circuit existant) | 2.3.3 et **2.2.6-b** |
| 14. Aucun transfert silencieux | **oui** : aucune fonction ne modifie l'édition d'une inscription | modalités de transfert **à approuver séparément** |
| 15. Aucune réouverture d'inscription terminée | **oui** | — |

## 5. Exigences encore non couvertes ou à confirmer

Aucune exigence approuvée de 2.3.1 n'est sans test prévu. Restent à **confirmer** avant l'implémentation
(READINESS § 5.1) : l'écriture des liens `question_objectives` des brouillons par `nl_api` (proposition), la
conversion en RESTRICT des clés Phase 1 en `SET NULL`/`CASCADE` vers des versions figées (S-48), et le besoin
éventuel de droits pour les déclencheurs exécutés sous `nl_assessment_owner` (S-44).
