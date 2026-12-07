-- =============================================================================
-- NurseLearn AI — Empreinte des comptes et privilèges du cluster APPLICATIF (EV-3), LECTURE SEULE.
-- Sortie « clé|empreinte md5 » : attributs, appartenances, réglages et vérificateur de mot de passe de chaque rôle
-- nl_* et de l'administrateur, propriétaires et ACL de la base. Les empreintes sont COMPARÉES en mémoire avant et
-- après la validation (scripts\validate-phase2.3.1.ps1) ; elles ne sont ni affichées ni journalisées, et aucun
-- mot de passe ni vérificateur n'est lu en clair par le script.
-- =============================================================================
BEGIN TRANSACTION READ ONLY;
SELECT 'role:' || a.rolname || ':attributs|' || md5(concat_ws('#', a.rolsuper, a.rolinherit, a.rolcreaterole, a.rolcreatedb,
         a.rolcanlogin, a.rolreplication, a.rolbypassrls, a.rolconnlimit, a.rolvaliduntil,
         (SELECT string_agg(pg_get_userbyid(m.roleid) || '>' || m.admin_option, ',' ORDER BY 1) FROM pg_auth_members m WHERE m.member = a.oid),
         (SELECT string_agg(pg_get_userbyid(m.member) || '<' || m.admin_option, ',' ORDER BY 1) FROM pg_auth_members m WHERE m.roleid = a.oid),
         (SELECT string_agg(array_to_string(s.setconfig, ';'), ',' ORDER BY 1) FROM pg_db_role_setting s WHERE s.setrole = a.oid)))
  FROM pg_authid a WHERE a.rolname LIKE 'nl\_%' OR a.oid = (SELECT datdba FROM pg_database WHERE datname = current_database())
UNION ALL
SELECT 'role:' || a.rolname || ':verificateur|' || md5(md5(coalesce(a.rolpassword, '')))
  FROM pg_authid a WHERE a.rolname LIKE 'nl\_%' OR a.oid = (SELECT datdba FROM pg_database WHERE datname = current_database())
 ORDER BY 1;
SELECT 'proprietaires_et_acl|' || md5(concat_ws('#',
  (SELECT string_agg(c.relname || ':' || pg_get_userbyid(c.relowner) || ':' || coalesce(c.relacl::text, ''), ',' ORDER BY c.relname)
     FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace),
  (SELECT string_agg(a.attrelid::regclass || '.' || a.attname || ':' || a.attacl::text, ',' ORDER BY 1)
     FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid WHERE c.relnamespace = 'public'::regnamespace AND a.attacl IS NOT NULL),
  (SELECT string_agg(p.oid::regprocedure || ':' || pg_get_userbyid(p.proowner) || ':' || coalesce(p.proacl::text, '') || ':' || p.prosecdef
            || ':' || coalesce(array_to_string(p.proconfig, ';'), ''), ',' ORDER BY 1) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace),
  (SELECT nspacl::text || pg_get_userbyid(nspowner) FROM pg_namespace WHERE nspname = 'public'),
  (SELECT datacl::text FROM pg_database WHERE datname = current_database())));
ROLLBACK;
