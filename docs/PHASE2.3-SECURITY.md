# Phase 2.3 — Sécurité des évaluations et registre des risques

> **Statut : proposition.** Complète [PHASE2.3-ARCHITECTURE](PHASE2.3-ARCHITECTURE.md) et
> [ADR-0014](adr/0014-protection-des-reponses.md) (proposé).

## 1. Principes

1. Le serveur décide : accès, temps restant, validité des réponses, score, réussite, restitution.
2. Le corrigé n'existe que dans PostgreSQL ; `nl_api` ne peut pas le lire (privilèges de colonne).
3. Toute écriture apprenant revérifie `nl_learning_access` (pas seulement à la création de la tentative).
4. Ajout seul pour les journaux (événements de tentative, retraits, décisions éditoriales).
5. Aucune donnée nominative d'évaluation hors de l'établissement de l'apprenant.

## 2. Protection des réponses correctes

| Vecteur | Risque | Mesure proposée |
|---|---|---|
| JSON de l'API | champ `is_correct`, `match_key`, `explanation` sérialisé par erreur | schémas Pydantic **distincts** (`LearnerQuestion` sans corrigé) ; `nl_api` n'a plus SELECT sur les colonnes de corrigé → une requête fautive échoue au lieu de fuir ; test de contrat qui parcourt toute réponse apprenant à la recherche de clés interdites |
| HTML rendu serveur | corrigé dans les attributs `data-*`, `value` signifiants | identifiants d'options **opaques** (UUID sans ordre) ; aucune classe CSS dérivée du corrigé avant restitution |
| Hydratation Next.js | props serveur sérialisées dans `__NEXT_DATA__` / flux RSC | les composants apprenant ne reçoivent que le type `LearnerQuestion` ; test e2e qui inspecte le HTML et le flux RSC |
| JS client | corrigé embarqué pour une correction locale | aucune correction côté client ; aucune « vérification immédiate » locale |
| Cache | réponse corrigée mise en cache partagé / CDN / service worker | `Cache-Control: no-store, private` sur toutes les routes d'évaluation ; pas de `revalidate` statique |
| Messages d'erreur | « option X n'est pas la bonne » ; différence d'erreur selon le corrigé | erreurs uniformes (`invalid_response`), indépendantes du corrigé |
| Journaux | réponses, corrigés, scores dans les logs applicatifs | journalisation par identifiants seulement ; pas de corps de requête |
| Points d'accès indirects | endpoint éditorial ou de prévisualisation accessible à un apprenant ; export | routes éditoriales sous `content:*` ; prévisualisation éditoriale distincte |
| Canal temporel | temps de réponse différent selon justesse à l'enregistrement | aucune correction à l'enregistrement (`PUT` ne note pas) |
| Entre tentatives | récolte du corrigé : tentative 1 soumise → correction affichée → tentative 2 parfaite | `feedback_policy` : `score_only` (score sans détail), `after_pass`, `after_final_attempt` ; option de **ne pas afficher les bonnes réponses** mais seulement les explications générales ; délai entre tentatives ; mélange des options par tentative ; plusieurs versions de quiz (banque) en Phase 4 |
| Entre apprenants | partage du corrigé | hors contrôle technique ; atténué par mélange et politique de restitution ; aucun usage certificatif |
| Relecteur / auteur | auteur qui passe son propre quiz | autorisé (formation) mais tentative marquée, exclue des indicateurs |

Restitution : fonction `nl_attempt_feedback(attempt)` SECURITY DEFINER qui vérifie propriétaire, état
`graded`, politique figée, puis renvoie explications / rétroactions / corrigé autorisés.

## 3. Autres mesures

- **Manipulation du score** : le client n'envoie que des réponses ; tout champ `score`, `passed`, `points` est
  rejeté (schéma strict `extra="forbid"`) ; écriture de ces colonnes réservée à la fonction de notation.
- **Concurrence** : index unique partiel « une tentative `in_progress` par (inscription, version de quiz) » ;
  `SELECT … FOR UPDATE` à la soumission ; `client_request_id` unique pour la création et la soumission
  (rejeu = même résultat, jamais un second).
- **Rejeu** : CSRF existant ; idempotence ; tentative close ⇒ toute écriture refusée (`attempt_closed`).
- **Injection** : requêtes paramétrées (SQLAlchemy) ; contenus i18n affichés comme texte (pas de HTML brut),
  validation éditoriale de longueur et de caractères ; tests d'injection dans les énoncés.
- **Disponibilité** : PostgreSQL indisponible ⇒ 503 sans état partiel (transaction) ; Redis indisponible ⇒
  la soumission ne dépend pas de Redis (limitation de débit dégradée, journalisée) — décision à confirmer
  (**Q-S2**) ; aucune note calculée hors base.
- **Isolation** : chaque lecture de résultats filtre par `organization_id` de l'inscription ; tests
  inter-établissements obligatoires.
- **Secrets** : aucun nouveau secret ; analyse de secrets existante en CI.

## 4. Registre des risques

### 4.1 Risques existants (inchangés, reportés)

| Id | Risque (libellé des registres 2.2.3-e et 2.2.4) | État / lien avec 2.3 |
|---|---|---|
| R1 | Migrations exécutées avec des privilèges élevés | conservé ; les migrations 2.3 suivront le même mode |
| R2 | Lecture large des tables par l'API | conservé — **aggravé** par les corrigés : ADR-0014 propose le retrait des colonnes de corrigé (réduction partielle de R2) |
| R3-1 | L'API peut remplacer ou supprimer tout objet de quarantaine | conservé (médias des questions = même chaîne) |
| R3-2 | Le worker peut modifier ou supprimer des objets sains | conservé |
| R3-3 | Clé racine RustFS dans `.env` local | conservé |
| R3-4 | Compatibilité RustFS à revérifier à chaque version | conservé |
| D3-2 | Diffusion en `nl_api` (lecture large) | conservé |
| D3-4 | Pas de nouvelle analyse périodique des médias sains | conservé |
| D3-5 | Limite par adresse partagée API/diffusion | conservé ; s'applique aussi aux routes d'évaluation |
| D3-7 | Intégrité par métadonnée seulement | réduit, conservé |
| E2-1 | Octets en tampon livrés après une révocation | accepté, documenté |
| E3-1 | Sauvegarde lit la quarantaine avec `nl-media-scanner` | conservé |
| E3-2 | Clé de sauvegarde dans `.env` local ; aucune copie hors site | conservé |
| E3-3 | Cohérence globale des sauvegardes | **ouvert** ; les tentatives ajoutent un écrivain applicatif de plus |
| E3-4 | Comptes de test `e2e-*@example.test` conservés en développement | conservé ; 2.3 ajoutera des comptes fictifs du même type |
| L6 | Dépendance à la publication des signatures ClamAV | conservé, politique inchangée |
| L7 | Nouveaux téléversements pendant une péremption | conservé |
| L8 | Mémoire du poste Windows de validation | conservé ; l'exception mémoire du 9e passage **n'est pas** une règle |
| L9 | Journal Docker de clamd tronqué | **résolu** (28/11), inchangé |
| L10 | Audit des anciens journaux clamd | conservé |
| L11 | Anomalie persistante réécrite dans l'audit | conservé |
| D9 | MFA des relecteurs et administrateurs absente | conservé — bloque toute publication réelle |
| D10 | Validation médicale indépendante absente | conservé — bloque toute publication réelle |
| AUD | Audit de sécurité externe non réalisé | conservé — exigé avant la production |

### 4.2 Nouveaux risques (Phase 2.3)

| Id | Risque | Probabilité | Impact | Classe | Atténuation | Test |
|---|---|---|---|---|---|---|
| A1 | Fuite des réponses correctes avant soumission | moyenne | élevé | **critique** | ADR-0014 : privilèges de colonne, schémas distincts, `no-store`, inspection HTML/RSC | T-06, T-07, T-31 |
| A2 | Manipulation des résultats (score client, écriture directe) | moyenne | élevé | **critique** | notation SQL exclusive ; schémas stricts ; privilèges | T-08, T-09 |
| A3 | Tentatives concurrentes / double soumission | moyenne | moyen | élevé | index partiel, verrou, idempotence | T-10, T-11 |
| A4 | Incohérence de versions (quiz modifié après publication, tentative sur version non citée) | faible | élevé | élevé | versions immuables, gardes, `form_snapshot` | T-03, T-19, T-20 |
| A5 | Biais de notation (règle QCM, arrondi, traduction inéquitable FR/EN) | moyenne | moyen | élevé | règles explicites figées, arithmétique exacte, relecture de traduction, indicateurs FR/EN comparés (Phase 4) | T-23, T-32 |
| A6 | Attribution abusive de compétences (quiz → « compétent ») | moyenne | élevé | **critique** | ADR-0015 ; plafond `theory_proficient` ; libellés ; déclencheur | T-25 |
| A7 | Contenu clinique incorrect (corrigé ou explication erronés) | moyenne | élevé | **critique** | relecture qualifiée indépendante, D9/D10, sources vérifiées, retrait de sécurité ; aucune publication médicale en 2.3 | T-30, T-33 |
| A8 | Exposition des données pédagogiques individuelles | moyenne | élevé | **critique** | isolation par établissement, permission `assessment:view_results`, agrégats sans petits effectifs (seuil ≥ 5 proposé), rétention à définir (AIPD) | T-21, T-22 |
| A9 | Récolte du corrigé entre tentatives | élevée | moyen | élevé | `feedback_policy`, mélange, délai | T-34 |
| A10 | Contournement du temps (horloge client) | moyenne | faible (pas d'usage certificatif) | moyen | échéance serveur uniquement | T-12, T-13 |
| A11 | Suppression en cascade de l'historique (`ON DELETE CASCADE` sur `exam_attempts`) | faible | élevé | élevé | passage en RESTRICT par migration additive | T-35 |
