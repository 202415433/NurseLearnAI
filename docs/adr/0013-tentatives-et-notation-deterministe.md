# ADR-0013 — Tentatives et notation déterministe côté serveur

**Statut** : **approuvé sous réserve** par le porteur de projet le 2026-11-29. Réserves exigées : correction
mathématique, intégration de Q-A2, Q-V1 et Q-M1, bornes numériques, courses concurrentes, idempotence. Elles sont
**intégrées dans la présente révision** ; l'approbation devient définitive lorsque le porteur confirme cette
intégration. Aucune mise en œuvre à ce jour.

## Contexte

`exam_attempts` / `attempt_responses` (Phase 1, vides) n'ont ni inscription, ni édition, ni version de quiz, ni
idempotence, ni garde de transition ; leurs cascades détruiraient l'historique.

## Décision

1. Réutiliser `exam_attempts` et `attempt_responses` (colonnes ajoutées, clés en RESTRICT) ; journal
   `attempt_status_events` en ajout seul.
2. États : `in_progress`, `submitted`, `graded`, `expired`, `voided` (« annulée », Q-A1).
3. Une seule tentative `in_progress` par (inscription, version de quiz) (index unique partiel) ; reprise tant
   qu'elle est valide ; soumission définitive.
4. **Quota** : 3 par défaut, configurable et figé ; une tentative compte **dès sa création** ; seules les
   annulations pour sécurité (Q-V1), suspension/révocation ou incident technique confirmé (décision tracée d'un
   gestionnaire) sont non imputables ; l'apprenant ne peut déclencher aucun motif non imputable.
5. **Q-M1** : un quiz `required` est obligatoirement en mode `assessment` ; règle imposée en base.
6. **Notation** par fonction SQL SECURITY DEFINER uniquement, sur les réponses **enregistrées** d'une tentative
   autorisée ; aucune fonction n'accepte de réponses en paramètre pour les noter (pas d'oracle) :
   - QCU, Vrai/Faux : tout ou rien ;
   - QCM : ensemble choisi **exactement** égal à l'ensemble attendu, sans pénalité ni crédit partiel (Q-P2) ;
   - Association : proportionnelle aux paires correctes, plafonnée, doublons et éléments invalides refusés (Q-P3).
7. **Expiration (Q-A2)** : horloge **serveur** ; à l'échéance, réponses verrouillées ; réponses enregistrées avant
   l'échéance notées, absentes = 0, tardives refusées ; quota consommé ; événements `expired` puis `graded` ;
   idempotente. Une panne technique confirmée est traitée séparément (annulation non imputable).
8. **Retrait de sécurité (Q-V1)** : questions retirées exclues des nouvelles tentatives ; dans une tentative en
   cours, leurs points sont retirés du numérateur **et** du dénominateur ; si le nombre de questions valides devient
   inférieur à `min_valid_questions` (défaut `min(5, nombre de questions)`, figé) ou si un objectif essentiel n'est
   plus couvert (Q-V1b), la tentative est annulée sans consommation du quota ; dénominateur nul ⇒ annulation,
   jamais de réussite.

## Unités et formule de réussite

| Grandeur | Définition | Type et bornes |
|---|---|---|
| `p` | points d'une question en **centièmes** (`quiz_questions.points` × 100) | entier, 1 ≤ `p` ≤ 999 999 (`numeric(6,2)`) |
| `n` | nombre d'éléments notés : 1 pour QCU, QCM, Vrai/Faux ; nombre d'éléments gauches pour l'association | entier, 1 ≤ `n` ≤ 8 |
| `k` | éléments corrects : 0 ou 1 (QCU, QCM, V/F) ; paires correctes (association) | entier, 0 ≤ `k` ≤ `n` |
| Unité interne | 1/84 000 de point (centième × 840 ; 840 = PPCM de 1 à 8) | — |
| Score d'une question | `p × (840 / n) × k` | **bigint** ; `840 / n` est une **division entière exacte** (n divise 840) |
| Maximum d'une question | `p × 840` | bigint |
| `score_units`, `max_units` | sommes sur les questions **non neutralisées** | bigint |
| `s` | seuil en **centièmes de pour cent** : 80,00 % ⇒ `s` = 8 000 | entier, 1 ≤ `s` ≤ 10 000 (0 % interdit) |

**Réussite** : `max_units > 0` **et** `score_units × 10 000 ≥ s × max_units`.

Justification : `score_units / max_units × 100 ≥ s / 100` ⇔ `score_units × 10 000 ≥ s × max_units` (les deux
membres sont des entiers ; aucune approximation). La révision précédente comparait `score_units × 100`, ce qui
était **faux** avec `s` exprimé en centièmes de pour cent ; elle est corrigée ici.

Les conversions en unités utilisent une division entière **exacte** (`840 / n`) ; aucune division approchée n'intervient
dans la décision de réussite.

**Affichage seulement** (après décision) :
- pourcentage en centièmes de point de pourcentage : `floor(score_units × 10 000 / max_units)`, affiché avec deux
  décimales (troncature) ; pour un échec, `score_units × 10 000 < s × max_units` implique une valeur affichée
  ≤ `s − 1`, donc **strictement inférieure au seuil** ; pour une réussite, la valeur affichée est ≥ `s` ;
- points : `floor(score_units × 100 / 84 000)` centièmes, affichés avec deux décimales.

### Bornes et types

| Vérification | Résultat |
|---|---|
| Plus grand score d'une question | 999 999 × 840 = 839 999 160 (< 2³¹, mais `p × 840 × 8` dépasse 2³¹ : **toutes les multiplications sont faites en `bigint`**, conversion explicite avant multiplication ; constaté : `999999*840*8` en `integer` ⇒ « integer out of range ») |
| Nombre de questions par version | plafond proposé : **200** (contrainte) |
| `max_units` maximal | 200 × 839 999 160 ≈ 1,68 × 10¹¹ |
| Produits de la comparaison | `score_units × 10 000` et `s × max_units` ≤ 1,68 × 10¹⁵ < 9,22 × 10¹⁸ (`bigint`) : **aucun dépassement** |
| Dénominateur nul | `max_units = 0` (toutes neutralisées) ⇒ tentative annulée, jamais réussie ; aucune division effectuée |
| Seuil 0 % | interdit (`s ≥ 1`), sinon toute tentative, même vide, réussirait |
| Seuil 100 % | `s = 10 000` ⇒ réussite si et seulement si `score_units = max_units` |
| Égalité exacte | réussite (`≥`) |
| Une unité de moins | échec ; une unité de plus : réussite |
| Troncature | 79,996 % ⇒ 79,99 % (échec affiché sous le seuil) ; 80,00 % exact ⇒ 80,00 % (réussite) |

Exemple : association de 3 éléments, 1,00 point, 1 paire correcte ⇒ `100 × 280 × 1` = 28 000 unités sur 84 000
(0,333… point), affiché « 0,33 ».

Vérification empirique (base jetable PostgreSQL 16, 2026-11-29) : 200 000 cas aléatoires (`n` de 1 à 8, `p` et `s`
aléatoires) ; **0 écart** entre la formule entière et le calcul rationnel exact, **0 écart** entre la décision et
l'affichage tronqué.

## Courses concurrentes et idempotence

Toutes les opérations sur une tentative passent par une fonction qui prend `SELECT … FOR UPDATE` sur la ligne de la
tentative, puis lit l'heure avec `clock_timestamp()` **après** l'obtention du verrou (et non `now()`, figé au début
de la transaction).

| Course | Règle |
|---|---|
| Enregistrement d'une réponse contre l'échéance | sous verrou : si `clock_timestamp() ≥ expires_at`, la fonction exécute d'abord l'expiration puis refuse la réponse (`attempt_expired`) ; sinon la réponse est écrite avec `answered_at` serveur |
| Soumission contre l'échéance | même règle : avant l'échéance ⇒ `submitted` puis `graded` ; à partir de l'échéance ⇒ `expired` puis `graded`, la soumission est refusée mais le résultat est renvoyé |
| Soumission contre enregistrement | sérialisés par le verrou ; l'enregistrement arrivé après la soumission est refusé (`attempt_closed`) |
| Double soumission | même `submit_request_id` ⇒ même résultat ; clé différente sur une tentative close ⇒ refus ; jamais deux résultats |
| Deux créations simultanées | index unique partiel ⇒ une seule tentative en cours ; même `client_request_id` ⇒ même tentative |
| Balayage d'expiration | `FOR UPDATE SKIP LOCKED` ; transition idempotente (aucun effet si déjà close) |
| Retrait de sécurité pendant une soumission | verrou de la tentative ; la neutralisation s'applique avant la notation si elle obtient le verrou en premier, sinon la tentative notée reste immuable et sera signalée « non fiable » |

## Tests exigés

Tests de propriétés (générateurs maison, sans nouvelle dépendance) : score ∈ [0, max] ; indépendance à l'ordre et au
mélange ; déterminisme par rejeu ; cohérence décision/affichage ; égalité au seuil. Tests aux limites : `p` = 1 et
999 999 ; `n` = 1 à 8 ; `k` = 0 et `n` ; 1 et 200 questions ; `s` = 1, 8 000, 10 000 ; égalité, ±1 unité ;
`max_units = 0`. Tests de concurrence à deux connexions pour chaque course ci-dessus.

## Conséquences

L'API ne calcule aucun score. Points ouverts liés : Q-V1b, Q-V2, Q-S2 (voir
[PHASE2.3-DECISIONS-REMAINING](../PHASE2.3-DECISIONS-REMAINING.md)).
