-- ============================================================================
-- 00_reset.sql — Remise à zéro complète de l'environnement du projet
-- Auteur   : B (Adnane BIYOUD)
-- Exécuté  : en SYSDBA, dans le conteneur  (sqlplus / as sysdba)
-- Rôle     : supprimer tout ce que les scripts du projet créent, pour pouvoir
--            reconstruire la base depuis zéro (exigence de reproductibilité).
-- Relançable : oui. Chaque suppression ignore l'erreur "n'existe pas".
-- ATTENTION : détruit toutes les données du schéma SHOP.
-- ============================================================================
ALTER SESSION SET CONTAINER = FREEPDB1;
SET SERVEROUTPUT ON SIZE UNLIMITED
SET FEEDBACK OFF
WHENEVER SQLERROR EXIT FAILURE

PROMPT === 00_reset : début ===

DECLARE
  -- Exécute une instruction et ignore les codes d'erreur "objet absent"
  PROCEDURE exec_ignore(p_sql VARCHAR2, p_codes VARCHAR2) IS
  BEGIN
    EXECUTE IMMEDIATE p_sql;
    DBMS_OUTPUT.PUT_LINE('OK     : ' || p_sql);
  EXCEPTION
    WHEN OTHERS THEN
      IF INSTR(p_codes, '[' || SQLCODE || ']') > 0 THEN
        DBMS_OUTPUT.PUT_LINE('absent : ' || p_sql);
      ELSE
        RAISE;
      END IF;
  END;
BEGIN
  -- 1) Politiques d'audit du projet (préfixe POL_) : NOAUDIT puis DROP
  FOR p IN (SELECT DISTINCT policy_name FROM audit_unified_enabled_policies
            WHERE policy_name LIKE 'POL\_%' ESCAPE '\') LOOP
    exec_ignore('NOAUDIT POLICY ' || p.policy_name, '[-46357]');
  END LOOP;
  FOR p IN (SELECT DISTINCT policy_name FROM audit_unified_policies
            WHERE policy_name LIKE 'POL\_%' ESCAPE '\') LOOP
    exec_ignore('DROP AUDIT POLICY ' || p.policy_name, '[-46357]');
  END LOOP;

  -- 2) Fermer les sessions ouvertes des comptes du projet (sinon ORA-01940)
  FOR s IN (SELECT sid, serial# FROM v$session
            WHERE username IN ('SHOP','USR_OPERATEUR','USR_REPORTING','ADM_SHOP','SHOP_RESTORE')) LOOP
    exec_ignore('ALTER SYSTEM KILL SESSION ''' || s.sid || ',' || s.serial# || ''' IMMEDIATE', '[-30]');
  END LOOP;

  -- 3) Comptes (CASCADE supprime aussi leurs objets)
  exec_ignore('DROP USER USR_OPERATEUR CASCADE', '[-1918]');
  exec_ignore('DROP USER USR_REPORTING CASCADE', '[-1918]');
  exec_ignore('DROP USER ADM_SHOP CASCADE',      '[-1918]');
  exec_ignore('DROP USER SHOP_RESTORE CASCADE',  '[-1918]');
  exec_ignore('DROP USER SHOP CASCADE',          '[-1918]');

  -- 4) Rôles et profil
  exec_ignore('DROP ROLE ROLE_OPERATEUR', '[-1919]');
  exec_ignore('DROP ROLE ROLE_REPORTING', '[-1919]');
  exec_ignore('DROP PROFILE PROFIL_APPLI CASCADE', '[-2380]');

  -- 5) Répertoire Data Pump et tablespace
  exec_ignore('DROP DIRECTORY DP_SHOP', '[-4043]');
  exec_ignore('DROP TABLESPACE TS_SHOP INCLUDING CONTENTS AND DATAFILES', '[-959]');
END;
/

PROMPT === Contrôle : il ne doit rester aucun objet du projet ===
SET FEEDBACK ON
SELECT 'USER'       type_objet, username  nom FROM dba_users
 WHERE username IN ('SHOP','USR_OPERATEUR','USR_REPORTING','ADM_SHOP','SHOP_RESTORE')
UNION ALL SELECT 'ROLE', role FROM dba_roles WHERE role IN ('ROLE_OPERATEUR','ROLE_REPORTING')
UNION ALL SELECT DISTINCT 'PROFILE', profile FROM dba_profiles WHERE profile = 'PROFIL_APPLI'
UNION ALL SELECT 'TABLESPACE', tablespace_name FROM dba_tablespaces WHERE tablespace_name = 'TS_SHOP'
UNION ALL SELECT 'DIRECTORY', directory_name FROM dba_directories WHERE directory_name = 'DP_SHOP';

PROMPT === 00_reset : terminé (attendu : "no rows selected") ===
