-- ============================================================================
-- 99m_etape.sql — Exécute UNE étape du script maître et la chronomètre
-- Auteur   : B (Adnane BIYOUD)
-- Usage    : interne, appelé uniquement par 99_master.sql :
--              @@99m_etape.sql <libellé> <script> <argument ou ->
--            Le "-" sert d'argument factice pour les scripts qui n'en ont pas.
-- Pourquoi un fichier à part : les paramètres &1, &2, &3 sont des variables
--   globales de SQL*Plus, écrasées par le script appelé. On les recopie donc
--   dans des variables nommées AVANT l'appel.
-- ============================================================================
DEFINE m_lbl = "&1"
DEFINE m_scr = "&2"
DEFINE m_arg = "&3"

PROMPT
PROMPT >>> ÉTAPE &m_lbl  (@&m_scr &m_arg)

COLUMN m_t0_col NEW_VALUE m_t0 NOPRINT
SELECT TO_CHAR(LOCALTIMESTAMP, 'YYYY-MM-DD HH24:MI:SS.FF3') AS m_t0_col FROM dual;

@@&m_scr &m_arg

-- Retour de l'étape : elle a pu changer la session (conteneur, schéma courant,
-- réglages d'affichage, gestion des erreurs) et fermer le spool du maître.
WHENEVER SQLERROR CONTINUE
SET TERMOUT ON ECHO OFF VERIFY OFF FEEDBACK OFF HEADING ON TIMING OFF
SET SERVEROUTPUT ON SIZE UNLIMITED LINESIZE 200 PAGESIZE 100
ALTER SESSION SET CONTAINER = FREEPDB1;
ALTER SESSION SET CURRENT_SCHEMA = SYS;
SPOOL ../logs/99_master.log APPEND

COLUMN m_etape  FORMAT A30          HEADING 'ETAPE'
COLUMN m_duree  FORMAT 99990.0      HEADING 'DUREE_S'
SELECT '&m_lbl' AS m_etape,
       EXTRACT(DAY    FROM (LOCALTIMESTAMP - TO_TIMESTAMP('&m_t0', 'YYYY-MM-DD HH24:MI:SS.FF3'))) * 86400
     + EXTRACT(HOUR   FROM (LOCALTIMESTAMP - TO_TIMESTAMP('&m_t0', 'YYYY-MM-DD HH24:MI:SS.FF3'))) * 3600
     + EXTRACT(MINUTE FROM (LOCALTIMESTAMP - TO_TIMESTAMP('&m_t0', 'YYYY-MM-DD HH24:MI:SS.FF3'))) * 60
     + EXTRACT(SECOND FROM (LOCALTIMESTAMP - TO_TIMESTAMP('&m_t0', 'YYYY-MM-DD HH24:MI:SS.FF3'))) AS m_duree
  FROM dual;
