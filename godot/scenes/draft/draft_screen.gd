class_name GmixDraftScreen
extends Control
## F3 : brouillon d'un jeu conçu par l'IA (ADR 0010 §4, ADR 0012 §1). Une carte par section ; « Régénérer » refait la section
## (consigne facultative) et laisse le reste du jeu intact ; le jeu repasse toujours en brouillon, il faut le republier.

signal navigate(target: String)

## Posé par l'écran appelant avant navigate("draft").
static var current_id := ""

const POLL_S := 2.0
const STAGES := {"brief": "lecture du brief", "domaine": "choix du domaine", "concept": "idée générale", "simulation": "construction de la simulation", "monde": "plan du monde", "placement": "placement des bâtiments", "personnages": "personnages", "parcours": "parcours pédagogique", "controle": "vérifications", "done": "terminé"}
const FALLBACK_TEXT := "Le modèle n'a pas pu proposer mieux, la version précédente est conservée."

var _game: Dictionary = {}
var _title: Label
var _status: Label
var _notice: VBoxContainer  # résultat de la dernière régénération, retouches retirées
var _progress: VBoxContainer
var _cards: VBoxContainer
var _publish: Button
var _busy := false


## « 1 min 05 s » pour une durée en secondes.
static func elapsed(seconds: int) -> String:
	return "%d s" % seconds if seconds < 60 else "%d min %02d s" % [seconds / 60, seconds % 60]


func _ready() -> void:
	var column := Ui.vbox(Ui.screen_margin(self), 12)
	var header := Ui.flow(column)
	_title = Ui.label("", 26, Color.WHITE, true)
	_title.custom_minimum_size.x = 420
	header.add_child(_title)
	var full := Ui.button("Relecture complète", _read_all)
	full.name = "ReadAllButton"
	header.add_child(full)
	_publish = Ui.button("Publier", _publish_game, true, "play")
	_publish.name = "PublishButton"
	header.add_child(_publish)
	var back := Ui.button("Retour à l'accueil", func() -> void: navigate.emit("home"))
	back.name = "BackButton"
	header.add_child(back)
	_status = Ui.label("", 0, Ui.ACCENT, true)
	_status.name = "DraftStatus"
	column.add_child(_status)
	_notice = Ui.vbox(column, 6)
	_progress = Ui.vbox(column, 6)
	_cards = Ui.scroll_list(column, 120)
	_load()


func _load() -> void:
	var res: Dictionary = await Api.get_json("/api/v1/games/%s" % current_id)
	if not res["ok"]:
		_message(res["error"], Ui.ERROR)
		return
	_game = res["data"]
	var resume: bool = _game.get("status") == "generating" and not _busy
	_show_game()
	if resume:
		_follow("en cours")


func _show_game() -> void:
	var spec: Dictionary = _game["spec"] if _game.get("spec") is Dictionary else {}
	var params: Dictionary = spec.get("params", {})
	var meta: Dictionary = spec.get("meta", {})
	var status := str(_game.get("status", ""))
	_busy = _busy or status == "generating"
	_title.text = "Brouillon : %s" % _game.get("title", "") if status != "ready" else "Jeu publié : %s" % _game.get("title", "")
	_publish.disabled = _busy or status != "draft"
	Ui.clear(_cards)
	if spec.is_empty():
		_message("Le jeu n'a pas encore de spec : actualisez dans un instant.", Ui.ERROR)
		return
	var company := str(params.get("company_name", meta.get("company", "")))
	_card("entreprise", "Entreprise", [
		company, "Secteur : %s" % meta.get("theme_label", ""), str(meta.get("pitch", ""))], true)
	var events: Dictionary = {}
	for event: Dictionary in spec.get("events", []):
		events[event["id"]] = event["title"]
	var plan := PackedStringArray()
	for planned: Dictionary in params.get("event_plan", []):
		plan.append("S%d : %s" % [int(planned["week"]), events.get(planned["event_id"], planned["event_id"])])
	var goals := PackedStringArray()
	for criterion: Dictionary in spec.get("criteria", []):
		goals.append("%s %s %s" % [criterion["label"], str(criterion["op"]), GameText.number(criterion["target"])])
	_card("objectifs", "Objectifs et aléas", [
		"Niveau : %s · %d semaines · aléas : %s" % [meta.get("difficulty_label", ""), int(meta.get("weeks", 0)), params.get("events", "")],
		"Aléas imposés : %s" % ", ".join(plan) if not plan.is_empty() else "Aléas libres",
		"Critères : %s" % "; ".join(goals)], true)
	var people := PackedStringArray()
	for agent: Dictionary in spec.get("agents", []):
		people.append("%s, %s" % [agent["name"], agent["job"]])
	var design: Dictionary = spec["design"] if spec.get("design") is Dictionary else {}
	var cast_lines: Array = []
	for member: Variant in design.get("cast", []) if design.get("cast") is Array else []:
		if member is Dictionary:
			cast_lines.append("%s : %s" % [member.get("name", ""), member.get("backstory", "")])
	_card("personnages", "Personnages", ["Caractère : %s" % params.get("agent_tone", ""), "; ".join(people)] + cast_lines, true)
	_world_card(params, design)
	_journey_card(spec, design)
	_learning_card(spec, design)
	var products := PackedStringArray()
	for product: Dictionary in spec.get("products", []):
		products.append(str(product["name"]))
	var modules := PackedStringArray()
	for module: Dictionary in spec.get("modules", []):
		modules.append(str(module["title"]))
	_card("", "Produits, fournisseurs et rôles", [
		"Produits : %s" % ", ".join(products), "Postes joués : %s" % ", ".join(modules)], false)
	_show_dropped()


## Carte « Monde » : bâtiments et départements logés (params.world_plan), ambiance. Sans plan de l'IA : programme du pack.
func _world_card(params: Dictionary, design: Dictionary) -> void:
	var plan: Array = params["world_plan"] if params.get("world_plan") is Array else []
	var lines: Array = []
	for i in plan.size():
		if plan[i] is Dictionary:
			var depts: Array = plan[i].get("department_ids", []) if plan[i].get("department_ids") is Array else []
			lines.append("Bâtiment %d (%s) : %s" % [i + 1, plan[i].get("archetype", ""), ", ".join(PackedStringArray(depts.map(func(d: Variant) -> String: return str(d))))])
	if lines.is_empty():
		if design.is_empty():
			return
		lines.append("Programme de référence du pack%s." % (" (%d bâtiment(s))" % int(params["buildings"]) if params.get("buildings") != null else ""))
	if params.get("ambiance") != null:
		lines.append("Ambiance : %s" % params["ambiance"])
	_card("monde", "Monde", lines, true)


## Carte « Parcours » : titre, contexte, objectifs (verbe, notions, passages cités). Lit design.journey s'il existe, sinon design.
func _journey_card(spec: Dictionary, design: Dictionary) -> void:
	if design.is_empty():
		return
	var journey: Dictionary = design["journey"] if design.get("journey") is Dictionary else design
	var goals: Array = journey["objectives"] if journey.get("objectives") is Array else (design["objectives"] if design.get("objectives") is Array else [])
	var excerpts: Dictionary = {}
	for excerpt: Variant in spec.get("trainer_excerpts", []) if spec.get("trainer_excerpts") is Array else []:
		if excerpt is Dictionary:
			excerpts[str(excerpt.get("id", ""))] = excerpt
	var lines: Array = []
	var title := str(journey.get("title", spec.get("meta", {}).get("title", "")))
	if not title.is_empty():
		lines.append(title)
	var context := str(journey.get("context", design.get("context", "")))
	if not context.is_empty():
		lines.append(context)
	for goal: Variant in goals:
		if not goal is Dictionary:
			continue
		var cited := PackedStringArray()
		for id: Variant in goal.get("excerpt_ids", []) if goal.get("excerpt_ids") is Array else []:
			var found: Dictionary = excerpts.get(str(id), {})
			cited.append("%s%s" % [found.get("title", id), ", page %d" % int(found["page"]) if found.get("page") != null else ""])
		var notions := ", ".join(PackedStringArray((goal.get("notion_ids", []) as Array).map(func(n: Variant) -> String: return str(n)))) if goal.get("notion_ids") is Array else ""
		lines.append("%s %s%s%s" % [str(goal.get("verb", "")).capitalize(), goal.get("text", ""), " (notions : %s)" % notions if not notions.is_empty() else "", " · passages cités : %s" % "; ".join(cited) if not cited.is_empty() else ""])
	_card("parcours", "Parcours", lines + ["Se régénère avec la carte « Objectifs et aléas »."], false)


func _show_dropped() -> void:
	var review: Dictionary = _game["review"] if _game.get("review") is Dictionary else {}
	var dropped: Array = review["dropped"] if review.get("dropped") is Array else []
	for child in _notice.get_children():
		if child.name in ["DroppedNotice", "WarningNotice"]:
			child.queue_free()
	var autopilot: Dictionary = review["autopilot"] if review.get("autopilot") is Dictionary else {}
	for warning: Variant in autopilot["warnings"] if autopilot.get("warnings") is Array else []:
		var notice := Ui.label(str(warning), 0, Ui.WARN, true)
		notice.name = "WarningNotice"
		_notice.add_child(notice)
	if dropped.is_empty():
		return
	var lines := PackedStringArray()
	for entry: Variant in dropped:
		if entry is Dictionary:
			var detail := PackedStringArray()
			for key: String in (entry as Dictionary):
				if key != "index":
					detail.append(str(entry[key]))
			lines.append("n° %d%s" % [int(entry.get("index", 0)) + 1, " (%s)" % ", ".join(detail) if not detail.is_empty() else ""])
	var label := Ui.label("Retouches du plan qui ne tiennent plus avec la nouvelle version, retirées : %s." % "; ".join(lines), 0, Ui.WARN, true)
	label.name = "DroppedNotice"
	_notice.add_child(label)


## Carte « Suivi pédagogique » (cahier G-MIX PED-01, SCN-01) : mode de jeu, public, objectifs observables avec les rôles
## et actions qui les travaillent, missions, et objectifs non couverts (jamais annoncés jouables). Lecture seule.
func _learning_card(spec: Dictionary, design: Dictionary) -> void:
	var learning: Dictionary = spec["learning"] if spec.get("learning") is Dictionary else {}
	var review: Dictionary = _game["review"] if _game.get("review") is Dictionary else {}
	var notes: Dictionary = review["learning"] if review.get("learning") is Dictionary else {}
	var warnings: Array = notes["warnings"] if notes.get("warnings") is Array else (review["warnings"] if review.get("warnings") is Array and review.has("scenario") else [])
	if learning.is_empty() and warnings.is_empty():
		return
	var lines: Array = []
	if not learning.is_empty():
		var guided := str(learning.get("mode", "weekly")) == "guided"
		lines.append("Mode : %s" % ("guidé — décisions A, B, C, D confirmées puis bilan, sans semaines ni aléas" if guided else "simulation hebdomadaire — observer, décider par rôle, se déclarer prêt, la semaine est calculée"))
		if not str(design.get("audience", "")).is_empty():
			lines.append("Public : %s" % design["audience"])
		if str(learning.get("event_policy", "")) == "planned_only":
			lines.append("Aléas : seulement ceux du calendrier")
		var titles := {}
		for role: Dictionary in spec.get("roles", []):
			titles[role["id"]] = role["title"]
		for objective: Dictionary in learning.get("objectives", []):
			var roles := PackedStringArray((objective.get("role_ids", []) as Array).map(func(r: Variant) -> String: return str(titles.get(r, r))))
			lines.append("• %s : %s %s — actions : %s ; rôles : %s" % [objective.get("title", ""), str(objective.get("verb", "")), objective.get("text", ""), ", ".join(PackedStringArray(objective.get("action_ids", []))), ", ".join(roles) if not roles.is_empty() else "aucun"])
		var missions := PackedStringArray()
		for mission: Dictionary in learning.get("missions", []):
			missions.append(str(mission.get("title", mission.get("id", ""))))
		if not missions.is_empty():
			lines.append("Missions : %s" % ", ".join(missions))
	for warning: Variant in warnings:
		lines.append("Non couvert ou remplacé : %s" % str(warning))
	_card("", "Suivi pédagogique", lines, false)


func _card(section: String, caption: String, lines: Array, can_regenerate: bool) -> void:
	var card := Ui.panel(_cards)
	card.name = "Card_%s" % (section if not section.is_empty() else "parametres")
	var box := Ui.vbox(card, 8)
	var heading := Ui.hbox(box)
	heading.add_child(Ui.label(caption, 22, Color.WHITE, true))
	if not can_regenerate:
		heading.add_child(Ui.badge("Paramètres", Ui.MUTED))
	for line: Variant in lines:
		if not str(line).is_empty():
			box.add_child(Ui.label(str(line), 0, Color.WHITE, true))
	if not can_regenerate:
		return
	var row := Ui.flow(box)
	var note := Ui.field("Consigne facultative", false, 360)
	note.name = "Note_%s" % section
	note.max_length = 300
	row.add_child(note)
	var button := Ui.button("Régénérer", func() -> void: _regenerate(section, note.text.strip_edges()), false, "refresh")
	button.name = "Regenerate_%s" % section
	button.disabled = _busy
	row.add_child(button)


func _regenerate(section: String, note: String) -> void:
	if _busy:
		return
	var body := {"section": section}
	if not note.is_empty():
		body["note"] = note
	_message("", Ui.ACCENT)
	_set_busy(true)  # avant le POST : un double clic donnerait un 409
	var res: Dictionary = await Api.post_json("/api/v1/games/%s/design/regenerate" % current_id, body)
	if not res["ok"]:
		_set_busy(false)
		_message(res["error"], Ui.ERROR)  # 409 : jeu non conçu par l'IA, session en cours ou conception active ; 503 : bus indisponible
		return
	await _follow(section)


## Interroge le job toutes les 2 s (étape, pourcentage, temps écoulé), puis annonce le résultat.
func _follow(section: String) -> void:
	_set_busy(true)
	var started := Time.get_ticks_msec()
	var job: Dictionary = {}
	while is_inside_tree():
		var res: Dictionary = await Api.get_json("/api/v1/games/%s/job" % current_id)
		if not res["ok"]:
			_message("Suivi de la régénération impossible : %s" % res["error"], Ui.ERROR)
			Ui.clear(_progress)
			_progress.add_child(Ui.button("Réessayer le suivi", func() -> void: _follow(section)))
			return  # le job peut toujours tourner : publication et régénération restent bloquées
		job = res["data"]
		if job["status"] == "succeeded" or job["status"] == "failed":
			break
		_show_progress(job, (Time.get_ticks_msec() - started) / 1000)
		await get_tree().create_timer(POLL_S).timeout
	_set_busy(false)
	Ui.clear(_progress)
	if job.is_empty() or not is_inside_tree():
		return
	await _load()
	var usage: Dictionary = job["usage"].get("design", {}) if job.get("usage") is Dictionary and job["usage"].get("design") is Dictionary else {}
	if job["status"] == "failed":
		_message("La régénération n'a pas abouti : %s" % str(job.get("error", "")).strip_edges(), Ui.ERROR)
	elif bool(usage.get("fallback", false)):
		_message(FALLBACK_TEXT, Ui.WARN)
	else:
		_message("Section « %s » régénérée · Brouillon à republier" % section, Ui.OK)


func _show_progress(job: Dictionary, seconds: int) -> void:
	_set_busy(true)
	Ui.clear(_progress)
	var percent := int(job.get("progress", 0))
	_progress.add_child(Ui.label("Régénération en cours : %s (%d %%) · %s" % [STAGES.get(str(job.get("stage", "")), "en attente du service"), percent, elapsed(seconds)], 0, Ui.ACCENT, true))
	var bar := ProgressBar.new()
	bar.max_value = 100
	bar.value = percent
	bar.show_percentage = false
	bar.custom_minimum_size.y = 16
	_progress.add_child(bar)


func _publish_game() -> void:
	if _busy or _game.get("status") != "draft":
		return
	_set_busy(true)
	var res: Dictionary = await Api.post_json("/api/v1/games/%s/publish" % current_id, {})
	if not res["ok"]:
		_message(res["error"], Ui.ERROR)  # 409 : message + raisons
		_set_busy(false)
		return
	_message("Jeu publié", Ui.OK)
	await _load()
	_set_busy(false)


func _message(text: String, color: Color) -> void:
	_status.text = text
	_status.add_theme_color_override("font_color", color)


func _set_busy(value: bool) -> void:
	_busy = value
	_publish.disabled = value or _game.get("status") != "draft"
	for button: Button in find_children("Regenerate_*", "Button", true, false):
		button.disabled = value
	for note: LineEdit in find_children("Note_*", "LineEdit", true, false):
		note.editable = not value


func _read_all() -> void:
	if not _game.is_empty():
		Ui.show_text(self, str(_game.get("title", "")), GameText.game_bbcode(_game))
