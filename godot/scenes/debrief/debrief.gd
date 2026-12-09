class_name GmixDebrief
extends RefCounted
## Débrief J3 (ADR 0012 §2), même écran pour le joueur, le formateur et l'admin : un verdict par critère, une courbe par critère
## (`criteria[].series`) avec cible et seuil partiel, les aléas, les causes tirées de `log[].kind`, puis leçons, notions et sources.
## Débrief comparé : mêmes courbes, une série par équipe. `entries` : [{name, report}] (une seule entrée hors groupe).
## Tout texte de l'API passe par GameText.esc avant un RichTextLabel ; les Label n'interprètent pas le BBCode.
## Partie pédagogique (`report.objectives`, cahier EVA-06) : une section par objectif après les leçons ; sans ce champ
## (ancienne partie), l'écran reste inchangé. `report.scenario` : score MODULIA du barème fixe, séparé de toute
## appréciation humaine (MOD-06). Le formateur du lobby ouvert (Session) exporte le bilan en JSON ou CSV (EVA-07).

const VERDICTS := {"atteint": "atteint", "partiel": "partiel", "non_atteint": "non atteint", "sans_objet": "sans objet"}
static var VERDICT_COLORS := {"atteint": UiTokens.OK, "partiel": UiTokens.WARN, "non_atteint": UiTokens.ERROR, "sans_objet": UiTokens.MUTED}
const CAUSES := [["decision", "Vos décisions"], ["auto", "Pilote automatique"], ["alea", "Ce que le hasard a imposé"]]


## Fenêtre de lecture défilante, dimensionnée sur la zone visible.
static func show_window(parent: Node, title: String, entries: Array, group_id := "") -> void:
	var dialog := AcceptDialog.new()
	dialog.title = title
	dialog.theme = GmixGameSkin.theme()
	dialog.ok_button_text = "Fermer"
	var column := Ui.scroll_list(dialog, 160)
	column.get_parent().custom_minimum_size.x = 320
	fill(column, entries, group_id)
	dialog.confirmed.connect(dialog.queue_free)
	dialog.canceled.connect(dialog.queue_free)
	parent.add_child(dialog)
	dialog.popup_centered_clamped(Vector2i(1100, 720), Ui.DIALOG_RATIO)


## Débrief comparé d'un groupe ; renvoie le message d'erreur (vide si la fenêtre s'est ouverte).
static func show_group(parent: Node, group_id: String) -> String:
	var res: Dictionary = await Api.get_json("/api/v1/groups/%s/debrief" % group_id)
	if not is_instance_valid(parent):
		return ""
	if not res["ok"]:
		return "Le débrief comparé s'ouvre quand toutes les équipes ont fini leur partie." if res["status"] == 409 else str(res["error"])
	var entries: Array = (res["data"]["teams"] as Array).map(func(team: Dictionary) -> Dictionary: return {"name": str(team["name"]), "report": team["debrief"]})
	show_window(parent, "Débrief comparé : %s" % res["data"]["name"], entries)
	return ""


static func fill(box: Control, entries: Array, group_id := "") -> void:
	Ui.clear(box)
	if entries.is_empty():
		return
	var solo := entries.size() == 1
	var visual := GmixVisualDebrief.new()
	visual.entries = entries
	box.add_child(visual)
	if not group_id.is_empty() and solo:
		var button := Ui.button("Débrief comparé", func() -> void:
			var error := await show_group(box, group_id)
			if not error.is_empty():
				box.add_child(Ui.label(error, 0, Ui.ERROR, true))
		)
		button.name = "DebriefCompareButton"
		button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		box.add_child(button)
	var lobby_id := str(Session.lobby.get("id", ""))
	if solo and Session.lobby.get("is_manager", false) and not lobby_id.is_empty():
		_export_row(box, lobby_id)


## Export côté serveur (formateur) : le fichier reçu est enregistré tel quel dans user://exports.
static func _export_row(box: Control, lobby_id: String) -> void:
	var row := Ui.flow(box, 8)
	row.name = "ExportRow"
	var note := Ui.label("", 0, Ui.MUTED, true)
	for fmt: String in ["json", "csv"]:
		var button := Ui.button("Exporter (%s)" % fmt.to_upper(), func() -> void:
			note.text = "Export en cours…"
			var res := await export_report(note, lobby_id, fmt)
			note.text = res["text"]
			note.add_theme_color_override("font_color", Ui.MUTED if res["ok"] else Ui.ERROR)
		)
		button.name = "Export%sButton" % fmt.to_upper()
		row.add_child(button)
	box.add_child(note)


## GET /lobbies/{id}/debrief/export?fmt=json|csv. Corps brut (CSV non JSON) : requête directe avec le jeton d'Api.
## Renvoie {ok, text, path}.
static func export_report(holder: Node, lobby_id: String, fmt: String) -> Dictionary:
	var http := HTTPRequest.new()
	http.timeout = AppConfig.request_timeout_s
	holder.add_child(http)
	var url := "%s/api/v1/lobbies/%s/debrief/export?fmt=%s" % [AppConfig.api_base_url, lobby_id, fmt]
	if http.request(url, Api.auth_headers()) != OK:
		http.queue_free()
		return {"ok": false, "text": Api.UNREACHABLE, "path": ""}
	var response: Array = await http.request_completed
	http.queue_free()
	if response[0] != HTTPRequest.RESULT_SUCCESS:
		return {"ok": false, "text": Api.UNREACHABLE, "path": ""}
	var body: PackedByteArray = response[3]
	if response[1] != 200:
		return {"ok": false, "text": Api._error_text(response[1], JSON.parse_string(body.get_string_from_utf8())), "path": ""}
	DirAccess.make_dir_recursive_absolute("user://exports")
	var path := "user://exports/bilan-%s.%s" % [lobby_id, fmt]
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return {"ok": false, "text": "Enregistrement impossible : %s" % error_string(FileAccess.get_open_error()), "path": ""}
	file.store_buffer(body)
	file.close()
	return {"ok": true, "text": "Bilan enregistré : %s" % ProjectSettings.globalize_path(path), "path": path}


static func _criterion(box: Control, criterion: Dictionary, entries: Array) -> void:
	var solo := entries.size() == 1
	var unit := str(criterion.get("unit", ""))
	var head := str(criterion["label"])
	if solo:
		head += " : %s" % VERDICTS.get(str(criterion["verdict"]), str(criterion["verdict"]))
		if criterion["verdict"] != "atteint" and criterion.get("worst_week") != null:
			head += " (S%d%s)" % [int(criterion["worst_week"]), " : %s" % criterion["event"] if criterion.get("event") != null else ""]
	box.add_child(Ui.label(head, 0, VERDICT_COLORS.get(str(criterion["verdict"]), Ui.TEXT) if solo else Ui.TEXT, true))
	var chart := GmixPanelView.LineChart.new()
	chart.custom_minimum_size = Vector2(0, 170)
	chart.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var events := {}  # semaine -> titres, tous groupes confondus
	var legend := PackedStringArray()
	var missing := false
	for i in entries.size():
		var report: Dictionary = entries[i]["report"]
		for event: Dictionary in report.get("events", []):
			events[int(event["week"])] = str(event["title"])
		var mine := _find(report.get("criteria", []), str(criterion["id"]))
		var values: Variant = mine.get("series")
		var line := "%s%s" % ["" if solo else "%s : " % entries[i]["name"], GameText.kpi_value(unit, mine.get("final"))]
		if not solo:
			line += " (%s)" % VERDICTS.get(str(mine.get("verdict", "sans_objet")), "")
		legend.append(line)
		if values is Array and not (values as Array).is_empty():
			chart.series.append({"color": GmixPanelView.CHART_COLORS[i % GmixPanelView.CHART_COLORS.size()], "values": values, "target": criterion["target"], "partial": criterion.get("partial")})
			chart.weeks = range(1, (values as Array).size() + 1)
		else:
			missing = true
	chart.marks = events.keys()
	if chart.series.is_empty():
		box.add_child(Ui.label("Courbe indisponible : la série de ce critère n'a pas été fournie.", 0, Ui.MUTED, true))
	else:
		box.add_child(chart)
	var flow := Ui.flow(box, 16)
	for i in legend.size():
		flow.add_child(Ui.label("━ %s" % legend[i], 0, GmixPanelView.CHART_COLORS[i % GmixPanelView.CHART_COLORS.size()]))
	var op := "≥" if criterion["op"] == ">=" else "≤"
	var marks := "cible %s %s (pointillés)" % [op, GameText.kpi_value(unit, criterion["target"])]
	if criterion.get("partial") != null:
		marks += ", partiel %s %s" % [op, GameText.kpi_value(unit, criterion["partial"])]
	box.add_child(Ui.label(marks + (". Courbe incomplète." if missing and not chart.series.is_empty() else ""), 0, Ui.MUTED, true))
	if not events.is_empty():
		var weeks: Array = events.keys()
		weeks.sort()
		box.add_child(Ui.label("Aléas : " + " · ".join(weeks.map(func(w: int) -> String: return "S%d : %s" % [w, events[w]])), 0, Ui.WARN, true))


## « M3 · Soudage : 4 pannes (8 attendues), 12 h d'arrêt, entretien préventif fait » ; `avoided` null sous le seuil de signification.
static func _bottleneck_line(b: Dictionary) -> String:
	var failures := int(b.get("failures", 0))
	var line := "%s : %s %s (%s attendues), %s h d'arrêt" % [b.get("label", ""), GameText.number(failures), "panne" if failures <= 1 else "pannes", GameText.number(b.get("expected")), GameText.number(b.get("down_h"))]
	if b.get("avoided") != null:
		line += ", dont environ %s évitées" % GameText.number(b["avoided"])
	line += ", entretien préventif %s" % ("fait" if b.get("with_preventive", int(b.get("preventive", 0)) > 0) else "non fait")
	if absf(float(b.get("shape", 0.0)) - 1.0) < 0.15:
		line += " (pannes au hasard)"
	return line


static func _find(criteria: Array, id: String) -> Dictionary:
	for item: Dictionary in criteria:
		if item.get("id") == id:
			return item
	return {}


## Causes en trois colonnes (`log[].kind`), puis leçons, notions, historique et valeurs non sourcées.
static func _body(box: Control, report: Dictionary) -> void:
	var log: Array = report.get("log", [])
	if not log.is_empty():
		box.add_child(Ui.label("Causes", 24))
		var columns := Ui.hbox(box, 14)
		for cause: Array in CAUSES:
			var column := Ui.vbox(columns, 6)
			column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			column.custom_minimum_size.x = 120
			column.add_child(Ui.label(cause[1], 0, Ui.ACCENT, true))
			var rows := log.filter(func(e: Dictionary) -> bool: return str(e.get("kind", "decision")) == cause[0])
			if rows.is_empty():
				column.add_child(Ui.label("Aucune.", 0, Ui.MUTED, true))
			for e: Dictionary in rows:
				var who := ""
				if cause[0] == "decision" and e.get("name") != null:
					who = "%s (%s) : " % [e["name"], e.get("by", "")]
				column.add_child(Ui.label("S%d · %s%s" % [int(e["week"]), who, e["summary"]], 0, Ui.TEXT, true))
	var bottlenecks: Array = report.get("bottlenecks", [])
	if not bottlenecks.is_empty():
		box.add_child(Ui.label("Pannes et arrêt des goulots", 24))
		for b: Dictionary in bottlenecks:
			box.add_child(Ui.label(_bottleneck_line(b), 0, Ui.TEXT, true))
	var by_product: Array = report.get("by_product", [])
	if by_product.size() > 1:  # à un seul produit, le bloc doublerait le bilan
		box.add_child(Ui.label("Par produit", 24))
		for p: Dictionary in by_product:
			var otif := "n.d." if p.get("otif") == null else GameText.kpi_value("%", p["otif"])
			box.add_child(Ui.label("%s : %s produits (%s palettes), %s expédiés, OTIF %s" % [p.get("name", ""), GameText.number(p.get("quantity")), GameText.number(p.get("pallets")), GameText.number(p.get("shipped")), otif], 0, Ui.TEXT, true))
	var spares: Dictionary = report.get("spares", {})
	if spares.has("total"):  # total seul : une ligne par semaine encombrerait le débrief
		var t: Dictionary = spares["total"]
		box.add_child(Ui.label("Pièces de rechange", 24))
		box.add_child(Ui.label("%s pièces utilisées, %s pannes ont attendu une pièce (%s min d'attente), achats %s, possession %s." % [GameText.number(t.get("used")), GameText.number(t.get("missing")), GameText.number(t.get("wait_min")), GameText.money(t.get("purchase")), GameText.money(t.get("holding"))], 0, Ui.TEXT, true))
		box.add_child(Ui.label("Une panne dure le temps de réparation (MTTR), plus le délai de livraison si la pièce manque : un stock de pièces de rechange bien dimensionné évite cet arrêt, mais sa possession a un coût.", 0, Ui.MUTED, true))
	var investments: Array = report.get("investments", [])  # présent seulement avec une finance
	if not investments.is_empty():
		box.add_child(Ui.label("Investissements", 24))
		for inv: Dictionary in investments:
			box.add_child(Ui.label("%s (réalisé en S%d) : %s" % [inv.get("label", ""), int(inv.get("week", 0)), inv.get("text", "")], 0, Ui.TEXT, true))
	var text := Ui.rich()
	text.text = GameText.debrief_bbcode(report, false)
	box.add_child(text)
	_scenario(box, report)
	_objectives(box, report)


## MOD-06 : score du barème fixe MODULIA, étape par étape ; l'appréciation du formateur reste à part (par preuve).
static func _scenario(box: Control, report: Dictionary) -> void:
	var sc: Variant = report.get("scenario")
	if not sc is Dictionary or sc.get("score") == null:
		return
	var head := Ui.label("Score MODULIA (barème fixe du scénario)", 24)
	head.name = "ScenarioScore"
	box.add_child(head)
	var decisions: Array = sc.get("decisions", [])
	var total := 0
	for d: Dictionary in decisions:
		total += int(d.get("max", 0))
	var line := "Score : %d points sur %d" % [int(sc["score"]), total if total > 0 else 100]
	if int(sc.get("penalty", 0)) > 0:
		line += " (pénalité de %d points incluse)" % int(sc["penalty"])
	box.add_child(Ui.label(line, 0, Ui.ACCENT, true))
	for d: Dictionary in decisions:
		var text := "Étape %s · %s : choix %s, %d/%d (référence %s)" % [d.get("step", ""), d.get("title", ""), d.get("choice", ""), int(d.get("note", 0)), int(d.get("max", 0)), d.get("reference", "")]
		if not str(d.get("comment", "")).is_empty():
			text += ". %s" % d["comment"]
		box.add_child(Ui.label(text, 0, Ui.TEXT, true))
	var results: Dictionary = sc.get("results", {})
	if not results.is_empty():
		box.add_child(Ui.label("Production %s · OTIF %s · coût total %s" % [GameText.number(results.get("production")), GameText.kpi_value("%", results.get("otif")), GameText.money(results.get("total_cost"))], 0, Ui.TEXT, true))
	for context in sc.get("context", []):
		box.add_child(Ui.label(str(context), 0, Ui.MUTED, true))
	box.add_child(Ui.label("Ce score vient du barème fixe du scénario. L'appréciation du formateur (quatre axes, par preuve, dans les objectifs ci-dessous) en est distincte : elle ne s'y ajoute pas et ne le modifie pas.", 0, Ui.MUTED, true))


## EVA-06 : une section par objectif (situation, décisions liées, preuves et appréciations lisibles, question, notions).
static func _objectives(box: Control, report: Dictionary) -> void:
	var sections: Variant = report.get("objectives")
	if not sections is Array or (sections as Array).is_empty():
		return
	var head := Ui.label("Objectifs pédagogiques", 24)
	head.name = "ObjectivesHeading"
	box.add_child(head)
	var cautions := {}
	for section: Dictionary in sections:
		cautions[str(section.get("caution", ""))] = true
	cautions.erase("")
	for caution: String in cautions:
		box.add_child(Ui.label("Prudence : %s" % caution, 0, Ui.WARN, true))
	var spec := Session.spec()
	for section: Dictionary in sections:
		var o: Dictionary = section.get("objective", {})
		var card := Ui.vbox(Ui.panel(box), 6)
		card.name = "DebriefObjective_%s" % str(o.get("id", "")).validate_node_name()
		card.add_child(Ui.label(str(o.get("title", o.get("id", ""))), 20, Ui.ACCENT, true))
		var verb := str(o.get("verb", ""))
		card.add_child(Ui.label("Objectif : %s %s." % [verb.left(1).to_upper() + verb.substr(1), o.get("text", "")], 0, Ui.TEXT, true))
		card.add_child(Ui.label("Situation : %s" % GmixEvidence.missions_line(section.get("missions", [])), 0, Ui.TEXT, true))
		var decisions: Array = section.get("decisions", [])
		card.add_child(Ui.label("Décisions liées (journal de l'équipe)", 0, Ui.ACCENT, true))
		if decisions.is_empty():
			card.add_child(Ui.label("Aucune décision du journal n'est liée à cet objectif.", 0, Ui.MUTED, true))
		for d: Dictionary in decisions:
			var who := "%s (%s)" % [d.get("name", "?"), d.get("by", "")] if d.get("name") != null else str(d.get("by", ""))
			card.add_child(Ui.label("S%d · %s : %s" % [int(d.get("week", 0)), who, d.get("summary", "")], 0, Ui.TEXT, true))
		var evidence: Array = section.get("evidence", [])
		card.add_child(Ui.label("Preuves", 0, Ui.ACCENT, true))
		if evidence.is_empty():
			card.add_child(Ui.label("Aucune preuve lisible pour cet objectif.", 0, Ui.MUTED, true))
		for e: Dictionary in evidence:
			GmixEvidence.add(card, spec, e)
		card.add_child(Ui.label("Question de débrief : %s" % section.get("question", o.get("question", "")), 0, Ui.TEXT, true))
		for notion: Dictionary in section.get("notions", []):
			var source := " (%s)" % notion["citation"] if notion.get("citation") else ""
			card.add_child(Ui.label("Notion · %s : %s%s" % [notion.get("title", ""), notion.get("text", ""), source], 0, Ui.MUTED, true))
