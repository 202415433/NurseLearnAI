# Sous-lot 2.2.6-a — Interface éditoriale ciblée (relecture, composition des éditions, sources)

> **Statut : plan, aucun développement autorisé.** Base : `main` `b13d1b2`. Objectif : livrer **uniquement** les
> écrans Web nécessaires à 2.3.3 et au workflow éditorial réel, en réutilisant l'API éditoriale existante (2.2.2-b).
> Ce n'est pas une refonte du back-office ; l'éditeur de blocs de leçon (reste de 2.2.6) est hors périmètre.
> Écrans : [PHASE2.2.6A-UX](PHASE2.2.6A-UX.md) ; tests : [PHASE2.2.6A-TEST-PLAN](PHASE2.2.6A-TEST-PLAN.md).
>
> Restrictions : aucun faux relecteur médical, aucune validation clinique réelle, aucune publication médicale,
> aucun bouton contournant `medical_publication_enabled`, D9 ou D10 ; données de test fictives et non médicales.

## 1. Audit de l'existant (preuves : code de `main` `b13d1b2`)

### 1.1 API éditoriale (`services/api/app/domains/editorial/`, préfixe `/api/v1/editorial`)

| Domaine | Routes existantes | Contrôles côté serveur |
|---|---|---|
| Programmes | `GET/POST /programs`, `GET/PATCH /programs/{id}`, `GET/POST /programs/{id}/releases` | portée (`scope.py`) : 404 hors portée, 403 sans permission ; nature, établissement et métier figés (`frozen_program`) |
| Modules, leçons | `GET/POST /modules`, `GET/PATCH /modules/{id}`, `POST /modules/{id}/lessons`, `GET/PATCH /lessons/{id}` | `content:create` dans la portée |
| Versions de leçon | `POST /lessons/{id}/versions`, `GET/PATCH/DELETE /lesson-versions/{id}`, `PUT /lesson-versions/{id}/sources` | **ETag / If-Match** (428 si absent, 412 si conflit) ; brouillon seul modifiable (`not_draft`, `immutable`) |
| Versions de module | `POST /modules/{id}/versions`, `GET/PATCH/DELETE /module-versions/{id}` | ETag / If-Match ; composition par leçon et langue (`versions: {fr, en}`) |
| Éditions | `GET /releases/{id}`, `PATCH /releases/{id}` (modules, positions, `required`, prérequis, résumé), `POST /releases/{id}/publish` | If-Match ; prérequis sans cycle ; `organization_scope` ; juridiction des versions de leçon (0006) ; `ensure_publishable` ; **publication médicale refusée si `medical_publication_enabled = false`** (403 `medical_publication_disabled`) ; réauthentification récente (`SensitiveAuth`) |
| Relecture | `POST /{kind}/{id}/submit`, `request-changes` (motif obligatoire), `approve`, `archive`, `abandon` ; `GET /review-queue` ; `GET /{kind}/{id}/decisions` ; `GET /{kind}/{id}/diff?against=` | `kind` ∈ `lesson-versions`, `module-versions`, `releases` ; **auto-approbation refusée** (`self_approval`) ; `content:review` dans la portée ; sources actives et vérifiées exigées à l'approbation d'une leçon ; date de prochaine révision ≤ 3 ans ; `SensitiveAuth` ; décision et empreinte SHA-256 dans `editorial_decisions` |
| Sources | `GET /references` (filtres `status`, `q`), `POST /references` (naît non vérifiée), `POST /references/{id}/verify`, `POST /references/{id}/withdraw` | vérification : `content:review` **global** seulement ; `verified_by` posé par la base depuis l'acteur |
| Médias | bibliothèque, téléversement, rattachement, révocation, gel juridique, quotas | livrés (2.2.3-e) |

### 1.2 Web (`apps/web`)

| Élément | Existant |
|---|---|
| Pages `app/[locale]/edition/` | `page.tsx` (accueil : bibliothèque, téléversement, liste des modules), `medias/`, `medias/televerser/`, `medias/[id]/`, `modules/[id]/` (leçons et versions, lien « gérer les médias »), `versions/[id]/medias/` |
| Bibliothèques | `lib/edition.ts` (client : médias, quotas, modules, module, leçon, version de leçon, médias d'une version ; `canEdit`, `pick`), `lib/edition-guard.ts` (session obligatoire, droit éditorial affiché), `lib/csrf.ts`, `lib/api.ts`, `lib/media-actions.ts` (actions serveur), `lib/i18n-media.ts` |
| Composants | `Breadcrumbs`, `Notice`, `EmptyState`, `Form`, `Pagination`, `StatusBadge`, `LinkPending`, `media/ReauthCard` (réauthentification), `media/StateBadge` |
| Design system | `docs/05-design-system.md`, contrastes testés en CI |
| Tests | Vitest, Playwright + axe (parcours médias réel en CI) |

### 1.3 Matrice fonctionnalité / API / interface / travail restant / dépendance 2.3.3

| Fonctionnalité | API existante | Interface existante | Travail restant | Dépendance 2.3.3 |
|---|---|---|---|---|
| File de relecture | `GET /review-queue` (statut `medical_review` seulement, 500 éléments, sans filtre) | non | écran ; **filtres** métier, spécialité, juridiction et statut : paramètres de requête à ajouter (§ 1.4) | **bloquante** |
| Consultation d'une version précise | `GET /lesson-versions/{id}`, `/module-versions/{id}`, `/releases/{id}` | partielle (versions de leçon, pour les médias) | écrans de lecture seule | **bloquante** |
| Comparaison | `GET /{kind}/{id}/diff` | non | écran | **bloquante** |
| Consultation des sources d'une version | incluse dans la version de leçon | non | panneau | **bloquante** |
| Commentaires de relecture | motif de `request-changes`, `reason` d'`archive`/`abandon`, `comment` dans `editorial_decisions` | non | affichage ; **commentaire facultatif à l'approbation** absent de `ApproveIn` (§ 1.4) | bloquante (lecture) ; extension non bloquante |
| Demande de correction | `POST …/request-changes` | non | formulaire | **bloquante** |
| Approbation | `POST …/approve` (+ `next_review_due` pour les leçons) | non | formulaire, réauthentification | **bloquante** |
| Historique des décisions | `GET …/decisions` | non | écran | **bloquante** |
| Liste des programmes et éditions | `GET /programs`, `GET /programs/{id}/releases` | non | écrans | **bloquante** |
| Versions de module | `GET /modules/{id}`, `GET /module-versions/{id}`, `POST/PATCH` | liste seule | sélection des versions de leçon par langue, création/modification de brouillon | **bloquante** (rattachement des quiz en 2.3.3) |
| Composition d'une édition | `POST /programs/{id}/releases`, `PATCH /releases/{id}` | non | écran de composition | **bloquante** |
| Prérequis | dans `PATCH /releases/{id}`, cycles refusés | non | éditeur de prérequis | bloquante |
| Vérification de complétude **avant** soumission | `ensure_publishable` n'est appelé qu'à la publication | non | **point d'accès de pré-contrôle manquant** (§ 1.4) | non bloquante (les erreurs apparaissent à la soumission) |
| Prévisualisation apprenant d'un brouillon | aucun | non | **manquant** (§ 1.4) | non bloquante |
| Éditions historiques | `GET /programs/{id}/releases`, `GET /releases/{id}`, `diff` | non | écrans | non bloquante |
| Publication | `POST /releases/{id}/publish` | non | bouton conditionnel + explication des blocages | non bloquante pour 2.3.3 (fixtures) ; nécessaire au parcours complet |
| Sources : liste, recherche, filtre statut | `GET /references?status&q` | non | écran ; filtres type et juridiction : paramètres à ajouter | **bloquante** (sources des questions) |
| Sources : création | `POST /references` | non | formulaire | bloquante |
| Sources : vérification, retrait | `POST …/verify`, `…/withdraw` | non | actions (relecteur global) | bloquante |
| Sources : modification | **aucune** (`PATCH` absent) | non | **manquant** ; proposer : modification seulement si non vérifiée et jamais citée, sinon nouvelle source + `superseded_by` | non bloquante |
| Sources : rattachement aux contenus (qui cite cette source) | **aucun** | non | **manquant** | non bloquante |
| Sources : historique | aucune route (événements dans `audit_logs`) | non | **manquant** | non bloquante |
| Médias | complet | complet | aucun | — (réutilisé) |
| Éditeur de blocs de leçon | `PATCH /lesson-versions/{id}` | non | **hors 2.2.6-a** | non bloquante |

### 1.4 Points d'accès manquants (identifiés, **non développés**)

| # | Manque | Proposition minimale |
|---|---|---|
| M1 | Filtres de la file de relecture | `GET /review-queue?kind&organization&profession&specialty&jurisdiction` (valeurs validées, portée inchangée) |
| M2 | Commentaire à l'approbation | `ApproveIn.comment` facultatif (5–4000), enregistré dans `editorial_decisions.comment` |
| M3 | Pré-contrôle de complétude | `GET /releases/{id}/checks` : exécute les contrôles de `ensure_publishable` **sans** publier, renvoie la liste des blocages (dont `medical_publication_disabled`) |
| M4 | Prévisualisation | `GET /releases/{id}/preview/lessons/{lesson_version_id}` : rendu lecture seule pour l'éditeur, jamais public |
| M5 | Filtres des sources | `GET /references?kind&jurisdiction` |
| M6 | Modification d'une source | `PATCH /references/{id}` limité aux sources **non vérifiées et non citées** (If-Match) |
| M7 | Usages d'une source | `GET /references/{id}/usages` (versions de leçon citantes, dans la portée de l'utilisateur) |
| M8 | Historique d'une source | `GET /references/{id}/history` (événements `audit_logs` filtrés) |

**Q-W1 approuvée (2026-11-29)** : M1, M3, M5 autorisés ; M4 seulement s'il est nécessaire à une prévisualisation
fidèle et sécurisée après vérification des points d'accès existants ; M2, M6, M7, M8 **reportés**.

### 1.5 Champs réellement disponibles pour les sources (`medical_references`)

`id`, `kind` (`guideline`, `regulation`, `textbook`, `article`, `official_website`, `standard`), `title`, `authors`,
`publisher` (**organisme émetteur**), `publication_year` (**année seulement**, pas de date complète), `url`
(`https://` exigé par l'API), `doi`, `isbn` (au moins un des trois), `jurisdiction_id`, `status` (`active`,
`superseded`, `withdrawn`), `superseded_by`, `last_verified_at` (**date de vérification**), `verified_by`,
`created_at`, `updated_at`. **Absents** : version de la source (édition du document), date de publication
complète, notes de vérification, établissement propriétaire (les sources sont un catalogue global). Les ajouter
exigerait une migration : **hors 2.2.6-a** (**Q-W2 approuvée** : aucune migration, champs existants, limitations
documentées) ; l'interface affiche « non renseigné » et utilise
`superseded_by` pour les versions successives. Une URL **ne prouve jamais** la fiabilité : « vérifiée » signifie
uniquement `verified_by` et `last_verified_at` posés par un relecteur habilité.

## 2. Architecture Web

- **Pages serveur** Next.js (App Router) sous `app/[locale]/edition/` ; données chargées côté serveur avec le cookie
  de session ; mutations par **actions serveur** (modèle `lib/media-actions.ts`) avec jeton CSRF (`lib/csrf.ts`) et
  en-tête `If-Match` relu depuis l'ETag de la dernière lecture.
- **Aucune logique métier dans le navigateur** : l'interface affiche ce que l'API renvoie (`can_review`, statuts,
  erreurs `problem+json`) ; masquer un bouton n'est **jamais** une autorisation, l'API reste la seule autorité.
- Erreurs : correspondance `type`/`code` → message traduit ; 404 de portée affiché comme « introuvable » ; 412 →
  « modifié depuis votre lecture, rechargez » ; 428 → bug ; 403 `reauthentication-required` → `ReauthCard`.
- Traductions : nouveau dictionnaire `lib/i18n-edition.ts` (FR/EN) ; aucune chaîne en dur.
- Accessibilité WCAG 2.2 AA : composants existants, tableaux avec en-têtes, résumés d'erreurs liés aux champs,
  focus géré après action, statuts en texte + icône, cibles ≥ 24 px, aucun glisser-déposer obligatoire (ordre par
  boutons « monter/descendre » ou champ position).
- Responsive : tableaux → listes empilées sous 640 px ; comparaison côte à côte → onglets sur mobile.
- Aucun nouveau framework, aucune nouvelle dépendance (décision à prendre si un composant de comparaison l'exigeait).

## 3. Matrice des permissions (existantes, appliquées par l'API)

| Action | Permission (portée) | student | instructor | medical_reviewer | org_admin | admin |
|---|---|---|---|---|---|---|
| Accéder à `edition/` | `content:create`, `content:review` ou `content:publish` | ✘ | ✔ (`content:create`) | ✔ | ✘ | ✔ |
| Créer/modifier brouillons (versions, éditions) | `content:create` | ✘ | ✔ | ✘ | ✘ | ✔ |
| Soumettre | `content:create` | ✘ | ✔ | ✘ | ✘ | ✔ |
| File de relecture, approuver, demander des corrections | `content:review`, ≠ auteur | ✘ | ✘ | ✔ | ✘ | ✔ (≠ auteur) |
| Archiver | `content:review` ou `content:publish` | ✘ | ✘ | ✔ | ✘ | ✔ |
| Publier une édition approuvée | `content:publish` (+ non médical tant que `medical_publication_enabled = false`) | ✘ | ✘ | ✔ | ✘ | ✔ |
| Créer une source | `content:create` (n'importe quelle portée) | ✘ | ✔ | ✘ | ✘ | ✔ |
| Vérifier / retirer une source | `content:review` **global** | ✘ | ✘ | ✔ si rôle global | ✘ | ✔ |

Les rôles d'établissement limitent la portée à leur établissement. Aucun compte de test n'est présenté comme
relecteur médical qualifié : les comptes de test portent des noms fictifs `*@example.test` et un bandeau « données
de démonstration ».

## 4. Découpage

| | 2.2.6-a1 Relecture | 2.2.6-a2 Composition des éditions | 2.2.6-a3 Sources | 2.2.6-a4 Intégration et validation |
|---|---|---|---|---|
| Fichiers | `app/[locale]/edition/relecture/page.tsx`, `relecture/[kind]/[id]/page.tsx` (version, sources, décisions), `relecture/[kind]/[id]/comparer/page.tsx` ; `lib/edition.ts` (client), `lib/edition-actions.ts`, `lib/i18n-edition.ts` ; composants `edition/DecisionForm`, `DecisionHistory`, `DiffView`, `VersionHeader` | `app/[locale]/edition/programmes/page.tsx`, `programmes/[id]/page.tsx` (éditions), `editions/[id]/page.tsx` (composition, prérequis, contrôles, publication), `modules/[id]/versions/[vid]/page.tsx` (composition de version de module) ; composants `ReleaseComposer`, `PrerequisiteEditor`, `PublicationBlockers` | `app/[locale]/edition/sources/page.tsx`, `sources/nouvelle/page.tsx`, `sources/[id]/page.tsx` ; composants `SourceForm`, `VerificationBadge` | tests e2e, axe, `scripts/validate-phase2.2.6a.ps1`, `docs/VALIDATION-PHASE2.2.6A.md` |
| Points d'accès réutilisés | `review-queue`, `{kind}/{id}`, `diff`, `decisions`, `submit`, `request-changes`, `approve`, `archive`, `abandon` | `programs`, `programs/{id}/releases`, `releases/{id}` (GET/PATCH/publish), `modules/{id}`, `module-versions` (POST/GET/PATCH/DELETE), `lessons/{id}` | `references` (GET/POST), `verify`, `withdraw` | tous |
| Points d'accès ajoutés (Q-W1) | M1 | M3 ; M4 si nécessaire | M5 | — |
| Dépendances | aucune (API 2.2.2-b) | a1 (états et décisions affichés) | aucune | a1–a3 |
| Effort estimatif | 3 à 5 jours | 3 à 5 jours | 1 à 2 jours | 2 à 3 jours |
| Risques | contournement perçu (bouton masqué ≠ refus) ; confusion relecteur de test / relecteur qualifié | publication partielle ; incompréhension des blocages médicaux ; conflits d'ETag | source présentée comme fiable sur la seule foi d'une URL | mémoire du poste (L8) ; ClamAV (L6) |
| Tests | E-01–E-08, E-16, E-17, E-26–E-29 | E-09–E-11, E-14, E-15, E-17, E-30–E-33 | E-12, E-13, E-34–E-36 | E-18–E-25, E-37–E-40 + passage complet |
| GO/NO-GO | GO si aucun écran ne permet une action refusée par l'API et si l'auto-approbation est refusée de bout en bout | GO si aucune édition figée n'est modifiable et si la publication médicale reste bloquée sans bouton de contournement | GO si aucune source n'apparaît « vérifiée » sans `verified_by` et `last_verified_at` | GO fusion si 8/8 CI + passage Windows complet propre **incluant** `sauvegarde_worker_arrete_non_redemarre` |

Total estimatif : 9 à 15 jours. **Ordre approuvé** (2026-11-29) : a1 → a3 → a2 → a4, sur `phase-2.2.6a-editorial-ui`.

## 5. Stratégie Git

Préférence du porteur (2026-11-29) : **implémentations séquentielles** sur le poste Windows ; développement autorisé
**après** fusion de la PR documentaire et vérification de `main` ; aucun push de branche fonctionnelle sans nouvelle
autorisation ; aucune fusion automatique.

| Branche | Contenu | Base | Fusion |
|---|---|---|---|
| `docs-phase-2.3-decisions-2.2.6a-plan` (actuelle, locale) | ce plan et les documents associés | `main` `b13d1b2` | 1re (documentaire) |
| `phase-2.2.6a-editorial-ui` | 2.2.6-a1 à a4 : Web + éventuels M1/M3/M5 (API) | `main` après la PR documentaire | 2e |
| `phase-2.3.1-assessment-model` | migration 0013 + fonctions d'invariants + tests SQL uniquement | `main` après la PR documentaire, **une fois les conditions préalables satisfaites** (PHASE2.3.1-READINESS § 8) | après 2.2.6-a (ordre séquentiel) |

Règles : un lot par branche ; ne jamais changer de branche avec des modifications non enregistrées ; synchroniser la
branche avec `main` avant toute PR ; ne pas présumer l'absence de conflit dans les fichiers communs de permissions
et de tests ; les branches `phase-*` déclenchent la CI au push. Fichiers communs à risque de conflit :
`services/api/app/domains/editorial/schemas.py` et `errors.py` (M1–M8 vs futures routes de quiz en 2.3.2),
`docs/API-REFERENCE.md`, `apps/web/lib/edition.ts`, `database/checks/verify_head.sql`, l'inventaire D14. Pour les
éviter : **2.3.1 ne modifie aucun fichier de `apps/web` ni de `domains/editorial`** ; 2.2.6-a **n'ajoute aucune
migration** (M1–M8 n'en exigent pas) ; la branche fusionnée en second est mise à jour depuis `main` avant sa PR
(« Update branch », obligatoire avec la protection). **Aucune validation Windows lourde en parallèle** : un seul
passage complet à la fois, après `preflight-phase2.2.4.ps1`, sans contournement des seuils mémoire.

## 6. Risques supplémentaires du sous-lot

| Id | Risque | Atténuation |
|---|---|---|
| W1 | Autorisation déduite de l'affichage (bouton masqué pris pour un contrôle) | tests API de refus pour chaque action ; aucun état d'autorisation calculé côté navigateur |
| W2 | Confusion entre compte de test « relecteur » et relecteur médical qualifié | comptes fictifs, bandeau de démonstration, aucune mention de qualification ; D10 ouvert |
| W3 | Fiabilité d'une source déduite de son URL | statut « vérifiée » uniquement si `verified_by` et `last_verified_at` |
| W4 | Publication d'une édition incomplète ou médicale | publication uniquement via l'API qui revérifie tout ; blocages expliqués, aucun contournement |
| W5 | Conflit de modification concurrente perdu | ETag / If-Match obligatoires, message 412 |
| W6 | Fuite d'informations d'un autre établissement par les listes | portée appliquée côté API (404) ; tests inter-établissements |
| W7 | Régression des parcours médias ou apprenant | suites e2e existantes conservées en CI |
| W8 | Réauthentification fréquente gênante (`SensitiveAuth`, 30 min) | `ReauthCard` réutilisée ; pas d'assouplissement |
