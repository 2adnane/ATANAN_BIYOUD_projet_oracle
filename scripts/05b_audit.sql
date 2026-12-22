-- ============================================================================
-- 05b_audit.sql — Partie 4.2 : audit unifié (politiques + premiers tests)
-- Auteur   : A (Salma ATANAN) — premier jet rédigé par B (Adnane BIYOUD), à relire
-- Exécuté  : en SYSDBA dans le conteneur (appelé par 99_master) :
--              echo exit | sqlplus -s / as sysdba @05b_audit.sql
-- Prérequis: 03_acces (comptes) et 05a (profil) ; scripts/secrets.sql
-- Sortie   : ../logs/05b_audit.log
--
-- Trois politiques demandées par le sujet (préfixe POL_, supprimées par 00_reset) :
--   POL_SUPPR_COMMANDES  : DELETE sur COMMANDES et LIGNES_COMMANDE
--   POL_MODIF_PRIX       : UPDATE du prix dans PRODUITS
--   POL_ECHECS_CONNEXION : connexions refusées (LOGON, WHENEVER NOT SUCCESSFUL)
-- Aucune politique ne porte sur les INSERT ou les SELECT : les campagnes de
-- mesure de la partie 3 ne sont donc pas ralenties par l'audit.
--
-- Suite : 04_recuperation.sql rejoue l'incident AVEC l'audit actif, puis
--         05c_audit_incident_cout.sql retrouve l'incident et mesure le coût.
-- Sans le rôle AUDIT_ADMIN : SYS l'a ici (logs/00_verif_droits.log). Sans lui,
-- on livrerait ces mêmes CREATE AUDIT POLICY et on décrirait le résultat attendu
-- (sections 3 et 4 ci-dessous).
-- ============================================================================
ALTER SESSION SET CONTAINER = FREEPDB1;
@@secrets.sql
SET SERVEROUTPUT ON SIZE UNLIMITED
SET LINESIZE 200 PAGESIZE 100 FEEDBACK ON VERIFY OFF TRIMSPOOL ON
WHENEVER SQLERROR CONTINUE
SPOOL ../logs/05b_audit.log

COLUMN debut_col NEW_VALUE debut_audit NOPRINT
SELECT TO_CHAR(SYSTIMESTAMP AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI:SS.FF6') AS debut_col FROM dual;

PROMPT ===== 1. Audit unifié disponible (mode pur : audit_trail = NONE, option TRUE) =====
COLUMN parameter FORMAT A20
COLUMN value     FORMAT A10
SELECT parameter, value FROM v$option WHERE parameter = 'Unified Auditing';

PROMPT ===== 2. Remise à zéro des politiques du projet (script relançable) =====
BEGIN
  FOR p IN (SELECT DISTINCT policy_name FROM audit_unified_policies
             WHERE policy_name LIKE 'POL\_%' ESCAPE '\') LOOP
    BEGIN
      EXECUTE IMMEDIATE 'NOAUDIT POLICY ' || p.policy_name;
    EXCEPTION WHEN OTHERS THEN NULL;
    END;
    EXECUTE IMMEDIATE 'DROP AUDIT POLICY ' || p.policy_name;
    DBMS_OUTPUT.PUT_LINE('Politique supprimée : ' || p.policy_name);
  END LOOP;
END;
/

PROMPT ===== 3. Création des trois politiques =====
CREATE AUDIT POLICY pol_suppr_commandes
  ACTIONS DELETE ON shop.commandes,
          DELETE ON shop.lignes_commande;

-- Audit au niveau de la colonne (nouveauté 23ai/26ai) : seule une modification
-- de PRIX_COURANT est tracée, pas celle du nom du produit. Si la version ne
-- l'accepte pas, repli sur l'UPDATE de toute la table (message affiché).
BEGIN
  EXECUTE IMMEDIATE 'CREATE AUDIT POLICY pol_modif_prix ACTIONS UPDATE(prix_courant) ON shop.produits';
  DBMS_OUTPUT.PUT_LINE('POL_MODIF_PRIX : audit de la colonne PRIX_COURANT');
EXCEPTION WHEN OTHERS THEN
  DBMS_OUTPUT.PUT_LINE('Audit par colonne refusé (' || SQLERRM || ')');
  EXECUTE IMMEDIATE 'CREATE AUDIT POLICY pol_modif_prix ACTIONS UPDATE ON shop.produits';
  DBMS_OUTPUT.PUT_LINE('POL_MODIF_PRIX : repli sur UPDATE de la table PRODUITS');
END;
/

CREATE AUDIT POLICY pol_echecs_connexion ACTIONS LOGON;

PROMPT -- Activation (pour tous les utilisateurs, SYS compris)
AUDIT POLICY pol_suppr_commandes;
AUDIT POLICY pol_modif_prix;
AUDIT POLICY pol_echecs_connexion WHENEVER NOT SUCCESSFUL;

PROMPT ===== 4. Politiques actives (preuve pour le rapport) =====
COLUMN policy_name    FORMAT A22
COLUMN enabled_option FORMAT A16
COLUMN entity_name    FORMAT A10
COLUMN success        FORMAT A7
COLUMN failure        FORMAT A7
SELECT policy_name, enabled_option, entity_name, success, failure
  FROM audit_unified_enabled_policies
 WHERE policy_name LIKE 'POL\_%' ESCAPE '\' ORDER BY policy_name;

COLUMN audit_option FORMAT A16
COLUMN object_name  FORMAT A18
SELECT policy_name, audit_option, object_schema, object_name
  FROM audit_unified_policies
 WHERE policy_name LIKE 'POL\_%' ESCAPE '\' ORDER BY policy_name, object_name;

PROMPT ######################################################################
PROMPT # 5. TESTS
PROMPT ######################################################################
PROMPT ===== 5.1 Échecs de connexion : 2 mauvais mots de passe pour USR_REPORTING =====
PROMPT -- (2 seulement : le profil verrouille à 5 ; la connexion réussie remet le compteur à 0)
CONNECT usr_reporting/"Faux#Audit2026x"@//localhost:1521/FREEPDB1
CONNECT usr_reporting/"Faux#Audit2026y"@//localhost:1521/FREEPDB1
PROMPT -- Connexion réussie (non tracée : la politique ne vise que les échecs)
CONNECT usr_reporting/"&pwd_reporting"@//localhost:1521/FREEPDB1
SELECT USER AS connecte_en_tant_que FROM dual;

PROMPT ===== 5.2 Modification de prix : refusée pour l'opérateur =====
CONNECT usr_operateur/"&pwd_operateur"@//localhost:1521/FREEPDB1
PROMPT -- [REFUSÉ] attendu : ORA-41900 (la tentative est tracée : code 2004 dans l'audit)
UPDATE shop.produits SET prix_courant = prix_courant * 2 WHERE id_produit = 1;

CONNECT / AS SYSDBA
ALTER SESSION SET CONTAINER = FREEPDB1;
SET SERVEROUTPUT ON SIZE UNLIMITED

PROMPT ===== 5.3 Modification de prix réussie (SYS), puis annulée =====
PROMPT -- La trace d'audit reste même après le ROLLBACK (écriture autonome)
UPDATE shop.produits SET prix_courant = prix_courant + 0.01 WHERE id_produit = 1;
ROLLBACK;
PROMPT -- Modification du NOM seulement : non tracée si l'audit par colonne est actif
UPDATE shop.produits SET nom = nom WHERE id_produit = 1;
ROLLBACK;

PROMPT ===== 6. Traces produites par ces tests =====
-- 23ai/26ai écrit les traces immédiatement (le mode « en file d'attente » et
-- DBMS_AUDIT_MGMT.FLUSH_UNIFIED_AUDIT_TRAIL n'existent plus) : rien à vider.
COLUMN heure        FORMAT A12
COLUMN dbusername   FORMAT A14
COLUMN action_name  FORMAT A8
COLUMN object_name  FORMAT A10
COLUMN code         FORMAT 99999
COLUMN politique    FORMAT A22
COLUMN requete      FORMAT A60
SELECT TO_CHAR(event_timestamp_utc, 'HH24:MI:SS.FF2') AS heure,
       dbusername, action_name, object_name, return_code AS code,
       unified_audit_policies AS politique,
       SUBSTR(sql_text, 1, 60) AS requete
  FROM unified_audit_trail
 WHERE event_timestamp_utc >= TO_TIMESTAMP('&debut_audit', 'YYYY-MM-DD HH24:MI:SS.FF6')
   AND unified_audit_policies LIKE '%POL\_%' ESCAPE '\'
 ORDER BY event_timestamp_utc;

PROMPT -- Attendu :
PROMPT --   2 x LOGON   USR_REPORTING  code 1017  POL_ECHECS_CONNEXION
PROMPT --   1 x UPDATE  USR_OPERATEUR  code 2004  POL_MODIF_PRIX (tentative refusée : l'audit
PROMPT --               la note avec le code 2004 « violation de sécurité », et non 41900)
PROMPT --   1 x UPDATE  SYS            code 0     POL_MODIF_PRIX (prix modifié puis annulé)
PROMPT --   la modification du nom n'apparaît pas (si l'audit par colonne est actif)

SPOOL OFF
