# Validation — Sous-lot 2.2.6-a (interface éditoriale : relecture, sources, composition des éditions)

> Branche locale `phase-2.2.6a-editorial-ui` (non poussée), base `main` `e30be74`. Aucune migration (tête
> `0012`, 79 tables), aucun rôle ni permission ajoutés. Données de test **fictives et non médicales** ; aucune
> décision de relecture n'est une validation clinique ; aucune publication médicale. Plan :
> [PHASE2.2.6A-PLAN](PHASE2.2.6A-PLAN.md) · écrans : [PHASE2.2.6A-UX](PHASE2.2.6A-UX.md) · tests :
> [PHASE2.2.6A-TEST-PLAN](PHASE2.2.6A-TEST-PLAN.md).

## 1. Périmètre livré

| Sous-lot | Écrans (`apps/web/app/[locale]/edition/…`) | API réutilisée | Ajouts API |
|---|---|---|---|
| a1 Relecture | `relecture/` (file filtrable), `relecture/[kind]/[id]/` (version : contenu, sources citées, médias autorisés, historique, décision), `…/comparer` | `review-queue`, `{kind}/{id}`, `diff`, `decisions`, `submit`, `request-changes`, `approve` | **M1** filtres de la file |
| a3 Sources | `sources/` (liste, recherche, filtres), `sources/nouvelle/`, `sources/[id]/` (fiche, vérification, retrait) | `references` (GET/POST), `verify`, `withdraw` | **M5** filtres type et juridiction |
| a2 Composition | `programmes/`, `programmes/[id]/` (éditions, éditions historiques, nouveau brouillon), `editions/[id]/` (composition, prérequis, contrôles, publication non médicale) | `programs`, `programs/{id}/releases`, `releases/{id}` (GET/PATCH/publish), `modules/{id}`, `module-versions` | **M3** contrôles sans publication |
| a4 | parcours Playwright, script de validation Windows, intégration CI | — | — |

M4 (prévisualisation) **non inclus** : la consultation d'une version précise (rendu des blocs par le composant du
lecteur) suffit ; M2, M6, M7, M8 reportés. Champs de source absents (version du document, date complète) non
ajoutés (Q-W2).

## 2. Constats et corrections pendant le développement

| # | Constat | Traitement |
|---|---|---|
| C1 | M3 ne reprenait que les contrôles éditoriaux : les règles de la base appliquées à la soumission (prérequis circulaires, juridiction incohérente) n'apparaissaient pas | M3 appelle aussi `nl_validate_release_v2` (fonction `STABLE`, sans écriture, déjà exécutable par `nl_api`) dans un point de sauvegarde annulé et rapporte la **première** règle violée en code stable ; tests E-11 et E-14 |
| C2 | Comportement existant (2.2.2-b, inchangé) : un **brouillon** d'édition accepte un cycle de prérequis ou une version de leçon d'une autre juridiction ; le refus intervient à la **soumission**, l'approbation et la publication | documenté ; annoncé par M3 avant la soumission ; aucune édition ne quitte le brouillon (tests) |
| C3 | Une réponse 429 (limitation de débit) ou 5xx de l'API était affichée « Page introuvable » | 404/403/422 → introuvable (existence non révélée), 401 → connexion, 429/5xx → message explicite FR/EN (`load-error`) ; Vitest |
| C4 | Tableaux défilants sur mobile non atteignables au clavier (axe `scrollable-region-focusable`, WCAG 2.1.1) | zones `role="region"`, `tabIndex={0}`, libellé et contour de focus (motif existant de la bibliothèque de médias) |
| C5 | La spécification Playwright dépassait les limites existantes (300 requêtes/min et 30 connexions/10 min par adresse) | limites **inchangées** : une session par compte (5 connexions au total), jeton des appels directs = cookie de session, rythme de 2 s entre les cas |
| C6 | Chaque passage laissait ses versions fictives en relecture (file qui s'allonge) | `--archive` clôt aussi les éléments non publiés par le workflow (corrections demandées puis abandon, ou archivage) ; aucune suppression |
| C7 | Les scripts 2.2.4 (validation et contrôle préalable) exigeaient la branche 2.2.4 | convention des scripts antérieurs : branches ultérieures acceptées ; sur une branche ultérieure, 0011 et 0012 doivent être présentes et intactes ; **aucun contrôle retiré** |

## 3. Résultats dans l'environnement de travail de l'assistant (PostgreSQL 16, Redis réels)

| Contrôle | Résultat |
|---|---|
| pytest API complet (`tests/api`, `tests/unit`) | **162 réussis**, 0 échec ; 113 ignorés faute de RustFS, ClamAV et Mailpit dans cet environnement (exécutés par la validation Windows et la CI) |
| pytest éditoriaux (`test_editorial_ui_266a.py` + `test_editorial.py`) | **43 réussis** (13 pour 2.2.6-a) |
| Ruff (lint + format), mypy | conformes |
| TypeScript, ESLint, Prettier | conformes |
| Vitest | **96 réussis** (18 éditoriaux) |
| Build de production Next.js | réussi |
| Playwright `chrome-editorial` (Google Chrome, axe WCAG 2.2 AA) | **29 / 29**, 0 sauté, 0 instable ; 5 connexions, 0 réponse 429 ; 12 captures (FR, EN, mobile) |
| Archivage fictif | éditions fictives archivées, brouillons clos ; contenus fictifs publiés résiduels **0 / 0 / 0** |

Ces résultats ne remplacent **pas** la validation Windows complète (§ 5).

## 4. Correspondance des 40 cas E-01 à E-40

| Cas | Exécuté par |
|---|---|
| E-01, E-02, E-03, E-04, E-05, E-06, E-07, E-08, E-09, E-10, E-11, E-12, E-13, E-15, E-16, E-17, E-18, E-19, E-20, E-21, E-22, E-23, E-26, E-27, E-28, E-29, E-30, E-31, E-32, E-33, E-34, E-35, E-36, E-40 | `apps/web/e2e/edition.spec.ts` (29 tests Playwright sur la pile réelle ; plusieurs cas par test) |
| E-11, E-14 | aussi `test_editorial_ui_266a.py` (E-14 : uniquement en API, la règle s'appliquant à la soumission) |
| E-24 | 24 parcours médias (`medias.spec.ts`), dans la non-régression |
| E-25 | 22 parcours apprenant (`apprentissage.spec.ts`), dans la non-régression |
| E-37 | job CI « Design system (contrastes WCAG) » ; contrôles axe de la spécification |
| E-38 | job CI « Audit des dépendances » ; **aucune nouvelle dépendance** npm ni pip |
| E-39 | `scripts/validate-phase2.2.6a.ps1` (passage Windows complet) |

## 5. Validation Windows complète (passage du 2026-12-01, 12 h 22 → 13 h 35)

Journal : `docs/validation-logs/phase2.2.6a-20261201-122238.log` (branche `phase-2.2.6a-editorial-ui` @ `1d835dd`).
Contrôle préalable : 25 / 25 (signatures ClamAV `daily 28198` chargées = disque, 10,9 h ; mémoire 3,2 Go).

**Résultat : 57 contrôles 2.2.6-a, 56 réussis, 1 échec** (`non_regression_2_2_4_et_anterieures`).

| Contrôle | Résultat |
|---|---|
| `sauvegarde_worker_arrete_non_redemarre` | **PASS, réellement exécuté dans ce passage** : avant = `exited`, après la procédure = `exited`, relancé ensuite par la validation |
| Sauvegarde avec échec volontaire, sauvegarde concurrente refusée, restauration isolée | PASS |
| ClamAV réel et EICAR (19 tests), signatures fraîches | PASS |
| 24 parcours médias, 22 parcours apprenant | 24 / 24, 22 / 22, aucun saut |
| pytest complets | 501 tests, 0 échec |
| Vitest, build de production | 96 réussis ; build réussi |
| verify_head | 79 tables, 200 clés étrangères, 196 index, 102 déclencheurs |
| Tests propres : pytest 2.2.6-a, pytest éditoriaux, Vitest éditorial | 13, 30, 18 — tous réussis |
| 29 parcours éditoriaux Playwright + axe | **29 / 29**, 0 sauté, 0 instable ; 12 captures (FR 8, EN 2, mobile 2), sans secret |
| Archivage fictif | édition archivée, 6 versions archivées, 7 brouillons clos ; résidu publié 0 / 0 / 0 |
| Intégrité | volumes 5 → 5 ; aucune donnée ni objet perdu (compteurs en hausse : données fictives) ; migration 0012 ; 79 tables ; rôles et permissions 6 / 18 / 37 / 3 inchangés ; aucune publication médicale ; pilote PAB en brouillon ; aucun secret dans Git ; aucune URL publique ni présignée |

Cause unique de l'échec de non-régression (propagée dans toute la chaîne), deux origines :

| # | Constat | Traitement |
|---|---|---|
| C8 | `operations_editoriales_une_seule_publication` (2.2.2-b) et `api_quotas_lecture_seule_aucune_diffusion` (2.2.3-e) autorisent une liste de décomptes d'opérations ; M3 porte le total à **44** (une seule voie de publication, inchangée) | valeur 44 ajoutée selon la convention, aucune valeur retirée (`d4faff8`) |
| C9 | `npm audit` : **1 vulnérabilité critique**, `cross-spawn` 7.0.0–7.0.6 (GHSA-ghv9-86vm-4v8m), dépendance indirecte d'ESLint (outil de développement, absente du bundle livré). Avis publié après la dernière CI de `main` ; `package-lock.json` **identique à `main`** : `main` est touché aussi | **hors périmètre 2.2.6-a**, non corrigé : correction proposée par une branche de sécurité séparée depuis `main` (fichier de verrouillage seulement, `cross-spawn` 7.1.2, compatible `^7`), à autoriser |
| C10 | Lignes de journaux relues sans encodage explicite (« mÃ©dia ») | `Select-String -Encoding UTF8` dans le script 2.2.6-a |

Un nouveau passage complet sera nécessaire après la correction de C9 ; aucun résultat non réexécuté n'est présenté
comme réussi.

## 6. Risques

Conservés : R1, R2, R3-1 à R3-4, D3-2, D3-4, D3-5, D3-7, E2-1, E3-1 à E3-4 (E3-3 ouvert), L6, L7, L8, L10, L11,
A1 à A18, W1 à W8, D9, D10, audit externe ; L9 résolu. Ajouts :

| Id | Risque | Atténuation |
|---|---|---|
| W9 | Brouillon d'édition incohérent (cycle, juridiction) accepté jusqu'à la soumission | M3 l'annonce ; la base le refuse à la soumission |
| W10 | Parcours de validation proches des limites de débit existantes | 5 connexions, rythme, mesure (0 réponse 429) ; limites inchangées |
| W11 | Vulnérabilité critique `cross-spawn` (outillage de développement) touchant `main` | branche de sécurité séparée à autoriser (C9) |

Le projet **n'est pas prêt pour la production**.
