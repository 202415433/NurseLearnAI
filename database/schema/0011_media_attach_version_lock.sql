-- =============================================================================
-- Migration 0011 — Correction E1-1 : verrou de la version de leçon dans les fonctions de
-- rattachement et de détachement des médias (2.2.4, sous-lot A). Additive et réversible.
--
-- Risque corrigé : `nl_media_attach` / `nl_media_detach` (0010) lisaient l'état de la version sans
-- la verrouiller ; la clé étrangère de `lesson_version_media` ne prend qu'un verrou KEY SHARE, qui ne
-- bloque PAS la mise à jour de `status` (FOR NO KEY UPDATE). Un appel direct avec les identifiants de
-- l'API, concurrent d'une soumission, pouvait donc rattacher un média à une version en cours de gel.
--
-- Correction : chaque fonction commence par `SELECT … FOR NO KEY UPDATE` sur la version de leçon,
-- le même verrou que celui d'une transition (UPDATE de status). Ordre d'acquisition unique, identique à
-- la soumission : VERSION DE LEÇON → MÉDIA (FOR SHARE du déclencheur 0007). Le gel et le rattachement
-- sont donc sérialisés : soit le rattachement est validé avant la soumission (la soumission revérifie
-- alors l'état `clean`, 0007), soit il attend et lit la version gelée (refus `not_draft`).
-- Le verrou FOR NO KEY UPDATE ne bloque pas les clés étrangères (progression, historique) qui ne
-- prennent que KEY SHARE. Sémantique, droits et codes d'erreur de 0010 inchangés.
-- =============================================================================

CREATE OR REPLACE FUNCTION nl_media_attach(p_lesson_version uuid, p_media uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_actor uuid := nl_actor();
  v_state text;
BEGIN
  -- E1-1 : verrou de la version d'abord (ordre version → média), relu à jour après attente.
  PERFORM 1 FROM lesson_versions WHERE id = p_lesson_version FOR NO KEY UPDATE;
  SELECT state INTO v_state FROM media_assets WHERE id = p_media AND deleted_at IS NULL AND purged_at IS NULL;
  IF v_state IS NULL THEN
    RAISE EXCEPTION 'Média introuvable' USING ERRCODE = 'no_data_found', HINT = 'nl:not_found';
  END IF;
  IF v_state NOT IN ('quarantined', 'scanning', 'clean') THEN
    RAISE EXCEPTION 'Média non rattachable (%)', v_state USING ERRCODE = 'check_violation', HINT = 'nl:media_not_clean';
  END IF;
  IF EXISTS (SELECT 1 FROM lesson_version_media WHERE lesson_version_id = p_lesson_version AND media_id = p_media) THEN
    IF NOT nl_user_has_permission(v_actor, 'content:create',
                                  (SELECT nl_lesson_org(lesson_id) FROM lesson_versions WHERE id = p_lesson_version)) THEN
      RAISE EXCEPTION 'Rattachement refusé : content:create requis dans cette portée'
        USING ERRCODE = 'insufficient_privilege', HINT = 'nl:forbidden';
    END IF;
    RETURN false;
  END IF;
  -- Le déclencheur 0007 revérifie (sous le verrou) : brouillon, droits, établissement, état du média.
  INSERT INTO lesson_version_media (lesson_version_id, media_id, attached_by) VALUES (p_lesson_version, p_media, v_actor);
  RETURN true;
END $$;

CREATE OR REPLACE FUNCTION nl_media_detach(p_lesson_version uuid, p_media uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_actor uuid := nl_actor();
  v_n     integer;
BEGIN
  -- E1-1 : même verrou, même ordre ; le déclencheur 0007 lit ensuite l'état gelé à jour.
  PERFORM 1 FROM lesson_versions WHERE id = p_lesson_version FOR NO KEY UPDATE;
  IF NOT nl_user_has_permission(v_actor, 'content:create',
                                (SELECT nl_lesson_org(lesson_id) FROM lesson_versions WHERE id = p_lesson_version)) THEN
    RAISE EXCEPTION 'Détachement refusé : content:create requis dans cette portée'
      USING ERRCODE = 'insufficient_privilege', HINT = 'nl:forbidden';
  END IF;
  DELETE FROM lesson_version_media WHERE lesson_version_id = p_lesson_version AND media_id = p_media;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n > 0;
END $$;

-- Privilèges inchangés (CREATE OR REPLACE les conserve) ; propriétaire nl_owner (D14).
REVOKE ALL ON FUNCTION nl_media_attach(uuid, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION nl_media_detach(uuid, uuid) FROM PUBLIC;
SELECT nl_enforce_ownership();
