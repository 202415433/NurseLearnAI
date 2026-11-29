# Phase 2.3 — Décisions d'architecture restantes

> **Statut : présentation pour arbitrage, 2026-11-29.** Aucune des décisions ci-dessous n'est considérée comme
> approuvée, sauf mention « tranchée » avec la date et la source de l'arbitrage. Ce document **remplace** la
> section 3 de [PHASE2.3-PLAN](PHASE2.3-PLAN.md) (qui y renvoie désormais). Base : `main` `b13d1b2`.
>
> Les « intitulés exacts » sont cités **mot pour mot** depuis leur première présentation (commit `be99f2f`, ou
> `3a2fadb` pour les décisions marquées †, tous deux fusionnés par la PR #23), sans reformulation.

## 1. Décisions bloquantes pour 2.3.1

### 1.1 Q-D3

1. **Intitulé exact** : « Réutiliser `questions`/`answers` comme versions (vs tables parallèles) » — proposition
   d'origine : « Réutiliser ».
2. **Origine** : PHASE2.3-PLAN § 2 (tableau des décisions, `be99f2f`) ; PHASE2.3-DATA-MODEL § 2, phrase d'origine :
   « Alternative écartée (à confirmer, décision **Q-D3**) : tables parallèles `question_versions` /
   `quiz_version_options`, qui laisseraient `questions` et `answers` redondantes. »
3. **Problème** : les tables Phase 1 `questions` et `answers` sont des lignes modifiables ; une édition figée exige
   des versions immuables de questions et d'options.
4. **Options** : (a) chaque ligne `questions` devient une version immuable (`lineage_id`, `version_no`), `answers`
   devient l'ensemble des options figées de cette version ; (b) créer `question_versions` et une table d'options
   versionnées, en laissant `questions`/`answers` comme identités ou inutilisées.
5. **Recommandation** : (a).
6. **Justification technique** : tables vides (audit § 2 de [PHASE2.3.1-READINESS](PHASE2.3.1-READINESS.md)) ;
   aucune redondance ; contraintes et déclencheurs existants (relecteur ≠ auteur, établissement des questions de
   quiz, textes i18n avec langue de base) réutilisés ; même logique que `lesson_versions`.
7. **Conséquences pédagogiques** : aucune différence visible ; une correction de question (y compris de traduction)
   crée toujours une nouvelle version.
8. **Conséquences de sécurité** : les colonnes de corrigé restent dans `answers`, une seule table à protéger ;
   l'option (b) multiplierait les tables à retirer de la lecture de `nl_api`.
9. **Impact sur 0013** : ajout de colonnes à `questions` ; PK de `quiz_questions` remplacée ; `answers.question_id`
   en RESTRICT ; déclencheur d'immutabilité ; garde « tables vides » en tête de migration.
10. **Phases suivantes** : les formats de la Phase 4 (remise en ordre, anatomie, cas) s'ajoutent dans les mêmes
    tables ; la colonne Phase 1 `media_resource_id` est remplacée par `media_asset_id` (médias sécurisés).
11. **Critères d'acceptation** : une version `approved` ou `published` refuse toute modification de question et
    d'options (T-19 et tests SQL de READINESS § 6) ; aucune table `question_versions`.
12. **Risques résiduels** : la colonne `questions.version_no` et l'identité `lineage_id` doivent rester
    cohérentes (contrainte d'unicité, verrou de lignée) ; confusion possible avec l'ancien sens « banque modifiable »
    dans la documentation Phase 1 (à annoter).

**Statut : en attente.**

### 1.2 Q-E1

1. **Intitulé exact** : « Statuts de question à 5 états remplaçant `in_review`/`retired` » — proposition d'origine :
   « Oui, migration additive (tables vides) ».
2. **Origine** : PHASE2.3-PLAN § 2 (`be99f2f`) ; PHASE2.3-ARCHITECTURE § 1 (`be99f2f`), ligne « Workflow
   éditorial » : « Alignement proposé sur 5 états par migration additive (tables vides) (décision **Q-E1**) ».
3. **Problème** : `questions.status` admet `draft`, `in_review`, `approved`, `retired` ; le workflow approuvé pour
   les leçons (ADR-0009) et demandé pour les évaluations est `draft → medical_review → approved → published →
   archived`.
4. **Options** : (a) remplacer la contrainte par les 5 états, dans une nouvelle migration ; (b) garder les 4 états
   Phase 1 et ajouter une notion de publication ailleurs (colonne ou table).
5. **Recommandation** : (a).
6. **Justification technique** : un seul vocabulaire pour leçons, modules, éditions, questions et quiz ; réutilise
   les règles de transition de l'API éditoriale (`RULES` de `routes_review.py`) et `editorial_decisions` ; table
   vide, donc aucune donnée à convertir.
7. **Conséquences pédagogiques** : une question n'est utilisable dans un quiz publié qu'une fois approuvée ;
   l'archivage remplace « retirée » pour le cycle normal, le **retrait de sécurité** restant distinct (table
   `question_safety_retractions`).
8. **Conséquences de sécurité** : la relecture indépendante (auteur ≠ relecteur) s'applique de la même façon ;
   aucun contournement par un état propre aux questions.
9. **Impact sur 0013** : `DROP CONSTRAINT questions_status_check` puis nouvelle contrainte ; mise à jour de
   l'index partiel `ix_questions_bank` (`WHERE status = 'approved'`) ; garde « table vide ». 0001 n'est pas modifiée.
10. **Phases suivantes** : 2.3.3 réutilise les écrans de relecture de 2.2.6-a1 ; les `kind` de la relecture
    générique gagnent `question-versions` et `quiz-versions`.
11. **Critères d'acceptation** : les transitions hors workflow sont refusées en SQL ; `in_review` et `retired` ne
    sont plus acceptés ; T-32.
12. **Risques résiduels** : décalage temporaire avec la documentation Phase 1 qui cite `in_review`/`retired`.

**Statut : en attente.**

### 1.3 Q-A2

1. **Intitulé exact** : « Tentative expirée : noter les réponses enregistrées ? » — proposition d'origine :
   « Oui (expired → graded) ».
2. **Origine** : PHASE2.3-PLAN § 2 (`be99f2f`) ; PHASE2.3-ARCHITECTURE § 6 (`be99f2f`) : diagramme d'états
   « expired --> graded : notation des réponses enregistrées (si Q-A2 = oui) » et ligne « expiration … notation
   selon **Q-A2** ».
3. **Problème** : quand une durée maximale est activée (désactivée par défaut), que vaut une tentative dont
   l'échéance passe avant la soumission ?
4. **Options** : (a) noter les réponses enregistrées avant l'échéance (`expired → graded`) ; (b) expirée sans note
   (aucune réussite possible) ; (c) annuler la tentative (`voided`).
5. **Recommandation** : (a).
6. **Justification technique** : les réponses sont horodatées côté serveur (`answered_at`) ; seules celles
   antérieures à `expires_at` comptent ; le calcul est le même que pour une soumission ; pas de dépendance à
   l'horloge du navigateur.
7. **Conséquences pédagogiques** : le travail fait n'est pas perdu ; la tentative est **imputée** (arbitrage du
   2026-11-29) ; (b) serait plus sévère, (c) permettrait de récupérer une tentative en laissant expirer.
8. **Conséquences de sécurité** : (c) créerait un contournement du quota ; (a) et (b) n'en créent pas.
9. **Impact sur 0013** : transition `expired → graded` autorisée par la garde, exécutée par la fonction système
   d'expiration ; aucune écriture de réponse acceptée après `expires_at`.
10. **Phases suivantes** : base des examens chronométrés de la Phase 4 (F3.4, soumission automatique).
11. **Critères d'acceptation** : T-13, T-46 ; une réponse enregistrée après l'échéance est refusée ; la note ne
    tient compte que des réponses antérieures.
12. **Risques résiduels** : une indisponibilité du serveur juste avant l'échéance peut priver d'enregistrement ;
    couverte par l'annulation non imputable pour incident technique confirmé.

**Statut : en attente.**

### 1.4 Q-V1

1. **Intitulé exact** : « Retrait d'une question pendant une tentative » — proposition d'origine :
   « Neutralisation (alternative : annulation de la tentative) ».
2. **Origine** : PHASE2.3-PLAN § 2 (`be99f2f`) ; PHASE2.3-ARCHITECTURE § 5, point 5 (`be99f2f`) : « tentatives
   `in_progress` : question **neutralisée** (masquée, réponses ignorées, retirée du maximum) — *proposition* ;
   alternative : annulation (`voided`) de la tentative (décision **Q-V1**) ».
3. **Problème** : une question est retirée pour raison de sécurité alors que des tentatives qui la contiennent sont
   en cours.
4. **Options** : (a) neutraliser la question ; annuler (non imputable) la tentative si les questions valides
   restantes sont moins de `min_valid_questions` ; (b) annuler systématiquement toute tentative en cours qui la
   contient (non imputable) ; (c) laisser la question jusqu'à la soumission.
5. **Recommandation** : (a), règle détaillée en PHASE2.3-ARCHITECTURE § 8.
6. **Justification technique** : déterministe (dénominateur = points des questions non neutralisées, même
   pourcentage de seuil), entièrement calculé en SQL, tracé par événements.
7. **Conséquences pédagogiques** : l'apprenant garde son travail si l'évaluation reste significative ; (b) lui fait
   recommencer sans perte de quota ; (c) l'expose à un contenu jugé dangereux, **à exclure**.
8. **Conséquences de sécurité** : (c) est incompatible avec un retrait de sécurité ; (a) et (b) masquent
   immédiatement la question.
9. **Impact sur 0013** : table `question_safety_retractions` ; colonne de politique `min_valid_questions` ;
   fonction de neutralisation ; événements `question_neutralized`, `voided`.
10. **Phases suivantes** : signal « non fiable » des tentatives notées et exclusion des preuves de compétence
    (2.3.5).
11. **Critères d'acceptation** : T-18, T-41, T-57, T-58 ; une tentative sans question valide n'est jamais réussie.
12. **Risques résiduels** : choix de `min_valid_questions` (5 par défaut) arbitraire, à revoir avec l'usage.

**Statut : en attente.**

## 2. Autres décisions

| Id | Intitulé exact (`be99f2f` ; † = première présentation dans `3a2fadb`, PHASE2.3-PLAN § 3) | Recommandation | Statut |
|---|---|---|---|
| Q-S1 | « Nouvelle permission `assessment:view_results` » | rôle applicatif dédié `results_viewer`, attribué individuellement (ARCHITECTURE § 9.1) | **principe tranché** le 2026-11-29 ; modalités en attente |
| Q-S2 | « Soumission si Redis indisponible » | soumission possible, limitation dégradée et journalisée | en attente |
| Q-R1 | « Rétention des tentatives et réponses » | voir § 3 ; la proposition « durée de l'inscription + 3 ans » est **retirée** | en attente (validation juridique) |
| Q-M1 † | « Imposer le mode `assessment` à tout quiz `required` » | oui | en attente |
| Q-S3 † | « Propriétaire dédié aux droits minimaux pour les fonctions de notation (option 2) » | plus tard ; 2.3.1 avec l'option A (fonctions contrôlées) | en attente |
| Q-S4 † | « Réponses détaillées visibles par `results_viewer` » | non en 2.3 (minimisation) | en attente |
| Q-C1 † | « Table `competency_evidence` en ajout seul » | oui, dans une migration de 2.3.5 (pas dans 0013) | en attente |
| Q-C2 † | « Conditions minimales de `theory_proficient` (ARCHITECTURE § 11) » | oui ; exige un lien figé question → objectif (READINESS § 3) | en attente |
| Q-S5 ‡ | Nouveau (audit du 2026-11-29) : prouver l'identité de l'acteur auprès de la base au lieu de la déclarer (`nl.actor_id`) | étude avant production ; condition de clôture de R2/A13 | en attente |

‡ Nouvelle décision issue de l'audit de cette mission (PHASE2.3.1-READINESS § 4.4).

### 2.1 Ce que chaque décision bloque

| Décision | 2.3.1 | 2.3.2 | 2.3.3 | 2.3.4 | 2.3.5 | 2.3.6 | Production seulement |
|---|---|---|---|---|---|---|---|
| Q-D3 | **oui** | oui | oui | | | | |
| Q-E1 | **oui** | | oui | | | | |
| Q-A2 | **oui** (garde de transition) | oui | | | | | |
| Q-V1 | **oui** (table et fonction) | oui | oui (écran de retrait) | | | | |
| Q-M1 | **oui** (contrainte de rattachement) | | oui | | | | |
| Q-S3 | non (option A d'abord) | | | | | | **oui** (à revoir avant production) |
| Q-S2 | | **oui** | | | | oui | |
| Q-S1 (modalités) | | | | | **oui** | | |
| Q-S4 | | | | | **oui** | | |
| Q-C1 | | | | | **oui** | | |
| Q-C2 | | | | | **oui** | | |
| Q-R1 | non (RESTRICT seulement) | | | | | | **oui** (politique et validation juridique) |
| Q-S5 | | | | | | | **oui** (clôture de R2/A13) |
| ADR-0012, 0013, 0014 | **oui** | oui | oui | oui | oui | oui | |
| ADR-0015 | | | | | **oui** | | |

## 3. Q-R1 — Intégrité technique ≠ obligations légales de conservation

| | Garanties techniques d'intégrité (2.3.1) | Obligations légales de conservation (avant production) |
|---|---|---|
| Objet | empêcher la perte ou l'altération accidentelle de l'historique | durée pendant laquelle les données nominatives doivent ou peuvent être conservées |
| Mesures | `ON DELETE RESTRICT` sur tentatives, réponses, compétences ; immutabilité des tentatives closes ; journaux en ajout seul ; aucune cascade depuis `users`, `quizzes`, `modules`, `organizations` | durées **par juridiction** (et établissement si la loi le prévoit), pseudonymisation puis anonymisation lorsque juridiquement appropriée, gel juridique |
| Décideur | technique (proposé dans 0013) | juriste / responsable du traitement, AIPD (R1) |
| Durée | aucune (ne crée aucune durée) | **aucune durée universelle** ; aucune conservation indéfinie présentée comme une exigence |
| Bloque | 2.3.1 (seulement la partie RESTRICT, déjà recommandée) | la production uniquement |

## 4. Approuvé le 2026-11-29 (rappel, non rediscuté)

QCU, QCM, Vrai/Faux, Association ; réponse courte reportée ; seuil 80 % par défaut ; QCM tout ou rien ; association
proportionnelle ; calcul exact ; affichage tronqué à deux décimales ; trois tentatives par défaut ; tentative
comptée dès son commencement ; état `voided` (Q-A1) ; modes entraînement et évaluation ; principe de
`assessment:view_results` ; aucune attribution de `verified_in_practice` par un quiz.
