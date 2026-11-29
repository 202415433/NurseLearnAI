# Référence de l'API publique — Phase 1.2

> Branche `phase-1.2` · documentation interactive : <http://localhost:28000/docs> (OpenAPI : `/openapi.json`)

L'API de la Phase 1.2 est **en lecture seule** et **publique** : aucune authentification (elle arrivera en Phase 2), aucune écriture. Toute méthode autre que `GET` renvoie `405`.

## Règles communes

| Sujet | Règle |
|---|---|
| Préfixe | `/api/v1` pour les données ; `/health` et `/ready` à la racine |
| Langue | `?lang=fr|en` ou en-tête `Accept-Language` (défaut `fr`, `q=0` ignoré). Réponse : en-tête `Content-Language` |
| Pagination | `limit` (1–100, défaut 50) et `offset` (0–10 000). Réponse : `{ "items": [...], "total": n, "limit": l, "offset": o }` |
| Validation | Paramètres stricts (expressions régulières, listes fermées, UUID). Paramètre invalide → `422` |
| Erreurs | Format RFC 9457 `application/problem+json` : `type`, `title`, `status`, `detail`, `instance`, `request_id` ; jamais de trace technique. `500` générique |
| Visibilité | Seuls les programmes et modules `status = 'published'` **et** sans `organization_id` sont visibles ; une leçon n'apparaît qu'avec une version publiée. Les brouillons, contenus en relecture et contenus d'établissement ne sont **jamais** exposés |
| Sécurité | CORS limité aux origines configurées et à `GET` ; `X-Content-Type-Options: nosniff`, `Referrer-Policy: no-referrer`, `Cache-Control: no-store` ; limite de débit Redis par client (`RATE_LIMIT_PER_MINUTE`, réponse `429` + `Retry-After`) ; `X-Request-ID` propagé |
| Journaux | JSON, une ligne par requête : méthode, chemin, statut, durée, identifiant de requête. Ni adresse IP en clair, ni données personnelles, ni secret |

## Points d'accès

### Santé

| Méthode | Chemin | Réponse |
|---|---|---|
| GET | `/health` | `200 {"status":"ok","version":"…"}` — le processus répond |
| GET | `/ready` | `200 {"status":"ready","checks":{"database":"ok","redis":"ok"}}` ; `503` (problem+json) si une dépendance est indisponible |
| GET | `/api/v1/about` | Nom, version et **mention obligatoire** : la formation n'est ni un diplôme, ni une licence, ni une autorisation d'exercer |

### Référentiels

| Chemin | Filtres | Élément renvoyé |
|---|---|---|
| `GET /api/v1/countries` | — | `{code, name, jurisdiction_count}` (pays ayant au moins une juridiction active) |
| `GET /api/v1/jurisdictions` | `country=CA` (2 lettres), `scope=all|framework` | `{code, name, kind, country_code, parent_code, default_locale}` ; tri pays → provinces → référentiels transnationaux |
| `GET /api/v1/professions` | `jurisdiction=CA-QC`, `category=care_assistant|practical_nurse|registered_nurse|other` | `{code, title, category, is_regulated, regulator_name, regulator_url, official_path, validation_status, jurisdiction_code, availability:{published, in_preparation}}` |
| `GET /api/v1/specialties` | `group=a…h`, `jurisdiction`, `profession` | `{code, group, name, published_programs}` ; les spécialités ayant des programmes publiés d'abord |

Un métier appartient à **une seule** juridiction : l'API ne déduit jamais d'équivalence entre métiers de juridictions différentes. `availability` ne donne que des **compteurs** : `in_preparation` signale des programmes non publiés sans rien en exposer.

### Catalogue

| Chemin | Filtres | Réponse |
|---|---|---|
| `GET /api/v1/programs` | `jurisdiction`, `profession`, `specialty`, `level=beginner|fundamental|intermediate|advanced|professional_prep` | Page de `{id, code, title, summary, level, access_tier, profession_code, profession_title, jurisdiction_code, specialty_code, specialty_name, module_count}` |
| `GET /api/v1/programs/{id}` | `id` UUID | Programme servi par son **édition publiée** : `release_no` + `modules[]` de l'édition (`code, title, summary, level, estimated_minutes, position, is_required, prerequisites[], lessons[]`) ; chaque leçon : `code, position` (figée par l'édition)`, kind, estimated_minutes, title, locale, jurisdiction_specific, next_review_due`. `404` pour un programme inconnu, en brouillon, privé, sans édition publiée ou dont l'édition est incomplète ou incohérente |

Depuis 2.2.2-c, chaque leçon est servie dans la version **citée par l'édition publiée** : celle de la langue demandée si l'édition la cite, sinon la version française citée. Aucune autre version publiée n'est jamais choisie à sa place. La règle d'exposition figure dans [`VALIDATION-PHASE2.2.2C.md`](VALIDATION-PHASE2.2.2C.md).

### Identité et accès (Phase 2.1)

Authentification par `Authorization: Bearer <identifiant de session>` uniquement (aucun cookie lu par l'API). Erreurs au format `application/problem+json` (`type` sous `https://nurselearn.ai/problems/`). « Sensible » = refusé (403 `reauthentication-required`) après 30 min d'inactivité tant que `/auth/reauthenticate` n'a pas été appelé.

| Méthode et chemin | Accès | Réponse |
|---|---|---|
| `POST /api/v1/auth/register` | public | 202 toujours identique ; 422 `consent-required`, `weak-password` ; 429 |
| `POST /api/v1/auth/verify-email` | public | 200 `verified` ; 400 `invalid-token` |
| `POST /api/v1/auth/resend-verification` | public | 202 toujours identique |
| `POST /api/v1/auth/login` | public | 200 session + profil ; 401 `invalid-credentials` (uniforme) ; 403 `email-not-verified` |
| `POST /api/v1/auth/session/refresh` | session | 200 `{rotated, session_token?, expires_at, sensitive_fresh}` |
| `POST /api/v1/auth/reauthenticate` | session | 200 nouvelle session « fraîche » |
| `POST /api/v1/auth/logout` · `/auth/logout-all` | session · sensible | 204 |
| `POST /api/v1/auth/password/forgot` | public | 202 toujours identique |
| `POST /api/v1/auth/password/reset` | public (jeton) | 200 ; toutes les sessions fermées |
| `POST /api/v1/auth/password/change` | sensible | 200 nouvelle session ; autres sessions fermées |
| `GET /api/v1/me` · `PATCH /api/v1/me/profile` | session | profil, rôles, permissions |
| `GET /api/v1/me/sessions` · `DELETE /api/v1/me/sessions/{id}` | session | sessions de l'utilisateur seulement |
| `GET /api/v1/organizations/mine` | session | établissements de l'utilisateur |
| `GET /api/v1/organizations/{id}/members` · `/invitations` | `org:manage` dans l'établissement | 404 hors périmètre |
| `GET /api/v1/organizations/{id}/programs` | membre ou administrateur | 404 hors périmètre |
| `GET /api/v1/admin/organizations` · `GET /api/v1/invitations` | administrateur de la plateforme | 404 sinon |
| `POST /api/v1/invitations` | sensible ; émetteur habilité | 201 ; 403 ; 409 invitation en attente |
| `DELETE /api/v1/invitations/{id}` | émetteur habilité | 204 |
| `POST /api/v1/invitations/inspect` · `/accept` | session, adresse vérifiée identique | aperçu ; 200 nouvelle session avec le rôle |
| `DELETE /api/v1/organizations/{id}/members/{user}/roles/{role}` · `/admin/users/{user}/roles/{role}` | sensible | 204 ; sessions de la personne fermées |

### API éditoriale (étape 2.2.2-b)

Préfixe `/api/v1/editorial`. Le détail figure dans [`VALIDATION-PHASE2.2.2B.md`](VALIDATION-PHASE2.2.2B.md).

**Accès**
- Toutes les routes exigent une session (`Authorization: Bearer`). Toute écriture exige une session
  **sensible**, avec une activité de moins de 30 minutes.
- Un contenu hors portée répond `404`. Une action interdite sur un contenu visible répond `403`.
- Les brouillons se modifient avec `If-Match`, qui reçoit l'`ETag` de la dernière lecture : `428` si
  l'en-tête est absent, `412` s'il est périmé.

**Routes**

| Domaine | Opérations |
|---|---|
| Structure | `GET`/`POST /programs`, `GET`/`PATCH /programs/{id}`, `GET`/`POST /modules`, `GET`/`PATCH /modules/{id}`, `POST /modules/{id}/lessons`, `GET`/`PATCH /lessons/{id}` |
| Versions de leçon | `POST /lessons/{id}/versions`, `GET`/`PATCH`/`DELETE /lesson-versions/{id}`, `PUT /lesson-versions/{id}/sources` |
| Versions de module | `POST /modules/{id}/versions`, `GET`/`PATCH`/`DELETE /module-versions/{id}` |
| Éditions | `GET`/`POST /programs/{id}/releases`, `GET`/`PATCH /releases/{id}`, `POST /releases/{id}/publish` (**seule** voie de publication) ; `GET /releases/{id}/checks` (2.2.6-a, M3) : contrôles de publication **en lecture seule** — état, garde médicale, contrôles éditoriaux et première règle de la base (`nl_validate_release_v2`, ex. `prerequisite_cycle`, `incoherent_reference`) ; aucun effet de bord, n'autorise pas la publication |
| Workflow | `POST /{kind}/{id}/submit|request-changes|approve|archive|abandon`, avec `kind` = `lesson-versions`, `module-versions` ou `releases` ; `GET /review-queue` (filtres facultatifs 2.2.6-a, M1 : `kind`, `organization`, `profession`, `specialty`, `jurisdiction` — ils ne font que restreindre la portée) ; `GET /{kind}/{id}/decisions` ; `GET /{kind}/{id}/diff?against={id}` |
| Sources médicales | `GET`/`POST /references` (filtres `status`, `verified`, `q`, et en 2.2.6-a, M5 : `kind`, `jurisdiction`), `POST /references/{id}/verify`, `POST /references/{id}/withdraw` (relecteur plateforme) ; « vérifiée » = `verified_by` et `last_verified_at` posés par un relecteur, jamais déduit d'une adresse |

| Médias (2.2.3-b → e) | `POST /media` (réservation), `PUT /media/{id}/content` (flux brut), `GET /media` (`q`, `kind`, `state`, `include_deleted`, `limit`, `offset` ; total dans `X-Total-Count` ; `attachment_count`), `GET`/`DELETE /media/{id}`, `POST /media/{id}/revoke` (relecteurs plateforme, administration), `POST`/`GET /media/{id}/legal-hold` (permission `media:legal_hold` + administration, motif obligatoire, historique en ajout seul) |
| Rattachement (2.2.3-e, 0010) | `GET /lesson-versions/{id}/media`, `PUT`/`DELETE /lesson-versions/{id}/media/{media_id}` (brouillon seulement, même portée ; fonctions contrôlées `nl_media_attach`/`nl_media_detach`) |
| Quotas (2.2.3-e) | `GET /quotas/media` (lecture seule : utilisateur, établissements où l'on crée, catalogue public si autorisé) |

| Éditions (2.2.4) | `POST /releases/{id}/retract` (retrait pour raison de sécurité : `content:publish`, motif, session sensible, irréversible), `PUT /programs/{id}/enrollment-policy` (`jurisdiction_restricted`) |

**Parcours apprenant (2.2.4, `/api/v1/learning`, session obligatoire).** `GET /programs` (programmes
accessibles ; filtres `jurisdiction`, `profession`, `specialty`, `level`, `access`, `language`, `q` ; conditions
d'inscription calculées par le serveur), `GET /programs/{id}/conditions`, `POST /programs/{id}/enroll`
(programme public gratuit, idempotent : 201 puis 200), `GET /enrollments`, `GET /enrollments/{id}`,
`GET /enrollments/{id}/lessons/{lesson_id}`, `POST /enrollments/{id}/progress` (`lesson_version_id`, `action` =
`open` | `position` | `complete`, `block_id`, `client_event_id` ; aucun pourcentage accepté),
`GET /enrollments/{id}/progress`, `GET /enrollments/{id}/resume`. L'inscription d'un autre apprenant est
introuvable (404). Refus pédagogiques : 403 avec `code` (`enrollment_suspended`, `enrollment_revoked`,
`retracted`, `prerequisite`, `membership`, `role`…).

**Inscriptions d'établissement (2.2.4, `cohort:manage` de l'établissement ; sinon 404).**
`GET /organizations/{org}/eligible-learners`, `GET /organizations/{org}/enrollable-programs`,
`GET`/`POST /organizations/{org}/enrollments`, `GET /organizations/{org}/enrollments/{id}`,
`POST /organizations/{org}/enrollments/{id}/status` (`active` | `suspended` | `revoked`, motif obligatoire pour
suspendre ou révoquer, session sensible), `GET /organizations/{org}/enrollments/{id}/history`.

**Diffusion (service séparé `media-delivery`, 2.2.3-d).** `GET /api/v1/media/{id}/content?release=&lesson_version=`
(apprenant) et `GET /api/v1/media/{id}/preview` (aperçu éditorial) ; session à chaque requête, `Range` pour
la vidéo. Depuis 2.2.4, l'apprenant doit être **inscrit** à l'édition (autorisation unique
`nl_learning_access`, partagée avec l'API) ; les médias d'établissement sont servis aux seuls inscrits de cet
établissement (D3-6). Le navigateur y accède **uniquement** par le relais Web de même origine `/relais/medias/…`
(2.2.3-e) : aucun lien de stockage, aucun jeton autonome.

**Erreurs.** Elles sont au format `application/problem+json` avec un champ `code` stable, par exemple
`self_approval`, `not_draft`, `missing_source`, `source_unverified` ou `medical_publication_disabled`.
Le texte SQL n'est jamais exposé.

**Publication.** La publication d'un programme **médical** est désactivée (`medical_publication_enabled=false`).

## Exemples

```powershell
curl.exe -s "http://localhost:28000/api/v1/countries"
curl.exe -s "http://localhost:28000/api/v1/jurisdictions?country=CA"
curl.exe -s -H "Accept-Language: en" "http://localhost:28000/api/v1/professions?jurisdiction=CA-QC"
curl.exe -s "http://localhost:28000/api/v1/programs?jurisdiction=CA-QC&profession=pab"   # total 0 : pilote en brouillon
curl.exe -s "http://localhost:28000/api/v1/professions?jurisdiction=%3Cx%3E"           # 422 problem+json
```

## Évolution

Toute modification incompatible passera par `/api/v1` → `/api/v2`. Les points d'accès authentifiés de progression et d'administration des contenus côté interface sont prévus dans les lots suivants (`docs/07-plan-phase-2.md`) ; l'API éditoriale existe depuis 2.2.2-b.
