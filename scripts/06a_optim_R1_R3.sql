-- ============================================================================
-- 06a_optim_R1_R3.sql — Partie 3 : optimisation de R1 (historique client)
--                       et de R3 (produits les plus vendus)
-- Auteur   : A (Salma ATANAN) — premier jet rédigé par B (Adnane BIYOUD), à relire
-- Exécuté  : en SYSDBA dans le conteneur, base reconstruite (99_master) :
--              echo exit | sqlplus -s / as sysdba @06a_optim_R1_R3.sql
-- Sortie   : ../logs/06a_optim_R1_R3.log
-- Méthode  : identique à 06b (R2) : MESURER (1 chauffe + 5 exécutions, médiane),
--            PREPARER_PLAN + 07p_plan.sql (ALLSTATS LAST + binds réellement vus),
--            VERIFIER_EQUIVALENCE (deux MINUS croisés), cache chaud, une seule
--            modification à la fois, mêmes données / paramètres / statistiques.
--
-- R1 — Historique client : les 20 commandes les plus récentes d'un client sur la
--      période, avec date, montant total et statut. Tous statuts. Tri par date
--      décroissante puis identifiant décroissant.
--      Paramètres : 12 mois = 2025 [2025-01-01, 2026-01-01) ;
--                   gros client 201 (945 commandes) et client typique 18129 (5 commandes)
--                   (choisis d'après 02b_verif_distributions).
-- R3 — Produits les plus vendus : les 10 produits les plus vendus en quantité sur
--      la période. Commandes ANNULEE exclues. Égalités : identifiant croissant.
--      Paramètres : 3 mois = 4e trimestre 2025 [2025-10-01, 2026-01-01) (haute saison).
--
-- Essais (une seule modification par étape) :
--   R1 : BASE -> V1 réécriture (choisir les 20 commandes AVANT d'agréger les lignes)
--             -> V2 = V1 + index composite IX_COMMANDES_CLIENT_DATE
--   R3 : BASE -> V1 réécriture (classer les produits AVANT de joindre PRODUITS)
--             -> V2 = V1 + index IX_COMMANDES_DATE_STATUT (celui testé pour R2, D-05/D-22)
-- Début : schéma d'origine (index d'essai supprimés, IX_COMMANDES_CLIENT présent).
-- Fin : les index d'essai sont supprimés, puis 06z_index_retenus.sql réapplique
-- les index retenus au gel : la base retrouve son état final.
-- ============================================================================
ALTER SESSION SET CONTAINER = FREEPDB1;
SET SERVEROUTPUT ON SIZE UNLIMITED
SET LINESIZE 220 PAGESIZE 100 TRIMSPOOL ON FEEDBACK ON VERIFY OFF
WHENEVER SQLERROR CONTINUE
SPOOL ../logs/06a_optim_R1_R3.log

PROMPT ===== 0. Remise à l'état de départ (script relançable) =====
DELETE FROM shop.mesures WHERE requete IN ('R1', 'R3');
COMMIT;
DROP INDEX IF EXISTS shop.ix_commandes_client_date;
DROP INDEX IF EXISTS shop.ix_commandes_date_statut;
PROMPT -- Schéma d'ORIGINE pour les références : si le gel des index (06z) a retiré
PROMPT -- IX_COMMANDES_CLIENT, on le recrée le temps des mesures.
BEGIN
  FOR x IN (SELECT 1 FROM dual WHERE NOT EXISTS
             (SELECT 1 FROM dba_indexes WHERE owner = 'SHOP' AND index_name = 'IX_COMMANDES_CLIENT')) LOOP
    EXECUTE IMMEDIATE 'CREATE INDEX shop.ix_commandes_client ON shop.commandes (id_client)';
    DBMS_OUTPUT.PUT_LINE('IX_COMMANDES_CLIENT recréé pour les mesures de référence');
  END LOOP;
END;
/

COLUMN table_name FORMAT A18
COLUMN index_name FORMAT A26
COLUMN colonnes   FORMAT A45
SELECT i.table_name, i.index_name,
       LISTAGG(c.column_name, ', ') WITHIN GROUP (ORDER BY c.column_position) AS colonnes
  FROM dba_indexes i JOIN dba_ind_columns c
    ON c.index_owner = i.owner AND c.index_name = i.index_name
 WHERE i.owner = 'SHOP' AND i.table_name IN ('COMMANDES', 'LIGNES_COMMANDE')
 GROUP BY i.table_name, i.index_name ORDER BY i.table_name, i.index_name;

PROMPT ######################################################################
PROMPT # R1 — HISTORIQUE CLIENT
PROMPT ######################################################################
PROMPT ===== R1.0 Diagnostic : données d'entrée =====
PROMPT -- Commandes de chaque client sur la période (le résultat est limité à 20)
SELECT id_client, COUNT(*) AS commandes_2025
  FROM shop.commandes
 WHERE id_client IN (201, 18129)
   AND date_commande >= DATE '2025-01-01' AND date_commande < DATE '2026-01-01'
 GROUP BY id_client ORDER BY id_client;
PROMPT -- Qualité de l'index client : clustering factor proche du nombre de LIGNES
PROMPT -- (et non du nombre de blocs) = commandes d'un client dispersées dans la table
COLUMN clustering_factor FORMAT 9999999
SELECT index_name, blevel, leaf_blocks, distinct_keys, clustering_factor,
       (SELECT blocks FROM dba_tables WHERE owner = 'SHOP' AND table_name = 'COMMANDES') AS blocs_table,
       (SELECT num_rows FROM dba_tables WHERE owner = 'SHOP' AND table_name = 'COMMANDES') AS lignes_table
  FROM dba_indexes WHERE owner = 'SHOP' AND table_name = 'COMMANDES' ORDER BY index_name;

PROMPT ===== R1.1 R1_BASE — client 201 (gros client, 945 commandes au total) =====
BEGIN
  shop.mesurer('R1', 'BASE', q'[
SELECT /* R1_BASE */ c.id_commande, c.date_commande, c.statut,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM shop.commandes c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
 WHERE c.id_client = :id_client
   AND c.date_commande >= :date_debut
   AND c.date_commande <  :date_fin
 GROUP BY c.id_commande, c.date_commande, c.statut
 ORDER BY c.date_commande DESC, c.id_commande DESC
 FETCH FIRST 20 ROWS ONLY]',
    p_id_client => 201, p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01',
    p_commentaire => 'reference, client 201 (gros client, 945 commandes au total)');
  shop.preparer_plan(q'[
SELECT /* R1_BASE */ c.id_commande, c.date_commande, c.statut,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM shop.commandes c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
 WHERE c.id_client = :id_client
   AND c.date_commande >= :date_debut
   AND c.date_commande <  :date_fin
 GROUP BY c.id_commande, c.date_commande, c.statut
 ORDER BY c.date_commande DESC, c.id_commande DESC
 FETCH FIRST 20 ROWS ONLY]',
    p_id_client => 201, p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01');
END;
/
@@07p_plan.sql SHOP

PROMPT ===== R1.1 R1_BASE — client 18129 (client typique, mediane = 5 commandes) =====
BEGIN
  shop.mesurer('R1', 'BASE', q'[
SELECT /* R1_BASE */ c.id_commande, c.date_commande, c.statut,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM shop.commandes c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
 WHERE c.id_client = :id_client
   AND c.date_commande >= :date_debut
   AND c.date_commande <  :date_fin
 GROUP BY c.id_commande, c.date_commande, c.statut
 ORDER BY c.date_commande DESC, c.id_commande DESC
 FETCH FIRST 20 ROWS ONLY]',
    p_id_client => 18129, p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01',
    p_commentaire => 'reference, client 18129 (client typique, mediane = 5 commandes)');
  shop.preparer_plan(q'[
SELECT /* R1_BASE */ c.id_commande, c.date_commande, c.statut,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM shop.commandes c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
 WHERE c.id_client = :id_client
   AND c.date_commande >= :date_debut
   AND c.date_commande <  :date_fin
 GROUP BY c.id_commande, c.date_commande, c.statut
 ORDER BY c.date_commande DESC, c.id_commande DESC
 FETCH FIRST 20 ROWS ONLY]',
    p_id_client => 18129, p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01');
END;
/
@@07p_plan.sql SHOP

PROMPT ######################################################################
PROMPT # R1 ESSAI V1 — RÉÉCRITURE : choisir les 20 commandes AVANT d'agréger
PROMPT #   BASE agrège les lignes de TOUTES les commandes du client sur 12 mois,
PROMPT #   puis garde les 20 plus récentes. V1 trie d'abord les commandes (table
PROMPT #   COMMANDES seule), garde 20 identifiants, puis lit leurs seules lignes.
PROMPT #   Seule modification : le texte SQL (aucun index ajouté).
PROMPT #   Hypothèse d'équivalence : chaque commande a au moins une ligne (vérifiée
PROMPT #   ci-dessous par les deux MINUS ; elle l'est aussi par 02b).
PROMPT ######################################################################

PROMPT ===== R1.2 R1_V1 — client 201 (gros client, 945 commandes au total) =====
BEGIN
  shop.mesurer('R1', 'V1_REECRITURE', q'[
SELECT /* R1_V1 */ c.id_commande, c.date_commande, c.statut,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM (SELECT id_commande, date_commande, statut
          FROM shop.commandes
         WHERE id_client = :id_client
           AND date_commande >= :date_debut
           AND date_commande <  :date_fin
         ORDER BY date_commande DESC, id_commande DESC
         FETCH FIRST 20 ROWS ONLY) c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
 GROUP BY c.id_commande, c.date_commande, c.statut
 ORDER BY c.date_commande DESC, c.id_commande DESC]',
    p_id_client => 201, p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01',
    p_commentaire => 'reecriture, client 201 (gros client, 945 commandes au total)');
  shop.preparer_plan(q'[
SELECT /* R1_V1 */ c.id_commande, c.date_commande, c.statut,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM (SELECT id_commande, date_commande, statut
          FROM shop.commandes
         WHERE id_client = :id_client
           AND date_commande >= :date_debut
           AND date_commande <  :date_fin
         ORDER BY date_commande DESC, id_commande DESC
         FETCH FIRST 20 ROWS ONLY) c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
 GROUP BY c.id_commande, c.date_commande, c.statut
 ORDER BY c.date_commande DESC, c.id_commande DESC]',
    p_id_client => 201, p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01');
END;
/
@@07p_plan.sql SHOP

PROMPT ===== R1.2 R1_V1 — client 18129 (client typique, mediane = 5 commandes) =====
BEGIN
  shop.mesurer('R1', 'V1_REECRITURE', q'[
SELECT /* R1_V1 */ c.id_commande, c.date_commande, c.statut,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM (SELECT id_commande, date_commande, statut
          FROM shop.commandes
         WHERE id_client = :id_client
           AND date_commande >= :date_debut
           AND date_commande <  :date_fin
         ORDER BY date_commande DESC, id_commande DESC
         FETCH FIRST 20 ROWS ONLY) c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
 GROUP BY c.id_commande, c.date_commande, c.statut
 ORDER BY c.date_commande DESC, c.id_commande DESC]',
    p_id_client => 18129, p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01',
    p_commentaire => 'reecriture, client 18129 (client typique, mediane = 5 commandes)');
  shop.preparer_plan(q'[
SELECT /* R1_V1 */ c.id_commande, c.date_commande, c.statut,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM (SELECT id_commande, date_commande, statut
          FROM shop.commandes
         WHERE id_client = :id_client
           AND date_commande >= :date_debut
           AND date_commande <  :date_fin
         ORDER BY date_commande DESC, id_commande DESC
         FETCH FIRST 20 ROWS ONLY) c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
 GROUP BY c.id_commande, c.date_commande, c.statut
 ORDER BY c.date_commande DESC, c.id_commande DESC]',
    p_id_client => 18129, p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01');
END;
/
@@07p_plan.sql SHOP

PROMPT ===== R1.3 Équivalence BASE / V1 (deux MINUS croisés, les deux clients) =====

PROMPT --- client 201 (gros client, 945 commandes au total)
BEGIN
  shop.verifier_equivalence(q'[
SELECT /* R1_BASE */ c.id_commande, c.date_commande, c.statut,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM shop.commandes c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
 WHERE c.id_client = :id_client
   AND c.date_commande >= :date_debut
   AND c.date_commande <  :date_fin
 GROUP BY c.id_commande, c.date_commande, c.statut
 ORDER BY c.date_commande DESC, c.id_commande DESC
 FETCH FIRST 20 ROWS ONLY]', q'[
SELECT /* R1_V1 */ c.id_commande, c.date_commande, c.statut,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM (SELECT id_commande, date_commande, statut
          FROM shop.commandes
         WHERE id_client = :id_client
           AND date_commande >= :date_debut
           AND date_commande <  :date_fin
         ORDER BY date_commande DESC, id_commande DESC
         FETCH FIRST 20 ROWS ONLY) c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
 GROUP BY c.id_commande, c.date_commande, c.statut
 ORDER BY c.date_commande DESC, c.id_commande DESC]',
    p_id_client => 201, p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01');
END;
/

PROMPT --- client 18129 (client typique, mediane = 5 commandes)
BEGIN
  shop.verifier_equivalence(q'[
SELECT /* R1_BASE */ c.id_commande, c.date_commande, c.statut,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM shop.commandes c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
 WHERE c.id_client = :id_client
   AND c.date_commande >= :date_debut
   AND c.date_commande <  :date_fin
 GROUP BY c.id_commande, c.date_commande, c.statut
 ORDER BY c.date_commande DESC, c.id_commande DESC
 FETCH FIRST 20 ROWS ONLY]', q'[
SELECT /* R1_V1 */ c.id_commande, c.date_commande, c.statut,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM (SELECT id_commande, date_commande, statut
          FROM shop.commandes
         WHERE id_client = :id_client
           AND date_commande >= :date_debut
           AND date_commande <  :date_fin
         ORDER BY date_commande DESC, id_commande DESC
         FETCH FIRST 20 ROWS ONLY) c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
 GROUP BY c.id_commande, c.date_commande, c.statut
 ORDER BY c.date_commande DESC, c.id_commande DESC]',
    p_id_client => 18129, p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01');
END;
/

PROMPT ######################################################################
PROMPT # R1 ESSAI V2 — INDEX COMPOSITE sur la version V1
PROMPT #   Seule modification : création de IX_COMMANDES_CLIENT_DATE
PROMPT #   Ordre des colonnes (sujet 3.2 : égalité, puis plage et tri) :
PROMPT #     1. id_client      : prédicat d'ÉGALITÉ -> en tête, il isole le client ;
PROMPT #     2. date_commande  : PLAGE + TRI décroissant -> l'index est parcouru à
PROMPT #                         l'envers, déjà trié, et s'arrête après 20 entrées
PROMPT #                         (plus de tri ni de lecture des 12 mois) ;
PROMPT #     3. id_commande    : départage du tri ET colonne lue ensuite pour joindre
PROMPT #                         LIGNES_COMMANDE -> pas besoin de lire la table pour
PROMPT #                         trier ; seul le statut oblige à visiter 20 lignes.
PROMPT #   Bonus attendu : commençant par id_client, il peut remplacer
PROMPT #   IX_COMMANDES_CLIENT (index de la clé étrangère) -> à trancher au gel.
PROMPT ######################################################################
CREATE INDEX shop.ix_commandes_client_date ON shop.commandes (id_client, date_commande, id_commande);
COLUMN segment_name FORMAT A26
SELECT segment_name, ROUND(bytes / 1024 / 1024, 2) AS taille_mo, blocks
  FROM dba_segments WHERE owner = 'SHOP'
   AND segment_name IN ('COMMANDES', 'IX_COMMANDES_CLIENT', 'IX_COMMANDES_CLIENT_DATE')
 ORDER BY segment_name;
SELECT index_name, blevel, leaf_blocks, clustering_factor
  FROM dba_indexes WHERE owner = 'SHOP' AND index_name IN ('IX_COMMANDES_CLIENT', 'IX_COMMANDES_CLIENT_DATE');

PROMPT ===== R1.4 R1_V2 — client 201 (gros client, 945 commandes au total) =====
BEGIN
  shop.mesurer('R1', 'V2_V1+INDEX', q'[
SELECT /* R1_V2 */ c.id_commande, c.date_commande, c.statut,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM (SELECT id_commande, date_commande, statut
          FROM shop.commandes
         WHERE id_client = :id_client
           AND date_commande >= :date_debut
           AND date_commande <  :date_fin
         ORDER BY date_commande DESC, id_commande DESC
         FETCH FIRST 20 ROWS ONLY) c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
 GROUP BY c.id_commande, c.date_commande, c.statut
 ORDER BY c.date_commande DESC, c.id_commande DESC]',
    p_id_client => 201, p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01',
    p_commentaire => 'reecriture + index composite, client 201 (gros client, 945 commandes au total)');
  shop.preparer_plan(q'[
SELECT /* R1_V2 */ c.id_commande, c.date_commande, c.statut,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM (SELECT id_commande, date_commande, statut
          FROM shop.commandes
         WHERE id_client = :id_client
           AND date_commande >= :date_debut
           AND date_commande <  :date_fin
         ORDER BY date_commande DESC, id_commande DESC
         FETCH FIRST 20 ROWS ONLY) c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
 GROUP BY c.id_commande, c.date_commande, c.statut
 ORDER BY c.date_commande DESC, c.id_commande DESC]',
    p_id_client => 201, p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01');
END;
/
@@07p_plan.sql SHOP

PROMPT ===== R1.4 R1_V2 — client 18129 (client typique, mediane = 5 commandes) =====
BEGIN
  shop.mesurer('R1', 'V2_V1+INDEX', q'[
SELECT /* R1_V2 */ c.id_commande, c.date_commande, c.statut,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM (SELECT id_commande, date_commande, statut
          FROM shop.commandes
         WHERE id_client = :id_client
           AND date_commande >= :date_debut
           AND date_commande <  :date_fin
         ORDER BY date_commande DESC, id_commande DESC
         FETCH FIRST 20 ROWS ONLY) c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
 GROUP BY c.id_commande, c.date_commande, c.statut
 ORDER BY c.date_commande DESC, c.id_commande DESC]',
    p_id_client => 18129, p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01',
    p_commentaire => 'reecriture + index composite, client 18129 (client typique, mediane = 5 commandes)');
  shop.preparer_plan(q'[
SELECT /* R1_V2 */ c.id_commande, c.date_commande, c.statut,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM (SELECT id_commande, date_commande, statut
          FROM shop.commandes
         WHERE id_client = :id_client
           AND date_commande >= :date_debut
           AND date_commande <  :date_fin
         ORDER BY date_commande DESC, id_commande DESC
         FETCH FIRST 20 ROWS ONLY) c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
 GROUP BY c.id_commande, c.date_commande, c.statut
 ORDER BY c.date_commande DESC, c.id_commande DESC]',
    p_id_client => 18129, p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01');
END;
/
@@07p_plan.sql SHOP

PROMPT ===== R1.5 Équivalence BASE / V2 =====

PROMPT --- client 201 (gros client, 945 commandes au total)
BEGIN
  shop.verifier_equivalence(q'[
SELECT /* R1_BASE */ c.id_commande, c.date_commande, c.statut,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM shop.commandes c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
 WHERE c.id_client = :id_client
   AND c.date_commande >= :date_debut
   AND c.date_commande <  :date_fin
 GROUP BY c.id_commande, c.date_commande, c.statut
 ORDER BY c.date_commande DESC, c.id_commande DESC
 FETCH FIRST 20 ROWS ONLY]', q'[
SELECT /* R1_V2 */ c.id_commande, c.date_commande, c.statut,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM (SELECT id_commande, date_commande, statut
          FROM shop.commandes
         WHERE id_client = :id_client
           AND date_commande >= :date_debut
           AND date_commande <  :date_fin
         ORDER BY date_commande DESC, id_commande DESC
         FETCH FIRST 20 ROWS ONLY) c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
 GROUP BY c.id_commande, c.date_commande, c.statut
 ORDER BY c.date_commande DESC, c.id_commande DESC]',
    p_id_client => 201, p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01');
END;
/

PROMPT --- client 18129 (client typique, mediane = 5 commandes)
BEGIN
  shop.verifier_equivalence(q'[
SELECT /* R1_BASE */ c.id_commande, c.date_commande, c.statut,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM shop.commandes c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
 WHERE c.id_client = :id_client
   AND c.date_commande >= :date_debut
   AND c.date_commande <  :date_fin
 GROUP BY c.id_commande, c.date_commande, c.statut
 ORDER BY c.date_commande DESC, c.id_commande DESC
 FETCH FIRST 20 ROWS ONLY]', q'[
SELECT /* R1_V2 */ c.id_commande, c.date_commande, c.statut,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM (SELECT id_commande, date_commande, statut
          FROM shop.commandes
         WHERE id_client = :id_client
           AND date_commande >= :date_debut
           AND date_commande <  :date_fin
         ORDER BY date_commande DESC, id_commande DESC
         FETCH FIRST 20 ROWS ONLY) c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
 GROUP BY c.id_commande, c.date_commande, c.statut
 ORDER BY c.date_commande DESC, c.id_commande DESC]',
    p_id_client => 18129, p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01');
END;
/

PROMPT ===== R1.6 Tableau comparatif R1 (médianes, chauffe exclue ; écarts par rapport à BASE) =====
COLUMN version    FORMAT A16
COLUMN parametres FORMAT A50
COLUMN gain_temps_pct    FORMAT S990
COLUMN gain_lectures_pct FORMAT S990
SELECT m.version, m.parametres, m.temps_median_ms, m.lectures_logiques, m.lignes,
       ROUND(100 * (m.temps_median_ms   - b.temps_median_ms)   / b.temps_median_ms)   AS gain_temps_pct,
       ROUND(100 * (m.lectures_logiques - b.lectures_logiques) / b.lectures_logiques) AS gain_lectures_pct
  FROM shop.v_mesures_mediane m
  JOIN shop.v_mesures_mediane b
    ON b.requete = m.requete AND b.version = 'BASE' AND b.parametres = m.parametres
 WHERE m.requete = 'R1'
 ORDER BY m.parametres, m.version;

PROMPT -- Index d'essai supprimé : les mesures de R3 se font sans lui (il ne concerne pas R3)
DROP INDEX shop.ix_commandes_client_date;

PROMPT ######################################################################
PROMPT # R3 — PRODUITS LES PLUS VENDUS (4e trimestre 2025)
PROMPT ######################################################################
PROMPT ===== R3.0 Diagnostic : données d'entrée =====
SELECT n.nb AS commandes_non_annulees, t.nb AS commandes_total,
       ROUND(100 * n.nb / t.nb, 1) AS pct_table
  FROM (SELECT COUNT(*) AS nb FROM shop.commandes
         WHERE statut <> 'ANNULEE'
           AND date_commande >= DATE '2025-10-01' AND date_commande < DATE '2026-01-01') n
 CROSS JOIN (SELECT COUNT(*) AS nb FROM shop.commandes) t;

PROMPT ===== R3.1 R3_BASE — T4 2025 =====
BEGIN
  shop.mesurer('R3', 'BASE', q'[
SELECT /* R3_BASE */ p.id_produit, p.nom, SUM(l.quantite) AS quantite_totale
  FROM shop.commandes c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
  JOIN shop.produits p        ON p.id_produit  = l.id_produit
 WHERE c.statut <> 'ANNULEE'
   AND c.date_commande >= :date_debut
   AND c.date_commande <  :date_fin
 GROUP BY p.id_produit, p.nom
 ORDER BY quantite_totale DESC, p.id_produit
 FETCH FIRST 10 ROWS ONLY]',
    p_date_debut => DATE '2025-10-01', p_date_fin => DATE '2026-01-01',
    p_commentaire => 'reference, T4 2025');
  shop.preparer_plan(q'[
SELECT /* R3_BASE */ p.id_produit, p.nom, SUM(l.quantite) AS quantite_totale
  FROM shop.commandes c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
  JOIN shop.produits p        ON p.id_produit  = l.id_produit
 WHERE c.statut <> 'ANNULEE'
   AND c.date_commande >= :date_debut
   AND c.date_commande <  :date_fin
 GROUP BY p.id_produit, p.nom
 ORDER BY quantite_totale DESC, p.id_produit
 FETCH FIRST 10 ROWS ONLY]',
    p_date_debut => DATE '2025-10-01', p_date_fin => DATE '2026-01-01');
END;
/
@@07p_plan.sql SHOP

PROMPT ######################################################################
PROMPT # R3 ESSAI V1 — RÉÉCRITURE : classer les produits AVANT de joindre PRODUITS
PROMPT #   BASE joint PRODUITS à toutes les lignes de la période (et groupe aussi
PROMPT #   par le nom). V1 agrège les quantités par id_produit sur COMMANDES x
PROMPT #   LIGNES seulement, garde les 10 premiers, puis va chercher 10 noms.
PROMPT #   Seule modification : le texte SQL.
PROMPT ######################################################################

PROMPT ===== R3.2 R3_V1 — T4 2025 =====
BEGIN
  shop.mesurer('R3', 'V1_REECRITURE', q'[
SELECT /* R3_V1 */ p.id_produit, p.nom, t.quantite_totale
  FROM (SELECT l.id_produit, SUM(l.quantite) AS quantite_totale
          FROM shop.commandes c
          JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
         WHERE c.statut <> 'ANNULEE'
           AND c.date_commande >= :date_debut
           AND c.date_commande <  :date_fin
         GROUP BY l.id_produit
         ORDER BY quantite_totale DESC, l.id_produit
         FETCH FIRST 10 ROWS ONLY) t
  JOIN shop.produits p ON p.id_produit = t.id_produit
 ORDER BY t.quantite_totale DESC, p.id_produit]',
    p_date_debut => DATE '2025-10-01', p_date_fin => DATE '2026-01-01',
    p_commentaire => 'reecriture, T4 2025');
  shop.preparer_plan(q'[
SELECT /* R3_V1 */ p.id_produit, p.nom, t.quantite_totale
  FROM (SELECT l.id_produit, SUM(l.quantite) AS quantite_totale
          FROM shop.commandes c
          JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
         WHERE c.statut <> 'ANNULEE'
           AND c.date_commande >= :date_debut
           AND c.date_commande <  :date_fin
         GROUP BY l.id_produit
         ORDER BY quantite_totale DESC, l.id_produit
         FETCH FIRST 10 ROWS ONLY) t
  JOIN shop.produits p ON p.id_produit = t.id_produit
 ORDER BY t.quantite_totale DESC, p.id_produit]',
    p_date_debut => DATE '2025-10-01', p_date_fin => DATE '2026-01-01');
END;
/
@@07p_plan.sql SHOP

PROMPT ===== R3.3 Équivalence BASE / V1 =====

PROMPT --- T4 2025
BEGIN
  shop.verifier_equivalence(q'[
SELECT /* R3_BASE */ p.id_produit, p.nom, SUM(l.quantite) AS quantite_totale
  FROM shop.commandes c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
  JOIN shop.produits p        ON p.id_produit  = l.id_produit
 WHERE c.statut <> 'ANNULEE'
   AND c.date_commande >= :date_debut
   AND c.date_commande <  :date_fin
 GROUP BY p.id_produit, p.nom
 ORDER BY quantite_totale DESC, p.id_produit
 FETCH FIRST 10 ROWS ONLY]', q'[
SELECT /* R3_V1 */ p.id_produit, p.nom, t.quantite_totale
  FROM (SELECT l.id_produit, SUM(l.quantite) AS quantite_totale
          FROM shop.commandes c
          JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
         WHERE c.statut <> 'ANNULEE'
           AND c.date_commande >= :date_debut
           AND c.date_commande <  :date_fin
         GROUP BY l.id_produit
         ORDER BY quantite_totale DESC, l.id_produit
         FETCH FIRST 10 ROWS ONLY) t
  JOIN shop.produits p ON p.id_produit = t.id_produit
 ORDER BY t.quantite_totale DESC, p.id_produit]',
    p_date_debut => DATE '2025-10-01', p_date_fin => DATE '2026-01-01');
END;
/

PROMPT ######################################################################
PROMPT # R3 ESSAI V2 — INDEX IX_COMMANDES_DATE_STATUT sur la version V1
PROMPT #   C'est l'index testé pour R2 (06b, D-22) : mêmes prédicats sur COMMANDES
PROMPT #   (plage de dates, statut <> 'ANNULEE', jointure par id_commande).
PROMPT #   Ordre : date_commande (PLAGE) en tête ; statut ensuite (filtre <>, non
PROMPT #   utilisable pour délimiter le parcours, mais vérifié dans l'index sans lire
PROMPT #   la table) ; id_commande (colonne de jointure) -> index COUVRANT : la table
PROMPT #   COMMANDES n'est plus lue du tout.
PROMPT #   Seule modification : création de l'index.
PROMPT ######################################################################
CREATE INDEX shop.ix_commandes_date_statut ON shop.commandes (date_commande, statut, id_commande);

PROMPT ===== R3.4 R3_V2 — T4 2025 =====
BEGIN
  shop.mesurer('R3', 'V2_V1+INDEX', q'[
SELECT /* R3_V2 */ p.id_produit, p.nom, t.quantite_totale
  FROM (SELECT l.id_produit, SUM(l.quantite) AS quantite_totale
          FROM shop.commandes c
          JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
         WHERE c.statut <> 'ANNULEE'
           AND c.date_commande >= :date_debut
           AND c.date_commande <  :date_fin
         GROUP BY l.id_produit
         ORDER BY quantite_totale DESC, l.id_produit
         FETCH FIRST 10 ROWS ONLY) t
  JOIN shop.produits p ON p.id_produit = t.id_produit
 ORDER BY t.quantite_totale DESC, p.id_produit]',
    p_date_debut => DATE '2025-10-01', p_date_fin => DATE '2026-01-01',
    p_commentaire => 'reecriture + index date/statut, T4 2025');
  shop.preparer_plan(q'[
SELECT /* R3_V2 */ p.id_produit, p.nom, t.quantite_totale
  FROM (SELECT l.id_produit, SUM(l.quantite) AS quantite_totale
          FROM shop.commandes c
          JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
         WHERE c.statut <> 'ANNULEE'
           AND c.date_commande >= :date_debut
           AND c.date_commande <  :date_fin
         GROUP BY l.id_produit
         ORDER BY quantite_totale DESC, l.id_produit
         FETCH FIRST 10 ROWS ONLY) t
  JOIN shop.produits p ON p.id_produit = t.id_produit
 ORDER BY t.quantite_totale DESC, p.id_produit]',
    p_date_debut => DATE '2025-10-01', p_date_fin => DATE '2026-01-01');
END;
/
@@07p_plan.sql SHOP

PROMPT ===== R3.5 Équivalence BASE / V2 =====

PROMPT --- T4 2025
BEGIN
  shop.verifier_equivalence(q'[
SELECT /* R3_BASE */ p.id_produit, p.nom, SUM(l.quantite) AS quantite_totale
  FROM shop.commandes c
  JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
  JOIN shop.produits p        ON p.id_produit  = l.id_produit
 WHERE c.statut <> 'ANNULEE'
   AND c.date_commande >= :date_debut
   AND c.date_commande <  :date_fin
 GROUP BY p.id_produit, p.nom
 ORDER BY quantite_totale DESC, p.id_produit
 FETCH FIRST 10 ROWS ONLY]', q'[
SELECT /* R3_V2 */ p.id_produit, p.nom, t.quantite_totale
  FROM (SELECT l.id_produit, SUM(l.quantite) AS quantite_totale
          FROM shop.commandes c
          JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
         WHERE c.statut <> 'ANNULEE'
           AND c.date_commande >= :date_debut
           AND c.date_commande <  :date_fin
         GROUP BY l.id_produit
         ORDER BY quantite_totale DESC, l.id_produit
         FETCH FIRST 10 ROWS ONLY) t
  JOIN shop.produits p ON p.id_produit = t.id_produit
 ORDER BY t.quantite_totale DESC, p.id_produit]',
    p_date_debut => DATE '2025-10-01', p_date_fin => DATE '2026-01-01');
END;
/

PROMPT ===== R3.6 Tableau comparatif R3 (médianes, chauffe exclue ; écarts par rapport à BASE) =====
COLUMN version    FORMAT A16
COLUMN parametres FORMAT A50
COLUMN gain_temps_pct    FORMAT S990
COLUMN gain_lectures_pct FORMAT S990
SELECT m.version, m.parametres, m.temps_median_ms, m.lectures_logiques, m.lignes,
       ROUND(100 * (m.temps_median_ms   - b.temps_median_ms)   / b.temps_median_ms)   AS gain_temps_pct,
       ROUND(100 * (m.lectures_logiques - b.lectures_logiques) / b.lectures_logiques) AS gain_lectures_pct
  FROM shop.v_mesures_mediane m
  JOIN shop.v_mesures_mediane b
    ON b.requete = m.requete AND b.version = 'BASE' AND b.parametres = m.parametres
 WHERE m.requete = 'R3'
 ORDER BY m.parametres, m.version;

PROMPT -- Index d'essai supprimé : état de départ rétabli (décision au gel des index)
DROP INDEX shop.ix_commandes_date_statut;

PROMPT ######################################################################
PROMPT # CONCLUSION R1 / R3 — chiffres : tableaux R1.6 et R3.6 de CE passage
PROMPT ######################################################################
PROMPT R1 (historique d'un client) :
PROMPT  * V1 (réécriture) réduit déjà nettement temps et lectures ; V2 (index
PROMPT    composite id_client, date_commande, id_commande) élimine presque tous
PROMPT    les accès à la table : c'est le gain le plus fort du projet.
PROMPT  * Décision (gel 06z, D-29) : IX_COMMANDES_CLIENT_DATE RETENU et il
PROMPT    REMPLACE IX_COMMANDES_CLIENT (même tête id_client) -> toujours un seul
PROMPT    index à maintenir à l'insertion d'une commande.
PROMPT R3 (top produits d'un trimestre) :
PROMPT  * V1 seule ne change pas les lectures ; ses écarts de temps restent dans
PROMPT    le bruit de mesure (ils changent de signe d'un passage à l'autre).
PROMPT  * V2 réduit les lectures (parcours d'index au lieu de COMMANDES) pour un
PROMPT    gain de temps faible.
PROMPT  * Décision (gel 06z, D-22, D-29) : IX_COMMANDES_DATE_STATUT NON RETENU :
PROMPT    ce gain modeste, inutile à R2 sur 12 mois, ne compense pas +7 Mo et le
PROMPT    ralentissement de l'insertion des commandes (06b, section 7.2).
PROMPT  * Essai sans gain suffisant documenté (sujet 3.2), comme pour R2.
PROMPT Limites : temps absolus dépendants de la charge de la machine ; seules les
PROMPT comparaisons d'un même passage sont valides ; lectures = indicateur stable.

SPOOL OFF
PROMPT ===== Fin : réapplication des index retenus (gel, 06z) =====
@@06z_index_retenus.sql
