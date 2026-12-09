class_name GmixWorldSchema
extends VBoxContainer
## Schéma visuel du monde dans le formulaire « Concevoir avec l'IA » : lieux (fournisseurs, bâtiments de l'usine,
## client), blocs opérationnels (départements : leur agent et leurs équipements) et agents. Avant la conception, il
## montre le pack (GET /games/options, `packs[].world`) ; après, la spec conçue (agents nommés, bâtiments et pièces).
## Les réglages du schéma sont des clés de GameParams : `locks` les expose au formulaire comme ses autres champs
## ([CheckBox « Imposer », lecture, écriture]) ; changer un réglage coche son « Imposer ».

## Clé de GameParams -> libellé de sa case « Imposer ».
const LOCKS := {
	"buildings": "Bâtiments", "options": "Lignes", "modules": "Postes joués", "extra_agents": "Agents en plus",
	"agent_tone": "Caractère", "network": "Distances", "ambiance": "Style",
}

var locks: Dictionary = {}  # clé -> [CheckBox, Callable lecture, Callable écriture]
var show_settings := true  # faux : maquette 3D seule ; les cases « Imposer » restent décochées (rien n'est imposé)

var _pack: Dictionary = {}
var _spec: Dictionary = {}
var _world_assets: Array = []  # modèles 3D du jeu conçu (review.world_assets)
var _values: Dictionary = {}
var _diagram: VBoxContainer


## Construit le schéma pour un pack de GET /games/options (sans `world.blocks` : rien à montrer).
func setup(pack: Dictionary) -> void:
	Ui.clear(self)
	_preview = null
	_edit_panel = null
	locks = {}
	_pack = pack
	_spec = {}
	add_theme_constant_override("separation", 8)
	add_child(Ui.label("Schéma du monde", 22, Ui.ACCENT))
	get_child(-1).visible = show_settings

	var limits: Dictionary = pack.get("limits", {})
	var lines_param: Array = (pack.get("params", []) as Array).filter(func(p: Dictionary) -> bool: return p["id"] == "lines")
	_values = {
		"buildings": int(limits.get("buildings", [1, 1, 1])[2]),
		"options": {"lines": int(lines_param[0]["default"])} if not lines_param.is_empty() else {},
		"modules": (pack.get("modules", []) as Array).map(func(m: Dictionary) -> String: return m["id"]),
		"extra_agents": [],
		"agent_tone": pack["tones"][1 if pack["tones"].size() > 1 else 0]["id"],
		"network": {},
		"ambiance": _ambiances()[0]["id"] if not _ambiances().is_empty() else null,  # 1re ambiance : celle par défaut du pack
	}
	for site: Dictionary in pack["world"]["sites"]:
		if (site["distances"] as Array).size() > 1:
			_values["network"][site["id"]] = site["default"]
	var row := Ui.flow(self)
	row.visible = show_settings
	row.add_child(Ui.label("Imposer à l'IA :", 16, Ui.MUTED))
	for key: String in LOCKS:
		if _values[key] == null: continue  # pack sans ambiances (atelier)
		var check := CheckBox.new()
		check.text = LOCKS[key]
		check.name = "Lock_%s" % key
		row.add_child(check)
		locks[key] = [check, func() -> Variant: return _copy(_values[key]), func(value: Variant) -> void: _assign(key, value)]
	_diagram = Ui.vbox(self, 8)
	_render()


## Modèles 3D du jeu conçu (Poly Haven ou volumes simples), posés par la maquette devant l'usine.
func show_world_assets(assets: Array) -> void:
	_world_assets = assets
	if _preview != null and is_instance_valid(_preview):
		_preview.set_world_assets(assets)


## Spec conçue (GET /games/{id}) : noms des agents, bâtiments et pièces. Les valeurs suivent par les `locks`.
func show_spec(spec: Dictionary) -> void:
	_spec = spec
	_render()


func _copy(value: Variant) -> Variant:
	return value.duplicate(true) if value is Array or value is Dictionary else value


func _assign(key: String, value: Variant) -> void:
	_values[key] = _copy(value)
	_render.call_deferred()  # un contrôle du schéma peut être à l'origine du changement


## Changement fait par le formateur : la valeur est gardée et la case « Imposer » se coche.
func _change(key: String, value: Variant) -> void:
	_values[key] = value
	(locks[key][0] as CheckBox).button_pressed = true
	_render.call_deferred()


var _preview: GmixTemplatePreview
var _edit_panel: VBoxContainer
var _selected := "production"


func _render() -> void:
	if _diagram == null:
		return
	if _preview == null or not is_instance_valid(_preview):
		var toolbar := Ui.flow(_diagram, 8)
		toolbar.add_child(Ui.label("Maquette 3D", 20, Ui.ACCENT))
		toolbar.add_child(Ui.button("Vue d'ensemble", func() -> void: _preview.reset_view()))
		toolbar.add_child(Ui.button("Agrandir", _expand_preview))
		toolbar.add_child(Ui.button("Monde template (web)", func() -> void: OS.shell_open(AppConfig.api_base_url + "/amine/")))
		toolbar.get_child(-1).visible = show_settings
		_preview = GmixTemplatePreview.new()
		_preview.compact_labels = true
		_preview.tooltip_text = "Glisser : tourner · molette : zoom · clic : sélectionner"
		_diagram.add_child(_preview)
		_preview.zone_selected.connect(func(id: String) -> void:
			_selected = id
			_render())
		_edit_panel = Ui.vbox(_diagram, 6)
		_edit_panel.visible = show_settings
	_preview.configure(_spec, int(_values.get("options", {}).get("lines", 2)), _values["modules"], _imposed_palette())
	_preview.set_world_assets(_world_assets)
	_preview.select_zone(_selected)
	Ui.clear(_edit_panel)
	var navigation := Ui.flow(_edit_panel, 6)
	var blocks: Dictionary = {}
	for block: Dictionary in _pack["world"]["blocks"]:
		blocks[block["id"]] = block
		if not block["external"]:
			var id: String = block["id"]
			navigation.add_child(Ui.button(("● " if id == _selected else "") + str(block["label"]), func() -> void:
				_selected = id
				_preview.focus_zone(id)
				_render()))
	var controls := Ui.flow(_edit_panel, 12)
	if blocks.has(_selected):
		var block: Dictionary = blocks[_selected]
		controls.add_child(Ui.label(str(block["label"]), 18, Color.WHITE))
		var modules: Array = _pack.get("modules", [])
		if modules.any(func(m: Dictionary) -> bool: return m["id"] == _selected):
			var played := CheckBox.new()
			played.text = "Joué"
			played.button_pressed = (_values["modules"] as Array).has(_selected)
			var selected := _selected
			played.toggled.connect(func(on: bool) -> void: _toggle("modules", selected, on))
			controls.add_child(played)
		if _selected == "production" and (_values["options"] as Dictionary).has("lines"):
			var param: Dictionary = (_pack["params"] as Array).filter(func(p: Dictionary) -> bool: return p["id"] == "lines")[0]
			controls.add_child(Ui.label("Lignes", 15, Ui.MUTED))
			controls.add_child(_spin(param["min"], param["max"], _values["options"]["lines"], func(v: float) -> void:
				var options: Dictionary = _values["options"].duplicate()
				options["lines"] = int(v)
				_change("options", options)))
		for extra: Dictionary in _pack.get("extra_agents", []):
			if block.get("extra_agent") is Dictionary and block["extra_agent"]["id"] == extra["id"]:
				var check := CheckBox.new()
				check.text = extra["title"]
				check.button_pressed = (_values["extra_agents"] as Array).has(extra["id"])
				check.toggled.connect(func(on: bool) -> void: _toggle("extra_agents", extra["id"], on))
				controls.add_child(check)
	var settings := Ui.flow(_edit_panel, 10)
	settings.add_child(Ui.label("Bâtiments", 15, Ui.MUTED))
	var limits: Dictionary = _pack.get("limits", {})
	if limits.has("buildings"):
		settings.add_child(_spin(limits["buildings"][0], limits["buildings"][1], _values["buildings"], func(v: float) -> void: _change("buildings", int(v))))
	settings.add_child(Ui.label("Agents", 15, Ui.MUTED))
	var tones: Array = _pack["tones"]
	var tone := _select(tones, "label", tones.map(func(t: Dictionary) -> String: return t["id"]).find(_values["agent_tone"]))
	tone.item_selected.connect(func(i: int) -> void: _change("agent_tone", tones[i]["id"]))
	settings.add_child(tone)
	var ambiances := _ambiances()
	if not ambiances.is_empty():
		settings.add_child(Ui.label("Style", 15, Ui.MUTED))
		var style := _select(ambiances, "label", ambiances.map(func(a: Dictionary) -> String: return a["id"]).find(_values["ambiance"]))
		style.tooltip_text = "Style architectural : façades, sols, clôtures, portes et routes"
		style.item_selected.connect(func(i: int) -> void: _change("ambiance", ambiances[i]["id"]))
		settings.add_child(style)
	for site: Dictionary in _pack["world"]["sites"]:
		if (site["distances"] as Array).size() < 2: continue
		settings.add_child(Ui.label(str(site["label"]), 15, Ui.MUTED))
		var choices: Array = site["distances"]
		var classes: Dictionary = _pack["world"]["distance_classes"]
		var select := Ui.select(choices.map(func(c: String) -> String: return classes.get(c, c)))
		select.custom_minimum_size.x = 220
		select.selected = choices.find(_values["network"].get(site["id"], site["default"]))
		select.item_selected.connect(func(i: int) -> void:
			var network: Dictionary = _values["network"].duplicate()
			network[site["id"]] = choices[i]
			_change("network", network))
		settings.add_child(select)


## Ambiances du pack (GET /games/options, `world.ambiances` : id, label, palette) ; vide pour l'atelier.
func _ambiances() -> Array:
	return _pack.get("world", {}).get("ambiances", [])


## Palette du style imposé (case « Imposer » cochée) : la maquette la montre avant la prochaine conception ; sinon "",
## la maquette suit `world.palette` de la spec conçue.
func _imposed_palette() -> String:
	if not locks.has("ambiance") or not (locks["ambiance"][0] as CheckBox).button_pressed: return ""
	for ambiance: Dictionary in _ambiances():
		if ambiance["id"] == _values["ambiance"]: return str(ambiance.get("palette", ""))
	return ""


func _expand_preview() -> void:
	var dialog := Window.new()
	dialog.title = "Maquette 3D"
	dialog.transient = true
	dialog.exclusive = true
	add_child(dialog)
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dialog.add_child(box)
	var preview := GmixTemplatePreview.new()
	preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(preview)
	preview.configure(_spec, int(_values.get("options", {}).get("lines", 2)), _values["modules"], _imposed_palette())
	var actions := Ui.flow(box)
	actions.add_child(Ui.button("Vue d'ensemble", preview.reset_view))
	actions.add_child(Ui.button("Fermer", dialog.queue_free))
	dialog.close_requested.connect(dialog.queue_free)
	dialog.popup_centered_clamped(Vector2i(1120, 680), 0.9)


## [[titre, ids des blocs]] : les bâtiments de la spec s'ils correspondent au nombre choisi, sinon un seul bloc « Usine ».
func _buildings(blocks: Dictionary) -> Array:
	var inside: Array = blocks.keys().filter(func(id: String) -> bool: return not blocks[id]["external"])
	var world: Dictionary = _spec.get("world", {})
	var built: Array = world.get("buildings", [])
	if built.size() == int(_values["buildings"]) and built.size() > 1:
		var out := []
		for i in built.size():
			var ids := []
			for room: Dictionary in world.get("rooms", []):
				if room["building_id"] == built[i]["id"]:
					ids.append_array(room["department_ids"])
			out.append(["Bâtiment %d · %s" % [i + 1, built[i]["label"]], ids])
		return out
	var title := "Hall de production"
	if int(_values["buildings"]) > 1:
		title = "Usine en %d bâtiments : les blocs y sont répartis à la conception" % int(_values["buildings"])
	return [[title, inside]]


func _site_card(parent: Node, site: Dictionary, blocks: Dictionary) -> void:
	var box := Ui.vbox(Ui.panel(parent), 4)
	box.add_child(Ui.label(str(site["label"]), 0, Color.WHITE, true))
	var placed: Array = (_spec.get("world", {}).get("sites", []) as Array).filter(func(s: Dictionary) -> bool: return s["id"] == site["id"])
	var classes: Dictionary = _pack["world"]["distance_classes"]
	var choices: Array = site["distances"]
	if choices.size() > 1:
		var current := choices.find(_values["network"].get(site["id"], site["default"]))
		var select := Ui.select(choices.map(func(c: String) -> String: return classes.get(c, c)))
		select.selected = current
		select.item_selected.connect(func(i: int) -> void:
			var network: Dictionary = _values["network"].duplicate()
			network[site["id"]] = choices[i]
			_change("network", network))
		box.add_child(select)
	else:
		box.add_child(Ui.label(classes.get(choices[0], choices[0]), 15, Ui.MUTED, true))
	if not placed.is_empty():
		box.add_child(Ui.label("%s km · %s j de transport" % [GameText.number(placed[0]["km"]), GameText.number(placed[0]["transit_days"])], 15, Ui.MUTED, true))
	for block: Dictionary in blocks.values():  # bloc externe tenu par ce site (agent du fournisseur standard, client)
		if block["external"] and block["site"] == site["id"]:
			box.add_child(Ui.label(_agent_text(block), 15, Ui.TEXT, true))


func _block_card(parent: Node, block: Dictionary) -> void:
	var card := PanelContainer.new()
	card.custom_minimum_size.x = 250
	card.name = "Block_%s" % block["id"]
	parent.add_child(card)
	var box := Ui.vbox(card, 4)
	box.add_child(Ui.label(str(block["label"]), 0, Color.WHITE, true))
	var agent := _agent_text(block)
	if not agent.is_empty():
		box.add_child(Ui.label(agent, 15, Ui.TEXT, true))
	if not (block["elements"] as Array).is_empty():
		box.add_child(Ui.label("Équipements : %s" % ", ".join(block["elements"]), 15, Ui.MUTED, true))
	var modules: Array = _pack.get("modules", [])
	if modules.any(func(m: Dictionary) -> bool: return m["id"] == block["id"]):
		var played := CheckBox.new()
		played.text = "Tenu par un joueur"
		played.tooltip_text = "Décoché : le bloc tourne en pilote automatique."
		played.button_pressed = (_values["modules"] as Array).has(block["id"])
		played.toggled.connect(func(on: bool) -> void: _toggle("modules", block["id"], on))
		box.add_child(played)
	if block["id"] == "production" and (_values["options"] as Dictionary).has("lines"):
		var lines_param: Dictionary = (_pack["params"] as Array).filter(func(p: Dictionary) -> bool: return p["id"] == "lines")[0]
		var row := Ui.hbox(box, 6)
		row.add_child(Ui.label("Lignes", 15, Color.WHITE))
		row.add_child(_spin(lines_param["min"], lines_param["max"], _values["options"]["lines"], func(v: float) -> void:
			var options: Dictionary = _values["options"].duplicate()
			options["lines"] = int(v)
			_change("options", options)))
	for extra: Dictionary in _pack.get("extra_agents", []):
		if block.get("extra_agent") is Dictionary and block["extra_agent"]["id"] == extra["id"]:
			var check := CheckBox.new()
			check.text = "%s (%s)" % [extra["title"], block["extra_agent"]["name"]]
			check.tooltip_text = str(extra["description"])
			check.button_pressed = (_values["extra_agents"] as Array).has(extra["id"])
			check.toggled.connect(func(on: bool) -> void: _toggle("extra_agents", extra["id"], on))
			box.add_child(check)


## « Agent : nom, métier » : celui de la spec conçue s'il existe, sinon celui du pack.
func _agent_text(block: Dictionary) -> String:
	var names := PackedStringArray()
	for agent: Dictionary in _spec.get("agents", []):
		if agent.get("department_id") == block["id"]:
			names.append("%s, %s" % [agent["name"], agent["job"]])
	if names.is_empty() and block.get("agent") is Dictionary:
		names.append("%s, %s" % [block["agent"]["name"], block["agent"]["job"]])
	return "Agent : %s" % " · ".join(names) if not names.is_empty() else ""


func _toggle(key: String, id: String, on: bool) -> void:
	var ids: Array = (_values[key] as Array).duplicate()
	if on and not ids.has(id):
		ids.append(id)
	elif not on:
		ids.erase(id)
	_change(key, ids)


func _column(parent: Node, title: String, width: int) -> VBoxContainer:
	var column := Ui.vbox(parent, 8)
	if width > 0:
		column.custom_minimum_size.x = width
	else:
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_child(Ui.label(title, 18, Ui.MUTED))
	return column


func _arrow() -> Label:
	var arrow := Ui.label("→", 26, Ui.ACCENT)
	arrow.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return arrow


func _select(items: Array, key: String, selected: int) -> OptionButton:
	var select := Ui.select(items.map(func(item: Dictionary) -> String: return item[key]))
	select.selected = maxi(selected, 0)
	select.custom_minimum_size.x = 220
	return select


func _spin(low: float, high: float, value: float, on_change: Callable) -> SpinBox:
	var spin := SpinBox.new()
	spin.min_value = low
	spin.max_value = high
	spin.value = value
	spin.custom_minimum_size.x = 90
	spin.value_changed.connect(on_change)
	return spin
