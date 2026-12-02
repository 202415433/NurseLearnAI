-- Vérifie l'état d'une base migrée à la tête (alembic upgrade head).
-- Échoue (exception) au premier écart ; affiche un résumé sinon.
-- Usage : psql -v ON_ERROR_STOP=1 -d <base> -f database/checks/verify_head.sql
DO $$
DECLARE
  n_tables int; n_fk int; n_fk_noaction int; n_idx int; n_trg int; v_vector text; n_missing int;
BEGIN
  SELECT count(*) INTO n_tables FROM information_schema.tables
   WHERE table_schema = 'public' AND table_type = 'BASE TABLE' AND table_name <> 'alembic_version';
  IF n_tables <> 84 THEN RAISE EXCEPTION 'Attendu 84 tables (60 + 2 de 0004 + 4 de 0005 + 5 de 0006 + 4 de 0007 + 1 de 0010 + 3 de 0012 + 5 de 0013), trouvé %', n_tables; END IF;

  SELECT count(*) INTO n_missing FROM unnest(ARRAY['users','roles','profiles','countries','jurisdictions','professions',
    'specialties','programs','modules','lessons','learning_objectives','competencies','learning_resources',
    'medical_references','quizzes','questions','answers','exams','exam_attempts','clinical_simulations',
    'simulation_attempts','student_progress','study_plans','ai_conversations','ai_knowledge_sources','certificates',
    'subscriptions','payments','organizations','instructors','audit_logs']) t
   WHERE NOT EXISTS (SELECT 1 FROM information_schema.tables x WHERE x.table_schema='public' AND x.table_name=t);
  IF n_missing > 0 THEN RAISE EXCEPTION '% entité(s) du cahier des charges manquante(s)', n_missing; END IF;

  SELECT count(*), count(*) FILTER (WHERE confdeltype = 'a') INTO n_fk, n_fk_noaction
    FROM pg_constraint WHERE contype = 'f' AND connamespace = 'public'::regnamespace;
  IF n_fk_noaction > 0 THEN RAISE EXCEPTION '% clé(s) étrangère(s) sans stratégie de suppression', n_fk_noaction; END IF;

  SELECT extversion INTO v_vector FROM pg_extension WHERE extname = 'vector';
  IF v_vector IS NULL THEN RAISE EXCEPTION 'Extension pgvector absente'; END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name='ai_knowledge_chunks' AND column_name='embedding'
                 AND udt_name = 'vector') THEN RAISE EXCEPTION 'Colonne embedding vector absente'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_indexes WHERE indexname='ix_ai_chunks_embedding_hnsw' AND indexdef LIKE '%hnsw%')
    THEN RAISE EXCEPTION 'Index HNSW absent'; END IF;

  IF to_regprocedure('nl_user_has_permission(uuid,text,uuid)') IS NULL THEN
    RAISE EXCEPTION 'Migration 0003 non appliquée (nl_user_has_permission absente)'; END IF;
  IF to_regprocedure('nl_guard_role_grant()') IS NULL OR to_regclass('public.invitations') IS NULL THEN
    RAISE EXCEPTION 'Migration 0004 non appliquée (garde des rôles ou invitations absente)'; END IF;
  IF to_regclass('public.program_releases') IS NULL OR to_regclass('public.editorial_decisions') IS NULL
     OR to_regprocedure('nl_validate_release(uuid,jsonb,text,uuid)') IS NULL
     OR NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_lesson_versions_status') THEN
    RAISE EXCEPTION 'Migration 0005 non appliquée (éditions, journal éditorial ou états absents)'; END IF;
  IF to_regclass('public.module_versions') IS NULL OR to_regclass('public.program_release_modules') IS NULL
     OR to_regprocedure('nl_release_lessons(uuid)') IS NULL
     OR to_regclass('public.ux_lesson_versions_one_published') IS NOT NULL THEN
    RAISE EXCEPTION 'Migration 0006 non appliquée (versions de modules ou indépendance des éditions absentes)'; END IF;
  IF to_regclass('public.media_assets') IS NULL OR to_regclass('public.media_scan_events') IS NULL
     OR to_regclass('public.lesson_version_media') IS NULL OR to_regclass('public.media_usage') IS NULL
     OR to_regprocedure('nl_media_expire_reservations()') IS NULL
     OR NOT EXISTS (SELECT 1 FROM permissions WHERE code = 'media:scan')
     OR to_regclass('public.learning_resources') IS NULL THEN
    RAISE EXCEPTION 'Migration 0007 non appliquée'; END IF;
  -- 0008 : media:scan détenue par le SEUL rôle de service media_scanner ; connexion PostgreSQL dédiée
  -- non privilégiée ; gardes de session de service posées.
  IF EXISTS (SELECT 1 FROM role_permissions rp JOIN roles r ON r.id = rp.role_id
              WHERE rp.permission_code = 'media:scan' AND r.code <> 'media_scanner')
     OR EXISTS (SELECT 1 FROM role_permissions rp JOIN roles r ON r.id = rp.role_id
                 WHERE r.code = 'media_scanner' AND rp.permission_code <> 'media:scan') THEN
    RAISE EXCEPTION 'Permission media:scan attribuée hors du rôle de service media_scanner'; END IF;
  IF NOT EXISTS (SELECT 1 FROM roles WHERE code = 'media_scanner')
     OR NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'nl_media_scanner' AND NOT rolsuper AND NOT rolcreaterole
                    AND NOT rolcreatedb AND NOT rolbypassrls AND NOT rolreplication)
     OR to_regprocedure('nl_is_media_scanner_session()') IS NULL
     OR NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_media_assets_05_scanner')
     OR NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_media_scan_events_05_scanner') THEN
    RAISE EXCEPTION 'Migration 0008 non appliquée (rôle de service, connexion dédiée ou gardes absents)'; END IF;
  -- 0009 (D14) : tout le schéma appartient à nl_owner (NOLOGIN, sans membre) ; l'API ne possède rien,
  -- n'est membre de rien, ne crée rien (ni objet, ni table temporaire) ; SECURITY DEFINER verrouillées.
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'nl_owner' AND NOT rolcanlogin AND NOT rolsuper)
     OR NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'nl_api' AND NOT rolsuper AND NOT rolcreaterole
                    AND NOT rolcreatedb AND NOT rolbypassrls AND NOT rolreplication)
     OR EXISTS (SELECT 1 FROM pg_auth_members m JOIN pg_roles g ON g.oid = m.roleid JOIN pg_roles u ON u.oid = m.member
                 WHERE g.rolname = 'nl_owner' OR u.rolname IN ('nl_api', 'nl_media_scanner'))
     OR (SELECT nspowner FROM pg_namespace WHERE nspname = 'public') <> 'nl_owner'::regrole
     OR EXISTS (SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
                 WHERE n.nspname = 'public' AND c.relowner <> 'nl_owner'::regrole
                   AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_class'::regclass AND d.objid = c.oid AND d.deptype = 'e'))
     OR EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                 WHERE n.nspname = 'public' AND p.proowner <> 'nl_owner'::regrole
                   AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e'))
     OR EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                 WHERE n.nspname = 'public' AND p.prosecdef
                   AND (p.proconfig IS NULL OR has_function_privilege('public', p.oid, 'EXECUTE')))
     OR has_schema_privilege('nl_api', 'public', 'CREATE')
     OR has_database_privilege('nl_api', current_database(), 'TEMPORARY') THEN
    RAISE EXCEPTION 'Migration 0009 (D14) non appliquée : propriétaires, rôles ou privilèges non conformes'; END IF;
  -- 0010 (2.2.3-e) : rattachement et conservation légale par fonctions contrôlées seulement ; aucune
  -- écriture directe de l'API sur lesson_version_media ni sur le journal des conservations.
  IF NOT EXISTS (SELECT 1 FROM permissions WHERE code = 'media:legal_hold')
     OR EXISTS (SELECT 1 FROM role_permissions rp JOIN roles r ON r.id = rp.role_id
                 WHERE rp.permission_code = 'media:legal_hold' AND r.code <> 'admin')
     OR to_regclass('public.media_legal_hold_events') IS NULL
     OR NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_media_legal_hold_events_append_only')
     OR has_table_privilege('nl_api', 'lesson_version_media', 'INSERT')
     OR has_table_privilege('nl_api', 'lesson_version_media', 'DELETE')
     OR has_table_privilege('nl_api', 'media_legal_hold_events', 'INSERT')
     OR has_column_privilege('nl_api', 'media_assets', 'legal_hold', 'UPDATE')
     OR NOT has_function_privilege('nl_api', 'nl_media_attach(uuid,uuid)', 'EXECUTE')
     OR NOT has_function_privilege('nl_api', 'nl_media_set_legal_hold(uuid,boolean,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Migration 0010 non appliquée (fonctions contrôlées, permission ou journal absents)'; END IF;
  -- 0011 (2.2.4, E1-1) : la version de leçon est verrouillée AVANT tout accès au rattachement.
  IF position('FOR NO KEY UPDATE' IN (SELECT prosrc FROM pg_proc WHERE proname = 'nl_media_attach')) = 0
     OR position('FOR NO KEY UPDATE' IN (SELECT prosrc FROM pg_proc WHERE proname = 'nl_media_detach')) = 0 THEN
    RAISE EXCEPTION 'Migration 0011 non appliquée (verrou de la version absent des fonctions de rattachement)'; END IF;
  -- 0012 (2.2.4) : inscriptions et progression écrites par fonctions contrôlées seulement.
  IF to_regprocedure('nl_learning_access(uuid,uuid,uuid)') IS NULL
     OR to_regclass('public.program_release_retractions') IS NULL OR to_regclass('public.enrollment_status_events') IS NULL
     OR to_regclass('public.ux_enrollments_live') IS NULL
     OR has_table_privilege('nl_api', 'enrollments', 'INSERT') OR has_table_privilege('nl_api', 'enrollments', 'UPDATE')
     OR has_table_privilege('nl_api', 'student_progress', 'INSERT') OR has_table_privilege('nl_api', 'student_progress', 'UPDATE')
     OR has_table_privilege('nl_api', 'learning_events', 'INSERT')
     OR has_table_privilege('nl_api', 'enrollment_status_events', 'INSERT')
     OR NOT has_function_privilege('nl_api', 'nl_enroll(uuid,uuid,uuid,boolean)', 'EXECUTE')
     OR NOT has_function_privilege('nl_api', 'nl_learning_record(uuid,uuid,text,text,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Migration 0012 non appliquée (inscriptions, progression ou privilèges non conformes)'; END IF;
  IF to_regclass('public.quiz_versions') IS NULL OR to_regclass('public.module_version_quizzes') IS NULL
     OR to_regclass('public.question_safety_retractions') IS NULL OR to_regclass('public.attempt_status_events') IS NULL
     OR to_regclass('public.question_objectives') IS NULL
     OR NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'nl_assessment_owner' AND NOT rolcanlogin AND NOT rolsuper
                    AND NOT rolcreatedb AND NOT rolcreaterole AND NOT rolreplication AND NOT rolbypassrls AND NOT rolinherit)
     OR EXISTS (SELECT 1 FROM pg_auth_members m WHERE m.roleid = 'nl_assessment_owner'::regrole
                                                   OR m.member = 'nl_assessment_owner'::regrole)
     OR has_table_privilege('nl_api', 'answers', 'SELECT') OR has_table_privilege('nl_api', 'questions', 'SELECT')
     OR has_column_privilege('nl_api', 'answers', 'is_correct', 'SELECT')
     OR has_column_privilege('nl_api', 'answers', 'match_key', 'SELECT')
     OR has_column_privilege('nl_api', 'answers', 'correct_order', 'SELECT')
     OR has_column_privilege('nl_api', 'answers', 'feedback_i18n', 'SELECT')
     OR has_column_privilege('nl_api', 'questions', 'explanation_i18n', 'SELECT')
     OR NOT has_column_privilege('nl_api', 'answers', 'text_i18n', 'SELECT')
     OR has_table_privilege('nl_api', 'question_objectives', 'INSERT')
     OR has_table_privilege('nl_api', 'exam_attempts', 'INSERT') OR has_table_privilege('nl_api', 'attempt_responses', 'INSERT')
     OR NOT has_function_privilege('nl_api', 'nl_question_objective_set(uuid,uuid,boolean)', 'EXECUTE')
     OR NOT has_function_privilege('nl_api', 'nl_question_retract(uuid,text)', 'EXECUTE')
     OR EXISTS (SELECT 1 FROM pg_constraint WHERE contype = 'f' AND confdeltype IN ('c', 'n')
                  AND conrelid::regclass::text IN ('questions','answers','question_references','quizzes','quiz_questions',
                      'exam_attempts','attempt_responses','learning_objectives','objective_competencies','competency_assessments'))
     OR NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_exam_attempts_10_guard')
     OR NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_exam_attempts_snapshot') THEN
    RAISE EXCEPTION 'Migration 0013 non appliquée (tables, rôle nl_assessment_owner, protection des corrigés, RESTRICT ou gardes)'; END IF;
  SELECT count(*) INTO n_trg FROM pg_trigger WHERE NOT tgisinternal;
  SELECT count(*) INTO n_idx FROM pg_indexes WHERE schemaname = 'public';

  RAISE NOTICE 'OK : % tables, % clés étrangères, % index, % déclencheurs, pgvector %', n_tables, n_fk, n_idx, n_trg, v_vector;
END $$;
