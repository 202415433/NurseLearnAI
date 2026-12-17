# Phase 2.2.6-b — Plan : composition des versions de module, archivage et abandon

> Autorisation : 2026-12-11 (décisions D-B1 à D-B6, conditions complémentaires) ; démarrage confirmé le 2026-12-14
> après la fusion de la PR documentaire #30. Branche `phase-2.2.6b-module-composition`, issue de `main` `83feecb`.
> Traçabilité : [PHASE2.2.6B-TRACEABILITY](PHASE2.2.6B-TRACEABILITY.md).

## 1. Objet

Livrer l'**interface Web** de la composition des versions de module (B1) et des actions d'archivage et d'abandon
des versions (B2), reportées par 2.2.6-a, avec leurs tests et leur validation (B3). L'API et la base fournissent
déjà les mécanismes (2.2.2-b, 0006, 0013) : la phase n'ajoute **ni migration, ni endpoint, ni permission, ni statut,
ni dépendance**, et ne modifie pas la logique de l'API.

## 2. Décisions approuvées

| Décision | Contenu approuvé | Conditions |
|---|---|---|
| D-B1 | Aucune migration | aucune modification de `database/`, des migrations ni de 0013 ; arrêt et proposition si un invariant SQL manque |
| D-B2 | Aucune suppression de version dans l'interface ; abandon avec motif seulement | endpoints `DELETE` inchangés ; aucune action serveur ne les appelle pour une version pédagogique ; risque résiduel documenté (§ 6) |
| D-B3 | Archiver et abandonner pour `lesson-versions`, `module-versions`, `releases` | états, permissions, motifs et réauthentification existants ; conséquences de l'archivage d'une édition publiée établies avant exposition (§ 4) |
| D-B4 | Juridiction : avertissement non bloquant ; refus au niveau de l'édition | indépendance juridictionnelle des versions de module (ADR-0010) ; « sans juridiction » distinguée d'une juridiction précise ; démonstration que soumission, approbation et publication ne contournent pas le contrôle (données fictives) |
| D-B5 | `components/media/ReauthCard.tsx` réutilisé sans déplacement | après réauthentification : session, permissions, état et concurrence revérifiés ; motif conservé si possible ; nouvelle confirmation si l'état a changé ; aucune répétition automatique |
| D-B6 | PR documentaire séparée avant le développement | réalisée : PR #30 (fusion `83feecb`) |

## 3. Mécanismes existants réutilisés

| Besoin | Mécanisme existant |
|---|---|
| Lister les versions d'un module | `GET /api/v1/editorial/modules/{id}` (`versions`) |
| Lire une version | `GET /module-versions/{id}` (ETag) |
| Créer un brouillon vide ou recopié | `POST /modules/{id}/versions` (`lessons: []` ou `from_version_id`) — réauthentification, `content:create`, verrou consultatif ; la recopie ne reprend **aucun** rattachement de quiz (copie des seules tables `module_version_lessons` et `module_version_lesson_versions`) |
| Modifier un brouillon | `PATCH /module-versions/{id}` — `If-Match` obligatoire, verrou de ligne, brouillon seulement |
| Versions de leçon par langue et juridiction | `GET /lessons/{id}` (`locale`, `jurisdiction_id`, `status`) ; codes des juridictions par `GET /api/v1/jurisdictions` |
| Soumettre, historique, comparer | `POST /{kind}/{id}/submit`, `GET /{kind}/{id}/decisions`, `GET /{kind}/{id}/diff` (pages de relecture de 2.2.6-a) |
| Archiver, abandonner | `POST /{kind}/{id}/archive` (`content:review` ou `content:publish`, depuis approuvé ou publié), `POST /{kind}/{id}/abandon` (`content:create`, depuis brouillon) — motif 5 à 1 000 caractères, réauthentification |
| Invariants | 0006 : naissance en brouillon, numérotation, contenu modifiable en brouillon seulement, version FR obligatoire, leçon du module et version de la leçon et de la langue (clés composites), validation à la soumission et à l'approbation, archivage refusé si une édition publiée cite la version, journal des décisions ; contrôle de juridiction à l'édition (`nl_validate_release_v2`) |

## 4. Archivage d'une édition publiée — conséquences établies avant exposition (D-B3)

Constat sur `main` `83feecb` (0006 § 8.2–8.3, 0012 `nl_learning_access`, `nl_enroll`, progression) :

| Aspect | Conséquence de l'archivage (`published → archived`) |
|---|---|
| Nouveaux accès (nouvelles inscriptions) | `nl_enroll` n'inscrit que sur une édition **publiée** et non retirée : s'il n'en reste aucune, refus `nl:not_available` |
| Inscriptions actives | accès conservé : `nl_learning_access` admet une édition `published` **ou** `archived` |
| Inscriptions terminées (`completed`) | accès conservé, comme ci-dessus |
| Inscriptions suspendues, en attente, révoquées | aucun accès, comme avant (le statut de l'inscription décide) |
| Progression | conservée et poursuivie : les versions d'une édition `published` ou `archived` restent admises |
| Prérequis | inchangés : figés par édition (`program_release_prerequisites`) |
| Accès aux leçons | inchangé pour les inscrits (même politique unique) |
| Accès aux médias | inchangé pour les inscrits : la diffusion utilise la même politique `nl_learning_access` |
| Éditions qui partagent les mêmes versions | non modifiées ; les versions restent `published` ; un module ou un programme ne passe `archived` au catalogue que si **aucune** autre édition publiée ne le contient |
| Catalogue | le programme disparaît du catalogue public s'il n'a plus d'édition publiée |

L'archivage est **éditorial** ; le **retrait de sécurité** (`nl_release_retract`, table
`program_release_retractions`) est le seul mécanisme qui coupe l'accès des inscrits. Ce comportement est conforme
aux décisions approuvées (ADR-0009 § 8 ; plans 2.2.2 et 2.2.2-a ; validation 2.2.1) : **aucune incohérence de
sécurité**, aucune règle d'inscription modifiée. L'interface l'explique avant confirmation et ne présente jamais
l'archivage comme un retrait.

## 5. Lots

### B1 — Composition des versions de module

- Page du module (`edition/modules/[id]`) : section « Versions du module » (numéro, état, dates, auteur), lien vers
  chaque version, création d'un brouillon **vide** ou **par recopie** d'une version existante (réauthentification).
- Page `edition/modules/[id]/versions/[vid]` (nouvelle) : identifiant de version rattaché au module de l'adresse,
  sinon page introuvable ; métadonnées ; leçons retenues avec versions FR/EN, état et juridiction ; historique et
  comparaison (pages de relecture existantes) ; soumission.
- Éditeur (brouillon et `content:create` seulement) : une ligne par leçon du module — inclusion, version française
  (obligatoire), version anglaise (facultative), position, caractère obligatoire ; résumé des changements ; ETag
  relu à l'affichage et envoyé en `If-Match`.
- Conflit 412 : aucune écriture ; message ; rechargement explicite ; la proposition non enregistrée est conservée
  10 minutes dans un cookie `HttpOnly` du navigateur de l'auteur et affichée en lecture seule pour comparaison ;
  aucune fusion silencieuse.
- Juridiction (D-B4) : « Sans juridiction (toutes) » ou le code de la juridiction ; avertissement non bloquant si
  plusieurs juridictions sont mélangées ; refus maintenu à l'édition.
- Aucun rattachement de quiz.

### B2 — Archivage et abandon

- Composant de confirmation accessible (`<details>` natif, sans bibliothèque) : conséquences propres au type et à
  l'action, motif obligatoire (5 à 1 000 caractères), case de confirmation, annulation.
- Actions proposées seulement dans les états et avec les permissions qui les permettent : abandon (brouillon,
  `content:create`), archivage (approuvé ou publié, `content:review` ou `content:publish`) ; l'API revérifie tout.
- Avant l'appel, l'action serveur relit l'état : s'il diffère de l'état confirmé, **aucune mutation** et nouvelle
  confirmation demandée (`state_changed`).
- Réauthentification : la page affiche `ReauthCard` ; le motif saisi est conservé 10 minutes dans un cookie
  `HttpOnly` et prérempli ; l'utilisateur doit confirmer de nouveau (aucune répétition automatique).
- Écrans : relecture (trois types), version de module, édition ; aucun bouton de suppression.
- Édition non publiée citant une version de module archivée : avertissement, référence affichée, aucun
  remplacement automatique ; blocage à la soumission inchangé.
- Historique : acteur de chaque décision affiché (« vous » ou identifiant court).

### B3 — Interface et validation

FR/EN complets (liste fermée des codes, dont `missing_base_locale`, `reviewer_not_independent`, `history`,
`born_draft`, `version_sequence`, `forged_review`, `state_changed`) ; bureau et mobile ; WCAG 2.2 AA visé (axe sans
violation n'est pas une certification) ; clavier et focus visible ; états de chargement, vides, d'erreur, de lecture
seule, de succès et de conflit ; tests API, Vitest, Playwright, axe, adversariaux et de concurrence ; captures FR/EN
bureau et mobile (données fictives) ; `scripts/validate-phase2.2.6b.ps1` avec la chaîne complète.

## 6. Limites et risques documentés

- **Suppression directe par l'API** : `DELETE /lesson-versions/{id}` et `DELETE /module-versions/{id}` restent
  appelables pour un brouillon **jamais soumis** par un détenteur de `content:create` (réauthentification,
  `If-Match`). L'interface ne les expose pas ; la capacité **n'est pas supprimée** au niveau global.
- **Modèle collaboratif** : tout détenteur de `content:create` dans la portée peut modifier ou abandonner le brouillon
  d'un autre auteur (`nl_check_transition_actor`) ; accepté ; l'auteur et l'acteur sont affichés et journalisés.
- **Juridiction** contrôlée à l'édition seulement (ADR-0010) ; l'interface avertit plus tôt.
- **Édition non publiée citant une version archivée** : bloquée à la soumission seulement ; avertissement affiché.
- Risques résiduels antérieurs inchangés (VALIDATION 2.3.1 § 7).

## 7. Validation Windows

Préalables : au moins 2,5 Go de mémoire disponible, dix services sains, aucune validation concurrente, espace disque,
sauvegarde chiffrée et restauration isolée, signatures ClamAV chargées cohérentes avec le disque et d'un âge
**strictement inférieur à 42 h** (âge + 5 h < 47 h ; limite applicative de 48 h inchangée). Tests privilégiés dans
le cluster jetable (garde EV-3, preuve négative, comparaison des comptes). Chaîne : 2.3.1, 2.2.6-a, 2.2.4, 2.2.3-e,
2.2.3-d, R3, D14, 2.2.3-c, 2.2.3-b, 2.2.3-a, 2.2.2-c, 2.2.2-b, 2.2.2-a, 2.2.1, 2.1, 2.0, 1.2. En cas d'échec :
journal conservé, cause qualifiée (produit, infrastructure, script), proposition, attente d'autorisation.

## 8. Git

Commits distincts : plan et traçabilité ; B1 ; B2 ; B3 ; documentation et résultats. Transfert par bundle vers
Windows. Aucun push ni PR fonctionnelle sans autorisation finale.
