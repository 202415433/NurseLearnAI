# Sous-lot 2.2.6-a — Wireframes (relecture, composition des éditions, sources)

> **Statut : proposition, aucune interface développée.** Plan : [PHASE2.2.6A-PLAN](PHASE2.2.6A-PLAN.md).
> Exigences transverses : FR/EN, responsive (360 px → bureau), WCAG 2.2 AA, clavier complet, lecteurs d'écran,
> statuts en texte + icône (jamais la couleur seule), cibles ≥ 24 px, aucun glisser-déposer obligatoire, bandeau
> « Données de démonstration — aucun contenu médical réel » sur tout environnement non productif.

Comportements communs à tous les écrans :

| État | Rendu |
|---|---|
| Chargement | rendu serveur ; actions : bouton désactivé avec libellé « Envoi… », `aria-busy` sur la zone |
| Vide | `EmptyState` avec phrase d'explication et action possible (si permise) |
| Erreur | `Notice` d'erreur en tête, résumé lié aux champs, focus déplacé sur le résumé ; 412 : « Modifié depuis votre lecture — recharger » |
| Accès refusé | 403 : « Action non autorisée dans cette portée » sans détail ; 404 de portée : « Introuvable » (existence non révélée) ; non connecté : redirection vers connexion avec retour |
| Réauthentification | `ReauthCard` existante (mot de passe) avant toute action sensible |
| Mobile | tableaux → cartes empilées ; actions en bas de carte ; comparaison → onglets « Avant / Après » |

## A. Relecture

### A1. File de relecture — `/[locale]/edition/relecture`

```
┌ File de relecture ─────────────────────────────── 12 éléments ┐
│ Filtres : [Type ▼] [Établissement ▼] [Métier ▼] [Spécialité ▼]│
│           [Juridiction ▼]   (statut : « En relecture médicale ») │
│ ┌──────────┬─────────────────────────┬───────────┬───────────┐ │
│ │ Type     │ Titre                   │ Soumis le │ Action    │ │
│ ├──────────┼─────────────────────────┼───────────┼───────────┤ │
│ │ Leçon    │ Leçon fictive 3 — v2    │ 28/11     │ [Relire]  │ │
│ │ Module   │ Module démo — v4        │ 27/11     │ Vous êtes │ │
│ │          │                         │           │ l'auteur ⓘ│ │
│ └──────────┴─────────────────────────┴───────────┴───────────┘ │
└────────────────────────────────────────────────────────────────┘
```

Utilisateurs : `content:review` (portée). Actions : filtrer, ouvrir. `can_review = false` (auteur) : lien « Consulter »
seulement et mention texte « Vous êtes l'auteur : relecture par une autre personne ». Filtres : seulement après
M1 ; sinon filtre par type uniquement, côté serveur. Vide : « Aucun contenu en attente de relecture ». Sans
permission de relecture : 403 `reviewer_required` → « Réservé aux relecteurs habilités ».

### A2. Version à relire — `/[locale]/edition/relecture/[kind]/[id]`

```
┌ Leçon fictive 3 — version 2 (FR) ── État : En relecture médicale ┐
│ Auteur : compte de démonstration · Empreinte : 3f2a…            │
│ [Contenu] [Sources (2)] [Médias] [Historique] [Comparer ▾ v1]    │
│ ── Sources ──                                                    │
│  • Guide fictif de démonstration (2025) — ✔ vérifiée le 12/11     │
│  • Référence fictive B — ⚠ non vérifiée (bloque l'approbation)   │
│ ── Décision ──                                                   │
│  ( ) Approuver   Prochaine révision le [jj/mm/aaaa] (≤ 3 ans)     │
│  ( ) Demander des corrections   Motif (obligatoire) [.........] │
│  [Enregistrer la décision]                                       │
└──────────────────────────────────────────────────────────────────┘
```

Utilisateurs : lecture pour `content:*` de la portée ; décision pour `content:review`, ≠ auteur. États figés :
`approved`, `published`, `archived` → bandeau « Version figée : toute modification crée une nouvelle version » et
aucun formulaire. Blocages expliqués avant envoi quand l'information est connue (source non vérifiée), sinon
message de l'API (`source_unverified`, `missing_source`, `review_date_required`, `self_approval`). Aucune mention
« validation clinique » : la décision est une **relecture éditoriale de démonstration** tant que D10 est ouvert.
Accessibilité : onglets ARIA (`tablist`), décision en `fieldset`/`legend`, date avec format annoncé.

### A3. Comparaison — `/[locale]/edition/relecture/[kind]/[id]/comparer?avec=`

Deux colonnes « Version de référence » / « Version relue » sur bureau, onglets sur mobile ; changements listés
aussi en **texte** (« Bloc 3 modifié », « Source ajoutée ») pour les lecteurs d'écran ; versions d'éléments
différents : message `incomparable`.

### A4. Historique des décisions

Tableau : date, décision, de → vers, acteur, commentaire, empreinte. Lecture seule ; ordre chronologique.

## B. Composition des éditions

### B1. Programmes — `/[locale]/edition/programmes`

Liste (code, titre, métier, juridiction, nature **médicale / non médicale**, établissement) ; filtre texte ; lien vers
les éditions. Vide : « Aucun programme dans votre portée ».

### B2. Éditions d'un programme — `/[locale]/edition/programmes/[id]`

Tableau des éditions (n°, état, date, résumé), **éditions historiques** consultables en lecture seule, bouton
« Nouveau brouillon d'édition » (`content:create`).

### B3. Composition — `/[locale]/edition/editions/[id]`

```
┌ Programme démo — édition 3 ── État : Brouillon ─────────────────┐
│ Modules (ordre)                         Obligatoire  Actions    │
│ 1. Module démo A — version 4 [changer▾]   [✔]       [↑][↓][✖]  │
│ 2. Module démo B — version 2 [changer▾]   [✔]       [↑][↓][✖]  │
│ [+ Ajouter une version de module approuvée]                      │
│ Prérequis : « B » exige « A »  [✖]   [+ Ajouter un prérequis]    │
│ Résumé des changements (obligatoire) [...........................]│
│ [Enregistrer le brouillon]                                        │
│ ── Contrôles avant soumission (M3) ──                             │
│ ✔ Toutes les versions de module sont approuvées                   │
│ ✖ Leçon « X » : source non vérifiée                               │
│ ── Publication ──                                                 │
│ ⓘ Programme médical : publication réelle désactivée               │
│   (medical_publication_enabled = false). Conditions : MFA des     │
│   relecteurs (D9), relecteur médical qualifié indépendant (D10).  │
│   Aucune action ne permet de contourner ce blocage.               │
└───────────────────────────────────────────────────────────────────┘
```

Utilisateurs : composition `content:create` ; publication `content:publish`. Sélecteurs : seules les versions de
module **approuvées** et de la bonne portée sont proposées (l'API revérifie). Ordre par boutons (pas de
glisser-déposer). Prérequis circulaires : erreur `prerequisite_cycle` en clair. États figés (`medical_review`,
`approved`, `published`, `archived`) : lecture seule. Publication : bouton visible seulement pour une édition
`approved` non médicale **et** si l'utilisateur a `content:publish` ; pour un programme médical, **aucun bouton**,
seulement l'explication. Aucune publication partielle : l'édition est publiée entière ou pas du tout.

### B4. Version de module — `/[locale]/edition/modules/[id]/versions/[vid]`

Liste des leçons, pour chacune un sélecteur par langue (FR obligatoire, EN facultatif) parmi les versions de leçon
**approuvées** ; « obligatoire » ; ordre ; If-Match ; version figée en lecture seule.

### B5. Prévisualisation (si M4)

Rendu apprenant d'une leçon d'un brouillon, bandeau « Prévisualisation éditoriale — non publiée », jamais indexée,
jamais accessible sans permission éditoriale.

## C. Sources vérifiées

### C1. Liste — `/[locale]/edition/sources`

```
┌ Sources ───────────────────────────────── [+ Nouvelle source] ┐
│ Recherche [..........]  État [▼]  Type [▼]*  Juridiction [▼]*  │
│ Titre                        Type     Organisme  Année  Statut │
│ Guide fictif de démo          guide    Éditeur X  2025  ✔ Vérifiée (12/11) │
│ Référence fictive B           article  —          2024  ⚠ Non vérifiée     │
│ * filtres disponibles après M5                                  │
└────────────────────────────────────────────────────────────────┘
```

### C2. Création — `/[locale]/edition/sources/nouvelle`

Champs réels : type, titre, auteurs, organisme émetteur (`publisher`), année, URL (`https://`), DOI, ISBN (au moins
un des trois), juridiction. Mention permanente : « Une source enregistrée n'est pas vérifiée. Une adresse web ne
prouve pas la fiabilité. » Champs absents du modèle (version du document, date complète) : non proposés.

### C3. Fiche — `/[locale]/edition/sources/[id]`

Détails, statut de vérification (vérifiée = `verified_by` + `last_verified_at`, sinon « Non vérifiée »), remplacée
par (`superseded_by`), actions « Vérifier » et « Retirer » (motif obligatoire) pour `content:review` global
uniquement ; usages (M7) et historique (M8) si développés, sinon section « Non disponible dans cette version ».
Modification : seulement si M6 (non vérifiée et non citée) ; sinon « Créer une nouvelle source qui remplace
celle-ci ».
