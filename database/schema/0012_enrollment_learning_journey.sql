-- =============================================================================
-- Migration 0012 — Inscriptions pédagogiques et parcours apprenant (2.2.4, sous-lot A).
-- Additive ; le retour arrière REFUSE de détruire des données créées sous 0012.
--
-- Réutilise les entités existantes (aucune table redondante) :
--   * enrollments (0005) : étendue — états pending / suspended / revoked, origine, juridiction dérivée,
--     acteurs et dates ; une seule inscription VIVANTE par apprenant et programme ;
--   * learning_events (0005/0006) : historique d'apprentissage, inchangé ;
--   * student_progress (0001/0005/0006) : première consultation ; unicité par INSCRIPTION.
-- Nouvelles tables (concepts absents du modèle) :
--   * program_release_retractions : retrait d'une édition POUR RAISON DE SÉCURITÉ (≠ archivage) ;
--   * program_enrollment_policies : règle d'admissibilité juridictionnelle optionnelle par programme ;
--   * enrollment_status_events : journal en ajout seul des transitions (motif conservé hors audit).
-- Écritures : uniquement par des fonctions SECURITY DEFINER (acteur obligatoire, verrous, idempotence) ;
-- l'API (nl_api) ne reçoit AUCUN droit d'écriture sur ces tables.
-- Autorisation pédagogique UNIQUE : nl_learning_access (lecture seule), partagée par l'API, les
-- fonctions de progression et le service de diffusion des médias.
-- Ordre des verrous : inscription → version de leçon → média.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Outils : appartenance active, juridictions
-- -----------------------------------------------------------------------------
-- Appartenance ACTIVE : compte actif, établissement actif et non supprimé, rôle ou cohorte.
CREATE OR REPLACE FUNCTION nl_user_is_active_member(p_user uuid, p_org uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  SELECT EXISTS (
    SELECT 1 FROM users u, organizations o
     WHERE u.id = p_user AND u.status = 'active' AND u.deleted_at IS NULL
       AND o.id = p_org AND o.is_active AND o.deleted_at IS NULL
       AND p_org IN (SELECT nl_user_organizations(p_user)))
$$;

-- p_child est-elle p_ancestor ou l'une de ses subdivisions (province d'un pays, etc.) ?
CREATE OR REPLACE FUNCTION nl_jurisdiction_within(p_child uuid, p_ancestor uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  WITH RECURSIVE up(id, depth) AS (
    SELECT p_child, 0 WHERE p_child IS NOT NULL
    UNION ALL
    SELECT j.parent_id, up.depth + 1 FROM jurisdictions j JOIN up ON j.id = up.id
     WHERE j.parent_id IS NOT NULL AND up.depth < 16)
  SELECT p_ancestor IS NOT NULL AND EXISTS (SELECT 1 FROM up WHERE id = p_ancestor)
$$;

-- -----------------------------------------------------------------------------
-- 2. Règle d'admissibilité juridictionnelle (optionnelle, par programme)
-- -----------------------------------------------------------------------------
CREATE TABLE program_enrollment_policies (
  program_id              uuid PRIMARY KEY REFERENCES programs(id) ON DELETE CASCADE,
  jurisdiction_restricted boolean NOT NULL DEFAULT false,
  updated_by              uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  updated_at              timestamptz NOT NULL DEFAULT now()
);
CREATE TRIGGER trg_program_enrollment_policies_updated_at BEFORE UPDATE ON program_enrollment_policies
  FOR EACH ROW EXECUTE FUNCTION nl_set_updated_at();
COMMENT ON TABLE program_enrollment_policies IS
  'Admissibilité : si jurisdiction_restricted, l''apprenant (profil) ou l''établissement inscripteur doit relever de la juridiction du programme';

-- Vrai si la règle du programme (si elle existe) admet l'apprenant, éventuellement via son établissement.
CREATE OR REPLACE FUNCTION nl_enrollment_jurisdiction_ok(p_program uuid, p_user uuid, p_org uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  SELECT NOT coalesce((SELECT jurisdiction_restricted FROM program_enrollment_policies WHERE program_id = p_program), false)
      OR EXISTS (
        SELECT 1 FROM programs p JOIN professions pf ON pf.id = p.profession_id
         WHERE p.id = p_program
           AND (nl_jurisdiction_within((SELECT jurisdiction_id FROM profiles WHERE user_id = p_user), pf.jurisdiction_id)
                OR (p_org IS NOT NULL
                    AND nl_jurisdiction_within((SELECT jurisdiction_id FROM organizations WHERE id = p_org), pf.jurisdiction_id))))
$$;

-- -----------------------------------------------------------------------------
-- 3. Retrait d'une édition pour raison de sécurité (ajout seul, prime sur l'accès conservé)
-- -----------------------------------------------------------------------------
CREATE TABLE program_release_retractions (
  release_id       uuid PRIMARY KEY REFERENCES program_releases(id) ON DELETE RESTRICT,
  reason           text NOT NULL CHECK (length(btrim(reason)) BETWEEN 5 AND 1000),
  retracted_by     uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  organization_id  uuid REFERENCES organizations(id) ON DELETE RESTRICT,
  retracted_at     timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE program_release_retractions IS
  'Édition retirée pour raison de sécurité : plus aucun accès ni progression, même pour les inscrits (≠ archivage par une nouvelle édition)';

CREATE OR REPLACE FUNCTION nl_release_is_retracted(p_release uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  SELECT EXISTS (SELECT 1 FROM program_release_retractions WHERE release_id = p_release)
$$;

-- -----------------------------------------------------------------------------
-- 4. Inscriptions : colonnes, états, unicité des inscriptions vivantes
-- -----------------------------------------------------------------------------
ALTER TABLE enrollments
  ADD COLUMN jurisdiction_id uuid REFERENCES jurisdictions(id) ON DELETE RESTRICT,
  ADD COLUMN origin          text CHECK (origin IN ('self', 'organization', 'platform')),
  ADD COLUMN enrolled_by     uuid REFERENCES users(id) ON DELETE RESTRICT,
  ADD COLUMN activated_at    timestamptz,
  ADD COLUMN suspended_at    timestamptz,
  ADD COLUMN revoked_at      timestamptz,
  ADD COLUMN revoked_by      uuid REFERENCES users(id) ON DELETE RESTRICT;

-- Inscriptions antérieures : juridiction du métier du programme, origine « plateforme » (exploitation),
-- activées à leur date d'inscription. Garde suspendue le temps de ce rattrapage (migration seulement).
ALTER TABLE enrollments DISABLE TRIGGER trg_enrollments_guard;
UPDATE enrollments e SET jurisdiction_id = pf.jurisdiction_id, origin = 'platform',
       activated_at = CASE WHEN e.status = 'active' THEN e.enrolled_at END
  FROM programs p JOIN professions pf ON pf.id = p.profession_id
 WHERE p.id = e.program_id;
ALTER TABLE enrollments ENABLE TRIGGER trg_enrollments_guard;
ALTER TABLE enrollments ALTER COLUMN jurisdiction_id SET NOT NULL, ALTER COLUMN origin SET NOT NULL;

ALTER TABLE enrollments DROP CONSTRAINT enrollments_status_check;
ALTER TABLE enrollments DROP CONSTRAINT enrollments_check1;  -- (status = completed) = (completed_at non nul)
ALTER TABLE enrollments DROP CONSTRAINT enrollments_check2;  -- (status = withdrawn) = (withdrawn_at non nul)
ALTER TABLE enrollments DROP CONSTRAINT enrollments_user_id_program_id_key;
ALTER TABLE enrollments
  ADD CONSTRAINT ck_enrollments_status
    CHECK (status IN ('pending', 'active', 'suspended', 'completed', 'revoked', 'withdrawn')),
  -- Les dates restent après une révocation (historique) ; chaque état exige la sienne.
  ADD CONSTRAINT ck_enrollments_completed CHECK (status <> 'completed' OR completed_at IS NOT NULL),
  ADD CONSTRAINT ck_enrollments_withdrawn CHECK (status <> 'withdrawn' OR withdrawn_at IS NOT NULL),
  ADD CONSTRAINT ck_enrollments_suspended CHECK (status <> 'suspended' OR suspended_at IS NOT NULL),
  ADD CONSTRAINT ck_enrollments_revoked CHECK (status <> 'revoked' OR revoked_at IS NOT NULL),
  ADD CONSTRAINT ck_enrollments_activated CHECK (status <> 'active' OR activated_at IS NOT NULL),
  ADD CONSTRAINT ck_enrollments_pending CHECK (status <> 'pending' OR activated_at IS NULL);
-- Une seule inscription VIVANTE par apprenant et programme (aucun doublon actif, même concurrent).
CREATE UNIQUE INDEX ux_enrollments_live ON enrollments (user_id, program_id)
  WHERE status IN ('pending', 'active', 'suspended', 'withdrawn');
CREATE INDEX ix_enrollments_user ON enrollments (user_id, status);

COMMENT ON COLUMN enrollments.origin IS
  'self : l''apprenant (programme public gratuit) ; organization : responsable de l''établissement ; platform : administration ou exploitation';
COMMENT ON COLUMN enrollments.jurisdiction_id IS 'Juridiction du métier du programme, dérivée par la garde (jamais fournie par le client)';

-- Leçons distinctes de l'édition et leçons terminées par l'inscription (calcul serveur).
CREATE OR REPLACE FUNCTION nl_enrollment_completion(p_enrollment uuid, p_module uuid DEFAULT NULL)
RETURNS TABLE (total integer, done integer)
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  WITH e AS (SELECT * FROM enrollments WHERE id = p_enrollment),
       l AS (SELECT DISTINCT x.lesson_id FROM e, nl_release_lessons(e.release_id) x
              WHERE p_module IS NULL OR x.module_id = p_module)
  SELECT (SELECT count(*) FROM l)::integer,
         (SELECT count(*) FROM student_progress sp
           WHERE sp.enrollment_id = p_enrollment AND sp.status = 'completed'
             AND sp.lesson_id IN (SELECT lesson_id FROM l))::integer
$$;

-- -----------------------------------------------------------------------------
-- 5. Garde des inscriptions (remplace celle de 0006 ; corps d'origine restauré au retour arrière)
-- -----------------------------------------------------------------------------
-- Sans acteur déclaré (nl.actor_id), seule une session privilégiée (exploitation / migration) écrit ;
-- les connexions applicatives n'ont de toute façon aucun droit d'écriture sur la table.
CREATE OR REPLACE FUNCTION nl_enrollment_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  v_actor    uuid := nullif(current_setting('nl.actor_id', true), '')::uuid;
  v_reason   text := btrim(coalesce(current_setting('nl.decision_comment', true), ''));
  v_prog     programs%ROWTYPE;
  v_jur      uuid;
  v_status   text;
  v_new_no   integer;
  v_old_no   integer;
  v_total    integer;
  v_done     integer;
  v_scope    uuid;
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Inscription non supprimable : la révoquer (status = revoked)'
      USING ERRCODE = 'insufficient_privilege', HINT = 'nl:immutable';
  END IF;
  IF v_actor IS NULL AND NOT nl_is_privileged_session() THEN
    RAISE EXCEPTION 'Inscription : acteur déclaré obligatoire (nl.actor_id)'
      USING ERRCODE = 'insufficient_privilege', HINT = 'nl:forbidden';
  END IF;
  SELECT * INTO v_prog FROM programs WHERE id = NEW.program_id;
  SELECT jurisdiction_id INTO v_jur FROM professions WHERE id = v_prog.profession_id;

  IF TG_OP = 'INSERT' THEN
    IF NEW.status NOT IN ('pending', 'active') OR num_nonnulls(NEW.completed_at, NEW.withdrawn_at, NEW.suspended_at,
                                                               NEW.revoked_at, NEW.revoked_by) > 0 THEN
      RAISE EXCEPTION 'Une inscription naît active ou en attente' USING ERRCODE = 'check_violation',
        HINT = 'nl:transition_forbidden';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM users WHERE id = NEW.user_id AND status = 'active' AND deleted_at IS NULL) THEN
      RAISE EXCEPTION 'Inscription réservée à un compte actif' USING ERRCODE = 'check_violation', HINT = 'nl:account_inactive';
    END IF;
    SELECT status INTO v_status FROM program_releases WHERE id = NEW.release_id;
    IF v_status <> 'published' THEN
      RAISE EXCEPTION 'Inscription possible seulement à l''édition publiée (édition « % »)', v_status
        USING ERRCODE = 'check_violation', HINT = 'nl:not_available';
    END IF;
    IF nl_release_is_retracted(NEW.release_id) THEN
      RAISE EXCEPTION 'Édition retirée pour raison de sécurité' USING ERRCODE = 'check_violation', HINT = 'nl:retracted';
    END IF;
    NEW.jurisdiction_id := v_jur;                           -- dérivée, jamais fournie
    NEW.activated_at := CASE WHEN NEW.status = 'active' THEN now() END;
    IF v_actor IS NULL THEN                                 -- exploitation (session privilégiée)
      NEW.origin := coalesce(NEW.origin, 'platform');
    ELSE
      NEW.enrolled_by := v_actor;
      NEW.origin := coalesce(NEW.origin, CASE WHEN v_actor = NEW.user_id THEN 'self'
                                              WHEN NEW.organization_id IS NOT NULL THEN 'organization'
                                              ELSE 'platform' END);
      IF NEW.origin = 'self' THEN
        -- Auto-inscription : soi-même, programme PUBLIC et GRATUIT, sans établissement.
        IF v_actor <> NEW.user_id OR v_prog.organization_id IS NOT NULL OR NEW.organization_id IS NOT NULL THEN
          RAISE EXCEPTION 'Auto-inscription réservée aux programmes publics' USING ERRCODE = 'insufficient_privilege',
            HINT = 'nl:private_program';
        END IF;
        IF v_prog.access_tier <> 'free' THEN
          RAISE EXCEPTION 'Programme sur abonnement : inscription indisponible' USING ERRCODE = 'check_violation',
            HINT = 'nl:premium';
        END IF;
        IF NOT nl_user_has_permission(v_actor, 'learning:participate', NULL) THEN
          RAISE EXCEPTION 'Compte non autorisé à suivre des formations' USING ERRCODE = 'insufficient_privilege',
            HINT = 'nl:forbidden';
        END IF;
      ELSIF NEW.origin = 'organization' THEN
        IF NEW.organization_id IS NULL OR v_actor = NEW.user_id
           OR NOT nl_user_has_permission(v_actor, 'cohort:manage', NEW.organization_id) THEN
          RAISE EXCEPTION 'Inscription d''établissement réservée à ses responsables (cohort:manage)'
            USING ERRCODE = 'insufficient_privilege', HINT = 'nl:forbidden';
        END IF;
        IF v_prog.organization_id IS NULL AND v_prog.access_tier <> 'free' THEN
          RAISE EXCEPTION 'Programme sur abonnement : inscription indisponible' USING ERRCODE = 'check_violation',
            HINT = 'nl:premium';
        END IF;
        IF NOT nl_user_is_active_member(NEW.user_id, NEW.organization_id) THEN
          RAISE EXCEPTION 'L''étudiant n''appartient pas à l''établissement %', NEW.organization_id
            USING ERRCODE = 'check_violation', HINT = 'nl:not_member';
        END IF;
      ELSE                                                  -- platform
        IF v_actor = NEW.user_id OR NOT nl_user_has_permission(v_actor, 'cohort:manage', NULL) THEN
          RAISE EXCEPTION 'Inscription par la plateforme réservée à l''administration'
            USING ERRCODE = 'insufficient_privilege', HINT = 'nl:forbidden';
        END IF;
      END IF;
      IF NOT nl_enrollment_jurisdiction_ok(NEW.program_id, NEW.user_id, NEW.organization_id) THEN
        RAISE EXCEPTION 'Programme réservé à sa juridiction' USING ERRCODE = 'check_violation', HINT = 'nl:jurisdiction';
      END IF;
    END IF;
  ELSE
    IF NEW.user_id <> OLD.user_id OR NEW.program_id <> OLD.program_id OR NEW.enrolled_at <> OLD.enrolled_at
       OR NEW.organization_id IS DISTINCT FROM OLD.organization_id OR NEW.origin <> OLD.origin
       OR NEW.enrolled_by IS DISTINCT FROM OLD.enrolled_by OR NEW.jurisdiction_id <> OLD.jurisdiction_id
       OR NEW.cohort_id IS DISTINCT FROM OLD.cohort_id THEN
      RAISE EXCEPTION 'Titulaire, programme, établissement et date d''une inscription non modifiables'
        USING ERRCODE = 'check_violation', HINT = 'nl:immutable';
    END IF;
    IF NEW.release_id <> OLD.release_id THEN
      -- Aucune bascule silencieuse : opération d'exploitation explicite, vers une édition plus récente.
      IF v_actor IS NOT NULL THEN
        RAISE EXCEPTION 'Changement d''édition : opération explicite d''exploitation' USING ERRCODE = 'insufficient_privilege',
          HINT = 'nl:forbidden';
      END IF;
      SELECT status, release_no INTO v_status, v_new_no FROM program_releases WHERE id = NEW.release_id;
      SELECT release_no INTO v_old_no FROM program_releases WHERE id = OLD.release_id;
      IF v_status <> 'published' OR v_new_no <= v_old_no OR nl_release_is_retracted(NEW.release_id) THEN
        RAISE EXCEPTION 'Changement d''édition : seulement vers une édition publiée plus récente'
          USING ERRCODE = 'check_violation', HINT = 'nl:transition_forbidden';
      END IF;
    END IF;
    IF NEW.status <> OLD.status THEN
      IF (OLD.status, NEW.status) NOT IN (
           ('pending', 'active'), ('pending', 'revoked'),
           ('active', 'suspended'), ('active', 'completed'), ('active', 'revoked'), ('active', 'withdrawn'),
           ('suspended', 'active'), ('suspended', 'revoked'),
           ('completed', 'revoked'),
           ('withdrawn', 'active'), ('withdrawn', 'revoked')) THEN
        RAISE EXCEPTION 'Transition d''inscription interdite : % → %', OLD.status, NEW.status
          USING ERRCODE = 'check_violation', HINT = 'nl:transition_forbidden';
      END IF;
      v_scope := NEW.organization_id;
      IF v_actor IS NOT NULL THEN
        IF NEW.status = 'completed' THEN
          -- Fin de formation : calculée par le serveur (toutes les leçons de l'édition consultées).
          SELECT total, done INTO v_total, v_done FROM nl_enrollment_completion(NEW.id);
          IF v_actor <> NEW.user_id OR v_total = 0 OR v_done < v_total THEN
            RAISE EXCEPTION 'Fin de formation : toutes les leçons de l''édition doivent être consultées'
              USING ERRCODE = 'check_violation', HINT = 'nl:not_completed';
          END IF;
        ELSIF NEW.status = 'withdrawn' OR (OLD.status = 'withdrawn' AND NEW.status = 'active') THEN
          IF v_actor <> NEW.user_id AND NOT nl_user_has_permission(v_actor, 'cohort:manage', v_scope) THEN
            RAISE EXCEPTION 'Retrait réservé au titulaire ou à un responsable' USING ERRCODE = 'insufficient_privilege',
              HINT = 'nl:forbidden';
          END IF;
        ELSE                                                -- activation, suspension, réactivation, révocation
          IF v_actor = NEW.user_id OR NOT nl_user_has_permission(v_actor, 'cohort:manage', v_scope) THEN
            RAISE EXCEPTION 'Gestion des inscriptions réservée aux responsables (cohort:manage)'
              USING ERRCODE = 'insufficient_privilege', HINT = 'nl:forbidden';
          END IF;
          IF NEW.status IN ('suspended', 'revoked') AND length(v_reason) NOT BETWEEN 5 AND 1000 THEN
            RAISE EXCEPTION 'Justification obligatoire (5 à 1000 caractères)' USING ERRCODE = 'check_violation',
              HINT = 'nl:reason_required';
          END IF;
        END IF;
      END IF;
      IF NEW.status = 'active' THEN
        -- (Ré)activation : mêmes conditions qu'à la création, revérifiées.
        IF NOT EXISTS (SELECT 1 FROM users WHERE id = NEW.user_id AND status = 'active' AND deleted_at IS NULL) THEN
          RAISE EXCEPTION 'Inscription réservée à un compte actif' USING ERRCODE = 'check_violation', HINT = 'nl:account_inactive';
        END IF;
        IF NEW.organization_id IS NOT NULL AND NOT nl_user_is_active_member(NEW.user_id, NEW.organization_id) THEN
          RAISE EXCEPTION 'L''étudiant n''appartient pas à l''établissement %', NEW.organization_id
            USING ERRCODE = 'check_violation', HINT = 'nl:not_member';
        END IF;
        IF nl_release_is_retracted(NEW.release_id) THEN
          RAISE EXCEPTION 'Édition retirée pour raison de sécurité' USING ERRCODE = 'check_violation', HINT = 'nl:retracted';
        END IF;
        NEW.activated_at := coalesce(NEW.activated_at, now());
        IF OLD.status = 'withdrawn' THEN
          NEW.withdrawn_at := NULL;
        END IF;
      ELSIF NEW.status = 'suspended' THEN
        NEW.suspended_at := now();
      ELSIF NEW.status = 'revoked' THEN
        NEW.revoked_at := now();
        NEW.revoked_by := v_actor;
      END IF;
    END IF;
  END IF;

  -- Isolation des établissements (création ; les transitions ne rouvrent jamais un accès sans revérification).
  IF v_prog.organization_id IS NOT NULL AND NEW.organization_id IS DISTINCT FROM v_prog.organization_id THEN
    RAISE EXCEPTION 'Programme d''établissement : inscription rattachée à cet établissement seulement'
      USING ERRCODE = 'check_violation', HINT = 'nl:organization_scope';
  END IF;
  IF TG_OP = 'INSERT' AND NEW.organization_id IS NOT NULL
     AND NEW.organization_id NOT IN (SELECT nl_user_organizations(NEW.user_id)) THEN
    RAISE EXCEPTION 'L''étudiant n''appartient pas à l''établissement %', NEW.organization_id
      USING ERRCODE = 'check_violation', HINT = 'nl:not_member';
  END IF;
  IF TG_OP = 'INSERT' AND NEW.cohort_id IS NOT NULL AND NOT EXISTS (
       SELECT 1 FROM cohorts c JOIN cohort_members cm ON cm.cohort_id = c.id
       WHERE c.id = NEW.cohort_id AND c.organization_id = NEW.organization_id AND cm.user_id = NEW.user_id) THEN
    RAISE EXCEPTION 'Cohorte hors de l''établissement ou sans l''étudiant' USING ERRCODE = 'check_violation',
      HINT = 'nl:organization_scope';
  END IF;
  IF NEW.last_lesson_id IS NOT NULL
     AND (TG_OP = 'INSERT' OR NEW.last_lesson_id IS DISTINCT FROM OLD.last_lesson_id OR NEW.release_id <> OLD.release_id)
     AND NOT EXISTS (SELECT 1 FROM nl_release_lessons(NEW.release_id) x WHERE x.lesson_id = NEW.last_lesson_id) THEN
    RAISE EXCEPTION 'Point de reprise hors de l''édition suivie' USING ERRCODE = 'check_violation',
      HINT = 'nl:incoherent_resume_point';
  END IF;
  RETURN NEW;
END $$;

-- -----------------------------------------------------------------------------
-- 6. Journal des transitions (ajout seul ; le motif n'entre jamais dans audit_logs)
-- -----------------------------------------------------------------------------
CREATE TABLE enrollment_status_events (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  enrollment_id    uuid NOT NULL REFERENCES enrollments(id) ON DELETE RESTRICT,
  from_status      text,
  to_status        text NOT NULL,
  reason           text CHECK (reason IS NULL OR length(btrim(reason)) BETWEEN 5 AND 1000),
  actor_user_id    uuid REFERENCES users(id) ON DELETE RESTRICT,     -- NULL : opération d'exploitation
  organization_id  uuid REFERENCES organizations(id) ON DELETE RESTRICT,
  created_at       timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX ix_enrollment_status_events_enrollment ON enrollment_status_events (enrollment_id, created_at);
CREATE INDEX ix_enrollment_status_events_org ON enrollment_status_events (organization_id, created_at)
  WHERE organization_id IS NOT NULL;

CREATE OR REPLACE FUNCTION nl_enrollment_journal() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_reason text := nullif(btrim(coalesce(current_setting('nl.decision_comment', true), '')), '');
BEGIN
  IF TG_OP = 'INSERT' OR NEW.status <> OLD.status THEN
    INSERT INTO enrollment_status_events (enrollment_id, from_status, to_status, reason, actor_user_id, organization_id)
    VALUES (NEW.id, CASE WHEN TG_OP = 'UPDATE' THEN OLD.status END, NEW.status,
            CASE WHEN length(v_reason) BETWEEN 5 AND 1000 THEN v_reason END,
            nullif(current_setting('nl.actor_id', true), '')::uuid, NEW.organization_id);
  END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER trg_enrollments_journal AFTER INSERT OR UPDATE OF status ON enrollments
  FOR EACH ROW EXECUTE FUNCTION nl_enrollment_journal();

-- Alimentation par les déclencheurs et fonctions du propriétaire seulement ; jamais modifié.
CREATE OR REPLACE FUNCTION nl_guard_privileged_origin() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NOT nl_is_privileged_session() THEN
    RAISE EXCEPTION '% est alimentée uniquement par des fonctions contrôlées', TG_TABLE_NAME
      USING ERRCODE = 'insufficient_privilege', HINT = 'nl:forbidden';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_enrollment_status_events_origin BEFORE INSERT ON enrollment_status_events
  FOR EACH ROW EXECUTE FUNCTION nl_guard_privileged_origin();
CREATE TRIGGER trg_enrollment_status_events_append_only BEFORE UPDATE OR DELETE ON enrollment_status_events
  FOR EACH ROW EXECUTE FUNCTION nl_forbid_modification();
CREATE TRIGGER trg_enrollment_status_events_no_truncate BEFORE TRUNCATE ON enrollment_status_events
  FOR EACH STATEMENT EXECUTE FUNCTION nl_forbid_modification();
CREATE TRIGGER trg_program_release_retractions_origin BEFORE INSERT ON program_release_retractions
  FOR EACH ROW EXECUTE FUNCTION nl_guard_privileged_origin();
CREATE TRIGGER trg_program_release_retractions_append_only BEFORE UPDATE OR DELETE ON program_release_retractions
  FOR EACH ROW EXECUTE FUNCTION nl_forbid_modification();
CREATE TRIGGER trg_program_release_retractions_no_truncate BEFORE TRUNCATE ON program_release_retractions
  FOR EACH STATEMENT EXECUTE FUNCTION nl_forbid_modification();
CREATE TRIGGER trg_program_enrollment_policies_origin BEFORE INSERT OR UPDATE ON program_enrollment_policies
  FOR EACH ROW EXECUTE FUNCTION nl_guard_privileged_origin();

-- -----------------------------------------------------------------------------
-- 7. Progression : première consultation, unicité par inscription
-- -----------------------------------------------------------------------------
ALTER TABLE student_progress ADD COLUMN first_viewed_at timestamptz;
-- L'unicité 0001 par utilisateur empêchait deux inscriptions (ou deux programmes partageant un module)
-- de suivre la même leçon : elle ne vaut plus que pour les lignes historiques sans inscription.
DROP INDEX ux_progress_program;
DROP INDEX ux_progress_module;
DROP INDEX ux_progress_lesson;
CREATE UNIQUE INDEX ux_progress_program ON student_progress (user_id, program_id)
  WHERE program_id IS NOT NULL AND enrollment_id IS NULL;
CREATE UNIQUE INDEX ux_progress_module ON student_progress (user_id, module_id)
  WHERE module_id IS NOT NULL AND enrollment_id IS NULL;
CREATE UNIQUE INDEX ux_progress_lesson ON student_progress (user_id, lesson_id)
  WHERE lesson_id IS NOT NULL AND enrollment_id IS NULL;
ALTER TABLE student_progress ADD CONSTRAINT ck_student_progress_first_view
  CHECK (first_viewed_at IS NULL OR first_viewed_at <= last_activity_at);

-- -----------------------------------------------------------------------------
-- 8. Autorisation pédagogique UNIQUE (lecture seule, SECURITY INVOKER)
-- -----------------------------------------------------------------------------
-- Appelée par l'API pédagogique, par nl_learning_record et par media-delivery (chaque requête, chaque
-- plage, chaque revérification de flux). La session elle-même est vérifiée par l'application.
-- Raisons : ok, account_inactive, not_enrolled, enrollment_<état>, role, membership, program_unavailable,
-- release_unavailable, retracted, jurisdiction, lesson_not_in_release, prerequisite.
CREATE OR REPLACE FUNCTION nl_learning_access(p_user uuid, p_release uuid, p_lesson_version uuid DEFAULT NULL)
RETURNS TABLE (allowed boolean, reason text, enrollment_id uuid, module_id uuid)
LANGUAGE plpgsql STABLE SET search_path = public, pg_temp AS $$
DECLARE
  e        enrollments%ROWTYPE;
  v_prog   programs%ROWTYPE;
  v_rel    text;
  v_module uuid;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM users WHERE id = p_user AND status = 'active' AND deleted_at IS NULL) THEN
    RETURN QUERY SELECT false, 'account_inactive'::text, NULL::uuid, NULL::uuid; RETURN;
  END IF;
  SELECT * INTO e FROM enrollments x WHERE x.user_id = p_user AND x.release_id = p_release
   ORDER BY (x.status IN ('active', 'completed')) DESC, x.enrolled_at DESC LIMIT 1;
  IF NOT FOUND THEN
    RETURN QUERY SELECT false, 'not_enrolled'::text, NULL::uuid, NULL::uuid; RETURN;
  END IF;
  IF e.status NOT IN ('active', 'completed') THEN
    RETURN QUERY SELECT false, 'enrollment_' || e.status, e.id, NULL::uuid; RETURN;
  END IF;
  IF NOT nl_user_has_permission(p_user, 'learning:participate', e.organization_id) THEN
    RETURN QUERY SELECT false, 'role'::text, e.id, NULL::uuid; RETURN;
  END IF;
  IF e.organization_id IS NOT NULL AND NOT nl_user_is_active_member(p_user, e.organization_id) THEN
    RETURN QUERY SELECT false, 'membership'::text, e.id, NULL::uuid; RETURN;
  END IF;
  SELECT * INTO v_prog FROM programs WHERE id = e.program_id;
  IF v_prog.status = 'draft' OR (v_prog.organization_id IS NOT NULL AND v_prog.organization_id IS DISTINCT FROM e.organization_id) THEN
    RETURN QUERY SELECT false, 'program_unavailable'::text, e.id, NULL::uuid; RETURN;
  END IF;
  SELECT status INTO v_rel FROM program_releases WHERE id = p_release;
  IF v_rel NOT IN ('published', 'archived') THEN
    RETURN QUERY SELECT false, 'release_unavailable'::text, e.id, NULL::uuid; RETURN;
  END IF;
  IF nl_release_is_retracted(p_release) THEN
    RETURN QUERY SELECT false, 'retracted'::text, e.id, NULL::uuid; RETURN;
  END IF;
  IF NOT nl_enrollment_jurisdiction_ok(e.program_id, p_user, e.organization_id) THEN
    RETURN QUERY SELECT false, 'jurisdiction'::text, e.id, NULL::uuid; RETURN;
  END IF;
  IF p_lesson_version IS NOT NULL THEN
    SELECT x.module_id INTO v_module FROM nl_release_lessons(p_release) x WHERE x.lesson_version_id = p_lesson_version LIMIT 1;
    IF v_module IS NULL THEN
      RETURN QUERY SELECT false, 'lesson_not_in_release'::text, e.id, NULL::uuid; RETURN;
    END IF;
    -- Prérequis figés de l'édition : chaque module prérequis doit être terminé par cette inscription.
    IF EXISTS (SELECT 1 FROM program_release_prerequisites pr
                WHERE pr.release_id = p_release AND pr.module_id = v_module
                  AND NOT EXISTS (SELECT 1 FROM student_progress sp
                                   WHERE sp.enrollment_id = e.id AND sp.module_id = pr.prerequisite_module_id
                                     AND sp.status = 'completed')) THEN
      RETURN QUERY SELECT false, 'prerequisite'::text, e.id, v_module; RETURN;
    END IF;
  END IF;
  RETURN QUERY SELECT true, 'ok'::text, e.id, v_module;
END $$;

-- -----------------------------------------------------------------------------
-- 9. Fonctions contrôlées (SECURITY DEFINER) : seules voies d'écriture de l'API
-- -----------------------------------------------------------------------------
-- 9.1 Inscription (idempotente) : édition publiée courante choisie par le serveur.
--     Renvoie l'inscription vivante existante (created = false) au lieu d'un doublon.
CREATE OR REPLACE FUNCTION nl_enroll(p_user uuid, p_program uuid, p_organization uuid, p_activate boolean)
RETURNS TABLE (enrollment_id uuid, created boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_actor   uuid := nl_actor();
  v_release uuid;
  v_id      uuid;
  v_existing enrollments%ROWTYPE;
BEGIN
  -- Droits vérifiés AVANT toute recherche (aucune information gratuite) ; la garde les revérifie.
  IF p_organization IS NULL AND v_actor <> p_user AND NOT nl_user_has_permission(v_actor, 'cohort:manage', NULL) THEN
    RAISE EXCEPTION 'Inscription d''un tiers réservée aux responsables' USING ERRCODE = 'insufficient_privilege', HINT = 'nl:forbidden';
  END IF;
  IF p_organization IS NOT NULL AND NOT nl_user_has_permission(v_actor, 'cohort:manage', p_organization) THEN
    RAISE EXCEPTION 'Inscription d''établissement réservée à ses responsables' USING ERRCODE = 'insufficient_privilege',
      HINT = 'nl:forbidden';
  END IF;
  IF v_actor = p_user AND NOT coalesce(p_activate, true) THEN
    RAISE EXCEPTION 'Auto-inscription : inscription active seulement' USING ERRCODE = 'check_violation', HINT = 'nl:invalid';
  END IF;
  SELECT r.id INTO v_release FROM program_releases r
   WHERE r.program_id = p_program AND r.status = 'published' AND NOT nl_release_is_retracted(r.id);
  IF v_release IS NULL THEN
    RAISE EXCEPTION 'Aucune édition publiée disponible' USING ERRCODE = 'no_data_found', HINT = 'nl:not_available';
  END IF;
  INSERT INTO enrollments (user_id, program_id, release_id, organization_id, status)
  VALUES (p_user, p_program, v_release, p_organization, CASE WHEN coalesce(p_activate, true) THEN 'active' ELSE 'pending' END)
  ON CONFLICT (user_id, program_id) WHERE status IN ('pending', 'active', 'suspended', 'withdrawn') DO NOTHING
  RETURNING id INTO v_id;
  IF v_id IS NOT NULL THEN
    RETURN QUERY SELECT v_id, true; RETURN;
  END IF;
  SELECT * INTO v_existing FROM enrollments x
   WHERE x.user_id = p_user AND x.program_id = p_program AND x.status IN ('pending', 'active', 'suspended', 'withdrawn');
  IF v_existing.organization_id IS DISTINCT FROM p_organization THEN
    RAISE EXCEPTION 'Une inscription en cours existe déjà pour ce programme' USING ERRCODE = 'unique_violation',
      HINT = 'nl:already_enrolled';
  END IF;
  RETURN QUERY SELECT v_existing.id, false;
END $$;

-- 9.2 Transitions administratives (activer, suspendre, réactiver, révoquer) ; idempotente.
CREATE OR REPLACE FUNCTION nl_enrollment_transition(p_enrollment uuid, p_to text, p_reason text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_actor uuid := nl_actor();
  e       enrollments%ROWTYPE;
BEGIN
  IF p_to NOT IN ('active', 'suspended', 'revoked') THEN
    RAISE EXCEPTION 'Transition non prise en charge : %', p_to USING ERRCODE = 'check_violation', HINT = 'nl:invalid';
  END IF;
  SELECT * INTO e FROM enrollments WHERE id = p_enrollment FOR UPDATE;
  IF NOT FOUND OR NOT nl_user_has_permission(v_actor, 'cohort:manage', e.organization_id) THEN
    RAISE EXCEPTION 'Inscription introuvable' USING ERRCODE = 'no_data_found', HINT = 'nl:not_found';
  END IF;
  IF e.status = p_to THEN
    RETURN e.status;                                       -- déjà dans l'état demandé : aucun effet
  END IF;
  PERFORM set_config('nl.decision_comment', coalesce(p_reason, ''), true);
  UPDATE enrollments SET status = p_to WHERE id = p_enrollment;
  RETURN p_to;
END $$;

-- 9.3 Progression d'une leçon (ouvrir, position, terminer) ; idempotente par client_event_id.
CREATE OR REPLACE FUNCTION nl_learning_record(p_enrollment uuid, p_lesson_version uuid, p_action text, p_block text,
                                              p_client_event uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_actor  uuid := nl_actor();
  e        enrollments%ROWTYPE;
  a        record;
  x        record;
  v_n      integer;
  v_pct    numeric(5, 2) := 0;
  v_blocks integer;
  v_pos    integer;
  v_total  integer;
  v_done   integer;
  v_now    timestamptz;
BEGIN
  IF p_action NOT IN ('open', 'position', 'complete') OR p_client_event IS NULL
     OR (p_action = 'position' AND p_block IS NULL) THEN
    RAISE EXCEPTION 'Événement de progression invalide' USING ERRCODE = 'check_violation', HINT = 'nl:invalid';
  END IF;
  -- Verrou de l'inscription : progressions concurrentes sérialisées (ordre inscription → version).
  SELECT * INTO e FROM enrollments WHERE id = p_enrollment FOR UPDATE;
  IF NOT FOUND OR e.user_id <> v_actor THEN               -- jamais la progression d'un autre apprenant
    RAISE EXCEPTION 'Inscription introuvable' USING ERRCODE = 'no_data_found', HINT = 'nl:not_found';
  END IF;
  -- Horodatage pris APRÈS le verrou : une transaction ouverte plus tôt mais servie plus tard n'écrit
  -- jamais une date antérieure à celles déjà enregistrées (v_now = début de transaction).
  v_now := clock_timestamp();
  SELECT * INTO a FROM nl_learning_access(v_actor, e.release_id, p_lesson_version);
  IF NOT a.allowed THEN
    RAISE EXCEPTION 'Accès pédagogique refusé (%)', a.reason USING ERRCODE = 'insufficient_privilege',
      HINT = 'nl:' || a.reason;
  END IF;
  IF a.enrollment_id <> e.id OR e.status <> 'active' THEN
    RAISE EXCEPTION 'Inscription en lecture seule (%)', e.status USING ERRCODE = 'check_violation', HINT = 'nl:inactive_enrollment';
  END IF;
  SELECT r.module_id, r.module_version_id, r.lesson_id INTO x
    FROM nl_release_lessons(e.release_id) r WHERE r.lesson_version_id = p_lesson_version LIMIT 1;

  INSERT INTO learning_events (enrollment_id, user_id, release_id, client_event_id, event_type, module_id,
                               module_version_id, lesson_id, lesson_version_id, block_id, occurred_at)
  VALUES (e.id, e.user_id, e.release_id, p_client_event,
          CASE p_action WHEN 'open' THEN 'lesson_opened' WHEN 'position' THEN 'block_reached' ELSE 'lesson_completed' END,
          x.module_id, x.module_version_id, x.lesson_id, p_lesson_version, p_block, v_now)
  ON CONFLICT (enrollment_id, client_event_id) DO NOTHING;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  IF v_n = 0 THEN
    RETURN 'duplicate';                                    -- renvoi d'un même événement : aucun effet
  END IF;

  IF p_action = 'complete' THEN
    v_pct := 100;
  ELSIF p_action = 'position' THEN
    SELECT count(*), max(b.ord) FILTER (WHERE b.value ->> 'id' = p_block) INTO v_blocks, v_pos
      FROM lesson_versions lv, jsonb_array_elements(lv.body -> 'blocks') WITH ORDINALITY AS b(value, ord)
     WHERE lv.id = p_lesson_version;
    v_pct := CASE WHEN v_blocks > 0 AND v_pos IS NOT NULL THEN least(99, floor(v_pos * 100.0 / v_blocks)) ELSE 0 END;
  END IF;

  INSERT INTO student_progress (user_id, enrollment_id, lesson_id, lesson_version_id, module_version_id, status,
                                percent_complete, first_viewed_at, last_activity_at, last_block_id, completed_at)
  VALUES (e.user_id, e.id, x.lesson_id, p_lesson_version, x.module_version_id,
          CASE WHEN p_action = 'complete' THEN 'completed' ELSE 'in_progress' END, v_pct, v_now, v_now,
          CASE WHEN p_action = 'position' THEN p_block END, CASE WHEN p_action = 'complete' THEN v_now END)
  ON CONFLICT (enrollment_id, lesson_id) WHERE enrollment_id IS NOT NULL AND lesson_id IS NOT NULL DO UPDATE
     SET lesson_version_id = EXCLUDED.lesson_version_id,
         module_version_id = EXCLUDED.module_version_id,
         last_activity_at  = greatest(student_progress.last_activity_at, v_now),
         last_block_id     = CASE WHEN p_action = 'position' THEN EXCLUDED.last_block_id
                                  WHEN student_progress.lesson_version_id = EXCLUDED.lesson_version_id
                                  THEN student_progress.last_block_id END,
         status            = CASE WHEN student_progress.status = 'completed' OR EXCLUDED.status = 'completed'
                                  THEN 'completed' ELSE 'in_progress' END,
         percent_complete  = greatest(student_progress.percent_complete, EXCLUDED.percent_complete),
         completed_at      = coalesce(student_progress.completed_at, EXCLUDED.completed_at),
         first_viewed_at   = coalesce(student_progress.first_viewed_at, EXCLUDED.first_viewed_at);

  UPDATE enrollments SET last_lesson_id = x.lesson_id, last_activity_at = greatest(last_activity_at, v_now),
         last_block_id = CASE WHEN p_action = 'position' THEN p_block
                              WHEN last_lesson_id = x.lesson_id THEN last_block_id END
   WHERE id = e.id;

  -- Module et programme : part des leçons distinctes terminées (calcul serveur uniquement).
  SELECT total, done INTO v_total, v_done FROM nl_enrollment_completion(e.id, x.module_id);
  INSERT INTO student_progress (user_id, enrollment_id, module_id, module_version_id, status, percent_complete,
                                first_viewed_at, last_activity_at, completed_at)
  VALUES (e.user_id, e.id, x.module_id, x.module_version_id,
          CASE WHEN v_done >= v_total THEN 'completed' ELSE 'in_progress' END,
          CASE WHEN v_total = 0 THEN 0 ELSE round(v_done * 100.0 / v_total, 2) END, v_now, v_now,
          CASE WHEN v_done >= v_total THEN v_now END)
  ON CONFLICT (enrollment_id, module_id) WHERE enrollment_id IS NOT NULL AND module_id IS NOT NULL DO UPDATE
     SET status = EXCLUDED.status, percent_complete = EXCLUDED.percent_complete,
         last_activity_at = greatest(student_progress.last_activity_at, v_now),
         module_version_id = EXCLUDED.module_version_id,
         completed_at = CASE WHEN EXCLUDED.status = 'completed' THEN coalesce(student_progress.completed_at, v_now) END;

  SELECT total, done INTO v_total, v_done FROM nl_enrollment_completion(e.id);
  INSERT INTO student_progress (user_id, enrollment_id, program_id, status, percent_complete, first_viewed_at,
                                last_activity_at, completed_at)
  VALUES (e.user_id, e.id, e.program_id, CASE WHEN v_done >= v_total THEN 'completed' ELSE 'in_progress' END,
          CASE WHEN v_total = 0 THEN 0 ELSE round(v_done * 100.0 / v_total, 2) END, v_now, v_now,
          CASE WHEN v_done >= v_total THEN v_now END)
  ON CONFLICT (enrollment_id, program_id) WHERE enrollment_id IS NOT NULL AND program_id IS NOT NULL DO UPDATE
     SET status = EXCLUDED.status, percent_complete = EXCLUDED.percent_complete,
         last_activity_at = greatest(student_progress.last_activity_at, v_now),
         completed_at = CASE WHEN EXCLUDED.status = 'completed' THEN coalesce(student_progress.completed_at, v_now) END;

  IF v_total > 0 AND v_done >= v_total THEN
    INSERT INTO learning_events (enrollment_id, user_id, release_id, client_event_id, event_type, occurred_at)
    VALUES (e.id, e.user_id, e.release_id, gen_random_uuid(), 'program_completed', v_now);
    UPDATE enrollments SET status = 'completed', completed_at = v_now WHERE id = e.id;
    RETURN 'program_completed';
  END IF;
  RETURN 'recorded';
END $$;

-- 9.4 Retrait d'une édition pour raison de sécurité (justification obligatoire ; irréversible).
CREATE OR REPLACE FUNCTION nl_release_retract(p_release uuid, p_reason text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_actor  uuid := nl_actor();
  v_reason text := btrim(coalesce(p_reason, ''));
  v_org    uuid;
  v_status text;
BEGIN
  SELECT p.organization_id, r.status INTO v_org, v_status
    FROM program_releases r JOIN programs p ON p.id = r.program_id WHERE r.id = p_release FOR UPDATE OF r;
  IF NOT FOUND OR NOT nl_user_has_permission(v_actor, 'content:publish', v_org) THEN
    RAISE EXCEPTION 'Édition introuvable' USING ERRCODE = 'no_data_found', HINT = 'nl:not_found';
  END IF;
  IF v_status NOT IN ('published', 'archived') THEN
    RAISE EXCEPTION 'Seule une édition diffusée peut être retirée' USING ERRCODE = 'check_violation', HINT = 'nl:not_available';
  END IF;
  IF length(v_reason) NOT BETWEEN 5 AND 1000 THEN
    RAISE EXCEPTION 'Justification obligatoire (5 à 1000 caractères)' USING ERRCODE = 'check_violation', HINT = 'nl:reason_required';
  END IF;
  INSERT INTO program_release_retractions (release_id, reason, retracted_by, organization_id)
  VALUES (p_release, v_reason, v_actor, v_org) ON CONFLICT (release_id) DO NOTHING;
  RETURN FOUND;
END $$;

-- 9.5 Règle d'admissibilité juridictionnelle d'un programme.
CREATE OR REPLACE FUNCTION nl_program_set_enrollment_policy(p_program uuid, p_restricted boolean) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_actor uuid := nl_actor();
  v_org   uuid;
BEGIN
  SELECT organization_id INTO v_org FROM programs WHERE id = p_program;
  IF NOT FOUND OR NOT nl_user_has_permission(v_actor, 'content:publish', v_org) THEN
    RAISE EXCEPTION 'Programme introuvable' USING ERRCODE = 'no_data_found', HINT = 'nl:not_found';
  END IF;
  INSERT INTO program_enrollment_policies (program_id, jurisdiction_restricted, updated_by)
  VALUES (p_program, coalesce(p_restricted, false), v_actor)
  ON CONFLICT (program_id) DO UPDATE SET jurisdiction_restricted = EXCLUDED.jurisdiction_restricted,
                                         updated_by = EXCLUDED.updated_by, updated_at = now();
  RETURN coalesce(p_restricted, false);
END $$;

-- -----------------------------------------------------------------------------
-- 10. Privilèges : EXECUTE nominatif, lecture ; AUCUNE écriture directe de l'API
-- -----------------------------------------------------------------------------
REVOKE ALL ON FUNCTION nl_enroll(uuid, uuid, uuid, boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION nl_enrollment_transition(uuid, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION nl_learning_record(uuid, uuid, text, text, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION nl_release_retract(uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION nl_program_set_enrollment_policy(uuid, boolean) FROM PUBLIC;
REVOKE ALL ON program_release_retractions, program_enrollment_policies, enrollment_status_events FROM PUBLIC;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'nl_api') THEN
    GRANT EXECUTE ON FUNCTION nl_enroll(uuid, uuid, uuid, boolean) TO nl_api;
    GRANT EXECUTE ON FUNCTION nl_enrollment_transition(uuid, text, text) TO nl_api;
    GRANT EXECUTE ON FUNCTION nl_learning_record(uuid, uuid, text, text, uuid) TO nl_api;
    GRANT EXECUTE ON FUNCTION nl_release_retract(uuid, text) TO nl_api;
    GRANT EXECUTE ON FUNCTION nl_program_set_enrollment_policy(uuid, boolean) TO nl_api;
    GRANT SELECT ON program_release_retractions, program_enrollment_policies, enrollment_status_events TO nl_api;
  END IF;
END $$;

-- Les objets créés ci-dessus reviennent au propriétaire nl_owner (D14).
SELECT nl_enforce_ownership();
