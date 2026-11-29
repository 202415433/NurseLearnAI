# ADR-0014 — Protection des réponses correctes et restitution des corrections

**Statut** : **proposé** (2026-11-29). Orientation acceptée sous réserve ; reste « proposé » tant que Q-M1 n'est pas
tranchée et que l'ADR n'est pas explicitement approuvé ; Q-S3 et Q-S5 sont des décisions d'avant production. Aucun rôle ni migration créé.

## Contexte

0009 accorde à `nl_api` `SELECT ON ALL TABLES` (risque R2), donc la lecture des corrigés. Une révocation de
colonnes seule serait **sans effet** face à ce droit de table.

## Décision proposée

1. `REVOKE SELECT ON TABLE answers, questions FROM nl_api` puis `GRANT SELECT` sur les seules colonnes non
   sensibles ; tests D14 sur `has_table_privilege`/`has_column_privilege`, non-régression contre un futur
   `GRANT … ON ALL TABLES`, contrôle des vues.
2. Option proposée pour 2.3.1 : **fonctions SQL contrôlées** (notation, restitution, éditorial), `search_path`
   fixé, `EXECUTE` révoqué à PUBLIC et accordé fonction par fonction, `TEMP` toujours refusé. Évolution :
   propriétaire dédié aux droits minimaux (Q-S3). Service isolé : à réexaminer avant production.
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

## Limites

Ne protège pas contre une API entièrement compromise : `nl_actor()` lit `nl.actor_id`, positionné par l'API ;
une API compromise peut déclarer un éditeur (risque A13). **R2 reste ouvert** tant que l'identité n'est pas
prouvée à la base (Q-S5). Un corrigé
communiqué peut être partagé par l'apprenant : les quiz ne sont pas certificatifs.
