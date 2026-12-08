# Script oral de la démo (vidéo de 4 min 25 s)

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
Deux domaines : supply chain, et finance d'entreprise. Je vous montre une partie d'usine.

## Vidéo (≈ 4 min 25 s, 650 mots au plus)

| Repère ≈ | À l'écran | À dire |
|---|---|---|
| 0:00 | Connexion, puis fiche du jeu « Métallerie du Val » | Je me connecte. Les comptes sont créés dans l'application, mots de passe en scrypt, un hachage lent. Trois rôles : joueur, formateur, admin. Le jeu : une PME d'acier, six semaines. |
| 0:17 | « Mes sessions », paramètres : niveau, 6 semaines, aléas | Le formateur règle secteur, difficulté, durée, aléas. Le jeu est assemblé sans modèle d'IA, à partir d'un pack validé. Des contrôles automatiques vérifient qu'il est jouable. |
| 0:24 | « Jeu généré », pilote automatique | Le moteur joue seul une partie de référence. C'est le score à battre. |
| 0:31 | Lobby, un coéquipier rejoint, le formateur lance | Chaque lobby a son serveur de partie, sans écran. En salle, c'est du réseau local. Le jeu à distance est prévu, pas encore éprouvé. |
| 0:38 | Trois fournisseurs, alertes de la semaine 1 | Chaque valeur porte sa provenance : sourcée, calibrée ou exemple. C'est l'exigence numéro un : des connaissances vraies. |
| 1:06 | Maintenance : réglages, rôle tenu | Un rôle tenu n'a plus de pilote automatique. Les rôles se répartissent les actions : une action, un titulaire. |
| 1:20 | Les joueurs vont voir les personnages | Les personnages tournent sur Ollama, en local. Ils ne disent que les faits calculés par le moteur, et se souviennent des échanges. Un garde-fou remplace les nombres inventés. |
| 1:40 | Achats : stock, camions | Chaque réponse s'appuie sur l'état réel de la partie. Pas de rupture sur cette semaine. |
| 2:00 | Semaine 1 simulée : bandeau d'indicateurs | Une semaine se calcule en quelques millisecondes. Des fonctions pures, appelées sous verrou. OTIF, livraison complète à l'heure, et TRS, taux d'utilisation des machines. |
| 2:27 | Semaine 2, pic de demande, décisions transmises | La décision d'un joueur passe par le serveur de la partie, vers les autres écrans. Les indicateurs sont recalculés par le moteur. |
| 3:06 | Perturbations routières, les quatre rôles réagissent | Les aléas viennent d'une graine. Deux équipes subissent les mêmes pannes : comparaison équitable. |
| 3:26 | Poste de l'acheteur, rejeu de la tablette | La tablette rejoue la semaine : camions, pannes, expéditions. |
| 3:44 | Débrief : verdicts, courbes, aléas, sources | Le débrief affiche les cinq critères, les décisions et les sources. Ici : OTIF 100 %, TRS 86,4 %, trésorerie 137 418 €, verdict gagnant. |
| 3:59 | Leçon du moteur, comparaison au pilote | La leçon est lue telle quelle, même quand elle est prudente : l'écart sur les pannes reste dans le hasard. Le pilote finit à 124 128 €. |
| 4:07 | Retour au monde, rejeu semaine 6 | On revient dans l'usine, et on rejoue la dernière semaine. |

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
