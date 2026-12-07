# NurseLearn AI

Plateforme d'apprentissage des soins infirmiers et de l'assistance aux soins — web, Android, iOS — multilingue (FR/EN) et adaptée à plusieurs juridictions (Québec, autres provinces canadiennes, France, Sénégal, pays francophones, référentiel international).

> **NurseLearn AI forme et prépare. Ses attestations internes ne sont ni un diplôme, ni une licence, ni une autorisation d'exercer.**

## État du projet

| Phase | Statut |
|---|---|
| 1 — Analyse et architecture | ✅ livrée — [`docs/VALIDATION-PHASE1.md`](docs/VALIDATION-PHASE1.md) |
| 1.1 — Validation technique | ✅ 30/30 sur Windows, CI 4/4, intégrée dans `main` (#1) — [`docs/VALIDATION-PHASE1.1.md`](docs/VALIDATION-PHASE1.1.md), décision : [`docs/PHASE2-READINESS.md`](docs/PHASE2-READINESS.md) |
| 1.2 — API publique et parcours web | ✅ 52/52 sur Windows, CI 6/6, intégrée dans `main` (#2) — [`docs/VALIDATION-PHASE1.2.md`](docs/VALIDATION-PHASE1.2.md) · [API](docs/API-REFERENCE.md) · [interface](docs/FRONTEND-ARCHITECTURE.md) |
| 2.0 — Sécurité et qualité | ✅ intégrée dans `main` (#4) — [`docs/VALIDATION-PHASE2.0.md`](docs/VALIDATION-PHASE2.0.md) · [audit](docs/SECURITY-AUDIT-PHASE2.0.md) |
| 2.1 — Identité et accès | ✅ validée (42/42 + 52/52), CI 7/7, PR #6 — [`docs/VALIDATION-PHASE2.1.md`](docs/VALIDATION-PHASE2.1.md) · [sécurité](docs/SECURITY-IDENTITY-PHASE2.1.md) · [préparation 2.2](docs/PHASE2.2-READINESS.md) |
| 2.2.1 — Modèle pédagogique et règles éditoriales | ✅ intégré dans `main` (#8), CI 7/7 — [`docs/VALIDATION-PHASE2.2.1.md`](docs/VALIDATION-PHASE2.2.1.md) · [ADR-0009](docs/adr/0009-editions-figees-et-workflow-editorial.md) · [préparation 2.2.2](docs/PHASE2.2.2-READINESS.md) |
| 2.2.2-a — Versions de modules indépendantes (migration 0006, ADR-0010) | ✅ intégrée dans `main` (#10), CI 7/7 — [`docs/VALIDATION-PHASE2.2.2A.md`](docs/VALIDATION-PHASE2.2.2A.md) · [préparation 2.2.2-b](docs/PHASE2.2.2B-READINESS.md) |
| 2.2.2-b — API éditoriale (`/api/v1/editorial`, 37 opérations) | ✅ intégrée dans `main` (#12), CI 7/7 — [`docs/VALIDATION-PHASE2.2.2B.md`](docs/VALIDATION-PHASE2.2.2B.md) |
| 2.2.2-c — Catalogue lu depuis l'édition publiée | ✅ intégrée dans `main` (#13), CI 7/7 — [`docs/VALIDATION-PHASE2.2.2C.md`](docs/VALIDATION-PHASE2.2.2C.md) |
| 2.2.3 — Médias et documents protégés | ✅ 2.2.3-a (migration 0007, invariants, quotas) — [`docs/VALIDATION-PHASE2.2.3A.md`](docs/VALIDATION-PHASE2.2.3A.md) · ✅ 2.2.3-b (téléversement sécurisé, quarantaine privée, PR #16) — [`docs/VALIDATION-PHASE2.2.3B.md`](docs/VALIDATION-PHASE2.2.3B.md) · ✅ 2.2.3-c (antivirus ClamAV, worker d'analyse, migration 0008, PR #17) — [`docs/VALIDATION-PHASE2.2.3C.md`](docs/VALIDATION-PHASE2.2.3C.md) · [`docs/PHASE2.2.3D-READINESS.md`](docs/PHASE2.2.3D-READINESS.md) · [`docs/PHASE2.2.3-PLAN.md`](docs/PHASE2.2.3-PLAN.md) · [ADR-0011](docs/adr/0011-medias-antivirus.md) |
| D14 — Séparation des rôles PostgreSQL | 🧪 migration 0009 : propriétaire `nl_owner` (NOLOGIN), API en `nl_api` (ni superutilisateur ni propriétaire), migrations par le conteneur ponctuel `migrate` ; validée sous Windows (23/23, API en `nl_api`, ClamAV réel), en attente d'autorisation de push — [`docs/VALIDATION-D14-POSTGRES-ROLES.md`](docs/VALIDATION-D14-POSTGRES-ROLES.md) · condition bloquante de 2.2.3-d |
| R3 — Séparation des identités S3 (RustFS) | 🧪 trois identités (`nl-api-uploader` : écriture en quarantaine ; `nl-media-scanner` : analyse et copie saine ; `nl-media-reader` : lecture seule, réservée à 2.2.3-d), provisionnées par le conteneur ponctuel `s3-init` ; clé racine réservée au provisionnement ; validée sous Windows (32/32, RustFS et ClamAV réels, 9 tests adversariaux), intégrée dans `main` (#19) — [`docs/VALIDATION-R3-S3-IDENTITIES.md`](docs/VALIDATION-R3-S3-IDENTITIES.md) · condition bloquante de 2.2.3-d |
| 2.2.3-d — Diffusion sécurisée des médias | 🧪 service séparé `media-delivery` (identité S3 de lecture seule `nl-media-reader`), session vérifiée à chaque requête (aucun jeton autonome, aucune URL S3), HTTP Range vidéo, révocation par `access_epoch`, limites de débit, conservation légale ; validée sous Windows (30/30, 27 tests de diffusion sur RustFS et ClamAV réels), en attente d'autorisation de push — [`docs/VALIDATION-PHASE2.2.3D.md`](docs/VALIDATION-PHASE2.2.3D.md) · [préparation 2.2.3-e](docs/PHASE2.2.3E-READINESS.md) |
| 2.2.3-e — Interfaces des médias et validation de bout en bout | 🧪 migration 0010 (rattachement contrôlé, conservation légale, permission `media:legal_hold`), correctif FreshClam → clamd (socket dédié), médiathèque, téléversement, sélecteur de médias, lecteurs, relais Web sécurisé vers `media-delivery`, 24 parcours Playwright sur la pile réelle, sauvegarde chiffrée et restauration isolée ; validée sous Windows (E1 32/32, E2 47/47, E3 83/83 : 24/24 parcours, restauration isolée conforme) ; non poussée — [`docs/VALIDATION-PHASE2.2.3E.md`](docs/VALIDATION-PHASE2.2.3E.md) · [guide éditorial](docs/GUIDE-MEDIAS-EDITORIAUX.md) · [sauvegarde](docs/GUIDE-SAUVEGARDE-RESTAURATION-MEDIAS.md) · [préparation 2.2.4](docs/PHASE2.2.4-READINESS.md) |
| 2.2.4 — Inscriptions pédagogiques et parcours apprenant | ✅ correction E1-1 (migration 0011, verrou de version), migration 0012 (inscriptions à cinq états, origine, juridiction dérivée, retrait d'édition pour sécurité, journal des transitions, progression par inscription, autorisation pédagogique unique), API `/api/v1/learning`, gestion par l'établissement, correction D3-6 (médias privés pour les seuls inscrits), tableau de bord, catalogue, formation, leçon, 22 parcours Playwright ; validée sous Windows (76/76, 22/22 parcours apprenant), intégrée dans `main` (#22) — [`docs/VALIDATION-PHASE2.2.4.md`](docs/VALIDATION-PHASE2.2.4.md) · [plan](docs/PHASE2.2.4-PLAN.md) · [permissions](docs/MATRICE-PERMISSIONS.md) · [préparation 2.3](docs/PHASE2.3-READINESS.md) |
| Sécurité npm — `cross-spawn` | ✅ GHSA-ghv9-86vm-4v8m (critique, outillage de développement) corrigée : `cross-spawn` 7.0.6 → 7.1.2, verrou npm seulement, intégrée dans `main` (#25) |
| 2.2.6-a — Interface éditoriale (relecture, sources, composition des éditions) | ✅ relecture (file filtrable M1, consultation, comparaison, historique, décisions motivées), sources (création, vérification, retrait, filtres M5), composition des **éditions** à partir de versions de module approuvées, prérequis, contrôles de publication sans effet (M3), publication non médicale ; aucune migration (0012, 79 tables) ; validée sous Windows (57/57) sur son périmètre révisé (approuvé le 2026-12-02), **intégrée dans `main` (#26)** — [`docs/VALIDATION-PHASE2.2.6A.md`](docs/VALIDATION-PHASE2.2.6A.md) · [plan](docs/PHASE2.2.6A-PLAN.md) |
| 2.2.6-b — Gestion et composition des versions pédagogiques | 🗓️ **à développer** : composition des versions de module, sélection des versions de leçon par langue, archivage et abandon depuis le Web (reportés de 2.2.6-a) ; **obligatoire avant 2.3.3** — [feuille de route](docs/06-roadmap.md) |
| 2.3 — Évaluations | 📝 décisions d'architecture finalisées : ADR-0012 à 0014 approuvés, ADR-0015 proposé ; Q-S3 (`nl_assessment_owner`), Q-V1b (`question_objectives`), Q-V2 (blocage pédagogique sécurisé) approuvées ; 5 nouvelles tables prévues (84 au total) ; matrice des privilèges et traçabilité de 2.3.1 — 🧪 **2.3.1 développée localement, non poussée** : migration 0013 (84 tables), invariants et tests SQL ; corrections de sécurité du 2026-12-06 (garde verrouillée, rôle strict, tests privilégiés sur cluster PostgreSQL jetable) ; nouvelle validation Windows en attente, non fusionnée — [`docs/VALIDATION-PHASE2.3.1.md`](docs/VALIDATION-PHASE2.3.1.md) ; 2.3.3 bloquée par 2.2.6-b et 2.3.2 — [`docs/PHASE2.3-PLAN.md`](docs/PHASE2.3-PLAN.md) · [`docs/PHASE2.3.1-READINESS.md`](docs/PHASE2.3.1-READINESS.md) · [`docs/PHASE2.3.1-TRACEABILITY.md`](docs/PHASE2.3.1-TRACEABILITY.md) |
| 2.2.5, éditeur de blocs (reste de 2.2.6), 2.2.7, 2.4, 2.5 | 🗓️ planifiées — [`docs/07-plan-phase-2.md`](docs/07-plan-phase-2.md) |
| 3 à 7 | 🗓️ planifiées — voir [`docs/06-roadmap.md`](docs/06-roadmap.md) |

## Documentation

1. [Analyse des besoins](docs/01-analyse-besoins.md)
2. [Spécifications fonctionnelles](docs/02-specifications-fonctionnelles.md)
3. [Architecture technique](docs/03-architecture-technique.md)
4. [Modèle de données](docs/04-modele-donnees.md)
5. [Design system](docs/05-design-system.md)
6. [Roadmap](docs/06-roadmap.md)
7. [Plan de la Phase 2](docs/07-plan-phase-2.md)
8. [Décisions d'architecture (ADR)](docs/adr/)
9. [Référence de l'API](docs/API-REFERENCE.md)
10. [Architecture de l'interface web](docs/FRONTEND-ARCHITECTURE.md)
11. [Plan du lot 2.2 — moteur pédagogique](docs/PHASE2.2-PLAN.md) (proposé, non commencé)

## Structure

```
apps/web            Next.js (Phase 1.2)          apps/mobile        Expo (Phase 5)
services/api        FastAPI + Alembic (Phase 1.2) packages/design-tokens  jetons de design
database            schéma SQL, données de référence, tests de contraintes
compose.yaml        point d'entrée « docker compose up --build -d »
infra               docker-compose (PostgreSQL+pgvector, Redis, RustFS (S3), Mailpit, API, Web)
scripts             utilitaires PowerShell et Bash
```

## Démarrage rapide (Windows)

Prérequis : [Docker Desktop](https://www.docker.com/products/docker-desktop/), Git, Node.js 22, Python 3.12 (+ `pip install pytest`), client `psql` dans le PATH (installé avec PostgreSQL ou via `winget install PostgreSQL.PostgreSQL.16`).

```powershell
cd C:\NurseLearnAI-git               # seul dossier de travail (l'ancien C:\NurseLearnAI n'est plus utilisé)
Copy-Item .env.example .env          # puis remplacer toutes les valeurs "change-me"
                                     # et renseigner les secrets vides (API_DB_PASSWORD, S3_API/SCANNER/READER_SECRET_KEY…)
docker compose -f infra/docker-compose.yml --env-file .env up -d
.\scripts\db-apply.ps1               # crée le schéma + données de référence
.\scripts\test-db.ps1                # tests du schéma et des migrations
cd packages\design-tokens; npm test  # contrastes WCAG du design system
```

Validation complète en une commande (Docker, Alembic réel, pgvector, tests, secrets) — aucune donnée existante supprimée :

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\validate-phase1.1.ps1
```

Application complète (Phase 1.2) — PostgreSQL, Redis, RustFS, Mailpit, API et Web :

```powershell
docker compose up --build -d          # Docker Compose 2.20+ ; volumes de données conservés
# Web : http://localhost:3000/fr   ·   API : http://localhost:28000/docs
docker compose ps                     # état et santé des 6 services
docker compose stop                   # arrêt sans perte de données (ne jamais utiliser « down -v »)
powershell -ExecutionPolicy Bypass -File .\scripts\validate-phase1.2.ps1   # validation complète (52 contrôles)
```

Interfaces locales : console S3 (RustFS, clé racine — administration seulement) http://localhost:9001/rustfs/console/ · Mailpit http://localhost:8025 · diffusion des médias (session Bearer obligatoire) http://localhost:28001

### Comptes et accès (Phase 2.1)

```powershell
docker compose up --build -d
# 1. Créer un compte étudiant :          http://localhost:3000/fr/inscription
# 2. Lire le courriel de vérification :  http://localhost:8025 (Mailpit, aucun envoi réel)
# 3. Se connecter, gérer son compte :    http://localhost:3000/fr/compte
# Exploitation (rôles hors inscription publique, journalisés) :
docker compose exec api python -m app.cli create-organization mon-ecole "Mon école" --kind school
docker compose run --rm migrate python -m app.cli grant-platform-admin personne@example.org   # compte déjà vérifié ; connexion d'administration (D14), jamais celle de l'API
powershell -ExecutionPolicy Bypass -File .\scripts\validate-phase2.1.ps1          # validation complète Phase 2.1
powershell -ExecutionPolicy Bypass -File .\scripts\validate-phase2.2.1.ps1        # sous-lot 2.2.1 (inclut 2.1, 2.0, 1.2)
powershell -ExecutionPolicy Bypass -File .\scripts\validate-phase2.2.2a.ps1       # étape 2.2.2-a (inclut 2.2.1 et antérieures)
powershell -ExecutionPolicy Bypass -File .\scripts\validate-phase2.2.2b.ps1       # étape 2.2.2-b (inclut 2.2.2-a et antérieures)
powershell -ExecutionPolicy Bypass -File .\scripts\validate-phase2.2.2c.ps1       # étape 2.2.2-c (inclut 2.2.2-b et antérieures)
powershell -ExecutionPolicy Bypass -File .\scripts\validate-phase2.2.3a.ps1       # étape 2.2.3-a (inclut 2.2.2-c et antérieures)
powershell -ExecutionPolicy Bypass -File .\scripts\validate-phase2.2.3b.ps1       # étape 2.2.3-b (inclut 2.2.3-a et antérieures)
powershell -ExecutionPolicy Bypass -File .\scripts\validate-phase2.2.3c.ps1       # étape 2.2.3-c (ClamAV réel, profil media ; inclut 2.2.3-b et antérieures)
powershell -ExecutionPolicy Bypass -File .\scripts\validate-d14-postgres-roles.ps1  # D14 : rôles PostgreSQL (sauvegarde préalable ; inclut 2.2.3-c et antérieures)
powershell -ExecutionPolicy Bypass -File .\scripts\validate-r3-s3-identities.ps1  # R3 : identités S3 (inclut D14, 2.2.3-c et antérieures)
powershell -ExecutionPolicy Bypass -File .\scripts\validate-phase2.2.3d.ps1      # 2.2.3-d : diffusion des médias (inclut R3, D14, 2.2.3-c et antérieures)
powershell -ExecutionPolicy Bypass -File .\scripts\validate-phase2.2.3e.ps1 -Stage e3  # 2.2.3-e : e1 (0010, FreshClam), e2 (interfaces, relais), e3 (Playwright, sauvegarde) ; inclut 2.2.3-d et antérieures
powershell -ExecutionPolicy Bypass -File .\scripts\backup-restore-media.ps1       # D22 : sauvegarde chiffrée et restauration isolée des médias
powershell -ExecutionPolicy Bypass -File .\scripts\gate-phase2.3.1.ps1         # 2.3.1 : porte en lecture seule avant 0013 (douze tables vides, 0012, privilèges)
powershell -ExecutionPolicy Bypass -File .\scripts\test-db.ps1                  # tests du schéma sur un PostgreSQL de TEST jetable (jamais celui de la pile, EV-3)
powershell -ExecutionPolicy Bypass -File .\scripts\validate-phase2.3.1.ps1     # 2.3.1 : fenêtre de maintenance, sauvegarde, 0013, tests SQL, chaîne 2.2.6-a → 1.2, sauvegarde après 0013
```

Seul le rôle étudiant s'obtient par inscription. Les rôles formateur, relecteur médical et administrateur d'établissement s'obtiennent uniquement par invitation (page « Mon compte » → « Gérer les invitations ») ; un administrateur d'établissement ne peut inviter que des formateurs dans son établissement. En production, `TOKEN_HASH_KEY` (≥ 32 caractères) et `SESSION_COOKIE_SECURE=true` sont obligatoires.

### Tests

```powershell
.\scripts\test-db.ps1                                     # schéma, contraintes, migrations (PostgreSQL)
cd services\api; python -m pytest -q tests                 # API (PostgreSQL + Redis ; Mailpit si MAILPIT_URL)
cd apps\web; npm test; npm run test:e2e                    # Vitest ; Playwright + axe (MAILPIT_URL pour l'identité)
```

## Principes non négociables

- Aucune donnée réelle de patient dans les simulations par défaut.
- Aucun contenu publié sans relecture par un professionnel qualifié, distinct de l'auteur.
- Aucun titre de métier considéré comme équivalent d'une juridiction à l'autre.
- Le tuteur IA cite ses sources approuvées et ne donne pas de conseil clinique personnel.
- Aucun paiement réel sans configuration explicite (`PAYMENTS_ENABLED=false` par défaut).

Ces règles sont garanties par des contraintes de base de données et couvertes par des tests.
