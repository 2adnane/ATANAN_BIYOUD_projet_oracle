-- ============================================================================
-- 05cl_lot_audit.sql — Mesure d'UN lot de 10 000 lignes de commande (coût de l'audit)
-- Auteur   : A (Salma ATANAN) — premier jet rédigé par B (Adnane BIYOUD), à relire
-- Usage    : interne, appelé par 05c_audit_incident_cout.sql :
--              @@05cl_lot_audit.sql <version> <mode>
--            version : SANS_AUDIT | AVEC_AUDIT   (état de POL_COUT_INSERT, fixé par l'appelant)
--            mode    : LIGNE   = 10 000 INSERT d'une ligne (comme une application)
--                      UNIQUE  = 1 seul INSERT ... SELECT de 10 000 lignes
-- Méthode  : 2 commandes de test, 5 000 produits chacune = 10 000 lignes ;
--            1 chauffe + 3 exécutions ; ROLLBACK après chaque lot (la base ne change
--            pas, mais les traces d'audit restent : elles sont écrites à part).
--            Le comptage des traces se fait HORS du chronométrage.
-- ============================================================================
DEFINE lot_version = &1
DEFINE lot_mode    = &2

DECLARE
  c1 NUMBER; c2 NUMBER;
  n0 NUMBER; n1 NUMBER; o0 NUMBER; o1 NUMBER;
  t0 TIMESTAMP(6); t1 TIMESTAMP(6);
  d  INTERVAL DAY(2) TO SECOND(6);

  FUNCTION nb_traces RETURN NUMBER IS
    v NUMBER;
  BEGIN
    SELECT COUNT(*) INTO v FROM unified_audit_trail
     WHERE unified_audit_policies LIKE '%POL_COUT_INSERT%';
    RETURN v;
  END;

  FUNCTION octets_audit RETURN NUMBER IS
    v NUMBER;
  BEGIN
    SELECT NVL(SUM(bytes), 0) INTO v FROM dba_segments WHERE owner = 'AUDSYS';
    RETURN v;
  END;
BEGIN
  FOR r IN 0 .. 3 LOOP
    INSERT INTO shop.commandes (id_client, date_commande, statut)
    VALUES (1, DATE '2026-02-01', 'EN_ATTENTE') RETURNING id_commande INTO c1;
    INSERT INTO shop.commandes (id_client, date_commande, statut)
    VALUES (2, DATE '2026-02-01', 'EN_ATTENTE') RETURNING id_commande INTO c2;

    n0 := nb_traces;
    o0 := octets_audit;
    t0 := SYSTIMESTAMP;
    IF '&lot_mode' = 'LIGNE' THEN
      FOR p IN 1 .. 5000 LOOP
        INSERT INTO shop.lignes_commande (id_commande, id_produit, quantite, prix_unitaire)
        VALUES (c1, p, 1, 10);
        INSERT INTO shop.lignes_commande (id_commande, id_produit, quantite, prix_unitaire)
        VALUES (c2, p, 1, 10);
      END LOOP;
    ELSE
      INSERT INTO shop.lignes_commande (id_commande, id_produit, quantite, prix_unitaire)
      SELECT x.id_commande, p.id_produit, 1, 10
        FROM (SELECT c1 AS id_commande FROM dual UNION ALL SELECT c2 FROM dual) x
       CROSS JOIN shop.produits p
       WHERE p.id_produit <= 5000;
    END IF;
    t1 := SYSTIMESTAMP;
    ROLLBACK;

    n1 := nb_traces;
    o1 := octets_audit;
    d  := t1 - t0;
    INSERT INTO shop.mesures (requete, version, parametres, numero_run, chauffe,
                              temps_ms, buffer_gets, physical_reads, lignes, commentaire)
    VALUES ('AUDIT', '&lot_version', 'lignes=10000 mode=&lot_mode', r,
            CASE WHEN r = 0 THEN 'O' ELSE 'N' END,
            EXTRACT(MINUTE FROM d) * 60000 + EXTRACT(SECOND FROM d) * 1000,
            NULL, 0, 10000,
            'traces=' || (n1 - n0) || ' octets_audsys=' || (o1 - o0));
    COMMIT;
  END LOOP;
  DBMS_OUTPUT.PUT_LINE('Lot &lot_version / &lot_mode : 1 chauffe + 3 exécutions enregistrées');
END;
/
