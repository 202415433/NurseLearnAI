# Phase 2.3 — Plan de tests et stratégie de validation (proposition)

> **Statut : proposition** (actualisée le 2026-11-29 après arbitrages). Aucun test n'est écrit en 2.3.0. Les 44 cas
> initiaux sont conservés ; 22 cas issus des arbitrages puis 12 cas du second arbitrage sont ajoutés
> (**78 au total**), complétés par les tests SQL S-01 à S-25 de PHASE2.3.1-READINESS. Tous les contenus de test sont **synthétiques et
> non médicaux** (« Quiz fictif de culture générale »), comptes `*@example.test`.

## 1. Niveaux

| Niveau | Outil | Contenu |
|---|---|---|
| SQL | `database/tests` (pytest + psycopg, PostgreSQL réel) | invariants, gardes, privilèges `nl_api`, notation, transitions, concurrence (deux connexions) |
| Migration | job Alembic réel (upgrade / downgrade / upgrade) | migrations 2.3 additives, sans réécriture de 0001–0012 |
| API | `services/api/tests` (PostgreSQL + Redis réels) | contrats, permissions, isolation, idempotence, absence de corrigé dans toutes les réponses |
| Propriétés | tests paramétrés et générateurs maison (Hypothesis n'est **pas** une dépendance actuelle ; son ajout serait une décision distincte) | score ∈ [0, max], déterminisme, indépendance à l'ordre, monotonie |
| Web | Vitest + Playwright + axe | parcours, clavier, lecteurs d'écran (rôles ARIA), inspection HTML/RSC sans corrigé, FR/EN |
| Pile | `scripts/validate-phase2.3.ps1` (futur) | intégration complète sur le poste Windows |

## 2. Matrice adverse (44 cas initiaux + 22 cas issus des arbitrages + 12 cas du second arbitrage)

Cas SQL propres à 0013 (S-01 à S-49) : [PHASE2.3.1-READINESS § 6](PHASE2.3.1-READINESS.md) ; correspondance avec
les exigences de 2.3.1 : [PHASE2.3.1-TRACEABILITY](PHASE2.3.1-TRACEABILITY.md).

| Id | Cas | Attendu | Niveau |
|---|---|---|---|
| T-01 | Accès sans inscription | 403 `access_denied`, aucune tentative | API, SQL |
| T-02 | Accès inter-établissement (inscription d'un autre établissement) | 404 | API |
| T-03 | Mauvaise édition (version de quiz non citée par l'édition) | 403/404, refus SQL | SQL, API |
| T-04 | Réponse à une question hors tentative | 404 `question_not_in_attempt` | API, SQL |
| T-05 | Question non publiée / brouillon dans une version de quiz rattachée | refus SQL au rattachement | SQL |
| T-06 | Fuite des réponses : parcours de toutes les réponses JSON apprenant à la recherche de `is_correct`, `match_key`, `correct_order`, `explanation`, `feedback` | aucune occurrence | API |
| T-07 | `nl_api` tente `SELECT is_correct FROM answers` | `permission denied` | SQL |
| T-08 | Score client falsifié (`score`, `passed` dans le corps) | 422 | API |
| T-09 | `nl_api` écrit `exam_attempts.score_points` / `passed` / `status` directement | `permission denied` | SQL |
| T-10 | Modification d'une tentative soumise (PUT réponse) | 409 `attempt_closed` ; garde SQL | API, SQL |
| T-11 | Double soumission concurrente (deux connexions, même tentative) | un seul résultat, une seule transition | SQL, API |
| T-12 | Dépassement du nombre de tentatives | 409 `max_attempts_reached` | API, SQL |
| T-13 | Contournement de la limite de temps (soumission après `expires_at`) | 409 `attempt_expired` ; statut `expired` | SQL, API |
| T-14 | Manipulation de l'horloge navigateur | sans effet : `server_now` et `expires_at` serveur | Web |
| T-15 | Rejeu de la requête de soumission (même `client_request_id`) | même résultat, aucun doublon | API |
| T-16 | Écriture après révocation de l'inscription | 403 ; tentative `voided` | API, SQL |
| T-17 | Écriture après suspension de l'inscription | 403 ; tentative `voided` | API, SQL |
| T-18 | Retrait de sécurité d'une question pendant une tentative | question neutralisée (ou tentative annulée selon Q-V1) ; maximum recalculé | SQL, API |
| T-19 | Modification concurrente d'une version de quiz figée | refus `version_frozen` | SQL |
| T-20 | Changement de barème / seuil après publication | refus ; nouvelle version requise | SQL |
| T-21 | Accès aux résultats d'un autre apprenant | 404 | API |
| T-22 | Accès aux résultats d'un autre établissement (gestionnaire) | 404 ; agrégats masqués si effectif < 5 | API |
| T-23 | Erreur numérique : seuil exact 80,00 % ; 79,995 % ; crédits partiels 1/3 | réussite exacte ; aucun flottant | SQL, propriétés |
| T-24 | Contournement des prérequis bloquants figés | 403 | API, SQL |
| T-25 | Attribution abusive : quiz réussi → `verified_in_practice` | refus SQL ; niveau max `theory_proficient` | SQL |
| T-26 | PostgreSQL indisponible pendant la soumission | 503, aucun état partiel | API, pile |
| T-27 | Redis indisponible pendant la soumission | **fail-closed** : 503, aucune réponse enregistrée perdue (Q-S2 en attente) | API, pile |
| T-28 | Fuite de secret (journaux, réponses, dépôt) | analyse de secrets CI ; journaux sans corps | CI |
| T-29 | Injection SQL dans `response` et filtres | requêtes paramétrées, 422 | API |
| T-30 | Injection de contenu (HTML/script) dans énoncés et options | rendu texte, aucun script exécuté | Web |
| T-31 | Fuite par hydratation Next.js / flux RSC / HTML | aucune clé interdite dans le HTML et le flux | Web |
| T-32 | Contournement des permissions éditoriales (apprenant sur `/editorial/*`, auto-relecture) | 403 / 403 `self_review` | API, SQL |
| T-33 | Publication médicale non autorisée (programme médical sans source vérifiée ou sans D9/D10) | refus | SQL, API |
| T-34 | Récolte du corrigé entre tentatives (mode `assessment`, avant clôture) | aucune bonne réponse ni justesse par question restituée | API |
| T-35 | Suppression d'un utilisateur ou d'un quiz ayant des tentatives | refus (RESTRICT), historique conservé | SQL |
| T-36 | Prévisualisation éditoriale appelée par un apprenant | 403 | API |
| T-37 | Énumération des identifiants de tentative | 404 uniforme | API |
| T-38 | Retrait d'édition avec tentatives en cours | tentatives `voided`, historique noté intact | SQL |
| T-39 | Mélange : même tentative reprise → même ordre (graine figée) ; deux tentatives → ordres différents possibles | conforme | API |
| T-40 | Inscriptions et éditions antérieures à 2.3 | complétion inchangée (non rétroactif) | SQL |
| T-41 | Toutes les questions neutralisées | tentative annulée, jamais « réussie » | SQL |
| T-42 | Accessibilité : axe sans violation, navigation clavier complète, association sans glisser-déposer | conforme WCAG 2.2 AA (tests automatisés + revue manuelle) | Web |
| T-43 | Cache : en-têtes `no-store` sur toutes les routes d'évaluation | conforme | API |
| T-44 | Erreurs uniformes : message identique pour option correcte ou incorrecte invalide | conforme | API |
| T-45 | Quota : tentative commencée puis abandonnée (laissée en cours) | compte dans le quota ; reprise de la même tentative | SQL, API |
| T-46 | Quota : tentative expirée | imputée | SQL |
| T-47 | Quota : annulation par l'apprenant (`learner_abandoned`) | imputée ; aucune restitution de tentative | SQL, API |
| T-48 | Quota : annulation pour retrait de sécurité ou suspension | non imputée ; événement `quota_restored` | SQL |
| T-49 | Quota : un apprenant tente de déclencher un motif non imputable (`technical_incident`, `safety_retraction`) | refus (403 / garde SQL) | API, SQL |
| T-50 | Mode `assessment` : justesse par question demandée avant clôture | non restituée ; score global seul | API |
| T-51 | Mode `assessment` : corrigé après épuisement du quota ou après réussite | restitué ; tentatives suivantes fermées après réussite | API |
| T-52 | Notation « à blanc » : appel d'une fonction de notation avec des réponses arbitraires ou sur une tentative close/étrangère | impossible (aucune fonction ne l'accepte) ; refus | SQL |
| T-53 | `has_table_privilege('nl_api','answers','SELECT')` et `has_column_privilege` sur chaque colonne de corrigé | faux ; colonnes non sensibles lisibles | SQL |
| T-54 | Non-régression : une migration de test réexécutant `GRANT SELECT ON ALL TABLES` | le test D14 échoue | SQL |
| T-55 | Vue référençant une colonne de corrigé lisible par `nl_api` | détectée par le test de dépendances | SQL |
| T-56 | Acteur déclaré usurpé (`nl_actor()`) pour une fonction éditoriale | documenté comme risque résiduel A13 ; lecture journalisée | SQL (documentaire) |
| T-57 | Retrait d'une question pendant une tentative : dénominateur et seuil recalculés ; sous `min_valid_questions` ⇒ annulation non imputable | conforme | SQL |
| T-58 | Tentative notée affectée par un retrait | note originale inchangée ; signal « non fiable » ; preuve de compétence exclue pour l'avenir | SQL |
| T-59 | `cohort:manage` / `student:view_progress` sans `assessment:view_results` lit un score | 404/403 ; statuts de progression seuls | API |
| T-60 | `results_viewer` attribué sans rôle prérequis dans l'établissement, ou dans un autre établissement | refus ; aucune lecture inter-établissements | SQL, API |
| T-61 | Lecture d'un résultat individuel | ligne `audit_logs` créée | API |
| T-62 | Suppression physique d'un utilisateur ayant des tentatives | refusée (RESTRICT) | SQL |
| T-63 | Pseudonymisation d'un compte | historique et agrégats conservés ; identifiants directs effacés | SQL |
| T-64 | Gel juridique actif | pseudonymisation et anonymisation refusées | SQL |
| T-65 | Arithmétique : association 1/3, 2/7 ; affichage par troncature (79,996 % ⇒ 79,99 %, échec) ; QCM : ensemble identique exigé ; association avec doublons ou élément invalide ⇒ 422 | conforme ; jamais au-delà du barème | SQL, API |
| T-66 | Inscription terminée puis nouvelle version de quiz publiée dans une nouvelle édition | inscription **non** rouverte ; complétion inchangée | SQL |
| T-67 | Propriété : pour 10⁵ cas aléatoires (`n` 1–8, `p`, `k`, `s`), décision entière = décision rationnelle exacte | 0 écart | SQL |
| T-68 | Propriété : décision cohérente avec l'affichage tronqué (échec affiché < seuil, réussite ≥ seuil) | 0 écart | SQL |
| T-69 | Limites : `p` = 1 et 999 999 ; `n` = 1 à 8 ; `k` = 0 et `n` ; 1 et 200 questions | exact, sans dépassement | SQL |
| T-70 | Seuils `s` = 1, 8 000, 10 000 ; égalité exacte ; ±1 unité | réussite à l'égalité, échec à −1 | SQL |
| T-71 | `max_units = 0` ; seuil 0 % ; 201 questions | annulation / refus de contrainte | SQL |
| T-72 | Multiplications en `integer` | refusées par conception (casts `bigint` vérifiés) | SQL |
| T-73 | Course : enregistrement d'une réponse au moment de l'échéance | réponse refusée, tentative `expired` puis `graded` | SQL |
| T-74 | Course : soumission contre expiration par balayage | un seul résultat, journal cohérent | SQL |
| T-75 | Quiz `required` en mode `training` (insertion ou mise à jour) | refusé en base (Q-M1) | SQL |
| T-76 | `min_valid_questions` > nombre de questions ; quiz de 3 questions par défaut | refusé / défaut 3 | SQL |
| T-77 | Retrait faisant perdre la couverture d'un objectif essentiel | tentative annulée non imputable | SQL |
| T-78 | Panne Redis simulée pendant création, enregistrement, soumission | 503 (fail-closed) ; réponses déjà enregistrées intactes | API |

## 3. Script de validation futur `scripts/validate-phase2.3.ps1` (non écrit)

- Structure identique aux scripts existants (`Result "<id>" <bool> "<détail>"`, rapport JSON horodaté).
- Commence par `scripts/preflight-phase2.2.4.ps1` (mémoire) ; **aucun contournement** des seuils mémoire ;
  l'exception du 9e passage ne s'applique pas.
- Enchaîne **`scripts/validate-phase2.2.4.ps1` complet**, y compris
  `sauvegarde_worker_arrete_non_redemarre` (réussi en passage complet le 2026-12-01, désormais obligatoire), puis les contrôles
  2.3 : migration, invariants SQL, privilèges D14 (inventaire SECURITY DEFINER étendu aux nouvelles
  fonctions), API, Web/axe, pile.
- ClamAV : politique de fraîcheur **inchangée** ; aucun média de quiz servi sans verdict `clean`.
- **Aucun contrôle existant n'est supprimé** ; les scripts 2.2.x restent exécutables seuls.
- Aucune suppression de volume ni de données ; comptes et contenus fictifs seulement.
