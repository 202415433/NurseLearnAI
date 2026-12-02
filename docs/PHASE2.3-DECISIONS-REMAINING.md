# Phase 2.3 — Décisions d'architecture restantes

> **Statut : arbitrages du porteur du 2026-11-29 (2e arbitrage) intégrés.** Chaque décision porte son statut exact ;
> une décision « en attente » n'est pas approuvée. Ce document **remplace** la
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

**Statut : APPROUVÉE (2026-11-29).** Précisions du porteur : chaque version porte filiation, numéro, juridiction,
traductions, options propres, empreinte, protection après publication ; vérification préalable des douze tables
sur la base Windows réelle ; **si une seule ligne existe, la migration s'arrête** et une stratégie de conservation
est présentée ; aucune suppression automatique.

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

**Statut : APPROUVÉE (2026-11-29).** Aucune migration historique modifiée ; aucune auto-approbation ; aucun archivage
d'une version référencée par une édition publiée.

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

**Statut : APPROUVÉE (2026-11-29).** À l'expiration : réponses verrouillées ; réponses enregistrées avant l'échéance
notées ; absentes = 0 ; réponses tardives refusées ; quota consommé ; journal `expired` puis `graded` ; idempotence ;
horloge serveur faisant autorité ; courses traitées (PHASE2.3-ARCHITECTURE § 6.2) ; panne technique confirmée
traitée séparément (annulation non imputable).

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

**Statut : APPROUVÉE SOUS CONDITIONS (2026-11-29).** Conditions : points exclus du numérateur et du dénominateur ;
minimum de questions valides ; **couverture des objectifs essentiels** ; annulation sans consommation définitive
du quota si les conditions ne sont plus remplies ; jamais de réussite avec un dénominateur nul ;
`min_valid_questions` = 5 par défaut, configurable, figé, compatible avec les quiz courts ; historique immuable ;
signal de non-fiabilité bloquant les usages futurs. Mise en œuvre et deux sous-décisions nouvelles (**Q-V1b**,
**Q-V2**) : § 1.5.

### 1.5 Mise en œuvre de Q-V1 et sous-décisions

| Règle | Détail |
|---|---|
| `min_valid_questions` | défaut `min(5, nombre de questions de la version)` à la création ; 1 ≤ valeur ≤ nombre de questions, vérifié à l'approbation ; figé. Un quiz de 3 questions a donc un minimum de 3 par défaut (l'auteur peut l'abaisser explicitement) |
| Objectifs essentiels | chaque version de quiz déclare ses objectifs essentiels (éventuellement aucun) ; après neutralisation, chaque objectif essentiel doit rester couvert par au moins une question valide |
| Échec d'une condition | tentative `voided`, motif `safety_retraction`, `quota_imputable = false`, événement ; version de quiz bloquée pour les nouvelles tentatives |
| Dénominateur nul | annulation (`no_valid_question`), jamais de réussite |

**Q-V1b — Lien figé question → objectif (approuvée le 2026-11-29).** La couverture des objectifs exige un lien entre
versions de question et objectifs, prévu jusqu'ici pour 2.3.5 (Q-C2). Options : (a) table `question_objectives`
(version de question, objectif) dans 0013 et colonne `quiz_versions.essential_objective_ids` validée par
déclencheur — **84 tables** au lieu de 83 ; (b) colonnes tableau `objective_ids uuid[]` sur `questions` — sans clé
étrangère, intégrité par déclencheur, 83 tables ; (c) reporter la couverture des objectifs à 2.3.5 et n'appliquer
en 2.3.1 que le minimum de questions. **Recommandation : (a)**, car la même table sert à Q-C2 (évite une migration
ultérieure) et garde des clés étrangères ; les objectifs cités par une question publiée deviennent immuables
(garde sur `learning_objectives`, table existante). **Statut : APPROUVÉE (2026-11-29, 3e arbitrage)** : `question_objectives` ajoutée au modèle de 0013 (cinq
nouvelles tables, **84 tables**) ; contraintes : versions pédagogiques, juridiction, établissement, objectifs
applicables à l'édition, intégrité référentielle, immutabilité des versions figées, absence de doublons, aucune
suppression destructive ; aucune modification rétroactive d'une question figée. Table **non créée** à ce jour.

**Q-V2 — Progression quand un quiz obligatoire devient inutilisable (approuvée le 2026-11-29 : blocage pédagogique sécurisé).** Si la version d'un
quiz `required` est bloquée par un retrait, les inscriptions actives de cette édition ne peuvent plus le réussir.
Options : (a) l'exigence reste bloquante : le module ne peut pas être terminé tant qu'une nouvelle édition n'est
pas publiée et que l'établissement n'a pas réinscrit les apprenants (aucune migration automatique) ; (b) l'exigence
de **ce** quiz est neutralisée pour cette édition (événement d'audit, mention « exigence neutralisée pour raison
de sécurité » sur la complétion) ; les autres exigences restent. Recommandation de l'assistant : (b).
**Statut : APPROUVÉE (2026-11-29, 3e arbitrage) dans une forme différente : « blocage pédagogique sécurisé avec
résolution éditoriale »** — proche de (a) : aucune réussite ni validation de module automatique, prérequis non
contournés, activités indépendantes accessibles, apprenant informé, équipe éditoriale alertée, nouvelle version et
nouvelle édition préparées, aucun transfert silencieux. Règle complète en 15 points : ADR-0013 § « Retrait rendant
un quiz obligatoire invalide ». Les modalités de **transfert** vers une édition corrigée restent à approuver. Dans tous les cas : **aucune inscription terminée n'est rouverte**, une réussite passée reste
acquise, une tentative signalée « non fiable » ne compte plus pour les compétences.

### 1.6 Q-M1

**Intitulé exact** (`3a2fadb`) : « Imposer le mode `assessment` à tout quiz `required` ».
**Statut : APPROUVÉE (2026-11-29).** Le mode `training` est réservé aux quiz facultatifs ; règle imposée **en base**
(déclencheur sur `module_version_quizzes` : `required = true` ⇒ version de quiz en `assessment` ; le mode d'une
version approuvée est immuable).

## 2. Autres décisions

| Id | Intitulé exact (`be99f2f` ; † = première présentation dans `3a2fadb`, PHASE2.3-PLAN § 3) | Recommandation | Statut |
|---|---|---|---|
| Q-S1 | « Nouvelle permission `assessment:view_results` » | rôle applicatif dédié `results_viewer`, attribué individuellement (ARCHITECTURE § 9.1) | **principe confirmé** (2026-11-29, 2e arbitrage) : distincte de `cohort:manage`, aucun accès nominatif automatique ; attribution, révocation, périmètre, audit **à approuver avant 2.3.5** |
| Q-S2 | « Soumission si Redis indisponible » | ~~limitation dégradée~~ : **non validée** ; défaut **fail-closed** ; stratégie de secours à démontrer (§ 2.2) | en attente — fail-closed par défaut |
| Q-R1 | « Rétention des tentatives et réponses » | voir § 3 ; la proposition « durée de l'inscription + 3 ans » est **retirée** | **garanties techniques approuvées** (2026-11-29) ; durées légales par juridiction en attente (validation juridique) |
| Q-M1 † | « Imposer le mode `assessment` à tout quiz `required` » | oui | **APPROUVÉE** (2026-11-29), imposée en base |
| Q-S3 † | « Propriétaire dédié aux droits minimaux pour les fonctions de notation (option 2) » | adopter `nl_assessment_owner` (PHASE2.3.1-READINESS § 4.5) | **APPROUVÉE** (2026-11-29, 3e arbitrage) ; rôle créé par 0013 seulement, **pas maintenant** |
| Q-S4 † | « Réponses détaillées visibles par `results_viewer` » | non en 2.3 (minimisation) | **REFUSÉE pour 2.3** (2026-11-29) : aucune réponse détaillée individuelle |
| Q-C1 † | « Table `competency_evidence` en ajout seul » | oui, dans une migration de 2.3.5 (pas dans 0013) | orientation retenue (2026-11-29) ; modalités définitives avant 2.3.5 |
| Q-C2 † | « Conditions minimales de `theory_proficient` (ARCHITECTURE § 11) » | oui ; lien figé question → objectif (Q-V1b) | orientation retenue (≥ 3 questions distinctes, mode `assessment`, couverture, preuves non invalidées) ; modalités définitives avant 2.3.5 |
| Q-S5 ‡ | Nouveau (audit du 2026-11-29) : prouver l'identité de l'acteur auprès de la base au lieu de la déclarer (`nl.actor_id`) | futur lot de sécurité ; condition de clôture de R2/A13 | **conservée comme futur lot** (2026-11-29) ; R2 et A13 ouverts ; aucune mise en production avant traitement |
| Q-W1 | Points d'accès de 2.2.6-a | M1, M3, M5 ; M4 seulement si nécessaire ; M2, M6, M7, M8 reportés | **APPROUVÉE** (2026-11-29) |
| Q-W2 | Champs supplémentaires des sources | aucun ; champs existants, limitations documentées | **APPROUVÉE** (2026-11-29) : aucune migration dans 2.2.6-a |

‡ Nouvelle décision issue de l'audit de cette mission (PHASE2.3.1-READINESS § 4.4).

### 2.1 Ce que chaque décision bloque

| Décision | 2.3.1 | 2.3.2 | 2.3.3 | 2.3.4 | 2.3.5 | 2.3.6 | Production seulement |
|---|---|---|---|---|---|---|---|
| Q-D3 (approuvée) | **oui** | oui | oui | | | | |
| Q-E1 | **oui** | | oui | | | | |
| Q-A2 | **oui** (garde de transition) | oui | | | | | |
| Q-V1 (approuvée sous conditions) | **oui** (table et fonction) | oui | oui (écran de retrait) | | | | |
| Q-V1b (approuvée) | **oui** (périmètre de 0013) | | | | oui (Q-C2) | | |
| Q-V2 (approuvée) | **oui** (règle de complétion figée) | | | | oui | | |
| Transfert vers édition corrigée | | | | | oui | | à approuver séparément |
| Q-M1 | **oui** (contrainte de rattachement) | | oui | | | | |
| Q-S3 (approuvée) | **oui** (rôle créé par 0013) | | | | | | |
| Q-S2 | | **oui** (fail-closed tant que non tranchée) | | | | oui | |
| Q-S1 (modalités) | | | | | **oui** | | |
| Q-S4 | | | | | **oui** | | |
| Q-C1 | | | | | **oui** | | |
| Q-C2 | | | | | **oui** | | |
| Q-R1 | non (RESTRICT seulement) | | | | | | **oui** (politique et validation juridique) |
| Q-S5 | | | | | | | **oui** (clôture de R2/A13) |
| ADR-0012, 0013, 0014 | **oui** | oui | oui | oui | oui | oui | |
| ADR-0015 | | | | | **oui** | | |

### 2.2 Q-S2 — Panne Redis : fail-closed par défaut, secours à démontrer

Comportement par défaut (inchangé, aucune modification globale de la politique Redis) : les opérations protégées par
la limitation de débit (création de tentative, soumission, enregistrement de réponse) répondent **503** si Redis est
indisponible. Les réponses déjà enregistrées restent dans PostgreSQL et ne sont jamais perdues.

Stratégie de secours proposée, **non activée** tant qu'elle n'est pas démontrée par des tests :

| Exigence | Démonstration attendue |
|---|---|
| Limitation de débit effective | bornes **en base**, indépendantes de Redis : quota de tentatives, une seule tentative en cours, plafond d'enregistrements par tentative (compteur sous verrou de ligne) |
| Idempotence | `client_request_id` / `submit_request_id` uniques en base |
| Intégrité des réponses | écriture transactionnelle sous verrou de la tentative |
| Absence de contournement | tests de rafale pendant une panne simulée de Redis |
| Équité des tentatives interrompues | panne confirmée chevauchant l'échéance ⇒ annulation non imputable (`technical_incident`) sur décision tracée |
| Protection des réponses enregistrées | aucune opération de reprise ne réécrit une réponse |

Statut : **en attente** ; fail-closed jusqu'à approbation explicite.

## 3. Q-R1 — Intégrité technique ≠ obligations légales de conservation

| | Garanties techniques d'intégrité (2.3.1) | Obligations légales de conservation (avant production) |
|---|---|---|
| Objet | empêcher la perte ou l'altération accidentelle de l'historique | durée pendant laquelle les données nominatives doivent ou peuvent être conservées |
| Mesures | `ON DELETE RESTRICT` sur tentatives, réponses, compétences ; immutabilité des tentatives closes ; journaux en ajout seul ; aucune cascade depuis `users`, `quizzes`, `modules`, `organizations` | durées **par juridiction** (et établissement si la loi le prévoit), pseudonymisation puis anonymisation lorsque juridiquement appropriée, gel juridique |
| Décideur | technique — **approuvé le 2026-11-29** (cascades remplacées, historique protégé, conservation des résultats, traçabilité) | juriste / responsable du traitement, AIPD (R1) |
| Durée | aucune (ne crée aucune durée) | **aucune durée universelle** ; aucune conservation indéfinie présentée comme une exigence |
| Bloque | 2.3.1 (seulement la partie RESTRICT, déjà recommandée) | la production uniquement |

## 4. Approuvé le 2026-11-29 (rappel, non rediscuté)

**Second arbitrage** : Q-D3, Q-E1, Q-A2, Q-M1, Q-W1, Q-W2 approuvées ; Q-V1 approuvée sous conditions ; Q-S4
refusée pour 2.3 ; garanties techniques de Q-R1 approuvées ; ADR-0012, 0013, 0014 approuvés **sous réserve**
d'intégration (voir chaque ADR) ; ADR-0015 reste proposé.

**Premier arbitrage** : 
QCU, QCM, Vrai/Faux, Association ; réponse courte reportée ; seuil 80 % par défaut ; QCM tout ou rien ; association
proportionnelle ; calcul exact ; affichage tronqué à deux décimales ; trois tentatives par défaut ; tentative
comptée dès son commencement ; état `voided` (Q-A1) ; modes entraînement et évaluation ; principe de
`assessment:view_results` ; aucune attribution de `verified_in_practice` par un quiz.

## 5. Vérification de conformité des ADR (3e arbitrage du 2026-11-29, revérifiée le 2026-12-02)

| ADR | Décision approuvée | Section de l'ADR | Preuve documentaire | Réserve restante |
|---|---|---|---|---|
| 0012 | Q-D3 : réutilisation, filiation, numéro, juridiction, traductions, options propres, empreinte, protection | Décision 2, Alternatives | colonnes et contraintes de READINESS § 5 étape 2 ; EX-01, EX-03 | aucune |
| 0012 | Q-E1 : 5 états, aucune auto-approbation, aucun archivage d'une version citée | Décisions 6, 6bis | garde de transition ; EX-04, EX-09 | aucune |
| 0012 | Q-V1 : neutralisation, minimum, couverture, annulation non imputable, dénominateur nul | Décision 7 | DECISIONS § 1.5 ; EX-16 | aucune |
| 0012 | Chaîne édition → module → quiz → question → options | Décision 1 | EX-07 | aucune |
| 0012 | Versions partagées entre éditions | Décision 6ter | EX-09 | aucune |
| 0012 | `form_snapshot` sans corrigé | Décision 8 | contrainte jsonb ; EX-23 | aucune |
| 0012 | **Q-V1b** : `question_objectives` (versionnement, juridiction, établissement, intégrité, unicité, immutabilité, aucune suppression destructive) | Décision 9 | READINESS §§ 3, 5 étape 5, 5.1 ; EX-17, EX-18 | **écriture des liens de brouillon** à confirmer (READINESS § 4.5) |
| 0013 | Formule exacte (`× 10 000`, 80 % ⇒ 8 000), bornes, types `bigint` | Unités et formule ; Bornes et types | EX-32 | aucune |
| 0013 | Q-A2, courses concurrentes, idempotence | Décision 7 ; Courses | EX-13, EX-14, EX-33 | aucune |
| 0013 | Q-V1 | Décision 8 | EX-16 | aucune |
| 0013 | Q-M1 | Décision 5 | EX-19 | aucune |
| 0013 | **Q-V2** : blocage pédagogique sécurisé (15 points) | § « Retrait rendant un quiz obligatoire invalide » | répartition SQL / ultérieur : TRACEABILITY § 4 ; EX-20 | **modalités de transfert** vers une édition corrigée : à approuver séparément (hors 2.3.1) |
| 0014 | 11 protections | Protections exigées | EX-21 à EX-26, EX-31 | aucune |
| 0014 | **Q-S3** : `nl_assessment_owner` (attributs, aucune appartenance, aucun `SET ROLE`, propriétaire des seules fonctions sensibles, tables à `nl_owner`) | Décision 2 | matrice exacte READINESS § 4.5 ; EX-27 à EX-30 | droits éventuels des **déclencheurs** à démontrer par S-44 |
| 0014 | Limites (R2, A13, Q-S5) | Limites | SECURITY § 7 | **R2 et A13 ouverts** ; Q-S5 = futur lot de sécurité avant production |
| 0015 | Principe : un quiz n'attribue jamais `verified_in_practice` | Statut, Décision 1 | EX-38 | ADR **proposé** : modalités de 2.3.5 à approuver |

Aucune réserve des 1er à 3e arbitrages n'est sans traitement : ADR-0012, 0013 et 0014 restent **approuvés** ;
ADR-0015 reste **proposé**. Les réserves restantes ci-dessus sont des points d'implémentation ou des décisions
d'autres lots, explicitement nommés, et non des réserves résolues par défaut.

## 6. Source de référence de chaque décision

Voir [PHASE2.3.1-TRACEABILITY § 1](PHASE2.3.1-TRACEABILITY.md) : chaque décision a **un** document normatif ; les
autres documents la résument et y renvoient.
