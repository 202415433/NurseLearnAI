# ADR-0013 — Tentatives et notation déterministe côté serveur

**Statut** : **proposé** (2026-11-29). Q-P1 à Q-P4 et Q-A1 **tranchées** le 2026-11-29 ; l'ADR reste « proposé »
tant que Q-A2 et Q-D3 ne sont pas approuvées. Aucune mise en œuvre.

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
   - arithmétique entière exacte (unité 1/84 000 de point, ≤ 8 éléments gauches) ; réussite par comparaison
     exacte avant arrondi ; affichage tronqué à deux décimales (Q-P4) ; seuil 80 % par défaut, non
     réglementaire (Q-P1).
6. Temps, expiration et score décidés par le serveur ; durée maximale désactivée par défaut.

## Points ouverts

Q-A2 (notation des tentatives expirées), Q-D3.

## Conséquences

L'API ne calcule aucun score ; tests de concurrence à deux connexions et tests de propriétés obligatoires.
