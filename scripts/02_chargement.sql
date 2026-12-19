-- =====================================================================
-- 02_chargement.sql : generation reproductible des donnees (graine 42)
-- Auteur : A (Salma)    Executer en SYS depuis scripts/
-- Usage  : @02_chargement.sql 1     (test : 1 % des volumes)
--          @02_chargement.sql 100   (volume final du sujet)
-- Relancable : vide les 5 tables puis recharge. Sans parametre, SQL*Plus le demande.
-- Volumes a 100 % : 20000 clients, 30 categories, 5000 produits,
--                   200000 commandes (2024-2025), ~640000 lignes.
-- Distributions :
--  * Popularite : 80 % des lignes vont aux 20 % premiers produits (ids bas),
--                 le reste aux 80 % autres.
--  * Saisonnalite : poids par mois (pics janvier, juillet, novembre, decembre).
--  * Clients : 1 % de gros clients recoivent 30 % des commandes, le reste suit
--              une loi decroissante (majorite de clients occasionnels).
--  * Statuts : 5 % ANNULEE, le reste selon l'anciennete de la commande.
-- =====================================================================
SET ECHO OFF VERIFY OFF FEEDBACK ON TIMING ON LINESIZE 200 PAGESIZE 100
WHENEVER SQLERROR CONTINUE
ALTER SESSION SET CONTAINER = FREEPDB1;
ALTER SESSION SET CURRENT_SCHEMA = SHOP;
-- Séparateur décimal fixé : sans cela, un nombre converti en texte s'écrit
-- '12,50' sur un poste en français et '12.50' sur un poste en anglais
-- (sommes de contrôle différentes pour des données identiques). Révision B.
ALTER SESSION SET NLS_NUMERIC_CHARACTERS = '.,';
SPOOL ../logs/02_chargement.log

DEFINE pct = &1
DEFINE nb_cat = 30

COLUMN c_cli  NEW_VALUE nb_cli  NOPRINT
COLUMN c_prod NEW_VALUE nb_prod NOPRINT
COLUMN c_cmd  NEW_VALUE nb_cmd  NOPRINT
COLUMN c_big  NEW_VALUE nb_big  NOPRINT
COLUMN c_hot  NEW_VALUE nb_hot  NOPRINT
SELECT ROUND(20000 * &pct / 100)  AS c_cli,
       ROUND(5000 * &pct / 100)   AS c_prod,
       ROUND(200000 * &pct / 100) AS c_cmd,
       GREATEST(1, ROUND(20000 * &pct / 100 * 0.01)) AS c_big,
       ROUND(5000 * &pct / 100 * 0.2) AS c_hot
  FROM dual;
PROMPT Volumes : clients=&nb_cli produits=&nb_prod commandes=&nb_cmd gros_clients=&nb_big produits_populaires=&nb_hot

PROMPT ===== 0. Remise a vide (enfants d'abord) =====
DELETE FROM lignes_commande;
DELETE FROM commandes;
DELETE FROM produits;
DELETE FROM clients;
DELETE FROM categories;
COMMIT;
DROP TABLE IF EXISTS stg_lig PURGE;
DROP TABLE IF EXISTS stg_k PURGE;
DROP TABLE IF EXISTS stg_cmd PURGE;
DROP TABLE IF EXISTS stg_saison PURGE;

PROMPT ===== 1. Categories =====
EXEC DBMS_RANDOM.SEED(42)
INSERT INTO categories (id_categorie, libelle)
SELECT LEVEL, 'Categorie ' || LPAD(LEVEL, 2, '0')
  FROM dual CONNECT BY LEVEL <= &nb_cat;
COMMIT;

PROMPT ===== 2. Produits =====
EXEC DBMS_RANDOM.SEED(42)
INSERT INTO produits (id_produit, id_categorie, nom, prix_courant)
SELECT LEVEL, 1 + FLOOR(DBMS_RANDOM.VALUE(0, &nb_cat)),
       'Produit ' || LPAD(LEVEL, 5, '0'), ROUND(DBMS_RANDOM.VALUE(5, 500), 2)
  FROM dual CONNECT BY LEVEL <= &nb_prod;
COMMIT;

PROMPT ===== 3. Clients =====
EXEC DBMS_RANDOM.SEED(42)
INSERT INTO clients (id_client, nom, prenom, email, telephone, adresse, region, date_inscription)
SELECT LEVEL,
       REGEXP_SUBSTR('Benali,Alaoui,Idrissi,Tazi,Bennani,Chraibi,Fassi,Lahlou,Berrada,Amrani,Zouaoui,El Idrissi',
                     '[^,]+', 1, 1 + FLOOR(DBMS_RANDOM.VALUE(0, 12))),
       REGEXP_SUBSTR('Youssef,Fatima,Mohamed,Salma,Amine,Khadija,Omar,Imane,Hamza,Sara,Karim,Nadia',
                     '[^,]+', 1, 1 + FLOOR(DBMS_RANDOM.VALUE(0, 12))),
       'client' || LPAD(LEVEL, 6, '0') || '@exemple.ma',
       '06' || LPAD(FLOOR(DBMS_RANDOM.VALUE(0, 100000000)), 8, '0'),
       'Rue ' || FLOOR(DBMS_RANDOM.VALUE(1, 200)) || ' Quartier ' || FLOOR(DBMS_RANDOM.VALUE(1, 40)),
       REGEXP_SUBSTR('Casablanca-Settat,Rabat-Sale-Kenitra,Marrakech-Safi,Fes-Meknes,Tanger-Tetouan,Souss-Massa,Oriental,Beni Mellal-Khenifra,Draa-Tafilalet,Guelmim,Laayoune,Dakhla',
                     '[^,]+', 1, 1 + FLOOR(DBMS_RANDOM.VALUE(0, 12))),
       DATE '2022-01-01' + FLOOR(DBMS_RANDOM.VALUE(0, 730))
  FROM dual CONNECT BY LEVEL <= &nb_cli;
COMMIT;

PROMPT ===== 4. Saisonnalite : poids par mois (24 mois) =====
CREATE TABLE stg_saison AS
SELECT mois, jours, poids,
       SUM(poids) OVER (ORDER BY mois) / SUM(poids) OVER ()           AS cum_sup,
       (SUM(poids) OVER (ORDER BY mois) - poids) / SUM(poids) OVER () AS cum_inf
  FROM (SELECT ADD_MONTHS(DATE '2024-01-01', LEVEL - 1) AS mois,
               EXTRACT(DAY FROM LAST_DAY(ADD_MONTHS(DATE '2024-01-01', LEVEL - 1))) AS jours,
               CASE EXTRACT(MONTH FROM ADD_MONTHS(DATE '2024-01-01', LEVEL - 1))
                 WHEN 1 THEN 1.6 WHEN 2 THEN 1.0 WHEN 3 THEN 0.8 WHEN 4 THEN 0.8
                 WHEN 5 THEN 0.9 WHEN 6 THEN 1.0 WHEN 7 THEN 1.7 WHEN 8 THEN 0.9
                 WHEN 9 THEN 0.9 WHEN 10 THEN 0.9 WHEN 11 THEN 1.6 ELSE 2.0 END
               * CASE WHEN LEVEL > 12 THEN 1.2 ELSE 1 END AS poids
          FROM dual CONNECT BY LEVEL <= 24);
SELECT TO_CHAR(mois, 'YYYY-MM') AS mois, poids, ROUND(cum_sup - cum_inf, 4) AS part FROM stg_saison ORDER BY mois;

PROMPT ===== 5. Commandes : tirages aleatoires (table de travail) =====
EXEC DBMS_RANDOM.SEED(42)
CREATE TABLE stg_cmd AS
SELECT LEVEL AS id,
       CASE WHEN DBMS_RANDOM.VALUE < 0.30
            THEN 1 + FLOOR(DBMS_RANDOM.VALUE(0, &nb_big))
            ELSE &nb_big + 1 + FLOOR((&nb_cli - &nb_big) * POWER(DBMS_RANDOM.VALUE, 2))
       END AS id_client,
       DBMS_RANDOM.VALUE AS u_mois, DBMS_RANDOM.VALUE AS u_jour, DBMS_RANDOM.VALUE AS u_sec,
       DBMS_RANDOM.VALUE AS u_annule, DBMS_RANDOM.VALUE AS u_etat
  FROM dual CONNECT BY LEVEL <= &nb_cmd;

PROMPT ===== 6. Commandes : insertion (id croissant avec la date) =====
INSERT INTO commandes (id_commande, id_client, date_commande, statut)
SELECT ROW_NUMBER() OVER (ORDER BY d, id), id_client, d,
       CASE WHEN u_annule < 0.05 THEN 'ANNULEE'
            WHEN d < DATE '2025-12-01' THEN 'LIVREE'
            WHEN d < DATE '2025-12-20' THEN CASE WHEN u_etat < 0.6 THEN 'LIVREE' ELSE 'EXPEDIEE' END
            WHEN d < DATE '2025-12-28' THEN CASE WHEN u_etat < 0.5 THEN 'EXPEDIEE' ELSE 'PAYEE' END
            ELSE CASE WHEN u_etat < 0.5 THEN 'PAYEE' ELSE 'EN_ATTENTE' END
       END
  FROM (SELECT s.id, s.id_client, s.u_annule, s.u_etat,
               sa.mois + FLOOR(s.u_jour * sa.jours) + FLOOR(s.u_sec * 86400) / 86400 AS d
          FROM stg_cmd s
          JOIN stg_saison sa ON s.u_mois >= sa.cum_inf AND s.u_mois < sa.cum_sup);
COMMIT;

PROMPT ===== 7. Lignes : tirage par commande (deterministe : ORA_HASH, graine 42) =====
CREATE TABLE stg_k AS
SELECT id_commande, ORA_HASH(id_commande || ':k', 999999, 42) / 1000000 AS u FROM commandes;

PROMPT ===== 8. Lignes : produits candidats (80 pct sur les 20 pct populaires) =====
CREATE TABLE stg_lig AS
SELECT x.id_commande,
       CASE WHEN x.h1 < 0.80
            THEN 1 + FLOOR(&nb_hot * POWER(x.h2, 1.5))
            ELSE &nb_hot + 1 + FLOOR((&nb_prod - &nb_hot) * x.h3)
       END AS id_produit,
       1 + FLOOR(5 * POWER(x.h4, 2)) AS quantite
  FROM (SELECT k.id_commande,
               ORA_HASH(k.id_commande || ':' || s.seq || ':a', 999999, 42) / 1000000 AS h1,
               ORA_HASH(k.id_commande || ':' || s.seq || ':b', 999999, 42) / 1000000 AS h2,
               ORA_HASH(k.id_commande || ':' || s.seq || ':c', 999999, 42) / 1000000 AS h3,
               ORA_HASH(k.id_commande || ':' || s.seq || ':d', 999999, 42) / 1000000 AS h4
          FROM stg_k k
          JOIN (SELECT LEVEL AS seq FROM dual CONNECT BY LEVEL <= 5) s
            ON s.seq <= CASE WHEN k.u < 0.08 THEN 1 WHEN k.u < 0.25 THEN 2 WHEN k.u < 0.60 THEN 3
                             WHEN k.u < 0.85 THEN 4 ELSE 5 END) x;

PROMPT ===== 9. Lignes : dedoublonnage + prix historique (85 a 105 pct du prix courant) =====
INSERT INTO lignes_commande (id_commande, id_produit, quantite, prix_unitaire)
SELECT g.id_commande, g.id_produit, g.quantite,
       ROUND(p.prix_courant * (0.85 + 0.20 *
             ORA_HASH(g.id_commande || ':' || g.id_produit || ':p', 9999, 42) / 9999), 2)
  FROM (SELECT id_commande, id_produit, SUM(quantite) AS quantite
          FROM stg_lig GROUP BY id_commande, id_produit) g
  JOIN produits p ON p.id_produit = g.id_produit;
COMMIT;

PROMPT ===== 10. Nettoyage des tables de travail =====
DROP TABLE IF EXISTS stg_lig PURGE;
DROP TABLE IF EXISTS stg_k PURGE;
DROP TABLE IF EXISTS stg_cmd PURGE;
DROP TABLE IF EXISTS stg_saison PURGE;

PROMPT ===== 11. Identites : repartir apres le plus grand id charge =====
ALTER TABLE categories MODIFY (id_categorie GENERATED BY DEFAULT ON NULL AS IDENTITY (START WITH LIMIT VALUE));
ALTER TABLE clients    MODIFY (id_client    GENERATED BY DEFAULT ON NULL AS IDENTITY (START WITH LIMIT VALUE));
ALTER TABLE produits   MODIFY (id_produit   GENERATED BY DEFAULT ON NULL AS IDENTITY (START WITH LIMIT VALUE));
ALTER TABLE commandes  MODIFY (id_commande  GENERATED BY DEFAULT ON NULL AS IDENTITY (START WITH LIMIT VALUE));

PROMPT ===== 12. Statistiques de l'optimiseur =====
BEGIN
  DBMS_STATS.GATHER_SCHEMA_STATS(ownname => 'SHOP', cascade => TRUE);
END;
/

PROMPT ===== 13. Controles =====
SELECT 'CATEGORIES' AS tbl, COUNT(*) AS nb FROM categories
UNION ALL SELECT 'CLIENTS', COUNT(*) FROM clients
UNION ALL SELECT 'PRODUITS', COUNT(*) FROM produits
UNION ALL SELECT 'COMMANDES', COUNT(*) FROM commandes
UNION ALL SELECT 'LIGNES_COMMANDE', COUNT(*) FROM lignes_commande;

SELECT statut, COUNT(*) AS nb, ROUND(100 * RATIO_TO_REPORT(COUNT(*)) OVER (), 1) AS pct
  FROM commandes GROUP BY statut ORDER BY nb DESC;

SELECT MIN(date_commande) AS premiere, MAX(date_commande) AS derniere FROM commandes;

SELECT ROUND((SELECT COUNT(*) FROM lignes_commande) / (SELECT COUNT(*) FROM commandes), 2)
       AS lignes_par_commande FROM dual;

SELECT COUNT(*) AS controle_nb_lignes, SUM(quantite * prix_unitaire) AS controle_montant_total
  FROM lignes_commande;

PROMPT -- Sommes de controle (identiques d'une execution a l'autre = donnees reproductibles)
-- Affichage en entier complet (sinon notation scientifique : 4,2800E+13 cache les chiffres)
COLUMN cs_clients   FORMAT 99999999999999999999
COLUMN cs_produits  FORMAT 99999999999999999999
COLUMN cs_commandes FORMAT 99999999999999999999
COLUMN cs_lignes    FORMAT 99999999999999999999
-- Les prix sont convertis avec un format explicite : résultat indépendant de la langue du poste
SELECT (SELECT SUM(ORA_HASH(id_client||':'||nom||':'||email||':'||region||':'||TO_CHAR(date_inscription,'YYYYMMDD'))) FROM clients) AS cs_clients,
       (SELECT SUM(ORA_HASH(id_produit||':'||id_categorie||':'||TO_CHAR(prix_courant,'FM99999990.00'))) FROM produits) AS cs_produits,
       (SELECT SUM(ORA_HASH(id_commande||':'||id_client||':'||TO_CHAR(date_commande,'YYYYMMDDHH24MISS')||':'||statut)) FROM commandes) AS cs_commandes,
       (SELECT SUM(ORA_HASH(id_commande||':'||id_produit||':'||quantite||':'||TO_CHAR(prix_unitaire,'FM99999990.00'))) FROM lignes_commande) AS cs_lignes
  FROM dual;