-- ============================================================================
-- 05t_test_comptes.sql — Test de la section 1 de 05a AVANT que 03_acces.sql existe
-- Auteur   : B (Adnane BIYOUD)
-- Exécuté  : en SYSDBA dans le conteneur :
--            echo exit | sqlplus -s / as sysdba @05t_test_comptes.sql
-- Crée provisoirement USR_OPERATEUR et USR_REPORTING (CREATE SESSION seul),
-- lance 05a, puis supprime ces comptes et le profil. Relançable.
-- ============================================================================
ALTER SESSION SET CONTAINER = FREEPDB1;
@@secrets.sql
SET SERVEROUTPUT ON VERIFY OFF FEEDBACK ON

BEGIN
  FOR u IN (SELECT username FROM dba_users WHERE username IN ('USR_OPERATEUR','USR_REPORTING')) LOOP
    EXECUTE IMMEDIATE 'DROP USER ' || u.username || ' CASCADE';
  END LOOP;
END;
/
CREATE USER usr_operateur IDENTIFIED BY "&pwd_operateur";
CREATE USER usr_reporting IDENTIFIED BY "&pwd_reporting";
GRANT CREATE SESSION TO usr_operateur, usr_reporting;

@@05a_comptes_pii_injection.sql

PROMPT ===== Nettoyage du test =====
CONNECT / AS SYSDBA
ALTER SESSION SET CONTAINER = FREEPDB1;
DROP USER usr_operateur CASCADE;
DROP USER usr_reporting CASCADE;
DROP PROFILE profil_appli CASCADE;
PROMPT Comptes de test et profil supprimés.
