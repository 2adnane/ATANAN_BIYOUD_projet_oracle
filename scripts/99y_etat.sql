-- ============================================================================
-- 99y_etat.sql — Contrôle rapide de l'état de la base (sans rien modifier)
-- Auteur   : A (Salma ATANAN)
-- Exécuté  : en SYSDBA dans le conteneur, à tout moment :
--              echo exit | sqlplus -s / as sysdba @99y_etat.sql
-- Affiche  : nombre de commandes et de lignes, état de la clé étrangère
--            FK_LIGNES_COMMANDE (désactivée pendant la restauration de 04),
--            chronologie du dernier scénario de récupération (SHOP.RECUP_CHRONO).
-- Utile    : après une interruption de 04_recuperation, pour savoir où on en est.
-- ============================================================================
ALTER SESSION SET CONTAINER = FREEPDB1;
SET LINESIZE 150 FEEDBACK OFF
SELECT (SELECT COUNT(*) FROM shop.commandes) AS commandes,
       (SELECT COUNT(*) FROM shop.lignes_commande) AS lignes FROM dual;
SELECT constraint_name, status, validated FROM dba_constraints
 WHERE owner = 'SHOP' AND constraint_name = 'FK_LIGNES_COMMANDE';
SELECT etape, TO_CHAR(horodatage, 'HH24:MI:SS') AS heure FROM shop.recup_chrono ORDER BY horodatage;