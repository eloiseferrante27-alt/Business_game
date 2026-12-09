# Vidéo de démonstration : scénario et partie de référence (pack usine)

> Rédigé par game-designer le 08/12/2026. Partie jouée avec le moteur réel (`gmix.game.engine`, sans modification).
> Décisions exactes, indicateurs semaine par semaine et verdict : [ai/demo/usine-partie-reference.yaml](../../../ai/demo/usine-partie-reference.yaml).
> Chaque chiffre de ce document vient de ce fichier, donc du moteur, sauf ceux marqués « calcul » (fait à la main à
> partir des valeurs du jeu) ou « indicatif ». Le scénario décrit les écrans par leur fonction (monde 3D, tablette,
> bandeau des indicateurs, dialogue PNJ, débrief), pas leur habillage, qui change avec l'ADR 0015.

## 1. Le scénario

### 1.1 L'entreprise et son environnement

**Métallerie du Val** est une PME qui soude des équipements en acier pour un distributeur de bricolage,
**Brico Distribution**. Elle fabrique un seul produit, l'**étagère murale en acier**, vendue 30 € (valeurs du pack
usine, thème « Équipement en acier » ; ordres de grandeur indicatifs, provenance dans `spec.provenance`).

| Élément | Valeur du jeu |
|---|---|
| Demande du client | 225 étagères par jour en moyenne, une commande par jour, livraison promise à J+2 |
| Usine | 2 lignes identiques de 4 machines : M1 découpe laser (2 min par pièce), M2 pliage (1,5 min), **M3 soudage des équerres (3 min, le goulot)**, M4 ébavurage et perçage (1 min) |
| Journée | 8 h à 16 h, 480 minutes, trois pauses (10 h, 12 h, 14 h ; 40 minutes en tout) |
| Charge | usine chargée à 85 % (niveau « Équilibré ») |
| Matière | tôle d'acier prédécoupée, 120 unités par palette, magasin de 24 places ; 976 unités au départ |
| Produits finis | 225 étagères en stock au départ (un jour de demande) |
| Trésorerie de départ | 39 000 € |
| Coûts | opérateurs 28 € de l'heure (8 960 € par semaine), réparation 75 € de l'heure plus 50 € de dégâts par panne, préventif 50 € par intervention, pièce de rechange 150 € |

Trois fournisseurs vendent la même tôle : un vrai arbitrage coût, délai, fiabilité.

| Fournisseur | Profil | Délai | À l'heure | Prix par unité | Minimum |
|---|---|---|---|---|---|
| Tôlerie de Picardie (Amiens) | rapide | 1 jour | 97 % | 8,96 € | 1 palette |
| Aciers du Rhône (Lyon) | standard | 3 jours | 95 % | 8,00 € | 1 palette |
| Sheet Metal Import (Marseille) | économique | 5 jours | 85 % | 7,04 € | 4 palettes |

La matière est payée à la réception des palettes acceptées ; une commande est un camion de 6 palettes au plus.

### 1.2 Objectifs de la partie (règles affichées par le jeu)

En 6 semaines : **OTIF moyen d'au moins 95 %** (commandes livrées complètes au plus tard le jour promis), **TRS moyen
d'au moins 80 %**, **aucun jour-ligne arrêté faute de matière**, **trésorerie finale d'au moins 90 100 €**, et
**au moins 50 % des pannes attendues au goulot évitées**. La cible de trésorerie vaut le départ plus 60 % du gain du
pilote automatique : 39 000 + 0,6 x (124 128 - 39 000) = 90 077, arrondi à 90 100 € (calcul).

### 1.3 Participants et rôles

Quatre joueurs, plan de rôles à 4 du pack (une action n'a qu'un titulaire ; la tablette grise les actions des autres) :

| Joueur | Rôle (titre du jeu) | Actions | Mission |
|---|---|---|---|
| J1 | Acheteur·se approvisionneur·se | commander la matière | commander à temps, au bon fournisseur |
| J2 | Gestionnaire d'ordonnancement | lancer les OF | lancer les OF au rythme de la demande sans saturer les lignes |
| J3 | Chef·fe de ligne de production | protéger le goulot | faire tourner le goulot le plus longtemps possible |
| J4 | Responsable de maintenance industrielle | préventif, ordre des réparations, pièces de rechange | garder les goulots disponibles au juste coût |
| F | Formateur | crée la partie, ouvre le lobby, fait avancer les semaines (mode manuel) | |

PNJ (dialogue généré par Ollama à partir des seuls faits du moteur ; la formulation varie d'une prise à l'autre, les
faits non) : Claire (directrice du site, exigeante), Sophie (responsable de production, pressée), Inès
(magasinière-cariste, pressée), Paul (commercial du fournisseur, exigeant), Idriss (chef de ligne, sceptique), Karim
(technicien de maintenance, bienveillant), et Noah, Léa, Malik, Maya, Mme Durand.

**Point clé pour les joueurs** : un rôle tenu n'a plus de pilote automatique. Si J4 ne règle pas le préventif, il n'y
en a aucun ; si J2 ne lance pas d'OF, les lignes s'arrêtent (joueurs passifs : OTIF 3,3 %, TRS 0 %, trésorerie
-8 388 €, tous les objectifs manqués).

### 1.4 Étapes d'une semaine

1. Le jeu annonce l'aléa de la semaine (bandeau et PNJ) ; les alertes s'affichent (point de commande, stock fini).
2. Chaque joueur interroge un PNJ, lit sa page de tablette et décide.
3. Chacun se déclare « prêt » ; le formateur fait avancer la semaine (5 jours simulés).
4. Le monde rejoue la semaine (camions, kits, lignes, pannes, expéditions) ; le bandeau affiche les indicateurs.

### 1.5 Déroulé de la partie, décisions et résultats attendus

Aléas tirés par la graine 33, chacun annoncé avant les décisions de sa semaine.

| Semaine | Aléa | Décisions (dans l'ordre de saisie) | Résultat du moteur |
|---|---|---|---|
| 1 | aucun | J4 : réparations « goulots d'abord » ; pièces « toutes les machines, 2 par type » ; préventif « goulot » sur la ligne 1 puis la ligne 2. J2 : OF de 26 lots (ligne 1) et 25 lots (ligne 2). J1 : 1 palette au rapide, puis 6 et 4 palettes au standard. J3 : pas de protection | OTIF 100 %, TRS 86,8 %, 0 rupture, trésorerie 53 692 € ; palette rapide reçue mardi, camions standard jeudi |
| 2 | Commandes exceptionnelles du client (+15 %) | J3 : tampon devant le goulot, ligne 1 puis ligne 2. J2 : 31 et 30 lots. J1 : 6, 6 et 1 palettes au standard | OTIF 100 %, TRS 90,0 %, 1 283 étagères expédiées, trésorerie 70 236 € |
| 3 | Perturbations routières (+25 % de risque de retard) | J3 : tampons retirés (aucune protection), ligne 1 puis ligne 2. J2 : 26 et 25 lots. J1 : 6 puis 4 palettes au standard, sans camion rapide | le camion de 6 palettes arrive **vendredi au lieu de jeudi** ; celui de 4 arrive jeudi ; **0 rupture**, OTIF 100 %, trésorerie 84 179 € |
| 4 | Hausse de l'acier (+10 %, durable) | J2 : 25 et 24 lots. J1 : 6, 6 et 2 palettes au standard, **au prix d'avant la hausse** (8,00 €) | magasin rempli (14 palettes reçues jeudi), OTIF 100 %, trésorerie 95 153 € |
| 5 | aucun | J2 : 26 et 25 lots. J1 : un seul camion de 6 palettes (8,80 € l'unité) | 4 pannes dont une au goulot, aucune pièce manquante, OTIF 100 %, trésorerie 113 300 € |
| 6 | Vague de chaleur (pannes 40 % plus fréquentes) | J2 : 23 et 22 lots (dernière semaine, pas de stock fini inutile). J1 : aucune commande. J4 : réglages gardés | 4 pannes, **aucune sur le goulot**, OTIF 100 %, TRS 80,3 %, trésorerie finale **137 418 €** |

### 1.6 Résultat final idéal (débrief du moteur)

| Critère | Objectif | Résultat | Verdict | Pilote automatique (même graine) |
|---|---|---|---|---|
| OTIF moyen | >= 95 % | 100 % | atteint | 100 % |
| TRS moyen | >= 80 % | 86,4 % | atteint | 86,9 % |
| Jours-ligne sans matière | <= 0 | 0 | atteint | 0 |
| Trésorerie finale | >= 90 100 € | 137 418 € | atteint | 124 128 € |
| Pannes évitées au goulot | >= 50 % | 69,2 % | atteint | 55,9 % |

Verdict : **gagnant**, tous les critères atteints. L'équipe finit 13 290 € au-dessus du pilote automatique (calcul :
137 418 - 124 128), avec 6 927 étagères expédiées, 90 en stock et 64 unités de tôle restantes (calcul : 1 144 - 1 080)
en fin de partie, soit presque aucun stock inutile. Le TRS est 0,5 point sous celui du pilote : à expliquer honnêtement
(voir 3.2).

## 2. Tournage : déroulé chronologique (durée cible totale : 9 min 40)

**Tournage et montage (08/12/2026).** Outil : `godot/scenes/tools/demo_run/` ; scripts `scripts/record-demo.ps1` (tournage) et `scripts/edit-demo.ps1 -Dir <dossier>` (montage).

| Étape | Fonctionnement |
|---|---|
| Tournage | Chaque client Godot enregistre sa propre image (Movie Maker, AVI 1920x1080, 30 images/s). Les fenêtres s'ouvrent hors écran : le PC reste utilisable. |
| Conversion | Les AVI deviennent des mp4 h264 dans `build\video\<horodatage>\`, avec `timeline.json` et les fichiers de synchronisation `sync_*.json`. |
| Montage | Mises en page `focus` (écran principal) et `grid` (2 écrans côte à côte, nom du rôle dessous) ; fondus de 0,5 s ; plans figés raccourcis (`-FreezeSeconds`, 3 s par défaut) ; curseur dessiné dans le jeu (montre chaque action) et badges en haut à gauche (★ Formateur, ♟ Joueur et son rôle) ; pas de sous-titres. |
| Résultat | La vidéo est dans `build\video\20261209-001127\`. |

Préparation : partie créée par l'API avec les paramètres de `config.params` du YAML (graine 33, voir 4), lobby en mode
manuel, quatre postes connectés (J1 à J4) et le poste du formateur. **J1 saisit ses commandes dans l'ordre exact du
YAML** : le retard des camions est tiré par numéro de commande ; une commande en plus ou dans un autre ordre change
la suite de la partie (pas d'annulation possible : il faudrait recréer la partie). L'ordre entre joueurs, lui,
n'importe pas.

### Séquence 1 : introduction (0:00 à 0:45)

- Écran : monde 3D de l'usine (vue d'ensemble : réception, magasin, deux lignes, emballage, entrepôt), puis fiche de
  la partie (pitch).
- Voix off : le pitch du jeu (champ `pitch` du YAML), les trois fournisseurs, le goulot M3.
- Action : J1 s'approche de Claire (direction). Question : « Quels sont nos objectifs ? » Faits dits : il reste
  6 semaines ; objectifs OTIF 95 %, TRS 80 %, trésorerie d'au moins 90 100 €.

### Séquence 2 : lancement (0:45 à 2:15)

- Écran : liste des jeux du formateur (fiche : Équilibré, 6 semaines, 2 à 6 joueurs, graine 33), création du lobby,
  salle d'attente (le plan à 4 rôles s'affiche, chaque joueur choisit son rôle), démarrage.
- Écran : tablette de chaque joueur, semaine 1. Alerte : « Matière : 9 palettes en stock, 0 en commande, point de
  commande 13. »
- Actions et PNJ :
  - J1 interroge Inès : « Il nous reste combien de matière ? » Faits : 9 palettes, point de commande 13, il faut
    commander ; magasin 9 sur 24 places.
  - J4 règle : réparations « goulots d'abord », pièces « toutes les machines, 2 par type », préventif « goulot » sur
    la ligne 1 puis la ligne 2. Phrase clé : « Si je ne règle rien, il n'y a aucun préventif. »
  - J2 lance 26 lots sur la ligne 1 et 25 sur la ligne 2 (calcul affiché à l'oral : 1 125 étagères ÷ 92 % de bons,
    environ 1 220, soit 51 lots de 24).
  - J1 commande 1 palette au rapide, puis 6 et 4 palettes au standard : « Les lignes consomment environ 300 unités par
    jour, nos 976 ne tiennent pas jusqu'à jeudi : une palette rapide arrive mardi. »
  - J3 vérifie la charge (85 %) et ne protège pas le goulot : « Tant que la demande reste sous le débit du goulot,
    c'est le marché qui limite. »
  - Les quatre joueurs passent « prêts », le formateur avance la semaine.

### Séquence 3 : déroulement (2:15 à 4:00)

- Écran : monde 3D pendant la semaine 1 (camion rapide mardi, kits livrés aux lignes, panne du goulot de la ligne 1
  mardi et passage de Karim, camions standard jeudi, expéditions vers le client), puis bandeau des indicateurs.
- Résultat à montrer : OTIF 100 %, TRS 86,8 %, 0 rupture, trésorerie 53 692 € (départ 39 000 €).
- PNJ : J4 interroge Karim. Faits : « M3 · Soudage des équerres a perdu 63 minutes en panne », 1 panne au total,
  préventif : 2 faits.
- Voix off : la boucle d'une semaine (aléa annoncé, décisions, simulation, indicateurs).

### Séquence 4 : situations et décisions, les imprévus (4:00 à 7:30)

- **Semaine 2, pic de demande (1:00).** Alerte « Aléa annoncé : Commandes exceptionnelles du client ». J2 interroge
  Sophie. Faits : la demande grimpe de 15 % ; « Stock fini et en-cours à 177, sous le minimum de 225 : lancer des
  ordres. » Décisions : J2 lance 31 et 30 lots ; J1 commande 6, 6 et 1 palettes ; J3 pose un tampon devant le goulot
  des deux lignes (« la charge monte à 98 %, le goulot devient la contrainte »). Résultat : OTIF 100 %, TRS 90,0 %,
  1 283 étagères expédiées.
- **Semaine 3, perturbations routières (1:00).** J1 interroge Paul. Faits : 25 % de risque de retard en plus.
  Décision de J1 : deux camions standard (6 puis 4 palettes), pas de rapide : « Notre stock couvre près de 4 jours :
  un jour de retard passe. » J3 retire les tampons (loi de Little : plus d'encours, plus d'attente). Monde 3D :
  le camion de 4 palettes arrive jeudi, celui de 6 **vendredi à 8 h 48, avec un jour de retard**. Résultat : 0 rupture,
  OTIF 100 %.
- **Semaine 4, hausse de l'acier (0:40).** J1 interroge Paul. Faits : les prix augmentent de 10 %. Décision : 6, 6
  et 2 palettes au standard, au prix d'avant (le prix est figé à la commande). Résultat : 14 palettes reçues jeudi.
- **Semaine 5, en accéléré (0:20).** Inès : « Magasin : 14 palettes sur 24 places » ; Paul : « Nos prix ont augmenté
  de 10 % depuis le début. » J1 n'achète qu'un camion (6 336 €). 4 pannes, aucune pièce manquante.
- **Semaine 6, vague de chaleur (0:30).** J4 interroge Karim. Faits : pannes 40 % plus fréquentes ; « M3 · Soudage
  des équerres (2 lignes) : 2 panne(s) depuis le début, 5,3 attendue(s) sans entretien d'après son MTBF. » J4 garde
  ses réglages ; J2 lance 23 et 22 lots ; J1 n'achète rien. Monde 3D : 4 pannes lundi et mardi, aucune sur le goulot.
  Résultat : OTIF 100 %, TRS 80,3 %, trésorerie 137 418 €.

### Séquence 5 : résultats et performances (7:30 à 9:00)

- Écran : débrief (indicateurs finaux et verdicts, courbes par semaine, aléas, bilan du préventif et des pièces,
  journal des décisions par joueur, notions et leurs sources).
- À montrer : les cinq critères atteints (tableau 1.6) ; trésorerie de 39 000 à 137 418 € ; 2 pannes du goulot pour
  6,5 attendues ; pièces : 11 utilisées, aucune panne n'a attendu sa pièce ; aléas des semaines 2, 3, 4 et 6.
- Voix off : comparaison avec le pilote automatique (124 128 €) et avec des joueurs passifs (tout raté).
  Lire la leçon du moteur telle quelle : l'écart des pannes du goulot « reste dans les variations du hasard » ;
  ne pas dire que le préventif a évité 69 % des pannes (voir 5).

### Séquence 6 : conclusion (9:00 à 9:40)

- Écran : monde 3D, vue d'ensemble, puis logo.
- Voix off : ce que la partie a fait pratiquer (tableau 3.1) ; un générateur sans modèle, la même graine donne la même
  partie ; les PNJ ne disent que les faits calculés par le moteur.

## 3. Bilan pédagogique

### 3.1 Objectifs pédagogiques observables

| Objectif (Bloom) | Où il se voit | Notion et fiche du corpus |
|---|---|---|
| Appliquer le point de commande (appliquer) | J1 commande à l'alerte « point de commande 13 » ; 0 jour-ligne sans matière | point_de_commande, wikipedia-en-reorder-point |
| Choisir un fournisseur selon coût, délai et fiabilité (évaluer) | semaine 1 : rapide pour combler, standard pour le volume ; semaine 3 : stock plutôt que rapide | delai_et_fiabilite et stock_de_securite, wikipedia-fr-stock-de-securite |
| Calculer un besoin de fabrication avec le rendement cumulé (appliquer) | J2 : 1 125 ÷ 0,922 = 1 220 (51 lots) ; part de bons moyenne 92,2 % | rendement_en_cascade, wikipedia-en-rolled-throughput-yield |
| Analyser l'effet d'un pic sur le goulot (analyser) | semaine 2 : charge 98 %, OTIF tenu à 100 % | goulot, wikipedia-fr-theorie-des-contraintes ; charge_et_attente, wikipedia-en-kingman-s-formula |
| Justifier le préventif d'un équipement qui s'use (évaluer) | 2 pannes du goulot pour 6,5 attendues ; aucune pendant la vague de chaleur | pannes_par_usure, wikipedia-en-reliability-centered-maintenance ; maintenance_preventive, wikipedia-en-maintenance |
| Mesurer la performance de livraison (comprendre) | OTIF 100 % chaque semaine | otif, wikipedia-en-supply-chain-operations-reference |

Sources (ligne « > Source : » des fiches de knowledge/supply-chain/) : Wikipédia (en) « Reorder point », révision
1361046588 ; Wikipédia (fr) « Stock de sécurité », révision 209683581 ; Wikipédia (en) « Rolled throughput yield »,
révision 1313806052 ; Wikipédia (fr) « Théorie des contraintes », révision 237231287 ; Wikipédia (en) « Kingman's
formula », révision 1322269537 ; Wikipédia (en) « Theory of constraints », révision 1380318896 (tampon) ; Wikipédia
(en) « Little's law », révision 1370351232 ; Wikipédia (en) « Reliability-centered maintenance », révision 1318353310 ;
Wikipédia (en) « Maintenance », révision 1380603447 ; Wikipédia (en) « Supply chain operations reference », révision
1378804368 ; Wikipédia (fr) « Taux de rendement synthétique », révision 234398211 ; NIST/SEMATECH e-Handbook, § 8.1.6.2
« Weibull » (forme 2 du goulot : usure).

Calculs utiles à l'oral (à partir des valeurs du jeu) : rendement cumulé 0,98 x 0,99 x 0,97 x 0,98 = 0,922 ; takt time
par ligne 440 min ÷ 112,5 = 3,9 min, 3,4 min pendant le pic, pour un goulot à 3 min ; charge du pic 85 % x 1,15 = 98 %.

### 3.2 Simulations de test (graine 33, même configuration, une décision changée à la fois)

| Variante | OTIF | TRS | Ruptures | Trésorerie | Pannes évitées | Lecture |
|---|---|---|---|---|---|---|
| **Partie retenue** | 100 | 86,4 | 0 | 137 418 | 69,2 | |
| Sans achat avant la hausse | 100 | 86,4 | 0 | 137 034 | 69,2 | l'achat anticipé rapporte 384 € |
| Camion rapide en plus en semaine 3 | 100 | 86,4 | 0 | 137 060 | 69,2 | assurance de 358 € non utile ici |
| Pièces pour les goulots seuls | 100 | 84,0 | 0 | 138 023 | 69,2 | TRS 77,1 et 74,8 % en semaines 5 et 6 : les autres machines attendent leur pièce |
| Sans tampon au pic | 100 | 86,4 | 0 | 137 418 | 69,2 | tampon : +0,3 point de TRS en semaine 2 seulement, effet faible |
| Relève des pauses permanente (ligne 1) | 100 | 84,7 | 0 | 136 857 | 69,7 | moins bon : la demande, pas le goulot, limite l'usine |
| Préventif sur toutes les machines en semaine 6 | 100 | 86,4 | 0 | 137 355 | 69,2 | 63 € de plus, rien de changé |
| Pilote automatique (aucun rôle tenu) | 100 | 86,9 | 0 | 124 128 | 55,9 | |
| Joueurs passifs (4 rôles, aucune décision) | 3,3 | 0 | 0 | -8 388 | 0 | tous les critères non atteints |

Le TRS du pilote est un peu meilleur (86,9 %) ; explication probable, non mesurée (à vérifier) : il lance ses OF
chaque jour simulé quand le stock fini passe sous un jour de demande, alors que les joueurs lancent la semaine en une
fois. Recherche faite sur les graines 1 à 120 (aléas
fréquents) : la graine 33 réunit quatre aléas de trois modules différents et une semaine 1 et 5 sans aléa.

## 4. Reproductibilité

Commande (depuis `backend`, script de rejeu laissé hors dépôt dans le scratchpad de la session, à reprendre par
moteur-jeu ou devops s'il doit être versionné) : `.venv\Scripts\python replay_reference.py ..\ai\demo\usine-partie-reference.yaml`.
Deux rejeux le 08/12/2026 : « IDENTIQUE » deux fois, empreintes `history` 1a5e6d3ff504… et `public_state`
48fcf75e83f5…, verdicts identiques au YAML.

Conditions : mêmes `config.params` (graine 33, agent direction compris), plan à 4 rôles, décisions dans l'ordre du
YAML, aucune action du formateur dans les modules (une action du formateur rend le module « joué » la semaine
concernée). La formulation des répliques des PNJ (Ollama) varie ; les faits qu'ils citent sont ceux du YAML.

## 5. Défauts et manques constatés (non corrigés, à confier)

1. **Graine absente de l'écran de création** (godot-dev) : l'écran n'envoie pas `seed` ; la partie de référence se
   crée par l'API (`POST /games` avec `config.params`). Sans champ graine, la séquence 2 ne peut pas montrer la
   création de cette partie-là.
2. **Pas d'annulation d'une commande de matière** (moteur-jeu, backend-api) : une erreur de saisie de J1 décale les
   numéros de commande, donc le tirage des retards ; il faut recréer la partie. Un outil « rejouer le YAML jusqu'à la
   semaine N » sur un lobby aiderait le tournage (devops ou backend-api).
3. **Briefings après la fin** (moteur-jeu) : partie terminée, Claire dit encore « Il reste 1 semaine(s) », Inès
   « il faut commander », Sophie « lancer des ordres ». Ne pas filmer les PNJ après la semaine 6.
4. **Aléa cité hors de ses modules** (moteur-jeu ou ia-runtime) : Paul, commercial du fournisseur, annonce la vague de
   chaleur dans l'atelier et les commandes exceptionnelles du client.
5. **Leçon et critère contradictoires** (moteur-jeu et game-designer) : le critère « Pannes évitées au goulot » affiche
   69,2 % atteint, la leçon dit qu'on ne peut pas dire combien le préventif en a évité. Corrigé le 08/12/2026
   (ai/packs/usine.yaml, règle du critère) : le critère est l'écart brut attendues - observées, que le bilan
   n'attribue au préventif qu'au-delà de 2 racine(attendues) (ici 4,5 < 5,1).
6. **Client muet** : en début de semaine toutes les commandes sont livrées ; Mme Durand ne dit que « 0 commande(s)
   attendue(s) chez nous », sans intérêt à l'écran.
7. À vérifier avec moteur-jeu : la hausse de l'acier ne touche pas les commandes passées pendant sa semaine
   d'annonce (`cost_index` appliqué à l'avance de la semaine). Le scénario s'en sert comme d'un achat anticipé,
   réaliste, mais la règle n'est écrite nulle part pour les joueurs. Vérifié et écrit le 08/12/2026 dans le texte
   de l'aléa (ai/packs/usine.yaml) : les commandes de la semaine de l'aléa, joueurs et pilote, gardent l'ancien prix.
8. À vérifier avec godot-dev : vitesse de lecture de la chronologie dans le monde 3D et possibilité d'accélérer
   (semaine 5 en 20 secondes).
9. Débrief : les notions carte_p et rotation_fifo apparaissent alors qu'aucun module ne les joue (notions d'agents ;
   game-designer, ai/packs/usine.yaml).
