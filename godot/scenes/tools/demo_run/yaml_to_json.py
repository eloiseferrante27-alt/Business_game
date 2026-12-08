"""Convertit un YAML en JSON (Godot n'a pas d'analyseur YAML) : yaml_to_json.py <entrée.yaml> <sortie.json>."""

import json
import sys

import yaml

with open(sys.argv[1], encoding="utf-8") as src, open(sys.argv[2], "w", encoding="utf-8") as dst:
    json.dump(yaml.safe_load(src), dst, ensure_ascii=False)
