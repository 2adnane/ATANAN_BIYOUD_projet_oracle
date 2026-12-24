-- ============================================================================
-- 06c_cout_index_retenu.sql — Coût de l'index composite RETENU (sujet 3.3)
-- Auteur   : B (Adnane BIYOUD)          Relectrice : A (Salma ATANAN)
-- Exécuté  : en SYSDBA, APRÈS la campagne de mesures (base gelée) :
--              echo exit | sqlplus -s / as sysdba @06c_cout_index_retenu.sql
-- Sortie   : ../logs/06c_cout_index_retenu.log
-- Prérequis: 06b exécuté au moins une fois (il crée SHOP.MESURER_LOT).
--
-- Pourquoi : 06b mesure le coût d'insertion de IX_COMMANDES_DATE_STATUT, l'index
-- essayé pour R2/R3 puis écarté. Le sujet demande ce coût pour l'index RETENU :
-- IX_COMMANDES_CLIENT_DATE (id_client, date_commande, id_commande), qui remplace
-- IX_COMMANDES_CLIENT (D-29).
--
-- Méthode : exactement celle de 06b (SHOP.MESURER_LOT) : lot de 10 000 commandes
-- insérées en une instruction, ROLLBACK après chaque lot, 1 chauffe + 5 mesures,
-- médiane ; temps, lectures logiques et redo. Seule modification entre deux
-- séries : l'index présent sur COMMANDES.
--   RETENU_AVEC    : état final du gel (PK + IX_COMMANDES_CLIENT_DATE)
--   RETENU_SANS    : PK seule (même état, sans l'index retenu)       -> sujet 3.3
--   ORIGINE_CLIENT : PK + IX_COMMANDES_CLIENT (état avant le gel)    -> coût net
--                    du remplacement (ce que la décision change vraiment)
-- Les identifiants client du lot sont dispersés (1 + MOD(n * 7919, 20000)) :
-- chaque commande s'insère au milieu de l'index, pas en bout comme une date.
--
-- À lancer en dernier : les lots annulés ne changent pas les données (contrôle
-- COUNT(*) = 200 000), mais ils peuvent relever la high water mark de COMMANDES
-- (D-21). Ne pas relancer 06a/06b ensuite sans reconstruire la base (99_master).
-- Fin du script : réapplication du gel (06z) -> état final inchangé.
-- ============================================================================

ALTER SESSION SET CONTAINER = FREEPDB1;
SET SERVEROUTPUT ON SIZE UNLIMITED
SET LINESIZE 200 PAGESIZE 100 TRIMSPOOL ON FEEDBACK ON VERIFY OFF
WHENEVER SQLERROR CONTINUE

-- État de départ garanti : décisions du gel (journal à part : logs/06z_index_retenus.log)
@@06z_index_retenus.sql

SPOOL ../logs/06c_cout_index_retenu.log

PROMPT ######################################################################
PROMPT # 06c — COÛT DE L'INDEX RETENU IX_COMMANDES_CLIENT_DATE (sujet 3.3)
PROMPT ######################################################################
PROMPT ===== 0. Préalables =====
SELECT TO_CHAR(SYSDATE, 'YYYY-MM-DD HH24:MI:SS') AS debut, COUNT(*) AS nb_commandes FROM shop.commandes;

PROMPT -- Procédure de mesure présente (attendu : VALID ; sinon lancer 06b d'abord)
SELECT object_name, status FROM dba_objects
 WHERE owner = 'SHOP' AND object_name = 'MESURER_LOT';

PROMPT -- Aucune politique d'audit sur les INSERT de SHOP (D-10 : elle fausserait le temps ; attendu : no rows selected)
COLUMN policy_name FORMAT A30
SELECT DISTINCT a.policy_name, a.audit_option, a.object_name
  FROM audit_unified_policies a JOIN audit_unified_enabled_policies e ON e.policy_name = a.policy_name
 WHERE a.audit_option = 'INSERT' AND a.object_schema = 'SHOP';

PROMPT -- Index de COMMANDES au départ (attendu : IX_COMMANDES_CLIENT_DATE + PK_COMMANDES)
COLUMN index_name FORMAT A26
COLUMN colonnes   FORMAT A45
SELECT i.index_name,
       LISTAGG(c.column_name, ', ') WITHIN GROUP (ORDER BY c.column_position) AS colonnes
  FROM dba_indexes i
  JOIN dba_ind_columns c ON c.index_owner = i.owner AND c.index_name = i.index_name
 WHERE i.owner = 'SHOP' AND i.table_name = 'COMMANDES'
 GROUP BY i.index_name ORDER BY i.index_name;

PROMPT -- Script relançable : on efface seulement les mesures de ce script
DELETE FROM shop.mesures
 WHERE requete = 'LOT' AND version IN ('RETENU_AVEC', 'RETENU_SANS', 'ORIGINE_CLIENT');
COMMIT;

PROMPT ===== 1. Espace occupé =====
COLUMN segment_name FORMAT A26
SELECT segment_name, ROUND(bytes / 1024 / 1024, 2) AS taille_mo, blocks
  FROM dba_segments
 WHERE owner = 'SHOP' AND segment_name IN ('COMMANDES', 'PK_COMMANDES', 'IX_COMMANDES_CLIENT_DATE')
 ORDER BY segment_name;

PROMPT ===== 2. Lot de 10 000 commandes AVEC l'index retenu (état final) =====
EXEC shop.mesurer_lot('RETENU_AVEC', 'PK + IX_COMMANDES_CLIENT_DATE')

PROMPT ===== 3. Lot SANS l'index retenu (seule modification : DROP INDEX) =====
DROP INDEX shop.ix_commandes_client_date;
EXEC shop.mesurer_lot('RETENU_SANS', 'PK seule')

PROMPT ===== 4. Lot avec l'index d'ORIGINE IX_COMMANDES_CLIENT (état avant le gel) =====
CREATE INDEX shop.ix_commandes_client ON shop.commandes (id_client);
SELECT segment_name, ROUND(bytes / 1024 / 1024, 2) AS taille_mo, blocks
  FROM dba_segments WHERE owner = 'SHOP' AND segment_name = 'IX_COMMANDES_CLIENT';
EXEC shop.mesurer_lot('ORIGINE_CLIENT', 'PK + IX_COMMANDES_CLIENT')

PROMPT ===== 5. Comparaison (médianes de 5 mesures, chauffe exclue) =====
COLUMN version FORMAT A16
COLUMN surcout_vs_sans_pct FORMAT S9990
WITH m AS (
  SELECT v.version, v.nb_runs, v.temps_median_ms, v.temps_min_ms, v.temps_max_ms, v.lectures_logiques,
         (SELECT ROUND(MEDIAN(TO_NUMBER(REGEXP_SUBSTR(x.commentaire, 'redo_octets=([0-9]+)', 1, 1, NULL, 1))) / 1024 / 1024, 2)
            FROM shop.mesures x
           WHERE x.requete = 'LOT' AND x.version = v.version AND x.chauffe = 'N') AS redo_median_mo
    FROM shop.v_mesures_mediane v
   WHERE v.requete = 'LOT' AND v.version IN ('RETENU_AVEC', 'RETENU_SANS', 'ORIGINE_CLIENT'))
SELECT m.version, m.nb_runs, m.temps_median_ms, m.temps_min_ms, m.temps_max_ms,
       m.lectures_logiques, m.redo_median_mo,
       ROUND(100 * (m.temps_median_ms - s.temps_median_ms) / s.temps_median_ms) AS surcout_vs_sans_pct
  FROM m CROSS JOIN (SELECT temps_median_ms FROM m WHERE version = 'RETENU_SANS') s
 ORDER BY CASE m.version WHEN 'RETENU_SANS' THEN 1 WHEN 'ORIGINE_CLIENT' THEN 2 ELSE 3 END;

PROMPT -- Contrôle : tous les lots ont été annulés (attendu : 200000)
SELECT COUNT(*) AS nb_commandes FROM shop.commandes;

PROMPT ===== 6. Lecture des résultats =====
PROMPT RETENU_AVEC contre RETENU_SANS : coût de l'index retenu (sujet 3.3).
PROMPT ORIGINE_CLIENT contre RETENU_AVEC : ce que la décision change réellement,
PROMPT   puisque l'index retenu REMPLACE IX_COMMANDES_CLIENT (même tête id_client).
PROMPT Les temps absolus dépendent de la charge de la machine : seules les
PROMPT   comparaisons de ce passage sont valides ; le redo est l'indicateur stable.
PROMPT ===== Fin : réapplication des index retenus (gel, 06z) =====
SPOOL OFF

@@06z_index_retenus.sql

SPOOL ../logs/06c_cout_index_retenu.log APPEND
PROMPT ===== État final de COMMANDES (attendu : IX_COMMANDES_CLIENT_DATE + PK_COMMANDES) =====
SELECT i.index_name,
       LISTAGG(c.column_name, ', ') WITHIN GROUP (ORDER BY c.column_position) AS colonnes
  FROM dba_indexes i
  JOIN dba_ind_columns c ON c.index_owner = i.owner AND c.index_name = i.index_name
 WHERE i.owner = 'SHOP' AND i.table_name = 'COMMANDES'
 GROUP BY i.index_name ORDER BY i.index_name;
SPOOL OFF
