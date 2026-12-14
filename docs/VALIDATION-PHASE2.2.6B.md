# Validation — Phase 2.2.6-b (composition des versions de module, archivage et abandon)

> **État au 2026-12-14 : développée localement, validation Windows NON exécutée, branche non poussée.**
> Les résultats ci-dessous sont ceux de l'environnement de développement (conteneur Linux, PostgreSQL 16 de test
> jetable, Redis local, API et Web réels, Google Chrome). Ils ne remplacent pas la validation Windows
> (`scripts/validate-phase2.2.6b.ps1`), dont le résultat sera ajouté au § 6 sans être anticipé.

Branche : `phase-2.2.6b-module-composition`, issue de `main` `83feecb` (après la PR documentaire #30, D-B6).
Plan : [PHASE2.2.6B-PLAN](PHASE2.2.6B-PLAN.md) · Matrice : [PHASE2.2.6B-TRACEABILITY](PHASE2.2.6B-TRACEABILITY.md).

## 1. Périmètre réellement modifié

| Domaine | Fichiers |
|---|---|
| Interface Web | `edition/modules/[id]/page.tsx` (versions, création), `edition/modules/[id]/versions/[vid]/page.tsx` (nouvelle page), `relecture/[kind]/[id]/page.tsx` et `editions/[id]/page.tsx` (cycle de vie, avertissement), `components/edition/{ModuleVersionEditor,LifecycleActions,PendingSubmit}.tsx`, `EditorialUi.tsx` (colonne Acteur), `lib/{editorial,editorial-actions,editorial-pending,i18n-edition}.ts` |
| Tests | `services/api/tests/api/test_editorial_266b.py`, `apps/web/tests/module-versions.test.tsx`, `apps/web/e2e/edition-266b.spec.ts`, `apps/web/playwright.config.ts` (projet `chrome-266b`), `scripts/e2e_266b_setup.py` |
| Validation Windows | `scripts/validate-phase2.2.6b.ps1` (nouveau) ; `validate-phase2.3.1.ps1`, `validate-phase2.2.6a.ps1`, `validate-phase2.2.4.ps1` : acceptation de la branche 2.2.6-b dans la chaîne (aucun contrôle retiré, aucun seuil changé) |
| **Non modifiés** | `database/` (aucune migration, 0013 intacte, aucune 0014), `services/api/app/` (aucun endpoint, aucune permission, aucun statut, aucune logique), Alembic, dépendances (`package*.json`, `pyproject.toml`), workflows CI, `components/media/ReauthCard.tsx` (réutilisé tel quel) |

## 2. Résultats locaux (conteneur)

| Contrôle | Résultat | Détail |
|---|---|---|
| TypeScript (`tsc --noEmit`) | **0 erreur** | |
| ESLint (`eslint .`) | **0 erreur** | aucune maintenance d'ESLint (hors périmètre) |
| Prettier (`--check .`) | **conforme** | |
| Vitest (tout le Web) | **114/114** (10 fichiers) | dont `module-versions.test.tsx` : 18 |
| Build Next.js (production) | **réussi** | |
| Ruff + format + mypy (test 2.2.6-b) | **conformes** | |
| pytest `test_editorial_266b.py` | **19/19**, 0 saut | cluster PostgreSQL de test jetable (garde EV-3 satisfaite) |
| pytest `tests/api` + `tests/unit` (non-régression) | **181 réussis, 0 échec, 113 sautés** | sautés = suites exigeant RustFS, ClamAV ou Mailpit réels (absents du conteneur) ; **non comptés comme réussis** ; exécutés sous Windows |
| Playwright + axe 2.2.6-b (`chrome-266b`) | **13/13**, 0 saut, 0 instable | Google Chrome, pile réelle locale, données fictives ; 15 captures |
| Playwright + axe 2.2.6-a (`chrome-editorial`) | **29/29** | non-régression locale de l'interface éditoriale |

Écarts corrigés pendant les parcours (commit B3) : liens non soulignés dans un bloc de texte (axe
`link-in-text-block`, page de version) ; panneau de confirmation resté ouvert après « Annuler » (retour
`etat=cancelled`) ; session expirée pendant une action présentée comme « introuvable » (désormais : connexion puis
retour).

## 3. Preuves par exigence approuvée

| Exigence | Preuve |
|---|---|
| D-B1 aucune migration | diff limité à `apps/web`, `services/api/tests`, `scripts`, `docs` ; contrôle `perimetre_sans_schema_api_dependances_ni_workflows` du script Windows |
| D-B2 aucune suppression dans l'interface | Vitest « aucune action serveur n'appelle DELETE », aucun libellé « Supprimer » ; e2e G-06 ; endpoints `DELETE` inchangés et limités (pytest `test_s01`) |
| D-B3 conséquences de l'archivage d'une édition publiée | pytest `test_s05` : inscrit conservant accès et progression, nouvelle inscription refusée (404 `not_available`), programme archivé, **aucun retrait** ; texte affiché (e2e G-11) |
| D-B4 juridiction | affichage « sans juridiction » / « juridiction spécifique » (Vitest, e2e G-02/G-05) ; avertissement non bloquant (e2e G-02) ; soumission refusée `incoherent_reference` et règle appliquée aux étapes `submit`, `approve`, `publish` (pytest `test_s06`) |
| D-B5 réauthentification | `ReauthCard` réutilisé, une seule carte ; motif conservé et prérempli, action **non rejouée**, nouvelle confirmation (e2e G-08, Vitest) ; ETag périmé après réauthentification → 412 (pytest `test_s04`) |
| 412 | aucune écriture, proposition conservée et affichée, rechargement explicite (e2e G-04, Vitest, pytest `test_b1_if_match…`, `test_s13_two_edits_one_wins`) |
| Concurrence | deux modifications, modification/soumission, modification/abandon, modification/archivage, deux archivages, deux abandons (pytest `test_s11`, `test_s13_*`) |
| 401 / 403 / 404 | pytest `test_s09` ; e2e G-12 (établissement A → brouillon de B : 404 ; adresse de module incohérente : 404) |
| Modèle collaboratif | co-auteur modifie et abandonne ; auteur inchangé ; acteur réel journalisé et affiché (pytest `test_s10`, e2e G-06) |
| État revérifié avant mutation | `state_changed`, aucune mutation (e2e G-07, Vitest) |
| Version citée protégée | `in_use` (pytest `test_b2_lesson_version…`, e2e G-09) |
| Édition non publiée citant une version archivée | avertissement, aucun remplacement, soumission refusée (pytest `test_s12`, e2e G-10) |
| Recopie | original identique (empreinte), aucun rattachement de quiz (pytest `test_b1_copy…`, e2e G-03) |
| FR/EN, mobile, clavier, axe | e2e G-13 (390 px sans défilement horizontal, panneau ouvert au clavier, focus visible) et axe sur chaque écran (objectif WCAG 2.2 AA ; axe n'est pas une certification) |

## 4. Limites et risques résiduels (aucun clôturé sans preuve)

- **Suppression directe par l'API** : `DELETE /module-versions/{id}` et `/lesson-versions/{id}` restent possibles pour
  un brouillon **jamais soumis**, par appel direct ; l'interface ne les expose pas et aucune action serveur ne les
  appelle. La capacité n'est **pas** supprimée globalement (D-B2).
- **Modèle collaboratif** : tout détenteur de `content:create` dans la portée peut modifier ou abandonner le
  brouillon d'autrui ; l'acteur est journalisé et affiché. Un compte de **portée globale** (sans établissement)
  voit et peut abandonner les brouillons de tous les établissements (constaté pendant les parcours ; règle existante,
  non modifiée).
- **Juridiction** : l'API ne fournit pas le code d'une juridiction à partir de son identifiant ; l'écran affiche
  « juridiction spécifique (réf. xxxxxxxx) ». Le contrôle bloquant reste celui de l'édition.
- **Limite de débit** : la pile de validation partage une adresse ; les parcours attendent entre les cas et après la
  préparation (aucune limite relevée). Une session ralentie par un 429 peut être renvoyée à la connexion
  (comportement existant de `currentUser`, non modifié).
- Risques reportés inchangés : EV-1, EV-2 (2.3.2) ; EV-3 limité au périmètre testé (test-db.ps1 non exécuté sous
  Windows) ; R1, R2, R3-1 à R3-4 ; D3-2, D3-4, D3-5, D3-7 ; E2-1, E3-1 à E3-4 ; L6, L7, L8, L10, L11 ; A1 à A18 ;
  Q-S5 ; W1 à W8 ; ENC-01 ; D9, D10 ; audit externe.

## 5. Données de test

Fictives et non médicales (`@example.test`, programmes `e2e-<tag>-`). Après les parcours, `e2e_266b_setup.py
--archive` clôt par le workflow (abandon motivé, archivage) les éléments créés ; **aucune suppression**.

## 6. Validation Windows

**Non exécutée à la date de ce document.** Commande (après avance rapide de la branche sous Windows) :

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\validate-phase2.2.6b.ps1
```

Le résultat (nombre de contrôles, échecs, journaux, captures) sera reporté ici, tel quel.
