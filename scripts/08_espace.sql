-- ============================================================================
-- 08_espace.sql — Partie 2.1 : espace occupé par chaque table et chaque index
-- Auteur   : A (Salma ATANAN) — premier jet rédigé par B (Adnane BIYOUD), à relire
-- Exécuté  : en SYSDBA dans le conteneur, avec un libellé de relevé :
--              @08_espace.sql APRES_CHARGEMENT     (appelé par 99_master)
--              @08_espace.sql APRES_OPTIMISATION   (après le gel des index, 06z)
-- Sortie   : ../logs/08_espace_<libellé>.log
-- Méthode  : le sujet cite USER_SEGMENTS ; SHOP n'ayant pas de session
--            (NO AUTHENTICATION), on lit la même information dans DBA_SEGMENTS
--            filtrée sur OWNER = 'SHOP'. Chaque relevé est conservé dans
--            SHOP.ESPACE_RELEVES pour comparer les deux moments demandés.
-- Relançable : un relevé de même libellé remplace le précédent.
-- ============================================================================
ALTER SESSION SET CONTAINER = FREEPDB1;
SET SERVEROUTPUT ON SIZE UNLIMITED
SET LINESIZE 200 PAGESIZE 100 FEEDBACK ON VERIFY OFF TRIMSPOOL ON
WHENEVER SQLERROR CONTINUE

DEFINE releve = &1
SPOOL ../logs/08_espace_&releve..log

PROMPT ===== 0. Table des relevés (créée si absente) =====
CREATE TABLE IF NOT EXISTS shop.espace_releves (
  releve        VARCHAR2(30)  NOT NULL,
  date_releve   TIMESTAMP     DEFAULT SYSTIMESTAMP NOT NULL,
  segment_name  VARCHAR2(128) NOT NULL,
  segment_type  VARCHAR2(18)  NOT NULL,
  table_liee    VARCHAR2(128),
  octets        NUMBER        NOT NULL,
  blocs         NUMBER        NOT NULL,
  CONSTRAINT pk_espace_releves PRIMARY KEY (releve, segment_name)
);

DELETE FROM shop.espace_releves WHERE releve = '&releve';

-- Objets applicatifs seulement : les tables techniques du banc de mesure et
-- des relevés ne font pas partie du modèle.
INSERT INTO shop.espace_releves (releve, segment_name, segment_type, table_liee, octets, blocs)
SELECT '&releve', s.segment_name, s.segment_type,
       NVL(i.table_name, s.segment_name), s.bytes, s.blocks
  FROM dba_segments s
  LEFT JOIN dba_indexes i ON i.owner = s.owner AND i.index_name = s.segment_name
 WHERE s.owner = 'SHOP'
   AND NVL(i.table_name, s.segment_name) IN
       ('CATEGORIES', 'CLIENTS', 'PRODUITS', 'COMMANDES', 'LIGNES_COMMANDE');
COMMIT;

PROMPT ===== 1. Espace par table et par index (relevé &releve) =====
COLUMN table_liee   FORMAT A16 HEADING 'TABLE'
COLUMN segment_name FORMAT A26 HEADING 'SEGMENT'
COLUMN segment_type FORMAT A6  HEADING 'TYPE'
COLUMN taille_mo    FORMAT 9990.99
BREAK ON table_liee SKIP 1
COMPUTE SUM LABEL 'total' OF taille_mo ON table_liee
SELECT table_liee, segment_name, segment_type,
       ROUND(octets / 1024 / 1024, 2) AS taille_mo, blocs
  FROM shop.espace_releves
 WHERE releve = '&releve'
 ORDER BY table_liee, segment_type DESC, segment_name;
CLEAR BREAKS
CLEAR COMPUTES

PROMPT ===== 2. Synthèse : tables / index / total =====
SELECT SUM(CASE WHEN segment_type = 'TABLE' THEN octets END) / 1024 / 1024 AS tables_mo,
       SUM(CASE WHEN segment_type = 'INDEX' THEN octets END) / 1024 / 1024 AS index_mo,
       SUM(octets) / 1024 / 1024 AS total_mo
  FROM shop.espace_releves WHERE releve = '&releve';

PROMPT ===== 3. Comparaison des relevés (une colonne par relevé, en Mo) =====
PROMPT -- Un index ajouté apparaît seulement dans le relevé APRES_OPTIMISATION ;
PROMPT -- un index supprimé seulement dans APRES_CHARGEMENT.
COLUMN apres_chargement   FORMAT 9990.99
COLUMN apres_optimisation FORMAT 9990.99
COLUMN ecart_mo           FORMAT S9990.99
SELECT table_liee, segment_name, segment_type,
       MAX(CASE WHEN releve = 'APRES_CHARGEMENT'   THEN octets END) / 1024 / 1024 AS apres_chargement,
       MAX(CASE WHEN releve = 'APRES_OPTIMISATION' THEN octets END) / 1024 / 1024 AS apres_optimisation,
       ( NVL(MAX(CASE WHEN releve = 'APRES_OPTIMISATION' THEN octets END), 0)
       - NVL(MAX(CASE WHEN releve = 'APRES_CHARGEMENT'   THEN octets END), 0) ) / 1024 / 1024 AS ecart_mo
  FROM shop.espace_releves
 GROUP BY table_liee, segment_name, segment_type
 ORDER BY table_liee, segment_type DESC, segment_name;

SPOOL OFF
