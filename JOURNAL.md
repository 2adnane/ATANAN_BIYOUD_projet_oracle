# JOURNAL — Projet Oracle (administration et optimisation)

Binôme : **A = Salma ATANAN** (données, récupération, audit, R1/R3) · **B = Adnane BIYOUD** (environnement, droits, sécurité, mesures, R2)

Dépôt : `ATANAN_BIYOUD_projet_oracle` · branches `main`, `feature-A`, `feature-B`

Ce fichier est la référence commune. Toute décision, tout index, toute collecte de statistiques et tout usage d'IA y est noté **avec la date**. Il sert directement au rapport.

---

## 0. Décisions du binôme

Chaque décision a été validée par A et par B (case cochée).

| # | Décision | Proposition | Validé |
|---|---|---|---|
| D-01 | Version Oracle cible | **26ai Free 23.26.4.0 chez les deux**, même image Docker (`database/free:23.26.4.0`). La syntaxe 23ai+ (`IF [NOT] EXISTS`) est donc utilisable | [x] |
| D-02 | Service de connexion | `FREEPDB1` ; port 1522 côté PC, 1521 dans le conteneur | [x] |
| D-03 | Machine de référence pour les **mesures finales** | PC de B (conteneur Docker). Chacun mesure ses avant/après sur sa machine ; la non-régression finale, le tableau global et le RTO sont refaits sur le PC de B, Oracle local arrêté | [x] |
| D-04 | Index sur `COMMANDES(id_client)` | **Créé dans 01** (clé étrangère utilisée par R1). La référence de R1 l'utilise ; l'essai compare l'index simple au composite `(id_client, date_commande)` | [x] |
| D-05 | Index `COMMANDES(date_commande, statut, id_commande)` | Porté par **B** (testé sur R2). A mesure son effet sur R3 en non-régression ; A teste pour R3 une réécriture et, s'il le souhaite, un index couvrant sur LIGNES_COMMANDE | [x] |
| D-06 | Compte qui fait la suppression de l'incident (2.3) | Compte de maintenance dédié `ADM_SHOP` (DELETE sur COMMANDES et LIGNES_COMMANDE seulement). C'est ce nom qu'on retrouvera dans l'audit (4.2) | [x] |
| D-07 | Méthode de restauration | Scénario imposé : impdp des 2 tables (clé étrangère désactivée puis réactivée en VALIDATE), RPO mesuré. En complément : import dans un schéma intermédiaire (`REMAP_SCHEMA`) + réinsertion du seul mois supprimé, et Flashback, pour montrer comment éviter la perte | [x] |
| D-08 | Montant de commande | Non stocké : calculé à partir des lignes (`SUM(quantite * prix_unitaire)`) | [x] |
| D-09 | Type de `date_commande` | `DATE` (contient l'heure, 7 octets, suffisant) | [x] |
| D-10 | Ordre des mesures d'écriture | 1) coût de l'index **sans audit d'INSERT actif** ; 2) coût de l'audit ensuite. Même lot de 10 000 lignes (même graine) | [x] |
| D-11 | Commandes de test ajoutées après T0 | Purgées avant toute campagne de mesure de performance | [x] |
| D-12 | Mots de passe | Jamais dans Git : variables `DEFINE`/`ACCEPT` ou fichier local `secrets.sql` ignoré par Git | [x] |
| D-13 | Points de synchronisation | 2 par semaine, 30 min | [x] |
| D-14 | Chemin des fichiers de données | `db_create_file_dest` est vide (pas d'OMF) : chemin complet obligatoire, ex. `DATAFILE '/opt/oracle/oradata/FREE/FREEPDB1/ts_shop01.dbf'` (constaté par `00_verif_droits.sql`, ORA-02236 sinon) | [x] |
| D-15 | Propriétaire SHOP | Créé en **`NO AUTHENTICATION`** dans `00_env_admin.sql` : aucune connexion possible ; les scripts passent par `/ as sysdba` + `ALTER SESSION SET CURRENT_SCHEMA = SHOP`. Plus besoin de le verrouiller « en dernier » | [x] |
| D-16 | Exécution des scripts | Dans le conteneur : `echo exit \| sqlplus -s / as sysdba @script.sql` ; pas d'`EXIT` dans les scripts (enchaînement par `99_master.sql`) ; sorties SPOOL dans `../logs/` | [x] |
| D-17 | Règles d'écriture SQL*Plus | Jamais de commentaire après le `;` sur la même ligne ; `SET SERVEROUTPUT OFF` avant tout `DISPLAY_CURSOR(NULL, NULL, …)` ; attendre `READY` avant de lancer un script | [x] |
| D-18 | Méthode de mesure (partie 3) | Banc commun `07_mesures_outils.sql` : `MESURER` (1 chauffe + 5 runs, médiane), `PREPARER_PLAN` + `07p_plan.sql` (ALLSTATS LAST +PEEKED_BINDS via GATHER_PLAN_STATISTICS), `VERIFIER_EQUIVALENCE`. Un commentaire de requête par version (`/* R1_BASE */`) | [x] |
| D-19 | Outil de mesure **v2** (bind peeking) | La v1 (DBMS_SQL : PARSE avant BIND) optimisait sans voir les valeurs des binds → sélectivités par défaut (E-Rows = 400 pour R2, soit 200 000 × 0,25 % × 4/5). La v2 utilise `OPEN … FOR … USING` (valeurs vues à l'analyse, comme une application) et ajoute `/* p: … */` : **un curseur par jeu de paramètres**. **Toutes les mesures de la partie 3 se font avec la v2** (log v1 conservé : `logs/06b_R2_outil_v1_sans_bind_peeking.log`) | [x] |
| D-20 | Mémoire de travail pour les mesures longues | En mode AUTO, une jointure de ~42 Mo déborde sur TEMP selon la mémoire accordée → temps bimodaux. Pour comparer des versions sur une longue période : mesure complémentaire à **mémoire fixée** (`workarea_size_policy = MANUAL`, `hash_area_size = sort_area_size = 128 Mo`), identique pour toutes les versions ; vérifier l'absence de lectures physiques | [x] |
| D-21 | Lot de mesure des écritures | `SHOP.MESURER_LOT` (créée par `06b`) : 10 000 commandes insérées en une instruction, dates croissantes (janvier 2026), ROLLBACK après chaque lot, 1 chauffe + 5 runs, temps + redo. **Même lot pour le coût de l'index (B) et le coût de l'audit (A)** — la politique d'audit temporaire de A doit donc porter sur les INSERT dans COMMANDES. **Attention :** les insertions annulées relèvent la high water mark de COMMANDES (821 → 878 blocs, +2 % de lectures en parcours complet) : faire ces mesures en dernier et **recharger la base (`99_master`) avant la non-régression finale** | [x] |
| D-22 | Index `IX_COMMANDES_DATE_STATUT` | **Non conservé pour R2 seule** (compromis : −28 % de lectures sur 1 mois, rien sur 12 mois, +7 Mo, insertion des commandes ralentie de +22 à +128 % selon les passages). Décision finale au gel des index **avec les mesures de R3** (mêmes prédicats sur COMMANDES). `06b` se termine index supprimé : la référence de R3 se mesure sans lui | [x] |
| D-23 | Privilèges système de SHOP | **Aucun.** SHOP n'a ni mot de passe ni CREATE SESSION ; tous ses objets sont créés par SYS avec le préfixe `shop.`. Les `CREATE TABLE/VIEW/SEQUENCE/PROCEDURE` sont retirés de `00_env_admin` (le script les révoque s'ils existent). Seul le quota sur TS_SHOP reste | [x] |
| D-24 | Sommes de contrôle de `02_chargement` | Séparateur décimal fixé (`NLS_NUMERIC_CHARACTERS = '.,'`), prix convertis avec `TO_CHAR(..., 'FM99999990.00')`, affichage en entier complet. Les données générées ne changent pas, mais **les valeurs des sommes de contrôle changent** : nouvelle référence à relever sur la machine de référence | [x] |
| D-25 | Quantité décimale | `NUMBER(6,0)` arrondit 2,5 en 3 sans erreur, et 0,4 en 0 puis ORA-02290 (test ajouté dans `01b`). **Retenu : (a)** garder `NUMBER(6,0)` et documenter la limite (contrôle côté application, rapport section 2.1) ; (b) `NUMBER(8,2)` + `CHECK (quantite = TRUNC(quantite))` aurait refusé la saisie | [x] |
| D-26 | Script maître | `99_master.sql <pct>` reconstruit tout depuis zéro (reset inclus) en 160 à 210 s à 100 % (deux passages ; le chargement représente 130 à 140 s), chronomètre chaque étape et termine par les contrôles C1 à C7 (objets valides, volumes, sommes de contrôle comparées à la référence — montant exact de référence : **357 273 211,18** —, statistiques, index, moindre privilège, audit). La récupération et les campagnes de mesure restent hors du maître (destructives ou chronométrées à part) | [x] |
| D-27 | Scripts de A rédigés en premier jet par B | `04_recuperation`, `05b_audit`, `05c_audit_incident_cout` (+ `05cl_lot_audit`), `06a_optim_R1_R3`, `08_espace` écrits par B d'après le sujet, **à relire, exécuter et valider par A** (elle reste responsable et présente ces parties). Choix proposés : Data Pump via `DBMS_DATAPUMP` en SYSDBA ; démonstration AS OF avant l'import (le TRUNCATE de l'import rend AS OF impossible) ; audit par colonne sur `PRIX_COURANT` avec repli sur la table ; coût de l'audit mesuré sur 10 000 **lignes** (sujet 4.2), en mode ligne à ligne et en une instruction ; index d'essai supprimés en fin de `06a` (décision au gel, `06z`) | [x] |
| D-28 | Extension 3.4 : vue matérialisée du tableau de bord | `09_extension_vue_materialisee.sql` (hors maître) : MV mois × catégorie, rafraîchissement **complet** chaque nuit (tâche planifiée créée désactivée) ; FAST REFRESH écarté (journaux de MV = coût sur chaque insertion, même compromis que D-22). Valable pour des **mois entiers** seulement. **Exception à D-23** : `GRANT CREATE TABLE TO shop` (exigé pour qu'une MV appartienne à SHOP) | [x] |
| D-29 | Gel des index | `06z_index_retenus.sql`, appelé par `99_master` (suivi de `08_espace APRES_OPTIMISATION`). **Proposition de B, mesurée sur les deux machines** : `IX_COMMANDES_CLIENT_DATE` **conservé** (R1 gros client −96 % de lectures, −73 à −83 % de temps) et il **remplace** `IX_COMMANDES_CLIENT` (même tête `id_client`, couvre la clé étrangère) ; `IX_COMMANDES_DATE_STATUT` **non conservé** (R2 : aucun gain sur 12 mois ; R3 : −24 % de lectures mais temps −19 % chez B et −2 % chez A ; coût d'insertion +22 à +128 % selon les passages). Coût de l'index retenu mesuré par `06c` : +89 % par rapport à la PK seule, mais +13 % seulement par rapport à `IX_COMMANDES_CLIENT` qu'il remplace (redo 3,49 contre 3,22 Mo). `06a` et `06b` remettent le schéma d'origine pour leurs références, puis réappliquent le gel à la fin | [x] |

---

## 1. Noms communs

| Élément | Nom |
|---|---|
| Propriétaire du schéma | `SHOP` (`NO AUTHENTICATION`, voir D-15) |
| Tablespace | `TS_SHOP` (AUTOEXTEND, MAXSIZE 2G) — quota de SHOP : 1G |
| Rôles | `ROLE_OPERATEUR`, `ROLE_REPORTING` |
| Comptes de test | `USR_OPERATEUR`, `USR_REPORTING` |
| Compte de maintenance (incident) | `ADM_SHOP` |
| Profil | `PROFIL_APPLI` |
| Répertoire Data Pump | `DP_SHOP` |
| Schéma intermédiaire de restauration | `SHOP_RESTORE` |
| Graine aléatoire | `DBMS_RANDOM.SEED(42)` |
| Table de mesures (B2) | `MESURES` + vue `V_MESURES_MEDIANE` + table `PLAN_COURANT` |
| Fichier de données du tablespace | `/opt/oracle/oradata/FREE/FREEPDB1/ts_shop01.dbf` (D-14) |
| Politiques d'audit (A6) | préfixe `POL_` (supprimées par `00_reset.sql`) |
| Table de suivi de l'incident (A5) | `LOG_INCIDENT` |

### Convention de nommage des contraintes et index

| Type | Format | Exemple |
|---|---|---|
| Clé primaire | `PK_<TABLE>` | `PK_COMMANDES` |
| Clé étrangère | `FK_<ENFANT>_<PARENT>` | `FK_LIGNES_COMMANDES` |
| Unicité | `UQ_<TABLE>_<COLONNE>` | `UQ_CLIENTS_EMAIL` |
| Check | `CK_<TABLE>_<COLONNE>` | `CK_COMMANDES_STATUT` |
| Index | `IX_<TABLE>_<COLONNES>` | `IX_COMMANDES_CLIENT_DATE` |

Commentaire de repérage des requêtes mesurées : `/* R1_BASE */`, `/* R1_V1 */`, `/* R2_BASE */`…

---

## 2. Dictionnaire de données

### CLIENTS
| Colonne | Type | Contrainte | Classification (B5) |
|---|---|---|---|
| id_client | NUMBER(10) GENERATED BY DEFAULT AS IDENTITY | PK_CLIENTS | Non sensible (identifiant technique) |
| nom | VARCHAR2(50) | NOT NULL | **Identifiante** |
| prenom | VARCHAR2(50) | NOT NULL | **Identifiante** |
| email | VARCHAR2(120) | NOT NULL, UQ_CLIENTS_EMAIL | **Identifiante** |
| telephone | VARCHAR2(20) | — | **Identifiante** |
| adresse | VARCHAR2(200) | — | **Identifiante** |
| region | VARCHAR2(30) | NOT NULL | Non sensible (utile au reporting et à l'extension VPD) |
| date_inscription | DATE | NOT NULL | Non sensible |

### CATEGORIES
| Colonne | Type | Contrainte |
|---|---|---|
| id_categorie | NUMBER(5) GENERATED BY DEFAULT AS IDENTITY | PK_CATEGORIES |
| libelle | VARCHAR2(60) | NOT NULL, UQ_CATEGORIES_LIBELLE |

### PRODUITS
| Colonne | Type | Contrainte |
|---|---|---|
| id_produit | NUMBER(10) GENERATED BY DEFAULT AS IDENTITY | PK_PRODUITS |
| id_categorie | NUMBER(5) | NOT NULL, FK_PRODUITS_CATEGORIES |
| nom | VARCHAR2(100) | NOT NULL |
| prix_courant | NUMBER(10,2) | NOT NULL, CK_PRODUITS_PRIX (> 0) |

### COMMANDES
| Colonne | Type | Contrainte |
|---|---|---|
| id_commande | NUMBER(10) GENERATED BY DEFAULT AS IDENTITY | PK_COMMANDES |
| id_client | NUMBER(10) | NOT NULL, FK_COMMANDES_CLIENTS |
| date_commande | DATE | NOT NULL |
| statut | VARCHAR2(10) | NOT NULL, DEFAULT 'EN_ATTENTE', CK_COMMANDES_STATUT IN ('EN_ATTENTE','PAYEE','EXPEDIEE','LIVREE','ANNULEE') |

### LIGNES_COMMANDE
| Colonne | Type | Contrainte |
|---|---|---|
| id_commande | NUMBER(10) | FK_LIGNES_COMMANDES |
| id_produit | NUMBER(10) | FK_LIGNES_PRODUITS |
| quantite | NUMBER(10) | NOT NULL, CK_LIGNES_QUANTITE (> 0 et = TRUNC(quantite)) |
| prix_unitaire | NUMBER(10,2) | NOT NULL, CK_LIGNES_PRIX (> 0) — prix appliqué au moment de la commande |
| — | — | PK_LIGNES_COMMANDE (id_commande, id_produit) → un produit une seule fois par commande |

> ⚠ Point à expliquer en soutenance : `NUMBER(10)` **arrondit** silencieusement 2,5 en 3 au lieu de refuser la valeur. La contrainte « quantité entière » repose donc sur le type ; on peut ajouter `CHECK (quantite = TRUNC(quantite))` pour documenter l'intention, mais l'arrondi se fait avant le CHECK. À tester dans 01b et à commenter dans le rapport.

**Clés étrangères :** pas de `ON DELETE CASCADE`. Supprimer une commande impose de supprimer ses lignes d'abord : c'est un choix volontaire contre les suppressions massives accidentelles (à justifier en 2.3).

---

## 3. Index

### Index créés dans 01_schema.sql (état de référence)
| Index | Colonnes | Justification |
|---|---|---|
| PK_* | clés primaires | automatique |
| UQ_CLIENTS_EMAIL | email | automatique (unicité) |
| IX_COMMANDES_CLIENT | id_client | clé étrangère utilisée par R1 et par les suppressions de clients (évite le verrou de table sur l'enfant) |
| IX_PRODUITS_CATEGORIE | id_categorie | jointure PRODUITS–CATEGORIES (R2) |
| IX_LIGNES_PRODUIT | id_produit | clé étrangère utilisée par R3 et par la suppression de produits |
| *(rien sur LIGNES.id_commande)* | — | déjà en tête de PK_LIGNES_COMMANDE |

### Index testés en partie 3 (un à la fois, journalisés en section 6)
| Index | Requête | Propriétaire | Retenu ? |
|---|---|---|---|
| IX_COMMANDES_CLIENT_DATE (id_client, date_commande, id_commande) | R1 | A | **Oui**, remplace IX_COMMANDES_CLIENT (D-29) |
| IX_COMMANDES_DATE_STATUT (date_commande, statut, id_commande) | R2 (effet sur R3 mesuré par A) | B | Non (D-22, D-29) |
| *(pas d'index propre à R3 : IX_COMMANDES_DATE_STATUT réutilisé)* | R3 | A | Non (D-29) |

**Liste des index gelée le :** __________ (avant la non-régression finale)

---

## 4. Paramètres de génération et de mesure

| Paramètre | Valeur |
|---|---|
| CLIENTS | 20 000 (dont environ 1 % de gros clients) |
| CATEGORIES | 30 |
| PRODUITS | 5 000 |
| COMMANDES | 200 000, du 2024-01-01 au 2025-12-31 |
| LIGNES_COMMANDE | ≥ 600 000 (1 à 5 par commande, moyenne ≈ 3) |
| Popularité | 80 % des lignes tirées parmi les 20 % premiers produits (puissance 1,5 dans ce groupe), le reste uniforme → mesuré : 80 % des quantités (`02b`) |
| Saisonnalité | pics : janvier, juillet (soldes), novembre–décembre (fin d'année) — poids : janvier 1,6 ; juillet 1,7 ; novembre 1,6 ; décembre 2,0 ; autres mois 0,8 à 1,0 ; 2025 = 2024 × 1,2 |
| Annulées | ≈ 5 % |
| Prix appliqué | prix_courant × aléatoire entre 0,85 et 1,05, arrondi à 2 décimales |
| Gros client de test (R1) | id_client = **201** (945 commandes au total) |
| Client typique de test (R1) | id_client = **18129** (5 commandes = médiane) |
| R1 période | 12 mois : 2025 `[2025-01-01, 2026-01-01)` |
| R2 courte / longue | 1 mois : juin 2025 `[2025-06-01, 2025-07-01)` / 12 mois : 2025 `[2025-01-01, 2026-01-01)` |
| R3 période | 3 mois : 4e trimestre 2025 `[2025-10-01, 2026-01-01)` (haute saison) |
| Lot d'insertion (coût de l'index) | 10 000 **commandes**, dates croissantes en janvier 2026, `SHOP.MESURER_LOT` (D-21) |
| Lot d'insertion (coût de l'audit) | 10 000 **lignes de commande** comme le demande le sujet 4.2 (2 commandes × 5 000 produits), en 10 000 INSERT ou en 1 seul, `05cl_lot_audit.sql` (D-27) |
| Durée de chargement complet | ≈ 2 min 40 s sur la machine de référence (B) |
| Gros client de test (proposé par A) | id 201 (945 commandes) ; client typique : 18129 (5 commandes) |

---

## 5. Environnements

| | Machine de A | Machine de B (**référence des mesures**) |
|---|---|---|
| Type | Docker Desktop sous Windows (≈ 8 Go de RAM) | Docker Desktop sous Windows |
| Image (tag / ID) | `23.26.4.0` | `23.26.4.0` / ID `f5a1791bf562` |
| Version (`V$VERSION`) | | Oracle AI Database 26ai Free 23.26.4.0.0 |
| CDB/PDB | | CDB `FREE`, PDB `FREEPDB1` (READ WRITE) |
| Plateforme | | Linux x86 64-bit (conteneur) |
| Limite mémoire du conteneur | 4 Go | 4 Go |
| SGA max / cache de données / shared pool | | 1529 Mo / 1104 Mo / 384 Mo |
| PGA cible | | 512 Mo |
| `db_block_size` | | 8192 |
| Mode archivelog / Flashback database | | ARCHIVELOG / NO |
| `undo_retention` | | 900 s |
| Options disponibles | | Partitioning, Unified Auditing, Flashback Table/Database, FGAC (VPD), MV rewrite — **pas d'Advanced Security** (ni TDE ni Data Redaction) |
| Droits | | SYSDBA, V$, AUDIT_ADMIN, ORA12C_VERIFY_FUNCTION, DISPLAY_CURSOR : tous OK (`logs/00_verif_droits.log`) |
| Comptes ouverts au départ | | PDBADMIN, SYS, SYSRAC, SYSTEM ; aucun mot de passe par défaut |
| Client SQL | SQL*Plus 23.26 (conteneur) | SQL*Plus 23.26 (conteneur) |

Conditions de mesure (à recopier dans le rapport) : cache chaud, 1 exécution de chauffe + 5 mesures, médiane, client SQL*Plus dans le conteneur (requêtes exécutées par `MESURER` via DBMS_SQL avec de vraies variables de liaison), machine de référence sans autre base active (services Oracle locaux arrêtés).

Remarque : la base chargée (~100 Mo) tient entièrement dans le cache de données (~1,1 Go) ; les lectures physiques seront quasi nulles en cache chaud, les **lectures logiques** sont donc l'indicateur principal.

---

## 6. Journal des changements

Une ligne par modification : index, réécriture, collecte de statistiques, changement de paramètre.

| Date | Auteur | Changement | Raison | Requêtes impactées | Statistiques recollectées ? |
|---|---|---|---|---|---|
| 2026-12-19 | A | Chargement complet + `GATHER_SCHEMA_STATS` (20:11) | État de référence | toutes | oui (référence) |
| 2026-12-19 | B | Outil de mesure v1 → v2 (D-19) | Pas de bind peeking en v1 : plans de référence non représentatifs | R1, R2, R3 (méthode) | non |
| 2026-12-19 | B | R2 V1 : réécriture (agrégation par mois et produit avant les jointures) | 332 000 lignes traversaient les jointures PRODUITS/CATEGORIES | R2 | non |
| 2026-12-19 | B | Création de `IX_COMMANDES_DATE_STATUT` (essai V2), puis suppression | Essai d'index composite ; non conservé pour R2 seule (D-22) | R2 (et R3 à vérifier) | non (statistiques de l'index à sa création) |

---

## 7. Journal de l'incident (A5)

| Étape | Horodatage | SCN | Comptages / remarque |
|---|---|---|---|
| T0 — export | 2026-12-22 00:41:38 | 2153451 | sauvegarde Data Pump du schéma SHOP (durée 80,8 s) ; 200 000 commandes, 643 662 lignes |
| Nouvelles commandes après T0 | 2026-12-22 00:42:58 → 00:43:01 | | nombre = **5** (15 lignes, 5 103,25), saisies par USR_OPERATEUR (commandes 200001 à 200005) |
| T1 — suppression (compte ADM_SHOP) | 2026-12-22 00:43:01 | 2161032 | mois supprimé = **mars 2025** : 6 150 commandes, 19 854 lignes ; après incident : 193 855 commandes, 623 823 lignes |
| Début restauration | 2026-12-22 00:43:04 | 2161205 | AS OF SCN : mars 2025 retrouvé à l'identique (6 150 / 19 854 / 11 080 066,7) |
| Fin restauration (RTO = fin − début) | 2026-12-22 00:44:10 | 2171070 | **RTO = 66,1 s** ; après restauration : 200 000 commandes, 643 662 lignes, 35 contraintes ENABLED VALIDATED, 0 orpheline |
---

**RPO** : fenêtre T1 − T0 = 83,1 s ; données perdues = 5 commandes et 15 lignes (saisies après T0, absentes de la sauvegarde). Un Flashback (AS OF) aurait évité la perte (RPO nul).
**Audit (05c)** : ADM_SHOP retrouvé (DELETE sur LIGNES_COMMANDE puis COMMANDES, 00:43:01-02 UTC, poste du conteneur) ; coût de l'audit sur 10 000 lignes : +978 % en insertion ligne par ligne (10 000 traces, environ 7 Mo), 1 trace en une instruction (3 exécutions, machine de A, à confirmer).
## 8. Usage de l'IA générative

À déclarer dans le rapport. Chacun doit pouvoir expliquer chaque ligne livrée.

| Date | Qui | Outil | Pour quoi | Ce qui a été repris / modifié |
|---|---|---|---|---|
| 2026-12-18 | B | Claude | Analyse du sujet, relecture de la répartition, modèle de ce journal | Structure du journal, décisions D-01 à D-13 proposées puis validées en binôme |
| 2026-12-18 | B | Claude | Environnement Docker (`docker-compose.yml`), `.gitignore`, `.gitattributes`, `00_reset.sql`, `00_verif_droits.sql` | Scripts générés, exécutés et corrigés par B (port 1522, chemin de datafile, SERVEROUTPUT) |
| 2026-12-19 | B | Claude | Banc de mesure `07_mesures_outils.sql`, `07p_plan.sql`, `07t_test_outil.sql` | Conception discutée, scripts testés par B ; correction du relevé de plan après diagnostic |
| 2026-12-19 | B | Claude | `05a_comptes_pii_injection.sql` §1 (profil, verrouillage, inventaire), `05t_test_comptes.sql`, README | Scripts testés par B (ORA-28000 et ORA-28003 obtenus) |
| 2026-12-19 | B | Claude | `03_acces.sql`, `05a` §2-3 (données personnelles, injection), revue des scripts de A | Scripts testés par B ; bug du COMMIT implicite (DDL) détecté et corrigé |
| 2026-12-19 | B | Claude | Partie 3, R2 : `06b_optim_R2_index.sql`, outil v2, diagnostic des plans, mémoire fixée, coût de l'index | Diagnostic discuté et vérifié sur les plans et les mesures ; décisions prises par B |

---

## 9. Sources externes consultées

| Source | Utilisée pour |
|---|---|
| Oracle Container Registry — page `database/free` | Choix de l'image et du tag versionné |
| Oracle Database 26ai, documentation DBMS_XPLAN / DBMS_SQL / CREATE PROFILE | Outil de mesure, profil de mots de passe |
| | |
