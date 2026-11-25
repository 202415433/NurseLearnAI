-- =============================================================================
-- Retour arrière de la migration 0012 (inscriptions et parcours apprenant).
-- REFUSÉ dès qu'une donnée créée sous 0012 existe (journal des transitions, retraits d'édition,
-- règles d'admissibilité, progression horodatée, états ou doublons inconnus de 0005/0006) :
-- l'historique pédagogique n'est jamais détruit par un retour arrière.
-- =============================================================================
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM enrollment_status_events) OR EXISTS (SELECT 1 FROM program_release_retractions)
     OR EXISTS (SELECT 1 FROM program_enrollment_policies)
     OR EXISTS (SELECT 1 FROM student_progress WHERE first_viewed_at IS NOT NULL)
     OR EXISTS (SELECT 1 FROM enrollments WHERE status NOT IN ('active', 'completed', 'withdrawn'))
     OR EXISTS (SELECT 1 FROM enrollments GROUP BY user_id, program_id HAVING count(*) > 1) THEN
    RAISE EXCEPTION 'Retour arrière 0012 refusé : des inscriptions ou progressions créées sous 0012 existent';
  END IF;
END $$;

DROP FUNCTION IF EXISTS nl_program_set_enrollment_policy(uuid, boolean);
DROP FUNCTION IF EXISTS nl_release_retract(uuid, text);
DROP FUNCTION IF EXISTS nl_learning_record(uuid, uuid, text, text, uuid);
DROP FUNCTION IF EXISTS nl_enrollment_transition(uuid, text, text);
DROP FUNCTION IF EXISTS nl_enroll(uuid, uuid, uuid, boolean);
DROP FUNCTION IF EXISTS nl_learning_access(uuid, uuid, uuid);

-- Progression : unicité 0001 par utilisateur.
ALTER TABLE student_progress DROP CONSTRAINT IF EXISTS ck_student_progress_first_view;
DROP INDEX IF EXISTS ux_progress_program;
DROP INDEX IF EXISTS ux_progress_module;
DROP INDEX IF EXISTS ux_progress_lesson;
CREATE UNIQUE INDEX ux_progress_program ON student_progress (user_id, program_id) WHERE program_id IS NOT NULL;
CREATE UNIQUE INDEX ux_progress_module  ON student_progress (user_id, module_id)  WHERE module_id  IS NOT NULL;
CREATE UNIQUE INDEX ux_progress_lesson  ON student_progress (user_id, lesson_id)  WHERE lesson_id  IS NOT NULL;
ALTER TABLE student_progress DROP COLUMN IF EXISTS first_viewed_at;

-- Journal et tables propres à 0012.
DROP TRIGGER IF EXISTS trg_enrollments_journal ON enrollments;
DROP FUNCTION IF EXISTS nl_enrollment_journal();
DROP TABLE IF EXISTS enrollment_status_events;
DROP TABLE IF EXISTS program_release_retractions;
DROP TABLE IF EXISTS program_enrollment_policies;
DROP FUNCTION IF EXISTS nl_guard_privileged_origin();

-- Garde des inscriptions : corps d'origine (0006).
CREATE OR REPLACE FUNCTION nl_enrollment_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  v_prog_org uuid;
  v_status   text;
  v_new_no   integer;
  v_old_no   integer;
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Inscription non supprimable : retirer l''inscription (status = withdrawn)'
      USING ERRCODE = 'insufficient_privilege';
  END IF;
  SELECT organization_id INTO v_prog_org FROM programs WHERE id = NEW.program_id;

  IF TG_OP = 'INSERT' THEN
    IF NEW.status <> 'active' OR NEW.completed_at IS NOT NULL OR NEW.withdrawn_at IS NOT NULL THEN
      RAISE EXCEPTION 'Une inscription naît active' USING ERRCODE = 'check_violation';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = NEW.user_id AND status = 'active' AND deleted_at IS NULL) THEN
      RAISE EXCEPTION 'Inscription réservée à un compte actif' USING ERRCODE = 'check_violation';
    END IF;
    SELECT status INTO v_status FROM program_releases WHERE id = NEW.release_id;
    IF v_status <> 'published' THEN
      RAISE EXCEPTION 'Inscription possible seulement à l''édition publiée (édition « % »)', v_status
        USING ERRCODE = 'check_violation';
    END IF;
  ELSE
    IF NEW.user_id <> OLD.user_id OR NEW.program_id <> OLD.program_id OR NEW.enrolled_at <> OLD.enrolled_at
       OR NEW.organization_id IS DISTINCT FROM OLD.organization_id THEN
      RAISE EXCEPTION 'Titulaire, programme, établissement et date d''une inscription non modifiables'
        USING ERRCODE = 'check_violation';
    END IF;
    IF NEW.release_id <> OLD.release_id THEN
      SELECT status, release_no INTO v_status, v_new_no FROM program_releases WHERE id = NEW.release_id;
      SELECT release_no INTO v_old_no FROM program_releases WHERE id = OLD.release_id;
      IF v_status <> 'published' OR v_new_no <= v_old_no THEN
        RAISE EXCEPTION 'Changement d''édition : seulement vers une édition publiée plus récente'
          USING ERRCODE = 'check_violation';
      END IF;
    END IF;
    IF NEW.status <> OLD.status AND (OLD.status, NEW.status) NOT IN
         (('active','completed'), ('active','withdrawn'), ('withdrawn','active')) THEN
      RAISE EXCEPTION 'Transition d''inscription interdite : % → %', OLD.status, NEW.status
        USING ERRCODE = 'check_violation';
    END IF;
    IF OLD.status = 'withdrawn' AND NEW.status = 'active' THEN
      NEW.withdrawn_at := NULL;
    END IF;
  END IF;

  -- Isolation des établissements.
  IF v_prog_org IS NOT NULL AND NEW.organization_id IS DISTINCT FROM v_prog_org THEN
    RAISE EXCEPTION 'Programme d''établissement : inscription rattachée à cet établissement seulement'
      USING ERRCODE = 'check_violation';
  END IF;
  IF NEW.organization_id IS NOT NULL
     AND NEW.organization_id NOT IN (SELECT nl_user_organizations(NEW.user_id)) THEN
    RAISE EXCEPTION 'L''étudiant n''appartient pas à l''établissement %', NEW.organization_id
      USING ERRCODE = 'check_violation';
  END IF;
  IF NEW.cohort_id IS NOT NULL AND NOT EXISTS (
       SELECT 1 FROM cohorts c JOIN cohort_members cm ON cm.cohort_id = c.id
       WHERE c.id = NEW.cohort_id AND c.organization_id = NEW.organization_id AND cm.user_id = NEW.user_id) THEN
    RAISE EXCEPTION 'Cohorte hors de l''établissement ou sans l''étudiant' USING ERRCODE = 'check_violation';
  END IF;
  IF NEW.last_lesson_id IS NOT NULL
     AND (TG_OP = 'INSERT' OR NEW.last_lesson_id IS DISTINCT FROM OLD.last_lesson_id OR NEW.release_id <> OLD.release_id)
     AND NOT EXISTS (SELECT 1 FROM nl_release_lessons(NEW.release_id) x WHERE x.lesson_id = NEW.last_lesson_id) THEN
    RAISE EXCEPTION 'Point de reprise hors de l''édition suivie' USING ERRCODE = 'check_violation',
      HINT = 'nl:incoherent_resume_point';
  END IF;
  RETURN NEW;
END $$;

DROP FUNCTION IF EXISTS nl_enrollment_completion(uuid, uuid);
DROP FUNCTION IF EXISTS nl_release_is_retracted(uuid);
DROP FUNCTION IF EXISTS nl_enrollment_jurisdiction_ok(uuid, uuid, uuid);
DROP FUNCTION IF EXISTS nl_jurisdiction_within(uuid, uuid);
DROP FUNCTION IF EXISTS nl_user_is_active_member(uuid, uuid);

-- Inscriptions : contraintes et colonnes d'origine (mêmes noms qu'en 0005).
DROP INDEX IF EXISTS ix_enrollments_user;
DROP INDEX IF EXISTS ux_enrollments_live;
ALTER TABLE enrollments
  DROP CONSTRAINT IF EXISTS ck_enrollments_status, DROP CONSTRAINT IF EXISTS ck_enrollments_completed,
  DROP CONSTRAINT IF EXISTS ck_enrollments_withdrawn, DROP CONSTRAINT IF EXISTS ck_enrollments_suspended,
  DROP CONSTRAINT IF EXISTS ck_enrollments_revoked, DROP CONSTRAINT IF EXISTS ck_enrollments_activated,
  DROP CONSTRAINT IF EXISTS ck_enrollments_pending;
ALTER TABLE enrollments
  DROP COLUMN IF EXISTS revoked_by, DROP COLUMN IF EXISTS revoked_at, DROP COLUMN IF EXISTS suspended_at,
  DROP COLUMN IF EXISTS activated_at, DROP COLUMN IF EXISTS enrolled_by, DROP COLUMN IF EXISTS origin,
  DROP COLUMN IF EXISTS jurisdiction_id;
ALTER TABLE enrollments
  ADD CONSTRAINT enrollments_status_check CHECK (status IN ('active','completed','withdrawn')),
  ADD CONSTRAINT enrollments_check1 CHECK ((status = 'completed') = (completed_at IS NOT NULL)),
  ADD CONSTRAINT enrollments_check2 CHECK ((status = 'withdrawn') = (withdrawn_at IS NOT NULL)),
  ADD CONSTRAINT enrollments_user_id_program_id_key UNIQUE (user_id, program_id);

SELECT nl_enforce_ownership();
