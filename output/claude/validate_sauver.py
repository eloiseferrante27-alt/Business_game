"""Validation rapide du scénario sauver_livraisons."""
import sys
sys.path.insert(0, ".")

from gmix.game.learning import catalog, template_spec, check

cat = catalog()
sc = cat["scenarios"].get("sauver_livraisons")
assert sc, "scénario absent du catalogue"
print("catalog OK:", sc["title"])

spec, warnings = template_spec("sauver_livraisons")
print("template_spec OK")
if warnings:
    for w in warnings:
        print("  avertissement:", w)

errors = check(spec)
if errors:
    for e in errors:
        print("  ERREUR:", e)
    sys.exit(1)
print("check OK — scénario valide")
print("mode:", spec["learning"]["mode"])
print("events planifiés:", [(e["week"], e["event_id"]) for e in spec.get("params", {}).get("event_plan", [])])
