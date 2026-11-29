# Phase 2.3 — Wireframes et exigences d'expérience (proposition, aucune interface développée)

> Actualisé le 2026-11-29 : formats QCU, QCM, Vrai/Faux, Association ; seuil 80 % ; 3 tentatives ; modes
> `training`/`assessment` ; affichage tronqué à deux décimales.

> Exigences transverses : FR/EN (bascule existante `[locale]`), responsive (360 px → bureau), **WCAG 2.2 AA**,
> navigation clavier complète, lecteurs d'écran (NVDA, VoiceOver), contrastes du design system existant,
> **jamais d'information portée par la seule couleur** (icône + texte), limites de temps accessibles
> (WCAG 2.2.1 : limite désactivée par défaut ; si activée, avertissement à 2 min et prolongation possible
> selon la politique), aucune animation obligatoire, cibles ≥ 24 px (2.5.8), pas de glisser-déposer
> obligatoire (2.5.7), mention permanente « évaluation de connaissances théoriques ».

## 1. Apprenant

### 1.1 Liste des quiz du module (extension de `/[locale]/apprendre/formations/[id]` existant ; route proposée `…/formations/[id]/quiz/[quizVersionId]`)

```
┌──────────────────────────────────────────────────────────────┐
│ Module 2 — Titre                         Progression 3/5 ▓▓▓░░ │
│ ──────────────────────────────────────────────────────────── │
│ Quiz du module (obligatoire pour terminer le module)         │
│  [✔ Réussi] Quiz de la leçon 1   85 %  · 1 tentative          │
│  [◷ En cours] Quiz final du module   [Reprendre]             │
│  [🔒 Verrouillé] Quiz de la leçon 3 — terminez la leçon 3    │
│ Statuts = icône + texte ; jamais la couleur seule            │
└──────────────────────────────────────────────────────────────┘
```

### 1.2 Conditions avant de commencer

```
┌ Quiz final — Module 2 ───────────────────────────────────────┐
│ 10 questions · seuil 80 % · tentatives : 1 / 3 utilisées     │
│ QCM : toutes les bonnes réponses, et elles seules            │
│ Association : points proportionnels aux paires correctes     │
│ Temps : aucune limite                                        │
│ Mode évaluation : corrigé détaillé après réussite ou après   │
│ la dernière tentative (entraînement : après chaque envoi)    │
│ ⚠ Toute tentative commencée compte, même abandonnée.         │
│ ⓘ Ce quiz évalue des connaissances théoriques. Il n'atteste  │
│   aucune compétence clinique ni qualification.               │
│                 [Commencer la tentative 2]                   │
└──────────────────────────────────────────────────────────────┘
```

### 1.3 Question (un écran par question, navigation libre)

```
┌ Question 4 sur 10 ─────── Enregistré ✔ ── [Liste des questions]┐
│ <fieldset><legend>Énoncé de la question…</legend>             │
│  ( ) Option A                                                 │
│  (•) Option B                                                 │
│  ( ) Option C                                                 │
│ QCM : « Plusieurs réponses possibles » + cases à cocher       │
│ Association : « Élément gauche » [liste déroulante ▼] par ligne│
│ [◀ Précédente]                 [Suivante ▶]  [Revoir et soumettre]│
│ Temps restant (si limite) : 12 min — annoncé via aria-live    │
│ « polite », jamais à chaque seconde                           │
└───────────────────────────────────────────────────────────────┘
```

Enregistrement automatique à la sélection (`PUT`), état « Enregistré » annoncé ; en cas d'échec réseau :
message texte + nouvel essai, la réponse affichée n'est jamais considérée enregistrée sans accusé serveur.

### 1.4 Revue avant soumission et confirmation

Tableau des questions (répondue / non répondue, en texte), lien vers chacune, bouton « Abandonner la tentative »
(avertit qu'elle reste comptée), bouton « Soumettre » puis
boîte de dialogue accessible (focus piégé, Échap = annuler) : « Après soumission, vos réponses ne pourront
plus être modifiées. » Le bouton est désactivé pendant l'envoi (la sécurité reste l'idempotence serveur).

### 1.5 Résultat

```
┌ Résultat ────────────────────────────────────────────────────┐
│ ✔ Réussi — 85 % (8,5 / 10) · seuil 80 %                      │
│ (échec : ✖ Non réussi — 70 % · il reste 1 tentative,          │
│  disponible dans 10 min)                                     │
│ Entraînement : justesse, explications et corrigé affichés    │
│ Évaluation : score seul ; « Le corrigé sera disponible après │
│ votre réussite ou votre dernière tentative. »                │
│ ⓘ Évaluation de connaissances théoriques — ne constitue ni   │
│   une certification ni une autorisation d'exercer un acte.   │
│ [Retour au module]   [Historique de mes tentatives]          │
└──────────────────────────────────────────────────────────────┘
```

### 1.6 Historique

Tableau accessible (`<table>`, en-têtes de colonnes) : n°, date, statut (texte), « compte dans le quota » (oui/non), score tronqué, réussite, mention « résultat à interpréter avec prudence : une question a été retirée depuis » si la tentative est signalée.

## 2. Éditorial (`/[locale]/edition/…`, extension de l'espace existant)

- **Banque de questions** : tableau filtrable (statut, format, compétence, juridiction, langue manquante),
  badge de statut texte.
- **Éditeur de question** : onglets FR | EN ; format ; énoncé ; options avec case « correcte » (QCU/V-F :
  radio ; QCM : cases) ; association : deux colonnes + liste de correspondance ; explication obligatoire ;
  rétroaction par option ; sources (sélecteur de références vérifiées) ; compétence ; juridiction ; média
  (sélecteur de médias `clean` existant). Erreurs de validation listées en tête (résumé lié aux champs).
- **Relecture** : vue côte à côte FR/EN, corrigé, sources ; décision (approuver / demander des modifications
  / rejeter) avec commentaire obligatoire ; bouton désactivé et expliqué si relecteur = auteur.
- **Version de quiz** : politique (seuil 80 % par défaut, mode `training`/`assessment`, 3 tentatives par défaut, délai,
  temps désactivé par défaut, mélange, `min_valid_questions`),
  sélection de versions de question **approuvées**, points par question, total calculé par le serveur.
- **Rattachement** : dans la version de module (brouillon) : quiz, leçon facultative, « obligatoire pour la
  complétion ».
- **Retrait de sécurité** : action distincte, motif obligatoire, impact affiché (tentatives en cours).
- Prévisualisation éditoriale identifiée comme telle (bandeau).

## 3. Établissement

- **Tableau de bord d'édition** : par version de quiz : inscrits, ayant tenté, réussis, médiane ;
  cellules masquées « < 5 » ; aucune couleur seule ; tableau exportable non prévu en 2.3.
- **Fiche apprenant** : avec `student:view_progress`, statuts de progression seulement ; avec `assessment:view_results`
  (rôle `results_viewer`), scores et tentatives ; compétences **théoriques** avec la mention obligatoire FR/EN
  (ARCHITECTURE § 11) ; aucune mention « compétent », « certifié », « habilité ».
- **Attribution du rôle `results_viewer`** (org_admin) : liste des formateurs/administrateurs éligibles,
  attribution et révocation avec confirmation ; historique.
- Annulation d'une tentative en cours : motif (`incident technique` avec référence, ou `administratif`, imputé),
  commentaire obligatoire, confirmation, effet sur le quota affiché.
