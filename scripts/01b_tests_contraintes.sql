-- =====================================================================
-- 01b_tests_contraintes.sql : preuve que chaque regle du sujet est appliquee
-- Auteur : A (Salma)       Executer en SYS depuis scripts/ (apres 01_schema.sql)
-- Chaque test [REFUSE] doit afficher l'erreur Oracle indiquee. Tout est annule.
-- =====================================================================
SET ECHO OFF LINESIZE 200 PAGESIZE 100 FEEDBACK ON
WHENEVER SQLERROR CONTINUE
ALTER SESSION SET CONTAINER = FREEPDB1;
ALTER SESSION SET CURRENT_SCHEMA = SHOP;
SPOOL ../logs/01b_tests_contraintes.log

PROMPT ===== Jeu minimal valide (annule a la fin) =====
INSERT INTO categories (id_categorie, libelle) VALUES (999901, 'TEST_CAT');
INSERT INTO clients (id_client, nom, prenom, email, region)
  VALUES (999901, 'Test', 'Client', 'test.contraintes@exemple.com', 'Casablanca');
INSERT INTO produits (id_produit, id_categorie, nom, prix_courant)
  VALUES (999901, 999901, 'Produit test', 10);
INSERT INTO produits (id_produit, id_categorie, nom, prix_courant)
  VALUES (999902, 999901, 'Produit test 2', 20);
INSERT INTO commandes (id_commande, id_client, date_commande, statut)
  VALUES (999901, 999901, DATE '2025-01-15', 'EN_ATTENTE');
INSERT INTO lignes_commande (id_commande, id_produit, quantite, prix_unitaire)
  VALUES (999901, 999901, 2, 10);

PROMPT -- [REFUSE] statut inconnu (attendu : ORA-02290, CK_COMMANDES_STATUT)
INSERT INTO commandes (id_commande, id_client, date_commande, statut)
  VALUES (999902, 999901, DATE '2025-01-15', 'PERDUE');

PROMPT -- [REFUSE] date de commande absente (attendu : ORA-01400)
INSERT INTO commandes (id_commande, id_client, date_commande, statut)
  VALUES (999903, 999901, NULL, 'PAYEE');

PROMPT -- [REFUSE] quantite nulle (attendu : ORA-02290, CK_LIGNES_QUANTITE)
INSERT INTO lignes_commande (id_commande, id_produit, quantite, prix_unitaire)
  VALUES (999901, 999902, 0, 20);

PROMPT -- [REFUSE] quantite negative (attendu : ORA-02290, CK_LIGNES_QUANTITE)
INSERT INTO lignes_commande (id_commande, id_produit, quantite, prix_unitaire)
  VALUES (999901, 999902, -3, 20);

PROMPT -- [REFUSE] prix unitaire nul (attendu : ORA-02290, CK_LIGNES_PRIX)
INSERT INTO lignes_commande (id_commande, id_produit, quantite, prix_unitaire)
  VALUES (999901, 999902, 1, 0);

PROMPT -- [REFUSE] prix courant negatif (attendu : ORA-02290, CK_PRODUITS_PRIX)
INSERT INTO produits (id_produit, id_categorie, nom, prix_courant)
  VALUES (999903, 999901, 'Produit gratuit', -5);

PROMPT -- [REFUSE] e-mail deja utilise (attendu : ORA-00001, UQ_CLIENTS_EMAIL)
INSERT INTO clients (id_client, nom, prenom, email, region)
  VALUES (999902, 'Autre', 'Client', 'test.contraintes@exemple.com', 'Rabat');

PROMPT -- [REFUSE] meme produit deux fois dans une commande (attendu : ORA-00001, PK_LIGNES)
INSERT INTO lignes_commande (id_commande, id_produit, quantite, prix_unitaire)
  VALUES (999901, 999901, 1, 10);

PROMPT -- [REFUSE] commande d'un client inexistant (attendu : ORA-02291, FK_COMMANDES_CLIENT)
INSERT INTO commandes (id_commande, id_client, date_commande, statut)
  VALUES (999904, 888888, DATE '2025-01-15', 'PAYEE');

PROMPT -- [REFUSE] suppression d'un client qui a des commandes (attendu : ORA-02292)
DELETE FROM clients WHERE id_client = 999901;

PROMPT -- [ACCEPTE] le prix historique peut differer du prix courant (10 -> 8,50)
INSERT INTO lignes_commande (id_commande, id_produit, quantite, prix_unitaire)
  VALUES (999901, 999902, 1, 8.50);
SELECT l.id_produit, p.prix_courant, l.prix_unitaire
  FROM lignes_commande l JOIN produits p ON p.id_produit = l.id_produit
 WHERE l.id_commande = 999901 ORDER BY l.id_produit;

PROMPT -- [LIMITE] quantite decimale 2,5 : ACCEPTEE SANS ERREUR, arrondie a 3
PROMPT --          NUMBER(6,0) arrondit a l'entier AVANT le controle CK_LIGNES_QUANTITE
UPDATE lignes_commande SET quantite = 2.5
 WHERE id_commande = 999901 AND id_produit = 999902;
SELECT id_produit, quantite AS quantite_stockee
  FROM lignes_commande WHERE id_commande = 999901 AND id_produit = 999902;

PROMPT -- [REFUSE] quantite 0,4 : arrondie a 0, puis refusee (attendu : ORA-02290, CK_LIGNES_QUANTITE)
PROMPT --          le message ne parle pas de decimale : l'arrondi est silencieux
UPDATE lignes_commande SET quantite = 0.4
 WHERE id_commande = 999901 AND id_produit = 999902;

-- Conclusion pour le rapport (partie 1, intégrité) : le type NUMBER(6,0) garantit
-- qu'une quantité stockée est entière, mais il ne REFUSE pas une saisie décimale,
-- il la modifie. Un CHECK (quantite = TRUNC(quantite)) ne servirait à rien sur
-- NUMBER(6,0), car l'arrondi a lieu avant le contrôle. Pour refuser 2,5, il
-- faudrait déclarer la colonne avec décimales, par exemple NUMBER(8,2), plus ce
-- CHECK ; sinon, le contrôle doit se faire dans l'application. Décision : JOURNAL.

PROMPT ===== Nettoyage : tout est annule =====
ROLLBACK;
SELECT COUNT(*) AS lignes_restantes FROM clients WHERE id_client IN (999901, 999902);
SPOOL OFF