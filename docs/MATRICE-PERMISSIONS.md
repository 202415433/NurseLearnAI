# Matrice des permissions (état 2.2.4)

> Source de vérité : `database/seeds/0001_reference_data.sql` (rôles et permissions), migrations 0007–0012
> (permissions de service et fonctions contrôlées). Les interfaces n'affichent qu'une vue ; l'API et PostgreSQL
> revérifient chaque droit **dans sa portée** (plateforme : `organization_id` nul ; établissement : rôle
> rattaché à cet établissement). Aucun rôle ni permission n'a été ajouté en 2.2.4.

## 1. Rôles × permissions

| Permission | student | instructor | org_admin | medical_reviewer | admin | media_scanner |
|---|---|---|---|---|---|---|
| `catalog:read` | ✓ | ✓ | ✓ | ✓ | ✓ | |
| `learning:participate` | ✓ | ✓ | | | ✓ | |
| `tutor:use` | ✓ | ✓ | | | ✓ | |
| `content:create` | | ✓ | | | ✓ | |
| `content:review` | | | | ✓ | ✓ | |
| `content:publish` | | | | ✓ | ✓ | |
| `cohort:manage` (groupes **et inscriptions**) | | ✓ | ✓ | | ✓ | |
| `student:view_progress` | | ✓ | ✓ | | ✓ | |
| `org:manage` | | | ✓ | | ✓ | |
| `user:manage`, `audit:read`, `reference:manage`, `billing:manage` | | | | | ✓ | |
| `media:legal_hold` (0010) | | | | | ✓ | |
| `media:scan` (0007/0008) | | | | | | ✓ (service) |

## 2. Parcours apprenant et inscriptions (2.2.4)

| Action | Droit exigé | Portée | Contrôlé par |
|---|---|---|---|
| Voir les programmes accessibles | session | publics exposés + programmes publiés de ses établissements (appartenance active) | API |
| S'inscrire soi-même | `learning:participate` (plateforme) | programme **public gratuit** seulement | `nl_enroll` + garde |
| Consulter une formation, une leçon, un média | inscription `active`/`completed` + `learning:participate` dans la portée + appartenance active | édition de l'inscription | `nl_learning_access` (API **et** diffusion) |
| Enregistrer une progression | titulaire de l'inscription `active` | idem | `nl_learning_record` |
| Inscrire un apprenant de l'établissement | `cohort:manage` | son établissement ; apprenant membre actif ; programme de l'établissement ou public gratuit | `nl_enroll` + garde |
| Activer, suspendre, réactiver, révoquer | `cohort:manage` (+ session sensible, motif pour suspendre/révoquer) | établissement de l'inscription ; inscriptions publiques : plateforme | `nl_enrollment_transition` + garde |
| Lire l'historique d'une inscription | `cohort:manage` | établissement de l'inscription | API |
| Retirer une édition pour raison de sécurité | `content:publish` (+ session sensible, motif) | portée du programme | `nl_release_retract` |
| Poser la règle d'admissibilité juridictionnelle | `content:publish` | portée du programme | `nl_program_set_enrollment_policy` |

Interdits structurels : un apprenant ne s'attribue jamais un accès privé ; un responsable ne gère jamais un
autre établissement (404) ; un titulaire ne gère pas son inscription (hors retrait volontaire historique) ;
une révocation n'est jamais annulée ; un administrateur d'établissement n'accorde jamais un rôle de plateforme.

## 3. PostgreSQL (D14)

`nl_api` : lecture des tables (R2), **aucune** écriture sur `enrollments`, `student_progress`,
`learning_events`, `enrollment_status_events`, `program_release_retractions`, `program_enrollment_policies`,
`lesson_version_media` ; EXECUTE nominatif sur les fonctions contrôlées (`nl_enroll`, `nl_enrollment_transition`,
`nl_learning_record`, `nl_release_retract`, `nl_program_set_enrollment_policy`, `nl_media_attach`,
`nl_media_detach`, `nl_media_set_legal_hold`, `nl_media_reserve`), toutes `SECURITY DEFINER`, propriétaire
`nl_owner`, `search_path` fixé, aucun EXECUTE pour PUBLIC.
