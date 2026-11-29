# ADR-0013 — Tentatives et notation déterministe côté serveur

**Statut** : **proposé** (2026-11-29). Q-P1 à Q-P4 et Q-A1 **tranchées** le 2026-11-29 ; l'ADR reste « proposé »
tant que Q-A2, Q-V1, Q-D3 et Q-M1 ne sont pas approuvées et que l'ADR n'est pas explicitement approuvé. Aucune mise en œuvre.

## Contexte

`exam_attempts` / `attempt_responses` (Phase 1) n'ont ni inscription, ni édition, ni version de quiz, ni
idempotence, ni garde de transition ; leurs cascades détruiraient l'historique.

## Décision proposée

1. Réutiliser `exam_attempts` et `attempt_responses` (colonnes ajoutées, clés en RESTRICT) ; journal
   `attempt_status_events` en ajout seul.
2. États : `in_progress`, `submitted`, `graded`, `expired`, `voided` (« annulée », Q-A1).
3. Une seule tentative `in_progress` par (inscription, version de quiz) ; reprise tant qu'elle est valide ;
   soumission définitive, verrouillée, idempotente.
4. **Quota** : 3 par défaut ; une tentative compte **dès sa création** ; seules les annulations pour sécurité,
   suspension/révocation ou incident technique confirmé (décision tracée d'un gestionnaire) sont non imputables ;
   l'apprenant ne peut déclencher aucun motif non imputable.
5. **Notation** par fonction SQL SECURITY DEFINER uniquement, sur les réponses enregistrées d'une tentative
   autorisée (aucune notation « à blanc ») :
   - QCU, Vrai/Faux : tout ou rien ; QCM : ensemble choisi **exactement** égal à l'ensemble attendu, sans
     pénalité ni crédit partiel (Q-P2) ;
   - Association : `points × bonnes paires / éléments gauches`, plafonné, doublons et éléments invalides refusés
     (Q-P3) ;
   - arithmétique entière exacte, seuil 80 % par défaut non réglementaire (Q-P1), affichage tronqué à deux
     décimales (Q-P4) — détail au § « Fractions de points » ci-dessous.
6. Temps, expiration et score décidés par le serveur ; durée maximale désactivée par défaut.

## Fractions de points (association)

Une association à `n` éléments gauches rapporte `points × bonnes / n`, valeur souvent non décimale finie (1/3,
2/7). Aucune division n'est effectuée :

1. Les points d'une question sont des centièmes entiers (`numeric(6,2)` × 100).
2. `n` ≤ 8, donc `n` divise 840 (PPCM de 1 à 8). Unité interne : 1/84 000 de point.
3. Score d'une question en unités : `centièmes × 840 × bonnes / n` — **entier exact** ; QCU, QCM, Vrai/Faux : `n = 1`.
4. `score_units` et `max_units` sont des sommes d'entiers (`bigint`).
5. Réussite : `score_units × 100 ≥ seuil_en_centièmes × max_units`, comparaison **entière**, avant tout arrondi.
6. Affichage seulement : points = `score_units / 84 000` et pourcentage = `score_units × 100 / max_units`,
   **tronqués** à deux décimales ; un échec ne peut pas s'afficher égal au seuil (79,996 % → 79,99 %).

Exemple : question de 1,00 point, 1 paire correcte sur 3 → 100 × 840 × 1 / 3 = 28 000 unités (0,3333… point),
affiché « 0,33 » ; aucune erreur d'arrondi n'atteint la décision de réussite.

## Points ouverts

Q-A2 (notation des tentatives expirées), Q-V1 (retrait en cours de tentative), Q-D3, Q-M1 ; voir
[PHASE2.3-DECISIONS-REMAINING](../PHASE2.3-DECISIONS-REMAINING.md).

## Conséquences

L'API ne calcule aucun score ; tests de concurrence à deux connexions et tests de propriétés obligatoires.
