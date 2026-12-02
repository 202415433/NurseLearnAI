# Validation — Sous-lot 2.2.6-a (interface éditoriale : relecture, sources, composition des éditions)

> **Commit fonctionnel validé : `8580fbc`** (branche `phase-2.2.6a-editorial-ui`, synchronisée avec `main`
> `68e23a2`). **Validation Windows complète : 57 / 57, 0 échec** (passage du 2026-12-01, 22 h 38).
> Aucune migration (tête `0012`, 79 tables), aucun rôle ni permission ajoutés. Données de test **fictives et non
> médicales** ; aucune décision de relecture n'est une validation clinique ; aucune publication médicale.
> **Validé localement sur son périmètre révisé**, approuvé par le porteur de projet le 2026-12-02 (§ 10) ;
> **intégré dans `main`** par la PR #26 (`dc66f83`, 2026-12-02) ; projet **non prêt pour la production**. La Phase 2.2.6 dans son ensemble reste
> **partielle** (2.2.6-b et éditeur de blocs à développer).
> Plan : [PHASE2.2.6A-PLAN](PHASE2.2.6A-PLAN.md) · écrans : [PHASE2.2.6A-UX](PHASE2.2.6A-UX.md) · tests :
> [PHASE2.2.6A-TEST-PLAN](PHASE2.2.6A-TEST-PLAN.md).

## 1. Périmètre et fonctionnalités effectivement livrées

Ordre approuvé et suivi : a1 → a3 → a2 → a4. Le tableau ne liste que ce qui existe dans le code de `8580fbc`.

| Sous-lot | Écrans livrés (`apps/web/app/[locale]/edition/…`) | Actions disponibles dans l'interface | Endpoints existants réutilisés | Ajouts API |
|---|---|---|---|---|
| a1 Relecture | `relecture/` (file filtrable), `relecture/[kind]/[id]/` (contenu, sources citées, médias autorisés, historique, décision), `…/comparer` | soumettre, demander une correction (motif obligatoire), approuver (réauthentification) ; consulter l'historique et comparer deux versions | `GET /review-queue`, `GET /{kind}/{id}`, `GET …/diff`, `GET …/decisions`, `POST …/submit`, `POST …/request-changes`, `POST …/approve` | **M1** |
| a3 Sources | `sources/` (liste, recherche, filtres), `sources/nouvelle/`, `sources/[id]/` | créer une source (non vérifiée), la vérifier (relecteur global), la retirer (motif obligatoire) | `GET/POST /references`, `POST …/verify`, `POST …/withdraw` | **M5** |
| a2 Composition des éditions | `programmes/`, `programmes/[id]/` (éditions, éditions historiques, nouveau brouillon), `editions/[id]/` | créer un brouillon d'édition, ajouter des versions de module **approuvées**, définir les prérequis, afficher les contrôles de complétude, publier une édition **non médicale** | `GET /programs`, `GET/POST /programs/{id}/releases`, `GET/PATCH /releases/{id}`, `POST /releases/{id}/publish`, `GET /modules/{id}`, `GET /module-versions/{id}`, `GET /lesson-versions/{id}` | **M3** |
| a4 Intégration | 29 parcours Playwright + axe, `scripts/validate-phase2.2.6a.ps1`, `scripts/e2e_editorial_setup.py`, intégration dans le job CI « Parcours médias » | — | — | — |

### 1.1 Endpoints ajoutés (M1, M3, M5 uniquement — Q-W1)

| # | Endpoint | Nature | Garanties |
|---|---|---|---|
| M1 | `GET /api/v1/editorial/review-queue?kind&organization&profession&specialty&jurisdiction` | filtres **facultatifs** sur l'endpoint existant | restreignent seulement ; portée `content:review` inchangée ; valeurs invalides → 422 |
| M3 | `GET /api/v1/editorial/releases/{id}/checks` | **nouvelle** route, lecture seule | exécute les contrôles de publication et `nl_validate_release_v2` dans un point de sauvegarde **annulé** : aucune écriture, aucune publication ; rapporte aussi `medical_publication_disabled` |
| M5 | `GET /api/v1/editorial/references?kind&jurisdiction` | filtres **facultatifs** sur l'endpoint existant | restreignent seulement ; valeurs invalides → 422 |

**Décompte des opérations éditoriales : 44** = 37 (2.2.2-b) + 3 rattachements de médias + 1 lecture des quotas
(2.2.3-e) + 2 (retrait de sécurité, règle d'admissibilité : 2.2.4) + **1 (M3)**. M1 et M5 ne créent aucune
opération (paramètres de requête). Vérifié par `test_route_inventory_and_no_direct_publication`
(`assert len(ops) == 44`, route M3 présente) et par les contrôles `operations_editoriales_une_seule_publication`
(2.2.2-b) et `api_quotas_lecture_seule_aucune_diffusion` (2.2.3-e) : **une seule voie de publication**, inchangée.

### 1.2 Planifié mais **non livré** — reporté avec approbation (§ 10)

| Élément du plan | État |
|---|---|
| Écran de composition d'une **version de module** (`modules/[id]/versions/[vid]`, création et modification de brouillon, sélection des versions de leçon par langue via `POST/PATCH /module-versions`) — prévu en a2, marqué « bloquant » pour le rattachement des quiz en 2.3.3 | **reporté à 2.2.6-b1** (approuvé le 2026-12-02) : l'interface compose des éditions à partir de versions de module **déjà approuvées** ; l'API `module-versions` existe mais n'a pas d'écran |
| Actions `archive` et `abandon` des versions (listées parmi les endpoints réutilisés de a1) | **reportées à 2.2.6-b2** (approuvé le 2026-12-02) : non exposées dans l'interface (utilisées seulement par le nettoyage des données fictives) |
| M2 (commentaire à l'approbation), M6, M7, M8 | **reportés** (Q-W1) |
| M4 (prévisualisation) | **non inclus** : la consultation d'une version précise (rendu des blocs par le composant du lecteur) suffit |
| Champs de source absents (version du document, date complète) | non ajoutés (Q-W2 : aucune migration) |
| Éditeur de blocs de leçon | hors 2.2.6-a (reste de 2.2.6) |

## 2. Constats et corrections pendant le développement

| # | Constat | Traitement |
|---|---|---|
| C1 | M3 ne reprenait que les contrôles éditoriaux : les règles de la base appliquées à la soumission (prérequis circulaires, juridiction incohérente) n'apparaissaient pas | M3 appelle aussi `nl_validate_release_v2` (fonction `STABLE`, sans écriture, déjà exécutable par `nl_api`) dans un point de sauvegarde annulé et rapporte la **première** règle violée en code stable ; tests E-11 et E-14 |
| C2 | Comportement existant (2.2.2-b, inchangé) : un **brouillon** d'édition accepte un cycle de prérequis ou une version de leçon d'une autre juridiction ; le refus intervient à la **soumission**, l'approbation et la publication | documenté ; annoncé par M3 avant la soumission ; aucune édition ne quitte le brouillon (tests) |
| C3 | Une réponse 429 (limitation de débit) ou 5xx de l'API était affichée « Page introuvable » | 404/403/422 → introuvable (existence non révélée), 401 → connexion, 429/5xx → message explicite FR/EN (`load-error`) ; Vitest |
| C4 | Tableaux défilants sur mobile non atteignables au clavier (axe `scrollable-region-focusable`, WCAG 2.1.1) | zones `role="region"`, `tabIndex={0}`, libellé et contour de focus |
| C5 | La spécification Playwright dépassait les limites existantes (300 requêtes/min et 30 connexions/10 min par adresse) | limites **inchangées** : une session par compte (5 connexions au total), rythme de 2 s entre les cas |
| C6 | Chaque passage laissait ses versions fictives en relecture | `--archive` clôt aussi les éléments non publiés (corrections demandées puis abandon, ou archivage) ; aucune suppression |
| C7 | Les scripts 2.2.4 exigeaient la branche 2.2.4 | branches ultérieures acceptées (convention des scripts antérieurs) ; **aucun contrôle retiré** |
| C8 | Décomptes d'opérations des scripts 2.2.2-b et 2.2.3-e : M3 porte le total à 44 | valeur 44 ajoutée, aucune valeur retirée (`d4faff8`) |
| C9 | `npm audit` : vulnérabilité critique `cross-spawn` touchant aussi `main` | corrigée hors de cette branche, par la PR de sécurité #25 (§ 6), puis intégrée par synchronisation (`8580fbc`) |
| C10 | Lignes de journaux relues sans encodage explicite | `Select-String -Encoding UTF8` dans `validate-phase2.2.6a.ps1` |
| C11 | Le contrôle préalable assimilait son script appelant à une validation concurrente | exclusion de la chaîne de ses processus parents (`1d835dd`) ; détection des autres validations conservée |

## 3. Passage Windows officiel

| Élément | Valeur |
|---|---|
| Date | 2026-12-01, 22 h 38 (heure de Toronto) ; journal clos vers 23 h 50 |
| Commit | `8580fbc` (branche `phase-2.2.6a-editorial-ui`), copie propre, aucun verrou Git |
| Journal | `docs/validation-logs/phase2.2.6a-20261201-223857.log` (+ journaux de chaque étape de non-régression du même passage) |
| Environnement | poste Windows de validation (15,7 Go de mémoire physique), Docker Desktop avec WSL2, pile Docker Compose complète (10 services sains : PostgreSQL 16 + pgvector 0.8.7, Redis, RustFS, ClamAV `clamd` 1.5.5 + FreshClam + worker, Mailpit, API, Web, `media-delivery`), Google Chrome pour Playwright |
| Contrôle préalable | `scripts/preflight-phase2.2.4.ps1` (lecture seule, bloquant) : **toutes les conditions réunies** (code 0, journal `preflight-2.2.4-20261201-223859.log`) — mémoire disponible 2,6 Go (≥ 2), marge d'engagement 33,1 Go (≥ 4) ; signatures daily 28198 chargées = disque = version officielle, 21,2 h (âge + 5 h < 47 h) ; aucune validation concurrente ; volumes et services présents ; pilote PAB en brouillon |

### 3.1 Les 57 contrôles 2.2.6-a

| Groupe | Contrôles | Résultat |
|---|---|---|
| Préalables | `controle_prealable_conditions_reunies`, `branche_2_2_6a`, `git_sans_modification_locale`, `migrations_historiques_inchangees`, `aucune_migration_ajoutee`, `fichiers_2_2_6a_presents` | 6 / 6 |
| Non-régression | `non_regression_2_2_4_et_anterieures`, `sauvegarde_worker_arrete_non_redemarre` | 2 / 2 |
| Tests propres | `pytest_2_2_6a_m1_m3_m5_e11_e14`, `pytest_editorial_non_regression`, `vitest_editorial` | 3 / 3 |
| Parcours éditoriaux | `preparation_donnees_fictives_non_medicales`, 29 `e2e_edition_E-…`, `playwright_29_parcours_editoriaux_sans_echec_ni_saut`, `captures_fr_en_bureau_mobile`, `captures_et_rapports_sans_secret`, `editions_fictives_archivees`, `fichiers_temporaires_retires` | 35 / 35 |
| Intégrité | `aucun_volume_supprime`, `aucune_donnee_perdue`, `aucun_objet_s3_perdu`, `migration_toujours_0012`, `toujours_79_tables`, `aucun_role_ni_permission_ajoutes`, `aucune_publication_medicale`, `aucun_contenu_fictif_publie_residuel`, `pilote_pab_en_brouillon`, `aucun_secret_dans_git`, `aucune_url_publique_ni_presignee` | 11 / 11 |
| **Total** | | **57 / 57, 0 échec** |

Le passage précédent (2026-12-01 12 h 22, `1d835dd`, 56 / 57) reste consigné à titre historique : ses deux causes
(C8, C9) sont corrigées ; **aucun de ses résultats n'est réutilisé** pour `8580fbc`.

## 4. Résultats détaillés des tests (passage du 2026-12-01 22 h 38)

Chaque suite est présentée séparément ; un test qui exerce plusieurs cas n'est compté qu'une fois.

| Suite | Résultat | Source |
|---|---|---|
| pytest 2.2.6-a (`test_editorial_ui_266a.py` : M1, M3, M5, E-11, E-14, refus E-02/E-05/E-13/E-15/E-27) | **13 / 13** | journal 2.2.6-a |
| pytest éditoriaux existants (`test_editorial.py`, 2.2.2-b et suivantes) | **30 / 30** | journal 2.2.6-a |
| Vitest éditorial (`tests/editorial.test.tsx`) | **18 / 18** | journal 2.2.6-a |
| Playwright éditorial (`e2e/edition.spec.ts`, Google Chrome, FR/EN, bureau et mobile) | **29 / 29**, 0 sauté, 0 instable ; 12 captures (FR 8, EN 2, mobile 2), sans secret | journal 2.2.6-a |
| Contrôles axe (WCAG 2.2 AA) | exécutés dans les parcours éditoriaux (dont E-22 : écrans vides et d'erreur), médias et apprenant ; aucune violation | journaux 2.2.6-a, 2.2.3-e, 2.2.4 |
| Parcours apprenant (`apprentissage.spec.ts`) | **22 / 22**, 0 sauté, 0 instable | journal 2.2.4 |
| Parcours médias (`medias.spec.ts`, pile réelle) | **24 / 24**, 0 sauté, 0 instable | journal 2.2.3-e |
| Tests antivirus réels | **19 tests**, dont **EICAR** détecté par le vrai ClamAV ; parcours e2e 12 : média infecté bloqué, jamais servi ni rattachable | journal 2.2.3-e (relayé par 2.2.6-a) |
| pytest complets (pile réelle) | **501 tests, 0 échec**, aucun ignoré hors Mailpit | journal 2.2.4 |
| Vitest complet | **96** réussis (dont 14 du parcours apprenant) | journal 2.2.4 |
| Build de production Next.js | réussi | journal 2.2.4 |
| D14 (rôles PostgreSQL) | **23 / 23** | `d14-20261201-224243.log` |
| R3 (identités S3) | **32 / 32** | `r3-20261201-224236.log` |

Les 90 exécutions éditoriales (13 + 30 + 18 + 29) sont des **exécutions de tests**, pas 90 exigences distinctes :
la correspondance avec les exigences est celle du § 5.

**Tests ignorés.** Aucun dans les suites 2.2.6-a, 2.2.4 (501 pytest), 2.2.3-e (24 parcours) et apprenant
(22 parcours). Dans la seule chaîne 1.2, ignorés **par conception** : les tests pytest de médias exigeant ClamAV
et S3 réels (56 lignes `SKIPPED`), dont les équivalents obligatoires s'exécutent sur la pile réelle (2.2.3-c,
2.2.3-d, R3 et suite complète de 501 tests) ; et 1 parcours Playwright 1.2 (catalogue sur données de démonstration
de la CI, aucun programme publié sur le poste), couvert en CI et par les parcours apprenant 02, 05 et 06.

## 5. Couverture des 40 cas E-01 à E-40

Vérifiée dans le code des tests de `8580fbc` : **40 / 40 cas couverts**.

| Cas | Exécuté par |
|---|---|
| E-01 à E-13, E-15 à E-23, E-26 à E-36, E-40 (34 cas) | `apps/web/e2e/edition.spec.ts` (29 tests ; plusieurs cas par test, identifiants dans les titres) |
| E-11, E-14 | `test_editorial_ui_266a.py` (E-14 uniquement en API : la règle s'applique à la soumission) |
| E-02, E-05, E-13, E-15, E-27 | aussi en API (`test_editorial_ui_266a.py`) |
| E-24 | 24 parcours médias (non-régression) |
| E-25 | 22 parcours apprenant (non-régression) |
| E-37 | job CI « Design system (contrastes WCAG) » ; contrôles axe des parcours |
| E-38 | job CI « Audit des dépendances » ; **aucune dépendance ajoutée** par 2.2.6-a (`package.json` inchangé ; le seul changement du verrou vient de `main`, § 6) |
| E-39 | ce passage Windows complet, incluant `sauvegarde_worker_arrete_non_redemarre` |

## 6. Audits de sécurité et correction npm (PR #25)

| Élément | Valeur |
|---|---|
| Vulnérabilité initiale | **GHSA-ghv9-86vm-4v8m** (avis npm 1250823) — `cross-spawn` : injection de commande sous Windows lors du lancement de fichiers batch (CWE-78), **critique** ; aucun CVE dans les données du registre |
| Chaîne | `@nurselearn/web` → `eslint@9.39.5` (devDependency) → `cross-spawn@^7.0.6` ; outillage de développement, absent du bundle et des images |
| Version vulnérable | 7.0.6 (plage affectée `>=7.0.0 <7.1.0`) |
| Version corrigée **réellement intégrée** | **7.1.2** — vérifiée dans `apps/web/package-lock.json` de `8580fbc` (résolution `registry.npmjs.org/cross-spawn/-/cross-spawn-7.1.2.tgz`, intégrité sha512 `8BPK2r+s…`, recalculée sur l'archive) et par `npm ls` (`eslint@9.39.5 → cross-spawn@7.1.2`) |
| PR et commits | PR **#25**, commit `f6071a1`, fusion `68e23a2` (manuelle) ; intégré dans la branche par `8580fbc` (fusion sans conflit, seul `package-lock.json` change) |
| Audit avant | 1 critique |
| Audit après | `found 0 vulnerabilities` (critique 0, élevée 0, modérée 0, faible 0) — poste Windows (`phase2.1-20261201-224300.log`) et CI |
| ESLint | compatible (`^7.0.6` respecté, `npm run lint` sans erreur, aucun override) |
| `npm ci` | réussi (installation reproductible), `npm ls --all` sans dépendance invalide |
| pip-audit | aucune vulnérabilité connue |

## 7. Non-régression complète (même passage, 0 échec partout)

| Étape | Contrôles | | Étape | Contrôles |
|---|---|---|---|---|
| 2.2.4 | 77 / 77 | | 2.2.3-a | 18 / 18 |
| 2.2.3-e (e3) | 85 / 85 | | 2.2.2-c | 11 / 11 |
| 2.2.3-d | 30 / 30 | | 2.2.2-b | 12 / 12 |
| R3 | 32 / 32 | | 2.2.2-a | 16 / 16 |
| D14 | 23 / 23 | | 2.2.1 | 16 / 16 |
| 2.2.3-c | 30 / 30 | | 2.1 (dont npm audit, pip-audit) | 42 / 42 |
| 2.2.3-b | 19 / 19 | | 1.2 | 52 / 52 |

Aucune ligne `[FAIL]` dans les journaux de ce passage.

## 8. Contrôle de sauvegarde `sauvegarde_worker_arrete_non_redemarre`

**Réussi et réellement exécuté dans le passage complet** (étape 2.2.4 du passage du 2026-12-01 22 h 38) :

- worker antivirus **arrêté avant** la sauvegarde (`exited`) ;
- **toujours arrêté après** la procédure (`exited`) : la procédure ne l'a ni arrêté ni redémarré ;
- **aucun redémarrage involontaire** ; il n'est relancé qu'ensuite, explicitement par le script de validation
  (`running/healthy`) ;
- contrôles associés réussis : sauvegarde avec échec volontaire puis reprise du worker (tâches Redis conservées,
  flux 187, 0 en attente), sauvegarde concurrente refusée (code 3, worker non interrompu), restauration isolée
  conforme (tables, rattachements, empreintes, sains, quarantaine, états, verdicts, D14, `verify_head`) ;
- **aucune perte de données** ni **d'objet S3** (§ 9).

Ce contrôle **quitte la liste des validations en attente** et **reste dans toutes les non-régressions futures**.
**E3-3 reste ouvert** : sa réussite ne prouve pas une sauvegarde atomique entre PostgreSQL et RustFS.

## 9. Intégrité des données et des objets

| Contrôle | Avant | Après |
|---|---|---|
| Volumes Docker | 5 | 5 (aucun disparu) |
| Données (users, user_roles, organizations, programs, lesson_versions, program_releases, media_assets, enrollments, learning_events, audit_logs, medical_references, editorial_decisions) | 121 144 5 21 151 22 218 27 98 3805 3 611 | 124 147 5 25 175 28 238 30 112 4171 6 729 (hausses uniquement : données fictives des parcours) |
| Objets S3 (quarantaine / sains) | 141 / 119 | 154 / 131 |
| Tables ; migration | 79 ; 0012 | 79 ; 0012 |
| Rôles applicatifs, permissions, attributions, rôles PostgreSQL | 6 / 18 / 37 / 3 | 6 / 18 / 37 / 3 |
| Éditions médicales publiées ; contenus fictifs publiés résiduels | 0 ; — | 0 ; 0 / 0 / 0 |
| Pilote PAB | brouillon | brouillon |

Aucun secret dans Git, aucune URL publique ni présignée.

## 10. Périmètre révisé, approuvé le 2026-12-02

L'audit avant push (2026-12-02) a comparé le code au plan approuvé (§ 4 de [PHASE2.2.6A-PLAN](PHASE2.2.6A-PLAN.md)) et
constaté que des éléments prévus n'avaient pas été développés. **Le porteur de projet a retenu le report (option A)
le 2026-12-02** et préservé intégralement le code validé `8580fbc` (aucune modification fonctionnelle ni de test
après ce commit).

| Élément | Statut |
|---|---|
| Relecture (file filtrable, consultation, comparaison, historique, soumission, correction, approbation) | **Livrée et testée** |
| Sources (liste, recherche, filtres, création, vérification, retrait) | **Livrée et testée** |
| Composition des **éditions** (brouillon, versions de module approuvées, prérequis, contrôles M3, publication non médicale) | **Livrée et testée** |
| Composition d'une **version de module** | **Reportée avec approbation** → 2.2.6-b1 |
| Création et modification des brouillons de module depuis l'interface prévue | **Reportée avec approbation** → 2.2.6-b1 |
| Sélection des versions de leçon par langue | **Reportée avec approbation** → 2.2.6-b1 |
| Archivage des versions depuis le Web | **Reporté avec approbation** → 2.2.6-b2 |
| Abandon des versions depuis le Web | **Reporté avec approbation** → 2.2.6-b2 |
| M2, M6, M7, M8 | Reportés (Q-W1) |
| Éditeur de blocs de leçon | Hors 2.2.6-a (reste de 2.2.6) |

**Portée des preuves.** La validation **57 / 57 reste valable pour le commit fonctionnel testé** (`8580fbc`). La
couverture **E-01 à E-40 (40 / 40) reste valable pour les exigences réellement définies dans le plan de test** ; elle
**ne prouve pas** la livraison de fonctionnalités absentes de ce plan. Un résultat global de tests réussi ne suffit
pas à déclarer un périmètre complet : d'où la matrice de traçabilité exigée pour les phases suivantes
([feuille de route](06-roadmap.md), [plan 2.3](PHASE2.3-PLAN.md) § 6).

**Dépendances.** 2.2.6-b est **obligatoire avant 2.3.3** ; elle ne bloque pas intrinsèquement 2.3.1 ni 2.3.2. Le
rattachement effectif des quiz aux versions de module reste dans le périmètre de 2.3.3.

## 11. Défaut ENC-01 (non bloquant)

| Élément | Constat |
|---|---|
| Symptôme | libellé `e2e_12 12 mÃ©dia infectÃ© (EICAR, vrai ClamAV) : bloquÃ©, …` au lieu de « média infecté … bloqué » |
| Où | **déjà présent dans le journal 2.2.3-e** e3 (`phase2.2.3e-20261201-224223.log`, ligne 87) ; le script 2.2.6-a le **relaie** à l'identique (dans la console, il apparaît après la ligne 2.2.3-d, mais il ne provient pas du journal 2.2.3-d) |
| Test | **réussi** (EICAR détecté et bloqué) |
| Lecture UTF-8 des journaux | fonctionnelle : le script 2.2.6-a relaie fidèlement une ligne déjà mal encodée à la source |
| Portée | limitée au libellé selon les observations disponibles |
| Cause | **probable, à confirmer** : lecture `Get-Content` sans `-Encoding UTF8` dans `validate-phase2.2.3e.ps1` (rapport JSON de Playwright, UTF-8 sans BOM, lu sous Windows PowerShell 5.1) |
| Traitement | défaut de maintenance **non bloquant** ; correction **reportée** à une maintenance ciblée ; **aucun script de validation modifié** ; code validé `8580fbc` préservé |

## 12. Risques résiduels

Libellés conservés tels qu'établis dans les validations antérieures ; **aucun risque de sécurité n'est fermé**.

| Risque | État |
|---|---|
| R1 — Migrations exécutées avec des privilèges élevés | Conservé ([D14-RESIDUAL-RISKS](D14-RESIDUAL-RISKS.md)) |
| R2 — Lecture large des tables par l'API | Conservé ; M3 n'ajoute aucun droit (`nl_validate_release_v2` déjà exécutable par `nl_api`) |
| R3-1 — L'API peut remplacer ou supprimer tout objet de quarantaine | Conservé |
| R3-2 — Le worker peut modifier ou supprimer des objets sains | Conservé |
| R3-3 — Clé racine RustFS dans `.env` local | Conservé |
| R3-4 — Compatibilité RustFS à revérifier à chaque version | Conservé |
| D3-2 — Diffusion en `nl_api` (lecture large) | Conservé |
| D3-4 — Pas de nouvelle analyse périodique des médias sains | Conservé |
| D3-5 — Limite par adresse partagée API/diffusion | Conservé |
| D3-7 — Intégrité par métadonnée seulement | Conservé (réduit par la restauration vérifiée) |
| E2-1 — Octets en tampon livrés après une révocation | Conservé |
| E3-1 — Sauvegarde lit la quarantaine avec `nl-media-scanner` | Conservé |
| E3-2 — Clé de sauvegarde dans `.env` local ; aucune copie hors site | Conservé |
| E3-3 — Sauvegarde manuelle, non atomique entre base et objets | **Conservé (ouvert)** |
| E3-4 — Comptes de test conservés dans la base de développement | Conservé ; comptes `…@example.test` des parcours éditoriaux ajoutés |
| L6 — Dépendance à la publication des signatures ClamAV | Conservé |
| L7 — Nouveaux téléversements pendant une péremption | Conservé |
| L8 — Mémoire du poste Windows de validation | Conservé (contrôle préalable bloquant, réussi pour ce passage) |
| L9 — Journal Docker de clamd tronqué | **Résolu** (28/11) |
| L10 — Audit des anciens journaux | Conservé |
| L11 — Anomalie persistante réécrite dans l'audit | Conservé |
| A1 à A18 — Risques de l'architecture d'évaluation ([PHASE2.3-SECURITY](PHASE2.3-SECURITY.md) § 7) | Conservés ; non concernés par 2.2.6-a (aucun développement d'évaluation) |
| D9 — MFA des relecteurs et administrateurs absente | Conservé — bloque toute publication réelle |
| D10 — Validation médicale indépendante absente | Conservé — bloque toute publication réelle |
| Audit de sécurité externe | Conservé (bloquant) |
| **ENC-01** — Libellé mal encodé dans le journal 2.2.3-e | **Nouveau**, défaut de maintenance non bloquant (§ 11) |

Risques propres à l'interface éditoriale (plan § 6), avec le statut **effectivement démontré** par ce passage — ils
sont atténués, non éliminés :

| Risque | Démonstration |
|---|---|
| W1 — Autorisation déduite de l'affichage | E-27 (appels directs refusés par l'API), E-02, E-05 ; pytest |
| W2 — Confusion compte de test « relecteur » / relecteur médical qualifié | E-01/E-40 (bandeau de démonstration) ; comptes fictifs ; D10 ouvert |
| W3 — Fiabilité d'une source déduite de son URL | E-13, E-34, E-35 (« vérifiée » seulement avec `verified_by` et `last_verified_at`) |
| W4 — Publication d'une édition incomplète ou médicale | E-15, E-30, E-31, E-33 ; aucune édition médicale publiée |
| W5 — Conflit de modification concurrente perdu | E-17 (ETag périmé → 412) |
| W6 — Fuite d'informations d'un autre établissement | E-03, E-28 |
| W7 — Régression des parcours médias ou apprenant | 24 / 24 et 22 / 22 |
| W8 — Réauthentification fréquente gênante | E-26 (réauthentification exigée) ; aucun assouplissement |
| W9 — Brouillon d'édition incohérent accepté jusqu'à la soumission | E-10, E-11, E-14 : annoncé par M3, refusé à la soumission |
| W10 — Parcours de validation proches des limites de débit | 5 connexions, rythme ; 29 / 29 sans 429 ; limites inchangées |
| W11 — Vulnérabilité `cross-spawn` | **corrigée** par la PR #25 (§ 6) |

## 13. Conditions avant production

Inchangées et non remplies : D9 (MFA), D10 (validation médicale indépendante), audit de sécurité externe, R3
(secrets en coffre, rotation, WORM), D3-2/D3-4, sauvegardes de production cohérentes (E3-1 à E3-3), L1 (limites de
débit de la progression), AIPD et politique de rétention de l'historique d'apprentissage. Le projet **n'est pas
prêt pour la production**.
