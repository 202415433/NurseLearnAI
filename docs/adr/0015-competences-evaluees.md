# ADR-0015 — Compétences évaluées : preuve théorique, jamais compétence pratique

**Statut** : **proposé** (2026-11-29). Principe « un quiz n'attribue jamais `verified_in_practice` » **approuvé**
le 2026-11-29 ; l'ADR reste « proposé » tant que Q-C1 et Q-C2 ne sont pas approuvées et que l'ADR n'est pas explicitement
approuvé. Aucune mise en œuvre.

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
   lien figé question → objectif nécessaire à la couverture (Q-C2).
4. Retrait de sécurité : preuves exclues des calculs futurs, historique intact.
5. Libellés FR/EN imposés et mention obligatoire : indicateur théorique, sans qualification clinique,
   certification ni autorisation d'exercer.

## Conséquences

Compétences fictives non cliniques pour les tests ; compétences cliniques réelles subordonnées à D10.
