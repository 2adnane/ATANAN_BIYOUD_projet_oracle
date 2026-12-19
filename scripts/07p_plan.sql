-- ============================================================================
-- 07p_plan.sql — Affiche le plan préparé par PREPARER_PLAN (E-Rows / A-Rows)
-- Auteur   : B (Adnane BIYOUD)
-- Exécuté  : en SYSDBA, juste après EXEC <schéma>.preparer_plan(...) :
--              @07p_plan.sql SHOP
-- Méthode  : DBMS_XPLAN.DISPLAY_CURSOR(sql_id, NULL, 'ALLSTATS LAST +PEEKED_BINDS').
--            +PEEKED_BINDS montre les valeurs de binds utilisées par l'optimiseur.
-- PIÈGE    : SERVEROUTPUT doit être OFF (sinon le plan affiché pourrait être
--            celui de l'appel caché DBMS_OUTPUT.GET_LINES).
-- ============================================================================
SET SERVEROUTPUT OFF
SET LINESIZE 220 PAGESIZE 0 VERIFY OFF FEEDBACK OFF
COLUMN sql_id_plan NEW_VALUE v_sql_id NOPRINT
COLUMN child_plan  NEW_VALUE v_child  NOPRINT
SELECT sql_id sql_id_plan, child_number child_plan FROM &1..plan_courant;
-- child = NULL : DISPLAY_CURSOR choisit lui-même l'enfant qui porte le plan
SELECT plan_table_output FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR('&v_sql_id', NULL, 'ALLSTATS LAST +PEEKED_BINDS'));
SET PAGESIZE 100 FEEDBACK ON
SET SERVEROUTPUT ON SIZE UNLIMITED
