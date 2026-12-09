# Phase 2.3.1 — Audit de sécurité complémentaire avant push

> Audit demandé le 2026-12-03 (« Arbitrages finaux et audit de sécurité avant push »). **Branche locale
> `phase-2.3.1-assessment-model`, non poussée, non fusionnée.** Code fonctionnel validé sous Windows : `649dd70`
> (566 contrôles, 0 échec). Cet audit n'a modifié **ni la migration 0013, ni les fonctions SQL, ni les scripts de
> validation** ; il ajoute deux fichiers de tests complémentaires et de la documentation. Les deux corrections de 0013
> et l'isolation des tests proposées au § 9 ont été **autorisées le 2026-12-06 et appliquées** (VALIDATION § 6 ter).
>
> Environnement des tests : clusters PostgreSQL 16 **indépendants** créés pour l'audit dans le conteneur de
> développement (`audit`, port 5442 ; `restore`, port 5443), données synthétiques, secrets de test propres,
> aucun accès aux volumes ni au cluster Windows. Aucune opération sur la base Windows.

## 1. Écarts approuvés le 2026-12-03

| Écart | Décision | Conditions consignées |
|---|---|---|
| F1–F9 reportées à 2.3.2 (EX-16, EX-20, EX-24, EX-28, EX-29, EX-32, EX-33) | approuvé | parties livrées et reportées distinguées dans TRACEABILITY ; obligations transférées (§ 10) ; aucune tentative réelle accessible aux apprenants avant leurs mécanismes de sécurité |
| `nl_question_retract` propriété de `nl_owner` | approuvé provisoirement | audit § 4 ; EV-1 à traiter avant toute fonction sensible de `nl_assessment_owner` |
| Rôle de cluster conservé après descente vers 0012 | approuvé | vérifications § 5 ; **écart trouvé** : la remontée normalise silencieusement un rôle préexistant (§ 5.3, correction proposée § 9.1) |

## 2. Inventaire des 16 fonctions SECURITY DEFINER (après 0013)

Constats communs, vérifiés au catalogue (`test_inventory_sixteen_security_definer_locked`) : propriétaire
`nl_owner` (NOLOGIN, sans membre) ; `search_path = public, pg_temp` ; EXECUTE révoqué à PUBLIC ; langage PL/pgSQL ;
**aucun SQL dynamique** (`EXECUTE`) ; références **non qualifiées** au schéma `public` (résolues après
`pg_catalog`, § 3) ; aucun masquage possible (aucun rôle applicatif ne peut créer d'objet, § 3.2) ; acteur lu dans
`nl.actor_id` par `nl_actor()` (identité déclarée par la session : **A13, ouvert**).

| # | Fonction | Exécutable par | Tables | Fonctions appelées |
|---|---|---|---|---|
| H1 | `nl_enroll(uuid,uuid,uuid,boolean)` | nl_api | enrollments, program_releases | nl_actor, nl_release_is_retracted, nl_user_has_permission |
| H2 | `nl_enrollment_transition(uuid,text,text)` | nl_api | enrollments | nl_actor, nl_user_has_permission |
| H3 | `nl_learning_record(uuid,uuid,text,text,uuid)` | nl_api | enrollments, learning_events, lesson_versions, student_progress | nl_actor, nl_enrollment_completion, nl_learning_access, nl_release_lessons |
| H4 | `nl_media_attach(uuid,uuid)` | nl_api | lesson_version_media, lesson_versions, media_assets | nl_actor, nl_lesson_org, nl_user_has_permission |
| H5 | `nl_media_detach(uuid,uuid)` | nl_api | lesson_version_media, lesson_versions | idem |
| H6 | `nl_media_reserve(text,uuid,uuid,bigint)` | nl_api | media_usage | nl_media_scope_usage, nl_media_usage_row |
| H7 | `nl_media_scanner_audit(text,uuid,jsonb)` | nl_media_scanner | audit_logs, media_assets | nl_is_media_scanner_session, nl_media_scanner_account |
| H8 | `nl_media_scanner_identity()` | nl_media_scanner | — | nl_media_scanner_provision, nl_user_has_permission |
| H9 | `nl_media_scanner_provision()` | **personne** (nl_owner seulement) | locales, roles, user_roles, users | nl_media_scanner_account |
| H10 | `nl_media_set_legal_hold(uuid,boolean,text)` | nl_api | media_assets, media_legal_hold_events | nl_actor, nl_user_has_permission |
| H11 | `nl_media_usage_row(text,uuid,uuid)` | **personne** (interne) | media_usage | nl_media_default_quota |
| H12 | `nl_program_set_enrollment_policy(uuid,boolean)` | nl_api | program_enrollment_policies, programs | nl_actor, nl_user_has_permission |
| H13 | `nl_release_retract(uuid,text)` | nl_api | program_release_retractions, program_releases, programs | nl_actor, nl_user_has_permission |
| N1 | `nl_publish_cited_quiz_versions(uuid)` | nl_api | module_version_quizzes, module_versions, quiz_versions | — |
| N2 | `nl_question_objective_set(uuid,uuid,boolean)` | nl_api | audit_logs, question_objectives, questions | nl_actor, nl_user_has_permission |
| N3 | `nl_question_retract(uuid,text)` | nl_api | audit_logs, question_safety_retractions, questions, quiz_questions | nl_actor, nl_quiz_version_validity, nl_user_has_permission |

H1–H13 : fonctions historiques (0008 à 0012), **non modifiées**. N1–N3 : nouvelles (0013). Possibilités de masquage
d'objets : **aucune** (§ 3). Possibilités d'élévation : **aucune constatée** ; le seul levier connu est
l'identité déclarée (A13), commune à toutes les fonctions et hors périmètre de 2.3.1.

## 3. Analyse du `search_path`

### 3.1 Sémantique de PostgreSQL 16 (démontrée, `test_search_path_semantics_documented`)

| Clause | Ordre effectif pour les **relations** | Fonctions et opérateurs |
|---|---|---|
| `public, pg_temp` (actuelle) | `pg_catalog`, `public`, `pg_temp` | `pg_catalog`, `public` (jamais `pg_temp`) |
| `pg_catalog, public` (écrite au § 4.5 de READINESS) | **`pg_temp`**, `pg_catalog`, `public` | `pg_catalog`, `public` |
| `pg_catalog, public, pg_temp` (recommandée à l'étude) | `pg_catalog`, `public`, `pg_temp` | `pg_catalog`, `public` |

- `pg_catalog` absent de la liste est **recherché implicitement en premier** : `public, pg_temp` et
  `pg_catalog, public, pg_temp` sont **strictement équivalents** (démontré : même `current_schemas(true)`).
- `pg_temp` absent de la liste est recherché **en premier pour les relations** : `pg_catalog, public` est **moins
  sûr** (une table temporaire masquerait une table de `public`). La valeur écrite au § 4.5 de READINESS n'est donc
  pas à retenir ; l'écart approuvé (« `public, pg_temp` ») était le bon choix.
- Les fonctions et opérateurs ne sont **jamais** résolus dans `pg_temp`.
- La clause `SET search_path` d'une fonction **remplace** celle de la session pendant l'appel (démontré en connexion
  `nl_api` avec `SET search_path = pg_temp, masque, public`).

### 3.2 Droits effectifs (catalogue et connexions réelles)

| Rôle | CREATE sur `public` | CREATE sur la base | TEMP sur la base | Appartenances | Privilèges par défaut |
|---|---|---|---|---|---|
| nl_api | non | non | **non** (révoqué à PUBLIC par D14) | aucune | aucun |
| nl_media_scanner | non | non | non | aucune | aucun |
| nl_assessment_owner | non (pas même USAGE) | non | non | aucune | aucun |
| PUBLIC | non | — | **non** | — | — |

Seul `nl_owner` (NOLOGIN, sans membre) peut créer dans `public` ; le schéma lui appartient ; seuls `public`,
`pg_catalog` et `information_schema` existent.

### 3.3 Recommandation

**Maintien de `public, pg_temp`**, sans modification du code validé : ordre effectif identique à
`pg_catalog, public, pg_temp`, `pg_temp` en dernier, et aucun rôle applicatif ne peut créer d'objet ni de table
temporaire. Uniformiser l'écriture en `pg_catalog, public, pg_temp` serait purement rédactionnel (16 fonctions,
dont 13 historiques) ; ce n'est **pas** proposé en 2.3.1. Le texte du § 4.5 de READINESS est corrigé.

## 4. Audit de `nl_question_retract` (propriétaire `nl_owner`)

| Point | Constat |
|---|---|
| Justification du propriétaire | ne lit ni ne renvoie aucun corrigé ; écrit une table de retraits et `audit_logs` ; même modèle que `nl_release_retract` (0012) |
| Exécution | `nl_api` seulement (PUBLIC révoqué) ; `nl_media_scanner` refusé (testé) |
| Acteur | `nl_actor()` : refus sans acteur déclaré (testé) ; A13 ouvert |
| Périmètre | `content:review` **ou** `content:publish` dans l'établissement de la question (`nl_user_has_permission`) ; sinon « introuvable » (pas de fuite d'existence) |
| Juridiction | **aucun contrôle spécifique** : la juridiction est une propriété de la version, pas une limite d'autorité ; un relecteur habilité de l'établissement peut retirer une version pour raison de sécurité quelle que soit sa juridiction (comportement documenté, non modifié) |
| Établissement | question globale (`organization_id` NULL) : permission globale exigée |
| Motif | 5 à 1 000 caractères, obligatoire ; stocké dans la table de retraits seulement |
| Audit | `question_safety_retractions` en ajout seul (UPDATE, DELETE, TRUNCATE refusés, même au propriétaire) ; `audit_logs` sans motif (testé) |
| Corrigés | aucune lecture renvoyée ; la ligne de la question est lue en propriétaire mais seule l'organisation est utilisée |
| Résultats | aucune écriture sur `exam_attempts` ni `attempt_responses` ; résultats notés intacts (testé) |
| Élévation | aucune : la session reste `nl_api`, aucun objet ni droit créé (testé) |

## 5. Rôle `nl_assessment_owner` après descente (cluster isolé)

### 5.1 Après descente vers 0012
NOLOGIN, NOSUPERUSER, NOCREATEDB, NOCREATEROLE, NOREPLICATION, NOBYPASSRLS, NOINHERIT, sans mot de passe ; **0 objet**
possédé, **0 privilège** dans la base rétrogradée, **0 appartenance**, `pg_has_role('nl_api', …)` faux ; 79 tables.

### 5.2 Remontée
Remontée vers 0013 réussie ; schéma (`pg_dump -s`) **identique** à la base d'origine. L'équivalence du schéma après
descente porte sur les **objets de la base** ; les objets globaux du cluster (rôles) ne sont ni supprimés ni restaurés.

### 5.3 Rôle préexistant incompatible — **écart constaté**
Avec un rôle préexistant `LOGIN CREATEDB CREATEROLE`, mot de passe et membre `nl_api`, la migration actuelle
**réussit et le normalise silencieusement** (attributs remis, mot de passe effacé, appartenance révoquée), ce que
l'autorisation du 2026-12-03 interdit. Sans effet sur la base Windows (le rôle y est conforme), mais à corriger avant
publication : proposition § 9.1, testée en isolation (refus explicite dans les 5 cas, transaction annulée).

## 6. Garde d'entrée de 0013

- Sous Alembic, chaque migration est **une transaction** (`transaction_per_migration=True`) : un échec annule tout.
- **Écart constaté** : la garde compte les lignes **sans verrou**. Démonstration en cluster isolé, deux connexions :
  après la garde réussie, une insertion concurrente dans `competencies` est **acceptée et validée** pendant la
  transaction de migration. Avec `LOCK TABLE … IN SHARE ROW EXCLUSIVE MODE` pris avant le comptage, la même
  insertion est **bloquée** jusqu'à la fin de la migration.
- Sous Windows, le risque ne s'est pas matérialisé : écrivains arrêtés, 0 session, compteurs identiques avant et
  après la sauvegarde, 17 tables vides après 0013. Correction proposée § 9.1.
- Refus en présence de données : `test_s26_entry_guard_refuses_any_row_in_the_twelve_tables` (bases jetables).

## 7. Contrat numérique (ADR-0013)

Implémentation conforme aux unités d'ADR-0013 : poids `p` en **centièmes** (1 à 999 999), unité interne
1/84 000 de point (840 = PPCM de 1 à 8), seuil `s` en centièmes de pour cent (1 à 10 000), réussite
`score_units × 10 000 ≥ s × max_units` en `bigint`, affichage `floor(score_units × 10 000 / max_units)`.

| Cas | Preuve |
|---|---|
| égalité au seuil, −1 et +1 unité | S-23 et `test_edges_at_maximal_scale` (au maximum de 1,68 × 10¹¹ unités) |
| poids différents, fractions d'association | **nouveau** `test_quiz_level_mixed_weights_and_matching_fractions_exact` : 300 évaluations de 1 à 200 questions, comparées à une arithmétique rationnelle exacte : **0 écart** |
| seuil 0 % (interdit par ADR-0013) et 100 % | `NULL` pour 0 et 10 001 ; 100 % ⇔ score maximal |
| dénominateur nul | `NULL` (jamais de réussite, aucune division) |
| bornes et `bigint` | `max_units` ≤ 167 999 832 000 ; produits ≤ 1,68 × 10¹⁵ < 9,22 × 10¹⁸ |
| correspondance des 3 000 cas | S-23 : 3 000 cas question par question (`p`, `n`, `k`, `s` aléatoires) contre la définition rationnelle |

L'affichage des **points** (`floor(score_units × 100 / 84 000)`) relève de la notation (2.3.2) et n'existe pas
encore.

## 8. Restauration après 0013 (cluster isolé distinct, mêmes outils que `media_backup.py`)

`pg_dump --create` + `pg_dumpall --roles-only --no-role-passwords`, restauration dans un **second** cluster :

| Élément | Résultat |
|---|---|
| 84 tables, `verify_head` | conforme (84 tables, 225 FK, 220 index, 135 déclencheurs) |
| Schéma complet (`pg_dump -s`, ACL de colonnes comprises) | identique (une seule différence de parenthésage d'une contrainte de 0007, due au déparseur) |
| 20 clés RESTRICT | 20 / 20 présentes en RESTRICT |
| Privilèges de colonnes | 41 `GRANT SELECT(…)` restaurés ; aucune colonne de corrigé pour `nl_api` |
| `nl_assessment_owner` | attributs conformes, 0 appartenance, 0 objet, 0 privilège |
| Propriétaires, 16 SECURITY DEFINER | tout à `nl_owner` ; 16 fonctions verrouillées |
| Ajout seul | 8 déclencheurs présents ; TRUNCATE refusé même au superutilisateur |
| D14 (droits de la base) | `REVOKE TEMPORARY` restauré grâce à `--create` |
| Refus réels | **12 / 12** tentatives refusées en connexion `nl_api` réelle sur la base restaurée |

Limite : la vérification automatique du script de restauration (`verify_head` + contrôles D14) ne compare pas
l'ensemble exact des 16 fonctions, des déclencheurs d'ajout seul ni des refus de connexion : couverts ici, à intégrer
au script si vous l'autorisez. **E3-3 reste ouvert.**

## 9. Incident du worker antivirus et isolation des tests (EV-3)

### 9.1 Cause racine
| Élément | Constat |
|---|---|
| Script | `scripts/validate-phase2.3.1.ps1` (`fe781af`, `05e8b80`), étape « Tests SQL 2.3.1 » |
| Test | `database/tests/test_postgres_roles.py` (et tout test utilisant `scanner_login()`) |
| Instruction | `ALTER ROLE nl_media_scanner LOGIN PASSWORD '<aléatoire>'` dans `scanner_login()` (`test_media_scanner_role.py`) quand `NL_TEST_SCANNER_PASSWORD` est absent |
| Cluster ciblé | le PostgreSQL de la pile de développement Windows (`NL_TEST_PGHOST=postgres`) |
| Mécanisme | les rôles sont **globaux au cluster** : une base de test jetable n'isole pas les rôles ; la connexion d'administration des tests peut les modifier |
| Cause initiale | variable d'environnement non transmise (copie incomplète de la commande de 2.2.4) |
| Symptômes | diagnostic ClamAV illisible, chaîne bloquée par son contrôle préalable (2 et 3 déc.) |
| Attribution erronée | d'abord à la mémoire disponible et au démarrage de clamd |
| Rétablissement | `docker compose run --rm --no-deps -T migrate` (mot de passe repris de `.env`), redémarrage du worker, diagnostic conforme |
| Correction `649dd70` | transmission du mot de passe d'exploitation ; contrôle de connexion après les tests |
| Preuve | passage officiel : connexions intactes, ClamAV disponible, 0 échec |

Reproduction en cluster isolé : sans les variables, les vérificateurs de mot de passe de `nl_api` **et**
`nl_media_scanner` changent ; avec elles (comportement de `649dd70`), 269 tests SQL réussis, attributs,
vérificateurs (comparés par empreinte, jamais affichés), appartenances et réglages **identiques** avant et après.

### 9.2 Portée de `649dd70` : **solution B**
La correction transmet le bon mot de passe ; elle n'empêche **pas** les tests de modifier les rôles du cluster
qu'ils ciblent. Preuve : même avec les variables, `test_migration_is_idempotent_on_a_preexisting_login_role` donne
**transitoirement `CREATEDB`** au rôle `nl_media_scanner` du cluster ciblé (capturé par sondage) avant que 0008 ne le
retire. Le contrôle de connexion après les tests ne prouve pas l'absence d'altération transitoire.

### 9.3 Inventaire des opérations sur les rôles
| Origine | Opération | Condition |
|---|---|---|
| `test_postgres_roles.api_login()` | `ALTER ROLE nl_api LOGIN PASSWORD` | sans `NL_TEST_API_PASSWORD` |
| `test_media_scanner_role.scanner_login()` | `ALTER ROLE nl_media_scanner LOGIN PASSWORD` | sans `NL_TEST_SCANNER_PASSWORD` |
| `services/api/tests/api/test_media_scan.py` | `ALTER ROLE nl_media_scanner LOGIN PASSWORD` | idem |
| `test_media_scanner_role.py:377` | `ALTER ROLE nl_media_scanner CREATEDB` | **toujours** |
| chaque `build_db()` (migrations 0008, 0009, 0013) | `CREATE ROLE` si absent ; `ALTER ROLE` de normalisation ; `REVOKE` d'appartenances | **toujours** |
| `app.seed` (2.2.4, conteneur `migrate`) | `ALTER ROLE … LOGIN PASSWORD` (valeur de `.env`) | si les variables sont définies |
| tests adversariaux (S-20, S-43…) | tentatives `ALTER ROLE`, `GRANT`, `SET ROLE` **en `nl_api`** | refusées (sans effet) |

Redirection appliquée le 2026-12-06 : ces 9 scripts, `test-db.ps1` et la CI utilisent désormais un cluster jetable.
Mise à jour du 2026-12-07 : les 9 scripts sont validés sous Windows (chaîne sur `c52262c`, 1.1 sur `c6534bc` :
50 / 50, sans redémarrage ni mutation du PostgreSQL applicatif) ; `test-db.ps1` non exécuté sous Windows.
Comptes administrateurs : toutes les fixtures `db`/`build_db`/`scratch` (superutilisateur du cluster ciblé), les
tests API (`NL_TEST_ADMIN_DATABASE_URL`). Scripts Windows qui exécutent ces tests **sur le cluster de la pile** :
1.1, 1.2, 2.2.3-c, 2.2.3-d, 2.2.3-e, R3, 2.2.4, 2.2.6-a, 2.3.1. La CI utilise des conteneurs de service jetables
(isolée par construction).

### 9.4 Proposition d'isolation structurelle (non appliquée, autorisation requise)
Réutilise le mécanisme déjà éprouvé de la restauration isolée (`backup-restore-media.ps1` : `pgvector/pgvector:pg16`,
`--tmpfs`, réseau dédié, mot de passe aléatoire, vérification que la base de travail est injoignable) :
1. **Garde dans les deux `conftest.py`** : arrêt immédiat (`pytest.exit`) si le cluster ciblé ne porte pas la base
   témoin `nl_isolated_test_cluster` **ou** contient une base autre que `postgres`, `template*`, la base témoin et
   les bases de test préfixées ; aucune dérogation par variable.
2. **Scripts Windows** (9 scripts ci-dessus) : les tests SQL et API s'exécutent sur un PostgreSQL **jetable**
   (`--tmpfs`, réseau `nl-tests-<horodatage>`, mot de passe de test aléatoire, `POSTGRES_DB=nl_isolated_test_cluster`),
   jamais sur `postgres` de la pile ; Redis, RustFS et ClamAV restent ceux de la pile pour les tests qui en ont besoin.
3. **CI** : `POSTGRES_DB: nl_isolated_test_cluster` dans les conteneurs de service (même garde).
4. **Preuves** : un test de la garde (cluster contenant une base applicative ⇒ refus), et dans
   `validate-phase2.3.1.ps1` un instantané des rôles de la pile (attributs, appartenances, empreintes des
   vérificateurs, jamais affichées) **avant et après** toute la chaîne, exigé identique.
Périmètre : 2 `conftest.py`, `ci.yml`, 9 scripts Windows, 1 test ; nécessite une **nouvelle validation Windows
complète**.

### 9.5 Corrections proposées de 0013 (non appliquées, autorisation requise)
Diff dans le rapport : (a) `LOCK TABLE … IN SHARE ROW EXCLUSIVE MODE` dans la garde d'entrée ; (b) rôle préexistant
non conforme ⇒ **arrêt** `nl:role_incompatible` au lieu d'une normalisation (attributs, appartenances, et mot de
passe via `pg_authid` quand il est lisible). Testé en isolation : 5 cas refusés, transaction annulée (79 tables),
suite SQL complète **269 / 269** avec le fichier proposé.

**Stratégie pour une migration déjà appliquée sous Windows** : même identifiant de révision ; les deux changements
ne touchent que des chemins **non empruntés** sur la base Windows (tables vides et rôle absent puis conforme) : le
schéma produit est identique, aucune nouvelle migration, aucune redescente ; nouvelles installations, bases de
test, sauvegardes et `verify_head` inchangés ; preuve à apporter : `pg_dump -s` d'une installation neuve avec le
fichier corrigé identique au schéma Windows (hors jetons), puis validation Windows complète.

## 10. Risque EV-3

| Champ | Contenu |
|---|---|
| Intitulé | EV-3 — Isolation insuffisante des tests modifiant les rôles PostgreSQL |
| Cause | rôles globaux au cluster ; tests exécutés sur le cluster de la pile ; opérations `ALTER ROLE` inconditionnelles ou dépendantes de variables |
| Impact | perte de connexion du worker antivirus (constatée) ou de l'API ; attributs privilégiés transitoires sur un rôle de service ; validations faussées |
| Probabilité | élevée tant que les tests ciblent le cluster de la pile (deux occurrences les 2 et 3 décembre) |
| Mesures en place | `649dd70` (mot de passe transmis, contrôle de connexion) ; audit et reproduction en isolation |
| Mesures proposées | § 9.4 |
| Tests associés | reproduction en isolation (§ 9.1, 9.2) ; tests de garde proposés |
| **Statut** | Correction structurelle **autorisée le 2026-12-06 et livrée** (VALIDATION § 6 ter) ; testée en isolation ; validation Windows complète réussie le 2026-12-07 sur `c52262c` (VALIDATION § 6 quinquies) : **traité sur le périmètre testé** (suites privilégiées de la chaîne 1.2 → 2.3.1 et CI) ; non couvert : `validate-phase1.1.ps1`, non exécuté sous Windows |

## 11. Tests complémentaires ajoutés (exécutés en cluster isolé)

| Fichier | Tests | Résultat |
|---|---|---|
| `database/tests/test_security_definer_search_path.py` | 8 (inventaire, CREATE/TEMP, masquages, `search_path` de session, fonctions et `SET ROLE` refusés, corrigés indirects, écritures `question_objectives`, élévation par N1–N3), en connexions **réelles** `nl_api` et `nl_media_scanner` | 8 / 8 |
| `database/tests/test_assessment_numeric_contract.py` | 3 (évaluations à poids différents, bornes, cas limites) | 3 / 3 |
| Suite SQL complète, cluster isolé, mots de passe d'exploitation fournis | 269 | 269 / 269 |

Mise à jour du 2026-12-07 : ces deux fichiers ont été exécutés sous Windows, dans le cluster jetable, lors de la
validation réussie sur `c52262c` (8 / 8 et 3 / 3 ; VALIDATION § 6 quinquies).
