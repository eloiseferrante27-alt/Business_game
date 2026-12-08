# État des fonctions : ce qui ne marche pas encore et ce qu'il faut ajouter

Date : 08/12/2026. Relevé fait le 08/12 ; chaque ligne renvoie à sa source. Une mention « à vérifier » signale un fait
repris du brief et non retrouvé dans les documents du dépôt.

Priorité : **haute** = bloque la démo ou la justesse ; **moyenne** = gêne l'usage ; **basse** = confort.

## 1. Corrigé récemment (08/12)

| Fonction | Ce qui a changé | Source |
|---|---|---|
| Mode d'avancée « Manuelle » ou « Auto » | n'était pas transmis au serveur ; corrigé ou en cours de correction | ADR 0015, étape 7 |
| « Générer sans IA » | était masqué ; corrigé ou en cours | ADR 0015, point 2 |
| Rejeu de la semaine dans la tablette | corrigé ou en cours | ADR 0015, étape 6 |
| Retour au monde après la partie | corrigé ou en cours | à vérifier |
| Champ graine | corrigé ou en cours | à vérifier |

## 2. Menus et écrans du client : encore manquants

Plan : ADR 0015, lots 1 (client seul) et 2 (client et API), lot 3 avec l'ADR 0016 (à écrire).

| Manque | Utilité | Priorité |
|---|---|---|
| Annuler une conception IA en cours | l'utilisateur est bloqué tant qu'elle tourne | haute |
| Critères et verdict visibles en cours de partie | le joueur ne sait pas où il en est (EX-27) | haute |
| Page de pilotage du formateur | suivre sa session | haute |
| Saisie des décisions (curseur, choix multiple, texte libre) | aujourd'hui, décisions limitées (ADR 0016 à écrire) | haute |
| Sessions et groupes : clore, supprimer, exclure un joueur | gérer une salle | moyenne |
| Mes jeux : supprimer, dupliquer, archiver | la liste ne fait que grandir | moyenne |
| Mémoire des agents pour le formateur | voir ce que les PNJ retiennent | moyenne |
| Outil « Fiche » des notions | relire une notion dans le monde | moyenne |
| Comptes (admin) : changer le rôle, désactiver, réinitialiser le mot de passe | gérer les utilisateurs | moyenne |
| Profil : changer son mot de passe | sécurité de base | moyenne |
| Mode créateur : éditer la grille, ajouter des modules ou des assets (ADR 0016) | personnaliser le monde | moyenne |
| Réglages : palette, plein écran, se déconnecter en jeu | confort | basse |
| Logo sur l'accueil | identité G-MIX (ADR 0015) ; licence du logo à confirmer | basse |

## 3. Génération des jeux

| Manque | Détail | Priorité |
|---|---|---|
| Fiabilité de la génération (ADR 0014, accepté) | fait : contrat de vérification et outil Godot ; reste : contrôles F1 à F10 complets, réparations par l'IA, annulation, reprise après redémarrage, écran de suivi | haute |
| Onglet IA de l'admin (ADR 0015) | choisir Ollama ou une API externe pour toutes les tâches sauf les embeddings ; conçu, rien côté API ni écran | moyenne |
| Thèmes personnalisés des formateurs (ADR 0017, proposé) | conçu, pas commencé | moyenne |
| Finance : conception par l'IA | retombe toujours sur la version de secours (100 % des parties, à cause du contrôle des faits) ; le parcours IA n'apporte rien en finance (D3-16, non bloquant) | moyenne |
| Outil « ce que la partie ne couvre pas » | oublie le TRI, le délai de récupération et la défaillance d'un client (D3-7) | basse |

## 4. Jeu : moteur et contenu

| Manque | Détail | Priorité |
|---|---|---|
| Taux de pénalités de retard (finance) | à relire au 1er janvier 2027 ; audit à refaire | haute |
| RAG supply chain : 38/38 sous réserve | atteint par des lignes d'équivalence ajustées aux questions (blocages.md) | haute |
| Monde 3D | ne rejoue pas la semaine (camions, pannes) : mise à jour en fin de tour seulement | moyenne |
| Annulation d'une commande de matière | impossible | moyenne |
| Satisfaction et pénalité client (pack usine) | la cliente ne parle que de ses commandes | moyenne |
| Champ `verdict` dans le débrief de l'API | absent | moyenne |

## 5. Réseau, déploiement, sécurité

| Manque | Détail | Priorité |
|---|---|---|
| Partie en LAN en vraie salle | jamais répétée (docs/repetition-lan.md) | haute |
| Connexion depuis l'exe sur un autre PC | jamais testée ; essai en VM inachevé (à vérifier) | haute |
| Capacité d'une vingtaine de joueurs (EX-36) | non atteinte : dialogues un par un sur la carte graphique ; la démo vise 3 à 6 joueurs | moyenne |
| Filtre d'injection | 4 tentatives arrêtées sur 9 (à vérifier ; blocages.md cite 5 manquées sur 8 avant le garde-fou du 27/11) | moyenne |
| Jeu par Internet (ADR 0005) | pas encore disponible ; hébergement à choisir (blocages.md) | basse |
| Licence du logo G-MIX | à confirmer par écrit (à vérifier) | moyenne |

## 6. Ce qu'il faudrait ajouter (liste priorisée)

| Priorité | Ajout | Plan |
|---|---|---|
| Haute | Terminer la fiabilité de génération : F1 à F10, réparations IA, annulation, reprise, suivi | ADR 0014 |
| Haute | Lots 1 et 2 des menus (annuler la conception, critères, pilotage, sessions, comptes, profil) | ADR 0015 |
| Haute | Écrire l'ADR 0016, puis saisie des décisions | ADR 0015 lot 3 |
| Haute | Relire les taux de pénalités au 01/01/2027 ; lever ou garder la réserve du RAG 38/38 | blocages.md |
| Haute | Répéter le LAN en salle ; tester l'exe depuis un autre PC | docs/repetition-lan.md |
| Moyenne | Onglet IA et API externes | ADR 0015 |
| Moyenne | Thèmes personnalisés | ADR 0017 |
| Moyenne | Mode créateur | ADR 0015 lot 3 |
| Moyenne | Satisfaction client, annulation de commande, champ `verdict`, rejeu 3D complet | moteur, API, client |
| Moyenne | Renforcer le filtre d'injection ; confirmer la licence du logo | blocages.md |
| Basse | Compléter l'outil des manques (TRI, récupération, défaillance) ; réglages ; logo | D3-7, ADR 0015 |
| Basse | Jeu par Internet | ADR 0005 |

Passage à l'échelle (capacité, EX-36) : voir l'ADR 0018 « Passage à l'échelle », en cours d'écriture par l'architecte
(`docs/decisions/0018-*`, fichier absent le 08/12).

## 7. Défauts relevés pendant la préparation de la vidéo

À compléter : la liste des fonctions retirées de la vidéo parce qu'elles échouaient viendra de godot-dev.
Défauts déjà connus : voir la section 4 (monde 3D qui ne rejoue pas la semaine, pas d'annulation de commande,
pas de satisfaction client, pas de `verdict` dans le débrief).
