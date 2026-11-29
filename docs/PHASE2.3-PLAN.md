# Phase 2.3 — Plan détaillé des évaluations pédagogiques

> **Statut : plan proposé (2.3.0, documentaire).** Aucun code, aucune migration, aucune dépendance modifiée.
> Base : `main` `acc47ac` (Phase 2.2.4 fusionnée, CI 8/8). Documents :
> [ARCHITECTURE](PHASE2.3-ARCHITECTURE.md) · [DATA-MODEL](PHASE2.3-DATA-MODEL.md) ·
> [API-CONTRACTS](PHASE2.3-API-CONTRACTS.md) · [TEST-PLAN](PHASE2.3-TEST-PLAN.md) ·
> [SECURITY](PHASE2.3-SECURITY.md) · [UX](PHASE2.3-UX.md) · ADR [0012](adr/0012-versionnement-des-evaluations.md),
> [0013](adr/0013-tentatives-et-notation-deterministe.md), [0014](adr/0014-protection-des-reponses.md),
> [0015](adr/0015-competences-evaluees.md) (**proposés**).

Hors périmètre : tuteur IA, notation par IA, examens cliniques certificatifs, certification professionnelle,
paiement, abonnement, publication médicale réelle, examens chronométrés (Phase 4), réponse courte (si Q-F1
approuvée), répétition espacée (Phase 3).

## 1. Découpage

Adaptation à la feuille de route : la roadmap prévoit en Phase 2 « quiz (4 formats), progression » ; le lot
2.3 est découpé comme demandé, avec une **réserve** : 2.3.3 (interface éditoriale) étend l'espace
`edition/` livré partiellement par 2.2.6, et la structure PAB (2.2.7) n'est **pas** un prérequis car 2.3
n'utilise que des contenus fictifs non médicaux.

| Sous-lot | Objectifs | Dépendances | Livrables | Risques | Tests | Critères d'acceptation | GO/NO-GO |
|---|---|---|---|---|---|---|---|
| **2.3.0** Architecture | audit, modèle, contrats, risques, ADR proposés | 2.2.4 fusionnée | 7 documents + ADR 0012–0015 | décisions non tranchées | relecture | décisions Q-* tranchées ; ADR approuvés ou amendés | GO 2.3.1 si ADR-0012/0013/0014 approuvés et Q-F1, Q-P1, Q-P2, Q-D3 tranchées |
| **2.3.1** Modèle SQL et invariants | migration additive 0013 : colonnes, 4 tables, gardes, privilèges de colonne, fonctions de tentative/notation (squelette SQL testé) | 2.3.0 GO | migration + `database/tests` | réécriture accidentelle d'historique ; R2 | T-03, T-05, T-07, T-09–T-11, T-19, T-20, T-23, T-25, T-35, T-38, T-40, T-41 ; Alembic up/down/up | 8/8 CI ; inventaire D14 à jour ; aucune modification de 0001–0012 | NO-GO si un invariant n'est pas garanti en SQL |
| **2.3.2** API tentatives et notation | routes apprenant, idempotence, restitution, notation SQL finalisée | 2.3.1 | routes + tests API + propriétés | fuite de corrigé, concurrence | T-01–T-18, T-21, T-22, T-26–T-29, T-34, T-36, T-37, T-43, T-44 | aucune clé interdite dans les réponses ; double soumission = 1 résultat | NO-GO sur toute fuite |
| **2.3.3** Interface éditoriale | banque, éditeur, relecture, versions de quiz, rattachement, retrait | 2.3.1, routes éditoriales, 2.2.6 | pages `edition/…` | auto-relecture ; publication médicale | T-32, T-33, T-36 ; axe | auteur ≠ relecteur démontré ; contenus fictifs seuls | NO-GO sans D9/D10 pour tout contenu réel (non concerné en 2.3) |
| **2.3.4** Interface apprenant | liste, conditions, question, revue, résultat, historique | 2.3.2 | pages `apprendre/…` | fuite par hydratation ; accessibilité | T-14, T-30, T-31, T-39, T-42 ; Playwright + axe FR/EN | WCAG 2.2 AA automatisé + revue clavier/lecteur d'écran | NO-GO si violation axe ou fuite RSC |
| **2.3.5** Compétences et progression | complétion avec quiz obligatoires ; preuves théoriques ; vues établissement | 2.3.2, 2.3.4 | fonctions SQL, routes, vues | attribution abusive ; données individuelles | T-24, T-25, T-40, T-22 | non-rétroactivité prouvée ; plafond `theory_proficient` | NO-GO si un quiz peut produire `verified_in_practice` |
| **2.3.6** Validation complète | `scripts/validate-phase2.3.ps1`, passage Windows complet, rapport | 2.3.1–2.3.5 | script + `VALIDATION-PHASE2.3.md` | mémoire (L8), ClamAV (L6) | matrice complète + `validate-phase2.2.4` intégral (dont `sauvegarde_worker_arrete_non_redemarre`) | passage complet propre, sans exception mémoire | GO fusion seulement sur autorisation |

## 2. Décisions nécessitant votre approbation

| Id | Question | Proposition |
|---|---|---|
| Q-F1 | 4e format : réponse courte (officielle F3.1) ou association (demandée) ? | Association ; réponse courte en Phase 4 avec correction manuelle ; mettre à jour F3.1 |
| Q-P1 | Seuil par défaut : 70 % (schéma) ou 80 % ? | 80 %, configurable, figé par version, sans valeur réglementaire |
| Q-P2 | Règle QCM par défaut | Tout ou rien ; crédit partiel disponible ; pénalité non recommandée |
| Q-P3 | Règle d'association | Tout ou rien par défaut ; proportionnel configurable |
| Q-P4 | Mode d'arrondi d'affichage | demi au pair (banquier) ou demi supérieur — un seul, documenté |
| Q-A1 | « annulée » = `voided` existant | Oui, pas de nouvel état |
| Q-A2 | Tentative expirée : noter les réponses enregistrées ? | Oui (expired → graded) |
| Q-V1 | Retrait d'une question pendant une tentative | Neutralisation (alternative : annulation de la tentative) |
| Q-E1 | Statuts de question à 5 états remplaçant `in_review`/`retired` | Oui, migration additive (tables vides) |
| Q-D3 | Réutiliser `questions`/`answers` comme versions (vs tables parallèles) | Réutiliser |
| Q-S1 | Nouvelle permission `assessment:view_results` | Oui |
| Q-S2 | Soumission si Redis indisponible | Autorisée, limitation dégradée et journalisée |
| Q-R1 | Rétention des tentatives et réponses | À fixer avec l'AIPD (R1) — proposition : durée de l'inscription + 3 ans |
| ADR | Statut des ADR 0012–0015 | À approuver, amender ou refuser |

## 3. GO/NO-GO de l'implémentation

**NO-GO actuel pour 2.3.1** tant que : (1) les ADR 0012, 0013, 0014 ne sont pas approuvés ; (2) Q-F1, Q-P1,
Q-P2, Q-D3, Q-E1 ne sont pas tranchées ; (3) la protection de `main` n'est pas effectivement appliquée
(recommandé). Aucune publication médicale réelle n'est possible tant que D9 et D10 restent ouverts.
