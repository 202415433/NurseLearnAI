# ADR-0014 — Protection des réponses correctes et restitution des corrections

**Statut** : **approuvé** par le porteur de projet le 2026-11-29 (confirmation après intégration des onze
protections ; conformité vérifiée : PHASE2.3-DECISIONS-REMAINING § 5). Q-S3 approuvée le même jour : propriétaire
dédié `nl_assessment_owner` (§ ci-dessous). **Aucun rôle ni migration créé** à ce jour.

## Contexte

0009 accorde à `nl_api` `SELECT ON ALL TABLES` (risque R2), donc la lecture des corrigés. Une révocation de
colonnes seule serait **sans effet** face à ce droit de table.

## Décision proposée

1. `REVOKE SELECT ON TABLE answers, questions FROM nl_api` puis `GRANT SELECT` sur les seules colonnes non
   sensibles ; tests D14 sur `has_table_privilege`/`has_column_privilege`, non-régression contre un futur
   `GRANT … ON ALL TABLES`, contrôle des vues.
2. **Fonctions SQL contrôlées** (notation, restitution, éditorial), `search_path` fixé, `EXECUTE` révoqué à PUBLIC
   et accordé fonction par fonction, `TEMP` refusé, possédées par **`nl_assessment_owner`** (Q-S3 approuvée) :
   `NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS NOINHERIT`, sans mot de passe, sans
   appartenance accordée à un rôle applicatif, sans `SET ROLE` possible depuis `nl_api`, sans privilège global, sans
   `CREATE` sur les schémas applicatifs à l'exécution, sans `TEMP`, propriétaire des **seules** fonctions sensibles
   d'évaluation ; tables sous la gouvernance D14 existante (propriétaire `nl_owner`) ; droits accordés table par
   table et colonne par colonne (matrice : PHASE2.3.1-READINESS § 4.5). Tests : privilèges effectifs,
   appartenances, accès indirects, élévation. Service isolé : à réexaminer avant production.
2bis. **Accès éditorial** : les auteurs et relecteurs lisent le corrigé d'**une** version à la fois par une
   fonction qui vérifie leur permission dans la portée de l'établissement et journalise la lecture ; aucune
   fonction de lecture en masse ; `nl_api` ne retrouve jamais de droit SELECT sur les colonnes de corrigé.
   Écritures d'options uniquement par fonction (un `UPDATE … WHERE is_correct` exigerait le SELECT).
3. Présentation apprenant : schémas sans corrigé, identifiants opaques, `no-store`, erreurs uniformes, journaux
   sans corps ; `form_snapshot` sans corrigé.
4. Deux modes figés par version : **`training`** (score après notation ; justesse, explications et corrigé après
   soumission) et **`assessment`** (score après notation ; corrigé détaillé seulement à la **clôture** : quota
   imputable épuisé ou quiz réussi, les tentatives étant alors fermées).
5. Aucune notation hors tentative autorisée (anti-oracle).

## Protections exigées (réserves du 2026-11-29)

| # | Protection | Traduction technique |
|---|---|---|
| 1 | Révocation du SELECT global sur les tables sensibles | `REVOKE SELECT ON TABLE answers, questions FROM nl_api` |
| 2 | GRANT uniquement sur les colonnes non sensibles | `GRANT SELECT (colonnes listées) ON …` ; test `has_column_privilege` |
| 3 | Aucune lecture indirecte non autorisée | aucune vue, fonction ou export exposant le corrigé à `nl_api` ; tests de sous-requêtes, `RETURNING`, `row_to_json`, `COPY` |
| 4 | Aucun corrigé dans `form_snapshot` | contrainte sur le contenu jsonb |
| 5 | Fonctions SECURITY DEFINER verrouillées | propriétaire sans connexion, aucune appartenance, `ALTER FUNCTION` impossible pour `nl_api` |
| 6 | EXECUTE révoqué à PUBLIC | `REVOKE EXECUTE … FROM PUBLIC` sur chaque fonction ; `GRANT` fonction par fonction |
| 7 | `search_path` sûr et fixe | `SET search_path = pg_catalog, public` sur chaque fonction ; objets qualifiés |
| 8 | TEMP interdit | `has_database_privilege('nl_api', db, 'TEMP')` faux (vérifié en 0012) ; test |
| 9 | Aucun oracle de notation | aucune fonction ne note des réponses fournies en paramètre ; notation seulement à la clôture d'une tentative autorisée et imputée |
| 10 | Aucun accès éditorial en masse | lecture du corrigé une version à la fois, dans la portée de l'établissement |
| 11 | Journalisation des lectures éditoriales | `audit_logs` à chaque lecture (`question.key_viewed`) |

## Limites

Ne protège pas contre une API entièrement compromise : `nl_actor()` lit `nl.actor_id`, positionné par l'API ;
une API compromise peut déclarer un éditeur (risque A13). La restriction du SELECT **n'est pas** une protection
complète contre une API compromise capable d'usurper un acteur éditorial. **R2 et A13 restent ouverts** jusqu'au
futur lot de sécurité Q-S5 ; **aucune mise en production** avant leur traitement. Un corrigé
communiqué peut être partagé par l'apprenant : les quiz ne sont pas certificatifs.
