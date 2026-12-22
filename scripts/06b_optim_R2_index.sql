-- ============================================================================
-- 06b_optim_R2_index.sql — Partie 3 : optimisation de R2 (tableau de bord)
--                          et coût de l'index composite retenu (3.3)
-- Auteur   : B (Adnane BIYOUD)          Relecteur : A (Salma ATANAN)
-- Exécuté  : en SYSDBA dans le conteneur, base chargée (02) et banc de mesure
--            installé (07_mesures_outils.sql SHOP) :
--            echo exit | sqlplus -s / as sysdba @06b_optim_R2_index.sql
-- Sortie   : ../logs/06b_optim_R2_index.log
--
-- R2 — Tableau de bord commercial : montant des ventes par mois et par catégorie
-- sur la période. Commandes ANNULEE exclues. Une ligne par couple (mois,
-- catégorie) ayant des ventes, triée par mois puis par catégorie.
-- Montant d'une ligne = quantite * prix_unitaire (prix historique).
-- Intervalle semi-ouvert : date_commande >= :date_debut AND date_commande < :date_fin
--
-- Paramètres de mesure (notés dans JOURNAL.md et le rapport) :
--   période COURTE : 1 mois  = juin 2025      [2025-06-01, 2025-07-01)  mois "normal"
--   période LONGUE : 12 mois = année 2025     [2025-01-01, 2026-01-01)
-- Méthode : MESURER (1 chauffe + 5 exécutions, médiane), plan ALLSTATS LAST via
-- PREPARER_PLAN + 07p_plan.sql, cache chaud, machine de référence (D-03).
--
-- Étapes :
--   0. Remise à zéro des mesures de R2 (script relançable, médianes non mélangées)
--   1. Référence (BASE) : aucune optimisation
--   2. Diagnostic : statistiques des colonnes filtrées, binds pris en compte
--   3. Essai V1 : réécriture (agrégation avant les jointures)
--   4. Essai V2 : V1 + index composite IX_COMMANDES_DATE_STATUT
--   5. 12 mois : mesure à mémoire de travail fixée (temps instables en mode AUTO)
--   6. Coût de l'index composite : espace, insertion d'un lot de 10 000 commandes
--   7. Conclusion : V1 retenue, index non conservé pour R2 seule (compromis)
-- ============================================================================
ALTER SESSION SET CONTAINER = FREEPDB1;
SET SERVEROUTPUT ON SIZE UNLIMITED
SET LINESIZE 220 PAGESIZE 100 TRIMSPOOL ON FEEDBACK ON VERIFY OFF
SPOOL ../logs/06b_optim_R2_index.log

PROMPT ===== 0. Remise à l'état de départ (script relançable) =====
-- Mesures de R2 effacées (médianes non mélangées) et index de l'essai V2 supprimé :
-- la référence BASE est toujours mesurée SANS l'index composite.
DELETE FROM shop.mesures WHERE requete IN ('R2', 'LOT');
COMMIT;
DROP INDEX IF EXISTS shop.ix_commandes_date_statut;
PROMPT -- Schéma d'ORIGINE pour les références : on retire l'index retenu pour R1
PROMPT -- (06z) et on recrée IX_COMMANDES_CLIENT s'il a été remplacé.
DROP INDEX IF EXISTS shop.ix_commandes_client_date;
BEGIN
  FOR x IN (SELECT 1 FROM dual WHERE NOT EXISTS
             (SELECT 1 FROM dba_indexes WHERE owner = 'SHOP' AND index_name = 'IX_COMMANDES_CLIENT')) LOOP
    EXECUTE IMMEDIATE 'CREATE INDEX shop.ix_commandes_client ON shop.commandes (id_client)';
    DBMS_OUTPUT.PUT_LINE('IX_COMMANDES_CLIENT recréé pour les mesures de référence');
  END LOOP;
END;
/

PROMPT ######################################################################
PROMPT # 1. RÉFÉRENCE (BASE) — avant toute optimisation
PROMPT ######################################################################

PROMPT ===== 1.0 État de départ : statistiques et index existants =====
COLUMN table_name FORMAT A18
COLUMN index_name FORMAT A24
COLUMN colonnes   FORMAT A50
SELECT table_name, num_rows, blocks, TO_CHAR(last_analyzed, 'YYYY-MM-DD HH24:MI') AS stats_du
  FROM dba_tables WHERE owner = 'SHOP'
   AND table_name IN ('CATEGORIES','PRODUITS','COMMANDES','LIGNES_COMMANDE') ORDER BY table_name;
SELECT i.table_name, i.index_name,
       LISTAGG(c.column_name, ', ') WITHIN GROUP (ORDER BY c.column_position) AS colonnes
  FROM dba_indexes i JOIN dba_ind_columns c
    ON c.index_owner = i.owner AND c.index_name = i.index_name
 WHERE i.owner = 'SHOP' AND i.table_name IN ('COMMANDES','LIGNES_COMMANDE','PRODUITS','CATEGORIES')
 GROUP BY i.table_name, i.index_name ORDER BY i.table_name, i.index_name;

PROMPT ===== 1.1 R2_BASE — période courte (1 mois : juin 2025) =====
BEGIN
  shop.mesurer('R2', 'BASE', q'[
SELECT /* R2_BASE */ TRUNC(c.date_commande, 'MM') AS mois,
       cat.libelle AS categorie,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM shop.commandes c
  JOIN shop.lignes_commande l ON l.id_commande  = c.id_commande
  JOIN shop.produits p        ON p.id_produit   = l.id_produit
  JOIN shop.categories cat    ON cat.id_categorie = p.id_categorie
 WHERE c.statut <> 'ANNULEE'
   AND c.date_commande >= :date_debut
   AND c.date_commande <  :date_fin
 GROUP BY TRUNC(c.date_commande, 'MM'), cat.libelle
 ORDER BY mois, categorie]',
    p_date_debut => DATE '2025-06-01', p_date_fin => DATE '2025-07-01',
    p_commentaire => 'reference, periode courte');
  shop.preparer_plan(q'[
SELECT /* R2_BASE */ TRUNC(c.date_commande, 'MM') AS mois,
       cat.libelle AS categorie,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM shop.commandes c
  JOIN shop.lignes_commande l ON l.id_commande  = c.id_commande
  JOIN shop.produits p        ON p.id_produit   = l.id_produit
  JOIN shop.categories cat    ON cat.id_categorie = p.id_categorie
 WHERE c.statut <> 'ANNULEE'
   AND c.date_commande >= :date_debut
   AND c.date_commande <  :date_fin
 GROUP BY TRUNC(c.date_commande, 'MM'), cat.libelle
 ORDER BY mois, categorie]',
    p_date_debut => DATE '2025-06-01', p_date_fin => DATE '2025-07-01');
END;
/
@@07p_plan.sql SHOP

PROMPT ===== 1.2 R2_BASE — période longue (12 mois : 2025) =====
BEGIN
  shop.mesurer('R2', 'BASE', q'[
SELECT /* R2_BASE */ TRUNC(c.date_commande, 'MM') AS mois,
       cat.libelle AS categorie,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM shop.commandes c
  JOIN shop.lignes_commande l ON l.id_commande  = c.id_commande
  JOIN shop.produits p        ON p.id_produit   = l.id_produit
  JOIN shop.categories cat    ON cat.id_categorie = p.id_categorie
 WHERE c.statut <> 'ANNULEE'
   AND c.date_commande >= :date_debut
   AND c.date_commande <  :date_fin
 GROUP BY TRUNC(c.date_commande, 'MM'), cat.libelle
 ORDER BY mois, categorie]',
    p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01',
    p_commentaire => 'reference, periode longue');
  shop.preparer_plan(q'[
SELECT /* R2_BASE */ TRUNC(c.date_commande, 'MM') AS mois,
       cat.libelle AS categorie,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM shop.commandes c
  JOIN shop.lignes_commande l ON l.id_commande  = c.id_commande
  JOIN shop.produits p        ON p.id_produit   = l.id_produit
  JOIN shop.categories cat    ON cat.id_categorie = p.id_categorie
 WHERE c.statut <> 'ANNULEE'
   AND c.date_commande >= :date_debut
   AND c.date_commande <  :date_fin
 GROUP BY TRUNC(c.date_commande, 'MM'), cat.libelle
 ORDER BY mois, categorie]',
    p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01');
END;
/
@@07p_plan.sql SHOP

PROMPT ===== 1.3 Contrôle du résultat (période courte : 1 mois x 30 catégories attendu) =====
VARIABLE date_debut VARCHAR2(10)
VARIABLE date_fin   VARCHAR2(10)
EXEC :date_debut := '2025-06-01'; :date_fin := '2025-07-01';
COLUMN categorie FORMAT A14
SELECT COUNT(*) AS nb_couples_mois_categorie, ROUND(SUM(montant), 2) AS total_ventes
  FROM (SELECT TRUNC(c.date_commande, 'MM') AS mois, cat.libelle AS categorie,
               SUM(l.quantite * l.prix_unitaire) AS montant
          FROM shop.commandes c
          JOIN shop.lignes_commande l ON l.id_commande  = c.id_commande
          JOIN shop.produits p        ON p.id_produit   = l.id_produit
          JOIN shop.categories cat    ON cat.id_categorie = p.id_categorie
         WHERE c.statut <> 'ANNULEE'
           AND c.date_commande >= TO_DATE(:date_debut, 'YYYY-MM-DD')
           AND c.date_commande <  TO_DATE(:date_fin, 'YYYY-MM-DD')
         GROUP BY TRUNC(c.date_commande, 'MM'), cat.libelle);

PROMPT ######################################################################
PROMPT # 2. DIAGNOSTIC — données d'entrée
PROMPT ######################################################################
PROMPT ===== 2.1 Statistiques des colonnes filtrées (COMMANDES) =====
COLUMN column_name FORMAT A16
COLUMN histogram   FORMAT A16
SELECT column_name, num_distinct, num_nulls, histogram, num_buckets,
       TO_CHAR(last_analyzed, 'YYYY-MM-DD HH24:MI') AS stats_du
  FROM dba_tab_col_statistics
 WHERE owner = 'SHOP' AND table_name = 'COMMANDES'
   AND column_name IN ('DATE_COMMANDE','STATUT','ID_CLIENT');
PROMPT -- Lignes réellement filtrées par période (comparer aux E-Rows du plan, ligne COMMANDES)
SELECT 'juin 2025' AS periode, COUNT(*) AS commandes_non_annulees FROM shop.commandes
 WHERE statut <> 'ANNULEE' AND date_commande >= DATE '2025-06-01' AND date_commande < DATE '2025-07-01'
UNION ALL
SELECT 'annee 2025', COUNT(*) FROM shop.commandes
 WHERE statut <> 'ANNULEE' AND date_commande >= DATE '2025-01-01' AND date_commande < DATE '2026-01-01';

PROMPT ######################################################################
PROMPT # 3. ESSAI V1 — RÉÉCRITURE : agréger les lignes AVANT de joindre
PROMPT #    PRODUITS et CATEGORIES (une seule modification : le texte SQL)
PROMPT ######################################################################
-- Hypothèse (plan BASE, 12 mois) : 332 000 lignes sortent de la jointure
-- COMMANDES x LIGNES_COMMANDE et traversent ensuite deux jointures (PRODUITS,
-- CATEGORIES) avant d'être agrégées en 360 lignes.
-- La réécriture agrège d'abord par (mois, produit) : au plus 12 x 5 000 lignes
-- entrent dans les jointures avec PRODUITS et CATEGORIES.
-- Les sommes étant exactes (NUMBER), le résultat doit être identique (vérifié par MINUS).
-- Historique : avec l'outil v1 (sans bind peeking, logs/06b_R2_outil_v1_*.log),
-- V1 semblait gagner 46 % sur 1 mois ; avec l'outil v2 ce gain disparaît (le plan
-- BASE est déjà bon sur 1 mois) et seul le gain sur 12 mois subsiste.

PROMPT ===== 3.1 R2_V1 — période courte (juin 2025) =====
BEGIN
  shop.mesurer('R2', 'V1_REECRITURE', q'[
SELECT /* R2_V1 */ x.mois, cat.libelle AS categorie, SUM(x.montant) AS montant
  FROM (SELECT TRUNC(c.date_commande, 'MM') AS mois, l.id_produit,
               SUM(l.quantite * l.prix_unitaire) AS montant
          FROM shop.commandes c
          JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
         WHERE c.statut <> 'ANNULEE'
           AND c.date_commande >= :date_debut
           AND c.date_commande <  :date_fin
         GROUP BY TRUNC(c.date_commande, 'MM'), l.id_produit) x
  JOIN shop.produits p     ON p.id_produit     = x.id_produit
  JOIN shop.categories cat ON cat.id_categorie = p.id_categorie
 GROUP BY x.mois, cat.libelle
 ORDER BY x.mois, categorie]',
    p_date_debut => DATE '2025-06-01', p_date_fin => DATE '2025-07-01',
    p_commentaire => 'reecriture, periode courte');
  shop.preparer_plan(q'[
SELECT /* R2_V1 */ x.mois, cat.libelle AS categorie, SUM(x.montant) AS montant
  FROM (SELECT TRUNC(c.date_commande, 'MM') AS mois, l.id_produit,
               SUM(l.quantite * l.prix_unitaire) AS montant
          FROM shop.commandes c
          JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
         WHERE c.statut <> 'ANNULEE'
           AND c.date_commande >= :date_debut
           AND c.date_commande <  :date_fin
         GROUP BY TRUNC(c.date_commande, 'MM'), l.id_produit) x
  JOIN shop.produits p     ON p.id_produit     = x.id_produit
  JOIN shop.categories cat ON cat.id_categorie = p.id_categorie
 GROUP BY x.mois, cat.libelle
 ORDER BY x.mois, categorie]',
    p_date_debut => DATE '2025-06-01', p_date_fin => DATE '2025-07-01');
END;
/
@@07p_plan.sql SHOP

PROMPT ===== 3.2 R2_V1 — période longue (2025) =====
BEGIN
  shop.mesurer('R2', 'V1_REECRITURE', q'[
SELECT /* R2_V1 */ x.mois, cat.libelle AS categorie, SUM(x.montant) AS montant
  FROM (SELECT TRUNC(c.date_commande, 'MM') AS mois, l.id_produit,
               SUM(l.quantite * l.prix_unitaire) AS montant
          FROM shop.commandes c
          JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
         WHERE c.statut <> 'ANNULEE'
           AND c.date_commande >= :date_debut
           AND c.date_commande <  :date_fin
         GROUP BY TRUNC(c.date_commande, 'MM'), l.id_produit) x
  JOIN shop.produits p     ON p.id_produit     = x.id_produit
  JOIN shop.categories cat ON cat.id_categorie = p.id_categorie
 GROUP BY x.mois, cat.libelle
 ORDER BY x.mois, categorie]',
    p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01',
    p_commentaire => 'reecriture, periode longue');
  shop.preparer_plan(q'[
SELECT /* R2_V1 */ x.mois, cat.libelle AS categorie, SUM(x.montant) AS montant
  FROM (SELECT TRUNC(c.date_commande, 'MM') AS mois, l.id_produit,
               SUM(l.quantite * l.prix_unitaire) AS montant
          FROM shop.commandes c
          JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
         WHERE c.statut <> 'ANNULEE'
           AND c.date_commande >= :date_debut
           AND c.date_commande <  :date_fin
         GROUP BY TRUNC(c.date_commande, 'MM'), l.id_produit) x
  JOIN shop.produits p     ON p.id_produit     = x.id_produit
  JOIN shop.categories cat ON cat.id_categorie = p.id_categorie
 GROUP BY x.mois, cat.libelle
 ORDER BY x.mois, categorie]',
    p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01');
END;
/
@@07p_plan.sql SHOP

PROMPT ===== 3.3 Équivalence BASE / V1 (deux MINUS croisés, les deux périodes) =====
BEGIN
  DBMS_OUTPUT.PUT_LINE('--- Période courte (juin 2025)');
  shop.verifier_equivalence(q'[
SELECT TRUNC(c.date_commande, 'MM') AS mois, cat.libelle AS categorie, SUM(l.quantite * l.prix_unitaire) AS montant
  FROM shop.commandes c JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
  JOIN shop.produits p ON p.id_produit = l.id_produit JOIN shop.categories cat ON cat.id_categorie = p.id_categorie
 WHERE c.statut <> 'ANNULEE' AND c.date_commande >= :date_debut AND c.date_commande < :date_fin
 GROUP BY TRUNC(c.date_commande, 'MM'), cat.libelle]', q'[
SELECT x.mois, cat.libelle AS categorie, SUM(x.montant) AS montant
  FROM (SELECT TRUNC(c.date_commande, 'MM') AS mois, l.id_produit, SUM(l.quantite * l.prix_unitaire) AS montant
          FROM shop.commandes c JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
         WHERE c.statut <> 'ANNULEE' AND c.date_commande >= :date_debut AND c.date_commande < :date_fin
         GROUP BY TRUNC(c.date_commande, 'MM'), l.id_produit) x
  JOIN shop.produits p ON p.id_produit = x.id_produit JOIN shop.categories cat ON cat.id_categorie = p.id_categorie
 GROUP BY x.mois, cat.libelle]',
    p_date_debut => DATE '2025-06-01', p_date_fin => DATE '2025-07-01');
  DBMS_OUTPUT.PUT_LINE('--- Période longue (2025)');
  shop.verifier_equivalence(q'[
SELECT TRUNC(c.date_commande, 'MM') AS mois, cat.libelle AS categorie, SUM(l.quantite * l.prix_unitaire) AS montant
  FROM shop.commandes c JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
  JOIN shop.produits p ON p.id_produit = l.id_produit JOIN shop.categories cat ON cat.id_categorie = p.id_categorie
 WHERE c.statut <> 'ANNULEE' AND c.date_commande >= :date_debut AND c.date_commande < :date_fin
 GROUP BY TRUNC(c.date_commande, 'MM'), cat.libelle]', q'[
SELECT x.mois, cat.libelle AS categorie, SUM(x.montant) AS montant
  FROM (SELECT TRUNC(c.date_commande, 'MM') AS mois, l.id_produit, SUM(l.quantite * l.prix_unitaire) AS montant
          FROM shop.commandes c JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
         WHERE c.statut <> 'ANNULEE' AND c.date_commande >= :date_debut AND c.date_commande < :date_fin
         GROUP BY TRUNC(c.date_commande, 'MM'), l.id_produit) x
  JOIN shop.produits p ON p.id_produit = x.id_produit JOIN shop.categories cat ON cat.id_categorie = p.id_categorie
 GROUP BY x.mois, cat.libelle]',
    p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01');
END;
/

PROMPT ######################################################################
PROMPT # 4. ESSAI V2 — INDEX COMPOSITE sur la version retenue (V1)
PROMPT #    Une seule modification : création de IX_COMMANDES_DATE_STATUT
PROMPT ######################################################################
-- Décision après l'essai V1 (outil v2) : V1 est conservée (12 mois -30 %,
-- 1 mois neutre). V2 = texte de V1 + l'index ; rien d'autre ne change.
--
-- Constat (plans V1) : COMMANDES est lue en entier (821 blocs, 29 % des lectures)
-- alors qu'un mois n'en garde que 3,6 %.
-- Ordre des colonnes, déduit des prédicats de R2 sur COMMANDES :
--   1. date_commande : prédicat de PLAGE (>= :date_debut AND < :date_fin) -> en tête,
--      il délimite la portion d'index à parcourir ;
--   2. statut        : prédicat de FILTRE (<> 'ANNULEE'), non utilisable pour
--      délimiter la plage (inégalité) mais évalué dans l'index sans aller à la table ;
--   3. id_commande   : colonne de JOINTURE vers LIGNES_COMMANDE.
-- Avec ces 3 colonnes, l'index COUVRE tout ce que R2 lit dans COMMANDES : la
-- table n'est plus visitée (index "couvrant").
-- Attendu : gain de lectures sur 1 mois ; sur 12 mois (52 % de la table), le
-- parcours de la plage d'index reste proche d'un parcours complet -> gain faible.
-- Les statistiques des TABLES ne sont pas recollectées (même état qu'avant) ;
-- l'index reçoit ses propres statistiques à sa création.

PROMPT ===== 4.1 Création de l'index =====
CREATE INDEX shop.ix_commandes_date_statut ON shop.commandes (date_commande, statut, id_commande);
COLUMN segment_name FORMAT A26
SELECT segment_name, segment_type, ROUND(bytes / 1024 / 1024, 2) AS taille_mo, blocks
  FROM dba_segments
 WHERE owner = 'SHOP' AND segment_name IN ('COMMANDES', 'IX_COMMANDES_DATE_STATUT', 'PK_COMMANDES')
 ORDER BY segment_type DESC, segment_name;

PROMPT ===== 4.2 R2_V2 — période courte (juin 2025) =====
BEGIN
  shop.mesurer('R2', 'V2_V1+INDEX', q'[
SELECT /* R2_V2 */ x.mois, cat.libelle AS categorie, SUM(x.montant) AS montant
  FROM (SELECT TRUNC(c.date_commande, 'MM') AS mois, l.id_produit,
               SUM(l.quantite * l.prix_unitaire) AS montant
          FROM shop.commandes c
          JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
         WHERE c.statut <> 'ANNULEE'
           AND c.date_commande >= :date_debut
           AND c.date_commande <  :date_fin
         GROUP BY TRUNC(c.date_commande, 'MM'), l.id_produit) x
  JOIN shop.produits p     ON p.id_produit     = x.id_produit
  JOIN shop.categories cat ON cat.id_categorie = p.id_categorie
 GROUP BY x.mois, cat.libelle
 ORDER BY x.mois, categorie]',
    p_date_debut => DATE '2025-06-01', p_date_fin => DATE '2025-07-01',
    p_commentaire => 'V1 + index composite, periode courte');
  shop.preparer_plan(q'[
SELECT /* R2_V2 */ x.mois, cat.libelle AS categorie, SUM(x.montant) AS montant
  FROM (SELECT TRUNC(c.date_commande, 'MM') AS mois, l.id_produit,
               SUM(l.quantite * l.prix_unitaire) AS montant
          FROM shop.commandes c
          JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
         WHERE c.statut <> 'ANNULEE'
           AND c.date_commande >= :date_debut
           AND c.date_commande <  :date_fin
         GROUP BY TRUNC(c.date_commande, 'MM'), l.id_produit) x
  JOIN shop.produits p     ON p.id_produit     = x.id_produit
  JOIN shop.categories cat ON cat.id_categorie = p.id_categorie
 GROUP BY x.mois, cat.libelle
 ORDER BY x.mois, categorie]',
    p_date_debut => DATE '2025-06-01', p_date_fin => DATE '2025-07-01');
END;
/
@@07p_plan.sql SHOP

PROMPT ===== 4.3 R2_V2 — période longue (2025) =====
BEGIN
  shop.mesurer('R2', 'V2_V1+INDEX', q'[
SELECT /* R2_V2 */ x.mois, cat.libelle AS categorie, SUM(x.montant) AS montant
  FROM (SELECT TRUNC(c.date_commande, 'MM') AS mois, l.id_produit,
               SUM(l.quantite * l.prix_unitaire) AS montant
          FROM shop.commandes c
          JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
         WHERE c.statut <> 'ANNULEE'
           AND c.date_commande >= :date_debut
           AND c.date_commande <  :date_fin
         GROUP BY TRUNC(c.date_commande, 'MM'), l.id_produit) x
  JOIN shop.produits p     ON p.id_produit     = x.id_produit
  JOIN shop.categories cat ON cat.id_categorie = p.id_categorie
 GROUP BY x.mois, cat.libelle
 ORDER BY x.mois, categorie]',
    p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01',
    p_commentaire => 'V1 + index composite, periode longue');
  shop.preparer_plan(q'[
SELECT /* R2_V2 */ x.mois, cat.libelle AS categorie, SUM(x.montant) AS montant
  FROM (SELECT TRUNC(c.date_commande, 'MM') AS mois, l.id_produit,
               SUM(l.quantite * l.prix_unitaire) AS montant
          FROM shop.commandes c
          JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
         WHERE c.statut <> 'ANNULEE'
           AND c.date_commande >= :date_debut
           AND c.date_commande <  :date_fin
         GROUP BY TRUNC(c.date_commande, 'MM'), l.id_produit) x
  JOIN shop.produits p     ON p.id_produit     = x.id_produit
  JOIN shop.categories cat ON cat.id_categorie = p.id_categorie
 GROUP BY x.mois, cat.libelle
 ORDER BY x.mois, categorie]',
    p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01');
END;
/
@@07p_plan.sql SHOP

PROMPT ===== 4.4 Équivalence BASE / V2 (deux MINUS croisés, les deux périodes) =====
BEGIN
  DBMS_OUTPUT.PUT_LINE('--- Période courte (juin 2025)');
  shop.verifier_equivalence(q'[
SELECT TRUNC(c.date_commande, 'MM') AS mois, cat.libelle AS categorie, SUM(l.quantite * l.prix_unitaire) AS montant
  FROM shop.commandes c JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
  JOIN shop.produits p ON p.id_produit = l.id_produit JOIN shop.categories cat ON cat.id_categorie = p.id_categorie
 WHERE c.statut <> 'ANNULEE' AND c.date_commande >= :date_debut AND c.date_commande < :date_fin
 GROUP BY TRUNC(c.date_commande, 'MM'), cat.libelle]', q'[
SELECT /* R2_V2 */ x.mois, cat.libelle AS categorie, SUM(x.montant) AS montant
  FROM (SELECT TRUNC(c.date_commande, 'MM') AS mois, l.id_produit, SUM(l.quantite * l.prix_unitaire) AS montant
          FROM shop.commandes c JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
         WHERE c.statut <> 'ANNULEE' AND c.date_commande >= :date_debut AND c.date_commande < :date_fin
         GROUP BY TRUNC(c.date_commande, 'MM'), l.id_produit) x
  JOIN shop.produits p ON p.id_produit = x.id_produit JOIN shop.categories cat ON cat.id_categorie = p.id_categorie
 GROUP BY x.mois, cat.libelle]',
    p_date_debut => DATE '2025-06-01', p_date_fin => DATE '2025-07-01');
  DBMS_OUTPUT.PUT_LINE('--- Période longue (2025)');
  shop.verifier_equivalence(q'[
SELECT TRUNC(c.date_commande, 'MM') AS mois, cat.libelle AS categorie, SUM(l.quantite * l.prix_unitaire) AS montant
  FROM shop.commandes c JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
  JOIN shop.produits p ON p.id_produit = l.id_produit JOIN shop.categories cat ON cat.id_categorie = p.id_categorie
 WHERE c.statut <> 'ANNULEE' AND c.date_commande >= :date_debut AND c.date_commande < :date_fin
 GROUP BY TRUNC(c.date_commande, 'MM'), cat.libelle]', q'[
SELECT /* R2_V2 */ x.mois, cat.libelle AS categorie, SUM(x.montant) AS montant
  FROM (SELECT TRUNC(c.date_commande, 'MM') AS mois, l.id_produit, SUM(l.quantite * l.prix_unitaire) AS montant
          FROM shop.commandes c JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
         WHERE c.statut <> 'ANNULEE' AND c.date_commande >= :date_debut AND c.date_commande < :date_fin
         GROUP BY TRUNC(c.date_commande, 'MM'), l.id_produit) x
  JOIN shop.produits p ON p.id_produit = x.id_produit JOIN shop.categories cat ON cat.id_categorie = p.id_categorie
 GROUP BY x.mois, cat.libelle]',
    p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01');
END;
/

PROMPT ######################################################################
PROMPT # 5. 12 MOIS : MÉMOIRE DE TRAVAIL VARIABLE -> MESURE À MÉMOIRE FIXÉE
PROMPT ######################################################################
-- Constat (sections 1 à 4) : sur 12 mois, la jointure COMMANDES x LIGNES_COMMANDE
-- demande environ 42 Mo. En mode automatique (workarea_size_policy = AUTO,
-- pga_aggregate_target = 512 Mo), Oracle lui accorde tantôt assez de mémoire
-- (tout en mémoire, ~0,4 s), tantôt 16 à 21 Mo seulement (débordement sur TEMP,
-- 2 à 4 s). Le temps médian de 5 exécutions dépend alors du nombre d'exécutions
-- qui débordent : il ne permet pas de comparer les versions.
-- Correction : mêmes mesures sur 12 mois avec une mémoire de travail FIXÉE pour
-- la session (mode MANUAL, 128 Mo pour les hachages et les tris), identique pour
-- les trois versions. Une seule condition change par rapport aux sections 1 à 4 :
-- la politique de mémoire. On vérifie que les plans ne changent pas (plan hash).

PROMPT ===== 5.1 Preuve : temps et lectures physiques de chaque exécution (12 mois, mode AUTO) =====
COLUMN version FORMAT A14
SELECT version, numero_run, chauffe, temps_ms, buffer_gets, physical_reads,
       CASE WHEN physical_reads > 0 THEN 'débordement TEMP' ELSE 'en mémoire' END AS memoire
  FROM shop.mesures
 WHERE requete = 'R2' AND parametres LIKE 'date_debut=2025-01-01%'
 ORDER BY version, numero_run;

PROMPT ===== 5.2 Mesures 12 mois avec mémoire de travail fixée (MANUAL, 128 Mo) =====
ALTER SESSION SET workarea_size_policy = MANUAL;
ALTER SESSION SET hash_area_size = 134217728;
ALTER SESSION SET sort_area_size = 134217728;
BEGIN
  shop.mesurer('R2', 'BASE_MEM128', q'[
SELECT /* R2_BASE */ TRUNC(c.date_commande, 'MM') AS mois,
       cat.libelle AS categorie,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM shop.commandes c
  JOIN shop.lignes_commande l ON l.id_commande  = c.id_commande
  JOIN shop.produits p        ON p.id_produit   = l.id_produit
  JOIN shop.categories cat    ON cat.id_categorie = p.id_categorie
 WHERE c.statut <> 'ANNULEE'
   AND c.date_commande >= :date_debut
   AND c.date_commande <  :date_fin
 GROUP BY TRUNC(c.date_commande, 'MM'), cat.libelle
 ORDER BY mois, categorie]',
    p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01',
    p_commentaire => 'reference, 12 mois, memoire fixee 128 Mo');
  shop.mesurer('R2', 'V1_MEM128', q'[
SELECT /* R2_V1 */ x.mois, cat.libelle AS categorie, SUM(x.montant) AS montant
  FROM (SELECT TRUNC(c.date_commande, 'MM') AS mois, l.id_produit,
               SUM(l.quantite * l.prix_unitaire) AS montant
          FROM shop.commandes c
          JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
         WHERE c.statut <> 'ANNULEE'
           AND c.date_commande >= :date_debut
           AND c.date_commande <  :date_fin
         GROUP BY TRUNC(c.date_commande, 'MM'), l.id_produit) x
  JOIN shop.produits p     ON p.id_produit     = x.id_produit
  JOIN shop.categories cat ON cat.id_categorie = p.id_categorie
 GROUP BY x.mois, cat.libelle
 ORDER BY x.mois, categorie]',
    p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01',
    p_commentaire => 'reecriture, 12 mois, memoire fixee 128 Mo');
  shop.mesurer('R2', 'V2_MEM128', q'[
SELECT /* R2_V2 */ x.mois, cat.libelle AS categorie, SUM(x.montant) AS montant
  FROM (SELECT TRUNC(c.date_commande, 'MM') AS mois, l.id_produit,
               SUM(l.quantite * l.prix_unitaire) AS montant
          FROM shop.commandes c
          JOIN shop.lignes_commande l ON l.id_commande = c.id_commande
         WHERE c.statut <> 'ANNULEE'
           AND c.date_commande >= :date_debut
           AND c.date_commande <  :date_fin
         GROUP BY TRUNC(c.date_commande, 'MM'), l.id_produit) x
  JOIN shop.produits p     ON p.id_produit     = x.id_produit
  JOIN shop.categories cat ON cat.id_categorie = p.id_categorie
 GROUP BY x.mois, cat.libelle
 ORDER BY x.mois, categorie]',
    p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01',
    p_commentaire => 'V1 + index, 12 mois, memoire fixee 128 Mo');
END;
/

PROMPT ===== 5.3 Plans en mémoire fixée (vérifier : même plan hash, aucun Used-Tmp) =====
PROMPT -- BASE
EXEC shop.preparer_plan(q'[SELECT /* R2_BASE */ TRUNC(c.date_commande, 'MM') AS mois, cat.libelle AS categorie, SUM(l.quantite * l.prix_unitaire) AS montant FROM shop.commandes c JOIN shop.lignes_commande l ON l.id_commande = c.id_commande JOIN shop.produits p ON p.id_produit = l.id_produit JOIN shop.categories cat ON cat.id_categorie = p.id_categorie WHERE c.statut <> 'ANNULEE' AND c.date_commande >= :date_debut AND c.date_commande < :date_fin GROUP BY TRUNC(c.date_commande, 'MM'), cat.libelle ORDER BY mois, categorie /* mem128 */]', p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01')
@@07p_plan.sql SHOP
PROMPT -- V1
EXEC shop.preparer_plan(q'[SELECT /* R2_V1 */ x.mois, cat.libelle AS categorie, SUM(x.montant) AS montant FROM (SELECT TRUNC(c.date_commande, 'MM') AS mois, l.id_produit, SUM(l.quantite * l.prix_unitaire) AS montant FROM shop.commandes c JOIN shop.lignes_commande l ON l.id_commande = c.id_commande WHERE c.statut <> 'ANNULEE' AND c.date_commande >= :date_debut AND c.date_commande < :date_fin GROUP BY TRUNC(c.date_commande, 'MM'), l.id_produit) x JOIN shop.produits p ON p.id_produit = x.id_produit JOIN shop.categories cat ON cat.id_categorie = p.id_categorie GROUP BY x.mois, cat.libelle ORDER BY x.mois, categorie /* mem128 */]', p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01')
@@07p_plan.sql SHOP

PROMPT ===== 5.4 Détail des exécutions en mémoire fixée (attendu : aucune lecture physique) =====
SELECT version, numero_run, chauffe, temps_ms, buffer_gets, physical_reads
  FROM shop.mesures
 WHERE requete = 'R2' AND version LIKE '%MEM128'
 ORDER BY version, numero_run;

PROMPT -- Retour au mode de mémoire automatique (configuration normale)
ALTER SESSION SET workarea_size_policy = AUTO;

PROMPT ######################################################################
PROMPT # 6. COÛT DE L'INDEX COMPOSITE (partie 3.3) : espace et écriture
PROMPT ######################################################################
-- Le lot : 10 000 COMMANDES insérées en une seule instruction (ensembliste), avec
-- des dates croissantes en janvier 2026, comme l'activité réelle (les nouvelles
-- commandes arrivent avec la date du jour -> insertion en bout d'index).
-- Le lot porte sur COMMANDES car c'est la table de l'index mesuré : chaque ligne
-- insérée oblige Oracle à maintenir IX_COMMANDES_DATE_STATUT.
-- Méthode : 1 exécution de chauffe + 5 mesurées, ROLLBACK après chaque lot
-- (la table reste identique d'une exécution à l'autre), médiane.
-- Mesures : temps, lectures logiques, volume de redo généré (journalisation).
-- Ordre imposé (D-10) : coût de l'index mesuré AVANT toute politique d'audit
-- sur les insertions (sinon l'audit fausserait le temps d'insertion).
-- Procédure réutilisable par A pour le coût de l'audit (même lot) :
--   EXEC shop.mesurer_lot('AVEC_AUDIT', 'politique d''audit active')

PROMPT ===== 6.0 Procédure de mesure du lot (SHOP.MESURER_LOT) =====
CREATE OR REPLACE PROCEDURE shop.mesurer_lot (
  p_version     IN VARCHAR2,
  p_commentaire IN VARCHAR2 DEFAULT NULL,
  p_nb_lignes   IN PLS_INTEGER DEFAULT 10000,
  p_nb_runs     IN PLS_INTEGER DEFAULT 5
) AS
  t0 TIMESTAMP(6); t1 TIMESTAMP(6);
  d  INTERVAL DAY(2) TO SECOND(6);
  lr0 NUMBER; lr1 NUMBER; rd0 NUMBER; rd1 NUMBER;
  v_med NUMBER; v_redo NUMBER;
  FUNCTION stat(p_nom VARCHAR2) RETURN NUMBER IS
    v NUMBER;
  BEGIN
    SELECT m.value INTO v FROM v$mystat m JOIN v$statname s ON s.statistic# = m.statistic#
     WHERE s.name = p_nom;
    RETURN v;
  END;
BEGIN
  FOR r IN 0 .. p_nb_runs LOOP
    lr0 := stat('session logical reads');
    rd0 := stat('redo size');
    t0  := SYSTIMESTAMP;
    INSERT INTO commandes (id_client, date_commande, statut)
    SELECT 1 + MOD(LEVEL * 7919, 20000),
           DATE '2026-01-01' + (LEVEL - 1) * 31 / p_nb_lignes,
           'EN_ATTENTE'
      FROM dual CONNECT BY LEVEL <= p_nb_lignes;
    t1  := SYSTIMESTAMP;
    lr1 := stat('session logical reads');
    rd1 := stat('redo size');
    ROLLBACK;
    d := t1 - t0;
    INSERT INTO mesures (requete, version, parametres, numero_run, chauffe,
                         temps_ms, buffer_gets, physical_reads, lignes, commentaire)
    VALUES ('LOT', p_version, 'commandes=' || p_nb_lignes, r,
            CASE WHEN r = 0 THEN 'O' ELSE 'N' END,
            EXTRACT(HOUR FROM d) * 3600000 + EXTRACT(MINUTE FROM d) * 60000
              + EXTRACT(SECOND FROM d) * 1000,
            lr1 - lr0, 0, p_nb_lignes,
            SUBSTR('redo_octets=' || (rd1 - rd0) || ' ' || p_commentaire, 1, 200));
    COMMIT;
  END LOOP;
  SELECT temps_median_ms INTO v_med FROM v_mesures_mediane
   WHERE requete = 'LOT' AND version = p_version;
  SELECT MEDIAN(TO_NUMBER(REGEXP_SUBSTR(commentaire, 'redo_octets=([0-9]+)', 1, 1, NULL, 1)))
    INTO v_redo FROM mesures
   WHERE requete = 'LOT' AND version = p_version AND chauffe = 'N';
  DBMS_OUTPUT.PUT_LINE('LOT / ' || p_version || ' : médiane ' || v_med || ' ms, redo médian '
                       || ROUND(v_redo / 1024 / 1024, 2) || ' Mo');
END mesurer_lot;
/
SHOW ERRORS PROCEDURE shop.mesurer_lot
DELETE FROM shop.mesures WHERE requete = 'LOT';
COMMIT;

PROMPT ===== 6.1 Espace occupé (index présent) =====
COLUMN segment_name FORMAT A26
SELECT segment_name, segment_type, ROUND(bytes / 1024 / 1024, 2) AS taille_mo, blocks
  FROM dba_segments
 WHERE owner = 'SHOP' AND segment_name IN ('COMMANDES', 'IX_COMMANDES_DATE_STATUT', 'PK_COMMANDES', 'IX_COMMANDES_CLIENT')
 ORDER BY segment_type DESC, segment_name;
COLUMN index_name FORMAT A26
SELECT index_name, blevel, leaf_blocks, distinct_keys, clustering_factor
  FROM dba_indexes WHERE owner = 'SHOP' AND table_name = 'COMMANDES' ORDER BY index_name;

PROMPT ===== 6.2 Lot de 10 000 commandes AVEC l'index =====
EXEC shop.mesurer_lot('AVEC_INDEX', 'IX_COMMANDES_DATE_STATUT present')

PROMPT ===== 6.3 Lot de 10 000 commandes SANS l'index (seule modification) =====
DROP INDEX shop.ix_commandes_date_statut;
EXEC shop.mesurer_lot('SANS_INDEX', 'IX_COMMANDES_DATE_STATUT supprime')

PROMPT ===== 6.4 Comparaison =====
COLUMN commentaire FORMAT A50
SELECT version, nb_runs, temps_median_ms, temps_min_ms, temps_max_ms, lectures_logiques
  FROM shop.v_mesures_mediane WHERE requete = 'LOT' ORDER BY version;
SELECT version,
       ROUND(MEDIAN(TO_NUMBER(REGEXP_SUBSTR(commentaire, 'redo_octets=([0-9]+)', 1, 1, NULL, 1))) / 1024 / 1024, 2) AS redo_median_mo
  FROM shop.mesures WHERE requete = 'LOT' AND chauffe = 'N' GROUP BY version ORDER BY version;
PROMPT -- Contrôle : le lot a bien été annulé (attendu : 200000)
SELECT COUNT(*) AS nb_commandes FROM shop.commandes;

PROMPT ===== 6.5 État final : index NON conservé pour R2 (voir conclusion) =====
-- L'index reste supprimé : la référence de R3 (A) doit être mesurée sans lui.
-- Décision finale prise avec A au gel des index (R3 a les mêmes prédicats que R2).

PROMPT ######################################################################
PROMPT # 7. CONCLUSION R2 — chiffres calculés sur les mesures de CE passage
PROMPT ######################################################################
PROMPT ===== 7.1 Écarts par rapport à la référence (même période, même mode mémoire) =====
COLUMN version    FORMAT A16
COLUMN periode    FORMAT A8
COLUMN memoire    FORMAT A8
COLUMN gain_temps_pct    FORMAT S990
COLUMN gain_lectures_pct FORMAT S990
WITH m AS (
  SELECT version, parametres, temps_median_ms, lectures_logiques,
         CASE WHEN parametres LIKE 'date_debut=2025-06-01%' THEN '1 mois' ELSE '12 mois' END AS periode,
         CASE WHEN version LIKE '%MEM128' THEN 'fixe' ELSE 'auto' END AS memoire,
         CASE WHEN version LIKE 'BASE%' THEN 'BASE'
              WHEN version LIKE 'V1%'   THEN 'V1'
              ELSE 'V2' END AS essai
    FROM shop.v_mesures_mediane WHERE requete = 'R2')
SELECT m.version, m.periode, m.memoire, m.temps_median_ms, m.lectures_logiques,
       ROUND(100 * (m.temps_median_ms   - b.temps_median_ms)   / b.temps_median_ms)   AS gain_temps_pct,
       ROUND(100 * (m.lectures_logiques - b.lectures_logiques) / b.lectures_logiques) AS gain_lectures_pct
  FROM m JOIN m b
    ON b.essai = 'BASE' AND b.periode = m.periode AND b.memoire = m.memoire
 ORDER BY m.periode DESC, m.memoire, m.essai;

PROMPT ===== 7.2 Coût de l'index à l'insertion (lot de 10 000 commandes) =====
COLUMN surcout_temps_pct FORMAT S990
SELECT a.temps_median_ms AS avec_index_ms, s.temps_median_ms AS sans_index_ms,
       ROUND(100 * (a.temps_median_ms - s.temps_median_ms) / s.temps_median_ms) AS surcout_temps_pct
  FROM shop.v_mesures_mediane a JOIN shop.v_mesures_mediane s
    ON s.requete = 'LOT' AND s.version = 'SANS_INDEX'
 WHERE a.requete = 'LOT' AND a.version = 'AVEC_INDEX';

PROMPT ===== 7.3 Lecture des résultats =====
PROMPT Retenu   : V1 (réécriture : agrégation par mois et produit AVANT les jointures).
PROMPT            Lectures identiques à BASE : le gain vient du calcul (moins de lignes à
PROMPT            joindre et à regrouper), visible sur 12 mois à mémoire fixée (7.1).
PROMPT            Sur 1 mois, les écarts de temps restent dans le bruit de mesure.
PROMPT Index    : IX_COMMANDES_DATE_STATUT réduit les lectures sur 1 mois seulement
PROMPT            (parcours d'index au lieu de la table) ; inutilisé sur 12 mois (52 % de la
PROMPT            table : parcours complet moins coûteux). Il coûte +7 Mo et ralentit
PROMPT            l'insertion des commandes (7.2), chemin critique de l'application :
PROMPT            non conservé (D-22, D-29).
PROMPT Limites  : en mémoire AUTO, la jointure COMMANDES x LIGNES (42 Mo) déborde sur TEMP
PROMPT            selon la mémoire accordée -> temps 12 mois très variables ; la comparaison
PROMPT            se fait donc à mémoire fixée (128 Mo). Les temps absolus dépendent de la
PROMPT            charge de la machine : seules les comparaisons d'un même passage sont valides.
PROMPT            Les lectures logiques sont l'indicateur stable.
PROMPT Méthode  : outil v1 sans bind peeking (E-Rows = 400 par défaut) détecté et corrigé (v2).
PROMPT ===== Tableau comparatif R2 (médianes, chauffe exclue) =====
COLUMN requete    FORMAT A6
COLUMN version    FORMAT A14
COLUMN parametres FORMAT A42
SELECT requete, version, parametres, nb_runs, temps_median_ms, temps_min_ms, temps_max_ms,
       lectures_logiques, lectures_physiques_max, lignes
  FROM shop.v_mesures_mediane WHERE requete = 'R2' ORDER BY parametres, version;

SPOOL OFF
PROMPT ===== Fin : réapplication des index retenus (gel, 06z) =====
@@06z_index_retenus.sql
PROMPT Sortie enregistrée dans logs/06b_optim_R2_index.log
