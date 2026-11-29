# Phase 2.3 — Sécurité des évaluations, protection des corrigés, rétention et risques

> **Statut : proposition** (orientations acceptées sous réserve le 2026-11-29). Complète
> [PHASE2.3-ARCHITECTURE](PHASE2.3-ARCHITECTURE.md) et [ADR-0014](adr/0014-protection-des-reponses.md)
> (proposé). **Aucun rôle, aucune migration** n'est créé à ce stade. Le projet **n'est pas prêt pour la production**.

## 1. Principes

1. Le serveur décide : accès, temps restant, validité des réponses, score, réussite, restitution.
2. Le corrigé n'existe que dans PostgreSQL ; `nl_api` ne peut pas le lire directement.
3. Toute écriture apprenant revérifie `nl_learning_access`.
4. Journaux en ajout seul (événements de tentative, retraits, décisions éditoriales).
5. Aucune donnée nominative d'évaluation hors de l'établissement de l'apprenant.

## 2. Vecteurs de fuite des réponses correctes

| Vecteur | Risque | Mesure proposée |
|---|---|---|
| JSON de l'API | champ de corrigé sérialisé par erreur | schémas distincts (`LearnerQuestion` sans corrigé) ; une requête fautive **échoue** (privilèges, § 3) au lieu de fuir ; test de contrat sur toute réponse apprenant |
| HTML rendu serveur | corrigé dans des attributs | identifiants d'options opaques ; aucune classe dérivée du corrigé avant restitution |
| Hydratation Next.js | props sérialisées dans le flux RSC | composants apprenant typés `LearnerQuestion` ; inspection e2e du HTML et du flux |
| JS client | correction locale | aucune correction côté client |
| Cache | réponse corrigée en cache partagé | `Cache-Control: no-store, private` sur toutes les routes d'évaluation |
| Messages d'erreur | erreur dépendant du corrigé | erreurs uniformes (`invalid_response`) |
| Journaux | réponses, corrigés, scores | identifiants seulement ; aucun corps de requête ; `audit_logs.details` sans corrigé |
| Points d'accès indirects | prévisualisation éditoriale, export | routes éditoriales sous `content:*` ; aucun export en 2.3 |
| Canal temporel | temps de réponse selon la justesse | l'enregistrement d'une réponse ne note pas |
| Entre tentatives (oracle) | récolte du corrigé | modes `training`/`assessment`, clôture, quota, mélange, délai (ARCHITECTURE § 7) |
| Entre apprenants | partage du corrigé | hors contrôle technique ; aucun usage certificatif |
| Sauvegardes | `pg_dump` contient le corrigé | sauvegardes protégées comme les autres données (E3-1, E3-2) ; corrigés = contenu éditorial, non personnel |

## 3. Protection SQL des corrigés (risque critique)

### 3.1 État actuel vérifié

| Mécanisme | Constat |
|---|---|
| SELECT de **table** | 0009 : `GRANT SELECT ON ALL TABLES IN SCHEMA public TO nl_api` ⇒ `nl_api` lit `answers.is_correct`, `match_key`, `correct_order`, `feedback_i18n`, `questions.explanation_i18n` |
| SELECT de **colonne** | aucun ; **une révocation de colonne n'a aucun effet tant que le droit de table existe** (PostgreSQL vérifie d'abord le droit de table) |
| Privilèges hérités | `nl_api` est `NOINHERIT`, membre d'aucun rôle ; `nl_owner` inaccessible (`SET ROLE` refusé, testé dans `test_postgres_roles.py`) ; PUBLIC n'a pas de droit sur les tables |
| Privilèges par défaut | aucun `ALTER DEFAULT PRIVILEGES` : les nouvelles tables n'héritent pas automatiquement du droit — mais toute migration future qui réexécuterait `GRANT SELECT ON ALL TABLES` **rétablirait** l'accès |
| Vues | une seule (`media_usage_totals`) ; une vue s'exécute avec les droits de son propriétaire : une vue future exposant le corrigé et lisible par `nl_api` serait une fuite |
| Fonctions SECURITY DEFINER | s'exécutent avec les droits de `nl_owner` ; toute fonction exécutable par `nl_api` qui renvoie le corrigé est un chemin de fuite ; l'identité de l'acteur vient de `nl_actor()`, **déclarée par l'API elle-même** |
| Instantanés | `form_snapshot` sans corrigé (DATA-MODEL § 3.2) ; aucun instantané interne de notation |
| Journaux, exports | aucun export ; journaux par identifiants |
| Sauvegardes | lisent toute la base (rôle de sauvegarde) : hors de portée de `nl_api` |

### 3.2 Mesure de base (commune aux trois options)

1. `REVOKE SELECT ON TABLE answers, questions FROM nl_api;` puis `GRANT SELECT (colonnes non sensibles) ON …
   TO nl_api;` — révocation **de table**, pas seulement de colonnes.
2. Test D14 : `has_column_privilege('nl_api', 'answers', 'is_correct', 'SELECT')` **faux** pour chaque colonne de
   corrigé ; `has_table_privilege('nl_api', 'answers', 'SELECT')` **faux** ; test de non-régression qui échoue si
   une migration rétablit un droit de table.
3. Règle de revue : aucune vue lisible par `nl_api` ne référence une colonne de corrigé (test qui parcourt
   `pg_views`/`pg_depend`).
4. Inventaire SECURITY DEFINER étendu : seules les fonctions de notation, de restitution et éditoriales lisent le
   corrigé ; chacune vérifie ses conditions.
5. Notation : **aucune** fonction n'accepte des réponses en paramètre pour les noter ; la notation ne lit que les
   réponses **enregistrées** d'une tentative `in_progress` dont l'accès est valide, puis la clôt. Il est donc
   impossible de noter « à blanc » hors d'une tentative autorisée.
6. Aucun élargissement de permission : `nl_api` reçoit uniquement `EXECUTE` sur les nouvelles fonctions et des
   écritures colonne par colonne sur les brouillons éditoriaux.

### 3.3 Comparaison des options

| | 1. Fonctions SQL contrôlées (SECURITY DEFINER, propriétaire `nl_owner`) | 2. Identité PostgreSQL dédiée à la notation (propriétaire des fonctions, `NOLOGIN`, SELECT sur le corrigé uniquement) | 3. Service de notation isolé (processus et connexion distincts) |
|---|---|---|---|
| Lecture directe du corrigé par `nl_api` | empêchée | empêchée | empêchée |
| Notation hors tentative autorisée | empêchée (§ 3.2-5) | empêchée | empêchée |
| API compromise | peut déclarer un autre acteur (`nl_actor()`) et appeler les fonctions éditoriales ⇒ **lecture possible** via ces fonctions | même limite (la confiance dans `nl_actor()` est identique) | ne lit le corrigé que si le service le lui renvoie ; le service doit authentifier lui-même l'utilisateur pour être plus fort |
| Rayon d'action d'un défaut dans une fonction | grand (droits de `nl_owner`) | **réduit** (droits minimaux du rôle) | réduit |
| Impact D14 | aucun rôle nouveau ; inventaire étendu | **un rôle de plus** ; inventaire et tests de rôles étendus | rôle + service + secret supplémentaires |
| Impact R2 | réduction partielle (corrigé retiré) | idem, un peu mieux | idem ; R2 inchangé pour les autres tables |
| Coût | faible | modéré | élevé : nouveau conteneur (mémoire du poste, L8), réseau, latence, surveillance, duplication d'authentification |
| Recommandation | **retenue pour 2.3.1** | évolution souhaitable (décision **Q-S3**) | réexaminer avant la production (audit externe) |

Limite honnête : aucune des options 1 ou 2 ne protège le corrigé contre une API **entièrement compromise**,
puisque l'API déclare l'acteur. Elles protègent contre les erreurs de sérialisation, les requêtes fautives, les
vues et les fuites accidentelles, ce qui est l'objectif de 2.3 ; le risque résiduel est inscrit (A13).

## 4. Autres mesures

- **Manipulation du score** : le client n'envoie que des réponses ; champs `score`, `passed`, `points` rejetés
  (`extra="forbid"`) ; colonnes de résultat écrites par la seule fonction de notation.
- **Concurrence** : index unique partiel ; `SELECT … FOR UPDATE` ; `client_request_id` et `submit_request_id`.
- **Rejeu** : CSRF existant ; idempotence ; tentative close ⇒ `attempt_closed`.
- **Injection** : requêtes paramétrées ; contenus i18n rendus comme texte.
- **Disponibilité** : PostgreSQL indisponible ⇒ 503 sans état partiel ; Redis indisponible ⇒ **fail-closed** (503)
  pour les opérations protégées par la limitation de débit, aucune modification de la politique Redis ; secours à
  démontrer (Q-S2, DECISIONS-REMAINING § 2.2).
- **Isolation** : filtre par établissement de l'inscription ; tests inter-établissements.
- **Secrets** : aucun nouveau secret en 2.3.

## 5. Dépôt public

Le dépôt est **public**. Les documents de la Phase 2.3 ne contiennent ni secret, ni identifiant réel, ni adresse
d'hôte, ni donnée personnelle, ni corrigé clinique réel. Les noms de rôles PostgreSQL et la structure des
privilèges sont déjà publics dans les migrations ; leur description n'ajoute pas d'exposition.

## 6. Rétention et intégrité de l'historique

| Mécanisme | Effet | Quand l'utiliser |
|---|---|---|
| **Restriction de suppression** (`ON DELETE RESTRICT`) | aucune suppression physique en cascade d'un compte, d'un quiz, d'une tentative ou d'une compétence ayant un historique | **toujours** sur l'historique d'évaluation |
| **Désactivation du compte** (`users.status = 'deactivated'`, existant) | connexion impossible ; historique conservé, toujours nominatif | demande de fermeture de compte, départ |
| **Pseudonymisation** (`users.status = 'anonymized'`, `deleted_at`, identifiants directs effacés, identifiant interne conservé) | historique conservé, réidentification impossible sans données externes ; reste une donnée personnelle au sens de nombreuses lois | fin de la durée de conservation nominative, si une conservation statistique ou légale reste justifiée |
| **Anonymisation** (rupture du lien avec la personne, agrégats seulement) | ne relève plus des données personnelles si elle est irréversible | lorsque juridiquement appropriée, après validation |
| **Conservation légale** | durée minimale imposée par un texte (ex. établissement d'enseignement) | selon la juridiction et l'établissement, **à établir juridiquement** |
| **Gel juridique** (*legal hold*, modèle existant sur `media_assets`) | suspend pseudonymisation et anonymisation tant qu'un litige ou une enquête l'exige | sur décision motivée, tracée |

Politique proposée (décision **Q-R1**, en attente) : durées **configurables par juridiction** (et le cas échéant
par établissement), **aucune durée universelle**, **aucune conservation indéfinie** présentée comme une
exigence ; tâche future de pseudonymisation puis d'anonymisation respectant le gel juridique ; **validation
juridique obligatoire avant la production** (AIPD, R1). Aucune suppression de données n'est effectuée en 2.3.

## 7. Registre des risques

### 7.1 Risques existants (inchangés, reportés)

| Id | Risque (libellé des registres 2.2.3-e et 2.2.4) | État / lien avec 2.3 |
|---|---|---|
| R1 | Migrations exécutées avec des privilèges élevés | conservé ; les migrations 2.3 suivront le même mode |
| R2 | Lecture large des tables par l'API | conservé — **aggravé** par les corrigés : ADR-0014 propose le retrait des colonnes de corrigé (réduction partielle de R2) |
| R3-1 | L'API peut remplacer ou supprimer tout objet de quarantaine | conservé (médias des questions = même chaîne) |
| R3-2 | Le worker peut modifier ou supprimer des objets sains | conservé |
| R3-3 | Clé racine RustFS dans `.env` local | conservé |
| R3-4 | Compatibilité RustFS à revérifier à chaque version | conservé |
| D3-2 | Diffusion en `nl_api` (lecture large) | conservé |
| D3-4 | Pas de nouvelle analyse périodique des médias sains | conservé |
| D3-5 | Limite par adresse partagée API/diffusion | conservé ; s'applique aussi aux routes d'évaluation |
| D3-7 | Intégrité par métadonnée seulement | réduit, conservé |
| E2-1 | Octets en tampon livrés après une révocation | accepté, documenté |
| E3-1 | Sauvegarde lit la quarantaine avec `nl-media-scanner` | conservé |
| E3-2 | Clé de sauvegarde dans `.env` local ; aucune copie hors site | conservé |
| E3-3 | Cohérence globale des sauvegardes | **ouvert** ; les tentatives ajoutent un écrivain applicatif de plus |
| E3-4 | Comptes de test `e2e-*@example.test` conservés en développement | conservé ; 2.3 ajoutera des comptes fictifs du même type |
| L6 | Dépendance à la publication des signatures ClamAV | conservé, politique inchangée |
| L7 | Nouveaux téléversements pendant une péremption | conservé |
| L8 | Mémoire du poste Windows de validation | conservé ; l'exception mémoire du 9e passage **n'est pas** une règle |
| L9 | Journal Docker de clamd tronqué | **résolu** (28/11), inchangé |
| L10 | Audit des anciens journaux clamd | conservé |
| L11 | Anomalie persistante réécrite dans l'audit | conservé |
| D9 | MFA des relecteurs et administrateurs absente | conservé — bloque toute publication réelle |
| D10 | Validation médicale indépendante absente | conservé — bloque toute publication réelle |
| AUD | Audit de sécurité externe non réalisé | conservé — exigé avant la production |

### 7.2 Nouveaux risques (Phase 2.3) — A1 à A11 inchangés, A12 à A18 ajoutés

| Id | Risque | Probabilité | Impact | Classe | Atténuation | Test |
|---|---|---|---|---|---|---|
| A1 | Fuite des réponses correctes avant soumission | moyenne | élevé | **critique** | ADR-0014 : retrait du SELECT de table puis privilèges de colonne, schémas distincts, `no-store`, inspection HTML/RSC | T-06, T-07, T-31 |
| A2 | Manipulation des résultats (score client, écriture directe) | moyenne | élevé | **critique** | notation SQL exclusive ; schémas stricts ; privilèges | T-08, T-09 |
| A3 | Tentatives concurrentes / double soumission | moyenne | moyen | élevé | index partiel, verrou, idempotence | T-10, T-11 |
| A4 | Incohérence de versions (quiz modifié après publication, tentative sur version non citée) | faible | élevé | élevé | versions immuables, gardes, `form_snapshot` | T-03, T-19, T-20 |
| A5 | Biais de notation (règle QCM, arrondi, traduction inéquitable FR/EN) | moyenne | moyen | élevé | règles explicites figées, arithmétique exacte, relecture de traduction, indicateurs FR/EN comparés (Phase 4) | T-23, T-32 |
| A6 | Attribution abusive de compétences (quiz → « compétent ») | moyenne | élevé | **critique** | ADR-0015 ; plafond `theory_proficient` ; libellés ; déclencheur | T-25 |
| A7 | Contenu clinique incorrect (corrigé ou explication erronés) | moyenne | élevé | **critique** | relecture qualifiée indépendante, D9/D10, sources vérifiées, retrait de sécurité ; aucune publication médicale en 2.3 | T-30, T-33 |
| A8 | Exposition des données pédagogiques individuelles | moyenne | élevé | **critique** | isolation par établissement, permission `assessment:view_results`, agrégats sans petits effectifs (seuil ≥ 5 proposé), rétention à définir (AIPD) | T-21, T-22 |
| A9 | Récolte du corrigé entre tentatives | élevée | moyen | élevé | modes `training`/`assessment`, clôture, quota, mélange, délai | T-34, T-50, T-51 |
| A10 | Contournement du temps (horloge client) | moyenne | faible (pas d'usage certificatif) | moyen | échéance serveur uniquement | T-12, T-13 |
| A11 | Suppression en cascade de l'historique (`ON DELETE CASCADE` sur `exam_attempts`) | faible | élevé | élevé | passage en RESTRICT par migration additive ; désactivation et pseudonymisation au lieu de suppression (§ 6) | T-35, T-62, T-63 |
| A12 | Moteur de notation utilisé comme oracle (soumissions répétées pour déduire le corrigé) | moyenne | moyen | élevé | aucune notation hors tentative ; score global seul avant clôture en mode `assessment` ; quota imputable ; délai | T-50, T-51, T-52 |
| A13 | API compromise lisant le corrigé via les fonctions éditoriales (`nl_actor()` déclaré par l'API) | faible | élevé | élevé | options 2 puis 3 (§ 3.3) ; preuve de l'acteur auprès de la base (Q-S5) ; audit externe ; journalisation des lectures éditoriales ; R2 reste ouvert tant que l'identité est déclarée | T-56 (documentaire) |
| A14 | Rétablissement involontaire du droit de table (`GRANT SELECT ON ALL TABLES` dans une migration future) | moyenne | élevé | élevé | test D14 de non-régression sur les privilèges de colonne | T-53, T-54 |
| A15 | Contournement du quota par annulation | moyenne | moyen | élevé | quota consommé dès la création ; motifs non imputables réservés au système et aux gestionnaires, tracés | T-45 à T-49 |
| A16 | Utilisation future d'un résultat affecté par un retrait de sécurité | moyenne | moyen | élevé | signal « non fiable » dérivé ; exclusion des preuves de compétence | T-57, T-58 |
| A17 | Confusion entre progression (`student:view_progress`) et résultats (`assessment:view_results`) | moyenne | moyen | moyen | périmètres distincts documentés et testés | T-59, T-60 |
| A18 | Conservation excessive ou effacement inapproprié des données d'évaluation | moyenne | élevé | élevé | politique par juridiction, validation juridique, gel juridique, RESTRICT | T-62, T-63, T-64 |

Risques propres au sous-lot éditorial 2.2.6-a : W1 à W8, [PHASE2.2.6A-PLAN § 6](PHASE2.2.6A-PLAN.md).
Audit détaillé des privilèges : [PHASE2.3.1-READINESS § 2 et § 4](PHASE2.3.1-READINESS.md).

Aucune déclaration de préparation à la production.
