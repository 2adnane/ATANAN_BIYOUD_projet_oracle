ALTER SESSION SET CONTAINER = FREEPDB1;
SET LINESIZE 150 FEEDBACK OFF
SELECT (SELECT COUNT(*) FROM shop.commandes) AS commandes,
       (SELECT COUNT(*) FROM shop.lignes_commande) AS lignes FROM dual;
SELECT constraint_name, status, validated FROM dba_constraints
 WHERE owner = 'SHOP' AND constraint_name = 'FK_LIGNES_COMMANDE';
SELECT etape, TO_CHAR(horodatage, 'HH24:MI:SS') AS heure FROM shop.recup_chrono ORDER BY horodatage;