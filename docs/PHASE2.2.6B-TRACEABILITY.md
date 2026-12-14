# Phase 2.2.6-b — Matrice de traçabilité

> Statuts autorisés : Livré et testé · Livré mais non testé · À développer · Report approuvé · Bloqué.
> Une API existante ne suffit pas à déclarer une fonctionnalité Web livrée. Les 41 exigences initiales sont
> conservées ; S-01 à S-16 traduisent les conditions de l'autorisation du 2026-12-11. Résultats réels :
> complétés à la validation ([VALIDATION-PHASE2.2.6B](VALIDATION-PHASE2.2.6B.md)).

> **Au 2026-12-14** : « Livré et testé » = preuve LOCALE (conteneur, pile réelle, Chrome). La validation Windows
> (B3-13 à B3-16, S-15, S-16) et la CI 8/8 (B3-17, exige un push non autorisé) ne sont PAS exécutées : « Livré mais non
> testé ». Rien n'est clôturé sous Windows sans le journal du script.

## Exigences initiales (B1-01 à B1-14, B2-01 à B2-10, B3-01 à B3-17)

| ID | Source | Description | Fonctionnalité | Fichier / composant | Endpoint | Permission | Test prévu | Critère d'acceptation | Résultat réel | Statut |
|---|---|---|---|---|---|---|---|---|---|---|
| B1-01 | roadmap b1 | Consulter les versions d'un module | Section « Versions du module » | `edition/modules/[id]/page.tsx` | `GET /modules/{id}` | portée d'édition | Vitest ; e2e `edition-266b` | liste triée : numéro, état, dates, auteur, lien | Vitest ; e2e G-01 (liste, auteur « vous ») | Livré et testé |
| B1-02 | b1 | Consulter une version de module | Page de version | `edition/modules/[id]/versions/[vid]/page.tsx` | `GET /module-versions/{id}` | portée | e2e ; axe | leçons, versions FR/EN, état, juridiction, empreinte ; version d'un autre module → introuvable | e2e G-01/G-05 ; G-12 (autre module → 404) | Livré et testé |
| B1-03 | b1 | Créer un brouillon (vide ou par recopie) | Formulaire de création | page du module ; `createModuleVersionAction` | `POST /modules/{id}/versions` | `content:create` + réauthentification | API `test_editorial_266b` ; e2e | brouillon vide ou recopié ; original inchangé ; aucun quiz recopié | pytest test_b1_empty…, test_b1_copy… ; e2e G-01, G-03 | Livré et testé |
| B1-04 | b1 | Modifier un brouillon | Éditeur de composition | `ModuleVersionEditor` ; `saveModuleVersionAction` | `PATCH /module-versions/{id}` | `content:create` | e2e ; adversarial API | enregistrement en brouillon ; refus `not_draft` hors brouillon | e2e G-02 ; pytest not_draft | Livré et testé |
| B1-05 | b1, ADR-0010 | Choisir les versions exactes par langue | Sélecteurs FR (obligatoire) et EN (facultatif) | `ModuleVersionEditor` | `GET /lessons/{id}` ; `PATCH` | `content:create` | Vitest ; e2e ; adversarial API | version de la bonne leçon et de la bonne langue ; FR obligatoire | pytest test_b1_versions_must_match… ; Vitest ; e2e G-02 | Livré et testé |
| B1-06 | b1 | Ordonner les leçons | Champ de position | `ModuleVersionEditor` | `PATCH` | `content:create` | Vitest ; e2e | positions uniques ; ordre conservé à la relecture | e2e G-02 (ordre relu par l'API) | Livré et testé |
| B1-07 | b1 | Compatibilité linguistique | Message `missing_base_locale` traduit | `i18n-edition` ; `editorial-actions` | base (0006) | — | API ; Vitest | refus traduit FR/EN | pytest (FR obligatoire 422) ; Vitest missing_base_locale | Livré et testé |
| B1-08 | b1, D-B4 | Compatibilité juridictionnelle | Juridiction affichée ; avertissement si mélange | `ModuleVersionEditor` ; page de version | `GET /lessons/{id}` ; `GET /jurisdictions` | — | Vitest ; e2e ; API (soumission, approbation, publication refusées) | « sans juridiction » distinguée ; avertissement non bloquant ; refus à l'édition | pytest test_s06 ; Vitest ; e2e G-02 (avertissement) | Livré et testé |
| B1-09 | b1 | Isolation entre établissements | Aucune donnée hors portée | toutes les pages | toutes | portée | adversarial API ; e2e | hors portée = 404 sans fuite | pytest test_s09 ; e2e G-12 | Livré et testé |
| B1-10 | b1 | Protection des versions figées | Lecture seule hors brouillon | page de version | base ; API | — | adversarial API ; e2e | aucun formulaire hors brouillon ; PATCH refusé | e2e G-05 ; pytest not_draft | Livré et testé |
| B1-11 | b1 | ETag et If-Match | ETag relu et renvoyé | `saveModuleVersionAction` | `GET` / `PATCH` | — | e2e (deux sessions) ; API | 412 → message, aucune écriture | e2e G-04 ; pytest test_b1_if_match… | Livré et testé |
| B1-12 | b1 | Modifications concurrentes | Un seul gagnant | — | verrous existants | — | API (concurrence, versions de module) | un seul PATCH réussit ; l'autre reçoit 412 | pytest test_s13_two_edits_one_wins (200/412) | Livré et testé |
| B1-13 | b1 | Messages FR/EN | Liste fermée des codes | `i18n-edition` ; `editorial-actions` | — | — | Vitest (dictionnaires complets) | chaque code a sa traduction FR et EN | Vitest (codes FR/EN) | Livré et testé |
| B1-14 | b1 | Traçabilité éditoriale | Historique et comparaison | page de version ; relecture | `GET decisions` ; `GET diff` | portée | API ; e2e | création, modification et transitions tracées ; acteur affiché | e2e G-06 (acteur) ; pytest test_s10 | Livré et testé |
| B2-01 | b2, D-B3 | Archiver une version autorisée (trois types) | Bouton et confirmation | `LifecycleActions` ; `lifecycleAction` | `POST /{kind}/{id}/archive` | `content:review` ou `content:publish` + réauthentification | API (versions de leçon et de module) ; e2e | approuvé ou publié → archivé | pytest test_b2_* ; e2e G-09, G-11 | Livré et testé |
| B2-02 | b2, D-B2 | Abandonner un brouillon (trois types) | Bouton et confirmation | `LifecycleActions` ; `lifecycleAction` | `POST /{kind}/{id}/abandon` | `content:create` + réauthentification | API (versions de module, éditions) ; e2e | brouillon → archivé, décision `abandoned`, historique conservé | pytest test_s10, test_b2_release_abandon… ; e2e G-06 | Livré et testé |
| B2-03 | b2 | Confirmation explicite | Panneau accessible, motif, case, annulation | `ConfirmAction` | `ReasonIn` | — | e2e ; axe | motif 5 à 1 000 caractères ; annulation possible | e2e G-06 (annulation, confirmation) ; axe | Livré et testé |
| B2-04 | b2, D-B5 | Réauthentification | `ReauthCard` réutilisé | `components/media/ReauthCard.tsx` | `SensitiveAuth` | — | e2e | réauthentification → retour → nouvelle confirmation | e2e G-08 | Livré et testé |
| B2-05 | b2 | Protection des versions référencées | Message `in_use` | `i18n-edition` | base | — | API ; adversarial | archivage refusé si une édition publiée cite la version | pytest in_use ; e2e G-09 | Livré et testé |
| B2-06 | b2 | Protection des éditions publiées | — | — | base | — | API existante | aucune modification ; archivage seulement si autorisé | pytest existant + test_s05 | Livré et testé |
| B2-07 | b2 | Journalisation | — | — | déclencheurs ; `audit_logs` | — | API | décision et audit avec l'acteur réel | pytest test_s10, test_b2_module_version_archive… (audit_logs, décisions) | Livré et testé |
| B2-08 | b2, D-B2 | Aucune suppression destructive dans l'interface | Aucun bouton de suppression | toutes les pages d'édition | — | — | e2e ; Vitest (aucune action DELETE de version) | aucun bouton « Supprimer » ; aucune action serveur DELETE de version | Vitest (aucun DELETE) ; e2e G-06 | Livré et testé |
| B2-09 | b2 | Conflits de version | Transition concurrente | — | verrou de ligne ; état | — | API (concurrence) | une transition réussit, l'autre 409 | pytest test_s11, test_s13_edit_vs_abandon_and_archive | Livré et testé |
| B2-10 | b2 | Contrôle des permissions | Affichage conditionnel | `LifecycleActions` | API | rôles | adversarial API ; e2e | bouton masqué ET refus 403 de l'API | pytest test_s09 ; e2e G-05, G-12 | Livré et testé |
| B3-01 | b3 | FR/EN complets | FR/EN complets | pages 2.2.6-b ; tests | — | — | PLAN § 5 et § 7 | chaque chaîne existe en FR et EN (test de forme) | Vitest + e2e G-13 (FR/EN) | Livré et testé |
| B3-02 | b3 | Responsive bureau et mobile | Responsive bureau et mobile | pages 2.2.6-b ; tests | — | — | PLAN § 5 et § 7 | captures 1280 px et 390 px sans débordement | e2e G-13 (390 px, aucun défilement horizontal) ; captures | Livré et testé |
| B3-03 | b3 | WCAG 2.2 AA (objectif) | WCAG 2.2 AA (objectif) | pages 2.2.6-b ; tests | — | — | PLAN § 5 et § 7 | axe sans violation sur les pages 2.2.6-b (pas une certification) | axe sur chaque écran 2.2.6-b (0 violation) | Livré et testé |
| B3-04 | b3 | Navigation clavier et focus visible | Navigation clavier et focus visible | pages 2.2.6-b ; tests | — | — | PLAN § 5 et § 7 | tout l'écran utilisable au clavier ; focus visible | e2e G-13 (clavier, focus visible) | Livré et testé |
| B3-05 | b3 | États de chargement | États de chargement | pages 2.2.6-b ; tests | — | — | PLAN § 5 et § 7 | libellé d'attente pendant l'envoi | PendingSubmit (libellé d'attente) | Livré et testé |
| B3-06 | b3 | États vides | États vides | pages 2.2.6-b ; tests | — | — | PLAN § 5 et § 7 | messages vides explicites | Vitest/e2e (états vides) | Livré et testé |
| B3-07 | b3 | Erreurs, conflits, lecture seule et succès | Erreurs, conflits, lecture seule et succès | pages 2.2.6-b ; tests | — | — | PLAN § 5 et § 7 | codes traduits ; jamais de texte d'API réfléchi | e2e G-04, G-05, G-07, G-09 | Livré et testé |
| B3-08 | b3 | Tests unitaires (Vitest) | Tests unitaires (Vitest) | pages 2.2.6-b ; tests | — | — | PLAN § 5 et § 7 | 0 échec, 0 saut | Vitest 114/114 (18 pour 2.2.6-b) | Livré et testé |
| B3-09 | b3 | Tests API | Tests API | pages 2.2.6-b ; tests | — | — | PLAN § 5 et § 7 | 0 échec, 0 saut | pytest 19/19 ; non-régression 181 réussis | Livré et testé |
| B3-10 | b3 | Tests Playwright | Tests Playwright | pages 2.2.6-b ; tests | — | — | PLAN § 5 et § 7 | 0 échec, 0 saut | Playwright 13/13 | Livré et testé |
| B3-11 | b3 | Tests axe | Tests axe | pages 2.2.6-b ; tests | — | — | PLAN § 5 et § 7 | 0 violation | axe 0 violation | Livré et testé |
| B3-12 | b3 | Tests adversariaux | Tests adversariaux | pages 2.2.6-b ; tests | — | — | PLAN § 5 et § 7 | 0 contournement | pytest test_s09, test_s06, test_b1_* ; e2e G-12 | Livré et testé |
| B3-13 | b3 | Non-régression 2.2.6-a | Non-régression 2.2.6-a | pages 2.2.6-b ; tests | — | — | PLAN § 5 et § 7 | parcours éditoriaux et contrôles 2.2.6-a sans échec | Playwright 2.2.6-a 29/29 (local) | Livré mais non testé |
| B3-14 | b3 | Non-régression 2.2.4 | Non-régression 2.2.4 | pages 2.2.6-b ; tests | — | — | PLAN § 5 et § 7 | chaîne 2.2.4 sans échec | pytest test_learning (local) | Livré mais non testé |
| B3-15 | b3 | Non-régression 2.3.1 | Non-régression 2.3.1 | pages 2.2.6-b ; tests | — | — | PLAN § 5 et § 7 | chaîne 2.3.1 sans échec | — | Livré mais non testé |
| B3-16 | b3 | Validation Windows complète | Validation Windows complète | pages 2.2.6-b ; tests | — | — | PLAN § 5 et § 7 | script 2.2.6-b et chaîne complète : 0 échec | — | Livré mais non testé |
| B3-17 | b3 | CI 8/8 | CI 8/8 | pages 2.2.6-b ; tests | — | — | PLAN § 5 et § 7 | 8 contrôles requis réussis | — | Livré mais non testé |

## Exigences complémentaires de sécurité (S-01 à S-16)

| ID | Source | Description | Fichier / composant | Test prévu | Critère d'acceptation | Résultat réel | Statut |
|---|---|---|---|---|---|---|---|
| S-01 | D-B2 | Aucune action serveur n'appelle `DELETE` sur une version pédagogique | `editorial-actions.ts` | Vitest (analyse du module) | aucun appel `DELETE` vers `lesson-versions` ni `module-versions` | Vitest ; pytest test_s01 | Livré et testé |
| S-02 | D-B5 | Revérification de l'état avant mutation ; nouvelle confirmation si l'état a changé | `lifecycleAction` | Vitest ; e2e | état différent → `state_changed`, aucune mutation | e2e G-07 ; Vitest | Livré et testé |
| S-03 | D-B5 | Motif conservé après réauthentification, sans répétition automatique | cookie `HttpOnly` 10 min ; `ConfirmAction` | e2e | motif prérempli ; nouvelle confirmation exigée | e2e G-08 ; Vitest | Livré et testé |
| S-04 | D-B5 | Session, permissions et concurrence revérifiées après réauthentification | API (`SensitiveAuth`, verrous) | API | ETag périmé après réauthentification → 412 | pytest test_s04 | Livré et testé |
| S-05 | D-B3 | Conséquences de l'archivage d'une édition publiée établies et affichées ; distinction avec le retrait | PLAN § 4 ; `ConfirmAction` | API (inscriptions, progression, nouvelles inscriptions) ; e2e | inscrits conservent l'accès ; nouvelles inscriptions refusées sans édition publiée | pytest test_s05 ; e2e G-11 | Livré et testé |
| S-06 | D-B4 | Soumission, approbation et publication ne contournent pas le contrôle de juridiction | base (0006) | API (données fictives) | refus à chaque étape | pytest test_s06 | Livré et testé |
| S-07 | autorisation § 6 | Recopie : original préservé, version figée jamais modifiée, aucun quiz recopié | `POST /modules/{id}/versions` | API | original identique ; aucun rattachement de quiz pour la copie | pytest test_b1_copy… ; e2e G-03 | Livré et testé |
| S-08 | autorisation § 6 | Conflit 412 : pas d'écrasement, information, rechargement explicite, proposition conservée, pas de fusion | `saveModuleVersionAction` ; page de version | e2e | serveur inchangé ; proposition affichée en lecture seule | e2e G-04 ; Vitest | Livré et testé |
| S-09 | autorisation § 6 | Codes de refus : 404 hors portée, 403 permission, 401 session | API | API | codes exacts par cas | pytest test_s09 | Livré et testé |
| S-10 | autorisation § 7 | Modèle collaboratif : autre auteur autorisé ; auteur et acteur identifiés | historique | API ; e2e | autre auteur peut modifier et abandonner ; acteur journalisé et affiché | pytest test_s10 ; e2e G-06 | Livré et testé |
| S-11 | autorisation § 7 | Protection contre les doubles soumissions | `SubmitButton` ; API (409) | API ; e2e | second abandon → 409 ; bouton désactivé pendant l'envoi | pytest test_s11 ; PendingSubmit | Livré et testé |
| S-12 | autorisation § 7 | Édition non publiée citant une version de module archivée : avertissement, aucun remplacement | page d'édition | e2e ; API | avertissement ; soumission refusée | pytest test_s12 ; e2e G-10 | Livré et testé |
| S-13 | autorisation § 6 | Concurrence : modification contre soumission, abandon et archivage | API | API (concurrence) | états cohérents ; perdant 409 ou 412 | pytest test_s13_* | Livré et testé |
| S-14 | restrictions | Périmètre : aucune modification de `database/`, de la logique API, des dépendances ni des workflows | Git | contrôle du script Windows | diff limité à `apps/web`, `services/api/tests`, `scripts`, `docs` | diff vérifié (apps/web, services/api/tests, scripts, docs) | Livré et testé |
| S-15 | autorisation § 10 | Isolation EV-3 dans la validation Windows | `validate-phase2.2.6b.ps1` | Windows | garde, preuve négative, comptes identiques | — | Livré mais non testé |
| S-16 | autorisation § 10 | Signatures ClamAV fraîches et cohérentes | `validate-phase2.2.6b.ps1` | Windows | âge < 42 h ; disque = moteur | — | Livré mais non testé |
