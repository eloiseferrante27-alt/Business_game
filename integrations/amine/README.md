# Atelier Amine intégré

Le dossier `source/` conserve l'application Three.js + FastAPI existante, avec sa simulation, sa tablette et son scénario. Origine : `Business_game_contribution_amine`, commit `e0e483dbca09644526d7d0cb29bd29adcdca4fb6` ; détail dans `provenance.json`. Les deux modifications locales du dépôt source n'ont pas été importées. Ni identifiants, ni historique Git, ni bases/sauvegardes, ni caches, ni instructions AGENTS n'ont été copiés.

Le serveur principal expose l'application originale sous `/amine/`. Elle possède sa propre simulation et ses sauvegardes isolées. Elle ne partage pas une partie avec le moteur Godot du principal. L'accès séparé est aussi disponible :

```sh
backend/.venv/bin/python integrations/amine/run_original.py
# http://127.0.0.1:8011
```

La section « Schéma du monde » utilise une maquette native Godot, sans navigateur ni serveur supplémentaire. `godot/assets/template_world/scene.json` et les PNG contiennent les vraies géométries, matières, textures canvas, instances et placements produits par `buildWorld()` dans le renderer original. Avant conception, elle présente le plan Amine avec le nombre de lignes choisi. Après conception, les modèles Amine sont disposés aux coordonnées de `spec.world.objects` du principal. Les modèles sans équivalent Amine restent hors de cette maquette. Le monde jouable Godot n'est pas remplacé par cet aperçu.

Les calculs, animations et interactions JavaScript de l'ancien jeu ne sont pas transférés dans une image figée : ils restent exécutables dans l'atelier web. La maquette native propose sélection de zones, orbite, zoom et paramètres reliés aux `locks` de conception. Le bouton **Agrandir** ouvre une vue dédiée avec tous les noms de zones ; le petit aperçu montre seulement le nom de la zone sélectionnée. Ses matériaux et lumières sont interprétés par Godot ; elle ne promet pas un résultat identique pixel par pixel à Three.js.

## Régénération et contrôles

```sh
backend/.venv/bin/python integrations/amine/export_scene.py
godot --headless --path godot --editor --import --quit
godot --headless --path godot res://scenes/main/template_world/schema_check.tscn
godot --path godot res://scenes/main/template_world/preview_check.tscn -- --capture=/tmp/template.png
godot --path godot res://scenes/main/template_world/preview_check.tscn -- --fixture=usine --capture=/tmp/template-plan.png
```

Chrome est requis uniquement pour régénérer l'export depuis le code original. La version livrée contient l'export ; l'application native n'en dépend pas. Le contrôle du schéma charge les vraies options du pack usine, vérifie les lignes par leur géométrie rendue, les coordonnées Godot, la sélection par rayon caméra et les valeurs/cases Imposer. Les primitives sont regroupées par matériau, en lots de 200 surfaces maximum, pour éviter des milliers de MeshInstances et respecter la limite Godot de 256 surfaces.
