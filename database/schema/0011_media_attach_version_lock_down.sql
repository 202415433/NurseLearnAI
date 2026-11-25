-- =============================================================================
-- Retour arrière de la migration 0011 : corps d'origine (0010) des fonctions de rattachement.
-- Aucune donnée touchée. Le risque E1-1 redevient ouvert.
-- =============================================================================
CREATE OR REPLACE FUNCTION nl_media_attach(p_lesson_version uuid, p_media uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_actor uuid := nl_actor();
  v_state text;
BEGIN
  SELECT state INTO v_state FROM media_assets WHERE id = p_media AND deleted_at IS NULL AND purged_at IS NULL;
  IF v_state IS NULL THEN
    RAISE EXCEPTION 'Média introuvable' USING ERRCODE = 'no_data_found', HINT = 'nl:not_found';
  END IF;
  -- Seuls les médias reçus et en cours ou au terme d'une analyse réussie sont rattachables à un
  -- brouillon ; la soumission, l'approbation et la publication exigent ensuite l'état `clean` (0007).
  IF v_state NOT IN ('quarantined', 'scanning', 'clean') THEN
    RAISE EXCEPTION 'Média non rattachable (%)', v_state USING ERRCODE = 'check_violation', HINT = 'nl:media_not_clean';
  END IF;
  IF EXISTS (SELECT 1 FROM lesson_version_media WHERE lesson_version_id = p_lesson_version AND media_id = p_media) THEN
    -- Déjà rattaché : les contrôles de droits s'appliquent quand même (aucune information gratuite).
    IF NOT nl_user_has_permission(v_actor, 'content:create',
                                  (SELECT nl_lesson_org(lesson_id) FROM lesson_versions WHERE id = p_lesson_version)) THEN
      RAISE EXCEPTION 'Rattachement refusé : content:create requis dans cette portée'
        USING ERRCODE = 'insufficient_privilege', HINT = 'nl:forbidden';
    END IF;
    RETURN false;
  END IF;
  -- Le déclencheur 0007 vérifie : brouillon, content:create dans la portée, même établissement,
  -- média ni supprimé, ni infecté, ni révoqué ; il pose attached_by et attached_at.
  INSERT INTO lesson_version_media (lesson_version_id, media_id, attached_by) VALUES (p_lesson_version, p_media, v_actor);
  RETURN true;
END $$;

-- Renvoie vrai si un rattachement a été retiré ; le déclencheur 0007 refuse toute version non brouillon.
CREATE OR REPLACE FUNCTION nl_media_detach(p_lesson_version uuid, p_media uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_actor uuid := nl_actor();
  v_n     integer;
BEGIN
  IF NOT nl_user_has_permission(v_actor, 'content:create',
                                (SELECT nl_lesson_org(lesson_id) FROM lesson_versions WHERE id = p_lesson_version)) THEN
    RAISE EXCEPTION 'Détachement refusé : content:create requis dans cette portée'
      USING ERRCODE = 'insufficient_privilege', HINT = 'nl:forbidden';
  END IF;
  DELETE FROM lesson_version_media WHERE lesson_version_id = p_lesson_version AND media_id = p_media;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n > 0;
END $$;

REVOKE ALL ON FUNCTION nl_media_attach(uuid, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION nl_media_detach(uuid, uuid) FROM PUBLIC;
SELECT nl_enforce_ownership();
