# Validation — Phase 2.2.6-b (composition des versions de module, archivage et abandon)

> **État au 2026-12-16 : validée sous Windows (deuxième passage, commit `3563d47`), branche non poussée.**
> Premier passage Windows : **non réussi** (§ 3). Deuxième passage : **77 PASS, 0 FAIL, 0 BLOCKED** (§ 5).
> Reste en attente : la CI GitHub 8/8 de la branche fonctionnelle (exige un push, non autorisé à ce jour).
> Quatre exigences restent des **écarts de couverture à examiner** (B1-14, B3-05, B3-06, S-11 ; § 7).

Branche `phase-2.2.6b-module-composition`, issue de `main` `83feecb` (après la PR documentaire #30, D-B6).
Plan : [PHASE2.2.6B-PLAN](PHASE2.2.6B-PLAN.md) · Matrice : [PHASE2.2.6B-TRACEABILITY](PHASE2.2.6B-TRACEABILITY.md).
Les journaux cités sont dans `docs/validation-logs/` sur le poste Windows (hors Git, non modifiés).

## 1. Périmètre modifié

| Domaine | Fichiers |
|---|---|
| Interface Web | `edition/modules/[id]/page.tsx`, `edition/modules/[id]/versions/[vid]/page.tsx` (nouvelle), `relecture/[kind]/[id]/page.tsx`, `editions/[id]/page.tsx`, `components/edition/{ModuleVersionEditor,LifecycleActions,PendingSubmit}.tsx`, `EditorialUi.tsx`, `lib/{editorial,editorial-actions,editorial-pending,i18n-edition}.ts` |
| Tests | `services/api/tests/api/test_editorial_266b.py`, `apps/web/tests/module-versions.test.tsx`, `apps/web/e2e/edition-266b.spec.ts`, `apps/web/playwright.config.ts` (projet `chrome-266b`), `scripts/e2e_266b_setup.py` |
| Validation Windows | `scripts/validate-phase2.2.6b.ps1` ; `validate-phase2.3.1.ps1`, `validate-phase2.2.6a.ps1`, `validate-phase2.2.4.ps1` (acceptation de la branche 2.2.6-b dans la chaîne ; aucun contrôle retiré, aucun seuil changé) |
| **Non modifiés** | `database/` (aucune migration, 0013 intacte, aucune 0014), `services/api/app/` (aucun endpoint, permission, statut ni logique), Alembic, dépendances, workflows CI, `components/media/ReauthCard.tsx` |

## 2. Résultats locaux (conteneur de développement, avant Windows)

tsc, ESLint, Prettier : 0 erreur ; build Next.js réussi ; Vitest 114/114 ; pytest 2.2.6-b 19/19 et non-régression API
181 réussis (113 sautés faute de RustFS, ClamAV, Mailpit dans le conteneur, **non comptés comme réussis**) ;
Playwright 2.2.6-b 13/13 et 2.2.6-a 29/29. Ces résultats ne remplacent pas la validation Windows.

## 3. Premier passage Windows — NON RÉUSSI (historique, non réécrit)

| Élément | Valeur |
|---|---|
| Journal | `phase2.2.6b-20261214-172605.log` (conservé intégralement) |
| Commit | `bd890dc` |
| Contrôles | 66 : **56 réussis**, 10 en échec |
| Défauts de scripts (2) | `comptes_inchanges_apres_preuve_negative` (empreinte de référence relevée avant un redémarrage légitime de la pile, qui re-sale les vérificateurs) ; `donnees_fictives_closes_par_le_workflow` = 0\|0\|1 (versions de leçon publiées non clôturées) |
| Blocage mémoire (8) | mémoire disponible **1,1 Go** après les parcours Chrome/Node ; contrôle préalable de la chaîne refusé ; chaîne de non-régression **non exécutée** ; 8 contrôles dérivés négatifs |
| Verdict | **validation globale non réussie** |

Aucun échec du produit n'a été identifié dans les tests effectivement exécutés (19 pytest, 54 éditoriaux, 36 Vitest,
13 parcours Playwright avec axe), mais ces résultats ne constituaient pas une validation complète.

## 4. Corrections du dispositif — commit `3563d47`

Fichiers modifiés : `scripts/validate-phase2.2.6b.ps1`, `scripts/e2e_266b_setup.py` (seuls autorisés).

- **Douze étapes** : contrôles préalables, inventaire, sauvegarde chiffrée, restauration isolée, nettoyage des
  ressources de restauration, services, mémoire, ClamAV, **chaîne complète avant** les tests Chrome/Node, tests
  2.2.6-b, clôture des données fictives, intégrité.
- **Deux attentes mémoire** (avant la chaîne, avant les tests 2.2.6-b) : mesure toutes les **30 s**, **10 min** au
  plus, seuil **2,5 Go inchangé**, même unité que le contrôle préalable (octets / 1024³, une décimale) ; mémoire
  insuffisante ⇒ contrôles BLOCKED, jamais de lancement forcé, aucun processus arrêté, aucune ressource réduite.
- **ClamAV** revérifié après l'attente : versions disque, clamd et worker, date de génération, âge + 5 h < 47 h
  (âge initial < 42 h) ; contrôle de fin de passage ; limite applicative de 48 h inchangée.
- **Empreintes de comptes** : niveau A (début ↔ fin ; seuls les vérificateurs re-salés dont la connexion réelle est
  vérifiée sont tolérés et documentés à part) ; niveau B (juste avant ↔ juste après la preuve négative, égalité
  stricte, puis connexions réelles de `nl_api` et `nl_media_scanner`). Aucune valeur d'empreinte journalisée.
- **Clôture des données fictives** des trois types (éditions, puis versions de module, puis versions de leçon) :
  inventaire en lecture seule (identifiant, type, auteur, portée, état, références, provenance) ; **provenance**
  exigeant trois marqueurs (code `e2e_<8 hex>`, titre exact d'un module fictif 2.2.6-b, créateur `@example.test`),
  jamais le seul nom d'un compte ; refus `in_use` / `transition_forbidden` jamais contournés ; objet hors périmètre
  signalé et non traité ; **idempotence** (objet déjà archivé non retouché) ; aucune suppression.
- **États PASS / FAIL / BLOCKED**, BLOCKED jamais compté réussi ; **codes de sortie 0 / 1 / 4** ; six causes d'arrêt
  distinctes (mémoire, signatures anciennes, signatures incohérentes, service, test, dispositif) ; ligne dupliquée
  du contrôle préalable retirée.
- **Double BOM** introduit pendant la préparation du correctif, détecté par le banc de tests et corrigé avant le
  commit (un seul BOM UTF-8, compatible PowerShell 5.1).

Tests ciblés :
- **Banc PowerShell 5.1 sous Windows : 37/37** (encodage ; syntaxe des quatre scripts ; mémoire suffisante d'emblée,
  qui remonte, insuffisante après 10 min, seuil strict, aucun lancement forcé ; empreintes niveaux A et B ;
  comptage PASS/FAIL/BLOCKED et codes de sortie ; six causes ; ligne dupliquée retirée). Banc non versionné.
- **API et PostgreSQL de test réels** (conteneur) : clôture des trois types ; version citée par une édition publiée
  protégée ; édition témoin hors marqueurs signalée hors périmètre ; seconde exécution sans transition ni décision
  ajoutée ; historique conservé ; détection réelle d'un re-salage, d'un changement d'attribut et de privilège.

## 5. Deuxième passage Windows — RÉUSSI

| Élément | Valeur |
|---|---|
| Journal | `phase2.2.6b-20261215-232609.log` ; captures `captures-2.2.6b-20261215-232609` (**15**) |
| Commit testé | `3563d47c2d867a16a8e6988ecd54036e99278a20` |
| Début / fin / durée | 2026-12-15 23:26:09 (heure de Toronto) / 2026-12-16 ≈ 01:04 / **98 min** |
| Résultat | **77 PASS, 0 FAIL, 0 BLOCKED** — « VALIDATION RÉUSSIE » |

### 5.1 Correspondance des 66 contrôles initiaux et des 77 contrôles finaux

62 contrôles sont identiques dans les deux passages. Quatre entrées anciennes sont remplacées ou dédoublées
(7 entrées nouvelles) et 8 contrôles nouveaux s'ajoutent : 66 − 4 + 7 + 8 = 77.

| Ancienne entrée (J1) | Nouvelle(s) entrée(s) (J2) | Exigence conservée |
|---|---|---|
| `garde_ev3_refuse_le_cluster_applicatif` | `preuve_negative_garde_ev3` | refus de la garde avant toute instruction |
| `comptes_inchanges_apres_preuve_negative` | `preuve_negative_empreintes_strictement_egales`, `preuve_negative_connexions_reelles` | aucun effet de la preuve sur les comptes (désormais égalité stricte) |
| `donnees_fictives_closes_par_le_workflow` | `donnees_fictives_inventaire_et_cloture`, `donnees_fictives_0_0_0`, `donnees_fictives_cloture_idempotente` | clôture par le workflow, 0\|0\|0 |
| `comptes_applicatifs_conformes` | `comptes_et_privileges_conformes_niveau_a` | conformité finale des comptes et privilèges |

Contrôles nouveaux (8) : `ressources_de_restauration_nettoyees`, `services_10_sur_10`, `memoire_avant_chaine`,
`signatures_coherentes_disque_clamd_worker`, `signatures_fraiches_avant_chaine`, `controle_prealable_avant_chaine`,
`memoire_avant_tests_2_2_6b`, `signatures_fraiches_fin_de_passage`. Aucune exigence de validation n'a disparu : chaque
ancienne entrée a au moins un successeur couvrant la même exigence, de façon égale ou plus stricte.

### 5.2 Résultats fonctionnels (sans double comptage)

| Ensemble | Résultat | Note |
|---|---|---|
| pytest 2.2.6-b | **19/19** | dont **5** de concurrence et **8** adversariaux (sous-ensembles des 19) |
| pytest éditorial de non-régression | **54/54** | 13 (2.2.6-a) + 30 (API éditoriale) + 11 (parcours) |
| Vitest | **36/36** | `module-versions.test.tsx` et `editorial.test.tsx` |
| Playwright + axe | **13/13**, 0 saut, 0 instable | Google Chrome, FR/EN, bureau et mobile |

- **B1** (composition) : création vide et par recopie, composition FR/EN, ordre, juridiction et avertissement, 412,
  lecture seule, isolation — prouvés ; **comparaison de versions de module non testée** (écart B1-14).
- **B2** (archivage, abandon) : trois types, confirmation, annulation, réauthentification, `in_use`, concurrence,
  journalisation de l'acteur réel, aucune suppression — prouvés.
- **B3** (interface et tests) : FR/EN, mobile 390 px, clavier, axe, erreurs, conflits, succès — prouvés ;
  **état de chargement** non observé (B3-05) et **états vides** partiellement testés (B3-06).
- **axe** : aucune violation détectée (wcag2a, 2aa, 21a, 21aa, 22aa) sur les écrans parcourus ; ce n'est **pas** une
  certification WCAG 2.2 AA (contrastes contextuels, lecteurs d'écran réels et contenu non parcouru non couverts).

### 5.3 Chaîne de non-régression (exécutée réellement dans ce passage)

Les scripts antérieurs ne connaissent que PASS et FAIL ; « bloqués » est donc sans objet pour eux (0). Le nombre de
contrôles est celui que chaque script déclare pour lui-même dans J2.

| Validation | Journal (ce passage) | Contrôles | Réussis | Échecs | Bloqués | Résultat |
|---|---|---|---|---|---|---|
| 2.3.1 | `phase2.3.1-20261215-233217.log` | 60 | 60 | 0 | — | réussie |
| 2.2.6-a | `phase2.2.6a-20261215-233805.log` | 58 | 58 | 0 | — | réussie |
| 2.2.4 | `phase2.2.4-20261215-233840.log` | 78 | 78 | 0 | — | réussie |
| 2.2.3-e (e3) | `phase2.2.3e-20261215-233958.log` | 86 | 86 | 0 | — | réussie |
| 2.2.3-d | `phase2.2.3d-20261215-234006.log` | 31 | 31 | 0 | — | réussie |
| R3 | `r3-20261215-234014.log` | 33 | 33 | 0 | — | réussie |
| D14 | `d14-20261215-234022.log` | 23 | 23 | 0 | — | réussie |
| 2.2.3-c | `phase2.2.3c-20261215-234029.log` | 31 | 31 | 0 | — | réussie |
| 2.2.3-b | `phase2.2.3b-20261215-234030.log` | 19 | 19 | 0 | — | réussie |
| 2.2.3-a | `phase2.2.3a-20261215-234031.log` | 18 | 18 | 0 | — | réussie |
| 2.2.2-c | `phase2.2.2c-20261215-234032.log` | 11 | 11 | 0 | — | réussie |
| 2.2.2-b | `phase2.2.2b-20261215-234033.log` | 12 | 12 | 0 | — | réussie |
| 2.2.2-a | `phase2.2.2a-20261215-234034.log` | 16 | 16 | 0 | — | réussie |
| 2.2.1 | `phase2.2.1-20261215-234035.log` | 16 | 16 | 0 | — | réussie |
| 2.1 | `phase2.1-20261215-234036.log` | 42 | 42 | 0 | — | réussie |
| 2.0 | **aucun journal propre** (voir ci-dessous) | — | — | — | — | couverte indirectement |
| 1.2 | `phase1.2-20261215-234325.log` | 53 | 53 | 0 | — | réussie |

**Phase 2.0.** `validate-phase2.0.ps1` n'est pas appelé par la chaîne (mécanisme existant, identique aux passages
précédents ; le libellé « 2.0 » de la synthèse 2.2.6-b reprend la liste approuvée mais ne signifie pas une exécution
autonome). Ses contrôles sont couverts : verrou npm, `npm audit`, `pip-audit`, Ruff, mypy, ESLint, Prettier,
TypeScript par `validate-phase2.1.ps1` (mêmes contrôles, même nom) ; ses contrôles HTTP (en-têtes, CSP à nonce,
X-Frame-Options, absence de X-Powered-By, limite de débit, X-Forwarded-For non approuvé, 404) par les tests
automatisés exécutés dans 1.2 (`test_api.py` : `test_security_headers_and_csp`, `test_rate_limit*`,
`test_forwarded_for_ignored_from_untrusted_peer` ; Playwright `securite.spec.ts`) et le contrôle
`api_entetes_securite` de 1.2. Ce n'est pas une exécution du script 2.0 lui-même ; aucune exigence 2.0 n'est
toutefois restée sans test exécuté.

Sauts constatés (préexistants, non liés à 2.2.6-b) : dans 1.2, pytest 538 réussis et 59 sautés (tests exigeant le
cluster de test isolé, exécutés ailleurs dans la chaîne : 597 tests, 0 échec, contrôle `pytest_sans_echec` de 2.2.6-a) ;
Playwright standard « 1 skipped » (parcours de démonstration conditionné à `E2E_DEMO`, identique depuis le 2026-12-03).

Preuves réelles confirmées dans ce passage : **ClamAV réel et EICAR** (`eicar_detecte_par_clamav_reel`, 2.2.3-c ;
repris par 2.2.3-d) ; **parcours médias** (2.2.3-e : 24 parcours, 158 tests pytest e1) ; **parcours apprenants**
(2.2.4 : 24 parcours) ; **D14** (23 contrôles) ; **R3** (33 contrôles, dont 9 tests adversariaux RustFS réels) ;
**EV-3** (`garde_refuse_le_cluster_applicatif` dans 2.3.1, preuve négative isolée dans 2.2.6-b) ;
**`sauvegarde_worker_arrete_non_redemarre`** (§ 5.4).

### 5.4 Anomalie d'affichage résiduelle (visuelle, non bloquante)

Dans J2, la ligne `sauvegarde_worker_arrete_non_redemarre` répète « => [PASS] sauvegarde_worker_arrete_non_redemarre »
quatre fois : chaque script enchaîné recopie la ligne du script qu'il appelle. Vérifications :
- contrôle **réellement exécuté** dans 2.2.4 (`phase2.2.4-20261215-233840.log`, ligne 36, valeur d'origine) ;
- worker **arrêté** pendant la sauvegarde (`avant=exited/ ; après la procédure=exited/`), arrêt gracieux, 0 analyse en
  cours (`backup-restore-20261216-005032.json` : `arret_gracieux=True`, `code_de_sortie=0`) ;
- worker **relancé** ensuite par la validation, état final **sain** (`running/healthy`) ;
- le PASS de 2.2.6-b est lu dans le groupe `=> \[(PASS|FAIL)\]` de la **dernière** occurrence de la ligne, dont toutes
  les répétitions sont PASS ; il ne dépend pas du texte dupliqué.
Anomalie classée **visuelle et non bloquante** ; script non modifié dans ce commit.

### 5.5 Version fictive résiduelle du premier passage

Requête en lecture seule (SELECT seul, aucune écriture) sur `editorial_decisions` pour
`e7317643-86a3-446a-8171-3da2f9cf8141` (version de leçon du module fictif `e2e_5e6ffc35` « Module fictif —
Publication 2.2.6-b », programme `e2e-76251e-6ca1b2`) :

| Date (UTC) | Décision | Transition | Acteur | Motif |
|---|---|---|---|---|
| 2026-12-14 22:37:18 | submitted | draft → medical_review | `e2e-parcours-266b-auteur@example.test` | — |
| 2026-12-14 22:37:18 | approved | medical_review → approved | `e2e-parcours-266b-relecteur@example.test` | — |
| 2026-12-14 22:37:18 | published | approved → published | `e2e-parcours-266b-relecteur@example.test` | — |
| 2026-12-16 04:39:55 | archived | published → archived | `e2e-parcours-relecteur@example.test` | « Fin des parcours fictifs 2.2.4 » |

Historique conservé, transitions toutes autorisées par le workflow, une seule décision d'archivage, aucune
transition artificielle. **Corrélation** : 04:39:55 UTC = 23:39:55 (Toronto), entre le début de 2.2.4 (23:38:40) et
celui de 2.2.3-e (23:39:58) ; le journal 2.2.4 contient, ligne 18, `reliquats_fictifs_archives_avant_non_regression
{"versions_archived": 1}` ; l'acteur et le motif sont ceux du nettoyage des parcours 2.2.4. Le nettoyage 2.2.4
(existant) est donc l'auteur de l'archivage. **Limite** : ce journal compte une version sans en donner
l'identifiant ; l'attribution repose sur la concordance de l'horodatage, de l'acteur, du motif et du compte, non sur
un identifiant écrit dans le journal. Constat : ce nettoyage existant clôt les versions fictives publiées de **tous**
les programmes `e2e-…`, y compris d'autres phases (sans risque ici, l'objet portant les trois marqueurs fictifs).

### 5.6 Intégrité applicative

Migration `0013_assessment_versioning`, une seule tête ; **84 tables, 225 clés étrangères, 220 index,
135 déclencheurs** ; **17 tables d'évaluation vides** ; **5 volumes** conservés ; aucune perte de données
préexistantes (compteurs avant `143 172 5 42 278 54 318 42 168 5687 17 1231`, après
`146 175 5 47 309 62 338 45 182 6147 20 1399` : hausses = données fictives, clôturées sans suppression physique) ;
aucun objet S3 perdu ; comptes et privilèges conformes (niveau A, aucun écart inattendu) ; connexions `nl_api` et
`nl_media_scanner` réussies ; re-salage légitime des deux vérificateurs (mot de passe inchangé) ; preuve négative EV-3
réussie avec égalité stricte des empreintes ; PAB Québec en brouillon ; aucune publication médicale réelle ;
données fictives 0|0|0.

Objets S3 : quarantaine **206 → 219**, sains **179 → 191**. Les 206 + 179 objets préexistants sont tous présents ;
les 13 + 12 objets ajoutés sont des médias **fictifs** des parcours médias et apprenants de la chaîne (2.2.6-b n'en
crée aucun). Les états de médias passent de 318 à 338 (dont 1 média « infecté » supplémentaire, issu des tests antivirus de la chaîne).

### 5.7 Antivirus (relevé historique de ce passage)

Signatures **28212** (construites le 2026-12-15 06:27 UTC) ; âge 22 h au départ, 22,1 h avant la chaîne, **23,6 h** en
fin de passage ; cohérence **disque = clamd = worker** ; aucun verdict artificiel ; aucun contournement ; seuils
inchangés (âge + 5 h < 47 h au départ, limite applicative 48 h). Ces valeurs ne prouvent pas la fraîcheur actuelle.

### 5.8 Sauvegarde et restauration

| Archive (chiffrée) | Moment | Restauration isolée |
|---|---|---|
| `nurselearn-media-20261215-232653.nlbk` (1 776 873 773 octets) | 2026-12-15 23:26:53, avant les tests | OK : `pg_restore`, tables identiques, révision 0013, 385 objets conformes au manifeste, états antivirus identiques, verdicts traçables, rattachements cohérents, permissions D14 conservées, propriétaire `nl_owner`, rôles sans mot de passe, `verify_head` 84/225/220/135 |
| `nurselearn-media-20261216-005032.nlbk` (1 896 620 913 octets) | 2026-12-16 00:50:32, dans la chaîne (après 0013) | OK : mêmes contrôles, 410 objets ; `restauration_privileges_nl_api_sans_exces` réussi |

Pour les deux : archive hors Git, clé absente du manifeste, base de travail inchangée, falsification et mauvaise clé
refusées, worker arrêté pendant la sauvegarde puis relancé. Ressources temporaires de restauration nettoyées
(`ressources_de_restauration_nettoyees` : aucun conteneur ni réseau `nl-restore-*` restant). Limite résiduelle :
**E3-3 (cohérence globale des sauvegardes) reste ouvert**.

### 5.9 Audits

`npm audit` : 0 vulnérabilité connue ; `pip-audit` : aucune vulnérabilité connue (2.1, dans la chaîne). Dette
d'outillage conservée, hors périmètre : ESLint 9.39.5 hors support, `eslint-config-next` 15.x, `whatwg-encoding`
obsolète (via jsdom). Aucune maintenance des dépendances dans cette phase.

## 6. Risques résiduels

Risques antérieurs conservés avec leur statut : EV-1, EV-2 (2.3.2) ; EV-3 limité au périmètre testé ; `test-db.ps1`
non exécuté sous Windows ; R1, R2, R3-1 à R3-4 ; D3-2, D3-4, D3-5, D3-7 ; E2-1, E3-1 à E3-4 (E3-3 ouvert) ; L6, L7,
L8, L10, L11 ; A1 à A18 ; Q-S5 ; W1 à W8 ; ENC-01 ; D9, D10 ; audit externe.

Nouveaux risques et limites de 2.2.6-b :

| ID | Description | Impact | Périmètre | Mesures existantes | Limite résiduelle | Traitement proposé |
|---|---|---|---|---|---|---|
| MV-1 | Suppression directe par l'API (`DELETE /module-versions/{id}`, `/lesson-versions/{id}`) d'un brouillon jamais soumis | perte d'un brouillon non soumis par appel direct | brouillons jamais soumis, détenteurs de `content:create` dans la portée | aucune exposition dans l'interface ; aucune action serveur DELETE ; refus 409 dès qu'une version a été soumise (test `test_s01`) ; If-Match exigé | capacité non retirée globalement (D-B2) | décider en phase ultérieure du retrait ou de la restriction de ces endpoints |
| MV-2 | Modèle collaboratif : tout détenteur de `content:create` dans la portée modifie ou abandonne le brouillon d'autrui | modification ou abandon par un co-auteur | brouillons d'une même portée | acteur réel journalisé (`editorial_decisions`, `audit_logs`) et affiché ; auteur d'origine conservé ; motif obligatoire | aucun verrou d'auteur | option future : verrou d'auteur ou notification |
| MV-3 | Comptes de **portée globale** : abandon possible des brouillons de tous les établissements | action interétablissements par un compte global | rôles attribués sans établissement | **accès global explicitement autorisé** : `nl_user_has_permission` (0003) et `AuthContext.can` traitent un rôle sans établissement comme global ; attribution réservée aux détenteurs de `user:manage` global (`nl_role_grant_allowed`, déclencheur `trg_user_roles_guard`, 0004) ; un `org_admin` ne peut attribuer qu'un formateur de son établissement ; isolation des comptes d'établissement prouvée (`test_s09`, G-12) | portée large par conception | revue des attributions globales ; option de portée restreinte |
| MV-4 | Juridiction affichée par référence courte (l'API ne fournit pas le code d'une juridiction depuis son identifiant) | lisibilité réduite pour l'éditeur | écrans de composition | « sans juridiction » distinguée ; avertissement de mélange ; contrôle bloquant à l'édition (S-06) | identification visuelle imparfaite | exposer l'identifiant dans `GET /jurisdictions` (exige une autorisation d'API) |
| MV-5 | Attentes liées à la limite de débit (300 requêtes/min par adresse, pile partagée) | validations plus longues ; un 429 peut renvoyer une session à la connexion (comportement existant) | validation et parcours | attente de 65 s et 4 s entre parcours ; limite jamais relevée | dépendance au rythme | adresses distinctes par client de test en validation |
| MV-6 | Répétition visuelle du texte de `sauvegarde_worker_arrete_non_redemarre` dans les journaux enchaînés | lecture du journal moins claire | journaux de validation | valeur d'origine vérifiable dans 2.2.4 ; verdict non affecté (§ 5.4) | cosmétique | n'extraire que le détail d'origine (correction de script soumise à autorisation) |

Audit des permissions globales : **aucun contournement** de l'isolation entre établissements n'a été découvert ;
l'accès global est intentionnel, explicite et soumis aux permissions requises.

## 7. Écarts de couverture à examiner (non déclarés testés)

B1-14 (comparaison de deux versions de module), B3-05 (état « envoi en cours »), B3-06 (états vides partiellement),
S-11 (désactivation du bouton ; la protection serveur est prouvée). Détail et propositions dans la matrice. Aucun
défaut n'a été observé ; leur traitement exige une autorisation.

## 8. Données de test

Fictives et non médicales (`@example.test`, programmes `e2e-<tag>-`, modules `e2e_<8 hex>`). Clôture par le
workflow (abandon motivé, archivage), historique conservé, **aucune suppression physique**.
