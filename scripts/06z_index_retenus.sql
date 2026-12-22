-- ============================================================================
-- 06z_index_retenus.sql — Gel des index : applique les décisions communes A + B
-- Auteur   : B (Adnane BIYOUD)          Relectrice : A (Salma ATANAN)
-- Exécuté  : en SYSDBA, appelé par 99_master après le gel (ligne à décommenter) :
--              echo exit | sqlplus -s / as sysdba @06z_index_retenus.sql
-- Sortie   : ../logs/06z_index_retenus.log
-- Rôle     : créer les index que les mesures justifient (06a, 06b), et seulement
--            eux. Relançable : chaque index est créé ou supprimé selon la décision.
--
-- DÉCISIONS (à remplir ENSEMBLE au gel, une seule source de vérité : JOURNAL.md)
--   O = conserver / créer      N = ne pas créer (ou supprimer s'il existe)
--   * IX_COMMANDES_DATE_STATUT (date_commande, statut, id_commande)
--       R2 seule : NON (D-22 : -29 % de lectures sur 1 mois, rien sur 12 mois,
--       insertion des commandes ralentie, 06b 7.2). À confirmer avec le gain mesuré sur R3 (06a, R3.6).
--   * IX_COMMANDES_CLIENT_DATE (id_client, date_commande, id_commande)
--       selon R1 (06a, R1.6).
--   * Remplacement de IX_COMMANDES_CLIENT par IX_COMMANDES_CLIENT_DATE
--       (même colonne de tête id_client : il couvre aussi la clé étrangère)
--       -> seulement si IX_COMMANDES_CLIENT_DATE est retenu.
-- ============================================================================
-- Décisions proposées par B d'après les mesures (06a, 06b), à valider par A :
--   date/statut : N  (R2 : rien sur 12 mois ; R3 : -24 % de lectures mais temps
--                     identique ou pire selon la machine ; insertion ralentie, 06b 7.2)
--   client/date : O  (R1 gros client : -96 % de lectures, -73 a -83 % de temps,
--                     mesuré sur les deux machines)
--   remplacer   : O  (même tête id_client : couvre aussi la clé étrangère ;
--                     un index de moins à maintenir à chaque commande)
DEFINE garder_ix_date_statut  = N
DEFINE garder_ix_client_date  = O
DEFINE remplacer_ix_client    = O

ALTER SESSION SET CONTAINER = FREEPDB1;
SET SERVEROUTPUT ON SIZE UNLIMITED
SET LINESIZE 200 PAGESIZE 100 FEEDBACK ON VERIFY OFF TRIMSPOOL ON
WHENEVER SQLERROR CONTINUE
SPOOL ../logs/06z_index_retenus.log

PROMPT ===== Décisions appliquées =====
PROMPT   IX_COMMANDES_DATE_STATUT  : &garder_ix_date_statut
PROMPT   IX_COMMANDES_CLIENT_DATE  : &garder_ix_client_date
PROMPT   remplacer IX_COMMANDES_CLIENT : &remplacer_ix_client

DECLARE
  PROCEDURE appliquer(p_nom VARCHAR2, p_garder VARCHAR2, p_ddl VARCHAR2) IS
    n NUMBER;
  BEGIN
    SELECT COUNT(*) INTO n FROM dba_indexes WHERE owner = 'SHOP' AND index_name = p_nom;
    IF p_garder = 'O' AND n = 0 THEN
      EXECUTE IMMEDIATE p_ddl;
      DBMS_OUTPUT.PUT_LINE('créé      : ' || p_nom);
    ELSIF p_garder = 'N' AND n > 0 THEN
      EXECUTE IMMEDIATE 'DROP INDEX shop.' || p_nom;
      DBMS_OUTPUT.PUT_LINE('supprimé  : ' || p_nom);
    ELSE
      DBMS_OUTPUT.PUT_LINE('inchangé  : ' || p_nom || CASE WHEN n > 0 THEN ' (présent)' ELSE ' (absent)' END);
    END IF;
  END;
BEGIN
  appliquer('IX_COMMANDES_DATE_STATUT', '&garder_ix_date_statut',
    'CREATE INDEX shop.ix_commandes_date_statut ON shop.commandes (date_commande, statut, id_commande)');
  appliquer('IX_COMMANDES_CLIENT_DATE', '&garder_ix_client_date',
    'CREATE INDEX shop.ix_commandes_client_date ON shop.commandes (id_client, date_commande, id_commande)');

  -- Le remplacement n'a de sens que si le composite existe : sinon la clé
  -- étrangère COMMANDES.ID_CLIENT resterait sans index (verrous à la suppression
  -- d'un client, R1 sans chemin d'accès).
  IF '&remplacer_ix_client' = 'O' AND '&garder_ix_client_date' = 'O' THEN
    appliquer('IX_COMMANDES_CLIENT', 'N', NULL);
  ELSIF '&remplacer_ix_client' = 'O' THEN
    DBMS_OUTPUT.PUT_LINE('refusé    : IX_COMMANDES_CLIENT gardé (le composite n''est pas retenu)');
  ELSE
    appliquer('IX_COMMANDES_CLIENT', 'O',
      'CREATE INDEX shop.ix_commandes_client ON shop.commandes (id_client)');
  END IF;
END;
/

PROMPT ===== Index de COMMANDES après le gel =====
COLUMN index_name FORMAT A26
COLUMN colonnes   FORMAT A45
SELECT i.index_name,
       LISTAGG(c.column_name, ', ') WITHIN GROUP (ORDER BY c.column_position) AS colonnes,
       ROUND(s.bytes / 1024 / 1024, 2) AS taille_mo
  FROM dba_indexes i
  JOIN dba_ind_columns c ON c.index_owner = i.owner AND c.index_name = i.index_name
  LEFT JOIN dba_segments s ON s.owner = i.owner AND s.segment_name = i.index_name
 WHERE i.owner = 'SHOP' AND i.table_name = 'COMMANDES'
 GROUP BY i.index_name, s.bytes ORDER BY i.index_name;

PROMPT ===== Clé étrangère COMMANDES.ID_CLIENT toujours couverte par un index (attendu : 1 ou plus) =====
SELECT COUNT(*) AS index_avec_id_client_en_tete
  FROM dba_ind_columns
 WHERE index_owner = 'SHOP' AND table_name = 'COMMANDES'
   AND column_name = 'ID_CLIENT' AND column_position = 1;

SPOOL OFF
