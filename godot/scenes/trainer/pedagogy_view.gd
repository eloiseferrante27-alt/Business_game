class_name GmixPedagogyView
extends PanelContainer
## Vue pédagogique d'une équipe pour son formateur (cahier FOR-03, EVA-03), posée par-dessus l'écran du groupe.
## Par objectif : rôles concernés, missions, crises critiques liées, preuves (auteur, rôle, semaine ou étape, révisions,
## texte, actions liées) et appréciation selon la grille du lobby, sans pondération ni note globale. Filtres « preuve
## absente », « à évaluer », « crise critique ». Une absence de preuve n'est jamais présentée comme une incompétence.
## Données : GET /lobbies/{id} (spec pour les rôles, `state.learning`), GET /lobbies/{id}/evidence et
## GET /lobbies/{id}/evaluation-grid (le formulaire suit la grille ; « Grille d'appréciation » ouvre son éditeur).

signal closed

const FILTERS := ["Tous les objectifs", "Preuve absente", "À évaluer", "Crise critique"]
const OPEN_CRISIS := ["active", "en_traitement"]
const EVIDENCE_LIMIT := 100  # shortcut: une seule page de preuves (maximum de l'API), paginer si une équipe dépasse 100 dépôts

var lobby_id := ""
var team_name := ""
var _lobby: Dictionary = {}
var _items: Array = []
var _grid: Dictionary = GmixEvidence.default_grid()
var _filter: OptionButton
var _status: Label
var _list: VBoxContainer
var _forms := {}  # evidence_id -> {axes: [id], selects: [OptionButton], comment, publish, revision}


static func open(parent: Control, lobby: String, team: String) -> GmixPedagogyView:
	var view := GmixPedagogyView.new()
	view.lobby_id = lobby
	view.team_name = team
	view.name = "PedagogyView"
	parent.add_child(view)
	return view


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Ui.BACKDROP
	add_theme_stylebox_override("panel", bg)
	var column := Ui.vbox(Ui.screen_margin(self), 10)
	var header := Ui.hbox(column)
	var title := Ui.label("Vue pédagogique · %s" % team_name, 26, Color.WHITE, true)
	header.add_child(title)
	var refresh := Ui.button("Actualiser", reload)
	refresh.name = "PedagogyRefreshButton"
	header.add_child(refresh)
	var grid := Ui.button("Grille d'appréciation", func() -> void:
		var editor := GmixGridEditor.open(self, lobby_id, team_name)
		editor.closed.connect(reload)
	)
	grid.name = "GridEditorButton"
	header.add_child(grid)
	var back := Ui.button("Retour à la séance", func() -> void:
		closed.emit()
		queue_free()
	)
	back.name = "PedagogyBackButton"
	header.add_child(back)
	var tools := Ui.hbox(column, 12)
	tools.add_child(Ui.label("Afficher", 0, Ui.MUTED))
	_filter = Ui.select(FILTERS)
	_filter.name = "PedagogyFilter"
	_filter.custom_minimum_size.x = 220
	_filter.item_selected.connect(func(_i: int) -> void: render())
	tools.add_child(_filter)
	tools.add_child(Ui.label("Une absence de preuve ou une faible activité ne permet pas de conclure à une incompétence : à vérifier avec l'équipe.", 0, Ui.MUTED, true))
	_status = Ui.label("", 0, Ui.ACCENT, true)
	_status.name = "PedagogyStatus"
	column.add_child(_status)
	_list = Ui.scroll_list(column, 120)
	if not lobby_id.is_empty():
		reload()


## Relit la partie et les preuves ; en cas d'échec, l'affichage précédent reste et l'erreur est dite.
func reload() -> void:
	var lobby: Dictionary = await Api.get_json("/api/v1/lobbies/%s" % lobby_id)
	var evidence: Dictionary = await Api.get_json("/api/v1/lobbies/%s/evidence?limit=%d" % [lobby_id, EVIDENCE_LIMIT]) if lobby["ok"] else lobby
	var grid: Dictionary = await Api.get_json("/api/v1/lobbies/%s/evaluation-grid" % lobby_id) if evidence["ok"] else evidence
	if not is_inside_tree():
		return
	if not grid["ok"]:
		_status.text = "Lecture impossible : %s" % grid["error"]
		return
	show_data(lobby["data"], evidence["data"].get("items", []), grid["data"])


func show_data(lobby: Dictionary, items: Array, grid := {}) -> void:
	_lobby = lobby
	_items = items
	if not grid.is_empty():
		_grid = grid
	if items.size() >= EVIDENCE_LIMIT:
		_status.text = "Seules les %d premières preuves sont affichées." % EVIDENCE_LIMIT
	render()


func render() -> void:
	Ui.clear(_list)
	_forms.clear()
	var spec: Dictionary = _lobby.get("spec", {})
	var learning: Dictionary = _lobby.get("state", {}).get("learning", {}) if _lobby.get("state") is Dictionary else {}
	_learning_curves()
	var shown := 0
	for objective: Dictionary in learning.get("objectives", []):
		var mine := _items.filter(func(e: Dictionary) -> bool: return e.get("objective_id") == objective["id"])
		var pending := mine.filter(func(e: Dictionary) -> bool: return not e.has("evaluation") and not _replaced(e))
		var critical := _critical(learning.get("crises", []), objective)
		var keep: bool = [true, mine.is_empty(), not pending.is_empty(), not critical.is_empty()][_filter.selected]
		if not keep:
			continue
		shown += 1
		_objective(spec, learning, objective, mine, critical)
	if shown == 0:
		var text := "Aucun objectif ne correspond à ce filtre." if not learning.get("objectives", []).is_empty() else "Cette partie n'a pas d'objectifs pédagogiques."
		Ui.empty_state(_list, text)


func _learning_curves() -> void:
	var box := Ui.vbox(Ui.panel(_list), 6)
	box.name = "LearningCurves"
	box.add_child(Ui.label("Courbes d'apprentissage", 22, Ui.ACCENT))
	box.add_child(Ui.label("Niveaux appréciés par le formateur, par joueur et par objectif. Chaque point correspond à une preuve ; une valeur absente n'est pas un zéro. Les grilles et tentatives différentes restent séparées.", Ui.MIN_FONT, Ui.MUTED, true))
	var groups := {}
	for e: Dictionary in _items:
		if not e.get("evaluation") is Dictionary or _replaced(e):
			continue
		var revision := int(e["evaluation"].get("grid_revision", 0))
		if revision != int(_grid.get("revision", 0)) and revision != 0:
			continue
		var key := "%s:%s:%d:%s" % [e.get("author_id", e.get("author", "")), e.get("objective_id", ""), revision, e.get("attempt_id", "")]
		if not groups.has(key):
			groups[key] = []
		groups[key].append(e)
	if groups.is_empty():
		box.add_child(Ui.label("Aucune appréciation disponible. Les courbes apparaîtront avec les évaluations des preuves.", 0, Ui.MUTED, true))
	for key: String in groups:
		var entries: Array = groups[key]
		entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("week", 0)) < int(b.get("week", 0)))
		var revision := int(entries[0]["evaluation"].get("grid_revision", 0))
		var axes: Array = (_grid if revision == int(_grid.get("revision", 0)) else GmixEvidence.default_grid()).get("axes", [])
		var columns: Array = []
		for axis: Dictionary in axes:
			columns.append({"key": axis["id"], "label": "%s (0–%d)" % [axis["label"], (axis["levels"] as Array).size() - 1], "format": "int"})
		var data: Array = []
		for e: Dictionary in entries:
			var scores: Dictionary = e["evaluation"].get("scores", {})
			data.append(scores.merged({"week": e.get("week", 0), "label": str(e["step"]) if e.get("step") != null else "S%d" % int(e.get("week", 0))}))
		var title := "%s · %s · grille %d" % [entries[0].get("author", "Joueur"), entries[0].get("objective_id", ""), revision]
		box.add_child(GmixPanelView.build({"title": title, "type": "chart", "source": "points", "label_key": "label", "columns": columns}, {"points": data}))
		box.add_child(Ui.label("Niveaux ordinaux, sans moyenne entre axes. Les appréciations privées restent réservées au formateur. Les anciennes grilles personnalisées non disponibles ne sont pas tracées.", Ui.MIN_FONT, Ui.MUTED, true))


## Révision remplacée par une correction : elle reste lisible mais n'est plus « à évaluer » (comme le serveur).
func _replaced(e: Dictionary) -> bool:
	return _items.any(func(other: Dictionary) -> bool: return other.get("parent_id") == e.get("id"))


## Crises critiques en cours qui touchent l'objectif (actions ou rôles communs).
func _critical(crises: Array, objective: Dictionary) -> Array:
	return crises.filter(func(c: Dictionary) -> bool:
		if c.get("severity") != "critical" or not c.get("status") in OPEN_CRISIS:
			return false
		var actions: Array = c.get("action_ids", [])
		var roles: Array = c.get("role_ids", [])
		return objective.get("action_ids", []).any(func(a: String) -> bool: return a in actions) \
			or objective.get("role_ids", []).any(func(r: String) -> bool: return r in roles))


func _objective(spec: Dictionary, learning: Dictionary, objective: Dictionary, items: Array, critical: Array) -> void:
	var box := Ui.vbox(Ui.panel(_list), 6)
	box.name = "Objective_%s" % str(objective["id"]).validate_node_name()
	box.add_child(Ui.label("%s · %s" % [objective.get("competency", objective["id"]), objective.get("title", "")], 20, Ui.ACCENT, true))
	var verb := str(objective.get("verb", ""))
	box.add_child(Ui.label("%s %s." % [verb.left(1).to_upper() + verb.substr(1), objective.get("text", "")], 0, Ui.TEXT, true))
	var roles := ", ".join((objective.get("role_ids", []) as Array).map(func(r: String) -> String: return GmixEvidence.role(spec, r)))
	box.add_child(Ui.label("Rôles concernés : %s" % roles, 0, Ui.MUTED, true))
	var missions := (learning.get("missions", []) as Array).filter(func(m: Dictionary) -> bool: return objective["id"] in m.get("objective_ids", []))
	box.add_child(Ui.label("Missions : %s" % GmixEvidence.missions_line(missions), 0, Ui.MUTED, true))
	for crisis: Dictionary in critical:
		box.add_child(Ui.label("Crise critique en cours : %s" % crisis.get("title", ""), 0, Ui.WARN, true))
	box.add_child(Ui.label("Preuve attendue : %s" % objective.get("evidence", ""), 0, Ui.MUTED, true))
	if items.is_empty():
		box.add_child(Ui.label("Aucune preuve déposée pour l'instant.", 0, Ui.MUTED, true))
	for e: Dictionary in items:
		box.add_child(HSeparator.new())
		var card := GmixEvidence.add(box, spec, e, _grid)
		if _replaced(e):
			var note := Ui.label("Révision remplacée par la correction suivante : à lire, pas à évaluer en priorité.", 0, Ui.WARN, true)
			card.add_child(note)
			card.move_child(note, 1)
		var form_host := Ui.vbox(card, 6)
		var caption := "Modifier l'appréciation" if e.has("evaluation") else "Apprécier"
		var toggle := Ui.button(caption, func() -> void: _toggle_form(form_host, e), not e.has("evaluation") and not _replaced(e))
		toggle.name = "EvaluateButton"
		toggle.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		card.add_child(toggle)
		card.move_child(toggle, form_host.get_index())


func _toggle_form(host: VBoxContainer, e: Dictionary) -> void:
	if host.get_child_count() > 0:
		Ui.clear(host)
		_forms.erase(str(e["id"]))
		return
	open_form(host, e)


## Formulaire d'appréciation (EVA-03) : un choix par axe, commentaire, publication à l'auteur.
func open_form(host: VBoxContainer, e: Dictionary) -> void:
	var ev: Dictionary = e.get("evaluation", {})
	var panel := Ui.vbox(Ui.panel(host), 8)
	panel.name = "EvaluationForm"
	panel.add_child(Ui.label("Appréciation de la preuve de %s · %s" % [e.get("author", "?"), team_name], 0, Ui.ACCENT, true))
	var revision := int(_grid.get("revision", 0))
	panel.add_child(Ui.label("Grille révision %d, indicative : chaque axe est lu seul, sans pondération ni note globale. « Non évalué » n'est pas 0." % revision, 0, Ui.MUTED, true))
	var scores: Dictionary = (ev["scores"] as Dictionary).duplicate() if ev.get("scores") is Dictionary else {}
	if scores.is_empty():  # appréciation antérieure aux scores : colonnes historiques
		for axis: Array in GmixEvidence.AXES:
			scores[axis[0]] = ev.get(axis[0])
	if not ev.is_empty() and ev.get("grid_revision") != null and int(ev["grid_revision"]) != revision:
		panel.add_child(Ui.label("Appréciation faite avec la grille révision %d : seuls les axes encore présents sont repris." % int(ev["grid_revision"]), 0, Ui.WARN, true))
	var selects: Array = []
	var axes: Array = []
	for axis: Dictionary in _grid.get("axes", []):
		var row := Ui.hbox(panel, 10)
		var name_label := Ui.label(str(axis["label"]), 0, Ui.TEXT, true)
		name_label.size_flags_horizontal = Control.SIZE_FILL
		name_label.autowrap_mode = TextServer.AUTOWRAP_WORD  # un libellé ne se coupe qu'entre deux mots
		name_label.custom_minimum_size.x = 170
		row.add_child(name_label)
		var levels: Array = axis["levels"]
		var items := [GmixEvidence.NOT_RATED]
		for level in levels.size():
			items.append("%d · %s" % [level, levels[level]])
		var select := Ui.select(items)
		select.name = "Axis_%s" % axis["id"]
		select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var value: Variant = scores.get(axis["id"])
		select.selected = 0 if value == null or int(value) >= levels.size() else int(value) + 1
		row.add_child(select)
		selects.append(select)
		axes.append(str(axis["id"]))
	var comment := TextEdit.new()
	comment.name = "EvaluationComment"
	comment.placeholder_text = "Commentaire pour l'auteur (1 000 caractères au plus)"
	comment.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	comment.custom_minimum_size.y = 72
	comment.text = str(ev.get("comment", ""))
	panel.add_child(comment)
	var publish := CheckBox.new()
	publish.name = "PublishCheck"
	publish.text = "Publier au joueur (l'auteur voit l'appréciation et le commentaire)"
	publish.button_pressed = bool(ev.get("published", false))
	panel.add_child(publish)
	var id := str(e["id"])
	_forms[id] = {"axes": axes, "selects": selects, "comment": comment, "publish": publish, "revision": int(ev.get("revision", 0))}
	var actions := Ui.hbox(panel)
	var save := Ui.button("Enregistrer l'appréciation", func() -> void: _save(id), true)
	save.name = "SaveEvaluationButton"
	actions.add_child(save)
	actions.add_child(Ui.button("Annuler", func() -> void:
		Ui.clear(host)
		_forms.erase(id)
	))


## Corps du PUT : `scores` par axe de la grille (null pour « Non évalué »), révision attendue de l'appréciation.
func body_for(evidence_id: String) -> Dictionary:
	var form: Dictionary = _forms[evidence_id]
	var scores := {}
	for i in (form["axes"] as Array).size():
		var picked: int = (form["selects"][i] as OptionButton).selected
		scores[form["axes"][i]] = null if picked <= 0 else picked - 1
	var body := {"scores": scores}
	body["comment"] = (form["comment"] as TextEdit).text.strip_edges().left(1000)
	body["published"] = (form["publish"] as CheckBox).button_pressed
	body["expected_revision"] = form["revision"]
	return body


func _save(evidence_id: String) -> void:
	var body := body_for(evidence_id)
	_status.text = "Envoi de l'appréciation…"
	var res: Dictionary = await Api.put_json("/api/v1/lobbies/%s/evaluations/%s" % [lobby_id, evidence_id], body)
	if is_inside_tree():
		after_save(res, body["published"])


func after_save(res: Dictionary, published: bool) -> void:
	if res["ok"]:
		_status.text = "Appréciation enregistrée (%s)." % ("publiée à l'auteur" if published else "non publiée")
	elif res["status"] == 409:
		_status.text = "Cette appréciation a été modifiée entre-temps (autre fenêtre ou autre formateur) : la vue est rechargée, vérifiez puis renvoyez."
	else:
		_status.text = "Appréciation non enregistrée : %s" % res["error"]
		return
	reload()
