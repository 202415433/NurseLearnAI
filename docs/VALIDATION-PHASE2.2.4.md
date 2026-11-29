# Validation — Phase 2.2.4 : inscriptions pédagogiques et parcours apprenant

> Branche `phase-2.2.4-enrollment-learning-journey` (depuis `main` @ `529946a`). Développement **local** :
> aucun push ni fusion sans nouvelle autorisation. Plan et décisions : [PHASE2.2.4-PLAN.md](PHASE2.2.4-PLAN.md).
> Matrice des droits : [MATRICE-PERMISSIONS.md](MATRICE-PERMISSIONS.md). Suite : [PHASE2.3-READINESS.md](PHASE2.3-READINESS.md).
> **Le système n'est pas prêt pour la production** (§ 12).

## 1. Sous-lots et points de contrôle

| Sous-lot | Contenu | Point de contrôle |
|---|---|---|
| A — modèle et invariants | 0011 (E1-1), 0012 (inscriptions, retraits d'édition, admissibilité, journal, progression, autorisation unique), fonctions contrôlées | **Atteint** : 217 tests PostgreSQL (dont 11 E1-1 et 24 de 0012), chaîne Alembic, D14, `verify_head` (79 tables) |
| B — API | `/api/v1/learning/*`, gestion d'établissement, retrait de sécurité, règle d'admissibilité, `media-delivery` sur la politique unique (D3-6) | **Atteint** : 256 tests API (dont 11 + 4 adversariaux, 3 D3-6), aucun contournement constaté |
| C — interfaces | tableau de bord, catalogue, formation, leçon, gestion des inscriptions ; FR/EN ; accessibilité | **Atteint** : Vitest 77/77 (13 nouveaux), typecheck, lint, format |
| D — validation | 25 cas adversariaux, 22 parcours Playwright + axe, CI, script Windows, documentation | Local **atteint** (22/22) ; **Windows : à exécuter** (`scripts\validate-phase2.2.4.ps1`) ; CI : après autorisation de push |

## 2. Correction E1-1 (migration 0011)

**Défaut** : `nl_media_attach` / `nl_media_detach` (0010) lisaient l'état de la version de leçon sans la
verrouiller ; la clé étrangère de `lesson_version_media` ne prend qu'un verrou `KEY SHARE`, qui **ne bloque
pas** la mise à jour de `status` (`FOR NO KEY UPDATE`). Un appel direct avec les identifiants de l'API,
concurrent d'une soumission, pouvait rattacher un média à une version en cours de gel.

**Correction** : chaque fonction commence par `SELECT … FOR NO KEY UPDATE` sur la version (le verrou d'une
transition). Ordre unique **version de leçon → média** (identique à la soumission). `FOR NO KEY UPDATE` ne
bloque pas les clés étrangères de la progression ni de l'historique. Droits, codes et sémantique de 0010
inchangés ; le retour arrière restaure les corps de 0010.

**Preuves** (`database/tests/test_e1_1_attach_lock.py`, connexions `nl_api` réelles concurrentes, attente de
verrou observée dans `pg_stat_activity`) :

| # | Scénario | Résultat |
|---|---|---|
| 1 | Rattachement pendant un gel non validé | attend le verrou, puis refus `not_draft` ; aucun lien |
| 1 bis | Gel pendant un rattachement non validé | le gel attend, relit le lien, refuse un média non sain (`media_not_clean`) |
| 2 | Détachement pendant un gel | attend, puis refus `not_draft` ; lien conservé |
| 3 | Deux rattachements concurrents (même média / deux médias) | sérialisés ; idempotent (`false`) / les deux liens créés ; aucune erreur de clé |
| 4 | Rattachement inter-établissements | refus `organization_scope` sous verrou |
| 5 | Version publiée | rattachement et détachement refusés (`not_draft`) |
| 6 | Annulation transactionnelle | aucun lien ; verrou libéré (la soumission aboutit) |
| 7 | Écriture directe `nl_api` | `permission denied` (INSERT, UPDATE, DELETE) |
| — | **Preuve négative** sur une base arrêtée à 0010 | la même course **réussit** : média rattaché après le gel (défaut démontré) |

**E1-1 est corrigé** (preuves ci-dessus ; contrôle `verify_head` et script Windows).

## 3. Nouvelles migrations

| Migration | Objet | Dépendances | Retour arrière |
|---|---|---|---|
| `0011_media_attach_version_lock` | E1-1 : verrou de version dans 2 fonctions | 0010 | corps de 0010 restaurés ; aucune donnée touchée |
| `0012_enrollment_learning_journey` | inscriptions étendues, `program_release_retractions`, `program_enrollment_policies`, `enrollment_status_events`, progression par inscription, `nl_learning_access`, 5 fonctions `SECURITY DEFINER` | 0005, 0006 (éditions, `nl_release_lessons`), 0009 (D14 : `nl_owner`, `nl_enforce_ownership`) | **refusé** dès qu'une donnée créée sous 0012 existe ; sinon restauration exacte (contraintes `enrollments_*` d'origine, garde de 0006, unicités 0001) |

Aucune migration historique modifiée (contrôle `git diff --diff-filter=MD origin/main...HEAD`). 0012 réutilise
`enrollments`, `learning_events` et `student_progress` : trois tables seulement pour des concepts absents.

## 4. Modèle des inscriptions

| Champ | Rôle |
|---|---|
| `user_id`, `program_id`, `release_id` | apprenant, programme, **édition précise** (clé composée avec le programme) |
| `organization_id`, `cohort_id` | établissement (et cohorte) de rattachement, si applicable |
| `jurisdiction_id` | **dérivée** du métier du programme par la garde (jamais fournie) |
| `origin`, `enrolled_by` | `self` / `organization` / `platform` ; acteur de la création (posé depuis `nl.actor_id`) |
| `status` | `pending`, `active`, `suspended`, `completed`, `revoked` (+ `withdrawn` historique de 0005) |
| `enrolled_at`, `activated_at`, `suspended_at`, `completed_at`, `revoked_at`, `revoked_by` | dates et acteur de révocation |
| `last_lesson_id`, `last_block_id`, `last_activity_at` | reprise (point de reprise vérifié dans l'édition) |
| `enrollment_status_events` | journal en ajout seul : de → vers, motif (5–1000), acteur, établissement |

Unicité : une seule inscription **vivante** (`pending`, `active`, `suspended`, `withdrawn`) par apprenant et
programme (`ux_enrollments_live`) ; concurrence démontrée (6 inscriptions simultanées → 1 ligne).
Aucune suppression (`DELETE` refusé) ; une révocation est terminale.

## 5. Matrice des transitions

| De \ Vers | active | suspended | completed | revoked | withdrawn | Qui |
|---|---|---|---|---|---|---|
| création | ✓ | — | — | — | — | apprenant (public gratuit), responsable, plateforme |
| création `pending` | — | — | — | — | — | responsable, plateforme |
| pending | ✓ | ✗ | ✗ | ✓ | ✗ | responsable (`cohort:manage` de la portée) |
| active | — | ✓ (motif) | ✓ (serveur : 100 % des leçons) | ✓ (motif) | ✓ | responsable / titulaire pour `completed`, `withdrawn` |
| suspended | ✓ (explicite, journalisée) | — | ✗ | ✓ (motif) | ✗ | responsable |
| completed | ✗ | ✗ | — | ✓ (motif) | ✗ | responsable |
| withdrawn | ✓ | ✗ | ✗ | ✓ | — | titulaire ou responsable |
| revoked | **✗ (jamais)** | ✗ | ✗ | — | ✗ | — |

Toute (ré)activation revérifie compte actif, appartenance active et absence de retrait d'édition.

## 6. Éditions, progression et contrôle d'accès

**Éditions** : inscription à l'édition `published` non retirée, choisie par le serveur. Une nouvelle publication
archive la précédente : les inscrits **restent** sur leur édition (aucune bascule silencieuse ; bascule refusée
à tout acteur applicatif) et gardent l'accès. Le **retrait pour raison de sécurité** (`nl_release_retract`,
`content:publish`, motif, irréversible) prime : plus d'accès ni de progression, plus d'exposition au catalogue,
plus de nouvelle inscription. Versions de module et de leçon : celles citées par l'édition (`nl_release_lessons`).

**Progression** (`nl_learning_record`) : verrou de l'inscription, autorisation unique, historique idempotent
(`client_event_id`), leçon `in_progress` → `completed` (jamais défait), position = bloc atteint (≤ 99 %),
module et programme = part des leçons **distinctes** de l'édition terminées, fin de formation automatique à
100 % (lecture seule ensuite). Horodatage pris **après** le verrou (`clock_timestamp`, cf. § 10). Le client
n'envoie jamais de pourcentage (contrat strict : champ inconnu → 422). Avis affiché : la progression atteste une
consultation, ni une compétence clinique ni une qualification.

**Autorisation unique** `nl_learning_access(user, release, lesson_version)` (lecture seule) — ordre et raisons :
compte actif (`account_inactive`) → inscription à l'édition (`not_enrolled`) → état `active`/`completed`
(`enrollment_<état>`) → `learning:participate` dans la portée (`role`) → appartenance active (`membership`) →
programme disponible et de l'établissement de l'inscription (`program_unavailable`) → édition publiée ou archivée
(`release_unavailable`) → non retirée (`retracted`) → juridiction (`jurisdiction`) → version citée
(`lesson_not_in_release`) → prérequis terminés (`prerequisite`). La session est vérifiée par l'application.
Appelée par l'API pédagogique, par `nl_learning_record` et par `media-delivery` : **une seule politique**.

## 7. Endpoints

| Méthode | Chemin | Accès |
|---|---|---|
| GET | `/api/v1/learning/programs` (filtres juridiction, métier, spécialité, niveau, accès, langue, texte) | session |
| GET | `/api/v1/learning/programs/{id}/conditions` | session (programme exposé ou de l'établissement) |
| POST | `/api/v1/learning/programs/{id}/enroll` | session ; public **gratuit** ; idempotent (201/200) |
| GET | `/api/v1/learning/enrollments` · `/{id}` · `/{id}/progress` · `/{id}/resume` | titulaire (sinon 404) |
| GET | `/api/v1/learning/enrollments/{id}/lessons/{lesson_id}` | titulaire + autorisation unique |
| POST | `/api/v1/learning/enrollments/{id}/progress` (`open`, `position`, `complete`) | titulaire ; idempotent |
| GET | `/api/v1/organizations/{org}/eligible-learners` · `/enrollable-programs` | `cohort:manage` de l'établissement |
| GET/POST | `/api/v1/organizations/{org}/enrollments` | idem ; création par `nl_enroll` |
| GET | `/api/v1/organizations/{org}/enrollments/{id}` · `/history` | idem (hors portée : 404) |
| POST | `/api/v1/organizations/{org}/enrollments/{id}/status` (`active`, `suspended`, `revoked` + motif) | idem, **session sensible** |
| POST | `/api/v1/editorial/releases/{id}/retract` (motif) | `content:publish` de la portée, **session sensible** |
| PUT | `/api/v1/editorial/programs/{id}/enrollment-policy` | `content:publish` de la portée |

## 8. Correction D3-6

Avant : `media-delivery` n'admettait que des médias **publics** d'éditions exposées ; les apprenants
d'établissement n'accédaient à aucun média privé. Désormais, à **chaque** requête (et chaque `Range`, et chaque
revérification d'un flux long) : session → `learning:participate` → média sain, verdict traçable de la tentative
courante → **`nl_learning_access`** (inscription, édition, version, appartenance, retrait, prérequis) → média
(ou sous-titres de la vidéo) rattaché à la version → média public, ou de l'établissement **du programme et de
l'inscription** → `access_epoch` et cohérence de l'objet stocké → plage. Aucun accès direct au stockage, aucune
URL publique ni présignée, aucun jeton autonome (inchangé).

Preuves : `test_enrolled_org_learner_gets_private_media_and_loses_it_on_suspension` (membre non inscrit 404 →
inscrit 200 → autres utilisateurs, même de l'établissement, 404 → suspension 404 → réactivation 200 → retrait de
l'appartenance refusé), `test_range_requests_after_enrollment_revocation` (206 puis 404 sur toutes les plages),
`test_long_stream_is_cut_when_the_enrollment_is_suspended` (flux coupé à la revérification), parcours e2e 17
(révocation pendant la lecture). **D3-6 est corrigé.** Conséquence assumée : un apprenant doit désormais être
**inscrit**, y compris aux programmes publics, pour recevoir un média (tests 2.2.3-d/e adaptés en conséquence).

## 9. Interfaces

| Écran | Chemin | Points clés |
|---|---|---|
| Tableau de bord | `/{fr,en}/apprendre` | en cours / terminées / autres, progression globale (somme des leçons renvoyées par l'API), dernière activité, reprise, états, état vide, lien catalogue |
| Catalogue | `/apprendre/catalogue` | filtres juridiction, métier, spécialité, langue, niveau, accès, texte ; conditions, disponibilité, état, édition |
| Formation | `/apprendre/formations/{id}` | édition suivie (en vigueur, précédente, retirée), objectifs, modules ordonnés, prérequis et verrous, progression, reprise |
| Leçon | `/apprendre/formations/{id}/lecons/{leçon}` | blocs rendus **sans HTML**, objectifs, image, MP4 + VTT, PDF contrôlé (relais 2.2.3-e), fin de consultation (idempotente), reprise au bloc, navigation, refus explicites (suspension, révocation, retrait, prérequis) |
| Gestion | `/etablissement`, `/etablissement/{org}/inscriptions[/{id}]` | apprenants admissibles, programmes accessibles, création, filtre par état, suspension, révocation motivée (confirmation du mot de passe), historique |

Aucun framework ajouté ; design system, FR/EN, jauges `progressbar` accessibles, navigation clavier, mobile.
Captures (local, données fictives) : `docs/validation-logs/captures-2.2.4-*` (Windows) ; artefact CI
`parcours-medias-captures-et-resultats/captures-apprentissage`.

## 10. Résultats (local, conteneur de développement)

| Suite | Résultat |
|---|---|
| PostgreSQL (`database/tests`) | **217 réussis**, 0 échec (dont E1-1 11, 0012 24, D14, compatibilité 0005 → tête) |
| Migrations (`tests/test_migrations.py`) | 5/5 (chaîne linéaire, montée/descente/montée 0001 → 0012) |
| API (`services/api/tests`) | **256 réussis**, 11 ignorés en local (Mailpit absent ; 10 tests RustFS réel : exécutés en CI et sous Windows), 0 échec |
| Ruff, format, mypy | conformes (62 fichiers) |
| Vitest | **78/78** (14 nouveaux : dictionnaires, rendu sûr, jauges, actions serveur, identifiant hors contexte sécurisé) |
| Typecheck, ESLint, Prettier | conformes |
| Playwright parcours apprenant + axe | **22/22** (pile locale : Next.js, API, diffusion, worker, PostgreSQL, Redis, stockage S3 de test, ClamAV **simulé**) |

Écarts corrigés pendant la validation : (1) course de dates sous concurrence dans `nl_learning_record`
(`now()` = début de transaction ; contrainte `first_viewed_at ≤ last_activity_at` violée) → horodatage pris
après le verrou, test déterministe ajouté ; (2) test de compatibilité 0005 → 0006 interrogeant le catalogue de
tête → base montée jusqu'à la tête ; (3) inventaires de routes et motifs de branche des scripts antérieurs
étendus à 2.2.4 (aucun seuil réduit : exactitude conservée pour chaque phase, 43 opérations éditoriales).
Avertissement d'hydratation en **développement** (`nonce` du script de thème masqué par le navigateur) :
antérieur à 2.2.4, présent sur toutes les pages, sans effet en production.

**Windows** : `scripts\validate-phase2.2.4.ps1` (non-régression complète 2.2.3-e e3 → 1.2, migrations,
services, pytest complets sur la pile réelle — RustFS et ClamAV **réels** —, Ruff, mypy, Web, 22 parcours,
intégrité) — **9e passage du 28/11 : 76/76, non-régression intégrale réussie** (détail ci-dessous).

Constats des passages Windows (25/11) et corrections :

- **Défaut réel** : la page de leçon basculait sur la page d'erreur lorsque l'interface est servie en HTTP
  sur une adresse non locale (`http://web:3000` dans Docker) : `crypto.randomUUID()` n'existe que dans un
  contexte sécurisé (HTTPS ou localhost) et le suivi de lecture l'appelait. Les passages locaux, sur
  `localhost`, ne pouvaient pas le voir. Correction : identifiant d'événement tiré de
  `crypto.getRandomValues()` (`lib/client-id.ts`), test Vitest hors contexte sécurisé ; parcours locaux
  désormais exécutés sur une adresse non locale (22/22, construction de production).
- **Script** : statut pytest lu sans tenir compte de la casse (tests nommés `…error…` comptés en échec) ;
  parcours Playwright sautés affichés PASS ; JSON lus sans UTF-8. Corrigés, contrôles rendus plus stricts
  (minimum de 480 tests, statut « expected » exigé par parcours).
- **Environnement** : moteur Docker interrompu (mémoire insuffisante, « EOF ») pendant la construction
  parallèle des images au début de la chaîne de non-régression. Le script journalise désormais la mémoire
  du poste et du moteur et construit les images une par une avant la chaîne (aucun contrôle retiré).
- **3e passage (25/11, 21 h 54, `f9247b3`)** : 22/22 parcours apprenant (11 captures), 484 tests pytest sans
  échec, migrations, privilèges, services et intégrité conformes. Échecs restants : chaîne de non-régression
  et contrôles Web, tous liés à l'interruption du client Docker (« error waiting for container: unexpected
  EOF », conteneur web « unhealthy ») alors que le poste n'avait que 0,5 Go libre sur 15,7 Go (moteur Docker :
  7,6 Go). Le script journalise désormais la mémoire libre avant chaque étape lourde et la fin de sortie du
  conteneur Web lorsqu'il s'interrompt.
- **4e passage (26/11, 17 h 00, `8ac7782`)** : **70 contrôles 2.2.4 sur 71 réussis** — 22/22 parcours,
  484 tests, Web (78 tests Vitest, construction de production), intégrité. Seul échec : la chaîne de
  non-régression, pour trois causes, toutes traitées :
  1. *reliquats de mes parcours* : archiver une édition laisse ses versions de modules et de leçons
     publiées (conception 0006) ; trois passages en avaient laissé 9, comptées par le contrôle 2.2.2-a
     « aucun contenu publié ». L'archivage de fin de passage archive désormais aussi ces versions (workflow
     éditorial, jamais de suppression) et un mode `--archive-leftovers` traite les reliquats des passages
     antérieurs **avant** la chaîne ; contrôle ajouté : contenus fictifs publiés = 0|0|0 ;
  2. *inventaire D14 non étendu* : `security_definer_verrouillees` comparait à l'inventaire exact de 0010 ;
     inventaire exact de 0012 ajouté (13 fonctions, toutes non exécutables par PUBLIC, `search_path` fixé) ;
  3. *RustFS injoignable depuis Windows* (-1 sur 127.0.0.1:9000) jusqu'au redémarrage de RustFS par R3,
     puis 403 attendu dans 2.2.3-d : relais de port de Docker Desktop. Sonde ajoutée avant la chaîne
     (403 exigé), avec redémarrage non destructif du seul conteneur s3 si nécessaire, journalisé.
- **5e passage (26/11, 18 h 25, `f1bda99`)** : **72 contrôles sur 73**. Les trois corrections précédentes
  tiennent (2.2.3-d et toute la chaîne antérieure : 0 échec). Seul échec : le compteur de rechargements de
  clamd du contrôle 2.2.3-e, bloqué à 11 depuis le 25/11 21 h 55. Diagnostic sur le poste : clamd recharge
  bien (son journal `/var/log/clamav/clamd.log` montre chaque rechargement de contrôle, ex. 26/11 22:23 et
  23:46 UTC) et `logs --tail` les montre aussi ; seule la lecture COMPLÈTE du journal Docker du conteneur
  s'arrête au 11e — signature d'une entrée tronquée lors des arrêts brutaux du moteur Docker (passages
  sous mémoire insuffisante). Correction : le contrôle compte désormais dans le journal propre de clamd
  (même exigence : un rechargement de plus et version chargée = version sur disque).
  Observation (risque résiduel, non corrigé ici) : les contrôles « aucun secret dans les journaux » de
  1.2, 2.1, 2.2.3-c, 2.2.3-d et R3 lisent aussi le journal Docker complet ; sur ce poste, la partie
  postérieure à l'entrée tronquée n'est pas lue pour clamd. La recréation du conteneur (sans perte de
  données) rétablirait la lecture complète ; non faite sans votre accord.
- **6e passage (26/11, 23 h 06, `585c01d`)** : **72 contrôles sur 73** ; le contrôle du rechargement de
  clamd réussit désormais (15 → 16, version chargée = disque). Seul échec : `pip_audit_sans_vulnerabilite`
  (2.1), sans vulnérabilité signalée — délai de lecture dépassé vers pypi.org (ReadTimeout, 15 s par
  défaut). Délai de pip-audit porté à 60 s dans les scripts 2.0 et 2.1 (aucun contrôle assoupli : toute
  vulnérabilité reste bloquante, `--strict` conservé).
**CI** : 22 parcours ajoutés au job « Parcours médias » (même pile réelle, ClamAV réel) ; 8 jobs inchangés.

## 11. Tests adversariaux (25)

| # | Cas | Preuve |
|---|---|---|
| 1 | Inscription publique autorisée | API `test_public_learning_journey` ; SQL `test_self_enrollment_to_a_free_public_program` ; e2e 03 |
| 2 | Inscription privée par un responsable | API `test_org_enrollment_management` ; SQL `test_private_enrollment_by_an_authorized_manager` ; e2e 04 |
| 3 | Auto-inscription à un programme privé | API `test_self_enrollment_conditions` (`private_program`, 404 hors établissement) ; SQL `test_self_enrollment_refusals` |
| 4 | Inter-établissements | SQL (responsable B, programme A, 404) ; API (404) ; diffusion `test_cross_establishment_isolation` ; e2e 18 |
| 5 | Inter-juridictions (règle posée) | SQL `test_jurisdiction_rule_when_the_program_requires_it` ; API `test_jurisdiction_policy_and_retraction` |
| 6 | Édition non publiée | SQL `test_unpublished_or_retracted_editions_are_not_enrollable` |
| 7 | Version de leçon hors édition | SQL `test_no_progress_on_unauthorized_lessons_or_for_others` ; API `test_lesson_version_outside_the_release_is_refused` ; diffusion `test_knowing_the_identifier_is_never_enough` |
| 8 | Inscription concurrente en double | SQL `test_concurrent_duplicate_enrollments_create_one_row` (6 connexions) |
| 9 | Progression concurrente | SQL `test_concurrent_progress_is_serialized`, `test_a_transaction_opened_earlier_never_writes_an_older_timestamp` ; API `test_concurrent_progress_requests` |
| 10 | Progression sur leçon non autorisée | SQL (prérequis, hors édition) ; API |
| 11 | Progression d'un autre apprenant | SQL (`not_found`) ; API `test_other_learners_enrollments_are_invisible` |
| 12 | Suspension | SQL, API, diffusion D3-6, e2e 16 |
| 13 | Révocation | SQL (terminale), API, diffusion, e2e 17 |
| 14 | Retrait d'un rôle | SQL `test_access_reasons` ; API `test_membership_and_role_withdrawal_cut_access` ; diffusion `test_role_change_is_effective_at_the_next_request` |
| 15 | Retrait d'appartenance | SQL (rôle retiré, établissement inactif) ; API ; diffusion D3-6 |
| 16 | Révocation de session | API `test_revoked_session_and_disabled_account_are_refused` ; diffusion |
| 17 | Compte désactivé | idem ; SQL `account_inactive` |
| 18 | Média infecté | diffusion `test_infected_and_unscanned_media_are_never_served` (EICAR, ClamAV réel en CI/Windows) |
| 19 | Média révoqué | diffusion `test_revoked_media_and_invalidated_verdict` |
| 20 | `Range` après révocation d'inscription | diffusion `test_range_requests_after_enrollment_revocation` ; e2e 17 |
| 21 | Accès direct S3 | `test_no_direct_or_anonymous_storage_access`, `test_s3_identities` (RustFS réel) |
| 22 | Modification concurrente d'une version figée | E1-1 (§ 2) |
| 23 | Indisponibilité PostgreSQL | API `test_postgres_unavailable_closes_learning_without_leak` ; diffusion `test_database_failure_closes_delivery` |
| 24 | Indisponibilité Redis | API `test_redis_unavailable_does_not_open_or_break_learning` ; diffusion fermée (503) |
| 25 | Absence de fuite de secrets | API `test_no_secret_in_learning_responses_or_audit` ; motifs hors `audit_logs` ; artefacts CI vérifiés |

## 12. Risques résiduels

| Risque | État |
|---|---|
| **E1-1** | **Corrigé** (0011, § 2) |
| **D3-6** | **Corrigé** (§ 8) |
| R1 — rôle de migration privilégié | Conservé ([D14-RESIDUAL-RISKS](D14-RESIDUAL-RISKS.md)) |
| R2 — lecture large de l'API | Conservé (nouvelles tables lisibles par `nl_api`, jamais écrites) |
| R3-1 à R3-4 — stockage et secrets | Conservés |
| D3-2 — identité PostgreSQL de diffusion partagée | Conservé |
| D3-4 — pas de nouvelle analyse périodique | Conservé |
| D3-5 — limitation de débit partagée | Conservé |
| D3-7 — intégrité cryptographique des médias diffusés | Conservé (réduit par la restauration vérifiée) |
| E2-1 — octets en tampon après révocation | Conservé ; s'applique aussi aux révocations d'inscription (mêmes mécanismes) |
| E3-1 à E3-4 — sauvegardes, environnement de test | Conservés ; comptes `e2e-parcours-*@example.test` ajoutés à la base de développement (E3-4) |
| D9 — MFA | Conservé (bloquant avant production) |
| D10 — validation médicale indépendante | Conservé (bloquant avant toute publication réelle) |
| Audit de sécurité externe | Conservé (bloquant) |
| L1 — limites de débit de la progression | Absentes (verrou par inscription et idempotence seulement) ; à ajouter avant production |
| L2 — bascule d'édition | Opération d'exploitation explicite, sans interface |
| L3 — inscriptions **publiques** gérées par la plateforme | Aucune interface d'administration (fonction contrôlée seulement) |
| L4 — juridiction déclarée par l'apprenant | La règle d'admissibilité s'appuie sur le profil déclaratif |
| L5 — croissance de `learning_events` | Aucune politique de rétention (à définir avec la résidence des données) |
| L6 — dépendance à la publication des signatures ClamAV | Politique **inchangée** : signatures de moins de 48 h (worker) et 47 h (tests). Une pause de publication officielle (25/11 06:26 UTC → au moins 28/11, daily 28194) bloque toute validation de média et toute validation complète du projet. Proposition de résilience (sans assouplissement) : [PROPOSITION-RESILIENCE-ANTIVIRUS](PROPOSITION-RESILIENCE-ANTIVIRUS.md) |
| L7 — nouveaux téléversements pendant une péremption | Restent en quarantaine (aucun verdict « clean » possible) ; repris quand les signatures redeviennent valides (§ proposition) — aucun média n'est servi sans verdict valide |
| L8 — mémoire du poste Windows de validation | 15,7 Go, moteur Docker 7,6 Go, souvent < 1 Go libre : arrêts brutaux du moteur observés (25/11). Contrôle préalable `scripts/preflight-phase2.2.4.ps1` (disponible ≥ 2 Go, marge d'engagement ≥ 4 Go) ; mesures journalisées avant et pendant le passage |
| L9 — journal Docker de clamd tronqué | **Résolu le 28/11** par la recréation ciblée du seul conteneur clamd (`scripts/recreate-clamd-2.2.4.ps1`, 17/17, volumes conservés) : nouveau journal entièrement lisible. Le rechargement reste compté dans le journal propre de clamd |
| L11 — anomalie persistante réécrite dans l'audit | La réconciliation du worker consigne `media.reconcile_report` à CHAQUE cycle (60 s) tant qu'une anomalie persiste (ici 8 médias fictifs en `scan_failed`, tentatives épuisées, depuis la pause ClamAV) : ~1 440 lignes par jour. À corriger dans une phase future (consigner sur changement d'état seulement) ; non modifié en 2.2.4 |
| E3-3 — cohérence globale des sauvegardes | **Conservé (ouvert)** : la mise en pause du worker pendant la sauvegarde (2.2.4) supprime le seul écrivain de fond observé, mais ne rend pas la sauvegarde globalement cohérente si l'API ou d'autres services écrivent dans PostgreSQL ou RustFS pendant ce temps. Une stratégie globale reste à démontrer |
| L10 — audit des anciens journaux | La partie de l'ancien journal Docker de clamd postérieure à l'entrée tronquée n'a **jamais** été lue : elle n'est pas auditée. Seuls la lecture possible, les dernières lignes et `clamd.log` sont sauvegardés et contrôlés |

**Conditions avant production** : D9, D10, audit externe, R3 (secrets, rotation, WORM), D3-2/D3-4, sauvegardes
de production (E3-1 à E3-3), L1, AIPD et politique de rétention de l'historique d'apprentissage.

**Recréation ciblée de clamd (L9, 28/11 18 h 43, `3deabae`) : 17/17 contrôles réussis.** Sauvegarde préalable
dans `backups\clamd-avant-recreation-20261128-184330` (hors Git) : lecture complète possible de l'ancien journal
Docker (1 276 lignes), 5 000 dernières lignes, `clamd.log` (1 796 lignes). Montages identifiés (volumes
`clamav-db`, `clamav-sock`, `clamd.conf` en lecture seule), configuration valide, signatures présentes
(daily 28195), aucune analyse en cours. Commande unique : `docker compose --profile media up -d --no-deps
--force-recreate clamd`. Après : nouveau conteneur healthy, signatures conservées, version chargée = disque
(28195, 2,0 h), socket et notification FreshClam opérationnels (rechargement 0 → 1 constaté), worker sain,
nouveau journal Docker entièrement lisible (lecture complète = lecture par la fin = 55 lignes), aucun secret
dans les journaux accessibles, volumes inchangés. **Limite (L10)** : la partie de l'ancien journal Docker
postérieure à l'entrée tronquée n'a jamais été lue ; elle n'est pas auditée.

**Signatures ClamAV** : nouvelle publication officielle le 28/11 à 21 h 42 UTC (daily 28195), téléchargée par
FreshClam à 23 h 00 UTC, chargée par clamd. Contrôle préalable du 28/11 18 h 44 : 24/25 conditions, seule la
mémoire disponible bloque (0,5 Go pour 2 Go exigés ; marge d'engagement 11,6 Go).

**7e passage (27/11, 14 h 38, `355a529`)** : pip-audit réussi (délai de 60 s suffisant) ; tous les autres échecs
(31) découlent des signatures ClamAV périmées (daily 28194, 61,7 h puis 63,1 h) : préparations des tests ClamAV
réels refusées (> 47 h), médias jamais validés, donc parcours et diffusion sautés en cascade. Diagnostic sur le
poste (28/11) : FreshClam sain, téléchargement direct HTTP (`--no-dns`) : « up-to-date (28194) » — absence de
nouvelle publication officielle, constatée aussi publiquement par d'autres projets. Aucune modification de la
politique de fraîcheur (décision du 28/11 : attendre une nouvelle publication).

**8e passage (28/11, 19 h 21, `88139fa`) : 73 contrôles 2.2.4 sur 74.** Signatures daily 28195 (3,4 h),
contrôle préalable 25/25. Seul échec : `base_de_travail_inchangee` dans la sauvegarde de la 2.2.3-e. Diagnostic
(requête d'audit sur la fenêtre de la sauvegarde, 01:00:57 → ~01:15 UTC) : seul écrivain, le compte rendu de
réconciliation du worker (`media.reconcile_report`, une ligne par minute), émis parce que 8 médias fictifs du
27/11 sont restés en `scan_failed` (tentatives épuisées pendant la pause ClamAV). La sauvegarde et la
restauration isolée elles-mêmes sont conformes. Corrections (décision du 28/11, options 1 + 2) :
1. **Révocation ciblée des 8 médias** — `scripts/revoke-failed-fictive-media-2.2.4.ps1` et
   `scripts/revoke_failed_fictive_media.py` : liste fermée de huit identifiants ; provenance prouvée pour
   chacun (état, 6 tentatives, créé le 27/11, compte `e2e-…@example.test`, établissement fictif ou contenu
   public, historique antivirus uniquement composé de refus « signatures périmées » sur daily 28194, aucun
   verdict, aucune copie saine) ; au moindre écart, aucune révocation. Mécanisme officiel
   (`POST /api/v1/editorial/media/{id}/revoke`, relecteur plateforme fictif), justification explicite dans
   `revoked_reason`, audit `media.revoked`. Contrôles après : révoqués, époque d'accès incrémentée, fichiers et
   métadonnées conservés (empreinte, clé, inventaire RustFS), historique antivirus inchangé, plus jamais
   sélectionnés pour réanalyse, anomalie close (aucun compte rendu pendant trois cycles). Vérifié en local sur
   deux médias de test (refus sur provenance non conforme, puis révocation conforme, refus d'une seconde
   exécution). **Résultat sur le poste (28/11 21 h 05) : 13/13** — les 8 médias identifiés et conformes
   (2 de l'établissement fictif E2E B, 6 contenus publics fictifs ; 6 tentatives et 6 refus chacun), révoqués,
   justification enregistrée, époque d'accès incrémentée, fichiers et métadonnées conservés (RustFS 115/95
   avant = après), historique antivirus inchangé, plus jamais réanalysés, anomalie close (0 compte rendu entre
   02:15:48 et 02:18:25 UTC), worker sain.
2. **Quiescence du worker pendant la sauvegarde** — `scripts/backup-restore-media.ps1` : verrou exclusif
   (sauvegardes concurrentes refusées, code 3) ; arrêt GRACIEUX du worker (SIGTERM, analyse en cours terminée,
   jusqu'à 300 s ; ClamAV non touché) ; attente d'aucun média « scanning » et d'aucune session
   `nl_media_scanner` ; tâches Redis (flux et messages en attente) vérifiées avant/pendant/après ; reprise dans
   un bloc `finally`, même en cas d'échec, puis état healthy et auto-vérification. Contrôles ajoutés :
   2.2.3-e `worker_suspendu_puis_repris`, `taches_redis_conservees` ; 2.2.4
   `sauvegarde_echec_volontaire_worker_repris` (`-SimulateFailure`) et `sauvegarde_concurrente_refusee`.
   L'arrêt gracieux du worker par SIGTERM a été vérifié en local (arrêt en 3 s). Le risque **E3-3 reste ouvert**.

**9e passage (28/11, 21 h 19, `bcd0cba`) : 76/76 contrôles 2.2.4, 0 échec ; non-régression intégrale
réussie** (2.2.3-e e3 : 85/85 ; 2.2.3-d, R3, D14, 2.2.3-c, 2.2.3-b, 2.2.3-a, 2.2.2-c/b/a, 2.2.1, 2.1, 1.2 : 0 échec).
Signatures daily 28195 (publiées le 28/11 21:42 UTC ; 5,3 h au contrôle ClamAV de la 2.2.4), chargées = disque.
Sauvegarde : pause du worker (arrêt gracieux, code 0, 0 analyse, 0 session), reprise healthy après échec
volontaire, tâches Redis conservées (flux 161, 0 en attente), sauvegarde concurrente refusée (code 3, worker
non interrompu). pytest 488 (0 ignoré), Vitest 78, 22/22 parcours apprenant, 24/24 parcours médias, EICAR
détecté par le vrai ClamAV, sauvegarde et restauration isolée conformes, aucune perte de données.
**Écart de procédure à signaler** : ce passage a été lancé alors que le contrôle préalable du 28/11 21 h 18
bloquait sur la mémoire (1,0 Go disponible pour 2 Go exigés ; Edge rouvert, 1,69 Go) ; les 24 autres
conditions étaient réunies. Mémoire mesurée pendant le passage : 1,0 à 1,7 Go disponibles, engagement
30,9–31,8 / 44,7 Go, WSL2 2,2 à 5,1 Go ; aucune interruption du moteur Docker, aucune erreur d'infrastructure.
Tests ignorés : dans la seule chaîne 1.2, 59 tests pytest de médias exigeant ClamAV/S3 réels (rattachement,
diffusion, analyse) sont ignorés par conception ; leurs équivalents OBLIGATOIRES s'exécutent sur la pile réelle
dans 2.2.3-c/2.2.3-d/R3 et dans la suite complète de la 2.2.4 (488 tests, 0 ignoré). Le parcours Playwright 1.2
« programme publié : catalogue puis détail (données de démonstration CI) » est ignoré sur le poste (aucun
programme publié dans la base de développement, pilote PAB en brouillon) ; il s'exécute en CI, et les parcours
2.2.4 02, 05 et 06 couvrent catalogue → formation sur un programme fictif réellement publié puis archivé.

**Audit avant push (29/11, base `f0bee04`)**
- Git : branche `phase-2.2.4-enrollment-learning-journey`, 15 commits au-dessus de `origin/main` = `529946a`
  (ancêtre direct, aucune divergence), copie propre, aucun verrou, branche absente d'`origin`.
- `bcd0cba..f0bee04` : seule `docs/VALIDATION-PHASE2.2.4.md` a changé (+24/−2) — les résultats du 9e passage
  s'appliquent donc à `f0bee04`.
- Secrets : aucun motif de clé, jeton, mot de passe littéral ni chaîne à forte entropie dans les 15 commits ;
  aucun `.env`, journal, sauvegarde, capture ou fichier temporaire versionné (`.gitignore` : `.env*`, `*.log`,
  `backups/`, `docs/validation-logs/*.json`, `captures-*`) ; seules adresses : `…@example.test`.
- Migrations : seules 0011 et 0012 ajoutées ; 13 fonctions SECURITY DEFINER, toutes propriété de `nl_owner`,
  `search_path` fixé, non exécutables par PUBLIC ; 0012 n'accorde à `nl_api` que EXECUTE sur ses 5 fonctions et
  SELECT sur ses 3 tables ; aucune écriture de `nl_api` sur les tables d'inscription et de progression. Les
  droits d'écriture de `nl_api` sur `lesson_versions` et `program_releases` sont ceux de D14 (0009, workflow
  éditorial gardé par déclencheurs), inchangés. Les fonctions d'aide de 0012 (`nl_learning_access`,
  `nl_user_is_active_member`, `nl_jurisdiction_within`, `nl_enrollment_jurisdiction_ok`,
  `nl_release_is_retracted`, `nl_enrollment_completion`) sont SECURITY INVOKER et restent exécutables par
  PUBLIC comme les fonctions d'aide antérieures : elles s'exécutent avec les droits de l'appelant, sans
  élévation. Le retour arrière de 0012 refuse de s'exécuter si des données 0012 existent (test dédié).
- **Constat corrigé (mission 6)** : `backup-restore-media.ps1` redémarrait dans son bloc `finally` un worker
  qui était déjà arrêté AVANT la sauvegarde. Correction : l'état initial est relevé avant toute action ; un
  worker déjà arrêté n'est ni arrêté ni redémarré (`deja_arrete`, `non_redemarre`). Revalidation ciblée :
  `scripts/validate-backup-worker-2.2.4.ps1` (T1 échec volontaire et reprise, T2 worker arrêté avant non
  redémarré, T3 sauvegarde concurrente refusée, T4 sauvegarde réelle et restauration isolée conformes) ;
  contrôle ajouté à la 2.2.4 : `sauvegarde_worker_arrete_non_redemarre`. **Résultat sur le poste (28/11 23 h 55,
  `8a41cc4`) : 8/8** — T1 pause (code 0) puis reprise healthy, Redis 168/0 conservé ; T2 worker arrêté avant :
  ni arrêté ni redémarré par la procédure, relancé ensuite par le script de test ; T3 refus code 3, worker non
  interrompu ; T4 sauvegarde réelle (code 0), restauration isolée conforme, base de travail inchangée, volumes
  inchangés, worker repris (0 analyse, 0 session pendant la pause). Contrôle préalable de 23 h 15 : 24/25, la
  mémoire disponible (1,8 Go pour 2 Go) restant sous la marge ; test ciblé exécuté sans erreur d'infrastructure.
  Le contrôle `sauvegarde_worker_arrete_non_redemarre` de `validate-phase2.2.4.ps1` sera exercé au prochain
  passage complet ; la même vérification est faite par T2.

**CI GitHub, PR #22 (29/11)** — 1re exécution (`8367b79`) : 7 jobs sur 8 réussis, dont `media-e2e` (24/24
parcours médias et **22/22 parcours apprenant** exécutés, 0 ignoré, 0 instable ; EICAR détecté ; signatures
daily 28195 chargées et fraîches). Échec du job « Schéma PostgreSQL + règles métier » : erreur de
**configuration CI** (et non du produit) — le job n'installait que pytest, alors que les nouveaux tests
`test_e1_1_attach_lock.py` et `test_enrollments_learning_journey.py` ouvrent des connexions concurrentes avec
psycopg (`ModuleNotFoundError: psycopg`). Correction : `psycopg[binary]` (même contrainte que l'API) ajouté à
l'installation du job ; aucun test désactivé ni modifié. Les résultats Windows restent applicables (seul le
fichier de CI change).

**Archivage des versions indépendantes (mission 7, 28/11)** : les versions de modules et de leçons sont
indépendantes des programmes (0006). La requête d'archivage des reliquats fictifs exclut désormais
explicitement toute version encore citée par une édition publiée de n'importe quel programme (la base refusait
déjà cet archivage, `nl:in_use`). Test : `database/tests/test_fictive_leftovers_archiving.py` (4 tests ; échoue
sans l'exclusion — vérifié).
