-- ============================================================================
-- 07t_test_outil.sql — Démonstration et test du banc de mesure (sans le schéma SHOP)
-- Auteur   : B (Adnane BIYOUD)
-- Exécuté  : en SYSDBA dans le conteneur :
--            echo exit | sqlplus -s / as sysdba @07t_test_outil.sql
-- Rôle     : prouver que 07_mesures_outils.sql fonctionne de bout en bout sur
--            un cas simple, en suivant la démarche imposée par le sujet :
--            référence -> plan -> UNE modification (un index) -> mesure -> plan
--            -> équivalence des résultats -> tableau des médianes.
-- Crée puis supprime un schéma jetable TEST_MESURE. Relançable.
-- Sortie   : ../logs/07t_test_outil.log
-- ============================================================================
ALTER SESSION SET CONTAINER = FREEPDB1;
SET SERVEROUTPUT ON SIZE UNLIMITED
SET LINESIZE 220 PAGESIZE 100 TRIMSPOOL ON FEEDBACK OFF VERIFY OFF
SPOOL ../logs/07t_test_outil.log

PROMPT ===== 0. Schéma jetable TEST_MESURE =====
BEGIN
  EXECUTE IMMEDIATE 'DROP USER test_mesure CASCADE';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -1918 THEN RAISE; END IF;
END;
/
CREATE USER test_mesure NO AUTHENTICATION
  DEFAULT TABLESPACE users QUOTA UNLIMITED ON users;

@@07_mesures_outils.sql TEST_MESURE
SET SERVEROUTPUT ON SIZE UNLIMITED
SET FEEDBACK OFF

PROMPT ===== 1. Données de test (copie de DBA_OBJECTS) et statistiques =====
CREATE TABLE test_mesure.t_test AS
  SELECT object_id, owner, object_name, object_type, created FROM dba_objects;
EXEC DBMS_STATS.GATHER_TABLE_STATS('TEST_MESURE', 'T_TEST')
SELECT COUNT(*) AS nb_lignes_t_test FROM test_mesure.t_test;

COLUMN id_test NEW_VALUE id_test NOPRINT
SELECT MAX(object_id) id_test FROM test_mesure.t_test WHERE object_type = 'TABLE';

PROMPT ===== 2. Référence (BASE) : pas d'index sur object_id =====
EXEC test_mesure.mesurer('TEST', 'BASE', q'[SELECT /* TEST_BASE */ object_id, owner, object_name FROM t_test WHERE object_id = :id_client]', p_id_client => &id_test, p_commentaire => 'parcours complet attendu')
EXEC test_mesure.preparer_plan(q'[SELECT /* TEST_BASE */ object_id, owner, object_name FROM t_test WHERE object_id = :id_client]', p_id_client => &id_test)
@@07p_plan.sql TEST_MESURE

PROMPT ===== 3. UNE modification : index sur object_id =====
CREATE INDEX test_mesure.ix_t_test_id ON test_mesure.t_test (object_id);

PROMPT ===== 4. Mesure après modification (V1_INDEX) =====
EXEC test_mesure.mesurer('TEST', 'V1_INDEX', q'[SELECT /* TEST_V1 */ object_id, owner, object_name FROM t_test WHERE object_id = :id_client]', p_id_client => &id_test, p_commentaire => 'accès par index attendu')
EXEC test_mesure.preparer_plan(q'[SELECT /* TEST_V1 */ object_id, owner, object_name FROM t_test WHERE object_id = :id_client]', p_id_client => &id_test)
@@07p_plan.sql TEST_MESURE

PROMPT ===== 5. Équivalence des résultats (deux MINUS croisés) =====
EXEC test_mesure.verifier_equivalence(q'[SELECT /* TEST_BASE */ object_id, owner, object_name FROM t_test WHERE object_id = :id_client]', q'[SELECT /* TEST_V1 */ object_id, owner, object_name FROM t_test WHERE object_id = :id_client]', p_id_client => &id_test)

PROMPT ===== 6. Tableau comparatif (médianes, chauffe exclue) =====
COLUMN requete FORMAT A8
COLUMN version FORMAT A10
COLUMN parametres FORMAT A16
SELECT requete, version, parametres, nb_runs, temps_median_ms, temps_min_ms, temps_max_ms,
       lectures_logiques, lectures_physiques_max, lignes
  FROM test_mesure.v_mesures_mediane
 ORDER BY version;

PROMPT ===== 7. Détail des exécutions (la chauffe est le run 0) =====
SELECT version, numero_run, chauffe, temps_ms, buffer_gets, physical_reads, lignes
  FROM test_mesure.mesures ORDER BY version, numero_run;

PROMPT ===== 8. Nettoyage =====
DROP USER test_mesure CASCADE;
PROMPT Schéma TEST_MESURE supprimé.

SPOOL OFF
PROMPT Sortie enregistrée dans logs/07t_test_outil.log
