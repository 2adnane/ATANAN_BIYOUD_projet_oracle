-- ============================================================================
-- 04_recuperation.sql — Partie 2.3 : récupération après incident (scénario imposé)
-- Auteur   : A (Salma ATANAN) — premier jet rédigé par B (Adnane BIYOUD), à relire
-- Exécuté  : en SYSDBA dans le conteneur, sur une base reconstruite par
--            99_master (audit actif grâce à 05b) :
--              echo exit | sqlplus -s / as sysdba @04_recuperation.sql
-- Prérequis: scripts/secrets.sql ; dossier dumps/ accessible en écriture
--            (Linux : chmod 777 dumps) ; NE PAS lancer pendant une campagne de mesure.
-- Sortie   : ../logs/04_recuperation.log ; dumps/shop_t0.dmp et ses journaux
-- Hors 99_master : destructif et chronométré à part (D-26).
--
-- Scénario (sujet 2.3, décision D-07) :
--   1. photo de référence, puis SAUVEGARDE : export Data Pump du schéma SHOP -> T0
--   2. activité normale après T0 : 5 commandes (15 lignes) saisies par USR_OPERATEUR
--   3. T1 : suppression accidentelle validée par COMMIT, par ADM_SHOP (D-06) :
--      toutes les commandes de MARS 2025 et leurs lignes
--   4. démonstration (sans rien modifier) : la requête AS OF retrouve le mois supprimé
--   5. RESTAURATION imposée : import Data Pump des 2 tables (clé étrangère désactivée
--      puis réactivée en VALIDATE) -> RTO chronométré
--   6. vérifications : comptages, orphelins, contraintes ENABLED VALIDATED,
--      sommes par mois, données perdues entre T0 et T1 (RPO)
--
-- Outil : le paquetage DBMS_DATAPUMP (la même chose que expdp/impdp, mais depuis
-- SQL*Plus : aucun mot de passe sur la ligne de commande, tout est dans le log).
-- Remarque : Oracle déconseille Data Pump en SYSDBA en production (un compte avec
-- DATAPUMP_EXP/IMP_FULL_DATABASE est préférable) ; ici SYS évite un compte de plus.
-- L'export n'est pas rendu cohérent par FLASHBACK_TIME : aucune activité n'a lieu
-- pendant l'export, la cohérence est donc garantie par le scénario.
-- ============================================================================
ALTER SESSION SET CONTAINER = FREEPDB1;
@@secrets.sql
SET SERVEROUTPUT ON SIZE UNLIMITED
SET LINESIZE 200 PAGESIZE 100 FEEDBACK ON VERIFY OFF TRIMSPOOL ON
WHENEVER SQLERROR CONTINUE
SPOOL ../logs/04_recuperation.log

DEFINE mois_debut = "DATE '2025-03-01'"
DEFINE mois_fin   = "DATE '2025-04-01'"

PROMPT ######################################################################
PROMPT # 0. PRÉPARATION
PROMPT ######################################################################
PROMPT ===== 0.1 Répertoire Data Pump (= dossier dumps/ du dépôt) =====
CREATE OR REPLACE DIRECTORY dp_shop AS '/opt/oracle/dumps';

PROMPT ===== 0.2 Tables de suivi du scénario (créées si absentes, vidées) =====
CREATE TABLE IF NOT EXISTS shop.recup_chrono (
  etape        VARCHAR2(30) CONSTRAINT pk_recup_chrono PRIMARY KEY,
  horodatage   TIMESTAMP(6) NOT NULL,
  scn          NUMBER       NOT NULL,
  commentaire  VARCHAR2(200)
);
CREATE TABLE IF NOT EXISTS shop.recup_controles (
  phase      VARCHAR2(30) NOT NULL,
  table_nom  VARCHAR2(30) NOT NULL,
  nb_lignes  NUMBER       NOT NULL,
  montant    NUMBER,
  CONSTRAINT pk_recup_controles PRIMARY KEY (phase, table_nom)
);
CREATE TABLE IF NOT EXISTS shop.recup_mois (
  phase         VARCHAR2(30) NOT NULL,
  mois          DATE         NOT NULL,
  nb_commandes  NUMBER       NOT NULL,
  nb_lignes     NUMBER       NOT NULL,
  montant       NUMBER,
  CONSTRAINT pk_recup_mois PRIMARY KEY (phase, mois)
);
TRUNCATE TABLE shop.recup_chrono;
TRUNCATE TABLE shop.recup_controles;
TRUNCATE TABLE shop.recup_mois;
DROP TABLE IF EXISTS shop.recup_fb_lignes PURGE;
DROP TABLE IF EXISTS shop.recup_fb_commandes PURGE;

PROMPT ===== 0.3 Procédure de photo (comptages par table et sommes par mois) =====
CREATE OR REPLACE PROCEDURE shop.recup_photo (p_phase IN VARCHAR2) AS
BEGIN
  DELETE FROM recup_controles WHERE phase = p_phase;
  DELETE FROM recup_mois      WHERE phase = p_phase;
  INSERT INTO recup_controles (phase, table_nom, nb_lignes, montant)
  SELECT p_phase, 'CATEGORIES', COUNT(*), NULL FROM categories
  UNION ALL SELECT p_phase, 'PRODUITS',  COUNT(*), NULL FROM produits
  UNION ALL SELECT p_phase, 'CLIENTS',   COUNT(*), NULL FROM clients
  UNION ALL SELECT p_phase, 'COMMANDES', COUNT(*), NULL FROM commandes
  UNION ALL SELECT p_phase, 'LIGNES_COMMANDE', COUNT(*), SUM(quantite * prix_unitaire)
              FROM lignes_commande;
  INSERT INTO recup_mois (phase, mois, nb_commandes, nb_lignes, montant)
  SELECT p_phase, TRUNC(c.date_commande, 'MM'), COUNT(DISTINCT c.id_commande),
         COUNT(l.id_commande), SUM(l.quantite * l.prix_unitaire)
    FROM commandes c LEFT JOIN lignes_commande l ON l.id_commande = c.id_commande
   GROUP BY TRUNC(c.date_commande, 'MM');
  COMMIT;
END recup_photo;
/
SHOW ERRORS PROCEDURE shop.recup_photo

PROMPT ######################################################################
PROMPT # 1. SAUVEGARDE (T0)
PROMPT ######################################################################
EXEC shop.recup_photo('T0')

INSERT INTO shop.recup_chrono SELECT 'T0', LOCALTIMESTAMP, current_scn,
       'debut de la sauvegarde (export Data Pump du schema SHOP)' FROM v$database;
COMMIT;

DECLARE
  h  NUMBER;
  st VARCHAR2(30);
BEGIN
  h := DBMS_DATAPUMP.OPEN(operation => 'EXPORT', job_mode => 'SCHEMA');
  DBMS_DATAPUMP.ADD_FILE(h, 'shop_t0.dmp', 'DP_SHOP',
                         filetype => DBMS_DATAPUMP.KU$_FILE_TYPE_DUMP_FILE, reusefile => 1);
  DBMS_DATAPUMP.ADD_FILE(h, 'shop_t0_export.log', 'DP_SHOP',
                         filetype => DBMS_DATAPUMP.KU$_FILE_TYPE_LOG_FILE, reusefile => 1);
  DBMS_DATAPUMP.METADATA_FILTER(h, 'SCHEMA_EXPR', 'IN (''SHOP'')');
  DBMS_DATAPUMP.START_JOB(h);
  DBMS_DATAPUMP.WAIT_FOR_JOB(h, st);
  DBMS_OUTPUT.PUT_LINE('Export terminé, état du travail : ' || st ||
                       ' (détail : dumps/shop_t0_export.log)');
END;
/

INSERT INTO shop.recup_chrono SELECT 'FIN_EXPORT', LOCALTIMESTAMP, current_scn,
       'fin de la sauvegarde' FROM v$database;
COMMIT;

PROMPT ######################################################################
PROMPT # 2. ACTIVITÉ NORMALE APRÈS T0 (USR_OPERATEUR)
PROMPT ######################################################################
CONNECT usr_operateur/"&pwd_operateur"@//localhost:1521/FREEPDB1
SET SERVEROUTPUT ON SIZE UNLIMITED
DECLARE
  v_id NUMBER;
BEGIN
  FOR i IN 1 .. 5 LOOP
    INSERT INTO shop.commandes (id_client, date_commande, statut)
    VALUES (100 + i, SYSDATE, 'EN_ATTENTE')
    RETURNING id_commande INTO v_id;
    INSERT INTO shop.lignes_commande (id_commande, id_produit, quantite, prix_unitaire)
    SELECT v_id, id_produit, 1, prix_courant
      FROM shop.produits WHERE id_produit IN (i, i + 10, i + 20);
    DBMS_OUTPUT.PUT_LINE('Commande saisie après T0 : ' || v_id);
  END LOOP;
  COMMIT;
END;
/
CONNECT / AS SYSDBA
ALTER SESSION SET CONTAINER = FREEPDB1;
SET SERVEROUTPUT ON SIZE UNLIMITED
EXEC shop.recup_photo('AVANT_INCIDENT')

PROMPT ######################################################################
PROMPT # 3. INCIDENT (T1) : suppression de mars 2025 par ADM_SHOP, validée
PROMPT ######################################################################
INSERT INTO shop.recup_chrono SELECT 'T1', LOCALTIMESTAMP, current_scn,
       'juste avant la suppression accidentelle' FROM v$database;
COMMIT;

CONNECT adm_shop/"&pwd_adm_shop"@//localhost:1521/FREEPDB1
DELETE FROM shop.lignes_commande
 WHERE id_commande IN (SELECT id_commande FROM shop.commandes
                        WHERE date_commande >= &mois_debut AND date_commande < &mois_fin);
DELETE FROM shop.commandes
 WHERE date_commande >= &mois_debut AND date_commande < &mois_fin;
COMMIT;

CONNECT / AS SYSDBA
ALTER SESSION SET CONTAINER = FREEPDB1;
SET SERVEROUTPUT ON SIZE UNLIMITED
INSERT INTO shop.recup_chrono SELECT 'FIN_INCIDENT', LOCALTIMESTAMP, current_scn,
       'suppression validee (COMMIT)' FROM v$database;
COMMIT;
EXEC shop.recup_photo('APRES_INCIDENT')

PROMPT ######################################################################
PROMPT # 4. DÉMONSTRATION : une restauration plus fine éviterait la perte
PROMPT ######################################################################
PROMPT -- Requête AS OF SCN (Flashback Query) : on relit le mois supprimé tel qu'il
PROMPT -- était juste avant T1, grâce à l'undo (undo_retention = 900 s). On le copie
PROMPT -- dans des tables à part : la table réelle n'est pas modifiée ici.
PROMPT -- (À faire AVANT l'import : le TRUNCATE de l'import rend AS OF impossible, ORA-01466.)
COLUMN scn_col NEW_VALUE scn_t1 NOPRINT
SELECT scn AS scn_col FROM shop.recup_chrono WHERE etape = 'T1';

CREATE TABLE shop.recup_fb_commandes AS
SELECT * FROM shop.commandes AS OF SCN &scn_t1
 WHERE date_commande >= &mois_debut AND date_commande < &mois_fin;
CREATE TABLE shop.recup_fb_lignes AS
SELECT l.* FROM shop.lignes_commande AS OF SCN &scn_t1 l
 WHERE l.id_commande IN (SELECT id_commande FROM shop.recup_fb_commandes);

PROMPT -- Le mois retrouvé par AS OF doit être identique à la photo T0 de mars 2025 :
COLUMN source FORMAT A28
SELECT 'retrouve par AS OF SCN' AS source,
       (SELECT COUNT(*) FROM shop.recup_fb_commandes) AS nb_commandes,
       (SELECT COUNT(*) FROM shop.recup_fb_lignes)    AS nb_lignes,
       (SELECT SUM(quantite * prix_unitaire) FROM shop.recup_fb_lignes) AS montant
  FROM dual
UNION ALL
SELECT 'photo T0 (mars 2025)', nb_commandes, nb_lignes, montant
  FROM shop.recup_mois WHERE phase = 'T0' AND mois = &mois_debut;
PROMPT -- Avec cette méthode, on réinsérerait SEULEMENT ces lignes (INSERT ... SELECT) :
PROMPT -- les 5 commandes saisies après T0 resteraient en place -> aucune perte (RPO nul).
PROMPT -- Limites : dépend de la rétention de l'undo (ici 15 min) et ne protège pas
PROMPT -- contre la perte du stockage ; ce n'est pas une sauvegarde.

PROMPT ######################################################################
PROMPT # 5. RESTAURATION IMPOSÉE : import Data Pump des 2 tables (RTO)
PROMPT ######################################################################
INSERT INTO shop.recup_chrono SELECT 'DEBUT_RESTAURATION', LOCALTIMESTAMP, current_scn,
       'debut de la restauration' FROM v$database;
COMMIT;

PROMPT -- 5.1 La clé étrangère enfant -> parent est désactivée (sinon TRUNCATE refusé : ORA-02266)
ALTER TABLE shop.lignes_commande DISABLE CONSTRAINT fk_lignes_commande;

PROMPT -- 5.2 Import des données de T0 dans COMMANDES et LIGNES_COMMANDE (tables vidées d'abord)
DECLARE
  h  NUMBER;
  st VARCHAR2(30);
BEGIN
  h := DBMS_DATAPUMP.OPEN(operation => 'IMPORT', job_mode => 'TABLE');
  DBMS_DATAPUMP.ADD_FILE(h, 'shop_t0.dmp', 'DP_SHOP',
                         filetype => DBMS_DATAPUMP.KU$_FILE_TYPE_DUMP_FILE);
  DBMS_DATAPUMP.ADD_FILE(h, 'shop_t1_import.log', 'DP_SHOP',
                         filetype => DBMS_DATAPUMP.KU$_FILE_TYPE_LOG_FILE, reusefile => 1);
  DBMS_DATAPUMP.METADATA_FILTER(h, 'SCHEMA_EXPR', 'IN (''SHOP'')');
  DBMS_DATAPUMP.METADATA_FILTER(h, 'NAME_EXPR', 'IN (''COMMANDES'', ''LIGNES_COMMANDE'')');
  DBMS_DATAPUMP.SET_PARAMETER(h, 'INCLUDE_METADATA', 0);
  DBMS_DATAPUMP.SET_PARAMETER(h, 'TABLE_EXISTS_ACTION', 'TRUNCATE');
  DBMS_DATAPUMP.START_JOB(h);
  DBMS_DATAPUMP.WAIT_FOR_JOB(h, st);
  DBMS_OUTPUT.PUT_LINE('Import terminé, état du travail : ' || st ||
                       ' (détail : dumps/shop_t1_import.log)');
END;
/

PROMPT -- 5.3 Réactivation de la clé étrangère AVEC vérification de toutes les lignes
ALTER TABLE shop.lignes_commande ENABLE VALIDATE CONSTRAINT fk_lignes_commande;

PROMPT -- 5.4 Statistiques des 2 tables rechargées (partie de la remise en service)
EXEC DBMS_STATS.GATHER_TABLE_STATS('SHOP', 'COMMANDES')
EXEC DBMS_STATS.GATHER_TABLE_STATS('SHOP', 'LIGNES_COMMANDE')

INSERT INTO shop.recup_chrono SELECT 'FIN_RESTAURATION', LOCALTIMESTAMP, current_scn,
       'fin de la restauration (contraintes validees, statistiques)' FROM v$database;
COMMIT;
EXEC shop.recup_photo('APRES_RESTAURATION')

PROMPT ######################################################################
PROMPT # 6. VÉRIFICATIONS
PROMPT ######################################################################
PROMPT ===== 6.1 Comptages par table aux 4 moments du scénario =====
COLUMN table_nom FORMAT A16
COLUMN t0                 FORMAT 9999999
COLUMN avant_incident     FORMAT 9999999
COLUMN apres_incident     FORMAT 9999999
COLUMN apres_restauration FORMAT 9999999
SELECT table_nom,
       MAX(CASE phase WHEN 'T0'                 THEN nb_lignes END) AS t0,
       MAX(CASE phase WHEN 'AVANT_INCIDENT'     THEN nb_lignes END) AS avant_incident,
       MAX(CASE phase WHEN 'APRES_INCIDENT'     THEN nb_lignes END) AS apres_incident,
       MAX(CASE phase WHEN 'APRES_RESTAURATION' THEN nb_lignes END) AS apres_restauration
  FROM shop.recup_controles GROUP BY table_nom ORDER BY table_nom;

PROMPT ===== 6.2 Lignes orphelines (attendu : 0 et 0) =====
SELECT (SELECT COUNT(*) FROM shop.lignes_commande l
         WHERE NOT EXISTS (SELECT 1 FROM shop.commandes c WHERE c.id_commande = l.id_commande))
         AS lignes_sans_commande,
       (SELECT COUNT(*) FROM shop.commandes c
         WHERE NOT EXISTS (SELECT 1 FROM shop.clients k WHERE k.id_client = c.id_client))
         AS commandes_sans_client
  FROM dual;

PROMPT ===== 6.3 Contraintes de SHOP qui ne sont PAS ENABLED VALIDATED (attendu : aucune ligne) =====
COLUMN constraint_name FORMAT A24
SELECT table_name, constraint_name, status, validated
  FROM dba_constraints
 WHERE owner = 'SHOP'
   AND table_name IN ('CATEGORIES','CLIENTS','PRODUITS','COMMANDES','LIGNES_COMMANDE')
   AND (status <> 'ENABLED' OR validated <> 'VALIDATED');
SELECT COUNT(*) AS contraintes_enabled_validated
  FROM dba_constraints
 WHERE owner = 'SHOP' AND status = 'ENABLED' AND validated = 'VALIDATED'
   AND table_name IN ('CATEGORIES','CLIENTS','PRODUITS','COMMANDES','LIGNES_COMMANDE');

PROMPT ===== 6.4 Sommes par mois : écarts entre T0 et après restauration (attendu : aucune ligne) =====
COLUMN mois FORMAT A7
SELECT TO_CHAR(NVL(a.mois, b.mois), 'YYYY-MM') AS mois,
       a.nb_commandes AS cmd_t0, b.nb_commandes AS cmd_restaure,
       a.montant      AS montant_t0, b.montant AS montant_restaure
  FROM (SELECT * FROM shop.recup_mois WHERE phase = 'T0') a
  FULL JOIN (SELECT * FROM shop.recup_mois WHERE phase = 'APRES_RESTAURATION') b
    ON b.mois = a.mois
 WHERE DECODE(a.nb_commandes, b.nb_commandes, 0, 1) = 1
    OR DECODE(a.montant, b.montant, 0, 1) = 1;
PROMPT -- Mars 2025 : avant incident / après incident / après restauration
SELECT phase, nb_commandes, nb_lignes, montant
  FROM shop.recup_mois WHERE mois = &mois_debut
 ORDER BY DECODE(phase, 'T0', 1, 'AVANT_INCIDENT', 2, 'APRES_INCIDENT', 3, 4);

PROMPT ===== 6.5 Données perdues entre T0 et T1 (RPO) =====
PROMPT -- Les commandes saisies après T0 (datées du jour) n'existaient pas dans la sauvegarde :
SELECT phase, nb_commandes AS commandes_apres_t0, nb_lignes AS lignes_apres_t0, montant
  FROM shop.recup_mois
 WHERE mois >= DATE '2026-01-01'
 ORDER BY DECODE(phase, 'AVANT_INCIDENT', 1, 'APRES_INCIDENT', 2, 'APRES_RESTAURATION', 3, 0);
PROMPT -- (aucune ligne APRES_RESTAURATION = ces commandes sont perdues)

PROMPT ===== 6.6 Chronologie et indicateurs =====
COLUMN etape       FORMAT A20
COLUMN heure       FORMAT A12
COLUMN commentaire FORMAT A60
SELECT etape, TO_CHAR(horodatage, 'HH24:MI:SS.FF2') AS heure, scn, commentaire
  FROM shop.recup_chrono ORDER BY horodatage;

COLUMN indicateur FORMAT A44
COLUMN valeur     FORMAT A40
WITH t AS (SELECT etape, horodatage FROM shop.recup_chrono),
     d AS (SELECT
       (SELECT horodatage FROM t WHERE etape = 'FIN_EXPORT')       - (SELECT horodatage FROM t WHERE etape = 'T0')                 AS duree_export,
       (SELECT horodatage FROM t WHERE etape = 'FIN_RESTAURATION') - (SELECT horodatage FROM t WHERE etape = 'DEBUT_RESTAURATION') AS rto,
       (SELECT horodatage FROM t WHERE etape = 'T1')               - (SELECT horodatage FROM t WHERE etape = 'T0')                 AS fenetre_rpo
     FROM dual)
SELECT 'Durée de la sauvegarde (export)' AS indicateur,
       ROUND(EXTRACT(MINUTE FROM duree_export) * 60 + EXTRACT(SECOND FROM duree_export), 1) || ' s' AS valeur FROM d
UNION ALL
SELECT 'RTO : durée de la restauration',
       ROUND(EXTRACT(MINUTE FROM rto) * 60 + EXTRACT(SECOND FROM rto), 1) || ' s' FROM d
UNION ALL
SELECT 'Point atteint par la restauration', 'T0 = ' ||
       (SELECT TO_CHAR(horodatage, 'YYYY-MM-DD HH24:MI:SS') FROM t WHERE etape = 'T0') FROM dual
UNION ALL
SELECT 'RPO : fenêtre perdue (T1 - T0)',
       ROUND(EXTRACT(MINUTE FROM fenetre_rpo) * 60 + EXTRACT(SECOND FROM fenetre_rpo), 1) || ' s' FROM d
UNION ALL
SELECT 'RPO : commandes / lignes perdues',
       NVL((SELECT nb_commandes || ' commandes, ' || nb_lignes || ' lignes'
              FROM shop.recup_mois WHERE phase = 'AVANT_INCIDENT' AND mois >= DATE '2026-01-01'), '0') FROM dual;
PROMPT -- Le RTO mesuré ne compte que la restauration technique : la détection de
PROMPT -- l'incident et la décision de restaurer s'y ajouteraient en réalité.

PROMPT ===== 7. Nettoyage de la démonstration AS OF =====
DROP TABLE shop.recup_fb_lignes PURGE;
DROP TABLE shop.recup_fb_commandes PURGE;
PROMPT -- Les tables RECUP_CHRONO / RECUP_CONTROLES / RECUP_MOIS sont conservées (preuves).
PROMPT -- Suite : 05c_audit_incident_cout.sql retrouve cette suppression dans l'audit.

SPOOL OFF
