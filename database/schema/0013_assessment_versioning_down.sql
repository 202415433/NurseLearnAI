-- =============================================================================
-- Retour arrière de la migration 0013 (Phase 2.3.1, évaluations).
-- Restaure exactement le schéma 0012 lorsque c'est sûr ; sinon s'ARRÊTE : aucune donnée d'évaluation
-- (version, option, tentative, réponse, retrait, journal) n'est jamais effacée ni altérée.
-- Le rôle de CLUSTER nl_assessment_owner (possiblement utilisé par d'autres bases) n'est pas supprimé
-- (convention de 0008) : il ne détient aucun privilège ni aucun objet dans cette base, ce qui est vérifié.
-- =============================================================================
DO $$
DECLARE r record; n bigint; v_bad text := '';
BEGIN
  FOR r IN SELECT unnest(ARRAY['questions','answers','question_references','quizzes','quiz_questions','exam_attempts',
                               'attempt_responses','competencies','competency_scopes','learning_objectives',
                               'objective_competencies','competency_assessments','quiz_versions','module_version_quizzes',
                               'question_safety_retractions','attempt_status_events','question_objectives']) AS t LOOP
    EXECUTE format('SELECT count(*) FROM %I', r.t) INTO n;
    IF n > 0 THEN v_bad := v_bad || format(' %s=%s', r.t, n); END IF;
  END LOOP;
  SELECT count(*) INTO n FROM editorial_decisions WHERE entity_type IN ('question_version', 'quiz_version');
  IF n > 0 THEN v_bad := v_bad || format(' editorial_decisions(évaluations)=%s', n); END IF;
  SELECT count(*) INTO n FROM audit_logs WHERE action IN ('question.objective_linked', 'question.objective_unlinked',
                                                          'question.safety_retracted');
  IF n > 0 THEN v_bad := v_bad || format(' audit_logs(évaluations)=%s', n); END IF;
  IF v_bad <> '' THEN
    RAISE EXCEPTION 'Retour arrière 0013 refusé : données d''évaluation présentes (%). Aucune donnée n''a été modifiée.',
      btrim(v_bad) USING ERRCODE = 'object_in_use', HINT = 'nl:downgrade_unsafe';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'nl_assessment_owner')
     AND (EXISTS (SELECT 1 FROM pg_class c JOIN pg_namespace s ON s.oid = c.relnamespace
                   WHERE s.nspname = 'public' AND c.relowner = 'nl_assessment_owner'::regrole)
          OR EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace s ON s.oid = p.pronamespace
                      WHERE s.nspname = 'public' AND p.proowner = 'nl_assessment_owner'::regrole)) THEN
    RAISE EXCEPTION 'Retour arrière 0013 refusé : nl_assessment_owner possède des objets' USING ERRCODE = 'object_in_use',
      HINT = 'nl:downgrade_unsafe';
  END IF;
END $$;

-- 1. Privilèges : retour exact à 0009 (SELECT de table de nl_api sur answers et questions).
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'nl_api') THEN
    REVOKE ALL ON TABLE answers, questions FROM nl_api;
    REVOKE SELECT (id, question_id, position, text_i18n) ON answers FROM nl_api;
    GRANT SELECT ON answers, questions TO nl_api;
  END IF;
END $$;

-- 2. Fonctions contrôlées.
DROP FUNCTION IF EXISTS nl_question_objective_set(uuid, uuid, boolean);
DROP FUNCTION IF EXISTS nl_question_retract(uuid, text);
DROP FUNCTION IF EXISTS nl_publish_cited_quiz_versions(uuid);

-- 3. Déclencheurs posés sur des tables existantes.
DROP TRIGGER IF EXISTS trg_questions_10_insert ON questions;
DROP TRIGGER IF EXISTS trg_questions_20_workflow ON questions;
DROP TRIGGER IF EXISTS trg_questions_90_log ON questions;
DROP TRIGGER IF EXISTS trg_questions_delete ON questions;
DROP TRIGGER IF EXISTS trg_answers_guard ON answers;
DROP TRIGGER IF EXISTS trg_question_references_guard ON question_references;
DROP TRIGGER IF EXISTS trg_learning_objectives_frozen ON learning_objectives;
DROP TRIGGER IF EXISTS trg_quizzes_10_identity ON quizzes;
DROP TRIGGER IF EXISTS trg_quizzes_delete ON quizzes;
DROP TRIGGER IF EXISTS trg_quiz_questions_05_guard ON quiz_questions;
DROP TRIGGER IF EXISTS trg_module_versions_30_assessments ON module_versions;
DROP TRIGGER IF EXISTS trg_module_versions_95_publish_quizzes ON module_versions;
DROP TRIGGER IF EXISTS trg_program_releases_30_assessments ON program_releases;
DROP TRIGGER IF EXISTS trg_exam_attempts_10_guard ON exam_attempts;
DROP TRIGGER IF EXISTS trg_exam_attempts_no_truncate ON exam_attempts;
DROP TRIGGER IF EXISTS trg_exam_attempts_90_journal ON exam_attempts;
DROP TRIGGER IF EXISTS trg_attempt_responses_10_guard ON attempt_responses;
DROP TRIGGER IF EXISTS trg_attempt_responses_no_truncate ON attempt_responses;

-- 4. Nouvelles tables (vides : vérifié ci-dessus).
DROP TABLE attempt_status_events;
DROP TABLE question_safety_retractions;
DROP TABLE module_version_quizzes;
DROP TABLE question_objectives;

-- 5. Tentatives : colonnes et contraintes de 0013.
DROP INDEX IF EXISTS ux_exam_attempts_one_in_progress;
DROP INDEX IF EXISTS ix_exam_attempts_quiz_version;
ALTER TABLE exam_attempts
  DROP CONSTRAINT fk_exam_attempts_enrollment, DROP CONSTRAINT fk_exam_attempts_quiz_version,
  DROP CONSTRAINT ck_exam_attempts_quiz_context, DROP CONSTRAINT ck_exam_attempts_units,
  DROP CONSTRAINT ck_exam_attempts_graded_units, DROP CONSTRAINT ck_exam_attempts_voided,
  DROP CONSTRAINT ck_exam_attempts_quota, DROP CONSTRAINT ck_exam_attempts_snapshot,
  DROP CONSTRAINT uq_exam_attempts_client_request, DROP CONSTRAINT uq_exam_attempts_no,
  DROP COLUMN enrollment_id, DROP COLUMN release_id, DROP COLUMN quiz_version_id, DROP COLUMN attempt_no,
  DROP COLUMN client_request_id, DROP COLUMN submit_request_id, DROP COLUMN grading_rule, DROP COLUMN voided_reason,
  DROP COLUMN quota_imputable, DROP COLUMN score_units, DROP COLUMN max_units;
COMMENT ON COLUMN exam_attempts.form_snapshot IS NULL;

-- 6. Questions d'un quiz : clé d'origine (quiz, question).
DROP INDEX IF EXISTS ix_quiz_questions_question;
ALTER TABLE quiz_questions
  DROP CONSTRAINT fk_quiz_questions_version, DROP CONSTRAINT uq_quiz_questions_position,
  DROP CONSTRAINT ck_quiz_questions_points_bound, DROP CONSTRAINT quiz_questions_pkey,
  ADD CONSTRAINT quiz_questions_pkey PRIMARY KEY (quiz_id, question_id),
  DROP COLUMN quiz_version_id;
DROP TABLE quiz_versions;
ALTER TABLE quizzes DROP CONSTRAINT uq_quizzes_id_module;
COMMENT ON COLUMN quizzes.pass_mark_pct IS NULL;

-- 7. Versions de question : colonnes, contraintes et index de 0013.
DROP INDEX IF EXISTS ux_questions_one_draft_per_lineage;
DROP INDEX IF EXISTS ix_questions_lineage;
DROP INDEX IF EXISTS ix_questions_bank;
ALTER TABLE questions
  DROP CONSTRAINT ck_questions_status, DROP CONSTRAINT ck_questions_reviewed,
  DROP CONSTRAINT ck_questions_reviewer_independent, DROP CONSTRAINT ck_questions_published,
  DROP CONSTRAINT ck_questions_archived, DROP CONSTRAINT ck_questions_author, DROP CONSTRAINT ck_questions_derivation,
  DROP CONSTRAINT uq_questions_lineage_version,
  DROP COLUMN lineage_id, DROP COLUMN derived_from_id, DROP COLUMN jurisdiction_id, DROP COLUMN content_sha256,
  DROP COLUMN submitted_at, DROP COLUMN published_by, DROP COLUMN published_at, DROP COLUMN archived_at,
  DROP COLUMN next_review_due, DROP COLUMN media_asset_id, DROP COLUMN competency_framework_version;
ALTER TABLE questions
  ADD CONSTRAINT questions_status_check CHECK (status IN ('draft','in_review','approved','retired')),
  ADD CONSTRAINT questions_check CHECK (status <> 'approved' OR (reviewed_by IS NOT NULL AND reviewed_at IS NOT NULL));
CREATE INDEX ix_questions_bank ON questions (specialty_id, level, difficulty) WHERE status = 'approved';

-- 8. Journal éditorial : types d'entités de 0006.
ALTER TABLE editorial_decisions DROP CONSTRAINT ck_editorial_decisions_entity_type,
  ADD CONSTRAINT ck_editorial_decisions_entity_type
    CHECK (entity_type IN ('lesson_version','module_version','program_release'));

-- 9. Clés étrangères Phase 1 : comportements d'origine (0001).
ALTER TABLE answers DROP CONSTRAINT answers_question_id_fkey,
  ADD CONSTRAINT answers_question_id_fkey FOREIGN KEY (question_id) REFERENCES questions(id) ON DELETE CASCADE;
ALTER TABLE question_references DROP CONSTRAINT question_references_question_id_fkey,
  ADD CONSTRAINT question_references_question_id_fkey FOREIGN KEY (question_id) REFERENCES questions(id) ON DELETE CASCADE;
ALTER TABLE questions
  DROP CONSTRAINT questions_organization_id_fkey,
  ADD CONSTRAINT questions_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE CASCADE,
  DROP CONSTRAINT questions_competency_id_fkey,
  ADD CONSTRAINT questions_competency_id_fkey FOREIGN KEY (competency_id) REFERENCES competencies(id) ON DELETE SET NULL,
  DROP CONSTRAINT questions_author_id_fkey,
  ADD CONSTRAINT questions_author_id_fkey FOREIGN KEY (author_id) REFERENCES users(id) ON DELETE SET NULL,
  DROP CONSTRAINT questions_media_resource_id_fkey,
  ADD CONSTRAINT questions_media_resource_id_fkey FOREIGN KEY (media_resource_id) REFERENCES learning_resources(id) ON DELETE SET NULL;
ALTER TABLE quizzes
  DROP CONSTRAINT quizzes_module_id_fkey,
  ADD CONSTRAINT quizzes_module_id_fkey FOREIGN KEY (module_id) REFERENCES modules(id) ON DELETE CASCADE,
  DROP CONSTRAINT quizzes_lesson_id_fkey,
  ADD CONSTRAINT quizzes_lesson_id_fkey FOREIGN KEY (lesson_id) REFERENCES lessons(id) ON DELETE CASCADE;
ALTER TABLE quiz_questions DROP CONSTRAINT quiz_questions_quiz_id_fkey,
  ADD CONSTRAINT quiz_questions_quiz_id_fkey FOREIGN KEY (quiz_id) REFERENCES quizzes(id) ON DELETE CASCADE;
ALTER TABLE exam_attempts
  DROP CONSTRAINT exam_attempts_user_id_fkey,
  ADD CONSTRAINT exam_attempts_user_id_fkey FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
  DROP CONSTRAINT exam_attempts_quiz_id_fkey,
  ADD CONSTRAINT exam_attempts_quiz_id_fkey FOREIGN KEY (quiz_id) REFERENCES quizzes(id) ON DELETE CASCADE,
  DROP CONSTRAINT exam_attempts_exam_id_fkey,
  ADD CONSTRAINT exam_attempts_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES exams(id) ON DELETE CASCADE,
  DROP CONSTRAINT exam_attempts_graded_by_fkey,
  ADD CONSTRAINT exam_attempts_graded_by_fkey FOREIGN KEY (graded_by) REFERENCES users(id) ON DELETE SET NULL;
ALTER TABLE attempt_responses DROP CONSTRAINT attempt_responses_attempt_id_fkey,
  ADD CONSTRAINT attempt_responses_attempt_id_fkey FOREIGN KEY (attempt_id) REFERENCES exam_attempts(id) ON DELETE CASCADE;
ALTER TABLE learning_objectives
  DROP CONSTRAINT learning_objectives_module_id_fkey,
  ADD CONSTRAINT learning_objectives_module_id_fkey FOREIGN KEY (module_id) REFERENCES modules(id) ON DELETE CASCADE,
  DROP CONSTRAINT learning_objectives_lesson_id_fkey,
  ADD CONSTRAINT learning_objectives_lesson_id_fkey FOREIGN KEY (lesson_id) REFERENCES lessons(id) ON DELETE CASCADE;
ALTER TABLE objective_competencies
  DROP CONSTRAINT objective_competencies_objective_id_fkey,
  ADD CONSTRAINT objective_competencies_objective_id_fkey FOREIGN KEY (objective_id) REFERENCES learning_objectives(id) ON DELETE CASCADE,
  DROP CONSTRAINT objective_competencies_competency_id_fkey,
  ADD CONSTRAINT objective_competencies_competency_id_fkey FOREIGN KEY (competency_id) REFERENCES competencies(id) ON DELETE CASCADE;
ALTER TABLE competency_assessments
  DROP CONSTRAINT competency_assessments_user_id_fkey,
  ADD CONSTRAINT competency_assessments_user_id_fkey FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
  DROP CONSTRAINT competency_assessments_competency_id_fkey,
  ADD CONSTRAINT competency_assessments_competency_id_fkey FOREIGN KEY (competency_id) REFERENCES competencies(id) ON DELETE CASCADE;

-- 10. Empreinte des versions de module : corps d'origine (0006).
CREATE OR REPLACE FUNCTION nl_module_version_sha256(p_id uuid) RETURNS char(64) LANGUAGE sql STABLE AS $$
  SELECT encode(digest(
           mv.module_id::text || chr(31) || mv.version_no || chr(31) ||
           coalesce((SELECT string_agg(ml.lesson_id || ':' || ml.position || ':' || ml.required || ':' ||
                                       mlv.locale || ':' || mlv.lesson_version_id || ':' ||
                                       coalesce(lv.content_sha256, '-'), ',' ORDER BY ml.position, mlv.locale)
                     FROM module_version_lessons ml
                     JOIN module_version_lesson_versions mlv
                       ON mlv.module_version_id = ml.module_version_id AND mlv.lesson_id = ml.lesson_id
                     JOIN lesson_versions lv ON lv.id = mlv.lesson_version_id
                     WHERE ml.module_version_id = mv.id), ''),
           'sha256'), 'hex')
  FROM module_versions mv WHERE mv.id = p_id
$$;

-- 11. Fonctions propres à 0013.
DROP FUNCTION IF EXISTS nl_attempt_response_guard();
DROP FUNCTION IF EXISTS nl_response_shape_ok(uuid, jsonb);
DROP FUNCTION IF EXISTS nl_exam_attempt_journal();
DROP FUNCTION IF EXISTS nl_exam_attempt_guard();
DROP FUNCTION IF EXISTS nl_attempt_events_origin();
DROP FUNCTION IF EXISTS nl_release_assessments();
DROP FUNCTION IF EXISTS nl_question_has_verified_source(uuid);
DROP FUNCTION IF EXISTS nl_module_version_publish_quizzes();
DROP FUNCTION IF EXISTS nl_module_version_assessments();
DROP FUNCTION IF EXISTS nl_module_version_quizzes_guard();
DROP FUNCTION IF EXISTS nl_quiz_questions_guard();
DROP FUNCTION IF EXISTS nl_quiz_version_delete();
DROP FUNCTION IF EXISTS nl_quiz_version_after();
DROP FUNCTION IF EXISTS nl_quiz_version_update();
DROP FUNCTION IF EXISTS nl_quiz_version_insert();
DROP FUNCTION IF EXISTS nl_quiz_version_validate(uuid, text, uuid);
DROP FUNCTION IF EXISTS nl_quiz_version_validity(uuid);
DROP FUNCTION IF EXISTS nl_quiz_version_sha256(uuid);
DROP FUNCTION IF EXISTS nl_quiz_org(uuid);
DROP FUNCTION IF EXISTS nl_quiz_delete();
DROP FUNCTION IF EXISTS nl_quiz_identity_guard();
DROP FUNCTION IF EXISTS nl_learning_objective_frozen_guard();
DROP FUNCTION IF EXISTS nl_question_objectives_guard();
DROP FUNCTION IF EXISTS nl_question_items_guard();
DROP FUNCTION IF EXISTS nl_question_delete();
DROP FUNCTION IF EXISTS nl_question_log();
DROP FUNCTION IF EXISTS nl_question_update();
DROP FUNCTION IF EXISTS nl_question_insert();
DROP FUNCTION IF EXISTS nl_quiz_version_in_published_release(uuid);
DROP FUNCTION IF EXISTS nl_question_validate(uuid);
DROP FUNCTION IF EXISTS nl_question_sha256(uuid);
DROP FUNCTION IF EXISTS nl_assessment_question_units(integer, integer, integer);
DROP FUNCTION IF EXISTS nl_assessment_display_bp(bigint, bigint);
DROP FUNCTION IF EXISTS nl_assessment_passed(bigint, bigint, integer);
DROP FUNCTION IF EXISTS nl_jsonb_has_answer_key(jsonb);
DROP FUNCTION IF EXISTS nl_question_type_open(text);
DROP FUNCTION IF EXISTS nl_is_assessment_session();

SELECT nl_enforce_ownership();
