# G-mix : Bloc 1, Prototype et lancement du jeu

Générateur de business games en mini monde 3D. Document du 08/12/2026.

# Partie A. Bloc 1 : Prototype

## 1. Adéquation problème - solution

**Cible** : les formateurs, qui créent et animent les parties, et les étudiants joueurs ; un rôle admin complète l'ensemble.

**Problème** (jeu de référence Business_game, ADR 0010) : le formateur modifie un fichier JSON, sans écran ; le joueur est seul, sans compte ni lobby ; aucun chiffre n'est sourcé ; il n'y a ni débrief ni IA.

**Réponse** : le formateur décrit son jeu (paramètres, brief, ses propres documents). Une IA locale le conçoit, un moteur déterministe calcule, et les personnages non joueurs (PNJ) ne disent que les faits calculés. Chaque valeur porte sa provenance (sourcée, calibrée ou exemple) et ce qui n'est pas sourcé est affiché. **Exigence n° 1 : les connaissances transmises sont vraies et sourcées.**

**Couverture du cahier des attentes** : 42 attentes, dont 19 faites et 1 en version courte, 15 partielles, 5 à faire et 2 à trancher. Le cahier retarde : la conception variée et la régénération sont faites depuis.

**Limite** : le jeu n'a pas encore été testé par de vrais formateurs ou étudiants. La répétition en salle n'a pas été faite.

## 2. Maturité

**Bout en bout aujourd'hui** : connexion selon le rôle ; génération, sans IA ou conçue par l'IA en 8 étapes (repli par section) ; relecture, lobby et code (groupes de 2 à 12 équipes) ; monde 3D en vue de dessus (campus de 1 à 3 bâtiments, 164 images/s) ; PNJ, postes de travail, tableur intégré ; semaines simulées, puis débrief en courbes.

**Deux domaines** : supply chain, et finance d'entreprise (audit métier signé le 08/12). Les documents du formateur sont indexés et cités.

| Preuve automatique | Résultat |
|---|---|
| `smoke.ps1` : base, Kafka, stockage, Ollama, worker, WebSocket, recherche documentaire, liaison Godot | contrôle de bout en bout |
| Parcours scriptés du vrai client (07/12) : formateur | 824 contrôles |
| Idem : conception par l'IA | 100 contrôles |
| Idem : 6 joueurs avec rôles | 55 contrôles |
| Interface à 4 tailles de fenêtre | 264 écrans, 0 défaut |

**Version publiée** : `v1.0.0`.

**Pas encore fait** : réseau local éprouvé en salle réelle, jeu à distance, mode construction, une vingtaine de joueurs (la démonstration vise 3 à 6).

## 3. Choix techniques

| Choix (ADR) | Raison |
|---|---|
| **Ollama local**, catalogue de tâches (0003) | Aucune IA externe. Avec 6 Go de VRAM, le modèle 3b est retenu (bon fait clé dans 88 à 92 % des cas, environ 0,8 s) plutôt que le 7b (réplique médiane de 21 s, modèle rechargé à chaque appel). Un contexte fixe par modèle fait passer le test de 13,4 s à 0,4 s. |
| **« L'IA conçoit, le moteur calcule »** (0006, 0008) | La génération par le 7b prenait 7 à 9 min et donnait des effets faux. Désormais l'IA n'écrit aucun nombre ; une semaine se calcule en quelques millisecondes. |
| **Kafka pour l'asynchrone seulement** (0002) | IA, ingestion, journal. Le temps réel 3D (20 à 60 mises à jour par seconde) passe par le réseau Godot (ENet, WebSocket). |
| **Graine aléatoire** (0007) | Les mêmes pannes pour deux équipes : comparaison équitable. |
| **Un serveur Godot sans écran par lobby** (0005) | ENet en salle, WebSocket 443 à distance. |
| **RustFS** (0001) | MinIO est archivé ; l'API S3 standard permet de changer de fournisseur. |
| **Comptes locaux** (0004) | Mots de passe en scrypt. |
| Godot (sans ADR) | Libre (MIT), export Windows autonome, réseau ENet et serveur sans écran intégrés. |
| pgvector (sans ADR) | Recherche vectorielle et plein texte français dans la même base PostgreSQL que les données du jeu, sans base vectorielle en plus. |

## 4. Tests et itérations

**Tests** : 1237 tests rapides (ruff et pytest) au 08/12 ; 1318 tests d'intégration au 07/12 ; évaluations de l'IA, audits métier signés, parcours Godot scriptés, contrôle de l'interface.

| Problème | Avant | Après |
|---|---|---|
| Nombres inventés par les PNJ | 5 à 8 % des répliques | garde-fou : 9 répliques remplacées sur 152, 0 faux positif |
| Audit « vrai et sourcé » (usine) | 10 jeux refusés (19/11) | 3 jeux signés, puis 0 échec automatique (08/12) |
| Jeux valides conçus par l'IA | 2/12 | 11/15 |
| Respect des consignes | 30/50 | 42/50 |
| Finance : partie gagnée sans rien faire | 226/1080 | 0/576 |
| Recherche documentaire supply chain | 34/37 | 38/38 |
| Fausses alertes du vérificateur de faits | 10/10 | 1/10 |

Le 38/38 est sous réserve : il a été atteint avec des lignes d'équivalence ajustées aux questions. **Faiblesse assumée** : le filtre d'injection n'arrête que 4 tentatives sur 9.

## 5. Démonstration

**Scénario de 6 à 8 min** : le formateur génère une partie supply chain et ouvre un lobby ; 2 ou 3 joueurs rejoignent avec l'exe sur d'autres PC ; un PNJ cite un chiffre calculé ; 2 ou 3 semaines se jouent ; débrief, avec la provenance d'un chiffre.

**À préparer** : une répétition en salle ; le pare-feu ouvert ; préchauffer le modèle (le premier appel prend 10 à 20 s) ; fermer les logiciels gourmands ; en finance, préférer la génération sans IA (la conception par l'IA y retombe sur le repli).

**Plan B** : les PNJ répondent avec les faits du moteur si le modèle ne répond pas en 60 s ; « Générer sans IA » ; une vidéo de secours.

# Partie B. Lancer G-mix

Le poste **hôte** fait tourner le serveur (base, IA, API). Les **autres PC** n'ont besoin que du fichier `G-mix.exe`. Les commandes se tapent dans PowerShell, à la racine du dépôt.

## 1. Hôte, la première fois

| Prérequis | Remarque |
|---|---|
| Windows, PowerShell | Chemins entre guillemets (espace dans « Projet IE ») |
| Docker Desktop | Base, Kafka et stockage tournent dans des conteneurs |
| Python 3.14 | Pour l'API ; `.\scripts\setup.ps1` crée le venv, le fichier `.env` et télécharge les images Docker |
| Godot 4.7.2 | Pour construire l'exe ; modèles d'export 4.7.2 dans `%APPDATA%\Godot\export_templates\4.7.2.stable\` |
| Ollama (version 0.40.4 ou plus) | Idéalement une carte NVIDIA (6 Go de VRAM visés) ; sinon l'IA tourne sur le processeur, lentement |

1. `.\scripts\setup.ps1`
2. `.\scripts\check-env.ps1` : liste ce qui bloque (le code de sortie est le nombre de points bloquants).
3. `.\scripts\models.ps1` : télécharge les modèles Ollama du catalogue.

## 2. Hôte, chaque séance

1. Réseau de l'hôte et des joueurs en profil **Privé**.
2. Pare-feu, une fois (PowerShell **en administrateur**) : TCP 8000 (API) et UDP 7000-7049 (parties) :
   `New-NetFirewallRule -DisplayName "G-mix API LAN" -Direction Inbound -Protocol TCP -LocalPort 8000 -Action Allow -Profile Private`
   `New-NetFirewallRule -DisplayName "G-mix parties" -Direction Inbound -Protocol UDP -LocalPort 7000-7049 -Action Allow -Profile Private`
3. Lancer : `.\scripts\start.ps1 -Lan` (ou `-Lan -NoGame` pour ne pas ouvrir le client sur l'hôte). Le script démarre Docker, l'infrastructure, Ollama, l'API et deux traitements de fond, chacun dans sa fenêtre.
4. **Mot de passe provisoire de l'admin** : au tout premier lancement, `start.ps1` crée le compte `admin` et l'affiche en jaune dans cette fenêtre. Il n'est affiché qu'une fois : notez-le. Il est changé à la première connexion.
5. Trouver l'IP de l'hôte : `ipconfig` (adresse IPv4 de la carte Wi-Fi ou Ethernet ; ignorer l'interface WSL).
6. Vérifier depuis un autre poste, dans un navigateur : `http://<IP>:8000/health` (réponse JSON).
7. Créer les comptes formateur et joueurs, soit dans l'application (compte admin, écran formateur), soit en ligne de commande :
   `backend\.venv\Scripts\python -m gmix.tools.create_user --username <id> --role trainer` (ou `player`).

## 3. Construire l'exe

`.\scripts\godot.ps1 -Export` produit `build\windows\G-mix.exe` (106 Mo, autonome). Il est déjà construit le 08/12 : lancé sans écran, il rend le code 0.

## 4. Autres PC

1. Copier ce seul fichier (clé USB ou partage), puis le lancer ; aucune installation de Godot.
2. À la connexion, saisir `<IP de l'hôte>:8000` ; l'adresse est retenue pour la fois suivante.
3. Se connecter avec son compte, puis rejoindre le lobby grâce à son code.

## 5. Arrêt

`stop.cmd` (ou `.\scripts\stop.ps1`) arrête le jeu, l'API, les traitements et les conteneurs ; les données sont gardées.

## 6. Dépannage

| Symptôme | Piste |
|---|---|
| Les autres PC n'atteignent pas l'hôte | Pare-feu non ouvert ou réseau en profil Public ; tester `http://<IP>:8000/health` (et non `/api/v1/health`) |
| `check-env.ps1` signale Docker ou Ollama | Démarrer Docker Desktop, lancer l'application Ollama ; Ollama trop ancien : le mettre à jour puis `.\scripts\models.ps1 -IncludeOptional` |
| Port déjà pris | `check-env.ps1` liste les ports ; la base de G-mix utilise 5433 (5432 reste au PostgreSQL local) |
| Mot de passe admin perdu ou premier PNJ très lent | Créer un autre admin avec `create_user --role admin` ; le premier appel au modèle prend 10 à 20 s |

> **Limites connues.** La connexion depuis l'exe n'a pas encore été essayée à la main. La répétition en réseau local n'est pas faite. Le jeu par Internet n'est pas encore disponible.
