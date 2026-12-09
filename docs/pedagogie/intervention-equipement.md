# Intervention sur un équipement : démonstration et limites

Reproductible :

- `cd backend && .venv/bin/python -m gmix.tools.demo_intervention` ;
- test `tests/test_learning.py::test_equipment_intervention_changes_the_factory_when_applied`.

Scénario `tenir_service_confirme` (graine 7), mesuré le 09/12/2026. Le responsable maintenance tient la politique de pièces de rechange ; le pilote automatique joue le reste. Deux parties jumelles (même spec, même graine) :

- **avec** : la décision est prise en semaine 3 ;
- **sans** : l'équipe garde son réglage initial.

## Déroulé

1. **Réglage actuel** (état public, `settings.spares`) : `{cible: aucune, pieces: 1}`, c'est-à-dire aucune pièce en stock.
2. **Calcul préparatoire** sur les semaines déjà calculées (historique, copiable dans SurExel) :
   - S1 : 5 pannes, 2 pièces manquantes, 608 min d'attente ;
   - S2 : 2 pannes, 2 pièces manquantes, 321 min d'attente.

   La crise émergente « Attente de pièce de rechange » s'ouvre dès S1.
3. **Décision enregistrée** au journal en S3, par `POST /lobbies/{id}/actions` `maintenance.pieces_rechange` : « Pièces de rechange : toutes les machines, 2 par type ; 3 pièce(s) commandée(s), livrée(s) demain à 8 h (450 €) ». Le réglage devient `{cible: toutes, pieces: 2}`.
4. **Moment d'application** : la décision vaut pour la semaine en cours. Elle entre dans la simulation de S3, calculée quand l'équipe est prête ou que le formateur avance.
5. **Conséquences mesurées** :

| Semaine | OTIF avec / sans | Pièces manquantes | Attente (min) | Ventes perdues |
|---|---|---|---|---|
| S1 | 100 / 100 | 2 / 2 | 608 / 608 | 0 / 0 |
| S2 | 100 / 100 | 2 / 2 | 321 / 321 | 0 / 0 |
| S3 | 80 / 80 | 0 / 5 | 0 / 725 | 237 / 258 |
| S4 | 100 / 20 | 0 / 2 | 0 / 602 | 0 / 1 095 |
| S5 | 100 / 40 | 0 / 4 | 0 / 861 | 0 / 723 |
| S6 | 100 / 0 | 0 / 4 | 0 / 783 | 0 / 979 |

Trésorerie finale : 112 735 € avec la décision, 99 172 € sans.

En S3, l'OTIF reste à 80 % dans les deux parties. Les commandes clients échues en début de semaine précèdent la livraison des pièces le lendemain à 8 h : la décision ne rattrape pas une panne déjà en cours.

Ces écarts sont calculés entre deux parties qui ne diffèrent que par cette décision. Ils décrivent l'effet de la décision dans ce scénario, pas une loi générale.

## Interventions sur machine possibles (pack usine)

| Action | Réglage | Effet dans le moteur |
|---|---|---|
| `production.proteger_goulot` | par ligne : aucune, relève des pauses, tampon avant le goulot | Le goulot tourne pendant les pauses, ou une table de 30 produits l'alimente. Effet mesuré modeste dans les scénarios actuels, car la production suit la demande : par exemple, en confirmé, la relève sur la ligne 1 déplace son TRS de quelques points |
| `maintenance.preventif` | par ligne : aucune, goulot, toutes | Intervention pendant une pause, moins d'usure, coût et temps de technicien |
| `maintenance.priorite_reparation` | ordre d'arrivée ou goulots d'abord | Ordre de passage des réparations |
| `maintenance.pieces_rechange` | cible (aucune, goulot, toutes) et quantité (1 à 6) | Une panne avec pièce en stock dure le temps de réparation ; sans pièce, la machine attend la livraison du lendemain |
| `financement.investir` (pack `finance_entreprise` seulement) | dossier d'investissement de la spec | Multiplie des champs de la machine (`cycle_min`, `mtbf_h`, `mttr_h`, `setup_min`, `defect_rate`), avec VAN prévue et VAN mesurée au débrief |

## Modifications de machine impossibles

Le moteur ne les calcule pas, et aucune action ne les propose :

- Régler directement la cadence, la fiabilité (MTBF), la durée de réparation (MTTR), le temps de changement de série ou le taux de défaut d'une machine dans le pack usine. Seul `investir` le permet, et seulement dans le pack finance.
- Ajouter, retirer ou réordonner des machines et des lignes en cours de partie : le nombre de lignes est fixé à la génération.
- Changer la taille des tampons entre machines, sauf le tampon avant goulot de `proteger_goulot`.
- Modifier les horaires (heures supplémentaires, équipes de nuit), recruter, acheter de la capacité externe ou arbitrer le CO2 : hors périmètre initial du cahier (page 7).
- Choisir l'outil ou le changement de série machine par machine.
