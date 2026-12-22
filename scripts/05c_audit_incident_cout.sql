-- ============================================================================
-- 05c_audit_incident_cout.sql — Partie 4.2 (suite) : l'incident retrouvé dans
--                               l'audit, puis le coût de l'audit
-- Auteur   : A (Salma ATANAN) — premier jet rédigé par B (Adnane BIYOUD), à relire
-- Exécuté  : en SYSDBA dans le conteneur, APRÈS 04_recuperation.sql :
--              echo exit | sqlplus -s / as sysdba @05c_audit_incident_cout.sql
-- Prérequis: 05b (politiques actives), 04 (incident rejoué avec l'audit actif),
--            07_mesures_outils (table SHOP.MESURES)
-- Sortie   : ../logs/05c_audit_incident_cout.log
-- Hors 99_master : dépend de l'incident de 04, et la mesure laisse des traces
-- d'audit (10 000 par lot ligne à ligne) qu'on ne veut pas produire à chaque reconstruction.
-- ============================================================================
ALTER SESSION SET CONTAINER = FREEPDB1;
SET SERVEROUTPUT ON SIZE UNLIMITED
SET LINESIZE 200 PAGESIZE 100 FEEDBACK ON VERIFY OFF TRIMSPOOL ON
-- SQL_TEXT est un CLOB : sans LONG, SQL*Plus n'en affiche que 80 caractères
SET LONG 4000 LONGCHUNKSIZE 4000
WHENEVER SQLERROR CONTINUE
SPOOL ../logs/05c_audit_incident_cout.log


PROMPT ######################################################################
PROMPT # 1. L'INCIDENT DE LA PARTIE 2.3 RETROUVÉ DANS UNIFIED_AUDIT_TRAIL
PROMPT ######################################################################
PROMPT ===== 1.1 Heure de l'incident notée par 04_recuperation (T1) =====
COLUMN etape FORMAT A14
COLUMN heure FORMAT A26
SELECT etape, TO_CHAR(horodatage, 'YYYY-MM-DD HH24:MI:SS.FF3') AS heure
  FROM shop.recup_chrono WHERE etape IN ('T1', 'FIN_INCIDENT') ORDER BY horodatage;

PROMPT ===== 1.2 Qui a supprimé, à quelle heure, depuis quel poste, avec quelle requête =====
SET PAGESIZE 200
COLUMN heure_utc   FORMAT A23
COLUMN qui         FORMAT A10
COLUMN compte_os   FORMAT A10
COLUMN poste       FORMAT A14
COLUMN programme   FORMAT A20
COLUMN objet       FORMAT A22
COLUMN code        FORMAT 99999
SELECT TO_CHAR(event_timestamp_utc, 'YYYY-MM-DD HH24:MI:SS.FF2') AS heure_utc,
       dbusername AS qui, os_username AS compte_os, userhost AS poste,
       SUBSTR(client_program_name, 1, 20) AS programme,
       object_schema || '.' || object_name AS objet, return_code AS code
  FROM unified_audit_trail
 WHERE unified_audit_policies LIKE '%POL_SUPPR_COMMANDES%'
   AND action_name = 'DELETE'
 ORDER BY event_timestamp_utc;

PROMPT -- Texte exact des requêtes de suppression (colonne SQL_TEXT) :
COLUMN requete FORMAT A150 WORD_WRAPPED
SELECT TO_CHAR(event_timestamp_utc, 'HH24:MI:SS.FF2') AS heure_utc, dbusername AS qui,
       sql_text AS requete
  FROM unified_audit_trail
 WHERE unified_audit_policies LIKE '%POL_SUPPR_COMMANDES%'
   AND action_name = 'DELETE'
 ORDER BY event_timestamp_utc;
PROMPT -- À noter pour le rapport : l'audit dit QUI, QUAND, D'OÙ et QUELLE requête,
PROMPT -- mais pas COMBIEN de lignes ni LESQUELLES : c'est la sauvegarde (ou AS OF)
PROMPT -- qui permet de les retrouver. Les deux outils sont complémentaires.

PROMPT ===== 1.3 Récapitulatif des traces des trois politiques =====
COLUMN politique FORMAT A26
COLUMN action    FORMAT A8
SELECT unified_audit_policies AS politique, action_name AS action, dbusername AS qui,
       return_code AS code, COUNT(*) AS nb_traces
  FROM unified_audit_trail
 WHERE unified_audit_policies LIKE '%POL\_%' ESCAPE '\'
   AND unified_audit_policies NOT LIKE '%POL_COUT_INSERT%'
 GROUP BY unified_audit_policies, action_name, dbusername, return_code
 ORDER BY 1, 2, 3;

PROMPT ######################################################################
PROMPT # 2. COÛT DE L'AUDIT : 10 000 LIGNES DE COMMANDE INSÉRÉES
PROMPT ######################################################################
PROMPT -- Politique temporaire sur les INSERT dans LIGNES_COMMANDE, créée pour la
PROMPT -- mesure puis supprimée (elle n'est pas activée en temps normal).
-- Si une exécution précédente a été interrompue, la politique existe encore :
-- on la retire sans erreur dans les deux cas.
BEGIN
  BEGIN
    EXECUTE IMMEDIATE 'NOAUDIT POLICY pol_cout_insert';
  EXCEPTION WHEN OTHERS THEN NULL;
  END;
  EXECUTE IMMEDIATE 'DROP AUDIT POLICY pol_cout_insert';
EXCEPTION WHEN OTHERS THEN
  IF SQLCODE <> -46357 THEN RAISE; END IF;
END;
/
CREATE AUDIT POLICY pol_cout_insert ACTIONS INSERT ON shop.lignes_commande;
DELETE FROM shop.mesures WHERE requete = 'AUDIT';
COMMIT;

PROMPT ===== 2.1 Sans audit (politique créée mais non activée) =====
@@05cl_lot_audit.sql SANS_AUDIT LIGNE
@@05cl_lot_audit.sql SANS_AUDIT UNIQUE

PROMPT ===== 2.2 Avec audit (politique activée) =====
AUDIT POLICY pol_cout_insert;
@@05cl_lot_audit.sql AVEC_AUDIT LIGNE
@@05cl_lot_audit.sql AVEC_AUDIT UNIQUE

PROMPT ===== 2.3 Fin de la mesure : la politique temporaire est désactivée et supprimée =====
NOAUDIT POLICY pol_cout_insert;
DROP AUDIT POLICY pol_cout_insert;

PROMPT ===== 2.4 Résultats (médiane de 3 exécutions, chauffe exclue) =====
COLUMN version    FORMAT A12
COLUMN parametres FORMAT A26
SELECT version, parametres, nb_runs, temps_median_ms, temps_min_ms, temps_max_ms
  FROM shop.v_mesures_mediane WHERE requete = 'AUDIT'
 ORDER BY parametres, version DESC;

PROMPT -- Volume de traces produit par lot (identique d'une exécution à l'autre) :
COLUMN commentaire FORMAT A50
SELECT version, parametres, numero_run, commentaire
  FROM shop.mesures WHERE requete = 'AUDIT' AND chauffe = 'N'
 ORDER BY parametres, version DESC, numero_run;

PROMPT -- Surcoût de l'audit sur le temps d'insertion :
SELECT a.parametres,
       s.temps_median_ms AS sans_audit_ms, a.temps_median_ms AS avec_audit_ms,
       ROUND(100 * (a.temps_median_ms - s.temps_median_ms) / s.temps_median_ms) AS surcout_pct
  FROM shop.v_mesures_mediane a
  JOIN shop.v_mesures_mediane s
    ON s.requete = 'AUDIT' AND s.version = 'SANS_AUDIT' AND s.parametres = a.parametres
 WHERE a.requete = 'AUDIT' AND a.version = 'AVEC_AUDIT'
 ORDER BY a.parametres;

PROMPT -- Lecture attendue :
PROMPT --   mode LIGNE  : une trace par INSERT exécuté (10 000 traces pour 10 000 lignes)
PROMPT --   mode UNIQUE : une seule trace pour la même quantité de données
PROMPT --   -> l'audit unifié trace des INSTRUCTIONS, pas des lignes : son coût dépend
PROMPT --      de la façon dont l'application écrit (ligne à ligne ou par lot).
PROMPT --   octets_audsys : croissance des segments d'AUDSYS ; elle se fait par extents
PROMPT --      entiers, donc souvent 0 puis un saut : à interpréter sur plusieurs lots.
PROMPT
PROMPT -- Ce qu'il ne serait PAS raisonnable d'auditer (à reprendre dans le rapport) :
PROMPT --   * les INSERT de commandes et de lignes : chemin critique de l'application,
PROMPT --     une trace par saisie, volume énorme pour peu d'intérêt ;
PROMPT --   * les SELECT du reporting sur les grandes tables (chaque rafraîchissement du
PROMPT --     tableau de bord) ;
PROMPT --   * toutes les actions d'un compte applicatif sans condition (bruit qui noie les
PROMPT --     événements utiles et remplit le tablespace SYSAUX).
PROMPT --   On audite plutôt les actions rares et sensibles (suppressions, prix, droits,
PROMPT --   échecs de connexion), et on purge selon une rétention (DBMS_AUDIT_MGMT).

SPOOL OFF
