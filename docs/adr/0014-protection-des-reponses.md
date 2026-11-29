# ADR-0014 — Protection des réponses correctes et restitution des corrections

**Statut** : **proposé** (2026-11-29). Aucune mise en œuvre.

## Contexte

`nl_api` a SELECT sur toutes les tables (0009, risque R2), donc sur `answers.is_correct`, `match_key`,
`correct_order`, `feedback_i18n` et `questions.explanation_i18n`. Une erreur de sérialisation suffirait à
divulguer un corrigé.

## Décision proposée

1. Retirer à `nl_api` le SELECT sur les colonnes de corrigé (privilèges de colonne) ; les vues éditoriales y
   accèdent par fonctions contrôlées (`content:*`).
2. Présentation apprenant par schémas distincts sans corrigé, identifiants d'options opaques,
   `Cache-Control: no-store`, erreurs uniformes, journaux sans corps.
3. Restitution par fonction SECURITY DEFINER après notation, selon `feedback_policy` figée :
   `immediate_after_submit`, `after_pass`, `after_final_attempt`, `score_only`.
4. Tests de non-fuite sur JSON, HTML, flux RSC et cache.

## Conséquences

Réduction partielle de R2 ; l'éditorial et la prévisualisation passent par des fonctions dédiées.
