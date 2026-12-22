-- ============================================================================
-- 99_master.sql — Script maître : reconstruit TOUT le projet depuis zéro
-- Auteur   : B (Adnane BIYOUD)
-- Exécuté  : en SYSDBA, dans le conteneur, depuis /projet/scripts :
--   docker exec -it oracle-shop bash -c "cd /projet/scripts && echo exit | sqlplus -s / as sysdba @99_master.sql 100"
-- Paramètre : pourcentage des volumes (100 = volume final du sujet, 1 = test rapide)
-- Durée     : environ 5 minutes à 100 %
-- Prérequis : base ouverte (FREEPDB1 en READ WRITE), scripts/secrets.sql présent
-- Résultat  : logs/99_master.log (chronométrage + contrôles finaux) ; chaque
--             étape garde aussi son propre log dans logs/.
-- ATTENTION : commence par 00_reset -> détruit toutes les données du schéma SHOP
--             (y compris la table MESURES : les mesures sont conservées dans les logs).
--
-- NE FIGURENT PAS ICI (volontairement) :
--   * la procédure de récupération 04 (A) : destructive et chronométrée à part (RTO/RPO),
--     suivie de 05c (incident retrouvé dans l'audit + coût de l'audit) ;
--   * les campagnes de mesure 06a/06b/06c : elles s'exécutent sur la base
--     reconstruite, après ce script, et en une seule campagne (D-03).
-- ============================================================================
SET TERMOUT ON ECHO OFF VERIFY OFF FEEDBACK OFF HEADING ON
SET SERVEROUTPUT ON SIZE UNLIMITED LINESIZE 200 PAGESIZE 100
WHENEVER SQLERROR CONTINUE

DEFINE pct = &1

SPOOL ../logs/99_master.log
PROMPT ######################################################################
PROMPT # 99_master — reconstruction complète du projet (volumes : &pct %)
PROMPT ######################################################################

-- Contrôle préalable : la base doit être ouverte, sinon tout échoue (ORA-01219)
WHENEVER SQLERROR EXIT FAILURE
ALTER SESSION SET CONTAINER = FREEPDB1;
DECLARE
  v_mode VARCHAR2(20);
BEGIN
  SELECT open_mode INTO v_mode FROM v$pdbs WHERE name = 'FREEPDB1';
  IF v_mode <> 'READ WRITE' THEN
    RAISE_APPLICATION_ERROR(-20001, 'FREEPDB1 est en ' || v_mode ||
      ' : attendre DATABASE IS READY TO USE! puis relancer');
  END IF;
  DBMS_OUTPUT.PUT_LINE('Base prête : FREEPDB1 en READ WRITE');
END;
/
WHENEVER SQLERROR CONTINUE

SELECT banner_full AS version FROM v$version;
SELECT TO_CHAR(LOCALTIMESTAMP, 'YYYY-MM-DD HH24:MI:SS') AS debut FROM dual;

COLUMN m_debut_col NEW_VALUE m_debut NOPRINT
SELECT TO_CHAR(LOCALTIMESTAMP, 'YYYY-MM-DD HH24:MI:SS.FF3') AS m_debut_col FROM dual;

-- ----------------------------------------------------------------------------
-- Étapes, dans l'ordre de dépendance
-- ----------------------------------------------------------------------------
@@99m_etape.sql "0.0 environnement et droits"   00_verif_droits.sql            -
@@99m_etape.sql "0.1 remise a zero"             00_reset.sql                   -
@@99m_etape.sql "1.0 tablespace et SHOP"        00_env_admin.sql               -
@@99m_etape.sql "1.1 schema"                    01_schema.sql                  -
@@99m_etape.sql "1.2 tests des contraintes"     01b_tests_contraintes.sql      -
@@99m_etape.sql "1.3 chargement des donnees"    02_chargement.sql              &pct
@@99m_etape.sql "1.4 verif. distributions"      02b_verif_distributions.sql    -
@@99m_etape.sql "1.5 espace apres chargement"  08_espace.sql                  APRES_CHARGEMENT
@@99m_etape.sql "3.0 outil de mesure v2"        07_mesures_outils.sql          SHOP
@@99m_etape.sql "2.2 roles, vues, comptes"      03_acces.sql                   -
@@99m_etape.sql "4.1 comptes, PII, injection"   05a_comptes_pii_injection.sql  -
@@99m_etape.sql "4.2 audit unifie"             05b_audit.sql                  -

-- Gel des index (D-29) puis relevé d'espace après optimisation :
@@99m_etape.sql "3.x index retenus (gel)"      06z_index_retenus.sql          -
@@99m_etape.sql "3.y espace apres optim."      08_espace.sql                  APRES_OPTIMISATION

-- ----------------------------------------------------------------------------
-- Contrôles finaux (preuve que la base reconstruite est conforme)
-- ----------------------------------------------------------------------------
PROMPT
PROMPT ######################################################################
PROMPT # CONTRÔLES FINAUX
PROMPT ######################################################################
SET FEEDBACK ON
ALTER SESSION SET NLS_NUMERIC_CHARACTERS = '.,';

PROMPT ===== C1. Objets du schéma SHOP (attendu : aucun objet INVALID) =====
COLUMN object_type FORMAT A20
COLUMN status      FORMAT A8
SELECT object_type, status, COUNT(*) AS nb
  FROM dba_objects WHERE owner = 'SHOP'
 GROUP BY object_type, status ORDER BY object_type, status;

PROMPT ===== C2. Volumes =====
COLUMN table_name FORMAT A18
SELECT 'CATEGORIES' table_name, COUNT(*) nb FROM shop.categories
UNION ALL SELECT 'PRODUITS',        COUNT(*) FROM shop.produits
UNION ALL SELECT 'CLIENTS',         COUNT(*) FROM shop.clients
UNION ALL SELECT 'COMMANDES',       COUNT(*) FROM shop.commandes
UNION ALL SELECT 'LIGNES_COMMANDE', COUNT(*) FROM shop.lignes_commande;

PROMPT ===== C3. Reproductibilité des données (références valables à 100 %) =====
COLUMN controle FORMAT A16
COLUMN obtenu   FORMAT 99999999999999999999
COLUMN attendu  FORMAT 99999999999999999999
COLUMN verdict  FORMAT A8
WITH obtenu AS (
  SELECT 'NB_LIGNES' controle, (SELECT COUNT(*) FROM shop.lignes_commande) v, 643662 ref FROM dual
  UNION ALL SELECT 'MONTANT_ARRONDI', (SELECT ROUND(SUM(quantite * prix_unitaire)) FROM shop.lignes_commande), 357273211 FROM dual
  UNION ALL SELECT 'CS_CLIENTS',
    (SELECT SUM(ORA_HASH(id_client||':'||nom||':'||email||':'||region||':'||TO_CHAR(date_inscription,'YYYYMMDD'))) FROM shop.clients),
    42799986830948 FROM dual
  UNION ALL SELECT 'CS_PRODUITS',
    (SELECT SUM(ORA_HASH(id_produit||':'||id_categorie||':'||TO_CHAR(prix_courant,'FM99999990.00'))) FROM shop.produits),
    10690901386301 FROM dual
  UNION ALL SELECT 'CS_COMMANDES',
    (SELECT SUM(ORA_HASH(id_commande||':'||id_client||':'||TO_CHAR(date_commande,'YYYYMMDDHH24MISS')||':'||statut)) FROM shop.commandes),
    429123812069304 FROM dual
  UNION ALL SELECT 'CS_LIGNES',
    (SELECT SUM(ORA_HASH(id_commande||':'||id_produit||':'||quantite||':'||TO_CHAR(prix_unitaire,'FM99999990.00'))) FROM shop.lignes_commande),
    1381898684392104 FROM dual
)
SELECT controle, v AS obtenu,
       CASE WHEN &pct = 100 THEN ref END AS attendu,
       CASE WHEN &pct <> 100 THEN 'n/a' WHEN v = ref THEN 'OK' ELSE 'ECART' END AS verdict
  FROM obtenu;
-- Le montant a des centimes : la comparaison se fait sur le montant arrondi à
-- l'euro ; la valeur exacte est affichée ici pour le rapport.
COLUMN montant_exact FORMAT 999999999990.99
SELECT SUM(quantite * prix_unitaire) AS montant_exact FROM shop.lignes_commande;

PROMPT ===== C4. Statistiques à jour (attendu : 5 tables analysées aujourd'hui) =====
SELECT table_name, num_rows, TO_CHAR(last_analyzed, 'YYYY-MM-DD HH24:MI') AS analysee
  FROM dba_tables WHERE owner = 'SHOP'
   AND table_name IN ('CATEGORIES','PRODUITS','CLIENTS','COMMANDES','LIGNES_COMMANDE')
 ORDER BY table_name;

PROMPT ===== C5. Index en place (état des décisions d'indexation) =====
COLUMN index_name FORMAT A26
COLUMN colonnes   FORMAT A45
SELECT i.table_name, i.index_name,
       LISTAGG(c.column_name, ', ') WITHIN GROUP (ORDER BY c.column_position) AS colonnes
  FROM dba_indexes i JOIN dba_ind_columns c
    ON c.index_owner = i.owner AND c.index_name = i.index_name
 WHERE i.owner = 'SHOP' AND i.table_name <> 'MESURES' AND i.table_name <> 'PLAN_COURANT'
 GROUP BY i.table_name, i.index_name ORDER BY i.table_name, i.index_name;

PROMPT ===== C6. Moindre privilège =====
PROMPT -- Privilèges système de SHOP (attendu : aucune ligne)
SELECT privilege FROM dba_sys_privs WHERE grantee = 'SHOP';
PROMPT -- Privilèges ANY ou rôle DBA des comptes du projet (attendu : aucune ligne)
COLUMN grantee   FORMAT A16
COLUMN privilege FORMAT A30
SELECT grantee, privilege FROM dba_sys_privs
 WHERE grantee IN ('USR_OPERATEUR','USR_REPORTING','ADM_SHOP','ROLE_OPERATEUR','ROLE_REPORTING')
   AND privilege LIKE '%ANY%'
UNION ALL
SELECT grantee, granted_role FROM dba_role_privs
 WHERE grantee IN ('USR_OPERATEUR','USR_REPORTING','ADM_SHOP') AND granted_role IN ('DBA','RESOURCE');
PROMPT -- Comptes du projet : état et profil (attendu : OPEN, PROFIL_APPLI)
COLUMN username       FORMAT A16
COLUMN account_status FORMAT A16
COLUMN profile        FORMAT A14
SELECT username, account_status, profile, authentication_type
  FROM dba_users
 WHERE username IN ('SHOP','USR_OPERATEUR','USR_REPORTING','ADM_SHOP')
 ORDER BY username;

PROMPT ===== C7. Politiques d'audit actives (attendu : POL_ECHECS_CONNEXION, POL_MODIF_PRIX, POL_SUPPR_COMMANDES) =====
COLUMN policy_name FORMAT A30
SELECT policy_name, enabled_option, entity_name
  FROM audit_unified_enabled_policies WHERE policy_name LIKE 'POL\_%' ESCAPE '\';

PROMPT ===== Durée totale =====
SET FEEDBACK OFF
SELECT TO_CHAR(LOCALTIMESTAMP, 'YYYY-MM-DD HH24:MI:SS') AS fin,
       ROUND(  EXTRACT(HOUR   FROM (LOCALTIMESTAMP - TO_TIMESTAMP('&m_debut','YYYY-MM-DD HH24:MI:SS.FF3'))) * 3600
             + EXTRACT(MINUTE FROM (LOCALTIMESTAMP - TO_TIMESTAMP('&m_debut','YYYY-MM-DD HH24:MI:SS.FF3'))) * 60
             + EXTRACT(SECOND FROM (LOCALTIMESTAMP - TO_TIMESTAMP('&m_debut','YYYY-MM-DD HH24:MI:SS.FF3'))), 1)
       AS duree_totale_s
  FROM dual;

PROMPT
PROMPT 99_master terminé. Relire logs/99_master.log : C1 sans INVALID, C3 tout OK,
PROMPT C6 sans ligne pour SHOP et pour les privilèges ANY.
SPOOL OFF
