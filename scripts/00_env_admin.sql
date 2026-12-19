-- =====================================================================
-- 00_env_admin.sql : environnement, tablespace TS_SHOP, propriétaire SHOP
-- Auteur : A (Salma)      Exécuter en SYS (SYSDBA)
-- Relançable : ne crée que ce qui manque. La remise à zéro est 00_reset.sql
-- =====================================================================
SET ECHO ON SERVEROUTPUT ON LINESIZE 200 PAGESIZE 100
WHENEVER SQLERROR CONTINUE
ALTER SESSION SET CONTAINER = FREEPDB1;
SPOOL ../logs/00_env_admin.log

-- 1. Relevé de l'environnement (partie 2.1 du sujet)
SELECT banner_full FROM v$version;
SELECT version_full, host_name, instance_name FROM v$instance;
SELECT sys_context('USERENV','CON_NAME') AS con_name FROM dual;
SELECT name, value FROM v$parameter
 WHERE name IN ('sga_target','sga_max_size','pga_aggregate_target','memory_target','undo_retention');

-- 2. Tablespace dédié (dossier détecté depuis le fichier SYSTEM de la PDB)
DECLARE
  v_n   NUMBER;
  v_dir VARCHAR2(500);
BEGIN
  SELECT COUNT(*) INTO v_n FROM dba_tablespaces WHERE tablespace_name = 'TS_SHOP';
  IF v_n = 0 THEN
    SELECT REGEXP_SUBSTR(file_name, '^.*[\/]') INTO v_dir
      FROM dba_data_files WHERE tablespace_name = 'SYSTEM' AND ROWNUM = 1;
    EXECUTE IMMEDIATE 'CREATE TABLESPACE TS_SHOP DATAFILE ''' || v_dir ||
      'ts_shop01.dbf'' SIZE 500M AUTOEXTEND ON NEXT 100M MAXSIZE 2G';
    DBMS_OUTPUT.PUT_LINE('Tablespace TS_SHOP créé dans : ' || v_dir);
  ELSE
    DBMS_OUTPUT.PUT_LINE('TS_SHOP existe déjà : rien à faire.');
  END IF;
END;
/

-- 3. Propriétaire du schéma : sans mot de passe, aucune connexion possible
DECLARE v_n NUMBER;
BEGIN
  SELECT COUNT(*) INTO v_n FROM dba_users WHERE username = 'SHOP';
  IF v_n = 0 THEN
    EXECUTE IMMEDIATE 'CREATE USER SHOP NO AUTHENTICATION
      DEFAULT TABLESPACE TS_SHOP TEMPORARY TABLESPACE TEMP QUOTA 1G ON TS_SHOP';
    DBMS_OUTPUT.PUT_LINE('Utilisateur SHOP créé.');
  ELSE
    DBMS_OUTPUT.PUT_LINE('SHOP existe déjà : rien à faire.');
  END IF;
END;
/

-- 4. Privilèges système : AUCUN (moindre privilège)
--    SHOP n'a ni mot de passe ni CREATE SESSION : personne ne se connecte en SHOP.
--    Tous les objets du schéma (tables, vues, procédures) sont créés par SYS
--    avec le préfixe shop. ; SHOP n'a donc besoin d'aucun privilège CREATE.
--    Seul le quota sur TS_SHOP est nécessaire (il permet aux segments de SHOP
--    d'occuper de l'espace). Révision B, voir JOURNAL D-23.
--    Relançable : retire les privilèges éventuellement accordés par une version
--    précédente de ce script.
BEGIN
  FOR r IN (SELECT privilege FROM dba_sys_privs WHERE grantee = 'SHOP') LOOP
    EXECUTE IMMEDIATE 'REVOKE ' || r.privilege || ' FROM SHOP';
    DBMS_OUTPUT.PUT_LINE('Privilège retiré à SHOP : ' || r.privilege);
  END LOOP;
END;
/

-- 5. Vérifications (preuves pour le rapport)
SELECT tablespace_name, status, contents FROM dba_tablespaces WHERE tablespace_name = 'TS_SHOP';
SELECT file_name, ROUND(bytes/1024/1024) AS mo, autoextensible FROM dba_data_files WHERE tablespace_name = 'TS_SHOP';
SELECT username, authentication_type, default_tablespace FROM dba_users WHERE username = 'SHOP';
SELECT tablespace_name, ROUND(max_bytes/1024/1024) AS quota_mo FROM dba_ts_quotas WHERE username = 'SHOP';
-- Attendu : aucune ligne (no rows selected)
SELECT privilege FROM dba_sys_privs WHERE grantee = 'SHOP' ORDER BY 1;
SPOOL OFF