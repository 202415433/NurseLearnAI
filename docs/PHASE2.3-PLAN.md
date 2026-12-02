# Phase 2.3 — Plan détaillé des évaluations pédagogiques

> **Statut : plan 2.3.0 (documentaire), actualisé le 2026-11-29 après arbitrage.** Orientations générales
> acceptées sous réserve ; **la Phase 2.3.1 n'est pas autorisée**. Aucun code, aucune migration, aucun rôle,
> aucune dépendance modifiée. Base : `main` `acc47ac`, migration en tête `0012`. Le projet n'est pas prêt pour la
> production.
>
> Documents : [ARCHITECTURE](PHASE2.3-ARCHITECTURE.md) · [DATA-MODEL](PHASE2.3-DATA-MODEL.md) ·
> [API-CONTRACTS](PHASE2.3-API-CONTRACTS.md) · [TEST-PLAN](PHASE2.3-TEST-PLAN.md) ·
> [SECURITY](PHASE2.3-SECURITY.md) · [UX](PHASE2.3-UX.md) · ADR [0012](adr/0012-versionnement-des-evaluations.md),
> [0013](adr/0013-tentatives-et-notation-deterministe.md), [0014](adr/0014-protection-des-reponses.md),
> [0015](adr/0015-competences-evaluees.md) (**proposés**).

Hors périmètre : tuteur IA, notation par IA, examens cliniques certificatifs, certification, paiement,
abonnement, publication médicale réelle, examens chronométrés (Phase 4), réponse courte (reportée), répétition
espacée (Phase 3).

## 1. Arbitrages tranchés le 2026-11-29

| Id | Décision |
|---|---|
| Q-F1 | Formats : QCU, QCM, Vrai/Faux, Association ; réponse courte reportée (F3.1 et feuille de route mises à jour, sans suppression) |
| Q-P1 | Seuil par défaut 80 %, configurable et figé par version de quiz, non rétroactif, non réglementaire |
| Q-P2 | QCM tout ou rien, ensemble exactement égal ; ni pénalité ni crédit partiel |
| Q-P3 | Association proportionnelle aux paires correctes ; absentes/incorrectes = 0 ; plafond ; doublons et invalides refusés |
| Q-P4 | Décimal exact, seuil comparé avant arrondi, affichage à 2 décimales **par troncature** (mode défini en ARCHITECTURE § 4), aucun calcul fiable côté navigateur |
| Tentatives | 3 par défaut ; une en cours par inscription et version ; durée désactivée par défaut ; reprise ; mélange configurable ; soumission définitive, verrouillée, idempotente ; temps et score serveur |
| Q-A1 | `voided` conservé (voir § 3) |
| Restitution | deux modes figés : `training`, `assessment` |
| Q-S1 (principe) | permission distincte `assessment:view_results`, non attribuée automatiquement aux détenteurs de `cohort:manage` (modalités : § 3) |
| Compétences (principe) | un quiz n'attribue jamais `verified_in_practice` |
| Progression | quiz facultatif par défaut ; obligatoire si figé par la version de module |
| **2e arbitrage (2026-11-29)** | Q-D3, Q-E1, Q-A2, Q-M1, Q-W1, Q-W2 approuvées ; Q-V1 sous conditions ; Q-S4 refusée ; garanties techniques de Q-R1 approuvées ; ADR 0012–0014 approuvés sous réserve (réserves intégrées) ; ADR-0015 proposé ; Q-S2 : fail-closed ; formule de réussite corrigée (ADR-0013). Détail : [DECISIONS-REMAINING](PHASE2.3-DECISIONS-REMAINING.md) |

## 2. Découpage

| Sous-lot | Objectifs | Dépendances | Livrables | Risques | Tests | Critères d'acceptation | GO/NO-GO |
|---|---|---|---|---|---|---|---|
| **2.3.0** Architecture | audit, modèle, contrats, risques, ADR | 2.2.4 fusionnée | 7 documents, 4 ADR, F3.1 et feuille de route | décisions ouvertes | relecture, CI documentaire | PR documentaire verte ; décisions du § 3 tranchées | GO fusion documentaire sur votre autorisation |
| **2.3.1** Modèle SQL et invariants | migration additive `0013` (n° à confirmer) : colonnes, **5 tables** (dont `question_objectives`, Q-V1b ; 84 au total), rôle `nl_assessment_owner` (Q-S3), gardes, privilèges de colonne, fonctions de tentative et de notation | 2.3.0 ; ADR-0012/0013/0014 approuvés | migration, `database/tests`, inventaire D14 | réécriture d'historique ; R2 ; A14 | T-03, T-05, T-07, T-09–T-11, T-19, T-20, T-23, T-25, T-35, T-38, T-40, T-41, T-45–T-49, T-52–T-55, T-57, T-58, T-62–T-66 | CI 8/8 ; aucune modification de 0001–0012 ; tables Phase 1 vérifiées vides | NO-GO si un invariant n'est pas garanti en SQL |
| **2.3.2** API tentatives et notation | routes apprenant, idempotence, modes de restitution | 2.3.1 | routes, tests API et de propriétés | fuite, oracle, concurrence | T-01–T-18, T-21, T-22, T-26–T-29, T-34, T-36, T-37, T-43, T-44, T-50, T-51, T-59–T-61 | aucune clé interdite dans les réponses ; double soumission = 1 résultat | NO-GO sur toute fuite |
| **2.3.3** Interface éditoriale des quiz | banque, éditeur, relecture, versions, rattachement, retrait | 2.3.1 ; **2.3.2 intégrée et validée** ; **2.2.6-a et 2.2.6-b intégrées et validées** (relecture, composition des versions de module, § 4) | pages `edition/…` | auto-relecture ; publication médicale | T-32, T-33, T-36 ; axe | auteur ≠ relecteur démontré ; contenus fictifs seuls | NO-GO tant que les dépendances bloquantes du § 4 ne sont pas livrées |
| **2.3.4** Interface apprenant | liste, conditions, question, revue, résultat, historique | 2.3.2 | pages `apprendre/formations/[id]/…` | fuite par hydratation ; accessibilité | T-14, T-30, T-31, T-39, T-42 ; Playwright + axe FR/EN | WCAG 2.2 AA automatisé + revue clavier/lecteur d'écran | NO-GO si violation axe ou fuite RSC |
| **2.3.5** Compétences et progression | complétion avec quiz obligatoires ; preuves théoriques ; vues établissement ; rôle `results_viewer` | 2.3.2, 2.3.4 ; Q-C1, Q-C2, Q-S4 | fonctions SQL, routes, vues | A6, A8, A17 | T-24, T-25, T-40, T-22, T-58–T-61, T-66 | non-rétroactivité ; plafond `theory_proficient` | NO-GO si un quiz peut produire `verified_in_practice` |
| **2.3.6** Validation complète | `scripts/validate-phase2.3.ps1`, passage Windows complet | 2.3.1–2.3.5 | script, `VALIDATION-PHASE2.3.md` | L6, L8 | matrice complète (66 cas) + `validate-phase2.2.4` intégral (dont `sauvegarde_worker_arrete_non_redemarre`) | passage propre sans exception mémoire | GO fusion seulement sur autorisation |

## 3. Décisions restantes

Le détail complet (intitulés exacts, options, recommandations, conséquences, statut, blocages par sous-lot) est
maintenu dans **[PHASE2.3-DECISIONS-REMAINING](PHASE2.3-DECISIONS-REMAINING.md)** (2026-11-29), qui remplace cette
section pour éviter une double source.

## 4. Dépendance de 2.3.3 au lot 2.2.6

Plan détaillé du sous-lot ciblé : [PHASE2.2.6A-PLAN](PHASE2.2.6A-PLAN.md). Préparation de 0013 :
[PHASE2.3.1-READINESS](PHASE2.3.1-READINESS.md).

Preuves : inventaire des routes `services/api/app/domains/editorial/*.py` et des pages
`apps/web/app/[locale]/edition/**` sur `main` `acc47ac`.

| Élément | API | Web | Statut |
|---|---|---|---|
| Garde éditoriale (`editorOrRedirect`), accueil `edition/` | — | présent | **disponible** |
| Programmes, modules, leçons, versions de leçon et de module (création, modification, suppression de brouillon) | présentes (`/programs`, `/modules`, `/lessons`, `/lesson-versions`, `/module-versions`) | **absent** (seule la liste des modules et des versions de leçon, pour les médias) | API disponible, Web manquant |
| Workflow de relecture (`submit`, `approve`, `request-changes`, `abandon`, `archive`), file `review-queue`, `diff`, `decisions` | présentes (génériques par `{kind}`) | **absent** | API disponible, Web manquant |
| Éditions (création, publication) | présentes (`/releases`, `/releases/{id}/publish`) | **absent** | API disponible, Web manquant |
| Sources (`/references`, vérification, retrait) | présentes | **absent** | API disponible, Web manquant |
| Médias (bibliothèque, téléversement, rattachement aux versions de leçon) | présentes | présentes | **disponible** |
| Éditeur de blocs de leçon, aperçu | partiel (PATCH de version) | **absent** | manquant |

| Dépendance pour 2.3.3 | Nature | Raison |
|---|---|---|
| Composants Web de relecture (file, décision motivée, comparaison, historique) | **bloquante** | sans eux, l'interface des quiz devrait les dupliquer ; à factoriser dans 2.2.6 |
| Composition d'une version de module et publication d'une édition (Web) | **bloquante** pour un parcours éditorial complet de bout en bout ; **non bloquante** pour 2.3.1 et 2.3.2 (fixtures de test) | le rattachement d'un quiz se fait dans une version de module |
| Sélecteur de sources vérifiées (Web) | **bloquante** pour la relecture des questions médicales ; non bloquante pour les contenus fictifs | — |
| Éditeur de blocs de leçon, aperçu de leçon | **non bloquante** | sans lien avec les quiz |
| Sélecteur de médias | déjà disponible | — |
| Fixture non médicale « Découvrir la plateforme » (2.2.7) | **non bloquante** | utile aux e2e ; les tests 2.3 peuvent créer leurs propres fixtures |

Effort estimatif (ordre de grandeur, à affiner) : composants de relecture 3 à 5 jours ; composition de version
de module et publication d'édition 3 à 5 jours ; sélecteur de sources 1 à 2 jours ; éditeur de blocs 5 à 8 jours
(non requis pour 2.3).

Ordre recommandé : 2.3.1 → 2.3.2 (indépendants de 2.2.6) ; **en parallèle**, un sous-lot 2.2.6-a limité aux
dépendances bloquantes (relecture, composition, publication, sources) ; puis 2.3.3 ; 2.3.4 peut commencer après
2.3.2 ; l'éditeur de blocs (reste de 2.2.6) n'est pas requis.

**État au 2026-12-02 (périmètre révisé approuvé par le porteur de projet)** :

- **2.2.6-a** est **intégrée dans `main`** (PR #26, `dc66f83`, 2026-12-02 ; validation Windows 57/57 sur son
  périmètre révisé). Sont satisfaites les dépendances relecture (file, décision motivée, comparaison, historique), sources
  (liste, création, vérification, retrait) et composition des **éditions** (prérequis, contrôles, publication non
  médicale).
- **Reportés à 2.2.6-b** (approuvé le 2026-12-02) : composition des **versions de module**, création et modification
  de leurs brouillons depuis l'interface, sélection des versions de leçon par langue (2.2.6-b1) ; archivage et
  abandon des versions depuis le Web (2.2.6-b2) ; intégration et validation (2.2.6-b3).
- **2.2.6-b est obligatoire avant 2.3.3** ; elle **ne bloque pas intrinsèquement 2.3.1 ni 2.3.2**.
- **2.3.3 exige à la fois 2.2.6-b et 2.3.2 intégrées et validées.** Le rattachement effectif des quiz aux versions de
  module reste dans le périmètre de 2.3.3 ; aucune fonctionnalité d'évaluation n'est déplacée dans 2.2.6-b.
- La Phase 2.2.6 dans son ensemble reste **partielle** jusqu'à la livraison de ses fonctionnalités restantes
  (2.2.6-b, éditeur de blocs). Les dépendances de 2.2.6-a sont résolues (fusion #26) ; celles de 2.2.6-b ne le seront qu'à sa fusion.

## 5. GO/NO-GO

- **Fusion de la PR documentaire** : GO recommandé si les 8 contrôles CI sont verts — décision vôtre.
- **Phase 2.3.1** : décisions d'architecture approuvées (ADR-0012 à 0014, Q-D3, Q-E1, Q-A2, Q-V1, Q-V1b, Q-V2,
  Q-M1, Q-S3) ; **NO-GO** tant que les conditions opérationnelles O-1 à O-11 de
  [PHASE2.3.1-READINESS § 8.2](PHASE2.3.1-READINESS.md) ne sont pas satisfaites et que l'écriture des liens
  `question_objectives` de brouillon n'est pas tranchée. Traçabilité : [PHASE2.3.1-TRACEABILITY](PHASE2.3.1-TRACEABILITY.md).
- Aucune publication médicale réelle tant que D9 et D10 restent ouverts.
- Le contrôle `sauvegarde_worker_arrete_non_redemarre` a été **exécuté et réussi en passage complet** le 2026-12-01
  (validation 2.2.6-a) ; il quitte les validations en attente et **reste dans toutes les non-régressions futures**
  (2.3.1 à 2.3.6 compris) ; E3-3 reste ouvert.

## 6. Traçabilité obligatoire des exigences (2.3.1 à 2.3.6 et phases suivantes)

Leçon de 2.2.6-a : les 40 cas de test ne couvraient pas toutes les fonctionnalités du plan approuvé, et un passage
entièrement réussi ne l'a pas révélé. Chaque critère de préparation (« readiness ») et chaque rapport de validation
comporte désormais une **matrice de traçabilité** :

| Exigence | Fonctionnalité | Fichier ou composant | Endpoint | Test | Résultat | Statut de livraison |
|---|---|---|---|---|---|---|

Statuts autorisés, un par exigence : **Livrée et testée** · **Livrée mais non testée** · **Reportée avec
approbation** (date et décision citées) · **Non livrée** · **Bloquée**. La matrice part du **plan approuvé**
(découpage, livrables), pas du plan de test. **Un résultat global de tests réussi ne suffit jamais à déclarer un
périmètre complet** : une PR fonctionnelle n'est proposée à la fusion que si toute exigence est « Livrée et testée »
ou « Reportée avec approbation » ; tout autre statut arrête le processus avant le push.
