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

## 2. Découpage

| Sous-lot | Objectifs | Dépendances | Livrables | Risques | Tests | Critères d'acceptation | GO/NO-GO |
|---|---|---|---|---|---|---|---|
| **2.3.0** Architecture | audit, modèle, contrats, risques, ADR | 2.2.4 fusionnée | 7 documents, 4 ADR, F3.1 et feuille de route | décisions ouvertes | relecture, CI documentaire | PR documentaire verte ; décisions du § 3 tranchées | GO fusion documentaire sur votre autorisation |
| **2.3.1** Modèle SQL et invariants | migration additive `0013` (n° à confirmer) : colonnes, 4 tables (+1), gardes, privilèges de colonne, fonctions de tentative et de notation | 2.3.0 ; ADR-0012/0013/0014 approuvés | migration, `database/tests`, inventaire D14 | réécriture d'historique ; R2 ; A14 | T-03, T-05, T-07, T-09–T-11, T-19, T-20, T-23, T-25, T-35, T-38, T-40, T-41, T-45–T-49, T-52–T-55, T-57, T-58, T-62–T-66 | CI 8/8 ; aucune modification de 0001–0012 ; tables Phase 1 vérifiées vides | NO-GO si un invariant n'est pas garanti en SQL |
| **2.3.2** API tentatives et notation | routes apprenant, idempotence, modes de restitution | 2.3.1 | routes, tests API et de propriétés | fuite, oracle, concurrence | T-01–T-18, T-21, T-22, T-26–T-29, T-34, T-36, T-37, T-43, T-44, T-50, T-51, T-59–T-61 | aucune clé interdite dans les réponses ; double soumission = 1 résultat | NO-GO sur toute fuite |
| **2.3.3** Interface éditoriale des quiz | banque, éditeur, relecture, versions, rattachement, retrait | 2.3.1 ; **composants de relecture et composition de versions de module (2.2.6, § 4)** | pages `edition/…` | auto-relecture ; publication médicale | T-32, T-33, T-36 ; axe | auteur ≠ relecteur démontré ; contenus fictifs seuls | NO-GO tant que les dépendances bloquantes du § 4 ne sont pas livrées |
| **2.3.4** Interface apprenant | liste, conditions, question, revue, résultat, historique | 2.3.2 | pages `apprendre/formations/[id]/…` | fuite par hydratation ; accessibilité | T-14, T-30, T-31, T-39, T-42 ; Playwright + axe FR/EN | WCAG 2.2 AA automatisé + revue clavier/lecteur d'écran | NO-GO si violation axe ou fuite RSC |
| **2.3.5** Compétences et progression | complétion avec quiz obligatoires ; preuves théoriques ; vues établissement ; rôle `results_viewer` | 2.3.2, 2.3.4 ; Q-C1, Q-C2, Q-S4 | fonctions SQL, routes, vues | A6, A8, A17 | T-24, T-25, T-40, T-22, T-58–T-61, T-66 | non-rétroactivité ; plafond `theory_proficient` | NO-GO si un quiz peut produire `verified_in_practice` |
| **2.3.6** Validation complète | `scripts/validate-phase2.3.ps1`, passage Windows complet | 2.3.1–2.3.5 | script, `VALIDATION-PHASE2.3.md` | L6, L8 | matrice complète (66 cas) + `validate-phase2.2.4` intégral (dont `sauvegarde_worker_arrete_non_redemarre`) | passage propre sans exception mémoire | GO fusion seulement sur autorisation |

## 3. Décisions restantes — texte exact présenté le 2026-11-29 et détail

Le texte « question originale » ci-dessous reproduit **mot pour mot** la ligne présentée dans la version
précédente de ce plan (commit `be99f2f`). Aucune approbation n'est déduite pour une décision dont le contenu ne
vous avait pas été détaillé.

### Q-A1
- **Question originale** : « « annulée » = `voided` existant » — proposition : « Oui, pas de nouvel état ».
- **Options** : (a) conserver `voided` ; (b) ajouter `cancelled`.
- **Recommandation** : (a).
- **Justification** : même sens ; évite une migration de contrainte et un état redondant.
- **Conséquences** : motif obligatoire `voided_reason` (énuméré, ARCHITECTURE § 6.1) ; libellé « annulée » à l'écran.
- **Compatibilité** : conforme à la mission 4 (« conservation de l'état existant voided »).
- **Statut** : **tranchée** (mission 4).

### Q-A2
- **Question originale** : « Tentative expirée : noter les réponses enregistrées ? » — proposition : « Oui (expired → graded) ».
- **Options** : (a) noter les réponses enregistrées à l'expiration ; (b) expirée = 0, non notée ; (c) expirée = annulée.
- **Recommandation** : (a).
- **Justification** : ne pénalise pas le travail enregistré ; déterministe (réponses horodatées côté serveur).
- **Conséquences** : transition `expired → graded` par le système (vérification paresseuse + balayage) ; tentative imputée.
- **Compatibilité** : compatible (durée désactivée par défaut : cas rare).
- **Statut** : **en attente**.

### Q-V1
- **Question originale** : « Retrait d'une question pendant une tentative » — proposition : « Neutralisation (alternative : annulation de la tentative) ».
- **Options** : (a) neutralisation, et annulation non imputable si les questions valides restantes < `min_valid_questions` ; (b) annulation systématique non imputable ; (c) laisser la question.
- **Recommandation** : (a), règle détaillée en ARCHITECTURE § 8.
- **Justification** : conserve le travail de l'apprenant tant que l'évaluation reste significative.
- **Conséquences** : dénominateur recalculé ; `min_valid_questions` (5 par défaut) figé par version ; événements d'audit.
- **Compatibilité** : conforme à la mission 7 (aucune tentative sans question valide ne réussit ; historique immuable).
- **Statut** : **en attente**.

### Q-E1
- **Question originale** : « Statuts de question à 5 états remplaçant `in_review`/`retired` » — proposition : « Oui, migration additive (tables vides) ».
- **Options** : (a) 5 états (`draft`, `medical_review`, `approved`, `published`, `archived`) par nouvelle contrainte ; (b) conserver les 4 états Phase 1 et ajouter un état de publication ailleurs.
- **Recommandation** : (a).
- **Justification** : aligne questions, quiz et leçons (ADR-0009) ; tables vides, aucun risque de données.
- **Conséquences** : nouvelle contrainte dans une nouvelle migration (0001 n'est pas modifiée) ; la migration vérifie que `questions` est vide.
- **Compatibilité** : compatible.
- **Statut** : **en attente**.

### Q-D3
- **Question originale** : « Réutiliser `questions`/`answers` comme versions (vs tables parallèles) » — proposition : « Réutiliser ».
- **Options** : (a) réutiliser `questions` (versions) et `answers` (options figées) ; (b) tables parallèles `question_versions` et options versionnées.
- **Recommandation** : (a), conditions en DATA-MODEL § 2.
- **Justification** : aucune table redondante ; invariants tenables par gardes.
- **Conséquences** : PK de `quiz_questions` remplacée ; colonnes de politique de `quizzes` rendues inertes ; cascades → RESTRICT.
- **Compatibilité** : compatible (mission 6).
- **Statut** : **en attente**.

### Q-S1
- **Question originale** : « Nouvelle permission `assessment:view_results` » — proposition : « Oui ».
- **Options** : (a) permission portée par un rôle applicatif dédié `results_viewer` attribué individuellement ; (b) ajout aux rôles `instructor`/`org_admin` ; (c) réutiliser `student:view_progress`.
- **Recommandation** : (a).
- **Justification** : les permissions sont attribuées par rôle ; (b) la donnerait à tous les détenteurs de `cohort:manage`, ce que vous excluez.
- **Conséquences** : nouveau rôle **applicatif** (ligne de `roles`, pas un rôle PostgreSQL) en 2.3.5 ; garde de prérequis ; audit.
- **Compatibilité** : conforme à la mission 9.
- **Statut** : **principe tranché** ; **modalités en attente** (ARCHITECTURE § 9.1).

### Q-S2
- **Question originale** : « Soumission si Redis indisponible » — proposition : « Autorisée, limitation dégradée et journalisée ».
- **Options** : (a) soumission possible, limitation de débit dégradée et journalisée ; (b) soumission refusée (503) tant que Redis est indisponible.
- **Recommandation** : (a).
- **Justification** : la notation ne dépend que de PostgreSQL ; refuser ferait expirer des tentatives pour une cause technique.
- **Conséquences** : test T-27 ; alerte d'exploitation.
- **Compatibilité** : compatible.
- **Statut** : **en attente**.

### Q-R1
- **Question originale** : « Rétention des tentatives et réponses » — proposition d'alors : « À fixer avec l'AIPD (R1) — proposition : durée de l'inscription + 3 ans ».
- **Options** : (a) durée unique (proposition d'alors, **retirée**) ; (b) politique configurable par juridiction (et établissement), RESTRICT, désactivation, pseudonymisation, anonymisation si appropriée, gel juridique, validation juridique avant production.
- **Recommandation** : (b) ; la durée « + 3 ans » est **retirée** (mission 12 : aucune durée universelle).
- **Justification** : obligations différentes selon les pays ; aucune conservation indéfinie.
- **Conséquences** : SECURITY § 6 ; table de politique de rétention future (non créée).
- **Compatibilité** : conforme à la mission 12.
- **Statut** : **en attente** (validation juridique requise).

### Nouvelles décisions issues de l'arbitrage

| Id | Question | Recommandation | Statut |
|---|---|---|---|
| Q-M1 | Imposer le mode `assessment` à tout quiz `required` | Oui (en `training`, le corrigé est connu dès la 1re tentative) | en attente |
| Q-S3 | Propriétaire dédié aux droits minimaux pour les fonctions de notation (option 2) | Plus tard ; 2.3.1 avec l'option 1 | en attente |
| Q-S4 | Réponses détaillées visibles par `results_viewer` | Non en 2.3 (minimisation) | en attente |
| Q-C1 | Table `competency_evidence` en ajout seul | Oui (option A) | en attente |
| Q-C2 | Conditions minimales de `theory_proficient` (ARCHITECTURE § 11) | Oui | en attente |

## 4. Dépendance de 2.3.3 au lot 2.2.6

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
2.3.2 ; l'éditeur de blocs (reste de 2.2.6) n'est pas requis. **Aucune dépendance n'est déclarée résolue** :
2.2.6 n'est pas développé.

## 5. GO/NO-GO

- **Fusion de la PR documentaire** : GO recommandé si les 8 contrôles CI sont verts — décision vôtre.
- **Phase 2.3.1** : **NO-GO** tant que ADR-0012, 0013 et 0014 ne sont pas approuvés et que Q-D3, Q-E1, Q-A2,
  Q-V1 ne sont pas tranchées ; la protection de `main` doit être appliquée avant (actuellement **non appliquée**).
- Aucune publication médicale réelle tant que D9 et D10 restent ouverts.
