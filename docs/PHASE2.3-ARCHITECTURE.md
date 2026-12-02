# Phase 2.3 — Architecture des évaluations pédagogiques

> **Statut : proposition documentaire, rien n'est implémenté.** Orientations acceptées sous réserve le
> 2026-11-29 ; arbitrages Q-F1 et Q-P1 à Q-P4 **tranchés** ; ADR [0012](adr/0012-versionnement-des-evaluations.md),
> [0013](adr/0013-tentatives-et-notation-deterministe.md), [0014](adr/0014-protection-des-reponses.md),
> [0015](adr/0015-competences-evaluees.md) en statut **proposé**. Modèle : [DATA-MODEL](PHASE2.3-DATA-MODEL.md).
> Sécurité : [SECURITY](PHASE2.3-SECURITY.md). Décisions : [PLAN § 2](PHASE2.3-PLAN.md).

Un quiz NurseLearn AI mesure des **connaissances théoriques**. Il ne délivre ni certification, ni attestation
officielle, ni qualification clinique, ni autorisation d'exercer ou d'accomplir un acte. Aucune notation par IA.

## 1. Périmètre officiel et arbitrages

| Sujet | Référence | Arbitrage du 2026-11-29 |
|---|---|---|
| Formats de Phase 2 | F3.1 prévoyait choix unique, vrai/faux, choix multiples, **réponse courte** | **Tranché (Q-F1)** : QCU, QCM, Vrai/Faux, **Association**. Réponse courte **reportée** à un lot ultérieur (avec la correction manuelle F3.6), non supprimée. Motifs : notation déterministe, reproductibilité, compatibilité multilingue, réduction des ambiguïtés, absence de correction par IA. F3.1 et la feuille de route sont mises à jour |
| Seuil | `quizzes.pass_mark_pct DEFAULT 70` | **Tranché (Q-P1)** : 80 % par défaut, configurable et figé par version de quiz, sans modification rétroactive ; **pas une norme réglementaire** |
| Règle QCM | — | **Tranché (Q-P2)** : tout ou rien, ensemble sélectionné **exactement égal** à l'ensemble attendu ; ni pénalité, ni crédit partiel |
| Règle d'association | — | **Tranché (Q-P3)** : proportionnelle aux paires correctes ; absentes ou incorrectes = 0 ; jamais au-delà du barème ; doublons et associations invalides refusés |
| Arithmétique et arrondi | — | **Tranché (Q-P4)** : décimal exact, seuil comparé avant arrondi, affichage à 2 décimales par **troncature** (§ 4) ; aucun calcul fiable côté navigateur |
| État « annulée » | `exam_attempts.status = 'voided'` | **Tranché (Q-A1)** : `voided` conservé |
| Chronométrage | F3.4 = Phase 4 | durée maximale **désactivée par défaut** ; expiration décidée par le serveur |
| Statistiques | F3.7 = Phase 4 | 2.3 : agrégats minimaux par version de quiz |
| Complétion | PHASE2.2-PLAN : « + quiz réussi à partir du lot 2.3 » ; F2.5 | quiz **facultatif par défaut** ; obligatoire si la version de module le fige |

## 2. Vue d'ensemble

```mermaid
flowchart LR
  subgraph Editorial["Éditorial (auteur ≠ relecteur)"]
    Q[Version de question\n+ options + corrigé + sources] --> QV[Version de quiz\n+ politique figée]
    QV --> MV[Version de module]
    MV --> R[Édition publiée]
  end
  subgraph Learner["Apprenant"]
    A[Tentative] -->|réponses| S[Soumission idempotente]
    S --> G[[Notation SQL déterministe]]
    G --> RES[Score + restitution\nselon le mode]
  end
  R -->|nl_learning_access| A
  G --> P[Progression]
  G --> C[Preuve théorique]
```

Couches : **SQL** (invariants, notation, restitution, privilèges) → **API** (session, validation de forme,
idempotence, schémas sans corrigé) → **Web** (rendu serveur sans corrigé). Le navigateur n'est jamais source de
vérité pour le temps, le score ou la correction.

## 3. Formats

Les options sont des lignes `answers` figées, identifiées par un **UUID opaque** ; le corrigé n'est jamais
transmis avant la restitution autorisée.

| | QCU (`single_choice`) | QCM (`multiple_choice`) | Vrai/Faux (`true_false`) | Association (`matching`) |
|---|---|---|---|---|
| Structure | énoncé + 2 à 6 options | énoncé + 3 à 8 options | affirmation + options fixes Vrai, Faux | énoncé + 2 à **8** éléments gauches + 2 à 10 éléments droits (distracteurs permis) |
| Corrigé | exactement 1 correcte | ≥ 1 correcte et ≥ 1 incorrecte | exactement 1 correcte | chaque élément gauche → exactement 1 élément droit ; un élément droit peut servir plusieurs fois **seulement** si la version le déclare |
| Réponse (JSON) | `{"selected": "<id>"}` | `{"selected": ["<id>", …]}` | `{"selected": "<id>"}` | `{"pairs": {"<gauche>": "<droit>", …}}` |
| Validation serveur | id ∈ options | ids ⊂ options, **aucun doublon** | id ∈ {Vrai, Faux} | clés ⊂ gauches, valeurs ⊂ droits, **pas de clé en double** (JSON dupliqué refusé à l'analyse), réutilisation d'un droit refusée sauf déclaration ; toute violation ⇒ 422, rien n'est enregistré |
| Notation | tout ou rien | **ensemble choisi = ensemble attendu** ⇒ points, sinon 0 | tout ou rien | `points × bonnes_paires / nb_gauches` ; absente ou incorrecte = 0 ; plafond = points |
| Non répondue | 0 | 0 (jamais négatif) | 0 | 0 |
| Mélange | selon la politique ; graine par tentative figée | idem | **ordre fixe** | droits mélangés selon la politique ; gauches ordre auteur |
| Accessibilité | `fieldset`/`legend`, radios | cases à cocher + consigne « plusieurs réponses possibles » | radios | une **liste déroulante** par élément gauche ; aucun glisser-déposer obligatoire (WCAG 2.5.7) |
| Traduction | FR et EN requis avant relecture ; relecture de traduction tracée | idem | idem | idem |
| Cas limites | « toutes les réponses » interdit | « aucune » interdit ; toutes correctes interdit | affirmation dépendant de la juridiction ⇒ `jurisdiction_id` | paires ambiguës refusées en relecture |

## 4. Politique figée d'une version de quiz

| Paramètre | Défaut | Notes |
|---|---|---|
| `pass_mark_pct` | **80,00** | 0 < seuil ≤ 100 (0 % interdit) |
| `feedback_mode` | `training` | `training` ou `assessment` (§ 7) |
| `max_attempts` | **3** | 1 à 20 ; illimité non proposé en 2.3 |
| `cooldown_seconds` | 0 | délai entre deux tentatives |
| `time_limit_seconds` | **NULL (désactivé)** | si activé : ≥ 5 min, prolongation accessible (§ UX) |
| `shuffle_questions`, `shuffle_options` | faux | graine figée par tentative |
| `min_valid_questions` | `min(5, nombre de questions)` | 1 ≤ valeur ≤ nombre de questions ; § 8 (retraits) |
| `essential_objective_ids` | aucun | objectifs devant rester couverts après un retrait (Q-V1b) |
| Nombre de questions | — | 1 à 200 par version |
| Règles de notation | QCM tout ou rien, association proportionnelle | figées (Q-P2, Q-P3), enregistrées dans chaque tentative (`grading_rule`) |

Tout est immuable dès `approved`. Une modification exige une nouvelle version de quiz, puis une nouvelle
version de module et une nouvelle édition : **aucune** modification rétroactive.

**Arrondi d'affichage (Q-P4)** : le calcul se fait en entiers exacts (formule normative et bornes :
ADR-0013, corrigée le 2026-11-29). L'affichage tronque à deux
décimales (vers zéro) points et pourcentage. Raison : un résultat exactement inférieur au seuil ne peut jamais
s'afficher égal au seuil (79,996 % s'affiche 79,99 %, jamais 80,00 %), et un résultat réussi s'affiche toujours
≥ seuil. Les scores étant non négatifs, la troncature n'a pas d'ambiguïté de signe. Le serveur renvoie les valeurs
affichables ; le navigateur ne recalcule rien.

## 5. Versionnement (ADR-0012)

1. Chaîne figée : **édition → version de module → version de quiz → versions de question → options**.
2. Filiation : `lineage_id`, `version_no`, `derived_from_id` (DATA-MODEL § 3.1).
3. Éditions déjà publiées : elles ne citent aucun quiz ; elles restent **inchangées**.
4. Chaque tentative cite `release_id` + `quiz_version_id` ; `form_snapshot` = formulaire apprenant **sans
   corrigé** (DATA-MODEL § 3.2).

## 6. Tentatives (ADR-0013)

```mermaid
stateDiagram-v2
  [*] --> in_progress : créer (accès valide, quota, délai)
  in_progress --> submitted : soumettre (apprenant, idempotent)
  in_progress --> expired : échéance serveur dépassée
  in_progress --> voided : annulation (motif énuméré)
  submitted --> graded : notation (même transaction)
  expired --> graded : notation des réponses enregistrées (si Q-A2 = oui)
  graded --> [*]
  voided --> [*]
```

Règles : une seule tentative `in_progress` par (inscription, version de quiz) ; **reprise** autorisée tant que la
tentative est `in_progress`, non échue, et que l'accès reste valide ; soumission **définitive**, sous verrou de
ligne, **idempotente** (même `submit_request_id` ⇒ même résultat) ; temps et expiration décidés par le serveur ;
aucun score venant du navigateur. `nl_learning_access` est revérifié à **chaque** écriture.

### 6.1 Quota : quelles tentatives consomment une tentative

Une tentative **consomme le quota dès sa création**. Seules des annulations décidées hors du contrôle de
l'apprenant, avec un motif énuméré et un événement d'audit, la rendent **non imputable** (`quota_imputable = false`).

| Situation | Statut | Imputée ? | Justification |
|---|---|---|---|
| Tentative commencée (en cours) | `in_progress` | **oui** | empêche d'ouvrir/abandonner pour découvrir les questions |
| Soumise et notée | `graded` | **oui** | — |
| Expirée | `expired` (puis `graded` si Q-A2) | **oui** | la limite de temps est connue d'avance |
| Annulée par l'apprenant | `voided` / `learner_abandoned` | **oui** | une annulation ne doit pas contourner la limite |
| Annulée pour raison de sécurité (retrait de question, aucune question valide, retrait d'édition) | `voided` / `safety_retraction`, `no_valid_question`, `release_retracted` | **non** | cause éditoriale, extérieure à l'apprenant |
| Inscription suspendue ou révoquée | `voided` / `enrollment_suspended`, `enrollment_revoked` | **non** | décision de l'établissement ; aucune réponse notée |
| Incident technique **confirmé côté serveur** (indisponibilité journalisée ayant empêché l'enregistrement ou la soumission avant l'échéance) | `voided` / `technical_incident` | **non**, sur décision tracée d'un gestionnaire `cohort:manage` du même établissement ou d'un administrateur, avec référence d'incident | sans incident confirmé, la tentative reste `in_progress` et se **reprend** ; une coupure réseau ou un navigateur fermé n'est pas un incident |
| Annulation administrative sans motif de sécurité ou d'incident | `voided` / `administrative` | **oui** | évite qu'une annulation de complaisance rende des tentatives |

L'apprenant ne peut déclencher **aucun** motif non imputable. Tout passage à `quota_imputable = false` produit
un événement `quota_restored` (acteur, motif, référence).

### 6.2 Courses concurrentes (Q-A2, approuvée)

Verrou de ligne de la tentative pour toute opération, heure lue par `clock_timestamp()` après le verrou ; à
l'échéance, l'opération en cours déclenche d'abord l'expiration (`expired` puis `graded`, réponses verrouillées,
absentes = 0) puis est refusée ; tableau complet des courses dans ADR-0013.

## 7. Restitution des corrections (ADR-0014)

Deux modes figés par version de quiz :

| | `training` (entraînement) | `assessment` (évaluation) |
|---|---|---|
| Score et réussite | après notation | après notation |
| Justesse question par question | après soumission définitive | **non** avant clôture |
| Explications et corrigé | après soumission définitive de **cette** tentative | **après clôture** |
| Clôture | — | (a) quota imputable épuisé, **ou** (b) quiz réussi (les tentatives suivantes sont alors fermées) |
| Usage pour la complétion | **interdit** (Q-M1 approuvée : `training` réservé aux quiz facultatifs) | **obligatoire** pour tout quiz `required`, imposé en base |

**Aucune** réponse correcte n'est transmise avant soumission. Anti-oracle : aucun point d'accès ne note des
réponses hors d'une tentative autorisée ; l'enregistrement d'une réponse ne note pas ; en mode `assessment`, seul
le score global est connu avant clôture, et le nombre d'interrogations est borné par le quota ; mélange et délai
facultatifs. Limites de confidentialité : une fois communiqué, le corrigé peut être copié ou partagé par
l'apprenant ; la plateforme ne peut pas l'empêcher (captures d'écran). Les corrigés sont servis en `no-store`,
jamais exportés, et c'est une raison supplémentaire pour laquelle ces quiz **ne sont pas certificatifs**.

## 8. Retraits de sécurité

| Sujet | Règle déterministe |
|---|---|
| Nouvelles tentatives | question retirée **exclue** du formulaire ; si moins de `min_valid_questions` questions valides, la version de quiz est **bloquée** pour les nouvelles tentatives (événement) jusqu'à une nouvelle version |
| Tentatives en cours | la question est **neutralisée** (masquée, réponse ignorée) ; si le nombre de questions valides restant < `min_valid_questions` **ou** si un objectif essentiel n'est plus couvert (Q-V1b), la tentative est **annulée** (`safety_retraction`, non imputable) |
| Nouveau dénominateur | `max_units` = somme des points des questions **non neutralisées** du formulaire |
| Seuil | même **pourcentage** appliqué au nouveau dénominateur |
| Toutes neutralisées | tentative **annulée** (`no_valid_question`, non imputable), **jamais réussie** |
| Tentatives déjà notées | **immuables** : note, réussite et réponses ne sont ni effacées ni recalculées ; la tentative est signalée **« non fiable pour les usages futurs »** (signal dérivé : une question de son formulaire est retirée ; événement `flagged_unreliable`) |
| Progression | une réussite passée reste acquise (non rétroactif) ; inscription terminée jamais rouverte ; quiz obligatoire devenu invalide : **blocage pédagogique sécurisé** (Q-V2 approuvée, 15 règles d'ADR-0013) — aucune réussite ni validation automatique, prérequis non contournés, apprenant informé, équipe éditoriale alertée |
| Compétences | les preuves issues de tentatives signalées sont **exclues** de tout calcul futur de l'indicateur théorique ; l'indicateur est recalculé pour l'avenir, l'historique de preuves reste intact |
| Quota | neutralisation : aucune incidence ; annulation pour sécurité : non imputable |
| Audit | `question.safety_retracted` (auteur, motif), `attempt.question_neutralized`, `attempt.voided`, `attempt.flagged_unreliable`, `quiz_version.blocked`, `competency.evidence_excluded` |

## 9. Accès et permissions

Chaque action apprenant revérifie : session → compte actif → `learning:participate` → inscription active
(établissement, juridiction) → édition publiée non retirée → module de l'édition → version de leçon (quiz de
leçon) → prérequis figés → version de quiz citée → quota, délai → questions non retirées. Proposition :
`nl_quiz_access(user, release, quiz_version)` qui **appelle** `nl_learning_access` sans dupliquer ses règles.

Permissions **réelles** (seed `0001_reference_data.sql`) : student = `learning:participate` ; instructor =
`content:create`, `exam:create`, `exam:grade`, `competency:verify`, `cohort:manage`, `student:view_progress` ;
medical_reviewer = `content:review`, `content:publish` ; org_admin = `cohort:manage`, `student:view_progress`,
`org:manage` ; admin = toutes sauf `media:scan`.

| Action | student | instructor | medical_reviewer | org_admin | admin |
|---|---|---|---|---|---|
| Tenter, reprendre, soumettre (sa propre inscription) | ✔ | ✔ si inscrit | ✔ si inscrit | ✔ si inscrit | ✔ si inscrit |
| Ses propres résultats et corrections (selon le mode) | ✔ | ✔ | ✔ | ✔ | ✔ |
| Statut de complétion des apprenants suivis (sans score) | ✘ | `student:view_progress`, même étab. | ✘ | `student:view_progress`, même étab. | ✔ |
| Résultats individuels (scores, tentatives) | ✘ | **seulement** avec `assessment:view_results` | ✘ | **seulement** avec `assessment:view_results` | ✔ motif + audit |
| Agrégats d'établissement | ✘ | idem | ✘ | idem | ✔ |
| Créer/modifier questions et quiz (brouillon) | ✘ | `content:create` | ✘ | ✘ | ✔ |
| Relire / approuver (≠ auteur) | ✘ | ✘ | `content:review` | ✘ | ✔ (≠ auteur) |
| Rattacher et publier (via l'édition) | ✘ | ✘ | `content:publish` | ✘ | ✔ |
| Retrait de sécurité | ✘ | ✘ | `content:review` | ✘ | ✔ |
| Annuler une tentative (motifs § 6.1) | ✘ | `cohort:manage`, même étab. | ✘ | `cohort:manage`, même étab. | ✔ |
| Valider une compétence en pratique | ✘ | hors 2.3 | ✘ | ✘ | hors 2.3 |

Aucun accès inter-établissements. Un apprenant sans établissement (`enrollments.organization_id` NULL) n'est
visible d'aucun gestionnaire d'établissement.

### 9.1 `assessment:view_results` (principe approuvé ; modalités en attente)

| Sujet | Proposition |
|---|---|
| Porteur | permission portée par un **nouveau rôle applicatif** `results_viewer`, **jamais** ajoutée aux rôles `instructor` ou `org_admin` (les permissions du projet sont attribuées par rôle : l'ajouter à ces rôles la donnerait à tous les détenteurs de `cohort:manage`) |
| Rôles admissibles | un utilisateur qui détient déjà `instructor` ou `org_admin` **dans le même établissement** (garde SQL) |
| Attribution | par un `org_admin` (`org:manage`) de l'établissement ou un administrateur ; ligne `user_roles` avec `organization_id` obligatoire ; `audit_logs` |
| Révocation | suppression de la ligne `user_roles` par les mêmes acteurs ; automatique si le rôle prérequis disparaît ; `audit_logs` |
| Périmètre | inscriptions dont `organization_id` = établissement du rôle ; jamais d'autres établissements |
| Individuel | score, réussite, n° et dates des tentatives ; **jamais** les réponses détaillées en 2.3 (Q-S4 refusée le 2026-11-29) |
| Agrégats | par version de quiz ; cellules masquées si effectif < 5 |
| Historique | tentatives des inscriptions de l'établissement, y compris terminées, dans la limite de la politique de rétention (§ SECURITY 6) |
| Journalisation | chaque lecture individuelle : `audit_logs` (acteur, établissement, inscription, tentatives) ; agrégats : journalisés par requête |
| Données personnelles | finalité pédagogique ; information des apprenants (mise à jour des textes de confidentialité avant production) ; pas d'export en 2.3 ; AIPD (R1) |

Note : la permission existante `student:view_progress` reste limitée aux **statuts de progression** (module
terminé, quiz obligatoire réussi ou non) sans score ni tentative.

## 10. Progression

États distincts : **consultation de leçon** (`learning_events`) ≠ **tentative commencée** ≠ **quiz terminé**
(tentative `graded`) ≠ **quiz réussi** (`passed`) ≠ **module terminé** ≠ **programme terminé**.

- Quiz **facultatif par défaut** ; `module_version_quizzes.required` fige, **par version de module**, un quiz
  obligatoire pour terminer le module.
- `nl_enrollment_completion` : leçons obligatoires terminées **et** quiz obligatoires réussis (au moins une
  tentative `graded` et `passed`).
- Échec : aucune régression ; nouvelle tentative selon le quota.
- **Inscriptions terminées** : liées à leur édition figée ; une nouvelle version de quiz exige une nouvelle
  version de module et une nouvelle édition, donc **ne rouvre jamais** une inscription terminée.
- Éditions publiées avant 2.3 et programmes sans quiz : règle de complétion **inchangée**.

## 11. Compétences théoriques (ADR-0015)

| Notion | Peut provenir d'un quiz ? |
|---|---|
| Connaissance théorique | oui, comme **preuve** |
| Résultat d'évaluation | oui |
| Compétence pratique observée (`verified_in_practice`) | **jamais** |
| Qualification professionnelle, certification, autorisation d'exercer | **jamais**, hors plateforme |

Conditions minimales proposées (Q-C2, en attente) pour `theory_proficient` :

1. Au moins **3 questions distinctes** (versions publiées, non retirées) liées à la compétence, réussies dans une
   tentative `graded` en mode **`assessment`** ; **jamais** une seule question correcte.
2. **Couverture** : chaque objectif de la version de module lié à la compétence est couvert par au moins une de
   ces questions.
3. Taux sur le sous-ensemble de questions liées à la compétence ≥ seuil de la version de quiz (80 % par défaut).
4. Tentative non signalée « non fiable ».
5. Traçabilité : preuve rattachée à la tentative, à la version de quiz, aux versions de question, à l'édition, à la
   **juridiction** de l'inscription et à la **version du référentiel** (`competency_framework_version`).
6. Portée `to_verify` ou acte réglementé (`is_regulated_act`) : avertissement juridictionnel obligatoire.

Niveaux inférieurs : `emerging` (au moins une preuve, taux < 50 %), `developing` (50 % ≤ taux < seuil).

| Niveau | Français | English |
|---|---|---|
| `not_assessed` | Non évalué | Not assessed |
| `emerging` | Connaissances théoriques émergentes | Emerging theoretical knowledge |
| `developing` | Connaissances théoriques en cours d'acquisition | Theoretical knowledge in progress |
| `theory_proficient` | Connaissances théoriques démontrées (évaluation en ligne) | Theoretical knowledge demonstrated (online assessment) |
| Mention obligatoire | « Indicateur théorique : n'atteste aucune compétence pratique, qualification, certification ni autorisation d'exercer. » | "Theoretical indicator only: does not attest practical competence, qualification, certification or authorization to practise." |

## 12. Workflow éditorial

`draft → medical_review → approved → published → archived` pour questions et quiz, calqué sur ADR-0009 :
auteur ≠ relecteur, pas d'auto-approbation, sources actives et vérifiées pour un programme médical, relecture
de traduction tracée, adaptation par juridiction (nouvelle lignée), version publiée protégée, retrait de sécurité
par ajout. Toute publication clinique réelle exige une validation qualifiée indépendante **et** D9 **et** D10.
En 2.3, contenus **synthétiques non médicaux** seulement.
