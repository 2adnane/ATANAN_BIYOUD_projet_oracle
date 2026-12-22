-- ============================================================================
-- 90_demo_soutenance.sql — Démonstration en direct pour la soutenance (≈ 3 min)
-- Auteur   : B (Adnane BIYOUD)
-- Exécuté  : en SYSDBA, en mode INTERACTIF (sans "echo exit |" : le script
--            attend Entrée entre les étapes) :
--   docker exec -it oracle-shop bash -c "cd /projet/scripts && sqlplus -s / as sysdba @90_demo_soutenance.sql"
-- Prérequis: dans cet ordre (99_master efface les mesures en recréant SHOP) :
--            99_master -> 06b -> 06a -> 04 -> 05c ; sinon les étapes 4 à 6
--            affichent seulement les lignes disponibles.
-- Ne modifie rien : lectures, tentatives refusées, et procédures sans effet.
-- ============================================================================
ALTER SESSION SET CONTAINER = FREEPDB1;
@@secrets.sql
SET SERVEROUTPUT ON SIZE UNLIMITED
SET LINESIZE 160 PAGESIZE 60 FEEDBACK OFF VERIFY OFF HEADING ON
-- SQL_TEXT de l'audit est un CLOB : SQL*Plus n'en affiche que 80 caractères par défaut
SET LONG 4000 LONGCHUNKSIZE 4000
WHENEVER SQLERROR CONTINUE
ALTER SESSION SET NLS_NUMERIC_CHARACTERS = '.,';

PROMPT
PROMPT ################################################################
PROMPT #  1. UNE BASE REPRODUCTIBLE : mêmes données sur toute machine  #
PROMPT ################################################################
PROMPT -- 99_master reconstruit tout en ~3 min ; ces sommes de contrôle
PROMPT -- sont identiques à chaque reconstruction et sur le PC de Salma.
COLUMN controle FORMAT A14
COLUMN obtenu   FORMAT 99999999999999999999
COLUMN verdict  FORMAT A7
SELECT 'NB_LIGNES' controle, COUNT(*) obtenu,
       CASE WHEN COUNT(*) = 643662 THEN 'OK' ELSE 'ECART' END verdict
  FROM shop.lignes_commande
UNION ALL
SELECT 'CS_COMMANDES',
       SUM(ORA_HASH(id_commande||':'||id_client||':'||TO_CHAR(date_commande,'YYYYMMDDHH24MISS')||':'||statut)),
       CASE WHEN SUM(ORA_HASH(id_commande||':'||id_client||':'||TO_CHAR(date_commande,'YYYYMMDDHH24MISS')||':'||statut))
                 = 429123812069304 THEN 'OK' ELSE 'ECART' END
  FROM shop.commandes;
PAUSE  [Entrée] -> 2. Moindre privilège

PROMPT
PROMPT ################################################################
PROMPT #  2. MOINDRE PRIVILÈGE : chaque rôle fait son métier, rien de plus
PROMPT ################################################################
CONNECT usr_reporting/"&pwd_reporting"@//localhost:1521/FREEPDB1
PROMPT -- USR_REPORTING [AUTORISÉ] : lire la vue des ventes
SELECT COUNT(*) AS lignes_de_ventes FROM shop.v_ventes_detail;
PROMPT -- USR_REPORTING [REFUSÉ] : lire la table CLIENTS (données personnelles)
SELECT email, telephone FROM shop.clients FETCH FIRST 1 ROW ONLY;
CONNECT usr_operateur/"&pwd_operateur"@//localhost:1521/FREEPDB1
PROMPT -- USR_OPERATEUR [REFUSÉ] : modifier un prix
UPDATE shop.produits SET prix_courant = 1 WHERE id_produit = 1;
CONNECT / AS SYSDBA
ALTER SESSION SET CONTAINER = FREEPDB1;
SET SERVEROUTPUT ON SIZE UNLIMITED
PAUSE  [Entrée] -> 3. Injection SQL

PROMPT
PROMPT ################################################################
PROMPT #  3. INJECTION SQL : la même saisie, deux versions de la procédure
PROMPT ################################################################
DECLARE
  PROCEDURE tester(p_version VARCHAR2, p_nom VARCHAR2) IS
    rc SYS_REFCURSOR;
    v_id NUMBER; v_n VARCHAR2(200); v_p VARCHAR2(200); v_r VARCHAR2(200);
    n NUMBER := 0;
  BEGIN
    IF p_version = 'VULNERABLE' THEN shop.rechercher_clients_vuln(p_nom, rc);
    ELSE                             shop.rechercher_clients(p_nom, rc);
    END IF;
    LOOP
      FETCH rc INTO v_id, v_n, v_p, v_r;
      EXIT WHEN rc%NOTFOUND;
      n := n + 1;
    END LOOP;
    CLOSE rc;
    DBMS_OUTPUT.PUT_LINE(RPAD(p_version, 11) || '-> ' || LPAD(n, 6) || ' client(s)   saisie : ' || p_nom);
  END;
BEGIN
  tester('VULNERABLE', 'Benali');
  tester('CORRIGEE',   'Benali');
  DBMS_OUTPUT.PUT_LINE('--- saisie piégée :');
  tester('VULNERABLE', q'[x' OR '1'='1]');
  tester('CORRIGEE',   q'[x' OR '1'='1]');
END;
/
PROMPT -- Concaténation : la saisie devient du SQL. Variable de liaison : elle reste une valeur.
PROMPT -- L'opérateur n'a EXECUTE que sur la version corrigée.
PAUSE  [Entrée] -> 4. Optimisation mesurée

PROMPT
PROMPT ################################################################
PROMPT #  4. OPTIMISATION : décider sur des mesures (médianes de 5 exécutions)
PROMPT ################################################################
COLUMN requete    FORMAT A5
COLUMN version    FORMAT A16
COLUMN parametres FORMAT A46
COLUMN ms         FORMAT 99990.0
COLUMN lectures   FORMAT 9999990
SELECT requete, version, parametres, temps_median_ms AS ms, lectures_logiques AS lectures, lignes
  FROM shop.v_mesures_mediane
 WHERE requete IN ('R1', 'R2', 'R3')
   AND version IN ('BASE', 'V1_REECRITURE', 'V2_V1+INDEX', 'BASE_MEM128', 'V1_MEM128')
 ORDER BY requete, parametres, version;
PROMPT -- R2 : réécriture retenue (gain sur 12 mois à mémoire fixée) ; index date/statut :
PROMPT -- moins de lectures sur 1 mois mais insertions ralenties -> compromis, non retenu.
PROMPT -- R1 : index composite client/date retenu (-96 % de lectures), il remplace l'index client.
PAUSE  [Entrée] -> 5. Récupération

PROMPT
PROMPT ################################################################
PROMPT #  5. RÉCUPÉRATION : RTO et RPO mesurés (scénario T0 / T1)
PROMPT ################################################################
COLUMN etape FORMAT A20
COLUMN heure FORMAT A12
SELECT etape, TO_CHAR(horodatage, 'HH24:MI:SS.FF2') AS heure
  FROM shop.recup_chrono ORDER BY horodatage;
SELECT table_nom,
       MAX(CASE phase WHEN 'T0'                 THEN nb_lignes END) AS t0,
       MAX(CASE phase WHEN 'APRES_INCIDENT'     THEN nb_lignes END) AS apres_incident,
       MAX(CASE phase WHEN 'APRES_RESTAURATION' THEN nb_lignes END) AS apres_restauration
  FROM shop.recup_controles
 WHERE table_nom IN ('COMMANDES', 'LIGNES_COMMANDE')
 GROUP BY table_nom ORDER BY table_nom;
PAUSE  [Entrée] -> 6. Audit

PROMPT
PROMPT ################################################################
PROMPT #  6. AUDIT : qui a supprimé, quand, d'où, avec quelle requête
PROMPT ################################################################
COLUMN heure_utc FORMAT A12
COLUMN qui       FORMAT A10
COLUMN poste     FORMAT A14
COLUMN requete   FORMAT A70 WORD_WRAPPED
SELECT TO_CHAR(event_timestamp_utc, 'HH24:MI:SS') AS heure_utc, dbusername AS qui,
       userhost AS poste, sql_text AS requete
  FROM unified_audit_trail
 WHERE unified_audit_policies LIKE '%POL_SUPPR_COMMANDES%' AND action_name = 'DELETE'
 ORDER BY event_timestamp_utc;

PROMPT
PROMPT Fin de la démonstration.
EXIT
