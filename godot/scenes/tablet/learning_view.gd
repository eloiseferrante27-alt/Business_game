class_name GmixLearningView
extends RefCounted
## Onglet « Ma mission » de la tablette (jeux hebdomadaires avec `state.learning`, docs/pedagogie/contrats.md) :
## missions, objectif, consigne, contraintes, données lues dans l'état public, outils, actions avec le rôle habilité,
## formulaire de preuve (EVA-01/02) et « Mes preuves » avec révisions et retour publié du formateur. Aucun calcul de jeu ;
## une proposition du moteur (`alert.action`) n'est envoyée qu'après confirmation du joueur. Les saisies vivent dans
## `tablet.drafts` : elles survivent à la reconstruction de la tablette et à une erreur réseau (REC-17).

const STATUS := {
	"a_decouvrir": ["À découvrir", "○"],
	"en_travail": ["En travail", "◐"],
	"preuve_deposee": ["Preuve déposée", "●"],
	"evaluee": ["Évaluée", "✓"],
}
const DIAGNOSTIC_MAX := 500
const JUSTIFICATION_MAX := 1000
const REFS_MAX := 10
const AXES := [["diagnostic", "Diagnostic"], ["analyse", "Analyse"], ["decision", "Décision"], ["reflexion", "Réflexion"]]


static func build(parent: Control, tablet: GmixTablet) -> void:
	var spec := Session.spec()
	var state := Session.state()
	var learning: Dictionary = state["learning"]
	var head := Ui.vbox(Ui.panel(parent), 4)
	head.add_child(Ui.label("Ma mission", 22, Ui.ACCENT))
	if learning.get("week_label") != null:
		head.add_child(Ui.label("Semaine %s : %s" % [GameText.number(state.get("week")), learning["week_label"]], 0, Ui.MUTED, true))
	var focus: Array = learning.get("focus", [])
	var missions: Array = learning.get("missions", []).duplicate()
	missions.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return focus.has(a["id"]) and not focus.has(b["id"]))
	for mission: Dictionary in missions:
		_mission(parent, tablet, spec, state, mission, focus.has(mission["id"]))
	_my_evidence(parent, tablet, learning)


static func _mission(parent: Control, tablet: GmixTablet, spec: Dictionary, state: Dictionary, mission: Dictionary, focused: bool) -> void:
	var box := Ui.vbox(Ui.panel(parent), 6)
	var title := Ui.hbox(box)
	var name := Ui.label(str(mission["title"]), 20, Ui.ACCENT, true)
	title.add_child(name)
	var status: Array = STATUS.get(str(mission.get("status")), [str(mission.get("status")), "○"])
	title.add_child(Ui.badge("%s %s" % [status[1], status[0]], Ui.OK if mission.get("status") in ["preuve_deposee", "evaluee"] else Color.WHITE))
	if focused:
		title.add_child(Ui.badge("★ Mise en avant cette semaine", Ui.WARN))
	for objective: Dictionary in mission.get("objectives", []):
		box.add_child(Ui.label("Objectif : %s" % objective["title"], 0, Ui.MUTED, true))
	var detail := Ui.vbox(box, 6)
	detail.visible = false
	var expand := Ui.button("Brief et données ▸", func() -> void: pass)
	expand.pressed.connect(func() -> void:
		detail.visible = not detail.visible
		expand.text = "Masquer le brief ▾" if detail.visible else "Brief et données ▸"
		GmixGameSkin.apply(box))
	box.add_child(expand)
	box.move_child(expand, detail.get_index())
	detail.add_child(Ui.label(str(mission["instruction"]), 0, Ui.TEXT, true))
	for constraint: String in mission.get("constraints", []):
		detail.add_child(Ui.label("• %s" % constraint, Ui.MIN_FONT, Ui.MUTED, true))
	for source: Dictionary in mission.get("sources", []):
		detail.add_child(Ui.label(str(source["label"]), 0, Ui.ACCENT, true))
		for line: String in source_lines(str(source["path"]), spec, state):
			detail.add_child(Ui.label(line, Ui.MIN_FONT, Ui.MUTED, true))
	var tools := Ui.flow(box, 8)
	for tool: Dictionary in mission.get("tools", []):
		match str(tool["id"]):
			"surexel":
				tools.add_child(Ui.button("SurExel : feuille de la mission", tablet.open_sheet.bind(GmixTablet.mission_sheet(str(mission["id"]))), false, "tools"))
			"carte":
				tools.add_child(Ui.button(str(tool["label"]), tablet.open_basic.bind("carte"), false, "tools"))
			"recherche":
				tools.add_child(Ui.button(str(tool["label"]), tablet.open_basic.bind("recherche"), false, "tools"))
			_:
				tools.add_child(Ui.label(str(tool["label"]), 0, Ui.MUTED))
	var rows := sheet_rows(mission, spec, state)
	if not rows.is_empty():
		tools.add_child(Ui.button("Copier les données dans SurExel", func() -> void: tablet.copy_sheet(rows, str(mission["id"])), false, "copy"))
	box.add_child(Ui.label("Actions concernées", 0, Ui.ACCENT))
	for action_id: String in mission.get("action_ids", []):
		action_row(box, tablet, spec, state, action_id)
	_evidence_form(box, tablet, state, mission)


## Une action de la mission ou d'une crise : rôle habilité, bouton vers la page du département (formulaire existant) et,
## au plus, une proposition du moteur (`state.alerts[].action`) que le joueur confirme avant l'envoi.
static func action_row(parent: Control, tablet: GmixTablet, spec: Dictionary, state: Dictionary, action_id: String, compact := false) -> void:
	var found := _action(spec, action_id)
	if found.is_empty():
		parent.add_child(Ui.label("%s : absente de cette partie." % action_id, 0, Ui.MUTED, true))
		return
	var module: Dictionary = found["module"]
	var role_id := Session.action_owner(str(module["id"]), action_id)
	var holders := Session.role_holders(role_id)
	var who := "%s (%s)" % [GameText.role_title(spec, role_id), ", ".join(holders) if not holders.is_empty() else "vacant"]
	var reason := Session.action_block(str(module["id"]), action_id)
	var row := Ui.flow(parent, 8)
	var text := Ui.label(str(found["action"]["label"]) if compact else "%s — rôle habilité : %s" % [found["action"]["label"], who], 0, Color.WHITE if reason.is_empty() else Ui.MUTED, true)
	text.tooltip_text = "Rôle habilité : " + who
	text.custom_minimum_size.x = 230 if compact else 320
	row.add_child(text)
	row.add_child(Ui.button("Ouvrir le formulaire", tablet.open_action.bind(str(module["id"]))))
	if not Session.guided():
		row.add_child(Ui.button("Rejoindre le poste", tablet.visit_action.bind(str(module["id"]))))
	if not reason.is_empty():
		parent.add_child(Ui.label("Lecture seule : %s" % reason, Ui.MIN_FONT, Ui.MUTED, true))
		return
	for alert: Dictionary in state.get("alerts", []):
		var proposal: Variant = alert.get("action")
		if proposal is Dictionary and proposal.get("action_id") == action_id:
			var values := _values_text(spec, found["action"], proposal.get("values", {}))
			var line := Ui.flow(parent, 8)
			line.add_child(Ui.label("Proposition du moteur : %s" % values, Ui.MIN_FONT, Ui.MUTED, true))
			line.add_child(Ui.button("Examiner et confirmer", func() -> void:
				Ui.confirm(tablet, str(found["action"]["label"]), "%s\n%s\nLe serveur vérifie budget, minimum fournisseur et capacité ; rien n'est garanti avant sa réponse." % [alert.get("text", ""), values], "Confirmer", func() -> void: tablet.alert_action.emit(proposal))))
			return  # au plus une proposition (TAB-01..03)


static func _action(spec: Dictionary, action_id: String) -> Dictionary:
	for module: Dictionary in spec.get("modules", []):
		for action: Dictionary in module["actions"]:
			if action["id"] == action_id:
				return {"module": module, "action": action}
	return {}


## « Matière et fournisseur : Tôle… · Palettes : 6 » d'après les champs de l'action.
static func _values_text(spec: Dictionary, action: Dictionary, values: Dictionary) -> String:
	var parts := PackedStringArray()
	for field: Dictionary in action["fields"]:
		var value: Variant = values.get(field["id"])
		if value == null:
			continue
		var shown := GameText.number(value) if value is float or value is int else str(value)
		var source: Variant = field.get("source")
		var options: Array = spec.get(source, []) if source is String else field.get("options", []) if field.get("options") is Array else []
		for option: Dictionary in options:
			if option.get("id") == value:
				shown = str(option.get("label", option.get("name", value)))
		parts.append("%s : %s" % [field["label"], shown])
	return " · ".join(parts)


static func _v(value: Variant, unit := "") -> String:
	if value == null:
		return "non mesuré"  # KPI-02 : jamais 0 pour une absence, et pas d'unité derrière
	return GameText.number(value) + unit


## Valeurs d'une source de la mission lues dans l'état public (`state`) ou la spec publique (`offers`).
static func source_lines(path: String, spec: Dictionary, state: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var factory: Dictionary = state.get("factory", {})
	var stocks: Dictionary = factory.get("stocks", {})
	match path:
		"factory.stocks.mp", "pending":
			for mp: Dictionary in stocks.get("mp", []):
				if path == "pending":
					out.append("%s : %s palette(s) en route" % [mp.get("name"), _v(mp.get("pending"))])
				else:
					out.append("%s : %s palette(s) en stock sur %s de capacité, %s en route, point de commande %s" % [mp.get("name"), _v(mp.get("pallets")), _v(mp.get("capacity_pallets")), _v(mp.get("pending")), _v(mp.get("reorder_point"))])
			if path == "pending":
				for order: Variant in state.get("pending", []):
					out.append(str(order))
		"factory.stocks.pf":
			var pf: Dictionary = stocks.get("pf", {})
			if not pf.is_empty():
				out.append("Produits finis : %s unité(s), %s palette(s) sur %s, minimum %s" % [_v(pf.get("quantity")), _v(pf.get("pallets")), _v(pf.get("capacity_pallets")), _v(pf.get("min"))])
		"factory.stocks.spares":
			for spare: Dictionary in stocks.get("spares", []):
				out.append("%s : %s en stock (cible %s), %s en route, %s en attente" % [spare.get("name"), _v(spare.get("quantity")), _v(spare.get("target")), _v(spare.get("pending")), _v(spare.get("waiting"))])
		"factory.lines":
			for line: Dictionary in factory.get("lines", []):
				out.append("%s : goulot %s, heures productives attendues %s, réelles %s, cadence %s, encours %s, TRS %s" % [line.get("name"), line.get("bottleneck_id"), _v(line.get("expected_h"), " h"), _v(line.get("real_h"), " h"), _v(line.get("production_rate"), " /h"), _v(line.get("wip")), _v(line.get("trs"), " %")])
		"factory.machines":
			for machine: Dictionary in factory.get("machines", []):
				out.append("%s%s : %s, disponibilité %s, pannes %s" % [machine.get("name"), " (goulot)" if machine.get("bottleneck", false) else "", str(machine.get("state", "")).replace("_", " "), _v(machine.get("availability"), " %"), _v(machine.get("failures"))])
		"factory.orders":
			var orders: Dictionary = factory.get("orders", {})
			for order: Dictionary in orders.get("production", []):
				out.append("OF %s (ligne %s) : %s / %s, %s" % [order.get("id"), order.get("line_id"), _v(order.get("done")), _v(order.get("quantity")), order.get("status")])
			var counts := {}
			for order: Dictionary in orders.get("customer", []):
				counts[order.get("status")] = int(counts.get(order.get("status"), 0)) + 1
			if not counts.is_empty():
				out.append("Commandes clients : " + ", ".join(counts.keys().map(func(key: Variant) -> String: return "%d %s" % [counts[key], str(key).replace("_", " ")])))
		"history":
			for week: Dictionary in state.get("history", []):
				var failures := 0
				var down := 0.0
				for wear: Dictionary in (week.get("wear", {}) as Dictionary).values():  # machines goulots (moteur)
					failures += int(wear.get("failures", 0))
					down += float(wear.get("down_h", 0.0))
				out.append("S%s : OTIF %s, TRS %s, ruptures %s, pannes au goulot %d (arrêt %s h), trésorerie %s" % [_v(week.get("week")), _v(week.get("otif"), " %"), _v(week.get("trs"), " %"), _v(week.get("stockouts")), failures, GameText.number(down), "non mesurée" if week.get("cash") == null else GameText.money(week.get("cash"))])
		"kpis":
			var values: Dictionary = state.get("kpis", {})
			for kpi: Array in GameText.KPIS:
				if values.has(kpi[0]):
					out.append("%s : %s" % [kpi[1], "Non mesuré" if values[kpi[0]] == null else GameText.kpi_value(kpi[2], values[kpi[0]])])
		"offers":
			for offer: Dictionary in spec.get("offers", []):
				out.append(str(offer.get("label", offer.get("id"))))
		"scenario.documents":
			out.append("Documents de l'étape : onglet « Mission ».")
	if out.is_empty():
		out.append("Non mesuré pour l'instant." if path in ["history", "kpis"] else "Aucune donnée pour l'instant.")
	return out


## Données brutes des sources de la mission pour SurExel : une ligne par valeur (titre de source, puis lignes).
static func sheet_rows(mission: Dictionary, spec: Dictionary, state: Dictionary) -> Array:
	var rows: Array = []
	for source: Dictionary in mission.get("sources", []):
		rows.append([str(source["label"])])
		for line: String in source_lines(str(source["path"]), spec, state):
			rows.append([line])
	return rows


# --- preuves (EVA-01/02) ---------------------------------------------------------------------------------------------


static func _evidence_form(box: Control, tablet: GmixTablet, state: Dictionary, mission: Dictionary) -> void:
	var mission_id := str(mission["id"])
	var draft: Dictionary = tablet.drafts.get(mission_id, {})
	if not draft.get("open", false):
		box.add_child(Ui.button("Déposer une preuve", func() -> void:
			tablet.drafts[mission_id] = new_draft(mission)
			tablet.refresh(), true))
		return
	var form := Ui.vbox(Ui.panel(box), 6)
	var heading := "Corriger ma preuve (révision %d)" % (int(draft["expected_revision"]) + 1) if draft.get("parent_id") != null else "Déposer une preuve"
	form.add_child(Ui.label(heading, 20, Ui.ACCENT))
	var objectives: Array = mission.get("objectives", [])
	if objectives.size() > 1 and draft.get("parent_id") == null:  # une correction garde l'objectif d'origine
		var pick := Ui.select(objectives.map(func(o: Dictionary) -> String: return str(o["title"])))
		for i in objectives.size():
			if objectives[i]["id"] == draft["objective_id"]:
				pick.selected = i
		pick.item_selected.connect(func(i: int) -> void: _edit(draft, "objective_id", objectives[i]["id"]))
		form.add_child(pick)
	_text_area(form, draft, "diagnostic", "Diagnostic : quels faits, quel problème ?", DIAGNOSTIC_MAX, 90)
	_text_area(form, draft, "justification", "Justification : calcul, hypothèses, choix retenu.", JUSTIFICATION_MAX, 130)
	form.add_child(Ui.label("Décisions réelles du journal liées à cette preuve (%d au plus)" % REFS_MAX, 0, Ui.MUTED, true))
	var any := false
	var log: Array = state.get("log", [])
	for entry: Dictionary in log:
		if entry.get("kind") != "decision":
			continue
		any = true
		var check := CheckBox.new()
		check.text = "S%s · %s : %s" % [GameText.number(entry.get("week")), entry.get("name", "?"), entry.get("summary", "")]
		check.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		check.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var ref := decision_ref(entry)
		check.button_pressed = (draft["refs"] as Array).has(ref)
		check.toggled.connect(func(on: bool) -> void:
			var refs: Array = draft["refs"]
			if on and not refs.has(ref):
				if refs.size() >= REFS_MAX:
					check.set_pressed_no_signal(false)
					return
				refs.append(ref)
			elif not on:
				refs.erase(ref)
			_edit(draft, "refs", refs))
		form.add_child(check)
	if not any:
		form.add_child(Ui.label("Aucune décision au journal pour l'instant.", Ui.MIN_FONT, Ui.MUTED, true))
	var shared := CheckBox.new()
	shared.text = "Partager avec l'équipe"
	shared.button_pressed = draft["shared"]
	shared.toggled.connect(func(on: bool) -> void: _edit(draft, "shared", on))
	form.add_child(shared)
	var extract := CheckBox.new()
	extract.text = "Joindre un extrait de la feuille SurExel « %s » (20 lignes × 6 colonnes au plus)" % draft["sheet_id"]
	extract.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	extract.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	extract.button_pressed = draft["extract"]
	extract.toggled.connect(func(on: bool) -> void: _edit(draft, "extract", on))
	form.add_child(extract)
	if draft.get("parent_id") == null:  # EVA-02 : brouillon serveur, relu à la reconnexion
		form.add_child(Ui.label("Brouillon personnel : visible par vous seul, enregistré automatiquement. %s" % draft.get("draft_note", ""), Ui.MIN_FONT, Ui.MUTED, true))
	if not str(draft.get("error", "")).is_empty():
		form.add_child(Ui.label(str(draft["error"]), 0, Ui.ERROR, true))
	var row := Ui.flow(form, 8)
	var send := Ui.button("Envoi…" if draft.get("sending", false) else "Déposer (définitif, corrigeable par révision)", func() -> void: submit(tablet, mission_id), true)
	send.disabled = draft.get("sending", false)
	row.add_child(send)
	row.add_child(Ui.button("Fermer le formulaire (saisies gardées)", func() -> void:
		draft["open"] = false
		tablet.refresh()))


static func new_draft(mission: Dictionary, from: Dictionary = {}) -> Dictionary:
	var objectives: Array = mission.get("objective_ids", [])
	return {
		"open": true,
		"mission_id": mission["id"],
		"objective_id": from.get("objective_id", objectives[0] if not objectives.is_empty() else ""),
		"diagnostic": from.get("diagnostic", ""),
		"justification": from.get("justification", ""),
		"refs": (from.get("action_refs", []) as Array).filter(func(ref: Variant) -> bool: return ref is Dictionary).map(decision_ref),
		"shared": from.get("shared", false),
		"extract": false,
		"sheet_id": GmixTablet.mission_sheet(str(mission["id"])),
		"parent_id": from.get("id"),
		"expected_revision": from.get("revision"),
		"key": "",
		"error": "",
		"draft_revision": 0,  # révision du brouillon serveur (PUT /drafts/{mission_id})
		"draft_key": "",  # clé d'idempotence du prochain enregistrement du brouillon
		"dirty": false,
		"edited_at": 0,
	}


## Référence d'une décision du journal, recopiée telle quelle ({week, action, summary}) : le serveur la retrouve dans le
## journal complet (les index de `state.log`, limité aux dernières entrées, ne sont pas stables).
static func decision_ref(entry: Dictionary) -> Dictionary:
	return {"week": int(entry["week"]) if entry.get("week") != null else null, "action": entry.get("action"), "summary": entry.get("summary")}


static func _edit(draft: Dictionary, field: String, value: Variant) -> void:
	draft[field] = value
	draft["dirty"] = true  # la tablette l'enregistre après un court délai sans frappe
	draft["edited_at"] = Time.get_ticks_msec()
	draft["draft_key"] = ""
	draft["key"] = ""  # contenu modifié : nouvelle intention, nouvelle clé (la même clé resservirait un autre contenu : 409)


## Zone de texte bornée avec compteur ; la saisie va dans le brouillon à chaque frappe.
static func _text_area(form: Control, draft: Dictionary, field: String, placeholder: String, limit: int, height: int) -> void:
	var edit := TextEdit.new()
	edit.placeholder_text = placeholder
	edit.text = str(draft[field])
	edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	edit.custom_minimum_size.y = height
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	form.add_child(edit)
	var count := Ui.label("", Ui.MIN_FONT, Ui.MUTED)
	count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	form.add_child(count)
	var update := func() -> void:
		var n := edit.text.length()
		count.text = "%d / %d caractères" % [n, limit]
		count.add_theme_color_override("font_color", Ui.ERROR if n > limit else Ui.MUTED)
	update.call()
	edit.text_changed.connect(func() -> void:
		_edit(draft, field, edit.text)
		update.call())


## Vérifie puis envoie le brouillon ; la clé d'idempotence est créée une fois et resservie après une erreur réseau.
static func submit(tablet: GmixTablet, mission_id: String) -> void:
	var draft: Dictionary = tablet.drafts.get(mission_id, {})
	var diagnostic := str(draft.get("diagnostic", "")).strip_edges()
	var justification := str(draft.get("justification", "")).strip_edges()
	var problem := ""
	if diagnostic.is_empty() or justification.is_empty():
		problem = "Diagnostic et justification sont obligatoires."
	elif diagnostic.length() > DIAGNOSTIC_MAX or justification.length() > JUSTIFICATION_MAX:
		problem = "Diagnostic : %d caractères au plus ; justification : %d au plus. Raccourcissez avant d'envoyer." % [DIAGNOSTIC_MAX, JUSTIFICATION_MAX]
	var body := {
		"objective_id": draft["objective_id"], "mission_id": mission_id, "diagnostic": diagnostic,
		"justification": justification, "action_refs": draft["refs"], "shared": draft["shared"],
	}
	if problem.is_empty() and draft["extract"]:
		var cells := tablet.sheet_cells(str(draft["sheet_id"]))
		var extent := GmixSurExel.extent(cells)
		if extent.x > GmixSurExel.ROWS or extent.y > GmixSurExel.COLS:
			problem = "Extrait refusé : la feuille occupe %d lignes × %d colonnes, un extrait en accepte 20 × 6. Rien n'est tronqué : copiez la partie utile dans une feuille dédiée." % [extent.x, extent.y]
		elif extent.x == 0:
			problem = "La feuille « %s » est vide : décochez l'extrait ou remplissez-la." % draft["sheet_id"]
		else:
			body["sheet_extract"] = GmixSurExel.crop(cells, extent)
	if draft.get("parent_id") == null:
		body["draft_key"] = mission_id  # le serveur supprime le brouillon au dépôt
	if draft.get("parent_id") != null:
		body["parent_id"] = draft["parent_id"]
		body["expected_revision"] = int(draft["expected_revision"])
	draft["error"] = problem
	if not problem.is_empty():
		tablet.refresh()
		return
	if str(draft["key"]).is_empty():
		draft["key"] = GmixTablet.idempotency_key("ev")
	body["idempotency_key"] = draft["key"]
	draft["sending"] = true
	tablet.refresh()
	var res: Dictionary = await Api.post_json(Session.url("/evidence"), body)
	draft["sending"] = false
	if not res["ok"]:
		draft["error"] = "Preuve non déposée : %s Vos saisies sont conservées ; renvoyez quand le serveur répond." % res["error"]
		tablet.refresh()
		return
	tablet.drafts.erase(mission_id)
	tablet.last_deposit = res["data"]
	if res["data"].get("replayed", false):  # renvoi après une réponse perdue : le serveur l'avait déjà enregistrée
		tablet.info.emit("Preuve déjà reçue par le serveur : renvoi reconnu, aucun doublon (révision %d)." % int(res["data"].get("revision", 1)))
	else:
		tablet.info.emit("Preuve déposée (révision %d)." % int(res["data"].get("revision", 1)))
	await tablet.load_evidence()


# --- mes preuves -----------------------------------------------------------------------------------------------------


static func _my_evidence(parent: Control, tablet: GmixTablet, learning: Dictionary) -> void:
	var box := Ui.vbox(Ui.panel(parent), 6)
	var head := Ui.hbox(box)
	head.add_child(Ui.label("Mes preuves", 20, Ui.ACCENT))
	Ui.spacer(head)
	head.add_child(Ui.button("Actualiser", tablet.load_evidence))
	var me := str(Api.user.get("id", ""))
	var mine: Array = tablet.evidence.filter(func(item: Dictionary) -> bool: return str(item.get("author_id")) == me)
	if mine.is_empty():
		box.add_child(Ui.label("Aucune preuve déposée." if tablet.evidence_loaded else "Liste non chargée (hors ligne).", 0, Ui.MUTED, true))
	var corrected := {}
	for item: Dictionary in mine:
		if item.get("parent_id") != null:
			corrected[item["parent_id"]] = true
	var missions := {}
	for mission: Dictionary in learning.get("missions", []):
		missions[mission["id"]] = mission
	for item: Dictionary in mine:
		var card := Ui.vbox(Ui.panel(box), 4)
		var mission: Dictionary = missions.get(item.get("mission_id"), {})
		card.add_child(Ui.label("%s · révision %d · S%s · %s%s" % [mission.get("title", item.get("objective_id")), int(item.get("revision", 1)), GameText.number(item.get("week")), str(item.get("created_at", "")).left(16).replace("T", " "), " · partagée" if item.get("shared", false) else ""], 0, Ui.ACCENT, true))
		card.add_child(Ui.label("Diagnostic : %s" % item.get("diagnostic", ""), Ui.MIN_FONT, Color.WHITE, true))
		card.add_child(Ui.label("Justification : %s" % item.get("justification", ""), Ui.MIN_FONT, Color.WHITE, true))
		for ref: Variant in item.get("action_refs", []):
			if ref is Dictionary:
				card.add_child(Ui.label("Décision liée : S%s · %s" % [GameText.number(ref.get("week")), ref.get("summary", "")], Ui.MIN_FONT, Ui.MUTED, true))
		if item.get("sheet_extract") is Array:
			card.add_child(Ui.label("Extrait de feuille joint : %d ligne(s)." % (item["sheet_extract"] as Array).size(), Ui.MIN_FONT, Ui.MUTED))
		var evaluation: Variant = item.get("evaluation")
		if evaluation is Dictionary and evaluation.get("published", false):
			var marks := PackedStringArray()
			for axis: Array in AXES:
				var mark: Variant = evaluation.get(axis[0])
				marks.append("%s %s" % [axis[1], "non évalué" if mark == null else "%d / 2" % int(mark)])
			card.add_child(Ui.label("Retour du formateur : %s" % " · ".join(marks), 0, Ui.OK, true))
			if not str(evaluation.get("comment", "")).is_empty():
				card.add_child(Ui.label(str(evaluation["comment"]), Ui.MIN_FONT, Ui.OK, true))
		if not corrected.has(item["id"]) and not mission.is_empty():
			card.add_child(Ui.button("Corriger (nouvelle révision)", func() -> void:
				tablet.drafts[str(mission["id"])] = new_draft(mission, item)
				tablet.refresh()))
