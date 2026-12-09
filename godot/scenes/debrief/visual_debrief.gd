class_name GmixVisualDebrief
extends VBoxContainer
## Bilan exploratoire : un indicateur, une semaine ou un objectif à la fois. Aucun score pédagogique inventé.
var entries: Array = []
var team_index := 0
var page := "results"
var metric_index := 0
var objective_index := 0
var week := 1
var _body: VBoxContainer

func _ready() -> void:
	theme = GmixGameSkin.theme()
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 12)
	_body = Ui.vbox(self, 12)
	render()

func report() -> Dictionary:
	return entries[team_index].get("report", {}) if not entries.is_empty() else {}

func render() -> void:
	Ui.clear(_body)
	if entries.is_empty():
		return
	var data := report()
	var heading := Ui.hbox(_body)
	heading.add_child(Ui.label("BILAN DE LA PARTIE", 24, GmixGameSkin.TEXT, true))
	if entries.size() > 1:
		var teams := Ui.select(entries.map(func(e: Dictionary) -> String: return str(e.get("name", "Équipe"))))
		teams.selected = team_index
		teams.item_selected.connect(func(i: int) -> void:
			team_index = i
			objective_index = 0
			render())
		heading.add_child(teams)
	var nav := Ui.flow(_body, 8)
	for tab: Array in [["results", "① Résultats"], ["moments", "② Moments clés"], ["learning", "③ Apprentissages"]]:
		var segment := Ui.button(str(tab[1]), func() -> void:
			page = str(tab[0])
			render())
		GmixGameSkin.navigation(segment, page == tab[0])
		nav.add_child(segment)
	match page:
		"moments":
			_moments(data)
		"learning":
			_learning(data)
		_:
			_results(data)
	GmixVisualCards.disclosure(_body, "Sources et détails du bilan", func(host: VBoxContainer) -> void:
		for source: Variant in data.get("trainer_sources", []):
			host.add_child(Ui.label(str(source), 0, GmixGameSkin.MUTED, true))
		for note: Variant in data.get("unsourced", []):
			host.add_child(Ui.label(str(note), 0, GmixGameSkin.AMBER, true))
		for lesson: Variant in data.get("lessons", []):
			host.add_child(Ui.label(str(lesson), 0, GmixGameSkin.TEXT, true))
		for notion: Dictionary in data.get("notions", []):
			GmixVisualCards.disclosure(host, str(notion.get("title", "Notion")), func(detail: VBoxContainer) -> void:
				detail.add_child(Ui.label(str(notion.get("text", "")), 0, GmixGameSkin.TEXT, true)))
	)
	GmixGameSkin.apply(self)

func _results(data: Dictionary) -> void:
	var scenario: Variant = data.get("scenario")
	if scenario is Dictionary and scenario.get("score") != null:
		_score(scenario)
		return
	var criteria: Array = data.get("criteria", [])
	if criteria.is_empty():
		Ui.empty_state(_body, "Aucun résultat mesuré.")
		return
	var cards := Ui.flow(_body, 8)
	for i in criteria.size():
		var c: Dictionary = criteria[i]
		var verdict := str(c.get("verdict", "sans_objet"))
		var color := GmixGameSkin.ink(GmixDebrief.VERDICT_COLORS.get(verdict, Ui.MUTED))
		var panel := Ui.panel(cards)
		panel.custom_minimum_size.x = 146
		var body := Ui.vbox(panel, 5)
		body.add_child(Ui.label(str(c.get("label", "")), Ui.MIN_FONT, GmixGameSkin.MUTED, true))
		body.add_child(Ui.label("—" if c.get("final") == null else GameText.kpi_value(str(c.get("unit", "")), c["final"]), 25, color, true))
		body.add_child(Ui.badge(str(GmixDebrief.VERDICTS.get(verdict, verdict)), color))
		body.add_child(Ui.button("Voir la courbe", func() -> void:
			metric_index = i
			render(), metric_index == i))
	metric_index = clampi(metric_index, 0, criteria.size() - 1)
	var plot := Ui.vbox(Ui.panel(_body), 8)
	GmixDebrief._criterion(plot, criteria[metric_index], entries)
	var values: Array = criteria[metric_index].get("series", [])
	if values.size() >= 2:
		var row := Ui.hbox(_body, 8)
		var unit := str(criteria[metric_index].get("unit", ""))
		GmixVisualCards.metric(row, "PREMIÈRE SEMAINE", GameText.kpi_value(unit, values[0]), "S1", GmixGameSkin.BLUE)
		GmixVisualCards.metric(row, "DERNIÈRE SEMAINE", GameText.kpi_value(unit, values[-1]), "S%d" % values.size())
	var more := Ui.flow(_body, 8)
	more.add_child(Ui.button("Revoir les décisions de la partie  →", func() -> void:
		page = "moments"
		render(), true))

func _score(scenario: Dictionary) -> void:
	var row := Ui.hbox(_body, 10)
	GmixVisualCards.metric(row, "SCORE DU SCÉNARIO", "%s / 100" % GameText.number(scenario.get("score")), "Barème fixe MODULIA")
	var results: Dictionary = scenario.get("results", {})
	GmixVisualCards.metric(row, "SERVICE CLIENT", GameText.kpi_value("%", results.get("otif")), "OTIF opérationnel", GmixGameSkin.BLUE)
	GmixVisualCards.metric(row, "PRODUCTION", GameText.number(results.get("production")), "Unités produites")
	var grid := Ui.flow(_body, 10)
	for decision: Dictionary in scenario.get("decisions", []):
		var card := Ui.vbox(Ui.panel(grid), 10)
		card.custom_minimum_size.x = 330
		card.add_child(Ui.label("%s  /  %s" % [decision.get("step", ""), decision.get("title", "")], 20, GmixGameSkin.TEXT, true))
		GmixVisualCards.bar(card, "Choix %s" % decision.get("choice", ""), decision.get("note"), float(decision.get("max", 25)), GmixGameSkin.BLUE)
		GmixVisualCards.disclosure(card, "Pourquoi ce résultat ?", func(host: VBoxContainer) -> void:
			host.add_child(Ui.label(str(decision.get("comment", "")), 0, GmixGameSkin.TEXT, true))
			host.add_child(Ui.label("Référence : %s" % decision.get("reference", ""), 0, GmixGameSkin.MUTED)))
	if int(scenario.get("penalty", 0)) > 0:
		_body.add_child(Ui.badge("Pénalité incluse : −%d points" % int(scenario["penalty"]), GmixGameSkin.AMBER))

func _moments(data: Dictionary) -> void:
	var history: Array = data.get("history", [])
	var logs: Array = data.get("log", [])
	var weeks := int(data.get("weeks_played", 0))
	for entry: Dictionary in logs:
		weeks = maxi(weeks, int(entry.get("week", 1)))
	week = clampi(week, 1, maxi(weeks, 1))
	var timeline := Ui.flow(_body, 6)
	for i in range(1, maxi(weeks, 1) + 1):
		var has_event: bool = (data.get("events", []) as Array).any(func(e: Dictionary) -> bool: return int(e.get("week", 0)) == i)
		timeline.add_child(Ui.button("S%d%s" % [i, " ⚠" if has_event else ""], func() -> void:
			week = i
			render(), week == i))
	var h: Dictionary = {}
	for sample: Dictionary in history:
		if int(sample.get("week", 0)) == week:
			h = sample
	if not h.is_empty():
		var stats := Ui.hbox(_body, 8)
		GmixVisualCards.metric(stats, "OTIF · S%d" % week, GameText.kpi_value("%", h.get("otif")))
		GmixVisualCards.metric(stats, "TRS · S%d" % week, GameText.kpi_value("%", h.get("trs")), "", GmixGameSkin.BLUE)
		GmixVisualCards.metric(stats, "TRÉSORERIE", GameText.money(h.get("cash")))
	var columns := Ui.hbox(_body, 10)
	for kind: Array in GmixDebrief.CAUSES:
		var column := Ui.vbox(Ui.panel(columns), 8)
		column.get_parent().size_flags_horizontal = Control.SIZE_EXPAND_FILL
		column.get_parent().size_flags_stretch_ratio = 1.0
		column.add_child(Ui.label(str(kind[1]), 20, GmixGameSkin.ACCENT, true))
		var mine := logs.filter(func(e: Dictionary) -> bool: return e.get("kind", "decision") == kind[0] and int(e.get("week", 0)) == week)
		column.add_child(Ui.badge("%d événement(s)" % mine.size(), GmixGameSkin.MUTED))
		for entry: Dictionary in mine:
			var copy: Array = GmixCommandDeck.COPY.get(str(entry.get("action", "")), ["", str(entry.get("title", "Événement enregistré"))])
			var button := Ui.button(str(copy[1]), func() -> void:
				Ui.show_text(self, "S%d · %s" % [week, copy[1]], GameText.esc(str(entry.get("summary", "")))))
			button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			button.tooltip_text = str(entry.get("summary", ""))
			column.add_child(button)
			if entry.get("name") != null:
				column.add_child(Ui.label(str(entry["name"]), Ui.MIN_FONT, GmixGameSkin.MUTED, true))
	_body.add_child(Ui.label("Explore les semaines : événements et résultats sont présentés ensemble, sans attribuer automatiquement une cause.", Ui.MIN_FONT, GmixGameSkin.MUTED, true))

func _learning(data: Dictionary) -> void:
	var objectives: Array = data.get("objectives", [])
	if objectives.is_empty():
		Ui.empty_state(_body, "Pas d'objectifs pédagogiques définis pour cette partie.")
		return
	objective_index = clampi(objective_index, 0, objectives.size() - 1)
	var select := Ui.flow(_body, 8)
	for i in objectives.size():
		var objective: Dictionary = objectives[i].get("objective", {})
		select.add_child(Ui.button(str(objective.get("title", "Objectif")), func() -> void:
			objective_index = i
			render(), i == objective_index))
	var current: Dictionary = objectives[objective_index]
	var objective: Dictionary = current.get("objective", {})
	var stats := Ui.hbox(_body, 8)
	GmixVisualCards.metric(stats, "DÉCISIONS LIÉES", str((current.get("decisions", []) as Array).size()))
	GmixVisualCards.metric(stats, "PREUVES LISIBLES", str((current.get("evidence", []) as Array).size()), "Une absence de preuve n'est pas une note.", GmixGameSkin.BLUE)
	var status := Ui.flow(_body, 8)
	for mission: Dictionary in current.get("missions", []):
		status.add_child(Ui.badge("%s · %s" % [mission.get("title", ""), GmixLearningView.STATUS.get(str(mission.get("status")), [str(mission.get("status")), ""])[0]], GmixGameSkin.ACCENT))
	var question := Ui.vbox(Ui.panel(_body), 8)
	question.add_child(Ui.label("À toi d'expliquer", 22, GmixGameSkin.TEXT))
	question.add_child(Ui.label(str(current.get("question", objective.get("question", ""))), 0, GmixGameSkin.TEXT, true))
	var evidence: Array = current.get("evidence", [])
	for proof: Dictionary in evidence:
		var box := Ui.vbox(Ui.panel(_body), 8)
		box.add_child(Ui.label(str(proof.get("author", "Preuve")), 20, GmixGameSkin.TEXT, true))
		var evaluation: Variant = proof.get("evaluation")
		if evaluation is Dictionary:
			box.add_child(Ui.badge("Publiée" if evaluation.get("published") else "Non publiée · formateur", GmixGameSkin.MUTED))
			var scores: Dictionary = evaluation.get("scores", {})
			if scores.is_empty():
				for axis: Array in GmixEvidence.AXES:
					scores[axis[0]] = evaluation.get(axis[0])
			for axis: String in scores:
				# Affichage des niveaux seulement : aucun mélange de barèmes ni moyenne d'axes.
				box.add_child(Ui.badge("%s : %s" % [axis.capitalize(), "non évalué" if scores[axis] == null else GameText.number(scores[axis])], GmixGameSkin.BLUE))
		else:
			box.add_child(Ui.badge("Appréciation non disponible", GmixGameSkin.MUTED))
		GmixVisualCards.disclosure(box, "Ouvrir la preuve et le retour", func(host: VBoxContainer) -> void: GmixEvidence.add(host, Session.spec(), proof))

	GmixVisualCards.disclosure(_body, "Décisions et notions de cet objectif", func(host: VBoxContainer) -> void:
		for decision: Dictionary in current.get("decisions", []):
			host.add_child(Ui.label("S%s · %s" % [GameText.number(decision.get("week")), decision.get("summary", "")], 0, GmixGameSkin.TEXT, true))
		for notion: Dictionary in current.get("notions", []):
			GmixVisualCards.disclosure(host, str(notion.get("title", "Notion")), func(detail: VBoxContainer) -> void:
				detail.add_child(Ui.label(str(notion.get("text", "")), 0, GmixGameSkin.TEXT, true))
				if notion.get("citation"):
					detail.add_child(Ui.label(str(notion["citation"]), Ui.MIN_FONT, GmixGameSkin.MUTED, true)))
	)
