# ADR-0015 — Compétences évaluées : preuve théorique, jamais compétence pratique

**Statut** : **proposé** (conservé à la demande du porteur, 2026-11-29). Principe confirmé : un quiz ne peut
**jamais** attribuer `verified_in_practice`. Orientations retenues pour 2.3.5 : `competency_evidence` en ajout seul,
référentiels versionnés, couverture des objectifs, au moins trois questions distinctes (condition minimale
proposée), mode `assessment`, preuves non invalidées, aucune qualification clinique. Modalités définitives à
approuver avant 2.3.5. Le lien `question_objectives` (Q-V1b) est approuvé et sera créé dès 0013. Aucune mise en œuvre.

## Contexte

`competency_assessments` (une ligne par apprenant et compétence) permet `verified_in_practice`. Le référentiel
n'est ni peuplé ni versionné.

## Décision proposée

1. Un quiz ne produit au plus que `theory_proficient` ; `verified_in_practice` est interdit depuis ce chemin
   (déclencheur d'origine).
2. `theory_proficient` (indicateur strictement théorique) exige : ≥ 3 questions distinctes liées à la compétence,
   réussies en mode `assessment` ; couverture de chaque objectif lié ; taux ≥ seuil ; tentative non signalée ;
   **jamais** une seule question correcte.
3. Preuves traçables : tentative, versions de quiz et de question, édition, juridiction, version du référentiel —
   table `competency_evidence` en ajout seul recommandée (Q-C1), dans une migration de 2.3.5 (pas 0013) ;
   lien figé question → objectif nécessaire à la couverture (Q-C2), éventuellement créé dès 0013 (Q-V1b) ;
   **référentiel versionné** (`competency_framework_version`).
4. Retrait de sécurité : preuves exclues des calculs futurs, historique intact.
5. Libellés FR/EN imposés et mention obligatoire : indicateur théorique, sans qualification clinique,
   certification ni autorisation d'exercer.

## Conséquences

Compétences fictives non cliniques pour les tests ; compétences cliniques réelles subordonnées à D10.
