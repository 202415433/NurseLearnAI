# Phase 2.3 — Architecture des évaluations pédagogiques

> **Statut : proposition documentaire, rien n'est implémenté.** Base : `main` `acc47ac`. Décisions :
> [ADR-0012](adr/0012-versionnement-des-evaluations.md), [ADR-0013](adr/0013-tentatives-et-notation-deterministe.md),
> [ADR-0014](adr/0014-protection-des-reponses.md), [ADR-0015](adr/0015-competences-evaluees.md) — toutes en
> statut **proposé**. Modèle : [PHASE2.3-DATA-MODEL](PHASE2.3-DATA-MODEL.md). Sécurité :
> [PHASE2.3-SECURITY](PHASE2.3-SECURITY.md).

Un quiz NurseLearn AI mesure des **connaissances théoriques**. Il ne délivre ni certification, ni attestation
officielle, ni qualification clinique, ni autorisation d'acte. Aucune notation par IA.

## 1. Périmètre officiel et écarts avec la demande

| Sujet | Référence officielle | Demande Phase 2.3.0 | Écart / décision |
|---|---|---|---|
| Formats de Phase 2 | F3.1 : « choix unique, vrai/faux, choix multiples, réponse courte » = 4 premiers formats en Phase 2 ; association, remise en ordre, anatomie, cas = Phase 4 ; roadmap : « quiz (4 formats) » | QCU, QCM, Vrai/Faux, **Association** | **Conflit** : réponse courte (officielle) ↔ association (proposée). La réponse courte exige une correction manuelle (F3.6, Phase 4) ou une comparaison de chaînes fragile en bilingue. Recommandation : **retenir l'association** et reporter la réponse courte en Phase 4 avec la correction manuelle (décision **Q-F1**) |
| Seuil de réussite | `quizzes.pass_mark_pct DEFAULT 70` ; F3.3 « seuil configurable » | 80 % par défaut | **Conflit** de valeur par défaut. 80 % proposé, figé par version ; **ni l'un ni l'autre n'est une norme réglementaire** (décision **Q-P1**) |
| État « annulée » | `exam_attempts.status` : `voided` | `cancelled` | Même sens : on garde **`voided`** dans la base, libellé « annulée » à l'écran (décision **Q-A1**) |
| Workflow éditorial | `questions.status` : `draft, in_review, approved, retired` ; ADR-0009 pour les leçons | DRAFT → MEDICAL_REVIEW → APPROVED → PUBLISHED → ARCHIVED | Alignement proposé sur 5 états par migration additive (tables vides) (décision **Q-E1**) |
| Chronométrage | F3.4 (minuterie serveur) = Phase 4 | expiration, limites accessibles | 2.3 : limite **facultative**, désactivée par défaut ; expiration décidée par le serveur ; les examens chronométrés restent en Phase 4 |
| Statistiques | F3.7 = Phase 4 | indicateurs établissement | 2.3 : indicateurs agrégés minimaux (taux de réussite par version de quiz) ; statistiques par item en Phase 4 |
| Complétion de module | PHASE2.2-PLAN : « + quiz réussi à partir du lot 2.3 » ; F2.5 prérequis non bloquants par défaut | quiz facultatif ou obligatoire selon l'édition | Conforme ; règle figée par **version de module** pour ne rien rendre rétroactif |
| Lots antérieurs | 2.2.6 (interface éditoriale) partiellement livré ; 2.2.7 (structure PAB) en attente | 2.3.3 interface éditoriale des quiz | Dépendance à signaler : 2.3.3 étend l'espace `edition/` existant |

## 2. Vue d'ensemble

```mermaid
flowchart LR
  subgraph Editorial["Espace éditorial (auteur ≠ relecteur)"]
    Q[Version de question\n+ options + corrigé + sources] --> QV[Version de quiz\n+ politique figée]
    QV --> MV[Version de module]
    MV --> R[Édition publiée]
  end
  subgraph Learner["Apprenant (learning:participate)"]
    A[Tentative] -->|réponses| S[Soumission idempotente]
    S --> G[[Notation SQL déterministe\nSECURITY DEFINER]]
    G --> RES[Résultat + restitution\nselon politique]
  end
  R -->|nl_learning_access| A
  G --> P[Progression / complétion]
  G --> C[Preuve théorique de compétence]
```

Couches : **SQL** (invariants, notation, restitution, privilèges) → **API FastAPI** (contrôle de session,
validation de forme, idempotence, réponses sans corrigé) → **Web Next.js** (rendu serveur sans corrigé,
saisie, accessibilité). Le navigateur n'est jamais source de vérité (temps, score, correction).

## 3. Formats de question (Phase 2.3)

Représentation commune : les options sont des lignes `answers` figées, identifiées par un **UUID opaque**
exposé à l'apprenant ; leur ordre d'affichage peut être mélangé ; le corrigé n'est jamais transmis avant la
restitution autorisée.

| | QCU (`single_choice`) | QCM (`multiple_choice`) | Vrai/Faux (`true_false`) | Association (`matching`) |
|---|---|---|---|---|
| Structure | énoncé + 2 à 6 options | énoncé + 3 à 8 options | énoncé (affirmation) + 2 options fixes « Vrai », « Faux » | énoncé + 2 à 8 éléments gauches + 2 à 10 éléments droits (distracteurs permis) |
| Corrigé | exactement 1 `is_correct` | ≥ 1 `is_correct` et ≥ 1 incorrecte | exactement 1 `is_correct` | chaque élément gauche a un `match_key` vers un élément droit (relation n→1 autorisée si déclarée) |
| Validation auteur | 2–6 options, textes non vides FR/EN, une seule correcte, options distinctes | idem, au moins une correcte et une incorrecte | affirmation non ambiguë ; pas de double négation (consigne) | clés résolues ; aucun élément gauche sans paire ; libellés distincts |
| Réponse attendue (JSON) | `{"selected": "<option_id>"}` | `{"selected": ["<id>", …]}` (ensemble, sans doublon) | `{"selected": "<option_id>"}` | `{"pairs": {"<left_id>": "<right_id>", …}}` |
| Validation serveur | id ∈ options de la question de la tentative | ids ⊂ options, pas de doublon, ≤ nombre d'options | id ∈ {vrai, faux} de la question | clés ⊂ éléments gauches, valeurs ⊂ éléments droits |
| Barème | tout ou rien | **à décider (Q-P2)** : tout ou rien / crédit partiel / pénalité | tout ou rien | **à décider (Q-P3)** : tout ou rien ou proportionnel aux paires correctes |
| Réponse partielle | n/a | selon règle | n/a | paires manquantes = incorrectes |
| Non répondue | 0 point | 0 point (jamais négatif) | 0 point | 0 point |
| Mélange | options mélangées si la politique le permet ; graine par tentative, figée dans `form_snapshot` | idem | **ordre fixe** Vrai puis Faux | côté droit mélangé ; côté gauche ordre auteur |
| Accessibilité | `fieldset` + `legend` + boutons radio | `fieldset` + cases à cocher, consigne « plusieurs réponses possibles » explicite | radio | **listes déroulantes** (`select`) par élément gauche, pas de glisser-déposer obligatoire (WCAG 2.5.7) |
| Traduction | énoncé, options, explication, rétroactions : FR et EN requis avant relecture ; relecture de traduction distincte | idem | idem | idem, y compris tous les éléments |
| Cas limites | options équivalentes ; « toutes les réponses » interdit | « aucune de ces réponses » interdit ; toutes correctes interdit | affirmation contextuelle dépendant de la juridiction → `jurisdiction_id` obligatoire | paires ambiguës ; nombre de droits < gauches sans réutilisation déclarée |

## 4. Politique d'une version de quiz (figée)

Colonnes de `quiz_versions` proposées : `pass_mark_pct` (défaut proposé 80,00), `grading_rule_mcq`
(`all_or_nothing` / `partial_credit` / `negative_marking`), `grading_rule_matching`, `max_attempts`
(NULL = illimité en entraînement, F3.3), `cooldown_seconds`, `time_limit_seconds` (NULL par défaut),
`shuffle_questions`, `shuffle_options`, `feedback_policy` (`immediate_after_submit`, `after_pass`,
`after_final_attempt`, `score_only`), `counts_for_completion` (fixé par le **rattachement** à la version de
module, pas par le quiz), `question_count` (pas de tirage aléatoire en 2.3 : toutes les questions de la
version). Tout est **immuable** dès l'état `approved`.

Valeur par défaut proposée du QCM (décision **Q-P2**) :

| Règle | Avantage | Inconvénient | Recommandation |
|---|---|---|---|
| Tout ou rien | simple, explicable, aucun score négatif | sévère, peu de signal | **défaut proposé** pour des contenus de sécurité (hygiène des mains) |
| Crédit partiel `max(0, (bonnes − mauvaises) / nb correctes) × points` | récompense la connaissance partielle | moins lisible ; tout cocher doit rester non rentable (d'où la soustraction) | option configurable |
| Pénalité négative | décourage le hasard | anxiogène, score de question négatif, désavantage connu chez certains publics | **non recommandée** ; si retenue, plancher à 0 par question |

## 5. Versionnement (ADR-0012)

1. Chaîne figée : **édition → version de module → version de quiz → versions de question → options**.
2. Une modification après `approved` crée une **nouvelle version** (`lineage_id` identique, `version_no + 1`).
3. Une édition publiée n'est jamais modifiée indirectement : les gardes refusent toute écriture sur une version
   citée par une édition publiée ; l'archivage suit la règle 0006 (`nl:in_use`).
4. Les tentatives citent `release_id` + `quiz_version_id` ; `form_snapshot` fige l'ordre, les identifiants
   d'options, les points et l'empreinte de chaque version de question → **reproductibilité** (F3.5).
5. **Retrait de sécurité** d'une question (`question_safety_retractions`, ajout seul, `content:review` +
   motif) :
   - nouvelles tentatives : question **exclue** du formulaire ; le maximum est recalculé à partir du formulaire
     réel (aucune question « fantôme ») ;
   - tentatives `in_progress` : question **neutralisée** (masquée, réponses ignorées, retirée du maximum) —
     *proposition* ; alternative : annulation (`voided`) de la tentative (décision **Q-V1**) ;
   - tentatives déjà notées : **inchangées** (aucune modification rétroactive) ; une mention « question retirée
     depuis » est ajoutée à l'affichage ; aucune note n'est recalculée sans décision humaine distincte ;
   - si le retrait fait passer le quiz sous un minimum de questions (proposé : 5), la version de quiz est
     bloquée pour les nouvelles tentatives jusqu'à une nouvelle version.
6. Retrait d'une édition (`program_release_retractions`, 0012) : nouvelles tentatives refusées ; tentatives en
   cours **annulées** (`voided`, motif `release_retracted`) ; historique noté conservé.

## 6. Cycle de vie des tentatives (ADR-0013)

```mermaid
stateDiagram-v2
  [*] --> in_progress : créer (apprenant, accès valide, quota)
  in_progress --> submitted : soumettre (apprenant, idempotent)
  in_progress --> expired : échéance serveur dépassée
  in_progress --> voided : révocation / suspension / retrait d'édition / annulation administrative
  submitted --> graded : notation SQL (même transaction)
  expired --> graded : notation des réponses enregistrées (si Q-A2 = oui)
  graded --> [*]
  voided --> [*]
```

| Transition | Acteur | Conditions | Horodatage / trace |
|---|---|---|---|
| création | apprenant | `nl_learning_access` vrai pour la leçon/le module ; version de quiz citée par l'édition ; quota non atteint ; délai respecté ; aucune autre tentative `in_progress` (index unique partiel) ; `client_request_id` unique | `started_at`, `expires_at` (si limite), `attempt_no`, événement |
| enregistrer une réponse | apprenant | tentative `in_progress`, non échue (vérifiée côté serveur), question ∈ `form_snapshot`, format valide | `answered_at` ; écrasement autorisé tant que `in_progress` |
| reprise | apprenant | même tentative `in_progress` ; renvoie les réponses enregistrées, jamais le corrigé | — |
| soumission | apprenant | `in_progress` et non échue ; verrou `SELECT … FOR UPDATE` ; si déjà soumise avec le même `client_request_id` : renvoie le même résultat (**idempotence**) | `submitted_at`, puis notation dans la même transaction |
| expiration | système (vérification paresseuse à chaque accès + balayage périodique) | `now() > expires_at` | `status=expired` ; notation selon **Q-A2** |
| annulation | système / `cohort:manage` du même établissement | révocation ou suspension d'inscription, retrait d'édition, décision motivée | `voided_reason`, événement ; réponses conservées |

Règles : une tentative soumise, notée, échue ou annulée est **immuable** (garde SQL) ; une double soumission
concurrente ne produit qu'un résultat (verrou de ligne + contrainte d'état) ; le navigateur affiche le temps
restant **calculé par le serveur** (`expires_at − now()` renvoyé), jamais l'inverse ; l'horloge client est
ignorée. Une inscription révoquée ou suspendue empêche toute création, réponse ou soumission (contrôle
`nl_learning_access` à chaque écriture, pas seulement à la création).

## 7. Moteur de notation (conception, non développé)

- **Où** : fonction SQL `nl_grade_attempt(attempt)` SECURITY DEFINER, `search_path` fixé, non exécutable par
  PUBLIC ; appelée uniquement par `nl_submit_attempt`. Le serveur Python ne calcule pas le score (une seule
  source de vérité, lecture du corrigé sans privilège côté API).
- **Entrées** : `form_snapshot` (questions, versions, points, options), réponses enregistrées, règles figées.
- **Arithmétique** : `numeric` exact (jamais `float`) ; points par question `numeric(6,2)` ; crédit partiel
  calculé en fraction exacte puis arrondi **une seule fois** par question à 2 décimales, arrondi « demi vers le
  pair » documenté (ou demi supérieur — décision **Q-P4**) ; plancher 0 par question.
- **Réussite** : comparaison exacte `score_points × 100 ≥ pass_mark_pct × max_points` **avant** tout arrondi
  d'affichage ; `score_pct` = arrondi d'affichage seulement.
- **Cas** : réponse manquante = 0 ; réponse invalide (id hors options) = refusée à l'enregistrement, jamais
  notée ; question neutralisée = exclue du numérateur et du dénominateur ; `max_points = 0` (toutes neutralisées)
  → tentative annulée, jamais « réussie ».
- **Traçabilité** : `attempt_responses.points_awarded`, `is_correct`, règle utilisée (`grading_rule`),
  empreinte des versions ; la renotation n'est pas automatique.
- **Tests** : unitaires par format et règle, propriétés (score ∈ [0, max], monotonie, indépendance à l'ordre
  et au mélange, idempotence, déterminisme par rejeu de `form_snapshot`), cas limites d'arrondi (seuil exact
  80,00 %, 79,995 %), comparaison avec un oracle Python indépendant en tests seulement.

## 8. Protection des réponses (ADR-0014)

Séparation en six vues : **création** (éditorial, corrigé visible), **présentation apprenant** (énoncé +
options opaques), **corrigé** (jamais exposé à `nl_api`), **barème** (points visibles, règle visible),
**explications/rétroactions** (restituées par fonction après soumission selon `feedback_policy`), **résultats**
(score, réussite). Détails et vecteurs de fuite : [PHASE2.3-SECURITY §2](PHASE2.3-SECURITY.md).

## 9. Accès et permissions (réutilisation de `nl_learning_access`)

Une action apprenant exige, à **chaque** écriture : session valide → compte actif → `learning:participate` →
inscription active à l'édition (établissement, juridiction) → édition publiée non retirée → module de
l'édition → version de leçon (si quiz de leçon) → prérequis (non bloquants par défaut, F2.5 ; bloquants si
l'édition le fige) → version de quiz citée par la version de module → question non retirée.
Proposition : fonction `nl_quiz_access(user, release, quiz_version)` qui **appelle** `nl_learning_access`
(aucune duplication de règle) et ajoute les conditions propres au quiz (quota, délai, retrait).

| Action | student | instructor | org_admin | medical_reviewer | admin | Anonyme |
|---|---|---|---|---|---|---|
| Voir les quiz de son parcours, tenter, reprendre, soumettre | ✔ (son inscription) | ✔ s'il est inscrit | ✔ s'il est inscrit | ✔ s'il est inscrit | ✔ s'il est inscrit | ✘ |
| Voir ses propres résultats et corrections | ✔ selon politique | idem | idem | idem | idem | ✘ |
| Voir les tentatives d'un autre apprenant | ✘ | ✔ même établissement (`cohort:manage`) | ✔ même établissement | ✘ | ✔ (audit tracé) | ✘ |
| Indicateurs agrégés d'établissement | ✘ | ✔ même établissement | ✔ même établissement | ✘ | ✔ | ✘ |
| Créer / modifier une question ou un quiz (brouillon) | ✘ | `content:create` | `content:create` | ✘ | ✔ | ✘ |
| Relire / approuver (≠ auteur) | ✘ | ✘ | ✘ | `content:review` | ✔ (≠ auteur) | ✘ |
| Rattacher à une version de module / publier | ✘ | ✘ | `content:publish` | ✘ | ✔ | ✘ |
| Retrait de sécurité d'une question | ✘ | ✘ | ✘ | `content:review` | ✔ | ✘ |
| Annuler une tentative | ✘ | `cohort:manage` (même étab.) | `cohort:manage` | ✘ | ✔ | ✘ |
| Valider une compétence en pratique | ✘ | hors 2.3 (Phase 4) | hors 2.3 | hors 2.3 | hors 2.3 | ✘ |

Une nouvelle permission est proposée : **`assessment:view_results`** (lecture des résultats nominatifs), au
lieu de réutiliser `cohort:manage`, pour séparer gestion des inscriptions et accès aux résultats (décision
**Q-S1**). PostgreSQL : `nl_api` reçoit uniquement INSERT/UPDATE colonne par colonne sur les tables
éditoriales de brouillon et `EXECUTE` sur les fonctions de tentative ; **aucune** écriture directe sur
`exam_attempts.score_*`, `passed`, `status`, `attempt_responses.points_awarded/is_correct`,
`competency_assessments`.

## 10. Intégration à la progression

États distincts : **leçon vue** (`learning_events`) ≠ **quiz commencé** (tentative créée) ≠ **quiz terminé**
(tentative notée) ≠ **quiz réussi** (`passed`) ≠ **module complété** ≠ **programme complété**.

- Le rattachement `module_version_quizzes.required` fige, **par version de module**, si un quiz conditionne la
  complétion. `nl_enrollment_completion` devient : leçons obligatoires complétées **et** quiz obligatoires
  réussis (au moins une tentative notée `passed`, la meilleure tentative faisant foi).
- Échec : aucune régression ; nouvelle tentative selon la politique ; le module reste « en cours ».
- Retrait d'une question : n'invalide aucune réussite passée.
- Retrait d'une édition : règle 0012 inchangée (l'inscription n'est plus utilisable) ; la complétion déjà
  acquise reste dans l'historique.
- **Inscriptions existantes** : les éditions publiées avant 2.3 ne citent aucun quiz ⇒ leur règle de
  complétion est inchangée (non rétroactif). Les programmes sans quiz restent complétables sans quiz.
- Un quiz obligatoire ajouté exige **une nouvelle version de module puis une nouvelle édition**.

## 11. Compétences (ADR-0015)

| Notion | Source | Peut provenir d'un quiz ? |
|---|---|---|
| Connaissance théorique | contenu + objectifs | oui, comme **preuve** |
| Résultat d'évaluation | tentative notée | oui (c'est le quiz) |
| Compétence pratique observée | observation encadrée (Phase 4, validation humaine) | **non, jamais** |
| Qualification professionnelle / autorisation d'acte | ordre, employeur, juridiction | **non, jamais**, hors plateforme |

Un quiz réussi peut alimenter `competency_assessments` au plus jusqu'à `theory_proficient`, avec preuve
(`evidence` : tentative, version de quiz, version de question, date) ; `verified_in_practice` est interdit
depuis ce chemin (déclencheur d'origine). Les libellés à l'écran disent « connaissances théoriques évaluées »,
jamais « compétent », « certifié », « habilité ». Les compétences `is_regulated_act` affichent un avertissement
juridictionnel. Le référentiel n'étant pas peuplé, 2.3.5 dépend de l'insertion de compétences **non
cliniques ou fictives** pour les tests ; les compétences cliniques réelles exigent D10.

## 12. Workflow éditorial

`draft → medical_review → approved → published → archived` pour les versions de question et de quiz,
calqué sur ADR-0009 : auteur ≠ relecteur (déclencheur existant étendu), pas d'auto-approbation, sources
**actives et vérifiées** exigées pour un programme médical, relecture de traduction FR/EN tracée
(`editorial_decisions`), adaptation juridictionnelle par `jurisdiction_id`, version publiée protégée,
retrait de sécurité par ajout. **Toute publication de contenu clinique réel** (énoncés, corrigés,
explications) exige une validation qualifiée indépendante **et** D9 (MFA des rôles éditoriaux) **et** D10
(relecteurs médicaux qualifiés). En 2.3, seuls des contenus **synthétiques non médicaux** sont autorisés en
tests et démonstrations (par exemple « quiz de culture générale fictif »).
