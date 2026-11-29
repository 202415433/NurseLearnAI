# Sous-lot 2.2.6-a — Plan de tests (proposition, non écrits)

> Données exclusivement **fictives et non médicales** (programme `is_medical = false`, sources fictives,
> comptes `*@example.test`). Aucun compte n'est présenté comme relecteur médical qualifié. Outils existants :
> pytest API (PostgreSQL + Redis réels), Vitest, Playwright + axe, script PowerShell de validation.

| Id | Cas | Attendu | Niveau |
|---|---|---|---|
| E-01 | Accès éditorial autorisé (`content:create`, `content:review`) | pages accessibles dans la portée | e2e |
| E-02 | Accès apprenant (`student`) à `edition/…` | page « accès refusé », API 403/404 | e2e, API |
| E-03 | Accès inter-établissements (version d'un autre établissement par URL directe) | 404 « introuvable » | e2e, API |
| E-04 | Consultation d'une version précise (leçon, module, édition) | contenu, sources, empreinte affichés | e2e |
| E-05 | Auto-approbation (auteur = relecteur) | formulaire absent **et** API 403 `self_approval` en appel direct | e2e, API |
| E-06 | Demande de correction sans motif / avec motif | 422 `comment_required` / retour en brouillon, décision historisée | e2e |
| E-07 | Approbation autorisée sur données fictives (relecteur ≠ auteur, sources vérifiées, date ≤ 3 ans) | `approved`, décision avec empreinte | e2e |
| E-08 | Version figée : tentative de modification (UI et `PATCH` direct) | aucun formulaire ; API 409 `immutable`/`not_draft` | e2e, API |
| E-09 | Composition d'une édition valide (versions approuvées, prérequis cohérents) | brouillon enregistré, soumission possible | e2e |
| E-10 | Composition avec version incompatible (non approuvée, autre module, hors portée) | refus `unapproved_component` / `organization_scope` | API, e2e |
| E-11 | Prérequis incohérents (cycle, auto-prérequis, doublon) | 422 `prerequisite_cycle` / validation | API, e2e |
| E-12 | Source non vérifiée citée par une leçon à approuver | approbation refusée `source_unverified`, message clair | e2e |
| E-13 | Vérification d'une source par un relecteur **global** ; tentative par un relecteur d'établissement ou un auteur | succès / refus | API, e2e |
| E-14 | Rattachement inter-juridictions (version de leçon d'une autre juridiction dans l'édition) | refus selon la règle 0006 | API |
| E-15 | Publication médicale (programme `is_medical`, `medical_publication_enabled = false`) | **aucun bouton** ; explication D9/D10 ; appel direct 403 `medical_publication_disabled` | e2e, API |
| E-16 | Session révoquée pendant l'édition (déconnexion globale) | redirection connexion, aucune action appliquée | e2e |
| E-17 | Conflit concurrent : deux onglets modifient le même brouillon | second enregistrement 412, message « modifié depuis votre lecture » | e2e, API |
| E-18 | Navigation clavier complète (file, version, décision, composition, sources) | tout atteignable et activable, focus visible | e2e |
| E-19 | Interface française | aucune chaîne non traduite | e2e |
| E-20 | Interface anglaise | idem | e2e |
| E-21 | Mobile (360 × 740) | cartes empilées, onglets de comparaison, aucune perte d'action | e2e |
| E-22 | axe sur chaque écran (états normal, vide, erreur, figé) | 0 violation | e2e |
| E-23 | Absence de fuite de secrets (HTML, flux RSC, journaux, réponses d'erreur) | aucune valeur d'environnement, jeton ou clé | e2e, CI |
| E-24 | Non-régression médias (parcours médias réel, ClamAV réel) | suite existante verte | CI |
| E-25 | Non-régression parcours apprenant (inscription, leçon, progression) | suite existante verte | CI |
| E-26 | Réauthentification exigée (session > 30 min) avant une décision | `ReauthCard`, puis action possible | e2e |
| E-27 | Bouton masqué mais appel direct de l'action par un utilisateur sans permission | refus API (l'affichage n'autorise rien) | API |
| E-28 | File de relecture filtrée (M1) : filtres hors portée ou valeurs invalides | aucune fuite, 422 | API |
| E-29 | Comparaison de versions d'éléments différents | 422 `incomparable` | API, e2e |
| E-30 | Publication d'une édition non approuvée (appel direct) | 409 `transition_forbidden` | API |
| E-31 | Pré-contrôle de complétude (M3) | liste des blocages identique à celle de la publication, aucun changement d'état | API |
| E-32 | Édition historique : consultation en lecture seule, aucune action | conforme | e2e |
| E-33 | Publication non médicale fictive par `content:publish` | `published`, journalisée | e2e |
| E-34 | Source sans URL/DOI/ISBN ; URL non `https://` | 422 | API, e2e |
| E-35 | Source affichée « vérifiée » sans `verified_by`/`last_verified_at` | impossible (rendu dérivé de l'API) | e2e |
| E-36 | Retrait de source sans motif / avec motif | 422 / `withdrawn` | API |
| E-37 | Contrastes du design system sur les nouveaux composants | CI « Design system » verte | CI |
| E-38 | Aucune nouvelle dépendance npm/pip, audit des dépendances | CI verte | CI |
| E-39 | Passage Windows complet incluant `sauvegarde_worker_arrete_non_redemarre` (après préflight mémoire, sans contournement) | PASS | Windows |
| E-40 | Bandeau « données de démonstration » présent hors production | conforme | e2e |

Les cas E-26 à E-40 sont issus de l'audit. Le passage Windows (E-39) est le **prochain passage complet pertinent**
pour le contrôle de sauvegarde en attente, si 2.2.6-a4 précède 2.3.1.
