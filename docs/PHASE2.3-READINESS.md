# Préparation — Lot 2.3 : quiz, évaluations, compétences évaluées

> Préparation seulement : **aucun développement 2.3 n'est engagé** (autorisation explicite requise). Le plan
> du lot 2.2 prévoit encore 2.2.5 (lecteur de cours complet), 2.2.6 (interface éditoriale) et 2.2.7 (structure
> du pilote PAB, sans publication) ; une partie du lecteur (2.2.5) est déjà livrée par 2.2.4.
> Références : [PHASE2.2-PLAN](PHASE2.2-PLAN.md) · [validation 2.2.4](VALIDATION-PHASE2.2.4.md).

## 1. Ce que 2.2.4 fournit à 2.3

| Acquis | Où |
|---|---|
| Inscription à une **édition précise**, états, révocation terminale, journal | `enrollments`, `enrollment_status_events` (0012) |
| Autorisation pédagogique unique (inscription, appartenance, édition, version, juridiction, prérequis, retrait) | `nl_learning_access` — à réutiliser **telle quelle** pour l'accès aux quiz |
| Historique idempotent et progression calculée par le serveur | `learning_events`, `student_progress`, `nl_learning_record` |
| Parcours Web (tableau de bord, formation, leçon) et tests e2e sur la pile réelle | `apps/web/app/[locale]/apprendre/*`, `e2e/apprentissage.spec.ts` |
| Tables d'évaluation déjà présentes (Phase 1, non exposées) | `quizzes`, `questions`, `answers`, `exam_*`, `attempt_responses`, `competency_assessments` |

## 2. Prérequis avant 2.3

1. **Validation Windows de 2.2.4** (`scripts\validate-phase2.2.4.ps1`), CI verte et fusion autorisée.
2. **Versionnement des questions** : une édition doit citer des versions exactes de quiz et de questions
   (même principe que les versions de leçon et de module, ADR-0009/0010) ; décision d'architecture à rédiger.
3. **Relecture médicale** des questions (D10) : aucune question à portée clinique publiée sans relecteur
   qualifié indépendant.
4. **Règle de complétion** : aujourd'hui une leçon est terminée par une action de consultation ; décider si un
   module exige un quiz réussi (plan 2.2, conditions de complétion) — sans jamais présenter un score comme une
   compétence clinique ou une qualification.
5. **Notation côté serveur** uniquement, tentatives idempotentes et horodatées après verrou (leçon tirée de
   la course corrigée dans `nl_learning_record`), limites de débit (risque L1).
6. **Anti-fraude et confidentialité** : réponses jamais envoyées au navigateur avant soumission ; journaux sans
   contenu de réponse ; rétention de l'historique (risque L5).
7. **Accessibilité** des formats de questions (clavier, lecteurs d'écran, temps limité adaptable).

## 3. Hors périmètre (inchangé)

Tuteur IA, certifications professionnelles, examens cliniques, paiements et abonnements, publication de tout
contenu médical réel.

## Mise à jour 2026-11-29 — préparation 2.3.0

Le plan détaillé et l'architecture proposée sont dans [PHASE2.3-PLAN](PHASE2.3-PLAN.md) (avec ARCHITECTURE,
DATA-MODEL, API-CONTRACTS, TEST-PLAN, SECURITY, UX) et les ADR **proposés** 0012 à 0015. Aucun prérequis
ci-dessus n'est levé par ces documents : ils restent soumis à approbation (liste des décisions Q-* dans le plan).
