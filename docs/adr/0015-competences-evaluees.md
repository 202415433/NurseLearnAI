# ADR-0015 — Compétences évaluées : preuve théorique, jamais compétence pratique

**Statut** : **proposé** (2026-11-29). Aucune mise en œuvre.

## Contexte

`competency_assessments` permet `verified_in_practice`. Un quiz ne mesure que des connaissances théoriques ;
la plateforme ne délivre ni certification, ni attestation officielle, ni autorisation d'acte.

## Décision proposée

1. Un résultat de quiz est une **preuve** de connaissance théorique, plafonnée à `theory_proficient`, avec
   provenance (`evidence` : tentative, version de quiz et de question, date).
2. `verified_in_practice` est interdit depuis ce chemin (déclencheur d'origine) ; il relève d'une validation
   humaine encadrée en Phase 4.
3. Libellés imposés : « connaissances théoriques évaluées » ; jamais « compétent », « certifié », « habilité ».
4. Compétences `is_regulated_act` : avertissement juridictionnel systématique.
5. Compétences cliniques réelles : subordonnées à D10.

## Conséquences

Le référentiel restant vide, les tests 2.3.5 utilisent des compétences fictives non cliniques.
