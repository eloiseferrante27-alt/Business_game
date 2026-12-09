class_name GmixScenarioView
extends RefCounted
## Onglet « Mission » de la tablette pour un scénario à décisions (`state.scenario`, backend/gmix/game/scenario.py,
## pilote MODULIA) : accueil, mission de l'étape, documents (tableaux bruts), choix modifiable puis validation qui le
## verrouille, conséquences des choix validés, bilan noté et Rejouer. Aucun calcul ici : tout vient de la vue publique ;
## le corrigé n'y figure qu'au bilan. `act` : (action_id, values) -> envoi à /actions (module « scenario ») ;
## `copy_sheet` : (rows) -> données brutes de l'étape dans SurExel. Mode guidé (`learning.mode == "guided"`, MOD-03) :
## « Rejouer » devient « Demander à rejouer » (joueur) ou « Nouvelle tentative » (formateur) via `attempt` ("request" ou
## "new") ; les tentatives archivées montrent seulement leur note.

const RESULTS := [
	["network_cost", "Coût réseau (loyer + transport)", "€"],
	["warehouse_capacity", "Capacité de l'entrepôt (emplacements)", ""],
	["quote", "Devis plateaux", "€"],
	["delay", "Délai de livraison des plateaux (jours)", ""],
	["loss", "Perte de capacité fournisseur (bureaux)", ""],
	["trs", "TRS du plan (%)", ""],
	["capacity", "Capacité conforme (bureaux)", ""],
	["production", "Production (bureaux)", ""],
	["deficit", "Déficit (bureaux)", ""],
	["maintenance_cost", "Surcoût maintenance / renfort", "€"],
	["transform_cost", "Transformation (8 € par bureau)", "€"],
	["complete_orders", "Commandes complètes", ""],
	["otif", "OTIF (%)", ""],
	["transport_extra", "Surcoût transport", "€"],
	["total_cost", "Coût opérationnel du mois", "€"],
]


static func build(parent: Control, view: Dictionary, act: Callable, copy_sheet: Callable, learning: Dictionary = {}, attempt := Callable()) -> void:
	var guided: bool = learning.get("mode") == "guided"
	var step := str(view.get("step", "accueil"))
	var head := Ui.vbox(Ui.panel(parent), 6)
	head.add_child(Ui.label(str(view.get("title", "")), 22, Ui.ACCENT, true))
	var marks: Array[String] = []
	for id: String in view.get("steps", []):
		var mark := "✓" if (view.get("choices", {}) as Dictionary).has(id) else ("●" if id == step else "○")
		marks.append("%s %s" % [mark, id])
	GmixVisualCards.steps(head, ["A · Réseau", "B · Achats", "C · Production", "D · Livraison"], int(view.get("done", 0)))
	if view.has("marker"):
		var marker: Dictionary = view["marker"]
		head.add_child(Ui.label("Entrepôt choisi : %s (%s° E ; %s° N)" % [marker["label"], _raw(marker["lon"]), _raw(marker["lat"])], 0, Ui.OK, true))
	if guided:
		head.add_child(Ui.label("Tentative n° %d" % int(learning.get("attempt", 1)), 0, Ui.MUTED))
		for past: Dictionary in learning.get("history", []):
			var bilan: Variant = past.get("bilan")
			head.add_child(Ui.label("Tentative archivée n° %d : %s" % [int(past.get("attempt", 0)), "note %d / 100" % int(bilan["score"]) if bilan is Dictionary else "non terminée"], 0, Ui.MUTED, true))
		if learning.get("replay_requested") != null:
			head.add_child(Ui.label("Demande de rejouer envoyée par %s." % learning["replay_requested"], 0, Ui.WARN, true))
	match step:
		"accueil":
			_welcome(parent, view, act)
		"bilan":
			_bilan(parent, view["bilan"], act)
			if guided:
				_replay(parent, learning, attempt)
			else:
				parent.add_child(Ui.button("Rejouer avec une autre stratégie", func() -> void: act.call("rejouer", {}), true))
		_:
			_mission(parent, view, step, act, copy_sheet)
	if step != "bilan":
		_results(parent, view.get("results", {}))
		if Session.is_manager() and guided:
			parent.add_child(Ui.button("Nouvelle tentative (formateur) : bilans et preuves conservés", func() -> void: attempt.call("new")))
		elif Session.is_manager():
			parent.add_child(Ui.button("Rejouer (formateur) : tout réinitialiser", func() -> void: act.call("rejouer", {})))


static func _welcome(parent: Control, view: Dictionary, act: Callable) -> void:
	var box := Ui.vbox(Ui.panel(parent), 8)
	var welcome: Dictionary = view.get("welcome", {})
	box.add_child(Ui.label("Mission", 20, Ui.ACCENT))
	box.add_child(Ui.label(str(welcome.get("mission", "")), 0, Color.WHITE, true))
	GmixVisualCards.disclosure(box, "Message de la direction", func(host: VBoxContainer) -> void:
		host.add_child(Ui.label(str(welcome.get("direction_note", "")), 0, Ui.MUTED, true)))
	box.add_child(Ui.button("Démarrer la mission A", func() -> void: act.call("commencer", {}), true))


static func _mission(parent: Control, view: Dictionary, step: String, act: Callable, copy_sheet: Callable) -> void:
	for mission: Dictionary in view.get("missions", []):
		if mission["id"] != step:
			continue
		var box := Ui.vbox(Ui.panel(parent), 8)
		box.add_child(Ui.label("Partie %s — %s" % [step, mission["title"]], 20, Ui.ACCENT, true))
		box.add_child(Ui.label("Lieu : %s" % mission["place"], 0, Ui.MUTED))
		box.add_child(Ui.label(str(mission["mission"]), 0, Color.WHITE, true))
		for doc: Dictionary in mission["documents"]:
			GmixVisualCards.disclosure(box, "%s · %s" % [doc["id"], doc["title"]], func(host: VBoxContainer) -> void: _document(host, doc))
		box.add_child(Ui.button("Copier les données dans SurExel (Outils de base)", func() -> void: copy_sheet.call(view.get("sheet", []))))
		box.add_child(Ui.label("Votre décision (modifiable jusqu'à la validation) :", 0, Ui.ACCENT))
		var pending := str((view.get("pending", {}) as Dictionary).get(step, ""))
		var row := Ui.flow(box, 8)
		for option: Dictionary in mission["options"]:
			var id := str(option["id"])
			var choice := Ui.button("%s
%s" % [id, option["label"]], func() -> void: act.call("choisir", {"etape": step, "option": id}), id == pending)
			choice.custom_minimum_size = Vector2(230, 88)
			choice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			row.add_child(choice)
		var confirm := Ui.button("Valider la décision %s (définitif)" % step, func() -> void: act.call("valider", {"etape": step}), true)
		confirm.pressed.connect(func() -> void: confirm.disabled = true)  # une seule transition (le serveur refuse aussi le double envoi)
		confirm.disabled = pending.is_empty()
		confirm.tooltip_text = "Choisissez une option d'abord." if pending.is_empty() else "Le choix %s sera verrouillé." % pending
		box.add_child(confirm)


static func _document(parent: Control, doc: Dictionary) -> void:
	parent.add_child(Ui.label("%s — %s" % [doc["id"], doc["title"]], 0, Ui.ACCENT, true))
	if not str(doc.get("text", "")).is_empty():
		parent.add_child(Ui.label(str(doc["text"]), 0, Ui.MUTED, true))
	var columns: Array = doc["columns"]
	var grid := GridContainer.new()
	grid.columns = columns.size()
	grid.add_theme_constant_override("h_separation", 18)
	for title: Variant in columns:
		grid.add_child(Ui.label(str(title), 0, Ui.ACCENT))
	for line: Array in doc["rows"]:
		for cell: Variant in line:
			grid.add_child(Ui.label(_raw(cell)))
	parent.add_child(grid)


## Donnée brute telle que le document la donne : entiers groupés, décimales toutes gardées (2,3522, pas 2,4).
static func _raw(cell: Variant) -> String:
	if cell is float and cell != floorf(cell):
		return str(cell).replace(".", ",")
	return GameText.number(cell) if cell is float or cell is int else str(cell)


static func _results(parent: Control, results: Dictionary) -> void:
	if results.is_empty():
		return
	var box := Ui.vbox(Ui.panel(parent), 4)
	box.add_child(Ui.label("Conséquences de vos décisions validées", 20, Ui.ACCENT))
	_result_rows(box, results)


static func _result_rows(box: Control, results: Dictionary) -> void:
	var cards := Ui.flow(box, 8)
	for entry: Array in RESULTS:
		if results.has(entry[0]):
			var value: Variant = results[entry[0]]
			var card := GmixVisualCards.metric(cards, str(entry[1]), GameText.money(value) if entry[2] == "€" else GameText.number(value))
			card.custom_minimum_size.x = 210
	if results.has("capacity_ok") and not results["capacity_ok"]:
		box.add_child(Ui.label("Capacité minimale de 1 500 emplacements non respectée : pénalité de capacité.", 0, Ui.WARN, true))


static func _bilan(parent: Control, bilan: Dictionary, act: Callable) -> void:
	var visual := GmixVisualDebrief.new()
	visual.entries = [{"name": "", "report": {"scenario": bilan}}]
	parent.add_child(visual)
	GmixVisualCards.disclosure(parent, "Corrigé des calculs · comparer à mon tableur", func(host: VBoxContainer) -> void:
		var correction: Dictionary = bilan.get("correction", {})
		for key: String in correction:
			GmixVisualCards.disclosure(host, key.replace("_", " ").capitalize(), func(detail: VBoxContainer) -> void:
				_correction_values(detail, correction[key]))
	)



## Mode guidé : le formateur ouvre une nouvelle tentative ; le joueur la demande (une seule demande en cours).
static func _replay(parent: Control, learning: Dictionary, attempt: Callable) -> void:
	if Session.is_manager():
		parent.add_child(Ui.button("Nouvelle tentative (bilans, preuves et feuilles conservés)", func() -> void: attempt.call("new"), true))
		return
	var asked: Variant = learning.get("replay_requested")
	var button := Ui.button("Demander à rejouer" if asked == null else "Demande envoyée (%s)" % asked, func() -> void: attempt.call("request"), true)
	button.disabled = asked != null
	parent.add_child(button)


static func _pairs(values: Dictionary) -> String:
	var parts: Array[String] = []
	for key: String in values:
		parts.append("%s %s" % [key, GameText.money(values[key])])
	return ", ".join(parts)


static func _correction_values(parent: Control, value: Variant) -> void:
	if value is Dictionary:
		for key: Variant in value:
			var row := Ui.hbox(parent, 12)
			row.add_child(Ui.label(str(key).replace("_", " ").capitalize(), 0, Ui.MUTED, true))
			if value[key] is Dictionary or value[key] is Array:
				_correction_values(Ui.vbox(parent, 5), value[key])
			else:
				row.add_child(Ui.label(_raw(value[key]), 20, Ui.ACCENT))
	elif value is Array:
		for item: Variant in value:
			_correction_values(Ui.vbox(Ui.panel(parent), 5), item)
	else:
		parent.add_child(Ui.label(_raw(value), 20, Ui.ACCENT))
