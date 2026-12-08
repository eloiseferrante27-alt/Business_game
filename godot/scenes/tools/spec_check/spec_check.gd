extends Node
## Contrôle F10 (ADR 0014) : charge une spec et un état public sans écran, construit le monde, pose chaque agent et
## ouvre le panneau de chaque poste. Sortie : une ligne `SPEC_CHECK {"ok":..,"errors":[..],"warnings":[..],"ms":..}`
## (errors : 20 au plus, 300 caractères chacune). Code 0 si ok, 1 sinon.
##   Godot_console.exe --headless --path godot res://scenes/tools/spec_check/spec_check.tscn -- --spec=<json> [--state=<json>]
## Sans --state : état public vide. Chemins absolus ou res://.

const WORLD := preload("res://scenes/world/world.tscn")
const CATALOG := "res://assets/catalog.json"
const TIMEOUT_S := 20.0

var _errors: Array[String] = []
var _warnings: Array[String] = []


func _ready() -> void:
	var started := Time.get_ticks_msec()
	get_tree().create_timer(TIMEOUT_S).timeout.connect(func() -> void: _finish(started, "Délai de %d s dépassé" % int(TIMEOUT_S)))
	await _run()
	_finish(started, "")


func _finish(started: int, extra: String) -> void:
	if not extra.is_empty():
		_errors.append(extra)
	var shown: Array = _errors.slice(0, 20).map(func(e: String) -> String: return e.left(300))
	print("SPEC_CHECK ", JSON.stringify({"ok": _errors.is_empty(), "errors": shown, "warnings": _warnings.slice(0, 20), "ms": Time.get_ticks_msec() - started}))
	get_tree().quit(0 if _errors.is_empty() else 1)


func _load(path: String, what: String) -> Dictionary:
	if path.is_empty() or not FileAccess.file_exists(path):
		_errors.append("%s introuvable : %s" % [what, path])
		return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary:
		_errors.append("%s illisible (JSON invalide) : %s" % [what, path])
		return {}
	return data


func _run() -> void:
	var args := {}
	for arg in OS.get_cmdline_user_args():
		var pair := arg.trim_prefix("--").split("=", true, 1)
		args[pair[0]] = pair[1] if pair.size() > 1 else ""
	var spec := _load(str(args.get("spec", "")), "Spec")
	var state: Dictionary = _load(str(args["state"]), "État") if args.has("state") else {}
	if not _errors.is_empty():
		return
	var catalog := {}
	for entry: Dictionary in (JSON.parse_string(FileAccess.get_file_as_string(CATALOG)) as Dictionary)["assets"]:
		catalog[entry["id"]] = entry
	_check_assets(spec, catalog)
	if not _errors.is_empty():  # le monde ne se construit pas sur des données qu'il ne sait pas lire
		return
	var title: String = str(spec.get("meta", {}).get("title", "Contrôle"))
	Session.open({"id": "spec-check", "name": title, "status": "running", "join_code": "CHECK", "is_manager": true,
		"my_role": null, "members": [], "spec": spec, "state": state, "game_title": title})
	for connection in Presence.status_changed.get_connections():
		Presence.status_changed.disconnect(connection["callable"])
	var world := WORLD.instantiate() as GmixWorld
	add_child(world)
	for i in 3:
		await get_tree().process_frame
	var agents: Array = spec.get("agents", [])
	if world._agents.size() != agents.size():
		_errors.append("Agents posés : %d sur %d" % [world._agents.size(), agents.size()])
	for station: Dictionary in spec.get("stations", []):
		if not world._station_nodes.has(str(station["id"])):
			_errors.append("Poste %s sans objet ni repère dans le monde" % station["id"])
			continue
		world._hud.open_station(station)
		await get_tree().process_frame
		world._hud.close_panels()


## Chaque asset cité (objets, personnages des agents) existe au catalogue ; une scène non fabriquée est un avertissement.
func _check_assets(spec: Dictionary, catalog: Dictionary) -> void:
	var ids := {}
	for item: Dictionary in spec.get("world", {}).get("objects", []):
		if item.has("asset"):
			ids[str(item["asset"])] = "objet"
	for agent: Dictionary in spec.get("agents", []):
		if agent.has("character"):
			ids[str(agent["character"])] = "agent %s" % agent.get("id", "?")
	for id: String in ids:
		if not catalog.has(id):
			_errors.append("Asset inconnu du catalogue : %s (%s)" % [id, ids[id]])
		elif not ResourceLoader.exists(str(catalog[id]["scene"])):
			_warnings.append("Asset sans scène : %s" % id)
