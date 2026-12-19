-- ============================================================================
-- 03_acces.sql — Partie 2.2 : habilitations (moindre privilège)
-- Auteur   : B (Adnane BIYOUD)          Relecteur : A (Salma ATANAN)
-- Exécuté  : en SYSDBA dans le conteneur, après 01_schema.sql :
--            echo exit | sqlplus -s / as sysdba @03_acces.sql
-- Prérequis: schéma SHOP et ses 5 tables ; scripts/secrets.sql
-- Sortie   : ../logs/03_acces.log
-- Relançable : oui (vues CREATE OR REPLACE, rôles et comptes recréés).
--
-- Contenu :
--   1. Vues de reporting dans SHOP (lecture seule, sans données identifiantes)
--   2. ROLE_OPERATEUR et ROLE_REPORTING, droits objet par objet
--   3. Comptes USR_OPERATEUR, USR_REPORTING (CREATE SESSION + rôle) et ADM_SHOP
--   4. Preuves : aucun privilège ANY, matrice des droits
--   5. Tests en se connectant avec chaque compte : autorisé / refusé (codes ORA-)
--
-- Codes d'erreur attendus (Oracle 26ai) :
--   ORA-41900 : privilège OBJET manquant sur un objet que le compte "voit" (il a
--               au moins un droit dessus), ex. UPDATE sur PRODUITS. Depuis 23ai,
--               ce message précis remplace le générique ORA-01031 et nomme le
--               privilège et l'objet.
--   ORA-01031 : privilège SYSTÈME manquant, ex. CREATE TABLE.
--   ORA-00942 : AUCUN droit sur l'objet : Oracle répond qu'il n'existe pas, pour
--               ne pas révéler son existence.
--   ORA-00904 : colonne absente de la vue (données identifiantes non exposées).
-- ============================================================================
ALTER SESSION SET CONTAINER = FREEPDB1;
@@secrets.sql
SET SERVEROUTPUT ON SIZE UNLIMITED
SET LINESIZE 200 PAGESIZE 100 TRIMSPOOL ON FEEDBACK ON VERIFY OFF ECHO OFF
COLUMN grantee     FORMAT A16
COLUMN owner       FORMAT A6
COLUMN objet       FORMAT A24
COLUMN table_name  FORMAT A24
COLUMN column_name FORMAT A14
COLUMN privilege   FORMAT A24
COLUMN username    FORMAT A16
COLUMN granted_role FORMAT A16
SPOOL ../logs/03_acces.log

PROMPT ===== 0. Prérequis : SHOP et ses 5 tables =====
WHENEVER SQLERROR EXIT FAILURE
DECLARE
  n NUMBER;
BEGIN
  SELECT COUNT(*) INTO n FROM dba_tables
   WHERE owner = 'SHOP'
     AND table_name IN ('CLIENTS','CATEGORIES','PRODUITS','COMMANDES','LIGNES_COMMANDE');
  IF n < 5 THEN
    RAISE_APPLICATION_ERROR(-20010, 'Schéma SHOP incomplet (' || n || '/5 tables) : lancer 01_schema.sql avant 03_acces.sql');
  END IF;
  DBMS_OUTPUT.PUT_LINE('SHOP : 5 tables présentes.');
END;
/

PROMPT ===== 1. Vues de reporting (dans SHOP, en lecture seule) =====
ALTER SESSION SET CURRENT_SCHEMA = SHOP;

-- R1 : historique des commandes avec montant calculé à partir des lignes
CREATE OR REPLACE VIEW v_historique_commandes AS
SELECT c.id_commande, c.id_client, c.date_commande, c.statut,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM commandes c
  JOIN lignes_commande l ON l.id_commande = c.id_commande
 GROUP BY c.id_commande, c.id_client, c.date_commande, c.statut
WITH READ ONLY;

-- R2 et R3 : détail des ventes (une ligne par ligne de commande)
CREATE OR REPLACE VIEW v_ventes_detail AS
SELECT c.date_commande, c.statut, p.id_categorie, cat.libelle,
       l.id_produit, l.quantite, l.quantite * l.prix_unitaire AS montant
  FROM commandes c
  JOIN lignes_commande l ON l.id_commande = c.id_commande
  JOIN produits p        ON p.id_produit   = l.id_produit
  JOIN categories cat    ON cat.id_categorie = p.id_categorie
WITH READ ONLY;

-- Clients sans donnée identifiante (partie 4.3) : ni nom, prénom, e-mail,
-- téléphone, adresse. L'e-mail est remplacé par un pseudonyme (hachage SHA-256)
-- qui permet de compter des clients distincts sans les identifier.
-- Limite : un hachage non salé d'un e-mail connu peut être retrouvé par
-- dictionnaire -> discuté dans le rapport (sel secret ou identifiant opaque).
CREATE OR REPLACE VIEW v_clients_analyse AS
SELECT id_client, region, date_inscription,
       STANDARD_HASH(LOWER(email), 'SHA256') AS email_pseudo
  FROM clients
WITH READ ONLY;

ALTER SESSION SET CURRENT_SCHEMA = SYS;

PROMPT ===== 2. Rôles =====
DECLARE
  PROCEDURE exec_ignore(p_sql VARCHAR2, p_code NUMBER) IS
  BEGIN EXECUTE IMMEDIATE p_sql;
  EXCEPTION WHEN OTHERS THEN IF SQLCODE != p_code THEN RAISE; END IF;
  END;
BEGIN
  -- Fermer les sessions des comptes de test (sinon DROP USER échoue : ORA-01940)
  FOR s IN (SELECT sid, serial# FROM v$session
             WHERE username IN ('USR_OPERATEUR','USR_REPORTING','ADM_SHOP')) LOOP
    exec_ignore('ALTER SYSTEM KILL SESSION ''' || s.sid || ',' || s.serial# || ''' IMMEDIATE', -30);
  END LOOP;
  exec_ignore('DROP USER usr_operateur CASCADE', -1918);
  exec_ignore('DROP USER usr_reporting CASCADE', -1918);
  exec_ignore('DROP USER adm_shop CASCADE',      -1918);
  exec_ignore('DROP ROLE role_operateur', -1919);
  exec_ignore('DROP ROLE role_reporting', -1919);
END;
/
CREATE ROLE role_operateur;
CREATE ROLE role_reporting;

PROMPT -- ROLE_OPERATEUR : consulter clients et produits, créer commandes et lignes,
PROMPT -- changer le statut. Rien sur les prix, aucun DELETE, aucun CREATE.
GRANT SELECT          ON shop.clients         TO role_operateur;
GRANT SELECT          ON shop.produits        TO role_operateur;
GRANT SELECT          ON shop.categories      TO role_operateur;
GRANT SELECT, INSERT  ON shop.commandes       TO role_operateur;
GRANT UPDATE (statut) ON shop.commandes       TO role_operateur;
GRANT SELECT, INSERT  ON shop.lignes_commande TO role_operateur;

PROMPT -- ROLE_REPORTING : lecture des seules vues, aucun accès aux tables
GRANT SELECT ON shop.v_historique_commandes TO role_reporting;
GRANT SELECT ON shop.v_ventes_detail        TO role_reporting;
GRANT SELECT ON shop.v_clients_analyse      TO role_reporting;

PROMPT ===== 3. Comptes =====
-- Mots de passe : scripts/secrets.sql (non commité). Le profil PROFIL_APPLI est
-- affecté par 05a_comptes_pii_injection.sql (partie 4.1).
CREATE USER usr_operateur IDENTIFIED BY "&pwd_operateur";
CREATE USER usr_reporting IDENTIFIED BY "&pwd_reporting";
GRANT CREATE SESSION TO usr_operateur, usr_reporting;
GRANT role_operateur TO usr_operateur;
GRANT role_reporting TO usr_reporting;

PROMPT -- ADM_SHOP : compte de maintenance (décision D-06). Seul compte autorisé à
PROMPT -- supprimer des commandes : c'est lui que l'audit doit retrouver (2.3 / 4.2).
CREATE USER adm_shop IDENTIFIED BY "&pwd_adm_shop";
GRANT CREATE SESSION TO adm_shop;
GRANT SELECT, DELETE ON shop.commandes       TO adm_shop;
GRANT SELECT, DELETE ON shop.lignes_commande TO adm_shop;

PROMPT ===== 4.1 Preuve : aucun privilège système ANY (attendu : no rows selected) =====
SELECT grantee, privilege FROM dba_sys_privs
 WHERE grantee IN ('ROLE_OPERATEUR','ROLE_REPORTING','USR_OPERATEUR','USR_REPORTING','ADM_SHOP')
   AND privilege LIKE '%ANY%';

PROMPT ===== 4.2 Privilèges système (attendu : CREATE SESSION seulement) =====
SELECT grantee, privilege FROM dba_sys_privs
 WHERE grantee IN ('ROLE_OPERATEUR','ROLE_REPORTING','USR_OPERATEUR','USR_REPORTING','ADM_SHOP')
 ORDER BY grantee;

PROMPT ===== 4.3 Rôles accordés =====
SELECT grantee username, granted_role FROM dba_role_privs
 WHERE grantee IN ('USR_OPERATEUR','USR_REPORTING','ADM_SHOP') ORDER BY grantee;

PROMPT ===== 4.4 Matrice des droits objet (table entière) =====
SELECT grantee, table_name objet, LISTAGG(privilege, ', ') WITHIN GROUP (ORDER BY privilege) privilege
  FROM dba_tab_privs
 WHERE owner = 'SHOP' AND grantee IN ('ROLE_OPERATEUR','ROLE_REPORTING','ADM_SHOP')
 GROUP BY grantee, table_name
 ORDER BY grantee, table_name;

PROMPT ===== 4.5 Droits par colonne (UPDATE du statut uniquement) =====
SELECT grantee, table_name, column_name, privilege FROM dba_col_privs
 WHERE owner = 'SHOP' ORDER BY grantee, table_name;

PROMPT ######################################################################
PROMPT # 5. TESTS EN SE CONNECTANT AVEC CHAQUE COMPTE
PROMPT ######################################################################
WHENEVER SQLERROR CONTINUE

PROMPT ===== 5.1 USR_OPERATEUR =====
CONNECT usr_operateur/"&pwd_operateur"@//localhost:1521/FREEPDB1
SET SERVEROUTPUT ON
VARIABLE v_cmd NUMBER

PROMPT -- [AUTORISÉ] consulter les clients et les produits
SELECT COUNT(*) AS nb_clients  FROM shop.clients;
SELECT COUNT(*) AS nb_produits FROM shop.produits;

PROMPT -- [REFUSÉ] créer un objet (attendu : ORA-01031, privilège système manquant)
-- Placé AVANT toute écriture : une instruction DDL (CREATE...) fait un COMMIT
-- implicite avant de s'exécuter, même quand elle échoue. Placée après les INSERT,
-- elle validerait la commande de test et le ROLLBACK final n'annulerait rien.
CREATE TABLE t_pirate (x NUMBER);

PROMPT -- [AUTORISÉ] créer une commande
INSERT INTO shop.commandes (id_client, date_commande, statut)
VALUES ((SELECT MIN(id_client) FROM shop.clients), SYSDATE, 'EN_ATTENTE')
RETURNING id_commande INTO :v_cmd;

PROMPT -- [AUTORISÉ] ajouter une ligne à cette commande (prix appliqué = prix courant)
INSERT INTO shop.lignes_commande (id_commande, id_produit, quantite, prix_unitaire)
SELECT :v_cmd, id_produit, 2, prix_courant FROM shop.produits
 WHERE id_produit = (SELECT MIN(id_produit) FROM shop.produits);

PROMPT -- [AUTORISÉ] changer le statut de la commande
UPDATE shop.commandes SET statut = 'PAYEE' WHERE id_commande = :v_cmd;

PROMPT -- [REFUSÉ] modifier un prix (attendu : ORA-41900, privilège objet manquant)
UPDATE shop.produits SET prix_courant = prix_courant * 2
 WHERE id_produit = (SELECT MIN(id_produit) FROM shop.produits);

PROMPT -- [REFUSÉ] modifier autre chose que le statut (attendu : ORA-41900, UPDATE accordé sur STATUT seulement)
UPDATE shop.commandes SET date_commande = SYSDATE - 365 WHERE id_commande = :v_cmd;

PROMPT -- [REFUSÉ] supprimer une commande (attendu : ORA-41900)
DELETE FROM shop.commandes WHERE id_commande = :v_cmd;

PROMPT -- Annulation des écritures de test : la base reste identique
ROLLBACK;
PROMPT -- Contrôle : la commande de test ne doit plus exister (attendu : 0)
SELECT COUNT(*) AS commande_test_restante FROM shop.commandes WHERE id_commande = :v_cmd;

PROMPT ===== 5.2 USR_REPORTING =====
CONNECT usr_reporting/"&pwd_reporting"@//localhost:1521/FREEPDB1

PROMPT -- [AUTORISÉ] lire les vues de reporting
SELECT COUNT(*) AS nb_lignes_ventes FROM shop.v_ventes_detail;
SELECT COUNT(*) AS nb_commandes     FROM shop.v_historique_commandes;
SELECT id_client, region, email_pseudo FROM shop.v_clients_analyse FETCH FIRST 3 ROWS ONLY;

PROMPT -- [REFUSÉ] lire la table CLIENTS directement (attendu : ORA-00942, objet invisible)
SELECT nom, email, telephone FROM shop.clients;

PROMPT -- [REFUSÉ] lire une donnée identifiante via la vue (attendu : ORA-00904, colonne absente)
SELECT email FROM shop.v_clients_analyse;

PROMPT -- [REFUSÉ] écrire dans une vue (attendu : ORA-41900)
DELETE FROM shop.v_ventes_detail;
UPDATE shop.v_clients_analyse SET region = 'X';

PROMPT -- [REFUSÉ] lire une table de commandes (attendu : ORA-00942)
SELECT COUNT(*) FROM shop.commandes;

PROMPT ===== Retour en SYSDBA =====
CONNECT / AS SYSDBA
ALTER SESSION SET CONTAINER = FREEPDB1;

SPOOL OFF
PROMPT Sortie enregistrée dans logs/03_acces.log
