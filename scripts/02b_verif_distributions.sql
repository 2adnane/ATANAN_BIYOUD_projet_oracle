-- =====================================================================
-- 02b_verif_distributions.sql : preuves des distributions (partie 1.2)
-- Auteur : A (Salma)    Executer en SYS depuis scripts/, apres 02_chargement.sql 100
-- =====================================================================
SET ECHO OFF FEEDBACK ON LINESIZE 200 PAGESIZE 100 NUMWIDTH 12
WHENEVER SQLERROR CONTINUE
ALTER SESSION SET CONTAINER = FREEPDB1;
ALTER SESSION SET CURRENT_SCHEMA = SHOP;
SPOOL ../logs/02b_verif_distributions.log

PROMPT ===== 1. Volumes (attendu : 20000 / 5000 / 200000 / >= 600000) =====
SELECT 'CLIENTS' AS tbl, COUNT(*) AS nb FROM clients
UNION ALL SELECT 'PRODUITS', COUNT(*) FROM produits
UNION ALL SELECT 'COMMANDES', COUNT(*) FROM commandes
UNION ALL SELECT 'LIGNES_COMMANDE', COUNT(*) FROM lignes_commande;

PROMPT ===== 2. Popularite : part des quantites par quintile de produits =====
PROMPT -- quintile 1 = les 20 pct de produits les plus vendus (attendu : environ 80 pct)
WITH q AS (
  SELECT p.id_produit, NVL(SUM(l.quantite), 0) AS qte
    FROM produits p LEFT JOIN lignes_commande l ON l.id_produit = p.id_produit
   GROUP BY p.id_produit),
r AS (
  SELECT id_produit, qte, NTILE(5) OVER (ORDER BY qte DESC, id_produit) AS quintile FROM q)
SELECT quintile, COUNT(*) AS nb_produits, SUM(qte) AS quantite_vendue,
       ROUND(100 * RATIO_TO_REPORT(SUM(qte)) OVER (), 1) AS pct_quantites
  FROM r GROUP BY quintile ORDER BY quintile;

PROMPT ===== 3. Saisonnalite : commandes par mois (pics attendus : janv., juil., nov., dec.) =====
WITH m AS (
  SELECT TRUNC(date_commande, 'MM') AS mois, COUNT(*) AS nb
    FROM commandes GROUP BY TRUNC(date_commande, 'MM'))
SELECT TO_CHAR(mois, 'YYYY-MM') AS mois, nb,
       ROUND(nb / AVG(nb) OVER (), 2) AS ratio_moyenne,
       RPAD('#', GREATEST(1, ROUND(nb / AVG(nb) OVER () * 10)), '#') AS graphique
  FROM m ORDER BY mois;

PROMPT ===== 4. Clients : repartition du nombre de commandes par client =====
WITH c AS (
  SELECT cl.id_client, COUNT(co.id_commande) AS nb
    FROM clients cl LEFT JOIN commandes co ON co.id_client = cl.id_client
   GROUP BY cl.id_client)
SELECT CASE WHEN nb = 0 THEN '0' WHEN nb <= 5 THEN '1-5' WHEN nb <= 20 THEN '6-20'
            WHEN nb <= 100 THEN '21-100' WHEN nb <= 500 THEN '101-500' ELSE '> 500' END AS tranche,
       COUNT(*) AS nb_clients, SUM(nb) AS nb_commandes,
       ROUND(100 * RATIO_TO_REPORT(SUM(nb)) OVER (), 1) AS pct_commandes
  FROM c
 GROUP BY CASE WHEN nb = 0 THEN '0' WHEN nb <= 5 THEN '1-5' WHEN nb <= 20 THEN '6-20'
               WHEN nb <= 100 THEN '21-100' WHEN nb <= 500 THEN '101-500' ELSE '> 500' END
 ORDER BY MIN(nb);

PROMPT -- Les 10 plus gros clients (candidats pour la mesure de R1) et un client typique
SELECT id_client, nb FROM (
  SELECT co.id_client, COUNT(*) AS nb FROM commandes co GROUP BY co.id_client ORDER BY nb DESC)
 FETCH FIRST 10 ROWS ONLY;
SELECT id_client, nb AS commandes_client_median FROM (
  SELECT id_client, nb, NTILE(2) OVER (ORDER BY nb, id_client) AS moitie
    FROM (SELECT co.id_client, COUNT(*) AS nb FROM commandes co GROUP BY co.id_client))
 WHERE moitie = 1 ORDER BY nb DESC, id_client DESC FETCH FIRST 1 ROW ONLY;

PROMPT ===== 5. Statuts (attendu : environ 5 pct ANNULEE) =====
SELECT statut, COUNT(*) AS nb, ROUND(100 * RATIO_TO_REPORT(COUNT(*)) OVER (), 1) AS pct
  FROM commandes GROUP BY statut ORDER BY nb DESC;

PROMPT ===== 6. Autres controles =====
PROMPT -- Lignes par commande (attendu : au moins 3 en moyenne)
SELECT ROUND((SELECT COUNT(*) FROM lignes_commande) / (SELECT COUNT(*) FROM commandes), 2) AS lignes_par_commande FROM dual;
PROMPT -- Periode des commandes (attendu : 2024-01-01 a 2025-12-31)
SELECT MIN(date_commande) AS premiere, MAX(date_commande) AS derniere FROM commandes;
PROMPT -- Prix historique different du prix courant (attendu : presque toutes les lignes)
SELECT ROUND(100 * SUM(CASE WHEN l.prix_unitaire <> p.prix_courant THEN 1 ELSE 0 END) / COUNT(*), 1) AS pct_prix_differents
  FROM lignes_commande l JOIN produits p ON p.id_produit = l.id_produit;
PROMPT -- Lignes orphelines (attendu : 0 et 0)
SELECT (SELECT COUNT(*) FROM lignes_commande l WHERE NOT EXISTS (SELECT 1 FROM commandes c WHERE c.id_commande = l.id_commande)) AS lignes_sans_commande,
       (SELECT COUNT(*) FROM commandes c WHERE NOT EXISTS (SELECT 1 FROM clients cl WHERE cl.id_client = c.id_client)) AS commandes_sans_client
  FROM dual;
SPOOL OFF