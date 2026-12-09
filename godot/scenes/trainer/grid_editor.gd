class_name GmixGridEditor
extends PanelContainer
## Éditeur de la grille d'appréciation d'un lobby (cahier EVA-03 : grille facultative et modifiable par le formateur).
## GET /lobbies/{id}/evaluation-grid puis PUT {axes, expected_revision} : 1 à 8 axes, 2 à 5 niveaux par axe, sans
## pondération ni note globale. 409 : grille modifiée ailleurs, rechargée. Les appréciations déjà faites gardent la
## révision de grille avec laquelle elles ont été faites.

signal closed

const MAX_AXES := 8
const MIN_LEVELS := 2
const MAX_LEVELS := 5
const ID_PATTERN := "^[a-z][a-z0-9_]{1,29}$"

var lobby_id := ""
var team_name := ""
var _revision := 0
var _axes: Array = []  # [{id, label, levels: [String]}], modifié en place par les champs
var _list: VBoxContainer
var _status: Label


static func open(parent: Control, lobby: String, team: String) -> GmixGridEditor:
	var view := GmixGridEditor.new()
	view.lobby_id = lobby
	view.team_name = team
	view.name = "GridEditor"
	parent.add_child(view)
	return view


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Ui.BACKDROP
	add_theme_stylebox_override("panel", bg)
	var column := Ui.vbox(Ui.screen_margin(self), 10)
	var header := Ui.hbox(column)
	header.add_child(Ui.label("Grille d'appréciation · %s" % team_name, 26, Color.WHITE, true))
	var back := Ui.button("Retour aux preuves", func() -> void:
		closed.emit()
		queue_free()
	)
	back.name = "GridBackButton"
	header.add_child(back)
	column.add_child(Ui.label("De 1 à %d axes, de %d à %d niveaux par axe (niveau 0 en premier). Aucune pondération ni note globale ; les appréciations déjà faites gardent leur grille." % [MAX_AXES, MIN_LEVELS, MAX_LEVELS], 0, Ui.MUTED, true))
	_status = Ui.label("", 0, Ui.ACCENT, true)
	_status.name = "GridStatus"
	column.add_child(_status)
	_list = Ui.scroll_list(column, 120)
	var actions := Ui.hbox(column)
	var add := Ui.button("Ajouter un axe", func() -> void:
		if _axes.size() < MAX_AXES:
			_axes.append({"id": "axe_%d" % (_axes.size() + 1), "label": "Nouvel axe", "levels": ["Insuffisant", "Satisfaisant"]})
			render()
	)
	add.name = "AddAxisButton"
	actions.add_child(add)
	var save := Ui.button("Enregistrer la grille", _save, true)
	save.name = "SaveGridButton"
	actions.add_child(save)
	if not lobby_id.is_empty():
		reload()


func reload() -> void:
	var res: Dictionary = await Api.get_json("/api/v1/lobbies/%s/evaluation-grid" % lobby_id)
	if not is_inside_tree():
		return
	if not res["ok"]:
		_status.text = "Lecture impossible : %s" % res["error"]
		return
	show_data(res["data"])


func show_data(grid: Dictionary) -> void:
	_revision = int(grid.get("revision", 0))
	_axes = (grid.get("axes", []) as Array).duplicate(true)
	render()


func render() -> void:
	Ui.clear(_list)
	_list.add_child(Ui.label("Révision %d%s" % [_revision, " (grille par défaut du cahier)" if _revision == 0 else ""], 0, Ui.MUTED))
	for i in _axes.size():
		_axis_row(i)


func _axis_row(i: int) -> void:
	var axis: Dictionary = _axes[i]
	var box := Ui.vbox(Ui.panel(_list), 6)
	box.name = "AxisEdit_%d" % i
	var head := Ui.hbox(box, 8)
	head.add_child(Ui.label("Axe %d" % (i + 1), 0, Ui.ACCENT))
	var label := Ui.field("Libellé (2 à 40 caractères)", false, 200)
	label.name = "AxisLabel"
	label.max_length = 40
	label.text = str(axis["label"])
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.text_changed.connect(func(t: String) -> void: axis["label"] = t)
	head.add_child(label)
	var id := Ui.field("identifiant", false, 160)
	id.name = "AxisId"
	id.max_length = 30
	id.tooltip_text = "Minuscules, chiffres et _ ; commence par une lettre. Sert à relier les appréciations."
	id.text = str(axis["id"])
	id.text_changed.connect(func(t: String) -> void: axis["id"] = t)
	head.add_child(id)
	var remove := Ui.button("Retirer l'axe", func() -> void:
		_axes.remove_at(i)
		render()
	)
	remove.disabled = _axes.size() <= 1
	head.add_child(remove)
	var levels: Array = axis["levels"]
	for level in levels.size():
		var row := Ui.hbox(box, 8)
		var caption := Ui.label("Niveau %d" % level, 0, Ui.MUTED)
		caption.custom_minimum_size.x = 90
		row.add_child(caption)
		var text := Ui.field("Description du niveau", false, 200)
		text.max_length = 120
		text.text = str(levels[level])
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		text.text_changed.connect(func(t: String) -> void: levels[level] = t)
		row.add_child(text)
	var buttons := Ui.hbox(box, 8)
	var more := Ui.button("Ajouter un niveau", func() -> void:
		levels.append("")
		render()
	)
	more.disabled = levels.size() >= MAX_LEVELS
	buttons.add_child(more)
	var less := Ui.button("Retirer le dernier niveau", func() -> void:
		levels.pop_back()
		render()
	)
	less.disabled = levels.size() <= MIN_LEVELS
	buttons.add_child(less)


## Erreurs de saisie relevées avant l'envoi (mêmes règles que le serveur) ; vide si la grille est envoyable.
func errors() -> PackedStringArray:
	var out := PackedStringArray()
	var pattern := RegEx.create_from_string(ID_PATTERN)
	var seen := {}
	for i in _axes.size():
		var axis: Dictionary = _axes[i]
		var id := str(axis["id"]).strip_edges()
		if pattern.search(id) == null:
			out.append("Axe %d : identifiant « %s » invalide (minuscules, chiffres, _ ; 2 à 30 caractères)." % [i + 1, id])
		elif seen.has(id):
			out.append("Axe %d : identifiant « %s » déjà utilisé." % [i + 1, id])
		seen[id] = true
		if str(axis["label"]).strip_edges().length() < 2:
			out.append("Axe %d : libellé trop court." % (i + 1))
		if (axis["levels"] as Array).any(func(t: String) -> bool: return t.strip_edges().is_empty()):
			out.append("Axe %d : un niveau est vide." % (i + 1))
	return out


func body() -> Dictionary:
	var axes := _axes.map(func(a: Dictionary) -> Dictionary:
		return {"id": str(a["id"]).strip_edges(), "label": str(a["label"]).strip_edges(), "levels": (a["levels"] as Array).map(func(t: String) -> String: return t.strip_edges())})
	return {"axes": axes, "expected_revision": _revision}


func _save() -> void:
	var problems := errors()
	if not problems.is_empty():
		_status.text = "\n".join(problems)
		return
	_status.text = "Enregistrement de la grille…"
	var res: Dictionary = await Api.put_json("/api/v1/lobbies/%s/evaluation-grid" % lobby_id, body())
	if is_inside_tree():
		after_save(res)


func after_save(res: Dictionary) -> void:
	if res["ok"]:
		show_data(res["data"])
		_status.text = "Grille enregistrée (révision %d). Les prochaines appréciations la suivent." % _revision
	elif res["status"] == 409:
		_status.text = "La grille a été modifiée ailleurs : elle est rechargée, refaites vos changements."
		reload()
	else:
		_status.text = "Grille non enregistrée : %s" % res["error"]
