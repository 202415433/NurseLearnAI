-- =============================================================================
-- NurseLearn AI — Marqueur d'un cluster PostgreSQL de TEST jetable (EV-3).
-- Exécuté UNIQUEMENT au provisionnement d'une instance de test (conteneur jetable, service CI) :
--   psql -v ON_ERROR_STOP=1 -v token=<jeton aléatoire> -d postgres -f testing/isolated_test_marker.sql
-- La garde `testing/nl_test_isolation.py` exige ce marqueur (jeton égal à NL_TEST_CLUSTER_TOKEN et identifiant
-- système du cluster inchangé) avant toute instruction de test ; elle refuse sinon. Ne jamais exécuter ce fichier
-- sur le cluster applicatif.
-- =============================================================================
\set ON_ERROR_STOP 1
SELECT 'CREATE DATABASE nl_isolated_test_cluster'
 WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = 'nl_isolated_test_cluster') \gexec
\connect nl_isolated_test_cluster
CREATE TABLE IF NOT EXISTS nl_isolation_marker (
  singleton         boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  token             text    NOT NULL CHECK (length(token) >= 24),
  system_identifier bigint  NOT NULL,
  created_at        timestamptz NOT NULL DEFAULT now()
);
-- Un marqueur existant n'est jamais remplacé : un second provisionnement échoue (conflit de clé).
INSERT INTO nl_isolation_marker (token, system_identifier)
SELECT :'token', system_identifier FROM pg_control_system();
REVOKE ALL ON nl_isolation_marker FROM PUBLIC;
