# Script oral de la démo (vidéo de 4 min 22 s)

Repères en « ≈ m:ss » : le carton d'introduction peut décaler le tout de quelques secondes. Sources : docs/soutenance/bloc1-prototype.md, docs/etat-des-fonctions.md, ADR 0004, 0005, 0006, 0013 à 0018, docs/soutenance/video/scenario.md.

## Points clés à retenir

- Un formateur décrit son jeu ; **le jeu est assemblé sans modèle d'IA** puis contrôlé automatiquement.
- **L'IA conçoit, le moteur calcule** : les personnages ne disent que des faits calculés, et gardent la mémoire des échanges.
- **Exigence n° 1** : connaissances vraies et sourcées ; ce qui n'est pas sourcé est affiché.
- Pile **locale** : Ollama, Kafka, PostgreSQL, Godot ; un serveur de partie par lobby.
- Preuves : parcours scriptés du vrai client, 1237 tests rapides ; **limite assumée** : pas encore testé en salle avec de vrais joueurs.

## Ouverture (environ 30 s, avant de lancer la vidéo)

Un formateur qui veut un business game doit aujourd'hui modifier un fichier JSON, sans écran. Le joueur est seul, sans compte, et aucun chiffre n'est sourcé.
G-mix répond à ça : un générateur de business games dans un mini monde 3D.
Le formateur choisit ses paramètres. Une IA locale aide à concevoir, un moteur de règles calcule, des personnages répondent.
Deux domaines : supply chain, et finance d'entreprise. Je vous montre une partie d'usine : le curseur montre l'action en cours, le badge en haut à gauche dit quel écran on voit (formateur ou joueur).

## Vidéo (≈ 4 min 22 s, 650 mots au plus)

| Repère ≈ | À l'écran | À dire |
|---|---|---|
| 0:00 | Connexion, carton « une partie complète » | Je me connecte. Les comptes sont créés dans l'application, mots de passe en scrypt, un hachage lent. Trois rôles : joueur, formateur, admin. |
| 0:09 | Fiche du jeu « Métallerie du Val », paramètres | Une PME d'acier, six semaines. Le formateur règle secteur, difficulté, durée, aléas. Le jeu est assemblé sans modèle d'IA, à partir d'un pack validé, et contrôlé automatiquement. |
| 0:52 | Poste de Yanis, maintenance | Chaque rôle a son poste. Un rôle tenu n'a plus de pilote automatique : une action, un titulaire. Chaque valeur porte sa provenance : sourcée, calibrée ou exemple. C'est l'exigence numéro un. |
| 1:18 | Poste de Camille, achats | Achats : stock, fournisseurs, camions. |
| 1:50 | Poste de Sacha, chef de ligne | Dernier poste : la ligne de production. |
| 1:53 | Tous prêts, le formateur simule la semaine | Une semaine se calcule en quelques millisecondes : fonctions pures, appelées sous verrou. Chaque lobby a son serveur de partie ; en salle, réseau local. Le jeu à distance est prévu, pas encore éprouvé. |
| 2:14 | Le formateur va voir Karim | Les personnages tournent sur Ollama, en local. Ils ne disent que les faits calculés par le moteur, et se souviennent des échanges. Un garde-fou remplace les nombres inventés. |
| 2:43 | Réponses de la chef de ligne, puis de l'acheteuse | Pic de demande : la charge passe de 85 à 98 %. Chaque réponse s'appuie sur l'état réel de la partie. |
| 2:54 | Semaine 2 simulée | OTIF, livraison complète à l'heure, 100 %. TRS, utilisation des machines, 90 %. Aucune rupture. |
| 3:17 | Retour au poste de Camille | La décision passe par le serveur de la partie, vers les autres écrans. |
| 3:26 | Semaine 3 simulée | Indicateurs recalculés par le moteur : OTIF 100 %, TRS 88,3 %. |
| 3:35 | Semaines 5 et 6 en accéléré, vague de chaleur | Les aléas viennent d'une graine : deux équipes subissent les mêmes pannes, comparaison équitable. |
| 3:39 | Débrief : verdicts, courbes, aléas, décisions, sources | Le débrief affiche les critères, les décisions et les sources. La leçon du moteur est lue telle quelle, même prudente. Fin de partie (partie de référence, graine 33) : OTIF 100 %, TRS 86,4 %, trésorerie 137 418 €, pannes évitées 69,2 %, verdict gagnant ; le pilote finit à 124 128 €. |
| 4:11 | « Ce que la partie a fait pratiquer » | Une partie, reproductible. |

## Clôture (environ 30 s)

- Prochaines étapes. Thèmes créés par l'IA à partir de la demande du formateur : proposé, pas commencé (ADR 0017). Passage à l'échelle : cible d'une vingtaine de joueurs, non atteinte, car les dialogues passent un par un sur la carte graphique (ADR 0018, proposé). Aussi : l'onglet IA de l'admin, et la fiabilité de génération complète (ADR 0014, 0015).
- Méthode. Décisions écrites en ADR, une équipe d'agents spécialisés par dossier, des tests automatiques et des audits métier signés.
- Limite. Pas encore testé en vraie salle avec de vrais joueurs : c'est la prochaine répétition.
- Merci. Des questions ?

## Points retirés ou incertains

- Jeu à distance : conçu (ADR 0005), pas encore disponible ; dit comme tel.
- Filtre d'injection : seulement 4 attaques arrêtées sur 9 (faiblesse assumée) ; à citer si le jury demande.
- Recherche documentaire 38/38 : sous réserve, atteint avec des lignes d'équivalence ajustées.
- TRS du pilote (86,9 %) légèrement au-dessus de l'équipe (86,4 %) : ne pas le cacher si demandé.
- Vitesse « quelques millisecondes » et 1237 tests : repris de bloc1-prototype.md (08/12).
