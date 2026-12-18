-- ============================================================================
-- 00_verif_droits.sql — Inventaire de l'environnement et des droits disponibles
-- Auteur   : B (Adnane BIYOUD)
-- Exécuté  : en SYSDBA, dans le conteneur  (sqlplus / as sysdba)
-- Rôle     : prouver ce que l'environnement permet (sujet : "si vous ne disposez
--            pas des droits SYSDBA ... indiquez-le dès la première semaine").
--            La sortie alimente la section "Environnement" du rapport.
-- Sortie   : ../logs/00_verif_droits.log
-- Lecture seule : ne modifie rien. Relançable.
-- ============================================================================
ALTER SESSION SET CONTAINER = FREEPDB1;
SET LINESIZE 200 PAGESIZE 100 FEEDBACK OFF TRIMSPOOL ON
COLUMN valeur FORMAT A80
COLUMN element FORMAT A40
COLUMN username FORMAT A30
COLUMN account_status FORMAT A20
COLUMN profile FORMAT A20
COLUMN name FORMAT A30
SET SERVEROUTPUT ON
WHENEVER SQLERROR CONTINUE
SPOOL ../logs/00_verif_droits.log

PROMPT ===== 1. Version et architecture (2.1) =====
SELECT banner_full FROM v$version;
SELECT 'Conteneur courant' element, SYS_CONTEXT('USERENV','CON_NAME') valeur FROM dual
UNION ALL SELECT 'CDB ?', cdb FROM v$database
UNION ALL SELECT 'Nom de la base', name FROM v$database
UNION ALL SELECT 'Hôte', host_name FROM v$instance
UNION ALL SELECT 'Plateforme', platform_name FROM v$database
UNION ALL SELECT 'Mode archivelog (RMAN PITR)', log_mode FROM v$database
UNION ALL SELECT 'Flashback database', flashback_on FROM v$database
UNION ALL SELECT 'Session SYSDBA ?', SYS_CONTEXT('USERENV','ISDBA') FROM dual;
SELECT name, open_mode FROM v$pdbs;

PROMPT ===== 2. Mémoire (2.1) =====
SELECT name element, ROUND(bytes/1024/1024) || ' Mo' valeur FROM v$sgainfo
 WHERE name IN ('Maximum SGA Size','Buffer Cache Size','Shared Pool Size','Redo Buffers');
SELECT name element, value valeur FROM v$parameter
 WHERE name IN ('sga_target','sga_max_size','pga_aggregate_target','memory_target',
                'db_block_size','undo_retention','statistics_level','optimizer_mode',
                'db_create_file_dest','audit_trail');

PROMPT ===== 3. Options disponibles (licence de l'édition Free) =====
SELECT parameter element, value valeur FROM v$option
 WHERE parameter IN ('Unified Auditing','Partitioning','Advanced Security',
                     'Real Application Security','Fine-grained access control',
                     'Flashback Table','Flashback Database','Materialized view rewrite')
 ORDER BY parameter;

PROMPT ===== 4. Droits nécessaires au projet =====
SELECT 'Rôle AUDIT_ADMIN existe' element,
       CASE WHEN COUNT(*) > 0 THEN 'OUI' ELSE 'NON' END valeur FROM dba_roles WHERE role = 'AUDIT_ADMIN'
UNION ALL
SELECT 'Fonction ORA12C_VERIFY_FUNCTION (4.1)',
       CASE WHEN COUNT(*) > 0 THEN 'OUI' ELSE 'NON -> lancer @?/rdbms/admin/utlpwdmg.sql' END
  FROM dba_objects WHERE owner = 'SYS' AND object_name = 'ORA12C_VERIFY_FUNCTION'
UNION ALL
SELECT 'Package DBMS_XPLAN (3.2)',  CASE WHEN COUNT(*) > 0 THEN 'OUI' ELSE 'NON' END
  FROM dba_objects WHERE object_name = 'DBMS_XPLAN' AND object_type = 'PACKAGE'
UNION ALL
SELECT 'Package DBMS_RLS (VPD, 4.5)', CASE WHEN COUNT(*) > 0 THEN 'OUI' ELSE 'NON' END
  FROM dba_objects WHERE object_name = 'DBMS_RLS' AND object_type = 'PACKAGE'
UNION ALL
SELECT 'Répertoire DATA_PUMP_DIR (2.3)', NVL(MAX(directory_path), 'ABSENT')
  FROM dba_directories WHERE directory_name = 'DATA_PUMP_DIR';

PROMPT ===== 5. Test réel : création d'un tablespace (puis suppression) =====
-- db_create_file_dest est vide (pas d'OMF) : il faut donner un chemin complet.
-- Convention retenue pour 00_env_admin.sql : /opt/oracle/oradata/FREE/FREEPDB1/
DECLARE
  v_fichier VARCHAR2(200) := '/opt/oracle/oradata/FREE/FREEPDB1/ts_test_droits01.dbf';
BEGIN
  EXECUTE IMMEDIATE 'CREATE TABLESPACE ts_test_droits DATAFILE ''' || v_fichier || ''' SIZE 10M';
  EXECUTE IMMEDIATE 'DROP TABLESPACE ts_test_droits INCLUDING CONTENTS AND DATAFILES';
  DBMS_OUTPUT.PUT_LINE('-> création/suppression de tablespace : OK (' || v_fichier || ')');
EXCEPTION WHEN OTHERS THEN
  DBMS_OUTPUT.PUT_LINE('-> ÉCHEC création de tablespace : ' || SQLERRM);
END;
/

PROMPT ===== 6. Test réel : DISPLAY_CURSOR avec ALLSTATS LAST (3.2) =====
-- SERVEROUTPUT doit être OFF : sinon SQL*Plus exécute DBMS_OUTPUT.GET_LINES après la
-- requête, et DISPLAY_CURSOR(NULL, NULL) affiche le plan de CET appel au lieu de la requête.
SET SERVEROUTPUT OFF
SELECT /*+ GATHER_PLAN_STATISTICS */ COUNT(*) FROM dba_objects;
SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR(NULL, NULL, 'ALLSTATS LAST'));

PROMPT ===== 7. Comptes ouverts de la PDB (inventaire initial, 4.1) =====
SELECT username, account_status, profile FROM dba_users
 WHERE account_status = 'OPEN' ORDER BY username;

SPOOL OFF
PROMPT Sortie enregistrée dans logs/00_verif_droits.log
