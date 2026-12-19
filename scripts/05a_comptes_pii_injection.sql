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
-- Section 2 (4.3) Données personnelles ............. FAIT (nécessite SHOP + 03_acces)
-- Section 3 (4.4) Injection SQL .................... FAIT (nécessite SHOP + 03_acces)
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
PROMPT # SECTION 2 (4.3) — DONNÉES PERSONNELLES
PROMPT ######################################################################
-- Prérequis : schéma SHOP (01_schema.sql) et vues/rôles (03_acces.sql).

PROMPT ===== 2.1 Classification des colonnes de CLIENTS (stockée en commentaires) =====
-- La classification est enregistrée dans le dictionnaire (COMMENT ON COLUMN) :
-- elle est ainsi visible, versionnée avec les scripts et vérifiable par requête.
COMMENT ON COLUMN shop.clients.id_client        IS 'NON SENSIBLE - identifiant technique';
COMMENT ON COLUMN shop.clients.nom              IS 'IDENTIFIANTE - exclue du reporting';
COMMENT ON COLUMN shop.clients.prenom           IS 'IDENTIFIANTE - exclue du reporting';
COMMENT ON COLUMN shop.clients.email            IS 'IDENTIFIANTE - remplacee par un pseudonyme SHA-256 dans V_CLIENTS_ANALYSE';
COMMENT ON COLUMN shop.clients.telephone        IS 'IDENTIFIANTE - exclue du reporting';
COMMENT ON COLUMN shop.clients.adresse          IS 'IDENTIFIANTE - exclue du reporting';
COMMENT ON COLUMN shop.clients.region           IS 'NON SENSIBLE - utile aux analyses';
COMMENT ON COLUMN shop.clients.date_inscription IS 'NON SENSIBLE - utile aux analyses';
COLUMN column_name FORMAT A18
COLUMN comments    FORMAT A80
SELECT column_name, comments FROM dba_col_comments
 WHERE owner = 'SHOP' AND table_name = 'CLIENTS' ORDER BY column_name;

PROMPT ===== 2.2 Contrôle : aucune colonne identifiante dans V_CLIENTS_ANALYSE (attendu : no rows) =====
SELECT v.column_name
  FROM dba_tab_columns v
  JOIN dba_col_comments c
    ON c.owner = 'SHOP' AND c.table_name = 'CLIENTS' AND c.column_name = v.column_name
 WHERE v.owner = 'SHOP' AND v.table_name = 'V_CLIENTS_ANALYSE'
   AND c.comments LIKE 'IDENTIFIANTE%';
PROMPT -- Colonnes réellement exposées au reporting :
SELECT column_name, data_type FROM dba_tab_columns
 WHERE owner = 'SHOP' AND table_name = 'V_CLIENTS_ANALYSE' ORDER BY column_id;

PROMPT ===== 2.3 Contrôle : ROLE_REPORTING n'a aucun droit sur la table CLIENTS (attendu : no rows) =====
SELECT grantee, table_name, privilege FROM dba_tab_privs
 WHERE owner = 'SHOP' AND table_name = 'CLIENTS'
   AND grantee IN ('ROLE_REPORTING','USR_REPORTING');
PROMPT -- (Preuve par connexion : logs/03_acces.log, SELECT sur SHOP.CLIENTS -> ORA-00942)

PROMPT ===== 2.4 TDE et Data Redaction : non utilisés (licence) =====
SELECT parameter, value FROM v$option WHERE parameter LIKE '%Advanced Security%';
PROMPT -- Aucune ligne / FALSE : l'option Advanced Security n'est pas couverte par l'édition Free.
PROMPT -- TDE chiffrerait les données au repos (fichiers, sauvegardes, dumps) : un vol de disque
PROMPT --   ne révélerait rien, sans changer les requêtes.
PROMPT -- Data Redaction masquerait les colonnes à l'affichage selon l'utilisateur (ex. e-mail
PROMPT --   partiellement masqué pour le reporting), sans créer de vue.
PROMPT -- Ici, la protection repose sur les vues + les droits (aucun accès à la table).

PROMPT ######################################################################
PROMPT # SECTION 3 (4.4) — INJECTION SQL
PROMPT ######################################################################
ALTER SESSION SET CURRENT_SCHEMA = SHOP;

PROMPT ===== 3.1 Version VULNÉRABLE : requête construite par concaténation =====
-- NE JAMAIS ACCORDER À QUI QUE CE SOIT : conservée uniquement pour la démonstration.
CREATE OR REPLACE PROCEDURE rechercher_clients_vuln (
  p_nom      IN  VARCHAR2,
  p_resultat OUT SYS_REFCURSOR
) AUTHID DEFINER AS
  v_sql VARCHAR2(4000);
BEGIN
  v_sql := 'SELECT id_client, nom, prenom, region FROM shop.clients WHERE nom = '''
           || p_nom || '''';
  OPEN p_resultat FOR v_sql;
END rechercher_clients_vuln;
/
SHOW ERRORS PROCEDURE shop.rechercher_clients_vuln

PROMPT ===== 3.2 Version CORRIGÉE : variable de liaison (SQL statique) =====
-- p_nom est une VALEUR liée, jamais du texte SQL : aucune valeur ne peut changer
-- la structure de la requête. Noms d'objets qualifiés (shop.clients) pour éviter
-- tout détournement de la résolution de noms.
-- AUTHID DEFINER (choix justifié dans le rapport) : la procédure s'exécute avec
-- les droits de SHOP, donc l'opérateur peut chercher un client même si on lui
-- retire un jour le SELECT direct sur CLIENTS (accès encapsulé, colonnes limitées
-- à id, nom, prénom, région). Contrepartie : un code DEFINER doit être sûr, car il
-- agit avec les droits du propriétaire -> c'est exactement pourquoi la version
-- vulnérable (DEFINER + concaténation) serait la pire combinaison possible.
-- Si une concaténation est inévitable (nom de table ou de colonne variable),
-- valider l'identifiant avec DBMS_ASSERT.SIMPLE_SQL_NAME / ENQUOTE_NAME.
CREATE OR REPLACE PROCEDURE rechercher_clients (
  p_nom      IN  VARCHAR2,
  p_resultat OUT SYS_REFCURSOR
) AUTHID DEFINER AS
BEGIN
  OPEN p_resultat FOR
    SELECT id_client, nom, prenom, region
      FROM shop.clients
     WHERE nom = p_nom;
END rechercher_clients;
/
SHOW ERRORS PROCEDURE shop.rechercher_clients

ALTER SESSION SET CURRENT_SCHEMA = SYS;

PROMPT ===== 3.3 Démonstration côte à côte =====
SET SERVEROUTPUT ON SIZE UNLIMITED
DECLARE
  v_nom_normal VARCHAR2(100);
  v_attaque    CONSTANT VARCHAR2(100) := q'[x' OR '1'='1]';
  v_union      CONSTANT VARCHAR2(200) := q'[x' UNION SELECT id_client, email, telephone, region FROM shop.clients WHERE '1'='1]';
  n_total NUMBER;

  PROCEDURE tester(p_version VARCHAR2, p_nom VARCHAR2, p_afficher BOOLEAN DEFAULT FALSE) IS
    rc SYS_REFCURSOR;
    v_id NUMBER; v_n VARCHAR2(200); v_p VARCHAR2(200); v_r VARCHAR2(200);
    n NUMBER := 0;
  BEGIN
    IF p_version = 'VULN' THEN shop.rechercher_clients_vuln(p_nom, rc);
    ELSE                       shop.rechercher_clients(p_nom, rc);
    END IF;
    LOOP
      FETCH rc INTO v_id, v_n, v_p, v_r;
      EXIT WHEN rc%NOTFOUND;
      n := n + 1;
      IF p_afficher AND n <= 3 THEN
        DBMS_OUTPUT.PUT_LINE('      ligne ' || n || ' : ' || v_id || ' | ' || v_n || ' | ' || v_p || ' | ' || v_r);
      END IF;
    END LOOP;
    CLOSE rc;
    DBMS_OUTPUT.PUT_LINE(RPAD(p_version, 9) || ' -> ' || LPAD(n, 6) || ' client(s)   [p_nom = ' || p_nom || ']');
  EXCEPTION WHEN OTHERS THEN
    DBMS_OUTPUT.PUT_LINE(RPAD(p_version, 9) || ' -> ERREUR ' || SQLERRM || '   [p_nom = ' || p_nom || ']');
  END;
BEGIN
  SELECT nom INTO v_nom_normal FROM shop.clients ORDER BY id_client FETCH FIRST 1 ROW ONLY;
  SELECT COUNT(*) INTO n_total FROM shop.clients;
  DBMS_OUTPUT.PUT_LINE('Nombre total de clients : ' || n_total);
  DBMS_OUTPUT.PUT_LINE('--- 1) Valeur normale : les deux versions donnent le même résultat');
  tester('VULN',     v_nom_normal);
  tester('CORRIGEE', v_nom_normal);
  DBMS_OUTPUT.PUT_LINE('--- 2) Attaque OR ''1''=''1'' : la version vulnérable renvoie TOUS les clients');
  tester('VULN',     v_attaque);
  tester('CORRIGEE', v_attaque);
  DBMS_OUTPUT.PUT_LINE('--- 3) Attaque UNION : la version vulnérable fait fuir e-mails et téléphones');
  tester('VULN',     v_union, TRUE);
  tester('CORRIGEE', v_union);
END;
/

PROMPT ===== 3.4 Droits : EXECUTE accordé uniquement sur la version corrigée =====
GRANT EXECUTE ON shop.rechercher_clients TO role_operateur;
SELECT grantee, table_name, privilege FROM dba_tab_privs
 WHERE owner = 'SHOP' AND table_name LIKE 'RECHERCHER_CLIENTS%' ORDER BY table_name;

PROMPT ===== 3.5 Test en tant qu'USR_OPERATEUR =====
CONNECT usr_operateur/"&pwd_operateur"@//localhost:1521/FREEPDB1
SET SERVEROUTPUT ON
VARIABLE rc REFCURSOR
PROMPT -- [AUTORISÉ] version corrigée, attaque neutralisée (attendu : no rows selected)
EXEC shop.rechercher_clients(q'[x' OR '1'='1]', :rc)
PRINT rc
PROMPT -- [REFUSÉ] version vulnérable (attendu : PLS-00201, la procédure est invisible)
EXEC shop.rechercher_clients_vuln(q'[x' OR '1'='1]', :rc)

PROMPT -- Retour en SYSDBA
CONNECT / AS SYSDBA
ALTER SESSION SET CONTAINER = FREEPDB1;

SPOOL OFF
PROMPT Sortie enregistrée dans logs/05a_comptes_pii_injection.log
