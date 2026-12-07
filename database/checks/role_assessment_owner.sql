-- =============================================================================
-- NurseLearn AI — Conformité du rôle de cluster nl_assessment_owner (Q-S3), LECTURE SEULE.
-- Mêmes règles que les gardes de la migration 0013 (sections 10 et 11) ; sortie : « conforme » ou la liste des
-- écarts. Aucun mot de passe ni vérificateur n'est lu en clair ni affiché (seule sa présence est testée).
-- Exécuter en superutilisateur (lecture de pg_authid) : scripts\validate-phase2.3.1.ps1.
-- =============================================================================
BEGIN TRANSACTION READ ONLY;
WITH r AS (SELECT * FROM pg_roles WHERE rolname = 'nl_assessment_owner'),
problems AS (
  SELECT 'rôle absent' AS p WHERE NOT EXISTS (SELECT 1 FROM r)
  UNION ALL SELECT a FROM r, unnest(array_remove(ARRAY[
           CASE WHEN rolcanlogin THEN 'LOGIN' END, CASE WHEN rolsuper THEN 'SUPERUSER' END,
           CASE WHEN rolcreatedb THEN 'CREATEDB' END, CASE WHEN rolcreaterole THEN 'CREATEROLE' END,
           CASE WHEN rolreplication THEN 'REPLICATION' END, CASE WHEN rolbypassrls THEN 'BYPASSRLS' END,
           CASE WHEN rolinherit THEN 'INHERIT' END, CASE WHEN rolvaliduntil IS NOT NULL THEN 'VALID UNTIL' END,
           CASE WHEN rolconnlimit <> -1 THEN 'CONNECTION LIMIT' END], NULL)) a
  UNION ALL SELECT 'mot de passe défini' FROM pg_catalog.pg_authid a, r WHERE a.oid = r.oid AND a.rolpassword IS NOT NULL
  UNION ALL SELECT format('appartenance %s → %s', pg_get_userbyid(m.member), pg_get_userbyid(m.roleid))
              FROM pg_auth_members m, r WHERE m.roleid = r.oid OR m.member = r.oid
  UNION ALL SELECT 'configuration de rôle' FROM pg_db_role_setting s, r WHERE s.setrole = r.oid
  UNION ALL SELECT format('%s dépendance(s) %s dans %s', count(*), d.deptype::text, coalesce(db.datname, 'objets partagés'))
              FROM pg_shdepend d JOIN r ON d.refobjid = r.oid LEFT JOIN pg_database db ON db.oid = d.dbid
             WHERE d.refclassid = 'pg_authid'::regclass GROUP BY d.deptype, db.datname
  UNION ALL SELECT 'CREATE sur la base' FROM r WHERE has_database_privilege(r.oid, current_database(), 'CREATE')
  UNION ALL SELECT 'TEMP sur la base' FROM r WHERE has_database_privilege(r.oid, current_database(), 'TEMP')
  UNION ALL SELECT 'CREATE sur public' FROM r WHERE has_schema_privilege(r.oid, 'public', 'CREATE')
  UNION ALL SELECT format('%s sur %s', p, c.relname) FROM r, pg_class c,
                   unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) p
             WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p', 'v', 'm', 'f')
               AND has_table_privilege(r.oid, c.oid, p)
  UNION ALL SELECT format('EXECUTE sur %s', p.proname) FROM r, pg_proc p
             WHERE p.pronamespace = 'public'::regnamespace AND p.prosecdef AND has_function_privilege(r.oid, p.oid, 'EXECUTE')
)
SELECT coalesce(string_agg(p, ' ; ' ORDER BY p), 'conforme') FROM problems;
ROLLBACK;
