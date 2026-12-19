-- ============================================================================
-- 05a_comptes_pii_injection.sql — Partie 4 : comptes, données personnelles, injection
-- Auteur   : B (Adnane BIYOUD)          Relecteur : A (Salma ATANAN)
-- Exécuté  : en SYSDBA dans le conteneur (appelé par 05_securite.sql)
-- Prérequis: secrets.sql (copie de secrets.example.sql) ; comptes de test créés
--            par 03_acces.sql.
-- Sortie   : ../logs/05a_comptes_pii_injection.log
-- Relançable : oui.
--
-- Section 1 (4.1) Comptes et mots de passe ........ FAIT
-- Section 2 (4.3) Données personnelles ............. à compléter quand SHOP existe
-- Section 3 (4.4) Injection SQL .................... à compléter quand SHOP existe
--
-- ATTENTION : la section 1.3 provoque 5 échecs de connexion volontaires.
-- Ils sont enregistrés par la politique d'audit des échecs de connexion (05b, A).
-- ============================================================================
ALTER SESSION SET CONTAINER = FREEPDB1;
@@secrets.sql
SET SERVEROUTPUT ON SIZE UNLIMITED
SET LINESIZE 200 PAGESIZE 100 TRIMSPOOL ON FEEDBACK ON VERIFY OFF ECHO OFF
COLUMN username       FORMAT A22
COLUMN account_status FORMAT A20
COLUMN profile        FORMAT A16
COLUMN resource_name  FORMAT A26
COLUMN limit          FORMAT A26
COLUMN authentication_type FORMAT A14
SPOOL ../logs/05a_comptes_pii_injection.log

PROMPT ######################################################################
PROMPT # SECTION 1 (4.1) — COMPTES ET MOTS DE PASSE
PROMPT ######################################################################

PROMPT ===== 1.1 Profil PROFIL_APPLI =====
-- Choix (à justifier dans le rapport) :
--   5 échecs -> verrouillage 1 h (assez long pour bloquer une attaque par force
--   brute, assez court pour ne pas immobiliser un opérateur légitime) ;
--   expiration à 90 jours + 7 jours de grâce ; réutilisation interdite pendant
--   365 jours ET avant 5 changements ; complexité ORA12C_VERIFY_FUNCTION ;
--   compte inactif 90 jours -> verrouillé.
DECLARE
  v_limites VARCHAR2(1000) :=
       ' LIMIT FAILED_LOGIN_ATTEMPTS 5'
    || ' PASSWORD_LOCK_TIME 1/24'
    || ' PASSWORD_LIFE_TIME 90'
    || ' PASSWORD_GRACE_TIME 7'
    || ' PASSWORD_REUSE_TIME 365'
    || ' PASSWORD_REUSE_MAX 5'
    || ' INACTIVE_ACCOUNT_TIME 90'
    || ' PASSWORD_VERIFY_FUNCTION ORA12C_VERIFY_FUNCTION';
BEGIN
  EXECUTE IMMEDIATE 'CREATE PROFILE profil_appli' || v_limites;
  DBMS_OUTPUT.PUT_LINE('Profil PROFIL_APPLI créé.');
EXCEPTION WHEN OTHERS THEN
  IF SQLCODE = -2379 THEN   -- profil déjà existant : on réapplique les limites
    EXECUTE IMMEDIATE 'ALTER PROFILE profil_appli' || v_limites;
    DBMS_OUTPUT.PUT_LINE('Profil PROFIL_APPLI déjà présent : limites réappliquées.');
  ELSE RAISE; END IF;
END;
/
SELECT resource_name, limit FROM dba_profiles
 WHERE profile = 'PROFIL_APPLI' AND resource_type = 'PASSWORD'
 ORDER BY resource_name;

PROMPT ===== 1.2 Affectation du profil aux comptes de test =====
BEGIN
  FOR u IN (SELECT username FROM dba_users
             WHERE username IN ('USR_OPERATEUR','USR_REPORTING','ADM_SHOP')) LOOP
    EXECUTE IMMEDIATE 'ALTER USER ' || u.username || ' PROFILE profil_appli';
    DBMS_OUTPUT.PUT_LINE('Profil affecté à ' || u.username);
  END LOOP;
END;
/
SELECT username, profile, account_status FROM dba_users
 WHERE username IN ('USR_OPERATEUR','USR_REPORTING','ADM_SHOP') ORDER BY username;

PROMPT ===== 1.3 Démonstration du verrouillage (5 échecs puis ORA-28000) =====
WHENEVER SQLERROR CONTINUE
PROMPT -- Tentative 1/5 avec un mauvais mot de passe (attendu : ORA-01017)
CONNECT usr_operateur/"Faux#Mdp2026x"@//localhost:1521/FREEPDB1
PROMPT -- Tentative 2/5 (attendu : ORA-01017)
CONNECT usr_operateur/"Faux#Mdp2026x"@//localhost:1521/FREEPDB1
PROMPT -- Tentative 3/5 (attendu : ORA-01017)
CONNECT usr_operateur/"Faux#Mdp2026x"@//localhost:1521/FREEPDB1
PROMPT -- Tentative 4/5 (attendu : ORA-01017)
CONNECT usr_operateur/"Faux#Mdp2026x"@//localhost:1521/FREEPDB1
PROMPT -- Tentative 5/5 (attendu : ORA-01017, le compte se verrouille)
CONNECT usr_operateur/"Faux#Mdp2026x"@//localhost:1521/FREEPDB1
PROMPT -- Tentative 6 avec le BON mot de passe (attendu : ORA-28000, compte verrouillé)
CONNECT usr_operateur/"&pwd_operateur"@//localhost:1521/FREEPDB1

PROMPT -- Retour en SYSDBA pour constater l'état du compte
CONNECT / AS SYSDBA
ALTER SESSION SET CONTAINER = FREEPDB1;
SET SERVEROUTPUT ON SIZE UNLIMITED
SELECT username, account_status, lock_date FROM dba_users WHERE username = 'USR_OPERATEUR';

PROMPT -- Déverrouillage (pour que le script soit relançable et la suite utilisable)
ALTER USER usr_operateur ACCOUNT UNLOCK;
SELECT username, account_status FROM dba_users WHERE username = 'USR_OPERATEUR';

PROMPT ===== 1.4 Complexité : un mot de passe faible est refusé =====
PROMPT -- Attendu : ORA-28003 (échec de la vérification) + ORA-20000 (raison)
ALTER USER usr_reporting IDENTIFIED BY "abc";
PROMPT -- Attendu : refusé aussi (pas de chiffre)
ALTER USER usr_reporting IDENTIFIED BY "motdepasselong";

PROMPT ===== 1.5 Propriétaire du schéma SHOP =====
-- SHOP ne doit servir à aucune connexion : il possède les objets, donc les
-- droits de les modifier ou de les supprimer. Créé en NO AUTHENTICATION
-- (aucun mot de passe => aucune connexion possible), il reste utilisable par les
-- scripts via SYSDBA + ALTER SESSION SET CURRENT_SCHEMA = SHOP.
-- Attendu : AUTHENTICATION_TYPE = NONE (ou ACCOUNT_STATUS = LOCKED).
SELECT username, authentication_type, account_status FROM dba_users WHERE username = 'SHOP';

PROMPT ===== 1.6 Inventaire : privilèges accordés à PUBLIC sur nos objets =====
SELECT owner, table_name, privilege FROM dba_tab_privs
 WHERE grantee = 'PUBLIC' AND owner IN ('SHOP') ORDER BY table_name;
PROMPT -- Correction : révocation de tout privilège PUBLIC sur les objets de SHOP
BEGIN
  FOR p IN (SELECT owner, table_name, privilege FROM dba_tab_privs
             WHERE grantee = 'PUBLIC' AND owner = 'SHOP') LOOP
    EXECUTE IMMEDIATE 'REVOKE ' || p.privilege || ' ON ' || p.owner || '.' || p.table_name || ' FROM PUBLIC';
    DBMS_OUTPUT.PUT_LINE('Révoqué : ' || p.privilege || ' ON ' || p.table_name || ' FROM PUBLIC');
  END LOOP;
END;
/

PROMPT ===== 1.7 Inventaire : comptes ouverts de la PDB =====
SELECT username, account_status, profile, authentication_type, oracle_maintained
  FROM dba_users WHERE account_status = 'OPEN' ORDER BY oracle_maintained, username;

PROMPT ===== 1.8 Inventaire : comptes avec mot de passe par défaut =====
SELECT username FROM dba_users_with_defpwd ORDER BY username;

PROMPT ===== 1.9 Inventaire : privilèges système accordés à PUBLIC =====
SELECT privilege FROM dba_sys_privs WHERE grantee = 'PUBLIC' ORDER BY privilege;

PROMPT ######################################################################
PROMPT # SECTION 2 (4.3) — DONNÉES PERSONNELLES : à compléter (schéma SHOP)
PROMPT # SECTION 3 (4.4) — INJECTION SQL           : à compléter (schéma SHOP)
PROMPT ######################################################################

SPOOL OFF
PROMPT Sortie enregistrée dans logs/05a_comptes_pii_injection.log
