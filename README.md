# Projet Oracle — Administration et optimisation des requêtes

Projet de fin de module (cycle ingénieur LSI), en binôme :
**Salma ATANAN** (A : données, récupération, audit, R1/R3) et **Adnane BIYOUD** (B : environnement, droits, sécurité, mesures, R2).

Base d'une plateforme de commandes en ligne (CLIENTS, CATEGORIES, PRODUITS, COMMANDES, LIGNES_COMMANDE) : schéma, chargement reproductible, habilitations, récupération après incident, sécurité, puis optimisation de trois requêtes à partir de mesures.

---

## 1. Prérequis

| Élément | Version utilisée |
|---|---|
| Docker Engine + Docker Compose v2 (`docker compose`) | Docker Desktop récent (Windows) / Docker Engine (Linux) |
| Image Oracle | `container-registry.oracle.com/database/free:23.26.4.0` |
| Base | Oracle AI Database 26ai Free, Release 23.26.4.0.0 (CDB `FREE`, PDB `FREEPDB1`) |
| Client SQL | SQL*Plus 23.26 inclus dans le conteneur (aucune installation sur le PC) |
| Mémoire | au moins 6 Go de RAM pour Docker / la VM (le conteneur est limité à 4 Go) |
| Git | avec `.gitattributes` : fins de ligne LF imposées |

Le compte Oracle gratuit est nécessaire une fois pour télécharger l'image :
`docker login container-registry.oracle.com`

---

## 2. Structure du dépôt

```
.
├── docker-compose.yml     environnement commun (image, port, volumes, mémoire)
├── .env.example           modèle du mot de passe SYS (copier en .env, jamais commité)
├── JOURNAL.md             décisions, dictionnaire de données, journal des changements
├── scripts/               scripts SQL numérotés (montés dans le conteneur : /projet/scripts)
├── logs/                  sorties SPOOL = preuves (montés : /projet/logs)
├── dumps/                 fichiers Data Pump (montés : /opt/oracle/dumps), non commités
└── rapport/               rapport technique
```

---

## 3. Installation (une seule fois)

```bash
git clone https://github.com/2adnane/ATANAN_BIYOUD_projet_oracle.git
cd ATANAN_BIYOUD_projet_oracle

cp .env.example .env                              # puis choisir le mot de passe SYS
cp scripts/secrets.example.sql scripts/secrets.sql   # puis choisir les mots de passe des comptes
chmod 777 logs dumps                              # Linux uniquement : le conteneur écrit avec l'uid 54321

docker compose up -d                              # 1er démarrage : ~2 Go à télécharger
docker logs -f oracle-shop                        # attendre "DATABASE IS READY TO USE!" puis Ctrl+C
```

Ports : **1522** depuis le PC (1521 peut être pris par un Oracle local), **1521** dans le conteneur.
Chaîne de connexion depuis le PC (SQL Developer…) : `localhost:1522`, service `FREEPDB1`.

> ⚠️ **Toujours attendre `DATABASE IS READY TO USE!`** après `up` ou `start` avant de lancer un script.
> Cela vaut aussi après chaque redémarrage de Docker Desktop ou du PC. Vérification (PowerShell) :
> ```powershell
> docker exec oracle-shop bash -c "echo 'select name, open_mode from v`$pdbs;' | sqlplus -s / as sysdba"
> ```
> Il faut voir `FREEPDB1  READ WRITE`. Sinon, les scripts échouent avec ORA-01219 et ne font rien
> (dans PowerShell, le `$` s'échappe avec l'accent grave `` ` ``, pas avec `\`).
>
> Si Docker renvoie `failed to connect to the docker API ... dockerDesktopLinuxEngine` : Docker Desktop
> n'est pas lancé. Le démarrer et attendre « Engine running ».
> Sinon : `ORA-01219` / `ORA-01109` (PDB encore en état MOUNTED).
> Vérification rapide : `docker logs --tail 5 oracle-shop`.

---

## 4. Exécuter un script

Les scripts s'exécutent **dans le conteneur**, en SYSDBA par authentification système (aucun mot de passe sur la ligne de commande) :

```bash
docker exec -it oracle-shop bash -c "cd /projet/scripts && echo exit | sqlplus -s / as sysdba @NOM_DU_SCRIPT.sql"
```

- `echo exit |` ferme SQL*Plus à la fin du script. Les scripts ne contiennent pas d'`EXIT`, pour pouvoir être enchaînés par le script maître.
- Chaque script commence par `ALTER SESSION SET CONTAINER = FREEPDB1;` et écrit sa preuve dans `logs/`.
- Les objets du schéma applicatif sont créés via `ALTER SESSION SET CURRENT_SCHEMA = SHOP` : le propriétaire `SHOP` n'a pas de mot de passe (`NO AUTHENTICATION`) et ne sert à aucune connexion.

Remise à zéro complète (supprime tout ce que le projet a créé) :
```bash
docker exec -it oracle-shop bash -c "cd /projet/scripts && echo exit | sqlplus -s / as sysdba @00_reset.sql"
```

---

## 5. Ordre d'exécution

### 5.1 Scripts

| Script | Contenu | Auteur | État |
|---|---|---|---|
| `00_reset.sql` | Supprime tous les objets du projet (base vide) | B | ✅ |
| `00_verif_droits.sql` | Inventaire : version, CDB/PDB, SGA, options, droits disponibles | B | ✅ |
| `00_env_admin.sql` | Tablespace `TS_SHOP`, propriétaire `SHOP` (aucun privilège système), quota | A | ✅ |
| `01_schema.sql` / `01b_tests_contraintes.sql` | Tables, contraintes, index de clés étrangères / tests négatifs et limite de la quantité décimale | A | ✅ |
| `02_chargement.sql 100` / `02b_verif_distributions.sql` | Génération reproductible (graine 42, sommes de contrôle) / vérification des distributions | A | ✅ |
| `03_acces.sql` | Rôles, vues de reporting, comptes de test, tests autorisé/refusé | B | ✅ |
| `04_recuperation.sql` | Scénario T0/T1 (Data Pump, incident par ADM_SHOP, AS OF, import), contrôles, RTO/RPO | A | ✅ |
| `05a_comptes_pii_injection.sql` | Profil de mots de passe, PUBLIC, données personnelles, injection SQL | B | ✅ |
| `05b_audit.sql` | Politiques d'audit unifié (suppressions, prix, échecs de connexion) et tests | A | ✅ |
| `05c_audit_incident_cout.sql` (+ `05cl_lot_audit.sql`) | Incident retrouvé dans l'audit, coût de l'audit sur 10 000 lignes | A | ✅ |
| `06a_optim_R1_R3.sql` | R1 et R3 : références, réécritures, index, plans, équivalence, gains | A | ✅ |
| `06b_optim_R2_index.sql` | R2 : référence, réécriture, index, mémoire fixée, coût de l'index | B | ✅ |
| `06z_index_retenus.sql` | Gel des index (D-29) : `IX_COMMANDES_CLIENT_DATE` remplace `IX_COMMANDES_CLIENT` | B | ✅ |
| `06c_cout_index_retenu.sql` | Coût d'insertion de l'index retenu (3.3) : avec, sans, et avec l'index d'origine | B | ✅ |
| `07_mesures_outils.sql SHOP` (+ `07p_plan.sql`) | Banc de mesure commun (médianes, plans, équivalence) | B | ✅ |
| `08_espace.sql <relevé>` | Espace par table et index, après chargement et après optimisation | A | ✅ |
| `09_extension_vue_materialisee.sql` | Extension 3.4 : vue matérialisée du tableau de bord, mesures, coût du rafraîchissement | B | ✅ |
| `90_demo_soutenance.sql` | Démonstration interactive (≈ 3 min) : lancer `sqlplus` **sans** `echo exit` | B | ✅ |
| `99_master.sql 100` (+ `99m_etape.sql`) | Reconstruit tout depuis zéro, gel des index compris, contrôles finaux C1 à C7 | B | ✅ (160 à 240 s) |
| `99y_etat.sql` | Contrôle rapide de l'état de la base (comptages, clé étrangère, chronologie de 04) | A | ✅ |

Scripts de test autonomes (ne laissent rien derrière eux) : `07t_test_outil.sql` (démonstration du banc de mesure).

Durée du chargement complet (`02_chargement.sql 100`) : **130 à 160 s** sur la machine de référence.

### 5.2 Campagne de mesures (chiffres du rapport)

Sur une machine sans autre charge, **dans cet ordre** (les mesures avant la récupération
et l'audit, qui modifient la table) :

```
99_master.sql 100  ->  06b_optim_R2_index.sql  ->  06a_optim_R1_R3.sql
                   ->  09_extension_vue_materialisee.sql
                   ->  04_recuperation.sql  ->  05c_audit_incident_cout.sql
                   ->  06c_cout_index_retenu.sql   (en dernier : lots annulés, D-21)
```

`99_master` recrée le schéma, donc efface les mesures : relancer toute la chaîne
avant `90_demo_soutenance.sql`. `06a` et `06b` remettent le schéma d'origine pour leurs
références, puis réappliquent le gel des index à la fin.

---

## 6. Comptes

| Compte | Usage | Authentification |
|---|---|---|
| `SYS` (`/ as sysdba` dans le conteneur) | exécution des scripts | système (pas de mot de passe saisi) |
| `SHOP` | propriétaire du schéma, aucune connexion | `NO AUTHENTICATION` |
| `USR_OPERATEUR` | tests du rôle `ROLE_OPERATEUR` | mot de passe dans `scripts/secrets.sql` |
| `USR_REPORTING` | tests du rôle `ROLE_REPORTING` | mot de passe dans `scripts/secrets.sql` |
| `ADM_SHOP` | compte de maintenance (incident de la partie 2.3) | mot de passe dans `scripts/secrets.sql` |

Les comptes de test ont le profil `PROFIL_APPLI` : 5 échecs → verrouillage 1 h.

---

## 7. Mesurer une requête (partie 3)

```sql
-- 1) Temps médian, lectures logiques, lignes (1 chauffe + 5 exécutions)
EXEC shop.mesurer('R1', 'BASE', q'[SELECT /* R1_BASE */ ... ]', p_id_client => 123,
                  p_date_debut => DATE '2025-01-01', p_date_fin => DATE '2026-01-01')
-- 2) Plan E-Rows / A-Rows
EXEC shop.preparer_plan(q'[même requête]', mêmes binds)
@07p_plan.sql SHOP
-- 3) Équivalence des résultats (deux MINUS croisés = 0)
EXEC shop.verifier_equivalence(q'[avant]', q'[après]', mêmes binds)
-- 4) Tableau comparatif
SELECT * FROM shop.v_mesures_mediane;
```

Règles : un commentaire différent par version (`/* R1_BASE */`, `/* R1_V1 */`…) ; un nouveau nom de version pour remesurer ; une seule modification à la fois, notée dans `JOURNAL.md` ; mesures finales sur la machine de référence (voir `JOURNAL.md`, D-03).

---

## 8. Pièges connus

- **Pas de commentaire après le `;`** sur la même ligne : SQL*Plus n'exécute alors pas l'instruction.
- **`SET SERVEROUTPUT OFF` avant `DISPLAY_CURSOR(NULL, NULL, …)`** : sinon le plan affiché est celui de `DBMS_OUTPUT.GET_LINES`.
- `db_create_file_dest` est vide : donner un **chemin complet** aux fichiers de données (`/opt/oracle/oradata/FREE/FREEPDB1/…`).
- `undo_retention` = 900 s : le Flashback ne remonte qu'environ 15 minutes en arrière.
- Statistiques obligatoires (`DBMS_STATS.GATHER_SCHEMA_STATS`) avant tout plan de référence.
- La base (~100 Mo) tient dans le cache (~1,1 Go) : mesures en cache chaud, peu de lectures physiques.

---

## 9. Sources et usage de l'IA

Les sources externes et l'usage d'outils d'IA générative sont déclarés dans `JOURNAL.md` (sections 8 et 9) et dans le rapport.
