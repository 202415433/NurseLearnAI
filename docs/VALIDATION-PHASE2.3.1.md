# Validation — Phase 2.3.1 (modèle d'évaluation versionné, migration 0013)

> **Statut au 2026-12-11 : intégrée dans `main`** par la PR #28 (fusion `3b624d0` du 2026-12-09, source `fbe3dc6`,
> CI de la branche, de la PR et de `main` à 8 / 8). Exception `minimatch` **clôturée** le 2026-12-11 par la PR #29
> (§ 6 septies).
>
> Historique : la branche `phase-2.3.1-assessment-model` était locale et non poussée lors des validations
> ci-dessous. **Validation Windows officielle réussie le 2026-12-03** (§ 6) : 46 / 46 contrôles
> 2.3.1, 0 échec dans toute la chaîne de non-régression (sur `649dd70`). **Corrections du 2026-12-06 : nouvelle
> validation Windows complète réussie le 2026-12-07** sur `c52262c` (§ 6 quinquies) : 60 / 60 contrôles 2.3.1,
> 587 contrôles dans toute la chaîne, 0 échec.
> Validation complémentaire de 1.1 sur `c6534bc` (§ 6 sexies) : 50 / 50 ; audits et exception `minimatch` (§ 6 septies).
> Base : `main` `57f9b87` (tête `0012`, 79 tables). Traçabilité : [PHASE2.3.1-TRACEABILITY](PHASE2.3.1-TRACEABILITY.md) ;
> préparation et privilèges : [PHASE2.3.1-READINESS](PHASE2.3.1-READINESS.md) (§ 4.6 : état effectif).

## 1. Périmètre livré

Migration `0013_assessment_versioning` (SQL de montée et de descente, révision Alembic), exactement **5 nouvelles
tables** (`quiz_versions`, `module_version_quizzes`, `question_safety_retractions`, `attempt_status_events`,
`question_objectives`), **84 tables** au total ; aucune migration historique modifiée.

| Domaine | Livré |
|---|---|
| Garde d'entrée | refus si l'une des douze tables d'évaluation ou de compétences contient une ligne (`nl:data_present`) |
| Versions de questions (M13) | lignée, numéro, filiation, juridiction, SHA-256, workflow à 5 états, relecteur ≠ auteur, un brouillon par lignée, options et sources figées, suppression des seuls brouillons |
| Formats (M16) | QCU, QCM, Vrai/Faux, Association (1 à 8 paires) ; doublons refusés ; média par la chaîne antivirus (`clean` exigé) ; réponse courte reportée |
| Versions de quiz (M14) | politique figée (seuil en centièmes de point de pourcentage 1–10 000, tentatives 1–20, durée, mélange, minimum de questions valides, objectifs essentiels) ; colonnes Phase 1 inertes ; Q-M1 |
| Chaîne pédagogique (M15) | édition → version de module → version de quiz → versions de question → options ; versions approuvées seulement ; juridiction, établissement, sources vérifiées pour un programme médical ; publication en cascade par une fonction contrôlée |
| Objectifs (M17, M1) | `question_objectives` par `nl_question_objective_set` (aucune écriture directe), objectifs cités immuables, couverture des objectifs essentiels |
| Tentatives (M18) | inscription active, édition citée, prérequis, quota, numéro de tentative, une seule en cours, graphe des transitions, tentatives closes immuables, réponses gelées, journal en ajout seul, `form_snapshot` sans corrigé |
| Retraits (M19) | `nl_question_retract` : motif, audit sans motif, ajout seul, validité recalculée, blocage Q-V2 des nouvelles tentatives |
| Corrigés (M21) | `nl_api` ne lit plus `is_correct`, `match_key`, `correct_order`, `feedback_i18n`, `explanation_i18n` |
| Rôle (M20) | `nl_assessment_owner` créé sans aucun privilège ni objet |
| Contrat numérique (M23) | `nl_assessment_passed`, `nl_assessment_display_bp`, `nl_assessment_question_units` ; PPCM 840, `bigint` |
| Clés étrangères (M2) | 20 clés converties en RESTRICT (matrice : TRACEABILITY § 2.2) |

**Non livré, conformément à l'autorisation** : moteur de notation, endpoints de passage, éditeur de quiz,
compétences évaluées, fonctions F1–F5 et F7–F9. Les écarts au plan de préparation sont listés dans
TRACEABILITY § 5 et **demandent une approbation explicite** (reports EX-16, EX-20, EX-24, EX-28, EX-29, EX-32,
EX-33).

## 2. Constats et corrections pendant le développement

| Constat | Correction |
|---|---|
| Une fonction SQL référençait `question_objectives` avant sa création | tables créées en tête (section 2bis) |
| Comparaison d'ensembles de clés JSON contournable par un objet vide | comparaison `IS DISTINCT FROM` |
| `GET DIAGNOSTICS` vers un booléen | compteur entier |
| **25 tests API en échec** : les déclencheurs s'exécutent avec les droits de `nl_api` lors d'une publication (lecture de colonnes de corrigé par `questions.*`, `FOR SHARE` sans UPDATE) | colonnes explicites, plus de `FOR SHARE` dans la validation de version de module, cascade de publication déplacée dans la fonction contrôlée `nl_publish_cited_quiz_versions` ; test de non-régression par une connexion `nl_api` réelle |
| Ancien test insérant une question approuvée directement | réécrit par le workflow (même invariant, plus strict) |
| Test de chaîne de révisions (`test_migrations.py`) attendant la tête 0012 | tête 0013 et chaîne étendue |
| Scripts Windows enchaînés attendant 0012 / 79 tables | adaptés (§ 5), seulement sur la branche 2.3.1 |
| **Passages Windows bloqués (2 et 3 déc.)** : diagnostic ClamAV illisible juste après l'étape des tests SQL. Cause réelle (journalisée grâce à l'attente ajoutée) : l'étape des tests SQL de `validate-phase2.3.1.ps1` ne transmettait pas `NL_TEST_SCANNER_PASSWORD` ; `scanner_login()` posait un mot de passe aléatoire sur le rôle de cluster `nl_media_scanner`, et le worker antivirus ne pouvait plus se connecter (erreur du script, attribuée d'abord à tort à la mémoire) | mot de passe d'exploitation transmis (comme en 2.2.4) ; contrôle `connexions_de_service_intactes_apres_tests` ; attente en lecture seule de ClamAV avant la chaîne ; mot de passe rétabli par le conteneur `migrate` (aucune donnée perdue ; aucun média n'a été déclaré sain sans analyse) — commits `05e8b80`, `649dd70` |
| Autres arrêts propres sans modification : mémoire disponible < 2 Go (contrôle préalable), clamd pas encore `healthy`, coupures réseau transitoires (téléchargement de Chrome, `npm audit`, DNS `github.com`) | aucun seuil abaissé ; relances après libération de mémoire et stabilisation du réseau |

## 3. Résultats locaux (conteneur de développement, PostgreSQL 16 réel, Redis réel)

| Suite | Résultat |
|---|---|
| `database/tests` (dont `test_assessment_0013.py`, 37 tests) | **258 réussis, 0 échec** |
| `services/api/tests` (application connectée en `nl_api`) | **167 réussis**, 113 ignorés (RustFS et ClamAV absents de ce conteneur : exécutés par le passage Windows) |
| Ruff (lint, format), mypy | sans erreur |
| Séquence Alembic du job CI : upgrade, `verify_head`, idempotence, données deux fois, downgrade base (`verify_base`), réapplication | conforme |
| Descente 0013 puis comparaison `pg_dump` avec 0012 | **identique** |
| `post_2_3_1.sql` sur la base locale | 17 tables vides, rôle sans privilège, corrigés illisibles, aucune écriture `nl_api`, aucune clé `c`/`n` protégée, tout à `nl_owner` |

Inventaire après 0013 (local) : 225 clés étrangères, 220 index, 135 déclencheurs, 142 fonctions, 16 SECURITY
DEFINER (avant : 200, 196, 102, 102, 13).

## 4. Porte et sauvegarde avant 0013 (Windows, 2026-12-02)

- `scripts/gate-phase2.3.1.ps1` : **29 / 29** (douze tables à 0 ligne, 0012, une tête, 79 tables, inventaire
  initial, audit des privilèges) — journal `gate-2.3.1-20261202-145856.log`.
- `scripts/backup-restore-media.ps1` : archive chiffrée vérifiée, altération et mauvaise clé refusées,
  restauration isolée conforme, worker repris, base de travail inchangée — `backup-restore-20261202-152619.json`.
- La porte a ensuite été adaptée pour vérifier une base 0012 avec le `verify_head.sql` de `main` (celui de la
  branche exige 0013) ; elle est relancée automatiquement par `validate-phase2.3.1.ps1`.

## 5. Scripts

- **`scripts/validate-phase2.3.1.ps1`** (nouveau) : porte ; contrôles Git ; fenêtre de maintenance (arrêt des
  écrivains, re-confirmation, sauvegarde avec `verify_head` de 0012, re-confirmation des compteurs, application
  par le conteneur `migrate`, **aucun downgrade** en cas d'échec) ; `post_2_3_1.sql` ; sondes adversariales en
  connexion `nl_api` réelle ; tests SQL 2.3.1 ; chaîne `validate-phase2.2.6a.ps1` (2.2.4 → … → 1.2 : 29, 22 et
  24 parcours, axe, pytest, Ruff, mypy, ESLint, Prettier, TypeScript, build, ClamAV réel, EICAR, R3, D14,
  sauvegardes dont `sauvegarde_worker_arrete_non_redemarre`) ; npm audit, pip-audit ; sauvegarde et restauration
  après 0013 ; intégrité.
- **`database/checks/post_2_3_1.sql`** (nouveau, lecture seule).
- **`scripts/backup-restore-media.ps1`** : paramètre facultatif `-ChecksDir` (dossier du `verify_head.sql` appliqué
  à la base restaurée) ; comportement par défaut inchangé.
- **Scripts enchaînés** (adaptation compatible, sans affaiblissement) : motifs de branche étendus à
  `phase-2.3.1-` ; 84 tables et révision 0013 acceptées **uniquement** sur la branche 2.3.1 (2.2.4, 2.2.6-a) ou
  en plus des valeurs historiques (2.2.3-a/c/e, D14) ; inventaire SECURITY DEFINER exact `$secdef0013` exigé
  quand la révision est 0013 (et l'inventaire 0012 n'est plus accepté qu'en révision 0012) ; seule addition de
  migration autorisée sur la branche 2.3.1 : les trois fichiers 0013.
- **CI** : aucun job ajouté ni retiré ; les nouveaux tests s'exécutent dans les jobs existants (« Schéma
  PostgreSQL » : `database/tests` ; « Alembic réel » : `verify_head` 84 tables ; chaîne de révisions).

## 6. Passage Windows officiel (2026-12-03, 16 h 46 – 18 h 05, commit `649dd70`)

Journal `docs/validation-logs/phase2.3.1-20261203-164633.log` (hors Git). **46 contrôles 2.3.1, 0 échec.**

| Étape | Résultat |
|---|---|
| Fenêtre de maintenance et application de 0013 (passage du 2026-12-02, 17 h 47) | écrivains arrêtés, 0 session applicative ; douze tables vides, 0012, 79 tables ; sauvegarde chiffrée `…-174819.nlbk` vérifiée et restaurée (verify_head 0012) ; compteurs identiques avant/après ; 0013 appliquée ; pile redémarrée |
| Contrôles SQL réels (`post_2_3_1.sql`) | 0013, une tête, 84 tables ; 17 tables d'évaluation vides ; rôle sans attribut, appartenance, objet ni privilège ; 5 colonnes de corrigé illisibles ; aucune écriture `nl_api` sur 12 tables ; 4 fonctions verrouillées ; 0 clé `c`/`n` protégée ; tout à `nl_owner` ; `verify_head` : 84 tables, 225 FK, 220 index, 135 déclencheurs |
| Sondes adversariales en connexion `nl_api` réelle | **9 / 9 refusées** (lectures de corrigé, écritures, troncature, `SET ROLE`) |
| Tests SQL 2.3.1 sur la pile | **37 / 37** (dont 22 adversariaux) ; voisins : D14 15, règles métier 12, inscriptions 24 ; connexions de service intactes |
| Non-régression 2.2.6-a → 1.2 | **0 échec** dans les 15 journaux : 2.2.6-a 57, 2.2.4 77, 2.2.3-e 85, 2.2.3-d 30, R3 32, D14 23, 2.2.3-c 30, 2.2.3-b 19, 2.2.3-a 18, 2.2.2-c 11, 2.2.2-b 12, 2.2.2-a 16, 2.2.1 16, 2.1 42, 1.2 52 contrôles |
| Dont | Playwright **29 / 22 / 24** parcours sans échec ni saut ; pytest 2.2.4 **538** tests ; pytest 1.2 479 réussis ; Vitest éditorial 18 ; ClamAV réel et EICAR ; restauration isolée 2.2.3-e conforme ; TypeScript, ESLint, Prettier, build ; Ruff, mypy ; axe ; `sauvegarde_worker_arrete_non_redemarre` |
| Audits | npm audit : 0 vulnérabilité ; pip-audit : aucune vulnérabilité connue |
| Sauvegarde et restauration après 0013 | `…-180034.nlbk` conforme ; base restaurée : `verify_head` 84 tables (privilèges `nl_api` sans excès), permissions D14 conservées |
| Intégrité | 5 volumes conservés ; aucune donnée ni objet S3 perdu (hausses = données fictives de la chaîne) ; 17 tables d'évaluation toujours vides ; aucune publication médicale ; pilote PAB `draft` ; aucun secret dans Git ; branche absente de `origin` |

Total des contrôles du passage : **566**, **0 échec**.

## 6 bis. Audit de sécurité complémentaire (2026-12-03)

Détail : [AUDIT-PHASE2.3.1-SECURITE](AUDIT-PHASE2.3.1-SECURITE.md). Exécuté dans des clusters PostgreSQL **isolés**
(aucune opération sur la base Windows) :

| Contrôle | Résultat |
|---|---|
| 16 SECURITY DEFINER (13 historiques + 3 nouvelles) | propriétaire `nl_owner`, `search_path` fixé, PUBLIC révoqué, aucun SQL dynamique |
| `search_path` | `public, pg_temp` ≡ `pg_catalog, public, pg_temp` ; `pg_catalog, public` placerait `pg_temp` en tête : **maintien** |
| Tests adversariaux en connexions réelles `nl_api` / `nl_media_scanner` | 8 / 8 (nouveau fichier) |
| Contrat numérique au niveau d'une évaluation (poids différents, associations) | 3 / 3, 0 écart sur 300 évaluations |
| Restauration dans un second cluster | schéma identique, 20 RESTRICT, ACL de colonnes, rôle, 16 fonctions, ajout seul, 12 / 12 refus réels |
| Suite SQL complète (269) avec mots de passe d'exploitation | 269 / 269 ; rôles identiques avant et après (empreintes) |
| **Écarts constatés** | garde d'entrée sans verrou (EX-44) ; normalisation silencieuse d'un rôle préexistant (EX-45) ; tests modifiant les rôles du cluster ciblé, `649dd70` = solution B (EX-46, EV-3) |

Les deux nouveaux fichiers de tests n'ont **pas** été exécutés sous Windows. Les **566 contrôles** valent pour le
code fonctionnel de `649dd70` (identique à celui du HEAD : seuls des tests et des documents ont été ajoutés depuis) ;
toute correction autorisée de 0013 ou de l'infrastructure de test exigera une **nouvelle validation Windows complète**.

## 6 ter. Corrections autorisées le 2026-12-06 (EX-44, EX-45, EX-46)

| Correction | Mise en œuvre | Résultats (clusters PostgreSQL 16 isolés) |
|---|---|---|
| Garde d'entrée verrouillée (EX-44) | `LOCK TABLE` des douze tables en `SHARE ROW EXCLUSIVE`, ordre alphabétique, AVANT le comptage ; conservé jusqu'à la fin de la transaction Alembic ; délai `nl.migration_lock_timeout` (30 s par défaut) ; arrêt `nl:migration_lock_timeout` avec les sessions en cause | 6 / 6 tests à connexions indépendantes |
| Rôle préexistant strict (EX-45) | création si absent ; sinon validation : attributs, mot de passe (`pg_authid`), appartenances, réglages, dépendances dans **toutes** les bases (`pg_shdepend`), CREATE/TEMP, privilèges effectifs (y compris PUBLIC) ; arrêt `nl:role_incompatible`, **aucune** normalisation, révocation ni suppression ; contrôle en lecture seule `database/checks/role_assessment_owner.sql` | 10 / 10 tests (8 altérations, privilèges directs, indirects, objet possédé, dépendance dans une autre base, cycle complet) |
| Isolation des tests (EX-46, EV-3) | cluster jetable `pgvector/pgvector:pg16` (`scripts/nl-isolated-postgres.ps1` : tmpfs, sans volume, sans port publié, identifiants aléatoires, mémoire plafonnée) ; marqueur provisionné ; garde fail-closed `testing/nl_test_isolation.py` appelée par les deux `conftest.py` avant toute instruction ; CI (2 jobs) et 9 scripts Windows redirigés | 13 / 13 tests de la garde ; refus réel d'un cluster de type applicatif : seules 3 lectures exécutées, aucune mutation, rôles identiques |

Autres résultats en isolation : suite SQL **298 / 298** ; API **167 réussis, 113 ignorés** (RustFS et ClamAV absents du
conteneur de développement : exécutés sous Windows) ; séquence Alembic du job CI conforme ; restauration dans un
second cluster conforme (`verify_head`, rôle conforme) ; **schéma d'une base migrée avec la première version de 0013
identique** (`pg_dump -s`, 6 294 lignes, 0 écart) à celui d'une installation neuve avec 0013 corrigée, construite par
un administrateur différent.

Les 566 contrôles du 2026-12-03 ne valent plus pour le HEAD (code de migration et infrastructure de test modifiés) :
voir § 6 quater (premier passage, invalide) et § 6 quinquies (passage réussi).

### 6 quater. Premier passage Windows sur `193d8db` (2026-12-06) : 60 contrôles, 7 échecs, corrigés

Réussis sur ce passage : équivalence de schéma Windows / installation neuve (0 écart), révision Alembic identique, rôle
`nl_assessment_owner` conforme aux règles strictes, refus de la pile par la garde et comptes inchangés après le refus,
tests de verrouillage (6), de rôle (10) et de garde (13) dans le cluster jetable, Playwright, EICAR, restauration,
contrôles front, audits de dépendances, sauvegardes. **Ce passage n'est pas une validation** : les échecs ci-dessous
l'invalident et un nouveau passage complet est requis.

| Échec | Cause | Correction |
|---|---|---|
| Imports `from conftest import` cassés dans les suites SQL de toute la chaîne | `services/api/tests/conftest.py` (ajouté par 394be98) écrasait le module `conftest` de `database/tests` | fichier supprimé ; garde déplacée dans `services/api/tests/api/conftest.py` et `services/api/tests/test_migrations.py` |
| Tests API de l'étape 2.3.1 en échec de connexion `nl_api` | `python -m app.seed` absent après `alembic upgrade head` dans le cluster jetable (rôles sans mot de passe) | seed ajouté |
| 2.2.4 : `test_functions_and_role_switch_refused` | le test supposait un rôle nommé `postgres`, inexistant dans le cluster jetable | rôle d'administration lu par `current_user` |
| R3 : 0 test exécuté | le script visait encore la pile ; la garde l'a **correctement** refusé | script redirigé vers le cluster jetable (1.1 également : Alembic, contrôles, seeds) |
| `cluster_de_test_supprime` | les guillemets du gabarit `docker inspect` étaient retirés par PowerShell 5.1 : conteneurs jetables non supprimés | lecture des étiquettes en JSON ; nettoyage au démarrage des seuls conteneurs `nl-tests-pg-*` portant l'étiquette `nurselearn.isolated-tests` (nom exact) |
| `comptes_applicatifs_inchanges_fin_de_passage` | très probablement le re-salage des vérificateurs `nl_api` / `nl_media_scanner` par `app.seed` (conteneur `migrate`) lors des `docker compose up` de la chaîne — comportement applicatif existant, mot de passe inchangé | instantané scindé par clé (attributs, vérificateur, propriétaires et ACL) ; seul un changement de vérificateur de ces deux rôles est accepté, **et seulement** si une connexion avec le mot de passe de `.env` réussit ; toute autre différence échoue avec la clé en cause (sans valeur). À confirmer par le prochain passage |

### 6 quinquies. Validation Windows complète réussie sur `c52262c` (2026-12-07)

Journal : `docs/validation-logs/phase2.3.1-20261207-175344.log` (non versionné). Sauvegarde chiffrée préalable
conforme ; cluster jetable limité à 1 536 Mo de tmpfs et 1 536 Mo de mémoire ; aucun seuil abaissé ; aucune
application de l'utilisateur fermée.

| Script | Contrôles | Échecs |
|---|---|---|
| 2.3.1 | 60 | 0 |
| 2.2.6-a | 58 | 0 |
| 2.2.4 | 78 | 0 |
| 2.2.3-e (e3) | 86 | 0 |
| 2.2.3-d | 31 | 0 |
| R3 | 33 | 0 |
| D14 | 23 | 0 |
| 2.2.3-c | 31 | 0 |
| 2.2.3-b | 19 | 0 |
| 2.2.3-a | 18 | 0 |
| 2.2.2-c | 11 | 0 |
| 2.2.2-b | 12 | 0 |
| 2.2.2-a | 16 | 0 |
| 2.2.1 | 16 | 0 |
| 2.1 | 42 | 0 |
| 1.2 | 53 | 0 |
| **Total** | **587** | **0** |

Preuves propres aux corrections du 2026-12-06 :

- **EX-44** : 6 tests de concurrence à connexions indépendantes réussis dans le cluster jetable.
- **EX-45** : 10 tests réussis ; le rôle `nl_assessment_owner` **existant sous Windows** est conforme aux règles
  strictes (`database/checks/role_assessment_owner.sql`, lecture seule) ; schéma Windows (0013 d'origine) et
  installation neuve (0013 corrigée) **identiques** (`pg_dump -s`, 6 294 lignes, 0 écart), révision Alembic identique ;
  0013 non rejouée, `alembic_version` non modifiée, aucun downgrade.
- **EX-46 / EV-3** : toutes les suites privilégiées de la chaîne exécutées dans des clusters jetables (identifiant
  système différent de la pile), supprimés en fin d'étape ; 7 conteneurs restés du passage précédent supprimés au
  démarrage (étiquette et nom exact vérifiés) ; garde : refus démontré contre la pile avec un faux jeton, **avant toute
  mutation**, comptes identiques après le refus ; 13 tests de la garde réussis ; en fin de passage, 11 empreintes
  de comptes comparées en mémoire (valeurs jamais affichées) : **aucun écart inattendu** ; seuls les vérificateurs
  de `nl_api` et `nl_media_scanner` ont été re-salés par le provisionnement existant (`app.seed`), mot de passe
  inchangé (connexion vérifiée) ; connexions de service intactes ; worker antivirus fonctionnel (28 204 signatures) ;
  aucun verdict antivirus artificiel.

Non exécuté sous Windows : `scripts/validate-phase1.1.ps1` (hors de la chaîne de non-régression, comme lors des
validations précédentes) ; sa redirection vers le cluster jetable n'est donc **pas** validée sous Windows.

### 6 sexies. Validation complémentaire de `validate-phase1.1.ps1` (2026-12-07) — distincte des 587 contrôles

Les **587 contrôles** restent le résultat du passage complet sur **`c52262c`** ; ils ne sont pas réattribués. Le
script 1.1 n'appartient pas à la chaîne de non-régression (aucun autre script ni la CI ne l'appelle) et sa
correction ne touche aucun mécanisme partagé (`nl-isolated-postgres.ps1`, migrations, code applicatif inchangés) :
aucune autre suite n'est à revalider.

**Audit préalable (ancienne version)** : base `nl_validation_persist` créée et supprimée sur le cluster applicatif ;
**redémarrage du PostgreSQL applicatif** ; pytest avec `pytest` et `psycopg` seulement (collecte de `tests/unit`
impossible sans `app` ni `pydantic`), sans `DATABASE_URL` (`tests/api` ignoré au niveau du module, donc
`pgvector_test_non_ignore` en échec) ; garde non appelée avant Alembic ; aucun relevé avant/après.

**Corrections (`1fa7fcc`, `c6534bc`, script 1.1 seulement)** :

- persistance sur un PostgreSQL de **test** jetable (`pgvector/pgvector:pg16`, volume Docker de test étiqueté
  `nurselearn.isolated-tests`, réseau `none`) : données synthétiques et vecteur, **redémarrage réel** du conteneur
  de test prouvé par `pg_postmaster_start_time`, même stockage (identifiant système), relecture, suppression du seul
  conteneur et du seul volume créés (étiquette et nom exact) ; le PostgreSQL applicatif n'est plus ni modifié ni
  redémarré ;
- garde de destination (`testing/nl_test_isolation.py`) avant chaque commande Alembic et avant pytest ; preuve
  négative contre la pile (faux jeton, aucun mot de passe : refus, code 3) et comptes comparés ;
- pytest avec les dépendances officielles (`pip install -e '.[dev]'`), `DATABASE_URL` vers le cluster jetable,
  `python -m app.seed` sur la base de test pour les mots de passe de **test** de `nl_api` et `nl_media_scanner` ;
  périmètre `database/tests`, `test_migrations.py` (pgvector), `tests/unit` ; 0 ignoré exigé, au moins 331 réussis ;
  `tests/api` (services réels) relève de 2.2.4 ;
- tête Alembic attendue lue dans le dépôt et vérifiée exactement (le contrôle visait encore `0003_business_rules`) ;
- inventaire et empreintes avant/après en lecture seule (comptes, connexions de service, worker, volumes, données,
  objets S3, révision, 17 tables d'évaluation, ressources de test).

| Passage | Commit | Contrôles | Réussis | Échoués | Ignorés | Statut |
|---|---|---|---|---|---|---|
| 1 (20 h 16) | `1fa7fcc` | 50 | 45 | 5 | 0 | **invalide** : tête attendue obsolète (`alembic_upgrade_head`, puis `alembic_downgrade_base` et `alembic_base_vide` par dépendance) ; mots de passe de test absents (`pytest_base_de_donnees` 261 réussis / 70 échoués, `pgvector_test_non_ignore`) |
| 2 (20 h 51) | `c6534bc` | 50 | **50** | **0** | **0** | **réussi** — journal `phase1.1-20261207-205121.log` (non versionné) |

Preuves du passage 2 : persistance — serveur de test redémarré (01:51:45 → 01:51:49 UTC), même stockage, donnée
et vecteur relus, ressources supprimées ; isolation — cluster `nl-tests-pg-20261207205152-e35431` prouvé avant
chaque mutation, refus de la pile (code 3), comptes identiques après le refus ; pytest **331 réussis, 0 échoué,
0 ignoré** ; Alembic up → idempotence → seeds ×2 → down base (base vide) → up (84 tables) ; après passage : 11
empreintes identiques (aucun re-salage), connexions `nl_api` / `nl_media_scanner` conformes, worker fonctionnel
(28 204 signatures), 5 volumes, données et objets S3 (206 / 179) identiques, révision `0013`, 17 tables vides,
aucune ressource de test restante.

### 6 septies. Audits de dépendances et exception temporaire `minimatch`

Résultats exacts (2026-12-07) : **npm audit : 1 vulnérabilité faible, 0 modérée, 0 élevée, 0 critique** (515
dépendances) ; **pip-audit : 0 vulnérabilité connue**. Les contrôles de la CI et des scripts restent au seuil
`--audit-level=high` (inchangé) ; l'absence de vulnérabilité élevée ou critique n'est pas une absence totale.

**Exception temporaire acceptée par l'utilisateur le 2026-12-07** — portée : cet avis seul.

| Élément | Valeur |
|---|---|
| Avis | [GHSA-3924-r96c-gp9w](https://github.com/advisories/GHSA-3924-r96c-gp9w) — CVE-2026-141514 — publié le 2026-12-04 |
| Paquet, versions | `minimatch` ≥ 11.0.6, ≤ 11.0.9 (installée : 11.0.9) ; corrigée : 11.0.10 |
| Gravité | faible ; CVSS 3.1 = 3,7 (`AV:N/AC:H/PR:N/UI:N/S:U/C:N/I:L/A:N`) ; CWE-1321 |
| Nature | une clé `__proto__` dans les options passées à `minimatch()` peut empoisonner le cache global de motifs (sensibilité à la casse) pour les appels suivants |
| Périmètre réel | dépendance **transitive de développement** : `node_modules/@typescript-eslint/typescript-estree/node_modules/minimatch` (outillage ESLint) ; `node_modules/minimatch` 3.1.5 non concernée |
| Exposition en production | **aucune** : absente du bundle et des images servies ; options fournies par la configuration ESLint du dépôt, jamais par un utilisateur |
| Origine | `package.json` et `package-lock.json` inchangés depuis `main` (`57f9b87`) : également présente sur `main` ; audits du 1er et du 3 décembre à 0, avis publié ensuite |
| Correction prévue | branche dédiée `security-npm-minimatch` après la fusion de 2.3.1 (feuille de route) |
| Expiration | à l'intégration de 2.3.1, **avant le démarrage de 2.2.6-b** |
| Conditions | aucune modification de `package.json` / `package-lock.json` dans cette branche ; vulnérabilité non masquée ; seuil CI inchangé ; toute nouvelle vulnérabilité exige une nouvelle décision |

**Clôture de l'exception (2026-12-11).** L'exception ci-dessus est conservée telle qu'acceptée, pour l'historique ;
elle est **clôturée** :

| Élément | Preuve |
|---|---|
| Correctif | PR [#29](https://github.com/202415433/NurseLearnAI/pull/29), branche `security-npm-minimatch`, commit `c168ec2` : `minimatch` **11.0.9 → 11.0.10** (première version corrigée) dans `apps/web/package-lock.json` seul (3 lignes : version, URL du registre officiel, intégrité) ; `package.json` inchangé ; aucun override ; `minimatch` 3.1.5 (non concernée) inchangée |
| Fusion | 2026-12-12 01:38:11 UTC (2026-12-11 20 h 38, heure de Toronto), commit de fusion `0f92748` |
| Audits sur `main` (`0f92748`, `npm ci` reproductible) | **npm audit : 0** vulnérabilité, toutes sévérités ; **npm audit --omit=dev : 0** ; **pip-audit : 0** vulnérabilité connue |
| CI | PR #29 : [exécution 48910256090](https://github.com/202415433/NurseLearnAI/actions/runs/48910256090), 8 / 8 ; `main` après fusion : [exécution 48914103175](https://github.com/202415433/NurseLearnAI/actions/runs/48914103175), 8 / 8 |
| Non-régression | ESLint : 119 fichiers analysés, 0 message, ensemble de fichiers identique avec 11.0.9 et 11.0.10 ; Vitest 96 / 96 ; TypeScript, Prettier, build Next.js ; design system 58 / 58 ; Playwright de la CI : 15 (web), 24 (médias), 22 (apprenant), 29 (éditorial) |

La version vulnérable (11.0.9) figurait dans le fichier de verrouillage de `main` avant la publication de l'avis
(2026-12-04) et y est restée jusqu'à la fusion de la PR #29 (2026-12-11), sans exposition en production (dépendance
de développement).

### 6 nonies. Dette technique des dépendances (dépréciations — ce ne sont pas des vulnérabilités)

Avertissements de `npm ci` relevés le 2026-12-11 ; **aucun avis de sécurité** ne les concerne (npm audit : 0). Rien
n'est corrigé à ce stade.

| Élément | Origine vérifiée (`npm explain`) | Version | Dernière version | Risque de compatibilité |
|---|---|---|---|---|
| `eslint` — version 9.39.5 hors support (« no longer supported ») | dépendance **directe** de développement (`^9.39.0`) | 9.39.5 | 10.17.0 | ESLint 10 : version majeure ; configuration plate déjà en place ; compatibilité à vérifier pour `eslint-config-next` 15.5.29 (qui accepte `eslint >=9`) et ses greffons (react, import, jsx-a11y) |
| `eslint-config-next` | dépendance directe de développement (`^15.5.29`) | 15.5.29 | 16.5.1 | suit les versions majeures de Next.js (15 dans le projet) : à traiter avec une montée de Next.js |
| `whatwg-encoding` 3.1.1 — dépréciée (« Use @exodus/bytes instead ») | dépendance **transitive** de développement : `jsdom` 26.1.0 (directement et par `html-encoding-sniffer` 4.0.0), environnement de test de Vitest | 3.1.1 | — | disparaît avec `jsdom` 31.2.0 (qui dépend de `@exodus/bytes`) : montée majeure de `jsdom` 26 → 31 à valider sur les tests Vitest |

Intervention proposée, **non autorisée à ce jour** : maintenance dédiée de l'outillage (ESLint 10 et greffons,
`jsdom` 31), avec Vitest, ESLint, TypeScript, build et CI 8 / 8 ; Next.js 16 dans une étape séparée.

### 6 octies. Tests ignorés localement

Comptés séparément : **465 réussis localement**, **113 ignorés localement** (RustFS, ClamAV, Mailpit absents ;
jamais comptés comme réussis), **578 exécutés et réussis sous Windows** avec les services réels (2.2.4, passage du
2026-12-07 sur `c52262c`). Liste nominative et correspondance : [PHASE2.3.1-TESTS-IGNORES-LOCAUX](PHASE2.3.1-TESTS-IGNORES-LOCAUX.md).

## 7. Risques résiduels

Aucun risque n'est fermé par 2.3.1.

| Risque | État |
|---|---|
| R1 — Migrations exécutées avec des privilèges élevés | Conservé |
| R2 — Lecture large des tables par l'API ; identité déclarée `nl.actor_id` | Conservé (**ouvert**) ; **réduit** pour les corrigés : plus aucune colonne de corrigé lisible par `nl_api` |
| R3-1 à R3-4 | Conservés |
| D3-2, D3-4, D3-5, D3-7 | Conservés |
| E2-1 | Conservé |
| E3-1, E3-2, E3-4 | Conservés |
| E3-3 — Sauvegarde non atomique entre base et objets | **Conservé (ouvert)** : l'arrêt des écrivains pendant la fenêtre de 0013 n'en fait pas une sauvegarde atomique |
| L6, L7, L8, L10, L11 | Conservés |
| L9 | Résolu (28/11), inchangé |
| A1 à A18 ([PHASE2.3-SECURITY](PHASE2.3-SECURITY.md) § 7) | Conservés ; A13 (identité déclarée) et Q-S5 **ouverts** ; A14 (oracle) couvert par S-19/S-25 sans être fermé |
| W1 à W8 | Conservés |
| D9 (MFA), D10 (validation médicale indépendante) | Conservés — bloquent toute publication réelle |
| ENC-01 | Conservé (non bloquant) |
| Audit de sécurité externe | Conservé (bloquant) |
| **Nouveau — EV-1** : `nl_enforce_ownership()` réattribuera à `nl_owner` toute fonction de `nl_assessment_owner` | à traiter en 2.3.2 avant la première fonction sensible |
| **Nouveau — EV-2** : écritures de tentatives réservées aux sessions privilégiées tant que F1–F5 n'existent pas | sans effet en 2.3.1 (aucune voie applicative) ; à lever en 2.3.2 |
| **Nouveau — EV-3** : isolation insuffisante des tests modifiant les rôles PostgreSQL (incident du worker, 2 et 3 déc.) | **résolu sur l'ensemble du périmètre inventorié et testé** : les 9 scripts de l'inventaire (AUDIT § 9.3) validés sous Windows dans un cluster jetable (8 dans la chaîne sur `c52262c`, § 6 quinquies ; 1.1 sur `c6534bc`, § 6 sexies). Hors preuve Windows : `test-db.ps1` (outil de développement, non exécuté sous Windows) ; jobs CI `database` et `api` (redirigés, exécutés au premier push). Une modification future de l'infrastructure de test n'est **pas** sûre par construction : garde, preuve négative et comparaison des comptes restent obligatoires dans les validations futures |
| **Exception temporaire — `minimatch` GHSA-3924-r96c-gp9w** (faible, développement seulement, présente sur `main`) | acceptée le 2026-12-07 (§ 6 septies) ; **clôturée le 2026-12-11** par la PR #29 (`minimatch` 11.0.10 ; npm audit, npm audit --omit=dev et pip-audit à 0 sur `main` `0f92748`) |
| Dette technique : `eslint` 9.39.5 hors support, `whatwg-encoding` 3.1.1 dépréciée (§ 6 nonies) | dépréciations, **pas des vulnérabilités** ; maintenance dédiée proposée, non autorisée |

## 8. Conditions avant production

Inchangées et non remplies (D9, D10, audit externe, R3, D3-2/D3-4, E3-1 à E3-3, L1, AIPD). Le projet **n'est pas
prêt pour la production** ; aucune publication médicale réelle ; pilote PAB en brouillon.
