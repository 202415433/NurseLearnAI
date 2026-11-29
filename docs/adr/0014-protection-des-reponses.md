# ADR-0014 — Protection des réponses correctes et restitution des corrections

**Statut** : **proposé** (2026-11-29). Orientation acceptée sous réserve ; reste « proposé » tant que Q-S3 et
Q-M1 ne sont pas approuvées. Aucun rôle ni migration créé.

## Contexte

0009 accorde à `nl_api` `SELECT ON ALL TABLES` (risque R2), donc la lecture des corrigés. Une révocation de
colonnes seule serait **sans effet** face à ce droit de table.

## Décision proposée

1. `REVOKE SELECT ON TABLE answers, questions FROM nl_api` puis `GRANT SELECT` sur les seules colonnes non
   sensibles ; tests D14 sur `has_table_privilege`/`has_column_privilege`, non-régression contre un futur
   `GRANT … ON ALL TABLES`, contrôle des vues.
2. Option retenue pour 2.3.1 : **fonctions SQL contrôlées** (notation, restitution, éditorial). Évolution
   proposée : propriétaire dédié aux droits minimaux (Q-S3). Service isolé : à réexaminer avant production.
3. Présentation apprenant : schémas sans corrigé, identifiants opaques, `no-store`, erreurs uniformes, journaux
   sans corps ; `form_snapshot` sans corrigé.
4. Deux modes figés par version : **`training`** (score après notation ; justesse, explications et corrigé après
   soumission) et **`assessment`** (score après notation ; corrigé détaillé seulement à la **clôture** : quota
   imputable épuisé ou quiz réussi, les tentatives étant alors fermées).
5. Aucune notation hors tentative autorisée (anti-oracle).

## Limites

Ne protège pas contre une API entièrement compromise (acteur déclaré par l'API) — risque A13. Un corrigé
communiqué peut être partagé par l'apprenant : les quiz ne sont pas certificatifs.
