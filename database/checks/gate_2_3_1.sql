-- =============================================================================
-- NurseLearn AI — Porte opérationnelle de la Phase 2.3.1 (LECTURE SEULE)
-- Conditions O-6 à O-8 et O-10 de docs/PHASE2.3.1-READINESS.md § 8.2 ; inventaire initial avant 0013.
-- Exécuté par scripts/gate-phase2.3.1.ps1 : psql -X -At -F '|' -f /database/checks/gate_2_3_1.sql
-- Transaction en LECTURE SEULE : aucune écriture possible. Aucun secret affiché (aucun hachage de mot de passe :
-- seule la PRÉSENCE d'un mot de passe est testée, et seulement si la connexion peut lire pg_authid).
-- Chaque ligne : section|clé|valeur
-- =============================================================================
\set ON_ERROR_STOP on
BEGIN TRANSACTION READ ONLY;

-- O-8 : migration
SELECT 'alembic', 'tetes', count(*)::text FROM alembic_version;
SELECT 'alembic', 'revision', string_agg(version_num, ',') FROM alembic_version;
SELECT 'schema', 'tables', count(*)::text FROM pg_tables WHERE schemaname = 'public' AND tablename <> 'alembic_version';
SELECT 'schema', 'tables_0013_presentes', coalesce(string_agg(table_name, ','), 'aucune') FROM information_schema.tables
 WHERE table_schema = 'public' AND table_name IN ('quiz_versions','module_version_quizzes','question_safety_retractions',
                                                  'attempt_status_events','question_objectives');
SELECT 'roles', 'nl_assessment_owner_existe', (count(*) > 0)::text FROM pg_roles WHERE rolname = 'nl_assessment_owner';

-- O-6 / O-7 : les douze tables d'évaluation et de compétences (liste exacte de READINESS § 1)
SELECT 'douze', t, n::text FROM (
  SELECT 'questions' t, count(*) n FROM questions UNION ALL
  SELECT 'answers', count(*) FROM answers UNION ALL
  SELECT 'question_references', count(*) FROM question_references UNION ALL
  SELECT 'quizzes', count(*) FROM quizzes UNION ALL
  SELECT 'quiz_questions', count(*) FROM quiz_questions UNION ALL
  SELECT 'exam_attempts', count(*) FROM exam_attempts UNION ALL
  SELECT 'attempt_responses', count(*) FROM attempt_responses UNION ALL
  SELECT 'competencies', count(*) FROM competencies UNION ALL
  SELECT 'competency_scopes', count(*) FROM competency_scopes UNION ALL
  SELECT 'learning_objectives', count(*) FROM learning_objectives UNION ALL
  SELECT 'objective_competencies', count(*) FROM objective_competencies UNION ALL
  SELECT 'competency_assessments', count(*) FROM competency_assessments) x ORDER BY t;

-- Contraintes des douze tables et relations concernées par 0013 (clés étrangères entrantes et sortantes)
SELECT 'contrainte', c.conrelid::regclass::text || '.' || c.conname,
       c.contype::text || ' ' || pg_get_constraintdef(c.oid)
  FROM pg_constraint c
 WHERE c.conrelid::regclass::text IN ('questions','answers','question_references','quizzes','quiz_questions',
       'exam_attempts','attempt_responses','competencies','competency_scopes','learning_objectives',
       'objective_competencies','competency_assessments')
 ORDER BY 2;
SELECT 'fk_entrante', c.conrelid::regclass::text || '.' || c.conname,
       '→ ' || c.confrelid::regclass::text || ' ' || pg_get_constraintdef(c.oid)
  FROM pg_constraint c
 WHERE c.contype = 'f'
   AND c.confrelid::regclass::text IN ('questions','answers','quizzes','exam_attempts','learning_objectives','competencies')
   AND c.conrelid::regclass::text NOT IN ('questions','answers','question_references','quizzes','quiz_questions',
       'exam_attempts','attempt_responses','competencies','competency_scopes','learning_objectives',
       'objective_competencies','competency_assessments')
 ORDER BY 2;

-- Inventaire initial (comparé après 0013)
SELECT 'inventaire', 'cles_etrangeres', count(*)::text FROM pg_constraint c JOIN pg_namespace n ON n.oid = c.connamespace
 WHERE n.nspname = 'public' AND c.contype = 'f';
SELECT 'inventaire', 'index', count(*)::text FROM pg_indexes WHERE schemaname = 'public';
SELECT 'inventaire', 'declencheurs', count(*)::text FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
 JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND NOT t.tgisinternal;
SELECT 'inventaire', 'fonctions', count(*)::text FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public' AND p.prokind = 'f' AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = p.oid AND d.deptype = 'e');
SELECT 'inventaire', 'security_definer', count(*)::text FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public' AND p.prosecdef;
SELECT 'inventaire', 'vues', count(*)::text FROM pg_views WHERE schemaname = 'public';
SELECT 'inventaire', 'sequences', count(*)::text FROM pg_sequences WHERE schemaname = 'public';
SELECT 'inventaire', 'roles_nl', string_agg(rolname, ',' ORDER BY rolname) FROM pg_roles WHERE rolname LIKE 'nl\_%';

-- O-10 : audit des privilèges
SELECT 'role', r.rolname,
       format('login=%s super=%s createdb=%s createrole=%s replication=%s bypassrls=%s inherit=%s',
              r.rolcanlogin, r.rolsuper, r.rolcreatedb, r.rolcreaterole, r.rolreplication, r.rolbypassrls, r.rolinherit)
  FROM pg_roles r WHERE r.rolname LIKE 'nl\_%' OR r.rolname = current_user ORDER BY 2;
SELECT 'role', 'connexion_migration', current_user;
SELECT 'appartenances', coalesce(string_agg(m.roleid::regrole::text || '>' || m.member::regrole::text, ','), 'aucune'), ''
  FROM pg_auth_members m
 WHERE m.roleid::regrole::text LIKE 'nl\_%' OR m.member::regrole::text LIKE 'nl\_%';
SELECT 'schema_public', 'acl', coalesce(array_to_string(nspacl, ' '), 'NULL') FROM pg_namespace WHERE nspname = 'public';
SELECT 'schema_public', 'proprietaire', nspowner::regrole::text FROM pg_namespace WHERE nspname = 'public';
SELECT 'base', g, format('CREATE=%s TEMP=%s CONNECT=%s',
       has_database_privilege(g, current_database(), 'CREATE'),
       has_database_privilege(g, current_database(), 'TEMP'),
       has_database_privilege(g, current_database(), 'CONNECT'))
  FROM unnest(ARRAY['nl_api','nl_media_scanner','nl_owner']) g;
SELECT 'base', 'PUBLIC', coalesce((SELECT array_to_string(datacl, ' ') FROM pg_database WHERE datname = current_database()), 'NULL');
SELECT 'proprietaires', 'objets_hors_nl_owner',
       coalesce(string_agg(c.relname || '(' || c.relkind::text || ')=' || c.relowner::regrole::text, ','), 'aucun')
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'public' AND c.relkind IN ('r','v','m','S','p') AND c.relowner::regrole::text <> 'nl_owner';
SELECT 'proprietaires', 'fonctions_hors_nl_owner',
       coalesce(string_agg(p.proname || '=' || p.proowner::regrole::text, ','), 'aucune')
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public' AND p.proowner::regrole::text <> 'nl_owner'
   AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = p.oid AND d.deptype = 'e');
-- droits de table par rôle applicatif (agrégés)
SELECT 'tables_privileges', g || '.' || priv, count(*)::text
  FROM unnest(ARRAY['nl_api','nl_media_scanner']) g,
       unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) priv,
       pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'public' AND c.relkind = 'r' AND has_table_privilege(g, c.oid, priv)
 GROUP BY g, priv ORDER BY 2;
SELECT 'tables_privileges', 'PUBLIC', count(*)::text FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace,
       aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
 WHERE n.nspname = 'public' AND c.relkind = 'r' AND a.grantee = 0;
SELECT 'truncate', g, coalesce(string_agg(c.relname, ','), 'aucun')
  FROM unnest(ARRAY['nl_api','nl_media_scanner']) g LEFT JOIN (pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
       AND n.nspname = 'public' AND c.relkind = 'r') ON has_table_privilege(g, c.oid, 'TRUNCATE')
 GROUP BY g ORDER BY 2;
SELECT 'delegation', 'grant_option', count(*)::text FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace,
       aclexplode(c.relacl) a
 WHERE n.nspname = 'public' AND a.is_grantable AND a.grantee <> c.relowner;
-- colonnes de corrigé (état attendu AVANT 0013 : lisibles par nl_api, risque R2 que 0013 traite)
SELECT 'corriges', t || '.' || col, has_column_privilege('nl_api', t, col, 'SELECT')::text
  FROM (VALUES ('answers','is_correct'),('answers','match_key'),('answers','correct_order'),('answers','feedback_i18n'),
               ('questions','explanation_i18n')) v(t, col) ORDER BY 2;
SELECT 'sequences', g, format('USAGE=%s', count(*) FILTER (WHERE has_sequence_privilege(g, s.oid, 'USAGE')))
  FROM unnest(ARRAY['nl_api','nl_media_scanner']) g, pg_class s JOIN pg_namespace n ON n.oid = s.relnamespace
 WHERE n.nspname = 'public' AND s.relkind = 'S' GROUP BY g ORDER BY 2;
-- fonctions SECURITY DEFINER : propriétaire, search_path, exécution par PUBLIC / nl_api / nl_media_scanner
SELECT 'secdef', p.proname,
       format('owner=%s search_path=%s public=%s nl_api=%s scanner=%s', p.proowner::regrole,
              coalesce(array_to_string(p.proconfig, ' '), 'NON_FIXE'),
              EXISTS (SELECT 1 FROM aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a WHERE a.grantee = 0),
              has_function_privilege('nl_api', p.oid, 'EXECUTE'),
              has_function_privilege('nl_media_scanner', p.oid, 'EXECUTE'))
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public' AND p.prosecdef ORDER BY 2;
SELECT 'fonctions', 'executables_par_public_hors_extensions', count(*)::text
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public'
   AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = p.oid AND d.deptype = 'e')
   AND EXISTS (SELECT 1 FROM aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a WHERE a.grantee = 0);
SELECT 'privileges_par_defaut', coalesce(string_agg(defaclrole::regrole::text || ':' || defaclobjtype::text || ':' ||
       array_to_string(defaclacl, ' '), ','), 'aucun'), '' FROM pg_default_acl;
SELECT 'rls', 'tables_avec_rls', count(*)::text FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'public' AND c.relrowsecurity;

-- Intégrité métier
SELECT 'metier', 'editions_medicales_publiees', count(*)::text FROM program_releases r JOIN programs p ON p.id = r.program_id
 WHERE p.is_medical AND r.status = 'published';
SELECT 'metier', 'pilote_pab', coalesce((SELECT status FROM programs WHERE code = 'pab-qc-socle'), 'absent');
SELECT 'metier', 'sessions_api_actives', count(*)::text FROM pg_stat_activity WHERE usename = 'nl_api' AND state <> 'idle';

COMMIT;
