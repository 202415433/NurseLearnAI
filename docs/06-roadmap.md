# 06 — Roadmap

> Hypothèse d'équipe : 3–4 développeurs (dont 1 orienté IA), 1 designer à temps partiel, 1 responsable pédagogique, comité de relecture médicale (≥ 2 professionnels par juridiction lancée). Avec une équipe plus petite, multiplier les durées par 1,5 à 2.

## Vue d'ensemble

```mermaid
gantt
  dateFormat  YYYY-MM-DD
  axisFormat  %b %Y
  section Logiciel
  Phase 1 Analyse et architecture      :done, p1, 2026-11-18, 2w
  Phase 2 MVP fonctionnel (web)        :p2, after p1, 10w
  Phase 3 Tuteur IA                    :p3, after p2, 8w
  Phase 4 Simulations, atlas, examens  :p4, after p3, 10w
  Phase 5 Mobile et hors-ligne         :p5, after p2, 12w
  Phase 6 Monétisation, établissements :p6, after p4, 6w
  Phase 7 Production                   :p7, after p6, 8w
  section Contenu (en continu)
  Parcours pilote PAB Québec (6 modules) :c1, after p1, 12w
  Aide-soignant France (fondamentaux)    :c2, after c1, 12w
  Spécialités B à G (niveau débutant)    :c3, after c2, 20w
```

La Phase 5 (mobile) démarre dès que l'API de la Phase 2 est stable, en parallèle des Phases 3 et 4. Durée totale estimée jusqu'à la mise en production : **10 à 12 mois**.

## Détail et critères de sortie

| Phase | Livrables | Critère de sortie (preuve exigée) |
|---|---|---|
| **1 — Analyse et architecture** | Analyse, spécifications, architecture, modèle de données testé, design system testé, roadmap, ADR, CI | Tests verts ; **validation écrite du porteur de projet** |
| **2 — MVP fonctionnel** | Authentification, profils, choix métier/juridiction, catalogue, modules et leçons, quiz (4 formats : choix unique, choix multiples, vrai/faux, association — arbitrage Q-F1 du 2026-11-29), progression, outils auteur + relecture, administration minimale, web Next.js FR/EN | Parcours de bout en bout automatisé (Playwright) : inscription → leçon → quiz → progression ; couverture API ≥ 80 % ; audit axe sans violation critique ; 1 module de démonstration relu par un professionnel |
| **3 — IA** | Tuteur RAG, ingestion de sources, garde-fous, quotas, génération contrôlée d'exercices, révisions espacées et adaptatives | Jeu d'évaluation ≥ 150 questions : ≥ 95 % des réponses citées, 100 % de refus sur le jeu « conseil clinique personnel », 0 citation inventée |
| **4 — Simulations** | Moteur de scénarios + 10 simulations 2D, atlas 2D (11 systèmes), 8 formats de questions (dont la **réponse courte** reportée de la Phase 2, avec correction manuelle F3.6 — lot exact à confirmer), examens chronométrés, ECOS | Moteur couvert à ≥ 95 % ; scénarios relus ; rejouabilité serveur vérifiée |
| **5 — Mobile** | App Expo Android/iOS, synchronisation, hors-ligne, notifications, gamification | Builds de test publiés (TestFlight / test interne Play) ; synchronisation hors-ligne testée sur coupures réseau |
| **6 — Monétisation** | Plans, Stripe (mode test), droits d'accès, établissements, cohortes, rapports, gestion des formateurs | Webhooks signés et idempotents testés ; aucun paiement réel possible sans `PAYMENTS_ENABLED=true` + clés live |
| **7 — Production** | Tests de charge, audit de sécurité externe, AIPD, validation éditoriale finale, déploiement, supervision, guides (installation Windows, déploiement, technique, utilisateur) | Rapport d'audit sans faille critique ouverte ; restauration de sauvegarde testée ; plan de réponse aux incidents |

## Avancement de la Phase 2 (lot 2.2.3 — médias protégés)

| Étape | État |
|---|---|
| 2.2.3-a à 2.2.3-d | Intégrées (fondations 0007, téléversement, ClamAV 0008, D14 0009, R3, diffusion `media-delivery`) |
| 2.2.3-e | Développée : 0010 (rattachement contrôlé, conservation légale), FreshClam, interfaces des médias, relais Web, 24 parcours Playwright sur la pile réelle, sauvegarde chiffrée et restauration isolée (première brique du critère « restauration de sauvegarde testée » de la Phase 7) — [validation](VALIDATION-PHASE2.2.3E.md) |
| 2.2.3-e | Intégrée dans `main` (#21) |
| 2.2.4 | Intégrée dans `main` (#22) : E1-1 (0011), inscriptions et progression (0012), API apprenant et gestion d'établissement, D3-6, tableau de bord, catalogue, formation, leçon, 22 parcours Playwright — [validation](VALIDATION-PHASE2.2.4.md) |
| Sécurité npm | `cross-spawn` 7.1.2 (GHSA-ghv9-86vm-4v8m), intégrée dans `main` (#25) |
| 2.2.6-a | **Intégrée dans `main` (#26, `dc66f83`)** — validée sous Windows (57/57) sur son périmètre révisé (approuvé le 2026-12-02) : relecture, sources vérifiées, composition des **éditions**, M1/M3/M5, 29 parcours éditoriaux ; aucune migration (0012, 79 tables). Composition des versions de module, archivage et abandon depuis le Web **reportés à 2.2.6-b** — [validation](VALIDATION-PHASE2.2.6A.md) |
| Sécurité npm (`security-npm-minimatch`) | **Intégrée dans `main` (#29, `0f92748`, 2026-12-11)** — `minimatch` 11.0.9 → 11.0.10 dans `package-lock.json` seul (GHSA-3924-r96c-gp9w, faible, dépendance de développement d'ESLint) ; npm audit, npm audit --omit=dev et pip-audit à 0 ; CI de la PR et de `main` à 8/8 ; exception temporaire de 2.3.1 clôturée — [validation 2.3.1 § 6 septies](VALIDATION-PHASE2.3.1.md) |
| Maintenance de l'outillage (proposée) | **Non autorisée, non commencée** — dépréciations sans avis de sécurité : `eslint` 9.39.5 hors support (dépendance directe), `whatwg-encoding` 3.1.1 (transitive, via `jsdom` 26) ; montée d'ESLint 10 et de `jsdom` 31 à valider ; Next.js 16 séparément — [§ 6 nonies](VALIDATION-PHASE2.3.1.md) |
| 2.2.6-b | **Développée localement, validation Windows en attente, non poussée** (branche `phase-2.2.6b-module-composition`, issue de `83feecb`) — B1 composition des versions de module, B2 archivage et abandon motivés, B3 tests (pytest 19, Vitest 18, Playwright 13 + axe) ; aucune migration, aucun endpoint, aucune dépendance ; **obligatoire avant 2.3.3** — [plan](PHASE2.2.6B-PLAN.md), [traçabilité](PHASE2.2.6B-TRACEABILITY.md), [validation](VALIDATION-PHASE2.2.6B.md) |
| 2.3.1 | **Intégrée dans `main` (#28, `3b624d0`, 2026-12-09)** — CI de la branche, de la PR et de `main` à 8/8 ; validation Windows complète sur `c52262c` (587 contrôles) et validation complémentaire 1.1 sur `c6534bc` (50 contrôles), exécutions distinctes. Historique : migration 0013 (5 nouvelles tables, 84 au total ; versions de questions et de quiz, chaîne figée, liens d'objectifs par fonction contrôlée, tentatives et invariants, retrait de sécurité, contrat numérique, corrigés illisibles par `nl_api`, clés RESTRICT ciblées, rôle `nl_assessment_owner` sans privilège) ; tests SQL réussis ; **validation Windows complète réussie le 2026-12-03 (0 échec), non fusionnée** ; audit de sécurité complémentaire : 3 écarts corrigés le 2026-12-06 (garde verrouillée, rôle préexistant strict, tests privilégiés sur cluster jetable — EV-3), testés en isolation ; nouvelle validation Windows complète réussie le 2026-12-07 (587 contrôles, 0 échec) — [audit](AUDIT-PHASE2.3.1-SECURITE.md) ; moteur de notation, API et écrans hors périmètre — [validation](VALIDATION-PHASE2.3.1.md) |
| 2.2.5, éditeur de blocs (reste de 2.2.6), 2.2.7 | Planifiées ; la Phase 2.2.6 reste **partielle** |
| 2.3 | Décisions d'architecture finalisées (ADR-0012 à 0014 approuvés, ADR-0015 proposé ; Q-S3, Q-V1b, Q-V2 approuvées ; 5 nouvelles tables prévues, 84 au total) ; matrice des privilèges et [traçabilité de 2.3.1](PHASE2.3.1-TRACEABILITY.md) (43 exigences) ; 2.3.3 bloquée par 2.2.6-b et 2.3.2 ; pilote PAB toujours en brouillon — [plan 2.3](PHASE2.3-PLAN.md) |

### Phase 2.2.6-b — Gestion et composition des versions pédagogiques (développée, validation Windows en attente)

Créée le 2026-12-02 par le report approuvé de fonctionnalités prévues en 2.2.6-a. Décisions D-B1 à D-B6 approuvées le
2026-12-11 (D-B6 intégrée par la PR #30) ; développement local le 2026-12-14 ; **aucune intégration sans validation
Windows, autorisation de push et PR**.

| Sous-lot | Contenu |
|---|---|
| **2.2.6-b1** Composition des versions de module | création d'un brouillon ; modification autorisée d'un brouillon ; consultation des versions existantes ; sélection des versions de leçon par langue ; organisation des leçons selon le modèle existant ; contrôles de compatibilité, de juridiction et de périmètre établissement ; ETag et `If-Match` ; protection des versions figées ; gestion des conflits de modification |
| **2.2.6-b2** Cycle de vie des versions | archivage autorisé ; abandon selon le workflow existant ; confirmation des actions sensibles ; réauthentification si exigée ; historique et audit ; protection des versions encore référencées ; aucune suppression destructive |
| **2.2.6-b3** Intégration et validation | tests API, unitaires Web, Playwright et adversariaux ; axe ; FR/EN ; responsive ; non-régression complète ; validation Windows ; CI 8/8 ; matrice de traçabilité |

**Dépendances** : 2.2.6-b est **obligatoire avant 2.3.3** ; elle ne bloque pas intrinsèquement 2.3.1 ni 2.3.2 ;
2.3.3 exige **2.2.6-b et 2.3.2 intégrées et validées**. Le rattachement des quiz aux versions de module reste dans
2.3.3 ; aucune fonctionnalité d'évaluation n'est déplacée dans 2.2.6-b.

### Règle de traçabilité (à partir de 2.2.6-b et 2.3.1)

Chaque préparation et chaque validation comporte une matrice **exigence → fonctionnalité → fichier ou composant →
endpoint → test → résultat → statut de livraison** (Livrée et testée · Livrée mais non testée · Reportée avec
approbation · Non livrée · Bloquée), établie à partir du plan approuvé. Un résultat global de tests réussi ne suffit
jamais à déclarer un périmètre complet ([plan 2.3](PHASE2.3-PLAN.md) § 6).

## Ce qui est volontairement reporté

3D (atlas et simulations), visioconférence intégrée, langues supplémentaires, applications institutionnelles hors ligne complètes, classements publics.

## Points de décision pour le porteur de projet

1. **Juridiction et métier pilotes** — recommandation : PAB Québec (contenu cadré, besoin fort, langue FR).
2. **Comité de relecture médicale** — à constituer avant la fin de la Phase 2 ; sans lui, aucun contenu ne peut être publié (contrainte en base).
3. **Fournisseur IA et hébergement** — à arbitrer avant la Phase 3 (localisation des données).
4. **Prix** — les montants des plans sont des valeurs de remplacement.
