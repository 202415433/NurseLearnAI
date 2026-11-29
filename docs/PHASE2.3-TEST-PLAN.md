# Phase 2.3 — Plan de tests et stratégie de validation (proposition)

> **Statut : proposition.** Aucun test n'est écrit en 2.3.0. Tous les contenus de test sont **synthétiques et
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

## 2. Matrice adverse (minimum 30 cas, + cas issus de l'audit)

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
| T-27 | Redis indisponible pendant la soumission | comportement décidé en Q-S2 (soumission fonctionnelle, limitation dégradée) | API, pile |
| T-28 | Fuite de secret (journaux, réponses, dépôt) | analyse de secrets CI ; journaux sans corps | CI |
| T-29 | Injection SQL dans `response` et filtres | requêtes paramétrées, 422 | API |
| T-30 | Injection de contenu (HTML/script) dans énoncés et options | rendu texte, aucun script exécuté | Web |
| T-31 | Fuite par hydratation Next.js / flux RSC / HTML | aucune clé interdite dans le HTML et le flux | Web |
| T-32 | Contournement des permissions éditoriales (apprenant sur `/editorial/*`, auto-relecture) | 403 / 403 `self_review` | API, SQL |
| T-33 | Publication médicale non autorisée (programme médical sans source vérifiée ou sans D9/D10) | refus | SQL, API |
| T-34 | Récolte du corrigé entre tentatives (`feedback_policy = score_only`) | aucune bonne réponse restituée | API |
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

## 3. Script de validation futur `scripts/validate-phase2.3.ps1` (non écrit)

- Structure identique aux scripts existants (`Result "<id>" <bool> "<détail>"`, rapport JSON horodaté).
- Commence par `scripts/preflight-phase2.2.4.ps1` (mémoire) ; **aucun contournement** des seuils mémoire ;
  l'exception du 9e passage ne s'applique pas.
- Enchaîne **`scripts/validate-phase2.2.4.ps1` complet**, y compris
  `sauvegarde_worker_arrete_non_redemarre` (pas encore exécuté dans un passage complet), puis les contrôles
  2.3 : migration, invariants SQL, privilèges D14 (inventaire SECURITY DEFINER étendu aux nouvelles
  fonctions), API, Web/axe, pile.
- ClamAV : politique de fraîcheur **inchangée** ; aucun média de quiz servi sans verdict `clean`.
- **Aucun contrôle existant n'est supprimé** ; les scripts 2.2.x restent exécutables seuls.
- Aucune suppression de volume ni de données ; comptes et contenus fictifs seulement.
