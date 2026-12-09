# Calibrage des scénarios « Tenir le service sous tension »

Mesure du 09/12/2026 avec le moteur réel. Commande :

```
cd backend && .venv/bin/python -m gmix.tools.calibrate_learning <scénario>
```

Méthode : chaque scénario est joué sur la même spec (même graine, mêmes aléas) avec les politiques suivantes.

- **Pilote automatique** : il joue toutes les actions.
- **Inactif** : tous les rôles sont tenus et aucune décision n'est prise.
- **Mauvaises décisions explicites** : une seule action est faussée, réappliquée chaque semaine comme le ferait un joueur obstiné ; le pilote garde le reste.
  - aucune commande de matière ;
  - commande hebdomadaire maximale chez l'offre la moins fiable ;
  - lancement massif d'ordres de fabrication (40 lots par ligne) ;
  - préventif supprimé ;
  - aucune pièce de rechange.

Les mesures viennent du moteur : historique, `state.last.costs`, verdicts des critères.

## Niveau découverte : `tenir_service`

Paramètres : découverte, 6 semaines, graine 7, plan S2 `retard_transport` et S4 `commande_exceptionnelle`. Décision pédagogique du 09/12 : ce niveau reste tel quel.

| Politique | OTIF moyen | Jours-ligne en rupture | Ventes perdues | Pannes au goulot | Coûts | Trésorerie finale | Critères atteints |
|---|---|---|---|---|---|---|---|
| Pilote automatique | 100 % | 0 | 0 | 0 | 110 459 € | 149 760 € | 5/5 |
| Inactif | 5,5 % | 0 | 6 153 | 0 | 53 802 € | 8 567 € | 0/5 |
| Aucune commande de matière | 26,7 % | 52 | 5 047 | 0 | 54 402 € | 41 147 € | 1/5 |
| Achat maximal au moins fiable | 46,7 % | 41 | 3 272 | 0 | 78 845 € | 113 845 € | 2/5 |
| Lancement massif d'OF | 100 % | 0 | 0 | 1 | 122 492 € | 137 727 € | 5/5 |
| Préventif supprimé | 100 % | 0 | 0 | 3 | 110 685 € | 149 535 € | 4/5 |
| Aucune pièce de rechange | 100 % | 0 | 0 | 0 | 109 849 € | 150 369 € | 5/5 |

Lecture :

- Seules les erreurs d'approvisionnement sont sanctionnées : rupture, OTIF et trésorerie.
- Les décisions sur les machines (préventif, pièces) et sur le flux (surproduction) ont un effet mesuré faible ou nul.

C'est cette insensibilité, et non le score de 100 % du pilote, qui justifie une seconde variante.

## Niveau confirmé : `tenir_service_confirme`

Seuls des réglages autorisés ont changé : difficulté experte (charge plus forte, livraison au lendemain) et un aléa de plus dans le plan (S3 `vague_de_chaleur`, durée de bon fonctionnement des machines × 0,7). Même graine et mêmes objectifs pour l'approvisionnement et la coordination ; l'objectif maintenance remplace celui du goulot.

| Politique | OTIF moyen | Jours-ligne en rupture | Ventes perdues | Pannes au goulot | Coûts | Trésorerie finale | Critères atteints |
|---|---|---|---|---|---|---|---|
| Pilote automatique | 100 % | 0 | 0 | 14 | 133 344 € | 111 966 € | 4/4 |
| Inactif | 0 % | 0 | 6 901 | 0 | 57 654 € | −26 156 € | 0/4 |
| Aucune commande de matière | 16,7 % | 52 | 5 944 | 5 | 60 142 € | 67 € | 0/4 |
| Achat maximal au moins fiable | 20 % | 42 | 5 740 | 9 | 87 297 € | 62 313 € | 0/4 |
| Lancement massif d'OF | 100 % | 0 | 0 | 14 | 133 342 € | 111 966 € | 4/4 |
| Préventif supprimé | 100 % | 0 | 0 | 16 | 133 293 € | 112 016 € | 4/4 |
| Aucune pièce de rechange | 56,7 % | 0 | 3 055 | 11 | 124 987 € | 99 172 € | 2/4 |

Effets constatés :

- **Pièces de rechange :** en découverte, n'en avoir aucune ne change rien (100 %, 5/5). En confirmé, l'OTIF tombe à 56,7 %, 3 055 ventes sont perdues et seuls 2 critères sur 4 sont atteints. La décision de maintenance devient décisive.
- **Approvisionnement :** les erreurs coûtent davantage. La trésorerie finale tombe à 67 € sans commande de matière, et à 62 313 € avec l'offre peu fiable. Une politique inactive finit à −26 156 €.
- **Jouabilité :** le pilote atteint encore les 4 critères et aucune politique passive ne gagne. Le scénario reste gagnable par une gestion sensée.

Limites :

- La surproduction et la suppression du préventif restent **sans effet mesuré** dans ce scénario (OTIF et trésorerie identiques au pilote à 0,1 % près ; +2 pannes sans perte de service). Une mission qui les cite ne doit donc pas promettre une conséquence chiffrée.
- Cette version a été retenue parmi trois candidats mesurés de la même façon :
  - « équilibré + S3 chaleur » : écarté, car le pilote y manque un critère ;
  - « équilibré, plan inchangé » : écarté, car la maintenance y restait sans effet ;
  - un quatrième aléa : refusé, le contrat limite le plan à 3 aléas.
