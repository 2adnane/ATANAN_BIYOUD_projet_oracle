-- ============================================================================
-- 09_extension_vue_materialisee.sql — Extension facultative 3.4 : vue
--        matérialisée pour le tableau de bord (R2) et stratégie de rafraîchissement
-- Auteur   : B (Adnane BIYOUD)
-- Exécuté  : en SYSDBA dans le conteneur, APRÈS 06b (base reconstruite, outil installé) :
--              echo exit | sqlplus -s / as sysdba @09_extension_vue_materialisee.sql
-- Sortie   : ../logs/09_extension_vue_materialisee.log
-- Hors 99_master : facultatif, et il demande un privilège de plus pour SHOP (D-28).
--
-- Idée : R2 recalcule à chaque affichage des agrégats qui ne changent qu'avec les
-- nouvelles commandes. On les calcule UNE fois par mois et par catégorie dans une
-- vue matérialisée (MV), et le tableau de bord lit ce petit résultat.
-- Hypothèse (à dire dans le rapport) : le tableau de bord demande des MOIS ENTIERS
-- (:date_debut et :date_fin sont des premiers du mois), ce qui est le cas des deux
-- périodes mesurées. Pour une période qui commence en milieu de mois, la MV ne
-- convient pas : il faut la requête R2 (V1).
--
-- Étapes : 1. privilège et création de la MV ; 2. équivalence avec R2 ;
--          3. mesures (V1 de 06b vs MV, mêmes paramètres) ; 4. coût du
--          rafraîchissement ; 5. stratégie de rafraîchissement ; 6. conclusion.
-- ============================================================================
ALTER SESSION SET CONTAINER = FREEPDB1;
SET SERVEROUTPUT ON SIZE UNLIMITED
SET LINESIZE 220 PAGESIZE 100 FEEDBACK ON VERIFY OFF TRIMSPOOL ON
WHENEVER SQLERROR CONTINUE
SPOOL ../logs/09_extension_vue_materialisee.log

PROMPT ===== 0. Remise à l'état de départ (script relançable) =====
DELETE FROM shop.mesures WHERE requete IN ('R2MV', 'REFRESH');
COMMIT;
BEGIN
  DBMS_SCHEDULER.DROP_JOB('SHOP.JOB_RAFRAICHIR_MV_VENTES');
EXCEPTION WHEN OTHERS THEN NULL;
END;
/
BEGIN
  EXECUTE IMMEDIATE 'DROP MATERIALIZED VIEW shop.mv_ventes_mois_categorie';
EXCEPTION WHEN OTHERS THEN
  IF SQLCODE <> -12003 THEN RAISE; END IF;
END;
/

PROMPT ===== 1.1 Privilège nécessaire (exception à D-23, voir D-28) =====
PROMPT -- Pour créer une MV dans le schéma SHOP, son propriétaire doit avoir CREATE TABLE
PROMPT -- (la MV est stockée dans une table qui lui appartient). SHOP n'ayant ni mot de
PROMPT -- passe ni CREATE SESSION, personne ne peut s'en servir pour se connecter.
GRANT CREATE TABLE TO shop;

PROMPT ===== 1.2 Création de la vue matérialisée (rafraîchissement complet, à la demande) =====
CREATE MATERIALIZED VIEW shop.mv_ventes_mois_categorie
  BUILD IMMEDIATE
  REFRESH COMPLETE ON DEMAND
  DISABLE QUERY REWRITE
AS
SELECT TRUNC(c.date_commande, 'MM')      AS mois,
       cat.libelle                       AS categorie,
       SUM(l.quantite * l.prix_unitaire) AS montant,
       COUNT(*)                          AS nb_lignes
  FROM shop.commandes c
  JOIN shop.lignes_commande l ON l.id_commande   = c.id_commande
  JOIN shop.produits p        ON p.id_produit    = l.id_produit
  JOIN shop.categories cat    ON cat.id_categorie = p.id_categorie
 WHERE c.statut <> 'ANNULEE'
 GROUP BY TRUNC(c.date_commande, 'MM'), cat.libelle;

EXEC DBMS_STATS.GATHER_TABLE_STATS('SHOP', 'MV_VENTES_MOIS_CATEGORIE')

PROMPT -- Le reporting lit la MV (aucune donnée personnelle : mois, catégorie, montants)
GRANT SELECT ON shop.mv_ventes_mois_categorie TO role_reporting;

COLUMN mview_name FORMAT A26
SELECT mview_name, refresh_method, refresh_mode, staleness,
       TO_CHAR(last_refresh_date, 'YYYY-MM-DD HH24:MI:SS') AS dernier_rafraichissement
  FROM dba_mviews WHERE owner = 'SHOP';
SELECT (SELECT COUNT(*) FROM shop.mv_ventes_mois_categorie) AS lignes_mv,
       (SELECT ROUND(SUM(bytes) / 1024, 0) FROM dba_segments
         WHERE owner = 'SHOP' AND segment_name = 'MV_VENTES_MOIS_CATEGORIE') AS taille_ko
  FROM dual;
PROMPT -- 24 mois x 30 catégories = 720 lignes au plus, contre 643 662 lignes de commande.

PROMPT ===== 2. Équivalence avec R2 (BASE) sur les deux périodes =====
BEGIN
  FOR p IN (SELECT DATE '2025-06-01' d, DATE '2025-07-01' f FROM dual
            UNION ALL SELECT DATE '2025-01-01', DATE '2026-01-01' FROM dual) LOOP
    DBMS_OUTPUT.PUT_LINE('--- période ' || TO_CHAR(p.d, 'YYYY-MM-DD') || ' -> ' || TO_CHAR(p.f, 'YYYY-MM-DD'));
    shop.verifier_equivalence(q'[
SELECT TRUNC(c.date_commande, 'MM') AS mois, cat.libelle AS categorie,
       SUM(l.quantite * l.prix_unitaire) AS montant
  FROM shop.commandes c
  JOIN shop.lignes_commande l ON l.id_commande  = c.id_commande
  JOIN shop.produits p        ON p.id_produit   = l.id_produit
  JOIN shop.categories cat    ON cat.id_categorie = p.id_categorie
 WHERE c.statut <> 'ANNULEE'
   AND c.date_commande >= :date_debut
   AND c.date_commande <  :date_fin
 GROUP BY TRUNC(c.date_commande, 'MM'), cat.libelle]', q'[
SELECT mois, categorie, montant
  FROM shop.mv_ventes_mois_categorie
 WHERE mois >= :date_debut AND mois < :date_fin]',
      p_date_debut => p.d, p_date_fin => p.f);
  END LOOP;
END;
/

PROMPT ===== 3. Mesures : R2 V1 (version retenue en 06b) contre la MV =====
PROMPT -- Mesurées ici, dans la même session et au même moment, pour être comparables
PROMPT -- (requête 'R2MV' : les mesures de 06b ne sont pas modifiées).
BEGIN
  FOR p IN (SELECT DATE '2025-06-01' d, DATE '2025-07-01' f FROM dual
            UNION ALL SELECT DATE '2025-01-01', DATE '2026-01-01' FROM dual) LOOP
    shop.mesurer('R2MV', 'V1_REECRITURE', q'[
SELECT /* R2MV_V1 */ x.mois, cat.libelle AS categorie, SUM(x.montant) AS montant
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
      p_date_debut => p.d, p_date_fin => p.f, p_commentaire => 'reference pour la MV');
    shop.mesurer('R2MV', 'V3_VUE_MAT', q'[
SELECT /* R2MV_V3 */ mois, categorie, montant
  FROM shop.mv_ventes_mois_categorie
 WHERE mois >= :date_debut AND mois < :date_fin
 ORDER BY mois, categorie]',
      p_date_debut => p.d, p_date_fin => p.f, p_commentaire => 'lecture de la vue materialisee');
  END LOOP;
END;
/
PROMPT -- Plan de la lecture de la MV (12 mois)
BEGIN
  shop.preparer_plan(q'[
SELECT /* R2MV_V3 */ mois, categorie, montant
  FROM shop.mv_ventes_mois_categorie
 WHERE mois >= :date_debut AND mois < :date_fin
 ORDER BY mois, categorie]',
    p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01');
END;
/
@@07p_plan.sql SHOP

PROMPT ===== 4. Coût du rafraîchissement complet (1 chauffe + 3 exécutions) =====
PROMPT -- atomic_refresh => TRUE : les lecteurs voient l'ancien contenu jusqu'au COMMIT
PROMPT -- du rafraîchissement (jamais une MV vide), au prix d'un DELETE + INSERT.
DECLARE
  t0 TIMESTAMP(6); t1 TIMESTAMP(6);
  d  INTERVAL DAY(2) TO SECOND(6);
BEGIN
  FOR r IN 0 .. 3 LOOP
    t0 := SYSTIMESTAMP;
    DBMS_MVIEW.REFRESH('SHOP.MV_VENTES_MOIS_CATEGORIE', method => 'C', atomic_refresh => TRUE);
    t1 := SYSTIMESTAMP;
    d  := t1 - t0;
    INSERT INTO shop.mesures (requete, version, parametres, numero_run, chauffe, temps_ms,
                              buffer_gets, physical_reads, lignes, commentaire)
    VALUES ('REFRESH', 'COMPLET_ATOMIQUE', 'mv_ventes_mois_categorie', r,
            CASE WHEN r = 0 THEN 'O' ELSE 'N' END,
            EXTRACT(MINUTE FROM d) * 60000 + EXTRACT(SECOND FROM d) * 1000,
            NULL, 0, NULL, 'rafraichissement complet');
    COMMIT;
  END LOOP;
END;
/

PROMPT ===== Tableau comparatif (médianes, chauffe exclue) =====
COLUMN requete    FORMAT A8
COLUMN version    FORMAT A18
COLUMN parametres FORMAT A42
SELECT requete, version, parametres, nb_runs, temps_median_ms, lectures_logiques, lignes
  FROM shop.v_mesures_mediane
 WHERE requete IN ('R2MV', 'REFRESH')
 ORDER BY requete, parametres, version;

PROMPT ===== 5. Stratégie de rafraîchissement =====
PROMPT -- Choix : rafraîchissement COMPLET chaque nuit (tâche planifiée ci-dessous, créée
PROMPT -- DÉSACTIVÉE dans ce projet). Le tableau de bord affiche donc les ventes jusqu'à
PROMPT -- la veille : suffisant pour un suivi mensuel des ventes.
PROMPT -- Alternative écartée : FAST REFRESH (ON COMMIT ou à la demande). Il exige des
PROMPT -- journaux de vue matérialisée (MATERIALIZED VIEW LOG) sur COMMANDES,
PROMPT -- LIGNES_COMMANDE, PRODUITS et CATEGORIES : chaque insertion de commande écrirait
PROMPT -- aussi dans ces journaux -> même compromis que l'index (R2, D-22) sur le chemin
PROMPT -- critique de l'application. Le rafraîchissement complet, lui, ne coûte rien
PROMPT -- aux insertions : il se paie une fois par nuit (mesure ci-dessus).
BEGIN
  DBMS_SCHEDULER.CREATE_JOB(
    job_name        => 'SHOP.JOB_RAFRAICHIR_MV_VENTES',
    job_type        => 'PLSQL_BLOCK',
    job_action      => q'[BEGIN DBMS_MVIEW.REFRESH('SHOP.MV_VENTES_MOIS_CATEGORIE', method => 'C', atomic_refresh => TRUE); END;]',
    repeat_interval => 'FREQ=DAILY; BYHOUR=2; BYMINUTE=0',
    enabled         => FALSE,
    comments        => 'Rafraichissement nocturne de la MV du tableau de bord (extension 3.4)');
  DBMS_OUTPUT.PUT_LINE('Tâche planifiée créée (désactivée) : SHOP.JOB_RAFRAICHIR_MV_VENTES, chaque nuit à 2 h');
EXCEPTION WHEN OTHERS THEN
  DBMS_OUTPUT.PUT_LINE('Tâche non créée (' || SQLERRM || ') : la stratégie reste celle décrite ci-dessus.');
END;
/
COLUMN job_name FORMAT A28
COLUMN repeat_interval FORMAT A34
SELECT job_name, enabled, repeat_interval FROM dba_scheduler_jobs WHERE owner = 'SHOP';

PROMPT ===== 6. Conclusion (à reprendre dans le rapport avec les chiffres du tableau) =====
PROMPT -- Gain : la lecture de la MV ne dépend plus du volume des commandes (720 lignes
PROMPT --   au plus) ; le coût est déplacé vers le rafraîchissement nocturne.
PROMPT -- Compromis : fraîcheur (données de la veille), espace (quelques Ko), un privilège
PROMPT --   de plus pour SHOP (CREATE TABLE, D-28), et des mois entiers seulement.

SPOOL OFF
