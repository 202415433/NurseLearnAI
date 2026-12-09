-- =============================================================================
-- Migration 0013 — Évaluations : versionnement, chaîne figée, tentatives, retraits (Phase 2.3.1).
-- ADR-0012, ADR-0013, ADR-0014 ; docs/PHASE2.3.1-READINESS.md ; docs/PHASE2.3.1-TRACEABILITY.md.
-- Additive ; le retour arrière REFUSE de détruire des données créées sous 0013.
--
-- Réutilise les tables Phase 1 (Q-D3) : questions (une ligne = une VERSION immuable), answers (options figées
-- de la version), quizzes (identité), quiz_questions, exam_attempts, attempt_responses, learning_objectives.
-- Cinq nouvelles tables (79 → 84) :
--   quiz_versions, module_version_quizzes, question_safety_retractions, attempt_status_events, question_objectives.
-- Rôle de cluster nl_assessment_owner (Q-S3) : créé SANS aucun privilège ; il ne possédera que les fonctions
-- sensibles de 2.3.2 (notation, restitution) et 2.3.3 (lecture et écriture éditoriales du corrigé).
-- Hors périmètre (2.3.2+) : moteur de notation, création et soumission des tentatives par l'API, restitution,
-- neutralisation automatique des tentatives en cours, éditeur de quiz.
-- Arbitrages du 2026-12-02 : liens question → objectif écrits par une FONCTION contrôlée (nl_api n'a aucun droit
-- d'écriture direct) ; clés Phase 1 SET NULL / CASCADE protégeant l'historique remplacées par RESTRICT.
-- Ordre des verrous : version de module → version de quiz → version de question ; inscription → tentative.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0. Garde d'entrée : les douze tables d'évaluation et de compétences doivent être VIDES
--    Verrous pris AVANT le comptage, dans un ordre déterministe (alphabétique), en mode SHARE ROW EXCLUSIVE :
--    ce mode entre en conflit avec ROW EXCLUSIVE (INSERT, UPDATE, DELETE, MERGE), avec lui-même (deux migrations
--    concurrentes s'excluent) et avec les modes plus forts (TRUNCATE, ALTER) ; il laisse passer les lectures
--    simples jusqu'aux modifications de structure, qui prennent ensuite ACCESS EXCLUSIVE. Sous Alembic, chaque
--    migration est UNE transaction (transaction_per_migration=True) : les verrous sont conservés jusqu'à la fin,
--    il n'existe aucune fenêtre entre la vérification et les modifications, et tout échec annule l'ensemble.
--    Délai d'attente : nl.migration_lock_timeout (défaut 30 s) ; en cas d'écriture déjà ouverte, arrêt explicite.
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  r record; n bigint; v_bad text := '';
  v_prev text := current_setting('lock_timeout');
  v_wait text := coalesce(nullif(current_setting('nl.migration_lock_timeout', true), ''), '30s');
  v_holders text;
BEGIN
  PERFORM set_config('lock_timeout', v_wait, true);
  BEGIN
    LOCK TABLE answers, attempt_responses, competencies, competency_assessments, competency_scopes, exam_attempts,
               learning_objectives, objective_competencies, question_references, questions, quiz_questions, quizzes
      IN SHARE ROW EXCLUSIVE MODE;
  EXCEPTION WHEN lock_not_available THEN
    SELECT string_agg(DISTINCT format('pid %s (%s, %s)', l.pid, coalesce(a.usename, '?'), coalesce(nullif(a.application_name, ''), '?')), ', ')
      INTO v_holders
      FROM pg_locks l LEFT JOIN pg_stat_activity a ON a.pid = l.pid
     WHERE l.granted AND l.pid <> pg_backend_pid() AND l.relation IN (
           'answers'::regclass, 'attempt_responses'::regclass, 'competencies'::regclass,
           'competency_assessments'::regclass, 'competency_scopes'::regclass, 'exam_attempts'::regclass,
           'learning_objectives'::regclass, 'objective_competencies'::regclass, 'question_references'::regclass,
           'questions'::regclass, 'quiz_questions'::regclass, 'quizzes'::regclass);
    RAISE EXCEPTION 'Migration 0013 refusée : verrous des tables d''évaluation indisponibles après % (écritures en cours : %). Aucune modification ; arrêter les services écrivains puis relancer.',
      v_wait, coalesce(v_holders, 'inconnues') USING ERRCODE = 'lock_not_available', HINT = 'nl:migration_lock_timeout';
  END;
  PERFORM set_config('lock_timeout', v_prev, true);
  FOR r IN SELECT unnest(ARRAY['answers','attempt_responses','competencies','competency_assessments','competency_scopes',
                               'exam_attempts','learning_objectives','objective_competencies','question_references',
                               'questions','quiz_questions','quizzes']) AS t LOOP
    EXECUTE format('SELECT count(*) FROM %I', r.t) INTO n;
    IF n > 0 THEN v_bad := v_bad || format(' %s=%s', r.t, n); END IF;
  END LOOP;
  IF v_bad <> '' THEN
    RAISE EXCEPTION 'Migration 0013 refusée : tables d''évaluation non vides (%). Aucune donnée n''a été modifiée ; stratégie de conservation requise.',
      btrim(v_bad) USING ERRCODE = 'object_in_use', HINT = 'nl:data_present';
  END IF;
END $$;

-- -----------------------------------------------------------------------------
-- 1. Clés étrangères Phase 1 : RESTRICT là où une suppression altérerait l'historique (arbitrage du 2026-12-02)
-- -----------------------------------------------------------------------------
ALTER TABLE answers DROP CONSTRAINT answers_question_id_fkey,
  ADD CONSTRAINT answers_question_id_fkey FOREIGN KEY (question_id) REFERENCES questions(id) ON DELETE RESTRICT;
ALTER TABLE question_references DROP CONSTRAINT question_references_question_id_fkey,
  ADD CONSTRAINT question_references_question_id_fkey FOREIGN KEY (question_id) REFERENCES questions(id) ON DELETE RESTRICT;
ALTER TABLE questions
  DROP CONSTRAINT questions_organization_id_fkey,
  ADD CONSTRAINT questions_organization_id_fkey FOREIGN KEY (organization_id) REFERENCES organizations(id) ON DELETE RESTRICT,
  DROP CONSTRAINT questions_competency_id_fkey,
  ADD CONSTRAINT questions_competency_id_fkey FOREIGN KEY (competency_id) REFERENCES competencies(id) ON DELETE RESTRICT,
  DROP CONSTRAINT questions_author_id_fkey,
  ADD CONSTRAINT questions_author_id_fkey FOREIGN KEY (author_id) REFERENCES users(id) ON DELETE RESTRICT,
  DROP CONSTRAINT questions_media_resource_id_fkey,
  ADD CONSTRAINT questions_media_resource_id_fkey FOREIGN KEY (media_resource_id) REFERENCES learning_resources(id) ON DELETE RESTRICT;
ALTER TABLE quizzes
  DROP CONSTRAINT quizzes_module_id_fkey,
  ADD CONSTRAINT quizzes_module_id_fkey FOREIGN KEY (module_id) REFERENCES modules(id) ON DELETE RESTRICT,
  DROP CONSTRAINT quizzes_lesson_id_fkey,
  ADD CONSTRAINT quizzes_lesson_id_fkey FOREIGN KEY (lesson_id) REFERENCES lessons(id) ON DELETE RESTRICT;
ALTER TABLE quiz_questions DROP CONSTRAINT quiz_questions_quiz_id_fkey,
  ADD CONSTRAINT quiz_questions_quiz_id_fkey FOREIGN KEY (quiz_id) REFERENCES quizzes(id) ON DELETE RESTRICT;
ALTER TABLE exam_attempts
  DROP CONSTRAINT exam_attempts_user_id_fkey,
  ADD CONSTRAINT exam_attempts_user_id_fkey FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE RESTRICT,
  DROP CONSTRAINT exam_attempts_quiz_id_fkey,
  ADD CONSTRAINT exam_attempts_quiz_id_fkey FOREIGN KEY (quiz_id) REFERENCES quizzes(id) ON DELETE RESTRICT,
  DROP CONSTRAINT exam_attempts_exam_id_fkey,
  ADD CONSTRAINT exam_attempts_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES exams(id) ON DELETE RESTRICT,
  DROP CONSTRAINT exam_attempts_graded_by_fkey,
  ADD CONSTRAINT exam_attempts_graded_by_fkey FOREIGN KEY (graded_by) REFERENCES users(id) ON DELETE RESTRICT;
ALTER TABLE attempt_responses DROP CONSTRAINT attempt_responses_attempt_id_fkey,
  ADD CONSTRAINT attempt_responses_attempt_id_fkey FOREIGN KEY (attempt_id) REFERENCES exam_attempts(id) ON DELETE RESTRICT;
ALTER TABLE learning_objectives
  DROP CONSTRAINT learning_objectives_module_id_fkey,
  ADD CONSTRAINT learning_objectives_module_id_fkey FOREIGN KEY (module_id) REFERENCES modules(id) ON DELETE RESTRICT,
  DROP CONSTRAINT learning_objectives_lesson_id_fkey,
  ADD CONSTRAINT learning_objectives_lesson_id_fkey FOREIGN KEY (lesson_id) REFERENCES lessons(id) ON DELETE RESTRICT;
ALTER TABLE objective_competencies
  DROP CONSTRAINT objective_competencies_objective_id_fkey,
  ADD CONSTRAINT objective_competencies_objective_id_fkey FOREIGN KEY (objective_id) REFERENCES learning_objectives(id) ON DELETE RESTRICT,
  DROP CONSTRAINT objective_competencies_competency_id_fkey,
  ADD CONSTRAINT objective_competencies_competency_id_fkey FOREIGN KEY (competency_id) REFERENCES competencies(id) ON DELETE RESTRICT;
ALTER TABLE competency_assessments
  DROP CONSTRAINT competency_assessments_user_id_fkey,
  ADD CONSTRAINT competency_assessments_user_id_fkey FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE RESTRICT,
  DROP CONSTRAINT competency_assessments_competency_id_fkey,
  ADD CONSTRAINT competency_assessments_competency_id_fkey FOREIGN KEY (competency_id) REFERENCES competencies(id) ON DELETE RESTRICT;
-- Cibles de clés composées (appartenance par construction).
ALTER TABLE quizzes ADD CONSTRAINT uq_quizzes_id_module UNIQUE (id, module_id);

-- -----------------------------------------------------------------------------
-- 2. Outils
-- -----------------------------------------------------------------------------
-- Session autorisée à écrire les historiques d'évaluation : exploitation (propriétaire, superutilisateur) ou,
-- à partir de 2.3.2, les fonctions possédées par nl_assessment_owner. current_user n'est pas déclarable.
CREATE OR REPLACE FUNCTION nl_is_assessment_session() RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT nl_is_privileged_session() OR current_user = 'nl_assessment_owner'
$$;

-- Formats ouverts en 2.3 (ADR-0013) ; les autres types Phase 1 restent dans le modèle mais ne quittent pas le brouillon.
CREATE OR REPLACE FUNCTION nl_question_type_open(p_type text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
  SELECT p_type IN ('single_choice', 'multiple_choice', 'true_false', 'matching')
$$;

-- Clés de corrigé interdites dans un instantané servi à l'apprenant, à TOUT niveau d'imbrication.
CREATE OR REPLACE FUNCTION nl_jsonb_has_answer_key(p jsonb) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
  SELECT p IS NOT NULL AND jsonb_path_exists(p, 'lax $.** ? (@.type() == "object" && (exists(@.is_correct)
    || exists(@.match_key) || exists(@.correct_order) || exists(@.explanation) || exists(@.explanation_i18n)
    || exists(@.feedback) || exists(@.feedback_i18n) || exists(@.correct) || exists(@.answer_key)))')
$$;

-- Contrat numérique (ADR-0013 § « Unités et formule de réussite ») : entiers exacts, bigint, aucun flottant.
-- Réussite : max_units > 0 ET score_units × 10 000 ≥ seuil_en_centièmes × max_units. NULL si max_units = 0.
CREATE OR REPLACE FUNCTION nl_assessment_passed(p_score bigint, p_max bigint, p_threshold integer) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT AS $$
  SELECT CASE WHEN p_max <= 0 OR p_score < 0 OR p_score > p_max OR p_threshold NOT BETWEEN 1 AND 10000 THEN NULL
              ELSE p_score * 10000::bigint >= p_threshold::bigint * p_max END
$$;
-- Affichage APRÈS décision : centièmes de point de pourcentage, troncature (jamais d'arrondi vers le haut).
CREATE OR REPLACE FUNCTION nl_assessment_display_bp(p_score bigint, p_max bigint) RETURNS integer
LANGUAGE sql IMMUTABLE STRICT AS $$
  SELECT CASE WHEN p_max <= 0 OR p_score < 0 OR p_score > p_max THEN NULL
              ELSE ((p_score * 10000::bigint) / p_max)::integer END
$$;
-- Unités d'une question : p (centièmes) × (840 / n) × k ; n ∈ [1, 8] divise 840 (PPCM de 1 à 8).
CREATE OR REPLACE FUNCTION nl_assessment_question_units(p_points_cents integer, p_items integer, p_correct integer)
RETURNS bigint LANGUAGE sql IMMUTABLE STRICT AS $$
  SELECT CASE WHEN p_points_cents NOT BETWEEN 1 AND 999999 OR p_items NOT BETWEEN 1 AND 8
                   OR p_correct NOT BETWEEN 0 AND p_items THEN NULL
              ELSE p_points_cents::bigint * (840 / p_items)::bigint * p_correct::bigint END
$$;

-- -----------------------------------------------------------------------------
-- 2bis. Nouvelles tables (créées avant les fonctions SQL qui les citent)
-- -----------------------------------------------------------------------------
CREATE TABLE question_objectives (
  question_id   uuid NOT NULL REFERENCES questions(id) ON DELETE RESTRICT,
  objective_id  uuid NOT NULL REFERENCES learning_objectives(id) ON DELETE RESTRICT,
  linked_by     uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  linked_at     timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (question_id, objective_id)
);
CREATE INDEX ix_question_objectives_objective ON question_objectives (objective_id);
COMMENT ON TABLE question_objectives IS
  'Objectifs couverts par une VERSION de question ; modifiables en brouillon seulement (nl_question_objective_set), figés ensuite';

CREATE TABLE quiz_versions (
  id                      uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  quiz_id                 uuid NOT NULL REFERENCES quizzes(id) ON DELETE RESTRICT,
  version_no              integer NOT NULL CHECK (version_no >= 1),
  status                  text NOT NULL DEFAULT 'draft'
                          CHECK (status IN ('draft','medical_review','approved','published','archived')),
  mode                    text NOT NULL DEFAULT 'assessment' CHECK (mode IN ('training','assessment')),
  pass_threshold_bp       integer NOT NULL DEFAULT 8000 CHECK (pass_threshold_bp BETWEEN 1 AND 10000),
  max_attempts            smallint NOT NULL DEFAULT 3 CHECK (max_attempts BETWEEN 1 AND 20),
  time_limit_seconds      integer CHECK (time_limit_seconds IS NULL OR time_limit_seconds BETWEEN 60 AND 28800),
  shuffle_questions       boolean NOT NULL DEFAULT true,
  shuffle_options         boolean NOT NULL DEFAULT true,
  min_valid_questions     smallint CHECK (min_valid_questions IS NULL OR min_valid_questions BETWEEN 1 AND 200),
  essential_objective_ids uuid[] NOT NULL DEFAULT '{}',
  grading_rule            text NOT NULL DEFAULT 'exact_v1' CHECK (grading_rule IN ('exact_v1')),
  change_summary          text CHECK (change_summary IS NULL OR length(change_summary) <= 4000),
  author_id               uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  submitted_at            timestamptz,
  reviewed_by             uuid REFERENCES users(id) ON DELETE RESTRICT,
  reviewed_at             timestamptz,
  published_by            uuid REFERENCES users(id) ON DELETE RESTRICT,
  published_at            timestamptz,
  archived_at             timestamptz,
  content_sha256          char(64) CHECK (content_sha256 IS NULL OR content_sha256 ~ '^[0-9a-f]{64}$'),
  created_at              timestamptz NOT NULL DEFAULT now(),
  updated_at              timestamptz NOT NULL DEFAULT now(),
  UNIQUE (quiz_id, version_no),
  UNIQUE (id, quiz_id),
  CHECK (status NOT IN ('approved','published') OR (reviewed_by IS NOT NULL AND reviewed_at IS NOT NULL
                                                   AND content_sha256 IS NOT NULL AND min_valid_questions IS NOT NULL)),
  CHECK (reviewed_by IS NULL OR reviewed_by <> author_id),
  CHECK (status <> 'published' OR (published_by IS NOT NULL AND published_at IS NOT NULL)),
  CHECK (status <> 'archived' OR archived_at IS NOT NULL),
  CHECK (cardinality(essential_objective_ids) <= 50)
);
CREATE UNIQUE INDEX ux_quiz_versions_one_draft ON quiz_versions (quiz_id) WHERE status = 'draft';
CREATE TRIGGER trg_quiz_versions_updated_at BEFORE UPDATE ON quiz_versions FOR EACH ROW EXECUTE FUNCTION nl_set_updated_at();
COMMENT ON TABLE quiz_versions IS
  'Version immuable d''un quiz : politique figée (seuil pédagogique 80 % par défaut, non réglementaire), questions et barème';
COMMENT ON COLUMN quiz_versions.pass_threshold_bp IS 'Seuil en centièmes de pour cent (80,00 % = 8000) ; 0 interdit';

CREATE TABLE module_version_quizzes (
  module_version_id uuid NOT NULL,
  module_id         uuid NOT NULL,
  quiz_id           uuid NOT NULL,
  quiz_version_id   uuid NOT NULL,
  lesson_id         uuid,
  position          integer NOT NULL CHECK (position >= 0),
  required          boolean NOT NULL DEFAULT false,
  PRIMARY KEY (module_version_id, quiz_version_id),
  UNIQUE (module_version_id, quiz_id),
  UNIQUE (module_version_id, position) DEFERRABLE INITIALLY DEFERRED,
  FOREIGN KEY (module_version_id, module_id) REFERENCES module_versions (id, module_id) ON DELETE CASCADE,
  FOREIGN KEY (quiz_version_id, quiz_id) REFERENCES quiz_versions (id, quiz_id) ON DELETE RESTRICT,
  FOREIGN KEY (quiz_id, module_id) REFERENCES quizzes (id, module_id) ON DELETE RESTRICT,
  FOREIGN KEY (lesson_id, module_id) REFERENCES lessons (id, module_id) ON DELETE RESTRICT
);
CREATE INDEX ix_module_version_quizzes_quiz_version ON module_version_quizzes (quiz_version_id);
COMMENT ON TABLE module_version_quizzes IS
  'Versions de quiz citées par une version de module ; required ⇒ mode assessment (Q-M1) ; figé hors brouillon';

CREATE TABLE question_safety_retractions (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  question_id      uuid NOT NULL UNIQUE REFERENCES questions(id) ON DELETE RESTRICT,
  reason           text NOT NULL CHECK (length(btrim(reason)) BETWEEN 5 AND 1000),
  retracted_by     uuid NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  organization_id  uuid REFERENCES organizations(id) ON DELETE RESTRICT,
  retracted_at     timestamptz NOT NULL DEFAULT clock_timestamp()
);
COMMENT ON TABLE question_safety_retractions IS
  'Retrait de sécurité d''une VERSION de question : exclue des nouvelles tentatives ; la version et les résultats restent intacts';
-- -----------------------------------------------------------------------------
-- 3. Versions de question (questions) et options figées (answers) — ADR-0012, Q-D3, Q-E1
-- -----------------------------------------------------------------------------
ALTER TABLE questions
  ADD COLUMN lineage_id      uuid,
  ADD COLUMN derived_from_id uuid REFERENCES questions(id) ON DELETE RESTRICT,
  ADD COLUMN jurisdiction_id uuid REFERENCES jurisdictions(id) ON DELETE RESTRICT,
  ADD COLUMN content_sha256  char(64) CHECK (content_sha256 IS NULL OR content_sha256 ~ '^[0-9a-f]{64}$'),
  ADD COLUMN submitted_at    timestamptz,
  ADD COLUMN published_by    uuid REFERENCES users(id) ON DELETE RESTRICT,
  ADD COLUMN published_at    timestamptz,
  ADD COLUMN archived_at     timestamptz,
  ADD COLUMN next_review_due date,
  ADD COLUMN media_asset_id  uuid REFERENCES media_assets(id) ON DELETE RESTRICT,
  ADD COLUMN competency_framework_version text CHECK (competency_framework_version IS NULL
                                                      OR length(competency_framework_version) BETWEEN 1 AND 64);
ALTER TABLE questions DROP CONSTRAINT questions_status_check, DROP CONSTRAINT questions_check;
ALTER TABLE questions ALTER COLUMN lineage_id SET NOT NULL,
  ADD CONSTRAINT ck_questions_status CHECK (status IN ('draft','medical_review','approved','published','archived')),
  ADD CONSTRAINT ck_questions_reviewed CHECK (status NOT IN ('approved','published')
                                              OR (reviewed_by IS NOT NULL AND reviewed_at IS NOT NULL
                                                  AND content_sha256 IS NOT NULL AND next_review_due IS NOT NULL)),
  ADD CONSTRAINT ck_questions_reviewer_independent CHECK (reviewed_by IS NULL OR author_id IS NULL OR reviewed_by <> author_id),
  ADD CONSTRAINT ck_questions_published CHECK (status <> 'published' OR (published_by IS NOT NULL AND published_at IS NOT NULL)),
  ADD CONSTRAINT ck_questions_archived CHECK (status <> 'archived' OR archived_at IS NOT NULL),
  ADD CONSTRAINT ck_questions_author CHECK (status = 'draft' OR author_id IS NOT NULL),
  ADD CONSTRAINT ck_questions_derivation CHECK (derived_from_id IS NULL OR (lineage_id = id AND version_no = 1)),
  ADD CONSTRAINT uq_questions_lineage_version UNIQUE (lineage_id, version_no);
CREATE UNIQUE INDEX ux_questions_one_draft_per_lineage ON questions (lineage_id) WHERE status = 'draft';
DROP INDEX ix_questions_bank;
CREATE INDEX ix_questions_bank ON questions (specialty_id, level, difficulty) WHERE status IN ('approved','published');
CREATE INDEX ix_questions_lineage ON questions (lineage_id, version_no);
COMMENT ON COLUMN questions.lineage_id IS 'Lignée : identifiant de la 1re version ; chaque ligne est une version immuable dès l''approbation';
COMMENT ON COLUMN questions.derived_from_id IS 'Adaptation (autre juridiction) : nouvelle lignée dérivée de cette version';

-- Empreinte canonique d'une version : contenu, options (corrigé compris), sources et objectifs.
CREATE OR REPLACE FUNCTION nl_question_sha256(p_id uuid) RETURNS char(64) LANGUAGE sql STABLE AS $$
  SELECT encode(digest(
           q.lineage_id::text || chr(31) || q.version_no || chr(31) || q.type || chr(31) || q.specialty_id || chr(31) ||
           coalesce(q.organization_id::text, '-') || chr(31) || coalesce(q.jurisdiction_id::text, '-') || chr(31) ||
           q.level || chr(31) || q.difficulty || chr(31) || q.stem_i18n::text || chr(31) ||
           coalesce(q.case_context_i18n::text, '-') || chr(31) || q.explanation_i18n::text || chr(31) ||
           coalesce(q.hotspot_spec::text, '-') || chr(31) || coalesce(q.media_asset_id::text, '-') || chr(31) ||
           coalesce(q.competency_id::text, '-') || chr(31) || coalesce(q.derived_from_id::text, '-') || chr(31) ||
           coalesce((SELECT string_agg(a.id || ':' || a.position || ':' || a.text_i18n::text || ':' || a.is_correct || ':' ||
                                       coalesce(a.match_key, '-') || ':' || coalesce(a.correct_order::text, '-') || ':' ||
                                       coalesce(a.feedback_i18n::text, '-'), chr(30) ORDER BY a.position)
                     FROM answers a WHERE a.question_id = q.id), '') || chr(31) ||
           coalesce((SELECT string_agg(r.reference_id || ':' || coalesce(r.locator, '-'), ',' ORDER BY r.reference_id)
                     FROM question_references r WHERE r.question_id = q.id), '') || chr(31) ||
           coalesce((SELECT string_agg(o.objective_id::text, ',' ORDER BY o.objective_id)
                     FROM question_objectives o WHERE o.question_id = q.id), ''),
           'sha256'), 'hex')
  FROM questions q WHERE q.id = p_id
$$;

-- Structure d'une version selon son format (soumission, approbation).
CREATE OR REPLACE FUNCTION nl_question_validate(p_id uuid) RETURNS void LANGUAGE plpgsql STABLE AS $$
DECLARE
  q        questions%ROWTYPE;
  n_opt    integer;
  n_ok     integer;
  n_keys   integer;
  n_bad    integer;
BEGIN
  SELECT * INTO q FROM questions WHERE id = p_id;
  IF NOT nl_question_type_open(q.type) THEN
    RAISE EXCEPTION 'Format « % » non ouvert en 2.3 (QCU, QCM, Vrai/Faux, Association seulement)', q.type
      USING ERRCODE = 'check_violation', HINT = 'nl:format_not_open';
  END IF;
  SELECT count(*), count(*) FILTER (WHERE is_correct) INTO n_opt, n_ok FROM answers WHERE question_id = p_id;
  IF EXISTS (SELECT 1 FROM answers WHERE question_id = p_id GROUP BY text_i18n HAVING count(*) > 1) THEN
    RAISE EXCEPTION 'Options en double dans la version %', p_id USING ERRCODE = 'check_violation', HINT = 'nl:duplicate_option';
  END IF;
  IF q.type IN ('single_choice', 'true_false', 'multiple_choice')
     AND EXISTS (SELECT 1 FROM answers WHERE question_id = p_id AND (match_key IS NOT NULL OR correct_order IS NOT NULL)) THEN
    RAISE EXCEPTION 'Options : clé d''association ou ordre interdits pour le format %', q.type
      USING ERRCODE = 'check_violation', HINT = 'nl:invalid_option';
  END IF;
  IF q.type = 'single_choice' AND (n_opt < 2 OR n_opt > 12 OR n_ok <> 1) THEN
    RAISE EXCEPTION 'QCU : 2 à 12 options dont exactement une correcte (reçu % / %)', n_opt, n_ok
      USING ERRCODE = 'check_violation', HINT = 'nl:invalid_structure';
  ELSIF q.type = 'true_false' AND (n_opt <> 2 OR n_ok <> 1) THEN
    RAISE EXCEPTION 'Vrai/Faux : exactement 2 options dont une correcte' USING ERRCODE = 'check_violation',
      HINT = 'nl:invalid_structure';
  ELSIF q.type = 'multiple_choice' AND (n_opt < 2 OR n_opt > 12 OR n_ok < 1) THEN
    RAISE EXCEPTION 'QCM : 2 à 12 options dont au moins une correcte' USING ERRCODE = 'check_violation',
      HINT = 'nl:invalid_structure';
  ELSIF q.type = 'matching' THEN
    -- Une paire = deux options de même clé ; 1 à 8 paires (n ≤ 8, PPCM 840) ; aucune option « correcte » isolée.
    SELECT count(DISTINCT match_key), count(*) FILTER (WHERE match_key IS NULL OR is_correct OR correct_order IS NOT NULL)
      INTO n_keys, n_bad FROM answers WHERE question_id = p_id;
    IF n_bad > 0 OR n_keys NOT BETWEEN 1 AND 8 OR n_opt <> 2 * n_keys
       OR EXISTS (SELECT 1 FROM answers WHERE question_id = p_id GROUP BY match_key HAVING count(*) <> 2) THEN
      RAISE EXCEPTION 'Association : 1 à 8 paires, exactement deux options par clé' USING ERRCODE = 'check_violation',
        HINT = 'nl:invalid_structure';
    END IF;
  END IF;
  IF q.media_asset_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM media_assets WHERE id = q.media_asset_id AND state = 'clean') THEN
    RAISE EXCEPTION 'Média de la question non sain (verdict antivirus requis)' USING ERRCODE = 'check_violation',
      HINT = 'nl:media_not_clean';
  END IF;
END $$;

-- Version citée par une édition PUBLIÉE (question ← version de quiz ← version de module ← édition).
CREATE OR REPLACE FUNCTION nl_quiz_version_in_published_release(p_quiz_version uuid) RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT EXISTS (SELECT 1 FROM module_version_quizzes mq
                 JOIN program_release_modules rm ON rm.module_version_id = mq.module_version_id
                 JOIN program_releases r ON r.id = rm.release_id
                 WHERE mq.quiz_version_id = p_quiz_version AND r.status = 'published')
$$;

CREATE OR REPLACE FUNCTION nl_question_insert() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE src questions%ROWTYPE; v_max integer;
BEGIN
  IF NEW.status <> 'draft' THEN
    RAISE EXCEPTION 'Une version de question naît en brouillon (reçu : %)', NEW.status
      USING ERRCODE = 'check_violation', HINT = 'nl:born_draft';
  END IF;
  IF num_nonnulls(NEW.reviewed_by, NEW.reviewed_at, NEW.published_by, NEW.published_at, NEW.archived_at,
                  NEW.content_sha256, NEW.submitted_at) > 0 THEN
    RAISE EXCEPTION 'Un brouillon de question ne porte aucune trace de relecture' USING ERRCODE = 'check_violation',
      HINT = 'nl:forged_review';
  END IF;
  IF NEW.lineage_id IS NULL OR NEW.lineage_id = NEW.id THEN
    NEW.lineage_id := NEW.id;                                  -- nouvelle lignée (création ou adaptation)
    IF NEW.version_no <> 1 THEN
      RAISE EXCEPTION 'Nouvelle lignée : version 1 attendue' USING ERRCODE = 'check_violation', HINT = 'nl:version_sequence';
    END IF;
    IF NEW.derived_from_id IS NOT NULL THEN
      SELECT * INTO src FROM questions WHERE id = NEW.derived_from_id;
      IF src.status NOT IN ('approved', 'published', 'archived')
         OR src.organization_id IS DISTINCT FROM NEW.organization_id OR src.type <> NEW.type THEN
        RAISE EXCEPTION 'Adaptation : source approuvée, même établissement et même format' USING ERRCODE = 'check_violation',
          HINT = 'nl:invalid_derivation';
      END IF;
    END IF;
  ELSE
    -- Version suivante d'une lignée existante : même établissement, juridiction, format, spécialité.
    PERFORM pg_advisory_xact_lock(hashtext('nl_question_lineage_' || NEW.lineage_id::text));
    SELECT * INTO src FROM questions WHERE id = NEW.lineage_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Lignée % inconnue', NEW.lineage_id USING ERRCODE = 'foreign_key_violation', HINT = 'nl:not_found';
    END IF;
    IF NEW.derived_from_id IS NOT NULL OR src.organization_id IS DISTINCT FROM NEW.organization_id
       OR src.jurisdiction_id IS DISTINCT FROM NEW.jurisdiction_id OR src.type <> NEW.type
       OR src.specialty_id <> NEW.specialty_id THEN
      RAISE EXCEPTION 'Version suivante : établissement, juridiction, format et spécialité de la lignée (adaptation = nouvelle lignée)'
        USING ERRCODE = 'check_violation', HINT = 'nl:lineage_scope';
    END IF;
    SELECT max(version_no) INTO v_max FROM questions WHERE lineage_id = NEW.lineage_id;
    IF NEW.version_no <> v_max + 1 THEN
      RAISE EXCEPTION 'Numéro de version de question attendu : % (reçu : %)', v_max + 1, NEW.version_no
        USING ERRCODE = 'check_violation', HINT = 'nl:version_sequence';
    END IF;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_questions_10_insert BEFORE INSERT ON questions FOR EACH ROW EXECUTE FUNCTION nl_question_insert();

CREATE OR REPLACE FUNCTION nl_question_update() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_actor uuid; v_sha char(64);
BEGIN
  IF NEW.id <> OLD.id OR NEW.lineage_id <> OLD.lineage_id OR NEW.version_no <> OLD.version_no
     OR NEW.derived_from_id IS DISTINCT FROM OLD.derived_from_id OR NEW.author_id IS DISTINCT FROM OLD.author_id
     OR NEW.organization_id IS DISTINCT FROM OLD.organization_id OR NEW.jurisdiction_id IS DISTINCT FROM OLD.jurisdiction_id
     OR NEW.type <> OLD.type OR NEW.specialty_id <> OLD.specialty_id OR NEW.created_at <> OLD.created_at THEN
    RAISE EXCEPTION 'Identité d''une version de question non modifiable' USING ERRCODE = 'check_violation', HINT = 'nl:immutable';
  END IF;
  IF NEW.status = OLD.status THEN
    IF OLD.status <> 'draft' THEN
      RAISE EXCEPTION 'Version de question en état « % » : modification interdite, créer une nouvelle version', OLD.status
        USING ERRCODE = 'check_violation', HINT = 'nl:not_draft';
    END IF;
    IF num_nonnulls(NEW.reviewed_by, NEW.reviewed_at, NEW.published_by, NEW.published_at, NEW.archived_at,
                    NEW.content_sha256, NEW.submitted_at) > 0 THEN
      RAISE EXCEPTION 'Un brouillon de question ne porte aucune trace de relecture' USING ERRCODE = 'check_violation',
        HINT = 'nl:forged_review';
    END IF;
    RETURN NEW;
  END IF;
  IF NOT nl_transition_allowed(OLD.status, NEW.status) THEN
    RAISE EXCEPTION 'Transition interdite : % → %', OLD.status, NEW.status USING ERRCODE = 'check_violation',
      HINT = 'nl:transition_forbidden';
  END IF;
  -- Une transition ne modifie aucun contenu.
  IF (to_jsonb(NEW) - ARRAY['status','submitted_at','reviewed_by','reviewed_at','content_sha256','next_review_due',
                            'published_by','published_at','archived_at','updated_at'])
     <> (to_jsonb(OLD) - ARRAY['status','submitted_at','reviewed_by','reviewed_at','content_sha256','next_review_due',
                               'published_by','published_at','archived_at','updated_at']) THEN
    RAISE EXCEPTION 'Une transition ne modifie pas le contenu' USING ERRCODE = 'check_violation', HINT = 'nl:immutable';
  END IF;
  IF (NEW.reviewed_by IS DISTINCT FROM OLD.reviewed_by OR NEW.reviewed_at IS DISTINCT FROM OLD.reviewed_at
      OR NEW.content_sha256 IS DISTINCT FROM OLD.content_sha256) AND NEW.status <> 'approved' THEN
    RAISE EXCEPTION 'Champs de relecture non modifiables hors approbation' USING ERRCODE = 'check_violation',
      HINT = 'nl:forged_review';
  END IF;
  IF NEW.next_review_due IS DISTINCT FROM OLD.next_review_due AND NEW.status <> 'approved' THEN
    RAISE EXCEPTION 'Prochaine révision fixée à l''approbation seulement' USING ERRCODE = 'check_violation', HINT = 'nl:immutable';
  END IF;
  IF (NEW.published_by IS DISTINCT FROM OLD.published_by OR NEW.published_at IS DISTINCT FROM OLD.published_at)
     AND NEW.status <> 'published' THEN
    RAISE EXCEPTION 'Champs de publication non modifiables hors publication' USING ERRCODE = 'check_violation',
      HINT = 'nl:forged_review';
  END IF;

  v_actor := nl_actor();
  PERFORM nl_check_transition_actor(OLD.status, NEW.status, v_actor, OLD.organization_id, OLD.author_id);
  IF NEW.status = 'medical_review' THEN
    PERFORM nl_question_validate(OLD.id);
    NEW.submitted_at := now();
  ELSIF OLD.status = 'medical_review' AND NEW.status = 'draft' THEN
    IF length(btrim(coalesce(current_setting('nl.decision_comment', true), ''))) < 5 THEN
      RAISE EXCEPTION 'Demande de modifications : motif obligatoire (nl.decision_comment)'
        USING ERRCODE = 'check_violation', HINT = 'nl:comment_required';
    END IF;
    NEW.submitted_at := NULL;
  ELSIF NEW.status = 'approved' THEN
    PERFORM nl_question_validate(OLD.id);
    IF NEW.next_review_due IS NULL OR NEW.next_review_due <= current_date THEN
      RAISE EXCEPTION 'Approbation : date de prochaine révision future obligatoire' USING ERRCODE = 'check_violation',
        HINT = 'nl:review_due_required';
    END IF;
    NEW.reviewed_by := v_actor;
    NEW.reviewed_at := now();
    NEW.content_sha256 := nl_question_sha256(OLD.id);
  ELSIF NEW.status = 'published' THEN
    v_sha := nl_question_sha256(OLD.id);
    IF v_sha IS DISTINCT FROM OLD.content_sha256 THEN
      RAISE EXCEPTION 'Publication refusée : la version de question a changé depuis son approbation'
        USING ERRCODE = 'check_violation', HINT = 'nl:tampered';
    END IF;
    NEW.published_by := v_actor;
    NEW.published_at := now();
  ELSIF NEW.status = 'archived' THEN
    IF EXISTS (SELECT 1 FROM quiz_questions qq WHERE qq.question_id = OLD.id
                 AND nl_quiz_version_in_published_release(qq.quiz_version_id)) THEN
      RAISE EXCEPTION 'Version de question citée par une édition publiée : archivage refusé'
        USING ERRCODE = 'check_violation', HINT = 'nl:in_use';
    END IF;
    NEW.archived_at := now();
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_questions_20_workflow BEFORE UPDATE ON questions FOR EACH ROW EXECUTE FUNCTION nl_question_update();

CREATE OR REPLACE FUNCTION nl_question_log() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  PERFORM nl_log_decision('question_version', NEW.id, OLD.status, NEW.status, NEW.organization_id,
                          coalesce(NEW.content_sha256, nl_question_sha256(NEW.id)));
  RETURN NULL;
END $$;
CREATE TRIGGER trg_questions_90_log AFTER UPDATE OF status ON questions
  FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status) EXECUTE FUNCTION nl_question_log();

-- Suppression : un brouillon seulement (ses options, sources et objectifs d'abord, RESTRICT).
CREATE OR REPLACE FUNCTION nl_question_delete() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.status <> 'draft' THEN
    RAISE EXCEPTION 'Version de question « % » non supprimable : historique éditorial', OLD.status
      USING ERRCODE = 'check_violation', HINT = 'nl:history';
  END IF;
  RETURN OLD;
END $$;
CREATE TRIGGER trg_questions_delete BEFORE DELETE ON questions FOR EACH ROW EXECUTE FUNCTION nl_question_delete();

-- Éléments d'une version (options, sources) : modifiables en brouillon seulement, version verrouillée
-- (FOR SHARE : sérialisé avec la soumission et l'approbation, qui verrouillent la ligne en écriture).
CREATE OR REPLACE FUNCTION nl_question_items_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_status text; v_q uuid := CASE WHEN TG_OP = 'DELETE' THEN OLD.question_id ELSE NEW.question_id END;
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.question_id <> OLD.question_id THEN
    RAISE EXCEPTION 'Rattachement d''un élément à une version de question non modifiable'
      USING ERRCODE = 'check_violation', HINT = 'nl:immutable';
  END IF;
  SELECT status INTO v_status FROM questions WHERE id = v_q FOR SHARE;
  IF v_status IS NOT NULL AND v_status <> 'draft' THEN
    RAISE EXCEPTION 'Version de question « % » : élément non modifiable (créer une nouvelle version)', v_status
      USING ERRCODE = 'check_violation', HINT = 'nl:not_draft';
  END IF;
  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END $$;
CREATE TRIGGER trg_answers_guard BEFORE INSERT OR UPDATE OR DELETE ON answers
  FOR EACH ROW EXECUTE FUNCTION nl_question_items_guard();
CREATE TRIGGER trg_question_references_guard BEFORE INSERT OR UPDATE OR DELETE ON question_references
  FOR EACH ROW EXECUTE FUNCTION nl_question_items_guard();

-- -----------------------------------------------------------------------------
-- 4. Liens figés version de question → objectif pédagogique (Q-V1b ; arbitrage du 2026-12-02)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION nl_question_objectives_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  q   questions%ROWTYPE;
  v_q uuid := CASE WHEN TG_OP = 'DELETE' THEN OLD.question_id ELSE NEW.question_id END;
  m   modules%ROWTYPE;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    RAISE EXCEPTION 'Lien question → objectif non modifiable (le détacher puis en créer un autre)'
      USING ERRCODE = 'check_violation', HINT = 'nl:immutable';
  END IF;
  SELECT * INTO q FROM questions WHERE id = v_q FOR SHARE;           -- course rattachement / gel
  IF q.status IS DISTINCT FROM 'draft' THEN
    RAISE EXCEPTION 'Version de question « % » : objectifs figés (créer une nouvelle version)', q.status
      USING ERRCODE = 'check_violation', HINT = 'nl:not_draft';
  END IF;
  IF TG_OP = 'INSERT' THEN
    SELECT m2.* INTO m FROM learning_objectives o JOIN modules m2 ON m2.id = o.module_id WHERE o.id = NEW.objective_id;
    -- Isolation : objectif d'un module public, ou du même établissement que la question.
    IF m.organization_id IS NOT NULL AND m.organization_id IS DISTINCT FROM q.organization_id THEN
      RAISE EXCEPTION 'Objectif d''un autre établissement' USING ERRCODE = 'check_violation', HINT = 'nl:organization_scope';
    END IF;
    -- Compatibilité pédagogique : même spécialité que la question.
    IF m.specialty_id IS DISTINCT FROM q.specialty_id THEN
      RAISE EXCEPTION 'Objectif d''une autre spécialité que la question' USING ERRCODE = 'check_violation',
        HINT = 'nl:incompatible_objective';
    END IF;
    IF NOT nl_is_privileged_session() AND (NEW.linked_by IS DISTINCT FROM nullif(current_setting('nl.actor_id', true), '')::uuid) THEN
      RAISE EXCEPTION 'Auteur du lien : acteur déclaré' USING ERRCODE = 'insufficient_privilege', HINT = 'nl:forbidden';
    END IF;
  END IF;
  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END $$;
CREATE TRIGGER trg_question_objectives_guard BEFORE INSERT OR UPDATE OR DELETE ON question_objectives
  FOR EACH ROW EXECUTE FUNCTION nl_question_objectives_guard();
CREATE TRIGGER trg_question_objectives_no_truncate BEFORE TRUNCATE ON question_objectives
  FOR EACH STATEMENT EXECUTE FUNCTION nl_forbid_modification();

-- Référentiel figé : un objectif cité par une version non brouillon (question ou objectif essentiel d'une
-- version de quiz) n'est plus modifiable ni supprimable.
CREATE OR REPLACE FUNCTION nl_learning_objective_frozen_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM question_objectives qo JOIN questions q ON q.id = qo.question_id
              WHERE qo.objective_id = OLD.id AND q.status <> 'draft')
     OR EXISTS (SELECT 1 FROM quiz_versions qv WHERE OLD.id = ANY (qv.essential_objective_ids) AND qv.status <> 'draft') THEN
    RAISE EXCEPTION 'Objectif pédagogique cité par une version figée : non modifiable' USING ERRCODE = 'check_violation',
      HINT = 'nl:in_use';
  END IF;
  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END $$;
CREATE TRIGGER trg_learning_objectives_frozen BEFORE UPDATE OR DELETE ON learning_objectives
  FOR EACH ROW EXECUTE FUNCTION nl_learning_objective_frozen_guard();

-- -----------------------------------------------------------------------------
-- 5. Quiz : identité (quizzes, colonnes de politique Phase 1 inertes) et versions (quiz_versions)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION nl_quiz_identity_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.pass_mark_pct IS DISTINCT FROM OLD.pass_mark_pct OR NEW.shuffle IS DISTINCT FROM OLD.shuffle
     OR NEW.status IS DISTINCT FROM OLD.status OR NEW.module_id <> OLD.module_id
     OR NEW.lesson_id IS DISTINCT FROM OLD.lesson_id THEN
    RAISE EXCEPTION 'Quiz : politique portée par quiz_versions ; module et colonnes Phase 1 non modifiables'
      USING ERRCODE = 'check_violation', HINT = 'nl:immutable';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_quizzes_10_identity BEFORE UPDATE ON quizzes FOR EACH ROW EXECUTE FUNCTION nl_quiz_identity_guard();
CREATE OR REPLACE FUNCTION nl_quiz_delete() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM quiz_versions WHERE quiz_id = OLD.id) THEN
    RAISE EXCEPTION 'Quiz versionné non supprimable' USING ERRCODE = 'check_violation', HINT = 'nl:history';
  END IF;
  RETURN OLD;
END $$;
CREATE TRIGGER trg_quizzes_delete BEFORE DELETE ON quizzes FOR EACH ROW EXECUTE FUNCTION nl_quiz_delete();
COMMENT ON COLUMN quizzes.pass_mark_pct IS 'Inerte depuis 0013 : le seuil figé est quiz_versions.pass_threshold_bp';

-- quiz_questions : rattachée à une VERSION de quiz (clé composée), PK (version, question).
ALTER TABLE quiz_questions ADD COLUMN quiz_version_id uuid NOT NULL;
ALTER TABLE quiz_questions DROP CONSTRAINT quiz_questions_pkey,
  ADD CONSTRAINT quiz_questions_pkey PRIMARY KEY (quiz_version_id, question_id),
  ADD CONSTRAINT fk_quiz_questions_version FOREIGN KEY (quiz_version_id, quiz_id)
    REFERENCES quiz_versions (id, quiz_id) ON DELETE RESTRICT,
  ADD CONSTRAINT uq_quiz_questions_position UNIQUE (quiz_version_id, position) DEFERRABLE INITIALLY DEFERRED,
  ADD CONSTRAINT ck_quiz_questions_points_bound CHECK (points <= 9999.99);
CREATE INDEX ix_quiz_questions_question ON quiz_questions (question_id);

CREATE OR REPLACE FUNCTION nl_quiz_org(p_quiz uuid) RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT m.organization_id FROM quizzes q JOIN modules m ON m.id = q.module_id WHERE q.id = p_quiz
$$;

-- Empreinte d'une version de quiz : politique figée, objectifs essentiels, questions (empreintes) et barème.
CREATE OR REPLACE FUNCTION nl_quiz_version_sha256(p_id uuid) RETURNS char(64) LANGUAGE sql STABLE AS $$
  SELECT encode(digest(
           v.quiz_id::text || chr(31) || v.version_no || chr(31) || v.mode || chr(31) || v.pass_threshold_bp || chr(31) ||
           v.max_attempts || chr(31) || coalesce(v.time_limit_seconds::text, '-') || chr(31) || v.shuffle_questions || chr(31) ||
           v.shuffle_options || chr(31) || coalesce(v.min_valid_questions::text, '-') || chr(31) || v.grading_rule || chr(31) ||
           coalesce((SELECT string_agg(x::text, ',' ORDER BY x) FROM unnest(v.essential_objective_ids) x), '') || chr(31) ||
           coalesce((SELECT string_agg(qq.position || ':' || qq.question_id || ':' || qq.points || ':' ||
                                       coalesce(q.content_sha256, '-'), ',' ORDER BY qq.position)
                     FROM quiz_questions qq JOIN questions q ON q.id = qq.question_id
                     WHERE qq.quiz_version_id = v.id), ''),
           'sha256'), 'hex')
  FROM quiz_versions v WHERE v.id = p_id
$$;

-- Validité pédagogique d'une version (Q-V1, Q-V2) : questions valides (non retirées) ≥ minimum figé et chaque
-- objectif essentiel couvert par au moins une question valide. Déterminable sur un référentiel figé.
CREATE OR REPLACE FUNCTION nl_quiz_version_validity(p_quiz_version uuid)
RETURNS TABLE (valid_questions integer, min_valid integer, uncovered_objectives uuid[], valid boolean)
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  WITH v AS (SELECT * FROM quiz_versions WHERE id = p_quiz_version),
       live AS (SELECT qq.question_id FROM quiz_questions qq
                 WHERE qq.quiz_version_id = p_quiz_version
                   AND NOT EXISTS (SELECT 1 FROM question_safety_retractions r WHERE r.question_id = qq.question_id)),
       unc AS (SELECT coalesce(array_agg(e ORDER BY e), '{}') AS ids FROM v, unnest(v.essential_objective_ids) e
                WHERE NOT EXISTS (SELECT 1 FROM question_objectives qo JOIN live ON live.question_id = qo.question_id
                                   WHERE qo.objective_id = e))
  SELECT (SELECT count(*) FROM live)::integer,
         (SELECT coalesce(min_valid_questions, least(5, (SELECT count(*) FROM quiz_questions
                                                           WHERE quiz_version_id = p_quiz_version))::smallint) FROM v)::integer,
         (SELECT ids FROM unc),
         (SELECT count(*) FROM live) > 0
           AND (SELECT count(*) FROM live) >= (SELECT coalesce(min_valid_questions, 1) FROM v)
           AND cardinality((SELECT ids FROM unc)) = 0
$$;

CREATE OR REPLACE FUNCTION nl_quiz_version_validate(p_id uuid, p_stage text, p_reviewer uuid) RETURNS void
LANGUAGE plpgsql STABLE AS $$
DECLARE v quiz_versions%ROWTYPE; q record; n integer; v_module uuid;
BEGIN
  SELECT * INTO v FROM quiz_versions WHERE id = p_id;
  SELECT module_id INTO v_module FROM quizzes WHERE id = v.quiz_id;
  SELECT count(*) INTO n FROM quiz_questions WHERE quiz_version_id = p_id;
  IF n NOT BETWEEN 1 AND 200 THEN
    RAISE EXCEPTION 'Version de quiz : 1 à 200 questions (reçu %)', n USING ERRCODE = 'check_violation',
      HINT = 'nl:invalid_structure';
  END IF;
  IF v.min_valid_questions IS NOT NULL AND v.min_valid_questions > n THEN
    RAISE EXCEPTION 'Minimum de questions valides (%) supérieur au nombre de questions (%)', v.min_valid_questions, n
      USING ERRCODE = 'check_violation', HINT = 'nl:invalid_min_valid';
  END IF;
  IF EXISTS (SELECT 1 FROM unnest(v.essential_objective_ids) e
              WHERE NOT EXISTS (SELECT 1 FROM learning_objectives o WHERE o.id = e AND o.module_id = v_module)) THEN
    RAISE EXCEPTION 'Objectif essentiel hors du module du quiz' USING ERRCODE = 'check_violation',
      HINT = 'nl:incompatible_objective';
  END IF;
  IF EXISTS (SELECT 1 FROM quiz_questions qq JOIN questions x ON x.id = qq.question_id
              WHERE qq.quiz_version_id = p_id GROUP BY x.lineage_id HAVING count(*) > 1) THEN
    RAISE EXCEPTION 'Deux versions d''une même question dans la version de quiz' USING ERRCODE = 'check_violation',
      HINT = 'nl:duplicate_question';
  END IF;
  FOR q IN SELECT x.id, x.status, x.content_sha256, x.author_id FROM quiz_questions qq JOIN questions x ON x.id = qq.question_id
            WHERE qq.quiz_version_id = p_id LOOP
    IF p_stage = 'submit' AND q.status NOT IN ('medical_review', 'approved', 'published') THEN
      RAISE EXCEPTION 'Soumission impossible : version de question % encore en « % »', q.id, q.status
        USING ERRCODE = 'check_violation', HINT = 'nl:unsubmitted_component';
    END IF;
    IF p_stage IN ('approve', 'publish') THEN
      IF q.status NOT IN ('approved', 'published') OR q.content_sha256 IS DISTINCT FROM nl_question_sha256(q.id) THEN
        RAISE EXCEPTION 'Version de question % non approuvée ou modifiée', q.id USING ERRCODE = 'check_violation',
          HINT = 'nl:unapproved_component';
      END IF;
    END IF;
    IF p_reviewer IS NOT NULL AND q.author_id = p_reviewer THEN
      RAISE EXCEPTION 'Indépendance : le relecteur est l''auteur de la version de question % incluse', q.id
        USING ERRCODE = 'check_violation', HINT = 'nl:reviewer_not_independent';
    END IF;
  END LOOP;
  IF p_stage IN ('approve', 'publish') AND NOT (SELECT x.valid FROM nl_quiz_version_validity(p_id) x) THEN
    RAISE EXCEPTION 'Version de quiz pédagogiquement invalide (minimum ou couverture des objectifs essentiels)'
      USING ERRCODE = 'check_violation', HINT = 'nl:quiz_invalid';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION nl_quiz_version_insert() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_max integer;
BEGIN
  IF NEW.status <> 'draft' THEN
    RAISE EXCEPTION 'Une version de quiz naît en brouillon (reçu : %)', NEW.status USING ERRCODE = 'check_violation',
      HINT = 'nl:born_draft';
  END IF;
  IF num_nonnulls(NEW.reviewed_by, NEW.reviewed_at, NEW.published_by, NEW.published_at, NEW.archived_at,
                  NEW.content_sha256, NEW.submitted_at) > 0 THEN
    RAISE EXCEPTION 'Un brouillon de version de quiz ne porte aucune trace de relecture' USING ERRCODE = 'check_violation',
      HINT = 'nl:forged_review';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('nl_quiz_version_' || NEW.quiz_id::text));
  SELECT max(version_no) INTO v_max FROM quiz_versions WHERE quiz_id = NEW.quiz_id;
  IF NEW.version_no <> coalesce(v_max, 0) + 1 THEN
    RAISE EXCEPTION 'Numéro de version de quiz attendu : % (reçu : %)', coalesce(v_max, 0) + 1, NEW.version_no
      USING ERRCODE = 'check_violation', HINT = 'nl:version_sequence';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_quiz_versions_10_insert BEFORE INSERT ON quiz_versions FOR EACH ROW EXECUTE FUNCTION nl_quiz_version_insert();

CREATE OR REPLACE FUNCTION nl_quiz_version_update() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_actor uuid; v_org uuid := nl_quiz_org(OLD.quiz_id); v_sha char(64); n integer;
BEGIN
  IF NEW.id <> OLD.id OR NEW.quiz_id <> OLD.quiz_id OR NEW.version_no <> OLD.version_no
     OR NEW.author_id <> OLD.author_id OR NEW.created_at <> OLD.created_at THEN
    RAISE EXCEPTION 'Identité d''une version de quiz non modifiable' USING ERRCODE = 'check_violation', HINT = 'nl:immutable';
  END IF;
  IF NEW.status = OLD.status THEN
    IF OLD.status <> 'draft' THEN
      RAISE EXCEPTION 'Version de quiz en état « % » : politique figée, créer une nouvelle version', OLD.status
        USING ERRCODE = 'check_violation', HINT = 'nl:not_draft';
    END IF;
    IF num_nonnulls(NEW.reviewed_by, NEW.reviewed_at, NEW.published_by, NEW.published_at, NEW.archived_at,
                    NEW.content_sha256, NEW.submitted_at) > 0 THEN
      RAISE EXCEPTION 'Un brouillon de version de quiz ne porte aucune trace de relecture' USING ERRCODE = 'check_violation',
        HINT = 'nl:forged_review';
    END IF;
    -- Q-M1 : une version rattachée comme quiz OBLIGATOIRE reste en mode assessment.
    IF NEW.mode = 'training' AND EXISTS (SELECT 1 FROM module_version_quizzes WHERE quiz_version_id = OLD.id AND required) THEN
      RAISE EXCEPTION 'Quiz obligatoire : mode assessment exigé (Q-M1)' USING ERRCODE = 'check_violation',
        HINT = 'nl:required_needs_assessment';
    END IF;
    RETURN NEW;
  END IF;
  IF NOT nl_transition_allowed(OLD.status, NEW.status) THEN
    RAISE EXCEPTION 'Transition interdite : % → %', OLD.status, NEW.status USING ERRCODE = 'check_violation',
      HINT = 'nl:transition_forbidden';
  END IF;
  IF (to_jsonb(NEW) - ARRAY['status','submitted_at','reviewed_by','reviewed_at','content_sha256','min_valid_questions',
                            'published_by','published_at','archived_at','updated_at'])
     <> (to_jsonb(OLD) - ARRAY['status','submitted_at','reviewed_by','reviewed_at','content_sha256','min_valid_questions',
                               'published_by','published_at','archived_at','updated_at'])
     OR (NEW.min_valid_questions IS DISTINCT FROM OLD.min_valid_questions AND NEW.status <> 'medical_review') THEN
    RAISE EXCEPTION 'Une transition ne modifie pas la politique' USING ERRCODE = 'check_violation', HINT = 'nl:immutable';
  END IF;
  IF (NEW.reviewed_by IS DISTINCT FROM OLD.reviewed_by OR NEW.reviewed_at IS DISTINCT FROM OLD.reviewed_at
      OR NEW.content_sha256 IS DISTINCT FROM OLD.content_sha256) AND NEW.status <> 'approved' THEN
    RAISE EXCEPTION 'Champs de relecture non modifiables hors approbation' USING ERRCODE = 'check_violation',
      HINT = 'nl:forged_review';
  END IF;
  IF (NEW.published_by IS DISTINCT FROM OLD.published_by OR NEW.published_at IS DISTINCT FROM OLD.published_at)
     AND NEW.status <> 'published' THEN
    RAISE EXCEPTION 'Champs de publication non modifiables hors publication' USING ERRCODE = 'check_violation',
      HINT = 'nl:forged_review';
  END IF;
  v_actor := nl_actor();
  PERFORM nl_check_transition_actor(OLD.status, NEW.status, v_actor, v_org, OLD.author_id);
  IF NEW.status = 'medical_review' THEN
    PERFORM nl_quiz_version_validate(OLD.id, 'submit', NULL);
    SELECT count(*) INTO n FROM quiz_questions WHERE quiz_version_id = OLD.id;
    NEW.min_valid_questions := coalesce(OLD.min_valid_questions, least(5, n));   -- défaut figé à la soumission
    NEW.submitted_at := now();
  ELSIF OLD.status = 'medical_review' AND NEW.status = 'draft' THEN
    IF length(btrim(coalesce(current_setting('nl.decision_comment', true), ''))) < 5 THEN
      RAISE EXCEPTION 'Demande de modifications : motif obligatoire (nl.decision_comment)'
        USING ERRCODE = 'check_violation', HINT = 'nl:comment_required';
    END IF;
    NEW.submitted_at := NULL;
  ELSIF NEW.status = 'approved' THEN
    PERFORM nl_quiz_version_validate(OLD.id, 'approve', v_actor);
    NEW.reviewed_by := v_actor;
    NEW.reviewed_at := now();
    NEW.content_sha256 := nl_quiz_version_sha256(OLD.id);
  ELSIF NEW.status = 'published' THEN
    v_sha := nl_quiz_version_sha256(OLD.id);
    IF v_sha IS DISTINCT FROM OLD.content_sha256 THEN
      RAISE EXCEPTION 'Publication refusée : la version de quiz a changé depuis son approbation'
        USING ERRCODE = 'check_violation', HINT = 'nl:tampered';
    END IF;
    PERFORM nl_quiz_version_validate(OLD.id, 'publish', OLD.reviewed_by);
    NEW.published_by := v_actor;
    NEW.published_at := now();
  ELSIF NEW.status = 'archived' THEN
    IF nl_quiz_version_in_published_release(OLD.id) THEN
      RAISE EXCEPTION 'Version de quiz citée par une édition publiée : archivage refusé' USING ERRCODE = 'check_violation',
        HINT = 'nl:in_use';
    END IF;
    NEW.archived_at := now();
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_quiz_versions_20_workflow BEFORE UPDATE ON quiz_versions FOR EACH ROW EXECUTE FUNCTION nl_quiz_version_update();

-- Publication d'une version de quiz : ses versions de question approuvées passent « publiées » (même acteur).
CREATE OR REPLACE FUNCTION nl_quiz_version_after() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  PERFORM nl_log_decision('quiz_version', NEW.id, OLD.status, NEW.status, nl_quiz_org(NEW.quiz_id),
                          coalesce(NEW.content_sha256, nl_quiz_version_sha256(NEW.id)));
  IF NEW.status = 'published' THEN
    UPDATE questions SET status = 'published'
     WHERE status = 'approved' AND id IN (SELECT question_id FROM quiz_questions WHERE quiz_version_id = NEW.id);
  END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER trg_quiz_versions_90_after AFTER UPDATE OF status ON quiz_versions
  FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status) EXECUTE FUNCTION nl_quiz_version_after();

CREATE OR REPLACE FUNCTION nl_quiz_version_delete() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.status <> 'draft' THEN
    RAISE EXCEPTION 'Version de quiz « % » non supprimable : historique éditorial', OLD.status
      USING ERRCODE = 'check_violation', HINT = 'nl:history';
  END IF;
  RETURN OLD;
END $$;
CREATE TRIGGER trg_quiz_versions_delete BEFORE DELETE ON quiz_versions FOR EACH ROW EXECUTE FUNCTION nl_quiz_version_delete();
CREATE TRIGGER trg_quiz_versions_no_truncate BEFORE TRUNCATE ON quiz_versions
  FOR EACH STATEMENT EXECUTE FUNCTION nl_forbid_modification();

-- Questions d'une version : brouillon seulement, version verrouillée ; même établissement (garde 0003 conservée).
CREATE OR REPLACE FUNCTION nl_quiz_questions_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_status text; v_qv uuid := CASE WHEN TG_OP = 'DELETE' THEN OLD.quiz_version_id ELSE NEW.quiz_version_id END;
BEGIN
  IF TG_OP = 'UPDATE' AND (NEW.quiz_version_id <> OLD.quiz_version_id OR NEW.question_id <> OLD.question_id) THEN
    RAISE EXCEPTION 'Rattachement d''une question à une version de quiz non modifiable' USING ERRCODE = 'check_violation',
      HINT = 'nl:immutable';
  END IF;
  SELECT status INTO v_status FROM quiz_versions WHERE id = v_qv FOR SHARE;
  IF v_status IS NOT NULL AND v_status <> 'draft' THEN
    RAISE EXCEPTION 'Version de quiz « % » : questions et barème figés', v_status USING ERRCODE = 'check_violation',
      HINT = 'nl:not_draft';
  END IF;
  IF TG_OP = 'INSERT' AND (SELECT count(*) FROM quiz_questions WHERE quiz_version_id = NEW.quiz_version_id) >= 200 THEN
    RAISE EXCEPTION 'Version de quiz : 200 questions au plus' USING ERRCODE = 'check_violation', HINT = 'nl:invalid_structure';
  END IF;
  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END $$;
CREATE TRIGGER trg_quiz_questions_05_guard BEFORE INSERT OR UPDATE OR DELETE ON quiz_questions
  FOR EACH ROW EXECUTE FUNCTION nl_quiz_questions_guard();

-- -----------------------------------------------------------------------------
-- 6. Rattachement version de module → version de quiz (module_version_quizzes) ; Q-M1
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION nl_module_version_quizzes_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_status text; v_mode text;
        v_mv uuid := CASE WHEN TG_OP = 'DELETE' THEN OLD.module_version_id ELSE NEW.module_version_id END;
BEGIN
  IF TG_OP = 'UPDATE' AND (NEW.module_version_id <> OLD.module_version_id OR NEW.quiz_version_id <> OLD.quiz_version_id) THEN
    RAISE EXCEPTION 'Rattachement d''un quiz à une version de module non modifiable' USING ERRCODE = 'check_violation',
      HINT = 'nl:immutable';
  END IF;
  SELECT status INTO v_status FROM module_versions WHERE id = v_mv FOR SHARE;
  IF v_status IS NOT NULL AND v_status <> 'draft' THEN
    RAISE EXCEPTION 'Contenu d''une version de module « % » non modifiable', v_status USING ERRCODE = 'check_violation',
      HINT = 'nl:not_draft';
  END IF;
  IF TG_OP <> 'DELETE' AND NEW.required THEN
    SELECT mode INTO v_mode FROM quiz_versions WHERE id = NEW.quiz_version_id FOR SHARE;
    IF v_mode <> 'assessment' THEN
      RAISE EXCEPTION 'Quiz obligatoire : mode assessment exigé (Q-M1)' USING ERRCODE = 'check_violation',
        HINT = 'nl:required_needs_assessment';
    END IF;
  END IF;
  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END $$;
CREATE TRIGGER trg_module_version_quizzes_guard BEFORE INSERT OR UPDATE OR DELETE ON module_version_quizzes
  FOR EACH ROW EXECUTE FUNCTION nl_module_version_quizzes_guard();

-- Empreinte d'une version de module : quiz cités ajoutés SANS changer l'empreinte des versions sans quiz.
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
                     WHERE ml.module_version_id = mv.id), '') ||
           coalesce(chr(30) || (SELECT string_agg(mq.position || ':' || mq.quiz_version_id || ':' || mq.required || ':' ||
                                                  coalesce(mq.lesson_id::text, '-') || ':' ||
                                                  coalesce(qv.content_sha256, '-'), ',' ORDER BY mq.position)
                                FROM module_version_quizzes mq JOIN quiz_versions qv ON qv.id = mq.quiz_version_id
                                WHERE mq.module_version_id = mv.id), ''),
           'sha256'), 'hex')
  FROM module_versions mv WHERE mv.id = p_id
$$;

-- Transitions d'une version de module : contrôle des quiz cités (le déclencheur 20 de 0006 reste inchangé).
CREATE OR REPLACE FUNCTION nl_module_version_assessments() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE qv record; v_stage text;
BEGIN
  v_stage := CASE NEW.status WHEN 'medical_review' THEN 'submit' WHEN 'approved' THEN 'approve'
                             WHEN 'published' THEN 'publish' END;
  IF v_stage IS NULL THEN RETURN NEW; END IF;
  -- Colonnes explicites et aucun verrou : exécuté avec les droits de l'appelant (nl_api publie les éditions) ;
  -- une version de quiz approuvée est immuable, le contrôle de l'approbation suffit.
  FOR qv IN SELECT v.id, v.status, v.mode, v.author_id, v.content_sha256, mq.required
              FROM module_version_quizzes mq JOIN quiz_versions v ON v.id = mq.quiz_version_id
             WHERE mq.module_version_id = OLD.id ORDER BY mq.position LOOP
    IF v_stage = 'submit' AND qv.status NOT IN ('medical_review', 'approved', 'published') THEN
      RAISE EXCEPTION 'Soumission impossible : version de quiz % encore en « % »', qv.id, qv.status
        USING ERRCODE = 'check_violation', HINT = 'nl:unsubmitted_component';
    END IF;
    IF v_stage IN ('approve', 'publish') THEN
      IF qv.status NOT IN ('approved', 'published') OR qv.content_sha256 IS DISTINCT FROM nl_quiz_version_sha256(qv.id) THEN
        RAISE EXCEPTION 'Version de quiz % non approuvée ou modifiée', qv.id USING ERRCODE = 'check_violation',
          HINT = 'nl:unapproved_component';
      END IF;
      IF NOT (SELECT x.valid FROM nl_quiz_version_validity(qv.id) x) THEN
        RAISE EXCEPTION 'Version de quiz % pédagogiquement invalide', qv.id USING ERRCODE = 'check_violation',
          HINT = 'nl:quiz_invalid';
      END IF;
    END IF;
    IF qv.required AND qv.mode <> 'assessment' THEN
      RAISE EXCEPTION 'Quiz obligatoire : mode assessment exigé (Q-M1)' USING ERRCODE = 'check_violation',
        HINT = 'nl:required_needs_assessment';
    END IF;
    IF v_stage = 'approve' AND qv.author_id = nl_actor() THEN
      RAISE EXCEPTION 'Indépendance : le relecteur est l''auteur de la version de quiz % incluse', qv.id
        USING ERRCODE = 'check_violation', HINT = 'nl:reviewer_not_independent';
    END IF;
  END LOOP;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_module_versions_30_assessments BEFORE UPDATE OF status ON module_versions
  FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status) EXECUTE FUNCTION nl_module_version_assessments();

-- Publication d'une version de module : ses versions de quiz approuvées passent « publiées » (même acteur).
-- La publication d'une édition est faite par l'API (nl_api), qui n'a aucun droit d'écriture sur les versions de quiz
-- et de question : la cascade passe par une fonction contrôlée, sans effet hors d'une version de module publiée.
-- Les transitions restent soumises à leurs gardes (acteur déclaré, content:publish dans la portée, empreinte).
CREATE OR REPLACE FUNCTION nl_publish_cited_quiz_versions(p_module_version uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE n integer;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM module_versions WHERE id = p_module_version AND status = 'published') THEN
    RETURN 0;
  END IF;
  UPDATE quiz_versions SET status = 'published'
   WHERE status = 'approved'
     AND id IN (SELECT quiz_version_id FROM module_version_quizzes WHERE module_version_id = p_module_version);
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;
CREATE OR REPLACE FUNCTION nl_module_version_publish_quizzes() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM module_version_quizzes WHERE module_version_id = NEW.id) THEN
    PERFORM nl_publish_cited_quiz_versions(NEW.id);
  END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER trg_module_versions_95_publish_quizzes AFTER UPDATE OF status ON module_versions
  FOR EACH ROW WHEN (NEW.status = 'published' AND OLD.status IS DISTINCT FROM NEW.status)
  EXECUTE FUNCTION nl_module_version_publish_quizzes();

-- Validation d'édition étendue (juridiction, établissement, sources des programmes médicaux) : déclencheur ajouté,
-- nl_validate_release_v2 (0006) inchangée.
CREATE OR REPLACE FUNCTION nl_question_has_verified_source(p_question uuid) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT EXISTS (SELECT 1 FROM question_references r JOIN medical_references mr ON mr.id = r.reference_id
                 WHERE r.question_id = p_question AND mr.status = 'active'
                   AND mr.last_verified_at IS NOT NULL AND mr.verified_by IS NOT NULL)
$$;
CREATE OR REPLACE FUNCTION nl_release_assessments() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_prog programs%ROWTYPE; v_jur uuid; q record;
BEGIN
  IF NEW.status NOT IN ('medical_review', 'approved', 'published') THEN RETURN NEW; END IF;
  SELECT * INTO v_prog FROM programs WHERE id = OLD.program_id;
  SELECT jurisdiction_id INTO v_jur FROM professions WHERE id = v_prog.profession_id;
  FOR q IN SELECT DISTINCT x.id, x.jurisdiction_id, x.organization_id FROM program_release_modules rm
             JOIN module_version_quizzes mq ON mq.module_version_id = rm.module_version_id
             JOIN quiz_questions qq ON qq.quiz_version_id = mq.quiz_version_id
             JOIN questions x ON x.id = qq.question_id
            WHERE rm.release_id = OLD.id LOOP
    IF q.jurisdiction_id IS NOT NULL AND q.jurisdiction_id IS DISTINCT FROM v_jur THEN
      RAISE EXCEPTION 'Édition incohérente : version de question % propre à une autre juridiction', q.id
        USING ERRCODE = 'check_violation', HINT = 'nl:incoherent_reference';
    END IF;
    IF q.organization_id IS NOT NULL AND q.organization_id IS DISTINCT FROM v_prog.organization_id THEN
      RAISE EXCEPTION 'Édition incohérente : version de question % d''un autre établissement', q.id
        USING ERRCODE = 'check_violation', HINT = 'nl:organization_scope';
    END IF;
    IF NEW.status IN ('approved', 'published') AND v_prog.is_medical AND NOT nl_question_has_verified_source(q.id) THEN
      RAISE EXCEPTION 'Programme médical : la version de question % ne cite aucune source active et vérifiée', q.id
        USING ERRCODE = 'check_violation', HINT = 'nl:missing_source';
    END IF;
  END LOOP;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_program_releases_30_assessments BEFORE UPDATE OF status ON program_releases
  FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status) EXECUTE FUNCTION nl_release_assessments();

ALTER TABLE editorial_decisions DROP CONSTRAINT ck_editorial_decisions_entity_type,
  ADD CONSTRAINT ck_editorial_decisions_entity_type
    CHECK (entity_type IN ('lesson_version','module_version','program_release','question_version','quiz_version'));

-- -----------------------------------------------------------------------------
-- 7. Retraits de sécurité (question_safety_retractions, ajout seul) — Q-V1, Q-V2
-- -----------------------------------------------------------------------------
CREATE TRIGGER trg_question_safety_retractions_origin BEFORE INSERT ON question_safety_retractions
  FOR EACH ROW EXECUTE FUNCTION nl_guard_privileged_origin();
CREATE TRIGGER trg_question_safety_retractions_append_only BEFORE UPDATE OR DELETE ON question_safety_retractions
  FOR EACH ROW EXECUTE FUNCTION nl_forbid_modification();
CREATE TRIGGER trg_question_safety_retractions_no_truncate BEFORE TRUNCATE ON question_safety_retractions
  FOR EACH STATEMENT EXECUTE FUNCTION nl_forbid_modification();

-- -----------------------------------------------------------------------------
-- 8. Tentatives (exam_attempts), réponses (attempt_responses), journal (attempt_status_events) — ADR-0013
-- -----------------------------------------------------------------------------
ALTER TABLE exam_attempts
  ADD COLUMN enrollment_id     uuid,
  ADD COLUMN release_id        uuid REFERENCES program_releases(id) ON DELETE RESTRICT,
  ADD COLUMN quiz_version_id   uuid,
  ADD COLUMN attempt_no        smallint CHECK (attempt_no IS NULL OR attempt_no BETWEEN 1 AND 1000),
  ADD COLUMN client_request_id uuid,
  ADD COLUMN submit_request_id uuid,
  ADD COLUMN grading_rule      text CHECK (grading_rule IS NULL OR grading_rule IN ('exact_v1')),
  ADD COLUMN voided_reason     text CHECK (voided_reason IS NULL OR voided_reason IN (
                                 'safety_retraction','no_valid_question','enrollment_suspended','enrollment_revoked',
                                 'release_retracted','technical_incident','learner_abandoned')),
  ADD COLUMN quota_imputable   boolean NOT NULL DEFAULT true,
  ADD COLUMN score_units       bigint,
  ADD COLUMN max_units         bigint;
ALTER TABLE exam_attempts
  ADD CONSTRAINT fk_exam_attempts_enrollment FOREIGN KEY (enrollment_id, user_id)
    REFERENCES enrollments (id, user_id) ON DELETE RESTRICT,
  ADD CONSTRAINT fk_exam_attempts_quiz_version FOREIGN KEY (quiz_version_id, quiz_id)
    REFERENCES quiz_versions (id, quiz_id) ON DELETE RESTRICT,
  ADD CONSTRAINT ck_exam_attempts_quiz_context CHECK (quiz_id IS NULL
    OR num_nonnulls(enrollment_id, release_id, quiz_version_id, attempt_no, client_request_id, grading_rule) = 6),
  ADD CONSTRAINT ck_exam_attempts_units CHECK (
    (score_units IS NULL OR score_units >= 0) AND (max_units IS NULL OR max_units BETWEEN 0 AND 168000000000)
    AND (score_units IS NULL OR max_units IS NULL OR score_units <= max_units)),
  ADD CONSTRAINT ck_exam_attempts_graded_units CHECK (status <> 'graded' OR quiz_id IS NULL
    OR (score_units IS NOT NULL AND max_units > 0)),
  ADD CONSTRAINT ck_exam_attempts_voided CHECK ((status = 'voided') = (voided_reason IS NOT NULL)),
  ADD CONSTRAINT ck_exam_attempts_quota CHECK (quota_imputable OR voided_reason IN (
    'safety_retraction','no_valid_question','enrollment_suspended','enrollment_revoked','release_retracted','technical_incident')),
  ADD CONSTRAINT ck_exam_attempts_snapshot CHECK (NOT nl_jsonb_has_answer_key(form_snapshot)),
  ADD CONSTRAINT uq_exam_attempts_client_request UNIQUE (user_id, client_request_id),
  ADD CONSTRAINT uq_exam_attempts_no UNIQUE (enrollment_id, quiz_version_id, attempt_no);
CREATE UNIQUE INDEX ux_exam_attempts_one_in_progress ON exam_attempts (enrollment_id, quiz_version_id)
  WHERE status = 'in_progress' AND quiz_version_id IS NOT NULL;
CREATE INDEX ix_exam_attempts_quiz_version ON exam_attempts (quiz_version_id) WHERE quiz_version_id IS NOT NULL;
COMMENT ON COLUMN exam_attempts.form_snapshot IS 'Formulaire servi à l''apprenant, SANS corrigé (contrainte ck_exam_attempts_snapshot)';
COMMENT ON COLUMN exam_attempts.quota_imputable IS 'Faux seulement pour une annulation non imputable à l''apprenant (traçable)';

CREATE TABLE attempt_status_events (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  attempt_id     uuid NOT NULL REFERENCES exam_attempts(id) ON DELETE RESTRICT,
  kind           text NOT NULL CHECK (kind IN ('transition','question_neutralized','flagged_unreliable','quota_restored')),
  from_status    text,
  to_status      text,
  question_id    uuid REFERENCES questions(id) ON DELETE RESTRICT,
  reason_code    text CHECK (reason_code IS NULL OR reason_code ~ '^[a-z_]{3,40}$'),
  actor_user_id  uuid REFERENCES users(id) ON DELETE RESTRICT,
  created_at     timestamptz NOT NULL DEFAULT clock_timestamp(),
  CHECK (kind <> 'transition' OR to_status IS NOT NULL),
  CHECK (kind <> 'question_neutralized' OR question_id IS NOT NULL)
);
CREATE INDEX ix_attempt_status_events_attempt ON attempt_status_events (attempt_id, created_at);
COMMENT ON TABLE attempt_status_events IS
  'Journal en ajout seul des tentatives (transitions, neutralisations, signalements) ; codes seulement, ni réponse ni corrigé';

-- Écrit par le déclencheur de journal (profondeur ≥ 2) ou par une session d'évaluation ; jamais modifié.
CREATE OR REPLACE FUNCTION nl_attempt_events_origin() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF pg_trigger_depth() < 2 AND NOT nl_is_assessment_session() THEN
    RAISE EXCEPTION 'attempt_status_events est alimentée uniquement par les fonctions d''évaluation'
      USING ERRCODE = 'insufficient_privilege', HINT = 'nl:forbidden';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_attempt_status_events_origin BEFORE INSERT ON attempt_status_events
  FOR EACH ROW EXECUTE FUNCTION nl_attempt_events_origin();
CREATE TRIGGER trg_attempt_status_events_append_only BEFORE UPDATE OR DELETE ON attempt_status_events
  FOR EACH ROW EXECUTE FUNCTION nl_forbid_modification();
CREATE TRIGGER trg_attempt_status_events_no_truncate BEFORE TRUNCATE ON attempt_status_events
  FOR EACH STATEMENT EXECUTE FUNCTION nl_forbid_modification();

-- Garde des tentatives de quiz : origine, contexte pédagogique, quota, transitions Q-A2, immutabilité.
CREATE OR REPLACE FUNCTION nl_exam_attempt_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  e        enrollments%ROWTYPE;
  v        quiz_versions%ROWTYPE;
  v_module uuid;
  v_now    timestamptz;
  n_imp    integer;
  n_all    integer;
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Tentative non supprimable : historique d''évaluation' USING ERRCODE = 'insufficient_privilege',
      HINT = 'nl:history';
  END IF;
  IF NOT nl_is_assessment_session() THEN
    RAISE EXCEPTION 'Tentatives écrites uniquement par les fonctions d''évaluation' USING ERRCODE = 'insufficient_privilege',
      HINT = 'nl:forbidden';
  END IF;
  IF NEW.quiz_id IS NULL THEN
    RETURN NEW;                                                  -- examens Phase 1 : hors périmètre, inchangés
  END IF;

  IF TG_OP = 'INSERT' THEN
    -- Verrou de l'inscription : créations concurrentes et quota sérialisés.
    SELECT * INTO e FROM enrollments WHERE id = NEW.enrollment_id FOR UPDATE;
    IF NOT FOUND OR e.user_id <> NEW.user_id OR e.release_id <> NEW.release_id OR e.status <> 'active' THEN
      RAISE EXCEPTION 'Tentative : inscription active de l''apprenant à cette édition exigée' USING ERRCODE = 'check_violation',
        HINT = 'nl:not_enrolled';
    END IF;
    IF NOT (SELECT a.allowed FROM nl_learning_access(NEW.user_id, NEW.release_id) a) THEN
      RAISE EXCEPTION 'Tentative : accès pédagogique refusé' USING ERRCODE = 'check_violation', HINT = 'nl:access_denied';
    END IF;
    SELECT mq.module_id INTO v_module FROM program_release_modules rm
      JOIN module_version_quizzes mq ON mq.module_version_id = rm.module_version_id
     WHERE rm.release_id = NEW.release_id AND mq.quiz_version_id = NEW.quiz_version_id LIMIT 1;
    IF v_module IS NULL THEN
      RAISE EXCEPTION 'Tentative : version de quiz non citée par l''édition' USING ERRCODE = 'check_violation',
        HINT = 'nl:quiz_not_in_release';
    END IF;
    IF EXISTS (SELECT 1 FROM program_release_prerequisites pr
                WHERE pr.release_id = NEW.release_id AND pr.module_id = v_module
                  AND NOT EXISTS (SELECT 1 FROM student_progress sp WHERE sp.enrollment_id = e.id
                                     AND sp.module_id = pr.prerequisite_module_id AND sp.status = 'completed')) THEN
      RAISE EXCEPTION 'Tentative : prérequis du module non terminés' USING ERRCODE = 'check_violation', HINT = 'nl:prerequisite';
    END IF;
    SELECT * INTO v FROM quiz_versions WHERE id = NEW.quiz_version_id FOR SHARE;
    IF v.status NOT IN ('approved', 'published') THEN
      RAISE EXCEPTION 'Tentative : version de quiz non approuvée' USING ERRCODE = 'check_violation', HINT = 'nl:not_available';
    END IF;
    IF NOT (SELECT x.valid FROM nl_quiz_version_validity(v.id) x) THEN       -- Q-V2 : blocage pédagogique sécurisé
      RAISE EXCEPTION 'Tentative : version de quiz bloquée (retrait de sécurité)' USING ERRCODE = 'check_violation',
        HINT = 'nl:quiz_blocked';
    END IF;
    SELECT count(*) FILTER (WHERE quota_imputable), count(*) INTO n_imp, n_all FROM exam_attempts
     WHERE enrollment_id = NEW.enrollment_id AND quiz_version_id = NEW.quiz_version_id;
    IF EXISTS (SELECT 1 FROM exam_attempts WHERE enrollment_id = NEW.enrollment_id
                 AND quiz_version_id = NEW.quiz_version_id AND passed) THEN
      RAISE EXCEPTION 'Tentative : quiz déjà réussi' USING ERRCODE = 'check_violation', HINT = 'nl:already_passed';
    END IF;
    IF n_imp >= v.max_attempts THEN
      RAISE EXCEPTION 'Tentative : quota atteint (%)', v.max_attempts USING ERRCODE = 'check_violation',
        HINT = 'nl:max_attempts_reached';
    END IF;
    v_now := clock_timestamp();
    IF NEW.status <> 'in_progress' OR num_nonnulls(NEW.submitted_at, NEW.score_points, NEW.max_points, NEW.score_pct,
         NEW.passed, NEW.graded_by, NEW.graded_at, NEW.score_units, NEW.max_units, NEW.voided_reason,
         NEW.submit_request_id) > 0 OR NOT NEW.quota_imputable THEN
      RAISE EXCEPTION 'Une tentative naît en cours, sans résultat' USING ERRCODE = 'check_violation', HINT = 'nl:born_in_progress';
    END IF;
    NEW.attempt_no := n_all + 1;                                  -- quota consommé dès le démarrage
    NEW.started_at := v_now;                                      -- horloge serveur
    NEW.expires_at := CASE WHEN v.time_limit_seconds IS NULL THEN NULL
                           ELSE v_now + make_interval(secs => v.time_limit_seconds) END;
    NEW.grading_rule := v.grading_rule;
    RETURN NEW;
  END IF;

  -- UPDATE
  IF NEW.id <> OLD.id OR NEW.user_id <> OLD.user_id OR NEW.quiz_id IS DISTINCT FROM OLD.quiz_id
     OR NEW.enrollment_id IS DISTINCT FROM OLD.enrollment_id OR NEW.release_id IS DISTINCT FROM OLD.release_id
     OR NEW.quiz_version_id IS DISTINCT FROM OLD.quiz_version_id OR NEW.attempt_no IS DISTINCT FROM OLD.attempt_no
     OR NEW.client_request_id IS DISTINCT FROM OLD.client_request_id OR NEW.started_at <> OLD.started_at
     OR NEW.expires_at IS DISTINCT FROM OLD.expires_at OR NEW.form_snapshot <> OLD.form_snapshot
     OR NEW.grading_rule IS DISTINCT FROM OLD.grading_rule THEN
    RAISE EXCEPTION 'Identité d''une tentative non modifiable' USING ERRCODE = 'check_violation', HINT = 'nl:immutable';
  END IF;
  IF OLD.status IN ('graded', 'voided') THEN
    RAISE EXCEPTION 'Tentative close (« % ») : immuable', OLD.status USING ERRCODE = 'check_violation', HINT = 'nl:attempt_closed';
  END IF;
  IF NEW.status = OLD.status THEN
    RAISE EXCEPTION 'Tentative : seule une transition modifie la ligne' USING ERRCODE = 'check_violation', HINT = 'nl:immutable';
  END IF;
  IF (OLD.status, NEW.status) NOT IN (('in_progress','submitted'), ('in_progress','expired'), ('in_progress','voided'),
                                       ('submitted','graded'), ('expired','graded'),
                                       ('submitted','voided'), ('expired','voided')) THEN
    RAISE EXCEPTION 'Transition de tentative interdite : % → %', OLD.status, NEW.status USING ERRCODE = 'check_violation',
      HINT = 'nl:transition_forbidden';
  END IF;
  v_now := clock_timestamp();
  -- Champs de résultat : écrits seulement par la transition vers graded.
  IF NEW.status <> 'graded' AND (NEW.score_units IS DISTINCT FROM OLD.score_units OR NEW.max_units IS DISTINCT FROM OLD.max_units
       OR NEW.score_pct IS DISTINCT FROM OLD.score_pct OR NEW.passed IS DISTINCT FROM OLD.passed
       OR NEW.score_points IS DISTINCT FROM OLD.score_points OR NEW.max_points IS DISTINCT FROM OLD.max_points
       OR NEW.graded_at IS DISTINCT FROM OLD.graded_at OR NEW.graded_by IS DISTINCT FROM OLD.graded_by) THEN
    RAISE EXCEPTION 'Résultat écrit uniquement par la notation' USING ERRCODE = 'check_violation', HINT = 'nl:forged_result';
  END IF;
  IF NEW.submit_request_id IS DISTINCT FROM OLD.submit_request_id
     AND NOT (OLD.status = 'in_progress' AND NEW.status = 'submitted' AND OLD.submit_request_id IS NULL) THEN
    RAISE EXCEPTION 'Clé de soumission fixée à la soumission seulement' USING ERRCODE = 'check_violation', HINT = 'nl:immutable';
  END IF;
  IF NEW.status = 'submitted' THEN
    IF NEW.submit_request_id IS NULL THEN
      RAISE EXCEPTION 'Soumission : clé d''idempotence obligatoire' USING ERRCODE = 'check_violation', HINT = 'nl:invalid';
    END IF;
    IF OLD.expires_at IS NOT NULL AND v_now >= OLD.expires_at THEN
      RAISE EXCEPTION 'Tentative expirée : soumission refusée' USING ERRCODE = 'check_violation', HINT = 'nl:attempt_expired';
    END IF;
    NEW.submitted_at := v_now;
  ELSIF NEW.status = 'expired' THEN
    IF OLD.expires_at IS NULL OR v_now < OLD.expires_at THEN
      RAISE EXCEPTION 'Expiration avant l''échéance serveur' USING ERRCODE = 'check_violation', HINT = 'nl:not_expired';
    END IF;
    NEW.submitted_at := NULL;
  ELSIF NEW.status = 'voided' THEN
    IF NEW.voided_reason = 'learner_abandoned' AND NOT NEW.quota_imputable THEN
      RAISE EXCEPTION 'Abandon par l''apprenant : tentative imputée' USING ERRCODE = 'check_violation', HINT = 'nl:quota';
    END IF;
  ELSIF NEW.status = 'graded' THEN
    SELECT * INTO v FROM quiz_versions WHERE id = OLD.quiz_version_id;
    IF NEW.max_units IS NULL OR NEW.max_units <= 0 OR NEW.score_units IS NULL THEN
      RAISE EXCEPTION 'Notation : dénominateur nul ou score absent (annuler la tentative)' USING ERRCODE = 'check_violation',
        HINT = 'nl:no_valid_question';
    END IF;
    IF NEW.passed IS DISTINCT FROM nl_assessment_passed(NEW.score_units, NEW.max_units, v.pass_threshold_bp)
       OR NEW.score_pct IS DISTINCT FROM (nl_assessment_display_bp(NEW.score_units, NEW.max_units)::numeric / 100) THEN
      RAISE EXCEPTION 'Notation incohérente avec le contrat numérique exact' USING ERRCODE = 'check_violation',
        HINT = 'nl:forged_result';
    END IF;
    NEW.graded_at := v_now;
  END IF;
  IF NEW.quota_imputable IS DISTINCT FROM OLD.quota_imputable AND NEW.status <> 'voided' THEN
    RAISE EXCEPTION 'Imputation modifiable seulement par une annulation' USING ERRCODE = 'check_violation', HINT = 'nl:quota';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_exam_attempts_10_guard BEFORE INSERT OR UPDATE OR DELETE ON exam_attempts
  FOR EACH ROW EXECUTE FUNCTION nl_exam_attempt_guard();
CREATE TRIGGER trg_exam_attempts_no_truncate BEFORE TRUNCATE ON exam_attempts
  FOR EACH STATEMENT EXECUTE FUNCTION nl_forbid_modification();

CREATE OR REPLACE FUNCTION nl_exam_attempt_journal() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.quiz_id IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.status <> OLD.status) THEN
    INSERT INTO attempt_status_events (attempt_id, kind, from_status, to_status, reason_code, actor_user_id)
    VALUES (NEW.id, 'transition', CASE WHEN TG_OP = 'UPDATE' THEN OLD.status END, NEW.status, NEW.voided_reason,
            nullif(current_setting('nl.actor_id', true), '')::uuid);
  END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER trg_exam_attempts_90_journal AFTER INSERT OR UPDATE OF status ON exam_attempts
  FOR EACH ROW EXECUTE FUNCTION nl_exam_attempt_journal();

-- Structure d'une réponse selon le format (identifiants d'options de la version, sans doublon).
CREATE OR REPLACE FUNCTION nl_response_shape_ok(p_question uuid, p_response jsonb) RETURNS boolean
LANGUAGE plpgsql STABLE AS $$
DECLARE v_type text; v_ids uuid[]; v_pick uuid[]; n_pairs integer;
BEGIN
  SELECT type INTO v_type FROM questions WHERE id = p_question;
  SELECT array_agg(id) INTO v_ids FROM answers WHERE question_id = p_question;
  IF jsonb_typeof(p_response) <> 'object' THEN RETURN false; END IF;
  IF v_type IN ('single_choice', 'true_false') THEN
    IF (SELECT array_agg(k) FROM jsonb_object_keys(p_response) k) IS DISTINCT FROM ARRAY['option']
       OR jsonb_typeof(p_response->'option') <> 'string' THEN RETURN false; END IF;
    RETURN (p_response->>'option') ~ '^[0-9a-f-]{36}$' AND (p_response->>'option')::uuid = ANY (v_ids);
  ELSIF v_type = 'multiple_choice' THEN
    IF (SELECT array_agg(k) FROM jsonb_object_keys(p_response) k) IS DISTINCT FROM ARRAY['options']
       OR jsonb_typeof(p_response->'options') <> 'array' THEN RETURN false; END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_response->'options') x
                WHERE jsonb_typeof(x) <> 'string' OR x #>> '{}' !~ '^[0-9a-f-]{36}$') THEN RETURN false; END IF;
    SELECT array_agg((x #>> '{}')::uuid) INTO v_pick FROM jsonb_array_elements(p_response->'options') x;
    RETURN coalesce(cardinality(v_pick), 0) = (SELECT count(DISTINCT u) FROM unnest(coalesce(v_pick, '{}')) u)
           AND coalesce(v_pick, '{}') <@ v_ids;
  ELSIF v_type = 'matching' THEN
    IF (SELECT array_agg(k) FROM jsonb_object_keys(p_response) k) IS DISTINCT FROM ARRAY['pairs']
       OR jsonb_typeof(p_response->'pairs') <> 'array' THEN RETURN false; END IF;
    n_pairs := jsonb_array_length(p_response->'pairs');
    IF n_pairs > 8 OR EXISTS (SELECT 1 FROM jsonb_array_elements(p_response->'pairs') x
                                WHERE jsonb_typeof(x) <> 'array' OR jsonb_array_length(x) <> 2
                                   OR jsonb_typeof(x->0) <> 'string' OR jsonb_typeof(x->1) <> 'string'
                                   OR x->>0 !~ '^[0-9a-f-]{36}$' OR x->>1 !~ '^[0-9a-f-]{36}$' OR x->>0 = x->>1) THEN
      RETURN false;
    END IF;
    SELECT array_agg(u::uuid) INTO v_pick FROM jsonb_array_elements(p_response->'pairs') x,
           LATERAL (VALUES (x->>0), (x->>1)) t(u);
    RETURN coalesce(cardinality(v_pick), 0) = (SELECT count(DISTINCT u) FROM unnest(coalesce(v_pick, '{}')) u)
           AND coalesce(v_pick, '{}') <@ v_ids;
  END IF;
  RETURN false;                                                   -- format non ouvert
END $$;

CREATE OR REPLACE FUNCTION nl_attempt_response_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE a exam_attempts%ROWTYPE; v_points numeric;
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Réponse non supprimable : historique d''évaluation' USING ERRCODE = 'insufficient_privilege',
      HINT = 'nl:history';
  END IF;
  IF NOT nl_is_assessment_session() THEN
    RAISE EXCEPTION 'Réponses écrites uniquement par les fonctions d''évaluation' USING ERRCODE = 'insufficient_privilege',
      HINT = 'nl:forbidden';
  END IF;
  IF TG_OP = 'UPDATE' AND (NEW.attempt_id <> OLD.attempt_id OR NEW.question_id <> OLD.question_id) THEN
    RAISE EXCEPTION 'Réponse : tentative et question non modifiables' USING ERRCODE = 'check_violation', HINT = 'nl:immutable';
  END IF;
  SELECT * INTO a FROM exam_attempts WHERE id = NEW.attempt_id FOR SHARE;      -- sérialisé avec les transitions
  IF a.quiz_id IS NULL THEN RETURN NEW; END IF;
  SELECT points INTO v_points FROM quiz_questions WHERE quiz_version_id = a.quiz_version_id AND question_id = NEW.question_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Réponse à une question hors de la tentative' USING ERRCODE = 'check_violation',
      HINT = 'nl:question_not_in_attempt';
  END IF;
  IF TG_OP = 'INSERT' OR NEW.response IS DISTINCT FROM OLD.response THEN
    IF a.status <> 'in_progress' OR (a.expires_at IS NOT NULL AND clock_timestamp() >= a.expires_at) THEN
      RAISE EXCEPTION 'Tentative close ou expirée : réponse refusée' USING ERRCODE = 'check_violation', HINT = 'nl:attempt_closed';
    END IF;
    IF NOT nl_response_shape_ok(NEW.question_id, NEW.response) THEN
      RAISE EXCEPTION 'Réponse de structure invalide' USING ERRCODE = 'check_violation', HINT = 'nl:invalid_response';
    END IF;
    IF NEW.is_correct IS NOT NULL OR NEW.points_awarded IS NOT NULL OR NEW.grader_comment IS NOT NULL
       OR (TG_OP = 'UPDATE' AND (OLD.is_correct IS NOT NULL OR OLD.points_awarded IS NOT NULL)) THEN
      RAISE EXCEPTION 'Réponse en cours : aucune notation' USING ERRCODE = 'check_violation', HINT = 'nl:forged_result';
    END IF;
    NEW.answered_at := clock_timestamp();
  ELSE
    -- Notation d'une réponse : tentative soumise ou expirée, avant sa clôture ; bornes du barème.
    IF a.status NOT IN ('submitted', 'expired') OR NEW.answered_at <> OLD.answered_at THEN
      RAISE EXCEPTION 'Réponse figée hors notation' USING ERRCODE = 'check_violation', HINT = 'nl:attempt_closed';
    END IF;
    IF NEW.is_correct IS NULL OR NEW.points_awarded IS NULL OR NEW.points_awarded < 0 OR NEW.points_awarded > v_points THEN
      RAISE EXCEPTION 'Points hors du barème de la question' USING ERRCODE = 'check_violation', HINT = 'nl:forged_result';
    END IF;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_attempt_responses_10_guard BEFORE INSERT OR UPDATE OR DELETE ON attempt_responses
  FOR EACH ROW EXECUTE FUNCTION nl_attempt_response_guard();
CREATE TRIGGER trg_attempt_responses_no_truncate BEFORE TRUNCATE ON attempt_responses
  FOR EACH STATEMENT EXECUTE FUNCTION nl_forbid_modification();

-- -----------------------------------------------------------------------------
-- 9. Fonctions contrôlées (SECURITY DEFINER, propriétaire nl_owner : aucune ne lit un corrigé)
-- -----------------------------------------------------------------------------
-- 9.1 Liens question → objectif d'une version EN BROUILLON (arbitrage du 2026-12-02). Idempotente.
--     Verrou de la version (FOR UPDATE) : sérialisée avec la soumission, l'approbation et la publication.
CREATE OR REPLACE FUNCTION nl_question_objective_set(p_question uuid, p_objective uuid, p_attach boolean) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := nl_actor(); q questions%ROWTYPE; v_n integer;
BEGIN
  SELECT * INTO q FROM questions WHERE id = p_question FOR UPDATE;
  IF NOT FOUND OR NOT nl_user_has_permission(v_actor, 'content:create', q.organization_id) THEN
    RAISE EXCEPTION 'Version de question introuvable' USING ERRCODE = 'no_data_found', HINT = 'nl:not_found';
  END IF;
  IF q.status <> 'draft' THEN
    RAISE EXCEPTION 'Version de question « % » : objectifs figés', q.status USING ERRCODE = 'check_violation', HINT = 'nl:not_draft';
  END IF;
  IF coalesce(p_attach, true) THEN
    INSERT INTO question_objectives (question_id, objective_id, linked_by) VALUES (p_question, p_objective, v_actor)
    ON CONFLICT (question_id, objective_id) DO NOTHING;
    GET DIAGNOSTICS v_n = ROW_COUNT;
  ELSE
    DELETE FROM question_objectives WHERE question_id = p_question AND objective_id = p_objective;
    GET DIAGNOSTICS v_n = ROW_COUNT;
  END IF;
  IF v_n > 0 THEN
    INSERT INTO audit_logs (actor_user_id, action, entity_type, entity_id, organization_id, metadata)
    VALUES (v_actor, CASE WHEN coalesce(p_attach, true) THEN 'question.objective_linked' ELSE 'question.objective_unlinked' END,
            'question_version', p_question::text, q.organization_id, jsonb_build_object('objective_id', p_objective));
  END IF;
  RETURN v_n > 0;
END $$;

-- 9.2 Retrait de sécurité d'une version approuvée ou publiée (motif obligatoire, acteur déclaré, ajout seul).
--     Ne modifie ni la version, ni ses options, ni aucun résultat ; les effets sur les tentatives en cours
--     (neutralisation, annulation non imputable) relèvent des fonctions de 2.3.2.
CREATE OR REPLACE FUNCTION nl_question_retract(p_question uuid, p_reason text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_actor uuid := nl_actor(); q questions%ROWTYPE; v_id uuid; n_blocked integer;
BEGIN
  SELECT * INTO q FROM questions WHERE id = p_question FOR UPDATE;
  IF NOT FOUND OR NOT (nl_user_has_permission(v_actor, 'content:review', q.organization_id)
                       OR nl_user_has_permission(v_actor, 'content:publish', q.organization_id)) THEN
    RAISE EXCEPTION 'Version de question introuvable' USING ERRCODE = 'no_data_found', HINT = 'nl:not_found';
  END IF;
  IF q.status NOT IN ('approved', 'published') THEN
    RAISE EXCEPTION 'Retrait de sécurité : version approuvée ou publiée seulement (« % »)', q.status
      USING ERRCODE = 'check_violation', HINT = 'nl:not_retractable';
  END IF;
  IF length(btrim(coalesce(p_reason, ''))) NOT BETWEEN 5 AND 1000 THEN
    RAISE EXCEPTION 'Motif obligatoire (5 à 1000 caractères)' USING ERRCODE = 'check_violation', HINT = 'nl:reason_required';
  END IF;
  IF EXISTS (SELECT 1 FROM question_safety_retractions WHERE question_id = p_question) THEN
    RAISE EXCEPTION 'Version déjà retirée' USING ERRCODE = 'unique_violation', HINT = 'nl:already_retracted';
  END IF;
  INSERT INTO question_safety_retractions (question_id, reason, retracted_by, organization_id)
  VALUES (p_question, btrim(p_reason), v_actor, q.organization_id) RETURNING id INTO v_id;
  SELECT count(DISTINCT qq.quiz_version_id) INTO n_blocked FROM quiz_questions qq
   WHERE qq.question_id = p_question AND NOT (SELECT x.valid FROM nl_quiz_version_validity(qq.quiz_version_id) x);
  -- Alerte éditoriale (sans motif ni contenu dans le journal d'audit).
  INSERT INTO audit_logs (actor_user_id, action, entity_type, entity_id, organization_id, metadata)
  VALUES (v_actor, 'question.safety_retracted', 'question_version', p_question::text, q.organization_id,
          jsonb_build_object('retraction_id', v_id, 'quiz_versions_blocked', n_blocked));
  RETURN v_id;
END $$;

-- -----------------------------------------------------------------------------
-- 10. Rôle de cluster nl_assessment_owner (Q-S3) : créé SANS privilège, sans appartenance, sans mot de passe.
--     Rôle PRÉEXISTANT (autre base du cluster, descente antérieure) : validé strictement ; s'il n'est pas
--     conforme, la migration S'ARRÊTE (nl:role_incompatible) — aucune normalisation, aucune révocation, aucune
--     suppression automatiques. Les rôles sont globaux au cluster : les dépendances dans TOUTES les bases sont
--     examinées (pg_shdepend). Aucun mot de passe ni vérificateur n'est lu en clair ni affiché.
--     Même logique, en lecture seule : database/checks/role_assessment_owner.sql.
-- -----------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'nl_assessment_owner') THEN
    CREATE ROLE nl_assessment_owner NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS NOINHERIT;
  END IF;
END $$;
DO $$
DECLARE
  v_oid oid := 'nl_assessment_owner'::regrole;
  v_problems text[] := '{}';
  r record;
BEGIN
  SELECT v_problems || array_remove(ARRAY[
           CASE WHEN rolcanlogin THEN 'LOGIN' END, CASE WHEN rolsuper THEN 'SUPERUSER' END,
           CASE WHEN rolcreatedb THEN 'CREATEDB' END, CASE WHEN rolcreaterole THEN 'CREATEROLE' END,
           CASE WHEN rolreplication THEN 'REPLICATION' END, CASE WHEN rolbypassrls THEN 'BYPASSRLS' END,
           CASE WHEN rolinherit THEN 'INHERIT' END, CASE WHEN rolvaliduntil IS NOT NULL THEN 'VALID UNTIL' END,
           CASE WHEN rolconnlimit <> -1 THEN 'CONNECTION LIMIT' END], NULL)
    INTO v_problems FROM pg_roles WHERE oid = v_oid;
  -- Mot de passe : pg_roles le masque toujours ; pg_authid est exigé (session de migration superutilisateur).
  IF NOT has_table_privilege('pg_catalog.pg_authid', 'SELECT') THEN
    v_problems := v_problems || 'absence de mot de passe invérifiable (pg_authid illisible)'::text;
  ELSIF EXISTS (SELECT 1 FROM pg_catalog.pg_authid WHERE oid = v_oid AND rolpassword IS NOT NULL) THEN
    v_problems := v_problems || 'mot de passe défini'::text;
  END IF;
  FOR r IN SELECT format('appartenance %s → %s%s', pg_get_userbyid(m.member), pg_get_userbyid(m.roleid),
                         CASE WHEN m.admin_option THEN ' (ADMIN OPTION)' ELSE '' END) AS p
             FROM pg_auth_members m WHERE m.roleid = v_oid OR m.member = v_oid LOOP
    v_problems := v_problems || r.p;
  END LOOP;
  IF EXISTS (SELECT 1 FROM pg_db_role_setting WHERE setrole = v_oid) THEN
    v_problems := v_problems || 'configuration de rôle (ALTER ROLE … SET)'::text;
  END IF;
  -- Objets possédés et privilèges reçus dans TOUTES les bases du cluster (o = propriétaire, a = ACL,
  -- r = politique, i = privilège initial) ; dbid 0 = objets partagés (bases, espaces de tables).
  FOR r IN SELECT format('%s %s dans %s', count(*),
                         CASE d.deptype WHEN 'o' THEN 'objet(s) possédé(s)' WHEN 'a' THEN 'privilège(s) reçu(s)'
                                        WHEN 'r' THEN 'politique(s)' ELSE 'dépendance(s) ' || d.deptype::text END,
                         coalesce(db.datname, 'objets partagés du cluster')) AS p
             FROM pg_shdepend d LEFT JOIN pg_database db ON db.oid = d.dbid
            WHERE d.refclassid = 'pg_authid'::regclass AND d.refobjid = v_oid
            GROUP BY d.deptype, db.datname LOOP
    v_problems := v_problems || r.p;
  END LOOP;
  -- Privilèges effectifs dans cette base, y compris ceux hérités de PUBLIC.
  IF has_database_privilege(v_oid, current_database(), 'CREATE') THEN v_problems := v_problems || 'CREATE sur la base'::text; END IF;
  IF has_database_privilege(v_oid, current_database(), 'TEMP') THEN v_problems := v_problems || 'TEMP sur la base'::text; END IF;
  IF has_schema_privilege(v_oid, 'public', 'CREATE') THEN v_problems := v_problems || 'CREATE sur le schéma public'::text; END IF;
  IF array_length(v_problems, 1) > 0 THEN
    RAISE EXCEPTION 'Migration 0013 refusée : rôle nl_assessment_owner préexistant incompatible : %. Aucune modification du rôle ; correction manuelle requise.',
      array_to_string(v_problems, ' ; ') USING ERRCODE = 'object_in_use', HINT = 'nl:role_incompatible';
  END IF;
END $$;
COMMENT ON ROLE nl_assessment_owner IS
  'Propriétaire futur des seules fonctions sensibles d''évaluation (2.3.2+) ; aucun privilège en 2.3.1 (Q-S3)';

-- -----------------------------------------------------------------------------
-- 11. Privilèges (ADR-0014) : corrigés illisibles par nl_api ; aucune écriture directe ; EXECUTE nominatif
-- -----------------------------------------------------------------------------
-- Révocation du SELECT de TABLE (sinon une révocation de colonne serait sans effet), puis colonnes autorisées.
REVOKE ALL ON answers, questions FROM PUBLIC;
REVOKE ALL ON quiz_versions, module_version_quizzes, question_safety_retractions, attempt_status_events,
              question_objectives FROM PUBLIC;
REVOKE ALL ON FUNCTION nl_question_objective_set(uuid, uuid, boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION nl_question_retract(uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION nl_quiz_version_validity(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION nl_publish_cited_quiz_versions(uuid) FROM PUBLIC;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'nl_api') THEN
    REVOKE ALL ON TABLE answers, questions FROM nl_api;
    GRANT SELECT (id, question_id, position, text_i18n) ON answers TO nl_api;
    GRANT SELECT (id, type, specialty_id, competency_id, organization_id, level, difficulty, stem_i18n, case_context_i18n,
                  media_resource_id, hotspot_spec, tags, origin, status, version_no, author_id, reviewed_by, reviewed_at,
                  created_at, updated_at, lineage_id, derived_from_id, jurisdiction_id, content_sha256, submitted_at,
                  published_by, published_at, archived_at, next_review_due, media_asset_id, competency_framework_version)
      ON questions TO nl_api;
    GRANT SELECT ON quiz_versions, module_version_quizzes, question_safety_retractions, attempt_status_events,
                    question_objectives TO nl_api;
    GRANT EXECUTE ON FUNCTION nl_question_objective_set(uuid, uuid, boolean) TO nl_api;
    GRANT EXECUTE ON FUNCTION nl_question_retract(uuid, text) TO nl_api;
    GRANT EXECUTE ON FUNCTION nl_quiz_version_validity(uuid) TO nl_api;
    GRANT EXECUTE ON FUNCTION nl_publish_cited_quiz_versions(uuid) TO nl_api;   -- appelée par le déclencheur de publication
  END IF;
END $$;

-- Les objets créés ci-dessus reviennent au propriétaire nl_owner (D14).
-- Rôle nl_assessment_owner : aucun privilège effectif (direct ou hérité de PUBLIC) sur les tables, séquences et
-- fonctions SECURITY DEFINER de cette base, vérifié APRÈS l'établissement des privilèges et AVANT la
-- réattribution des propriétaires (qui masquerait un objet qu'il posséderait).
DO $$
DECLARE v_bad text;
BEGIN
  SELECT string_agg(x, ', ') INTO v_bad FROM (
    SELECT c.relname || ' (' || p || ')' AS x
      FROM pg_class c CROSS JOIN unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) p
     WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p', 'v', 'm', 'f')
       AND has_table_privilege('nl_assessment_owner', c.oid, p)
    UNION ALL
    SELECT c.relname || ' (USAGE)' FROM pg_class c
     WHERE c.relnamespace = 'public'::regnamespace
       AND CASE WHEN c.relkind = 'S' THEN has_sequence_privilege('nl_assessment_owner', c.oid, 'USAGE') ELSE false END
    UNION ALL
    SELECT p.proname || ' (EXECUTE)' FROM pg_proc p
     WHERE p.pronamespace = 'public'::regnamespace AND p.prosecdef
       AND has_function_privilege('nl_assessment_owner', p.oid, 'EXECUTE')) s;
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'Migration 0013 refusée : rôle nl_assessment_owner avec privilèges effectifs excessifs : %. Aucune révocation automatique.',
      v_bad USING ERRCODE = 'object_in_use', HINT = 'nl:role_incompatible';
  END IF;
END $$;

SELECT nl_enforce_ownership();
