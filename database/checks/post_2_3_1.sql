-- =============================================================================
-- NurseLearn AI — Contrôles APRÈS application de 0013 (Phase 2.3.1), LECTURE SEULE.
-- Exécuté par scripts/validate-phase2.3.1.ps1 dans une transaction READ ONLY ; sortie « clé|valeur ».
-- Aucune écriture, aucune lecture de colonne de corrigé (seuls des compteurs et des catalogues).
-- =============================================================================
BEGIN TRANSACTION READ ONLY;

SELECT 'alembic|revision|' || string_agg(version_num, ',') FROM alembic_version;
SELECT 'alembic|tetes|' || count(*) FROM alembic_version;
SELECT 'schema|tables|' || count(*) FROM pg_tables WHERE schemaname = 'public' AND tablename <> 'alembic_version';

-- Les douze tables d'évaluation historiques et les cinq nouvelles : compteurs seulement.
SELECT 'vides|' || t || '|' || (xpath('/row/n/text()', query_to_xml(format('SELECT count(*) AS n FROM %I', t), false, true, '')))[1]::text
  FROM unnest(ARRAY['questions','answers','question_references','quizzes','quiz_questions','exam_attempts',
                    'attempt_responses','competencies','competency_scopes','learning_objectives',
                    'objective_competencies','competency_assessments',
                    'quiz_versions','module_version_quizzes','question_safety_retractions','attempt_status_events',
                    'question_objectives']) AS t
 ORDER BY t;

-- Rôle nl_assessment_owner : attributs, appartenances, objets possédés.
SELECT 'role|nl_assessment_owner|' || format('login=%s super=%s createdb=%s createrole=%s replication=%s bypassrls=%s inherit=%s',
       rolcanlogin::int, rolsuper::int, rolcreatedb::int, rolcreaterole::int, rolreplication::int, rolbypassrls::int, rolinherit::int)
  FROM pg_roles WHERE rolname = 'nl_assessment_owner';
SELECT 'role|appartenances|' || count(*) FROM pg_auth_members
 WHERE roleid = 'nl_assessment_owner'::regrole OR member = 'nl_assessment_owner'::regrole;
SELECT 'role|objets_possedes|' || ((SELECT count(*) FROM pg_class WHERE relowner = 'nl_assessment_owner'::regrole)
                                 + (SELECT count(*) FROM pg_proc WHERE proowner = 'nl_assessment_owner'::regrole));
SELECT 'role|privileges_recus|' || count(*) FROM pg_shdepend
 WHERE refobjid = 'nl_assessment_owner'::regrole AND dbid = (SELECT oid FROM pg_database WHERE datname = current_database());

-- Corrigés (R2) : nl_api ne lit plus aucune colonne de corrigé ; seules les colonnes d'affichage restent lisibles.
SELECT 'corrige|' || c.relname || '.' || a.attname || '|' || has_column_privilege('nl_api', c.oid, a.attname, 'SELECT')::int
  FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid
 WHERE c.relname IN ('answers', 'questions') AND c.relnamespace = 'public'::regnamespace
   AND a.attname IN ('is_correct', 'match_key', 'correct_order', 'feedback_i18n', 'explanation_i18n', 'text_i18n', 'stem_i18n')
   AND NOT a.attisdropped
 ORDER BY 1;
SELECT 'corrige|table_select_answers_questions|' || (has_table_privilege('nl_api', 'answers', 'SELECT')
                                                     OR has_table_privilege('nl_api', 'questions', 'SELECT'))::int;

-- Écritures directes de nl_api sur les tables d'évaluation (attendu : aucune).
SELECT 'ecriture_api|' || t || '|' || (has_table_privilege('nl_api', t, 'INSERT') OR has_table_privilege('nl_api', t, 'UPDATE')
                                      OR has_table_privilege('nl_api', t, 'DELETE') OR has_table_privilege('nl_api', t, 'TRUNCATE'))::int
  FROM unnest(ARRAY['questions','answers','question_references','quizzes','quiz_questions','exam_attempts','attempt_responses',
                    'quiz_versions','module_version_quizzes','question_safety_retractions','attempt_status_events',
                    'question_objectives']) AS t
 ORDER BY t;

-- Fonctions contrôlées exécutables par nl_api (2.3.1) ; aucune exécutable par PUBLIC.
SELECT 'fonction|' || p.proname || '|' || format('secdef=%s api=%s public=%s owner=%s path=%s',
       p.prosecdef::int, has_function_privilege('nl_api', p.oid, 'EXECUTE')::int,
       has_function_privilege('public', p.oid, 'EXECUTE')::int, pg_get_userbyid(p.proowner),
       coalesce(array_to_string(p.proconfig, ';'), 'NON_FIXE'))
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
   AND p.proname IN ('nl_question_objective_set', 'nl_question_retract', 'nl_publish_cited_quiz_versions', 'nl_quiz_version_validity')
 ORDER BY p.proname;

-- Aucune clé étrangère CASCADE / SET NULL sur les tables protégées par l'arbitrage M2.
SELECT 'fk_destructives|protegees|' || count(*) FROM pg_constraint
 WHERE contype = 'f' AND confdeltype IN ('c', 'n')
   AND conrelid::regclass::text IN ('questions','answers','question_references','quizzes','quiz_questions','exam_attempts',
                                    'attempt_responses','learning_objectives','objective_competencies','competency_assessments',
                                    'quiz_versions','question_safety_retractions','attempt_status_events','question_objectives');

-- D14 : tout appartient à nl_owner.
SELECT 'proprietaires|hors_nl_owner|' || ((SELECT count(*) FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace
                                             AND c.relowner <> 'nl_owner'::regrole
                                             AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_class'::regclass
                                                             AND d.objid = c.oid AND d.deptype = 'e'))
                                        + (SELECT count(*) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
                                             AND p.proowner <> 'nl_owner'::regrole
                                             AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_proc'::regclass
                                                             AND d.objid = p.oid AND d.deptype = 'e')));

-- Inventaire après (comparé à l'inventaire initial de la porte : 200 FK, 196 index, 102 déclencheurs, ...).
SELECT 'inventaire|cles_etrangeres|' || count(*) FROM pg_constraint WHERE contype = 'f' AND connamespace = 'public'::regnamespace;
SELECT 'inventaire|index|' || count(*) FROM pg_indexes WHERE schemaname = 'public';
SELECT 'inventaire|declencheurs|' || count(*) FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
 WHERE NOT t.tgisinternal AND c.relnamespace = 'public'::regnamespace;
SELECT 'inventaire|fonctions|' || count(*) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
   AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e');
SELECT 'inventaire|security_definer|' || count(*) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND prosecdef;

-- Métier : aucune publication médicale, pilote PAB en brouillon.
SELECT 'metier|editions_medicales_publiees|' || count(*) FROM program_releases r JOIN programs p ON p.id = r.program_id
 WHERE p.is_medical AND r.status = 'published';
SELECT 'metier|pilote_pab|' || coalesce((SELECT status FROM programs WHERE code = 'pab-qc-socle'), 'absent');

ROLLBACK;
