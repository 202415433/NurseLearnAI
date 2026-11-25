# Phase 2.2.4 — Inscriptions pédagogiques et parcours apprenant : plan et décisions

> Autorisation : développement local en quatre sous-lots (A modèle, B API, C interfaces, D validation).
> Aucun push ni fusion sans nouvelle autorisation. Base : `main` @ `529946a` (PR n° 21), migration
> `0010_media_editorial_permissions`. Validation : [VALIDATION-PHASE2.2.4](VALIDATION-PHASE2.2.4.md).

## 1. Audit préalable (constat)

| Sujet | Existant réutilisé | Écart à combler |
|---|---|---|
| Inscriptions | `enrollments` (0005) : titulaire, programme, **édition** (`release_id`, clé composée avec le programme), établissement, cohorte, `active/completed/withdrawn`, reprise (`last_lesson_id`, `last_block_id`), jamais supprimée ; garde `nl_enrollment_guard` (0006) | états `pending`, `suspended`, `revoked` ; origine ; juridiction ; acteurs et dates ; unicité limitée aux inscriptions vivantes ; aucune réactivation d'une révocation ; aucune écriture par l'API |
| Historique d'apprentissage | `learning_events` (0005/0006) : ajout seul, idempotent (`client_event_id`), cohérent avec l'édition, la version de module et de leçon | réutilisé tel quel (aucune nouvelle table d'événements apprenant) |
| Progression | `student_progress` (0001/0005/0006) : par inscription, programme / module / leçon, version de leçon et de module, `last_block_id` | première consultation ; unicité **par inscription** (l'unicité 0001 par utilisateur empêche deux programmes partageant un module) ; calcul serveur ; aucune écriture par l'API |
| Éditions | `program_releases` (5 états, une seule `published` par programme ; la publication suivante **archive** la précédente sans toucher aux inscriptions) ; `nl_release_lessons` (deux structures) ; prérequis figés `program_release_prerequisites` | retrait **pour raison de sécurité**, distinct de l'archivage |
| Rôles | `student` (`learning:participate`), `instructor` et `org_admin` (`cohort:manage` « Gérer des groupes et inscriptions », `student:view_progress`), `admin` | **aucun nouveau rôle ni permission générale** : la gestion des inscriptions réutilise `cohort:manage` dans la portée de l'établissement |
| Appartenance | `nl_user_organizations` (rôle d'établissement ou cohorte) | appartenance **active** : compte actif, établissement actif et non supprimé |
| Diffusion des médias | `media-delivery` (2.2.3-d) : apprenant = `learning:participate` + édition **exposée par le catalogue** ; médias d'établissement refusés (D3-6) | une seule politique pédagogique partagée avec l'API ; inscription exigée ; contenus privés ouverts aux inscrits |
| Concurrence (E1-1) | `nl_media_attach/detach` (0010) ne verrouillent pas la version ; la sérialisation reposait sur l'API | verrou dans les fonctions |

## 2. Décisions fonctionnelles

**DF1 — États et transitions.** `pending`, `active`, `suspended`, `completed`, `revoked` ; l'état historique
`withdrawn` (retrait volontaire, 0005) reste lisible et garde ses transitions d'origine.

| De \ Vers | active | suspended | completed | revoked | withdrawn |
|---|---|---|---|---|---|
| (création) | oui | — | — | — | — |
| (création) `pending` | — | — | — | — | — |
| pending | oui (activation explicite) | — | — | oui | — |
| active | — | oui | oui (automatique, 100 % des leçons consultées) | oui | oui (historique) |
| suspended | oui (réactivation **explicite**, journalisée) | — | — | oui | — |
| completed | — | — | — | oui | — |
| withdrawn | oui (historique 0005) | — | — | oui | — |
| revoked | **jamais** (état terminal) | — | — | — | — |

Une inscription peut naître `pending` (préparée par un responsable) ou `active`. Une révocation est
terminale : un nouvel accès exige une **nouvelle** inscription explicite (l'ancienne reste dans l'historique).
Aucune inscription n'est supprimée physiquement. Une formation terminée conserve son historique et reste
consultable en lecture seule ; aucune nouvelle progression n'y est enregistrée.

**DF2 — Origines.** `self` (apprenant, programme public **gratuit** seulement), `organization` (responsable
`cohort:manage` de l'établissement, pour un apprenant membre actif), `platform` (administration ou
opération d'exploitation). Un apprenant ne peut jamais s'inscrire lui-même à un programme privé ;
un responsable ne gère que son établissement. Les programmes `premium` ne sont pas ouverts à l'inscription
(aucun paiement en 2.2.4) : la condition est affichée, l'inscription refusée.

**DF3 — Une inscription vivante par apprenant et programme.** Unicité de (`user_id`, `program_id`) parmi
`pending`, `active`, `suspended`, `withdrawn` ; les inscriptions terminées ou révoquées restent dans
l'historique.

**DF4 — Éditions.** Chaque inscription cite une édition précise. Inscription seulement à l'édition
**publiée** et non retirée. Une nouvelle publication archive l'édition précédente : les inscrits y restent
(aucune bascule silencieuse) et gardent l'accès. Le **retrait pour raison de sécurité**
(`program_release_retractions`, ajout seul, justification obligatoire, `content:publish` dans la portée)
prime : plus aucun accès ni progression sur l'édition retirée, même archivée. La bascule vers une édition
plus récente reste une opération explicite (exploitation) ; aucune interface en 2.2.4.

**DF5 — Juridiction.** La juridiction de l'inscription est **dérivée** du métier du programme (jamais du
client). Règle d'admissibilité optionnelle par programme (`program_enrollment_policies.jurisdiction_restricted`) :
si elle est posée, la juridiction du profil de l'apprenant (ou de l'établissement inscripteur) doit être
celle du programme ou l'une de ses subdivisions. Par défaut la plateforme reste internationale ; rien
n'est codé pour le Québec ni pour le métier PAB.

**DF6 — Progression.** Calculée par le serveur à partir des leçons de l'édition de l'inscription : leçon
`not_started` → `in_progress` (première consultation) → `completed` (fin de consultation) ; module et
programme = part des leçons distinctes terminées. Le client n'envoie jamais de pourcentage. « Terminé »
signifie qu'une étape de **consultation** est achevée : ni compétence clinique, ni qualification.
Prérequis figés de l'édition : un module dont les prérequis ne sont pas terminés est **verrouillé**.

## 3. Décisions techniques

**DT1 — Migrations additives.** `0011_media_attach_version_lock` (E1-1) puis
`0012_enrollment_learning_journey`. Aucune migration historique modifiée ; les fonctions redéfinies
retrouvent leur corps d'origine au retour arrière ; le retour arrière de 0012 **refuse** de détruire des
données (inscriptions ou progressions créées sous 0012).

**DT2 — Moindre privilège.** L'API garde un accès en lecture (R2) mais **aucune** écriture directe sur
`enrollments`, `student_progress`, `learning_events` et les nouvelles tables : elle appelle des fonctions
`SECURITY DEFINER` (propriétaire `nl_owner`, `search_path` fixé, EXECUTE nominatif) qui exigent un acteur
(`nl.actor_id`), verrouillent l'inscription (`FOR UPDATE`) et sont idempotentes.

**DT3 — Autorisation pédagogique unique.** Fonction SQL `nl_learning_access(user, release, lesson_version)`
(SECURITY INVOKER, lecture seule) : compte actif, rôle `learning:participate` dans la portée, inscription du
titulaire sur cette édition en état `active` ou `completed`, appartenance active pour une inscription
d'établissement, programme et édition (`published`/`archived`) non retirée, version de leçon citée par
l'édition, juridiction (si règle), prérequis. Elle est appelée par l'API pédagogique, par les fonctions de
progression **et** par `media-delivery` (à chaque requête, chaque `Range` et chaque revérification d'un
flux long) : une seule politique. La session (cookie / jeton) reste vérifiée par `authenticate`.

**DT4 — Ordre des verrous.** inscription → version de leçon → média ; version de leçon → média pour
l'édition (E1-1, identique à la soumission).

**DT5 — Interfaces.** Pages Next.js existantes (design system, i18n FR/EN, relais de même origine) ;
aucun nouveau framework. Le lecteur `MediaPlayer` (mode apprenant) et le relais 2.2.3-e sont réutilisés.

## 4. Hors périmètre (inchangé)

Tuteur IA, quiz, examens, notes, certifications, paiements et abonnements, publication de tout contenu
médical réel, bascule d'édition en interface.
