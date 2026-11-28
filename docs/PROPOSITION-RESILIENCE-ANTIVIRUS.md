# Proposition — résilience de la chaîne antivirus (future phase de durcissement)

> **Statut : proposition, NON implémentée.** Rédigée pendant la validation 2.2.4 (28/11/2026), après la
> pause de publication des signatures ClamAV (daily 28194, 25/11 06:26 UTC). Elle ne contient **aucun
> assouplissement** de la politique de sécurité : un média n'est jamais validé (« clean ») avec des signatures
> de plus de 48 h, et aucune règle de cette proposition ne le permettrait. Sa mise en œuvre exige une
> autorisation explicite et une phase dédiée.

## 1. Constat

| Élément | Comportement actuel (inchangé) |
|---|---|
| Politique | Worker : signatures de moins de `MEDIA_SIGNATURE_MAX_AGE_HOURS` (48 h, plafond 48) ; tests ClamAV réels : moins de 47 h |
| Signatures périmées | Aucune analyse ne conclut : le média reste en quarantaine (fermeture par défaut) |
| Diffusion | Inchangée pour les médias déjà validés ; aucun média non validé n'est jamais servi |
| Visibilité | Diagnostic manuel (`--self-check`, journaux FreshClam) ; aucune alerte |
| Cause d'une péremption | Indistinguable sans enquête : panne locale (réseau, FreshClam, notification, rechargement) **ou** absence de publication officielle |

Conséquence observée : une pause officielle de plus de 48 h arrête silencieusement la validation de tous les
nouveaux téléversements, et la validation complète du projet.

## 2. Objectifs

1. **Prévenir** avant l'expiration (et non la constater après).
2. **Distinguer** une panne locale, à corriger, d'une absence de publication officielle, à attendre.
3. **Conserver** en sécurité les médias en attente, sans jamais les diffuser.
4. **Reprendre** automatiquement les analyses dès que les signatures redeviennent valides.
5. **Rendre visible** l'état de la chaîne aux exploitants et aux auteurs.

## 3. Mesures proposées

### 3.1 Surveillance de la version chargée
- Sonde périodique (toutes les 15 min) dans le worker : version **chargée** par clamd (`VERSION`), version sur
  **disque** (`sigtool`), date de publication, âge ; enregistrées dans une table d'état append-only
  (`antivirus_status_samples`), lisible par l'exploitation seulement.
- Écart disque ≠ chargée pendant plus de 30 min : anomalie de **rechargement** (ou de notification si le ping du
  socket échoue).

### 3.2 Alertes avant expiration
- Seuils d'alerte sur l'âge des signatures chargées : **24 h** (information), **36 h** (avertissement),
  **44 h** (critique : expiration dans moins de 4 h). Le seuil de refus reste **48 h**, non configurable à la
  hausse (plafond déjà imposé par la configuration).
- Canaux : journal structuré + notification exploitation (courriel transactionnel existant). Aucun service
  payant.

### 3.3 Distinction panne locale / absence de publication officielle
Comparaison, à chaque alerte, de trois versions :

| Officielle (`current.cvd.clamav.net`, 1 requête DNS) | Disque | Chargée | Diagnostic |
|---|---|---|---|
| = disque | = officielle | = disque | **Absence de publication officielle** : attendre ; rien à corriger localement |
| > disque | < officielle | — | **FreshClam** (réseau, refroidissement CDN, erreur) : corriger localement |
| — | > chargée | < disque | **Notification / rechargement** : socket, `NotifyClamd`, mémoire de clamd |
| inaccessible | — | — | **Réseau local / DNS** |

- Respect des limites ClamAV : aucune requête supplémentaire vers le CDN ; une requête DNS par alerte au plus ;
  aucun téléchargement forcé.
- La version officielle n'est **qu'un diagnostic** : elle ne prolonge jamais la validité (une signature
  « dernière publiée » mais âgée de plus de 48 h reste refusée).

### 3.4 Conservation sécurisée des médias en quarantaine
- État existant `quarantined` conservé ; ajout d'un motif d'attente « signatures indisponibles » dans les
  événements d'analyse (sans nouveau verdict).
- Aucune diffusion, aucune URL, aucune lecture par l'API ; durée maximale de conservation et purge des médias
  jamais analysés selon la politique de rétention à définir (AIPD).
- Quotas de quarantaine par établissement inchangés (protection contre l'accumulation).

### 3.5 Reprise automatique des analyses
- Lorsque la sonde constate des signatures valides **et** chargées (chargée = disque, âge < 48 h), le worker
  replace en file les médias en attente pour ce motif, par ordre d'arrivée, avec le débit habituel
  (mécanisme de réconciliation existant de 2.2.3-c : baux, tentatives, idempotence).
- Chaque reprise est auditée (`media.scan.resumed`), sans changement de verdict pour les médias déjà traités.

### 3.6 Tableau de bord de disponibilité antivirus
- Vue exploitation (lecture seule) : versions officielle / disque / chargée, âge, prochaine expiration,
  diagnostic du § 3.3, médias en attente par établissement, dernières reprises, historique 30 jours.
- Côté auteurs : bandeau « analyse antivirus momentanément suspendue — vos fichiers restent en sécurité et
  seront analysés automatiquement » (sans détail technique).

### 3.7 Validation du projet
- Le contrôle préalable (`scripts/preflight-phase2.2.4.ps1`) applique déjà le § 3.3 en lecture seule et refuse
  de lancer un passage si l'âge des signatures + la durée d'un passage dépasse 47 h.
- Les tests ClamAV réels restent obligatoires ; aucune substitution par un faux ClamAV dans la validation
  Windows ou la CI.

## 4. Hors périmètre (explicitement exclu)

- Allonger la validité des signatures, ou la rendre configurable au-delà de 48 h.
- Valider « clean » sur la base de la seule version officielle.
- Basculer sur un autre moteur ou un service d'analyse payant.
- Diffuser un média non analysé, même temporairement.

## 5. Tests à prévoir (phase de mise en œuvre)

- Sonde : écart disque / chargée, ping du socket en échec, DNS indisponible, version officielle supérieure.
- Alertes : déclenchement aux seuils 24 / 36 / 44 h, aucune alerte en dessous ; refus maintenu à 48 h.
- Quarantaine : média en attente jamais servi, jamais copié en stockage sain, quotas respectés.
- Reprise : reprise unique et ordonnée, idempotente (deux workers), auditée ; aucun verdict modifié.
- Tableau de bord : isolation entre établissements, aucune donnée personnelle, lecture seule.
