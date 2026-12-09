class_name GmixGroupScreen
extends Control
## Groupe d'équipes (ADR 0011 §2). Formateur : code du groupe, cartes des équipes, débrief comparé. Joueur : choix de son
## équipe (arrivée par le code du groupe) ou retour dans la sienne. Une équipe se joue comme un lobby (écran « lobby »).
## Vue de séance du formateur (cahier FOR-01, FOR-05) : une carte par équipe tirée de GET /groups/{id}/dashboard (mode,
## progression, participants, performance, à examiner), relue toutes les `refresh_s` secondes tant que l'écran est visible.
## Un échec réseau garde l'affichage et le dit. Aucune commande de séance ici : elles restent dans l'équipe (barre de tour).
## KPI-01 : libellés, unités, période, sens de progrès et formule tirés de `kpi_meta` (info-bulle et légende).
## KPI-04/05 : conditions de chaque équipe, référence du pilote automatique et écarts ; aucun classement n'est affiché,
## et si `comparison.ranking_allowed` est faux, la séance l'annonce comme « Comparaison par écarts à la référence ».

signal navigate(target: String)

## Posés par l'écran appelant avant navigate("group") : groupe à afficher, et code saisi si le joueur doit choisir son équipe.
static var current_id := ""
static var join_code := ""

const TEAM_STATUS := {"ready": "ouverte", "running": "en cours", "closed": "terminée", "draft": "brouillon"}
const MODES := {"weekly": "Simulation", "guided": "Mode guidé"}
const SHORT_KPI := {"otif": "OTIF", "trs": "TRS", "stockouts": "Ruptures cumulées", "cash": "Trésorerie"}
const DIRECTION := {"hausse": "plus haut = mieux", "baisse": "plus bas = mieux"}
const POLICIES := {"planned_only": "plan seul", "random": "tirage aléatoire", "none": "aucun aléa"}
const REFRESH_S := 5.0  # FOR-05 : convention d'interface, remplacée par `refresh_s` reçu du serveur

var _title: Label
var _subtitle: Label
var _status: Label
var _code: Label
var _code_row: Control
var _teams: VBoxContainer
var _group: Dictionary = {}
var _main: Control
var _scroll: ScrollContainer
var _refresh_line: Label
var _timer: Timer
var _board := {}  # lobby_id -> ligne du dashboard (formateur)
var _board_time := ""  # heure locale de la dernière actualisation réussie
var _board_busy := false
var _meta: Array = []  # kpi_meta du dashboard
var _compare_line: Label
var _open_conditions := {}


func _ready() -> void:
	_main = Ui.screen_margin(self)
	var column := Ui.vbox(_main, 14)
	var header := Ui.hbox(column)
	var heading := Ui.vbox(header, 2)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title = Ui.label("", 26, Color.WHITE, true)
	heading.add_child(_title)
	_subtitle = Ui.label("", 20, Ui.ACCENT, true)
	heading.add_child(_subtitle)
	var refresh := Ui.button("Actualiser", _load)
	refresh.name = "RefreshButton"
	header.add_child(refresh)
	var debrief := Ui.button("Débrief comparé", _debrief)
	debrief.name = "GroupDebriefButton"
	header.add_child(debrief)
	var back := Ui.button("Retour à l'accueil", func() -> void: navigate.emit("home"))
	back.name = "BackButton"
	header.add_child(back)
	_status = Ui.label("", 0, Ui.ACCENT, true)
	column.add_child(_status)
	_refresh_line = Ui.label("", 0, Ui.MUTED, true)
	_refresh_line.name = "RefreshLine"
	_refresh_line.visible = false
	column.add_child(_refresh_line)
	_compare_line = Ui.label("", 0, Ui.TEXT, true)
	_compare_line.name = "ComparisonLine"
	_compare_line.visible = false
	column.add_child(_compare_line)
	_timer = Timer.new()
	_timer.wait_time = REFRESH_S
	_timer.timeout.connect(_tick)
	add_child(_timer)
	var code_panel := Ui.panel(column)
	_code_row = code_panel
	var code_box := Ui.hbox(code_panel)
	_code = Ui.label("", 20, Ui.ACCENT, true)
	_code.name = "GroupCode"
	_code.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	code_box.add_child(_code)
	var copy := Ui.button("Copier le code", func() -> void: DisplayServer.clipboard_set(str(_group.get("join_code", ""))), false, "copy")
	copy.name = "CopyCodeButton"
	code_box.add_child(copy)
	code_panel.visible = false
	_teams = Ui.scroll_list(Ui.panel(column), 120)
	_teams.get_parent().get_parent().size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll = _teams.get_parent() as ScrollContainer
	_load()


func _load() -> void:
	var res: Dictionary
	if join_code.is_empty():
		res = await Api.get_json("/api/v1/groups/%s" % current_id)
	else:
		res = await Api.post_json("/api/v1/groups/join", {"code": join_code})
	if not res["ok"]:
		_status.text = res["error"]
		return
	_group = res["data"]
	_show_group()
	if _group.get("is_manager", false):
		await load_dashboard()


## FOR-05 : relecture périodique, seulement si la vue de séance est à l'écran (pas sous la vue pédagogique).
func _tick() -> void:
	if is_visible_in_tree() and _main.visible:
		load_dashboard()


func load_dashboard() -> void:
	if _board_busy:
		return
	_board_busy = true
	var res: Dictionary = await Api.get_json("/api/v1/groups/%s/dashboard" % _group.get("id", current_id))
	_board_busy = false
	if not is_inside_tree():
		return
	_refresh_line.visible = true
	if res["ok"]:
		apply_board(res["data"])
	else:
		_refresh_line.text = "Dernière actualisation : %s (échec, réessai…)" % (_board_time if not _board_time.is_empty() else "aucune")
		if res["status"] == 403:
			_timer.stop()
			_refresh_line.text = res["error"]
	if _timer.is_stopped() and res["status"] != 403:
		_timer.start()


func apply_board(data: Dictionary) -> void:
	_board.clear()
	for row: Dictionary in data.get("teams", []):
		_board[str(row["lobby_id"])] = row
	_timer.wait_time = maxf(1.0, float(data.get("refresh_s", REFRESH_S)))
	_meta = data.get("kpi_meta", [])
	var comparison: Dictionary = data.get("comparison", {}) if data.get("comparison") is Dictionary else {}
	_compare_line.visible = not comparison.is_empty()
	if comparison.get("ranking_allowed", false):
		_compare_line.text = "Comparaison directe autorisée : même spécification figée, sans aléa imposé différent. Aucun classement n'est affiché."
		_compare_line.add_theme_color_override("font_color", Ui.TEXT)
	else:
		_compare_line.text = "Comparaison par écarts à la référence (%s). Aucun classement entre équipes : lire l'écart de chacune à son pilote automatique." % comparison.get("reason", "conditions différentes")
		_compare_line.add_theme_color_override("font_color", Ui.WARN)
	_board_time = Time.get_time_string_from_system()
	_refresh_line.visible = true
	_refresh_line.text = "Dernière actualisation : %s · automatique toutes les %d s" % [_board_time, int(_timer.wait_time)]
	var scrolled := _scroll.scroll_vertical
	_show_group()
	await get_tree().process_frame
	if is_inside_tree():
		_scroll.scroll_vertical = scrolled  # la reconstruction des cartes ne fait pas remonter la liste


func _show_group() -> void:
	var manager: bool = _group.get("is_manager", false)
	var choosing := not join_code.is_empty() and _group.get("my_team") == null  # l'API envoie null (str(null) vaudrait "<null>")
	_title.text = str(_group.get("name", ""))
	_subtitle.text = str(_group.get("game_title", "") if _group.get("game_title") != null else "")
	_code_row.visible = manager and _group.get("join_code") != null
	_code.text = "Code du groupe · %s" % _group.get("join_code", "")
	_status.text = "Choix d’équipe définitif" if choosing else ""
	Ui.clear(_teams)
	for team: Dictionary in _group.get("teams", []):
		if manager and _board.has(str(team["lobby_id"])):
			_trainer_card(_board[str(team["lobby_id"])], team)
			continue
		var mine := _group.get("my_team") != null and str(team["lobby_id"]) == str(_group.get("my_team"))
		var row := Ui.vbox(Ui.panel(_teams), 8)
		row.name = "Team_%s" % str(team["name"]).validate_node_name()
		var names := ", ".join((team["players"] as Array).map(func(p: Dictionary) -> String: return str(p["display_name"])))
		var week: Variant = team.get("week")
		var heading := Ui.hbox(row)
		heading.add_child(Ui.label(str(team["name"]), 22, Ui.ACCENT if mine else Color.WHITE, true))
		if mine:
			heading.add_child(Ui.badge("Votre équipe", Ui.OK))
		heading.add_child(Ui.badge(str(TEAM_STATUS.get(team["status"], team["status"])), Ui.MUTED))
		var text := "%d/%d joueurs" % [(team["players"] as Array).size(), int(team["max_players"])]
		if week != null:
			text += "  ·  semaine %d" % int(week)
		row.add_child(Ui.label(text, 16, Ui.MUTED, true))
		if not names.is_empty():
			row.add_child(Ui.label(names, 16, Ui.MUTED, true))
		if manager or mine or choosing:
			var lobby_id := str(team["lobby_id"])
			var caption := "Rejoindre" if choosing else "Ouvrir"
			var button := Ui.button(caption, func() -> void: _enter(lobby_id, choosing), choosing)
			button.name = "JoinTeamButton" if choosing else "OpenTeamButton"
			heading.add_child(button)
	if manager and not _meta.is_empty():
		_legend()


## KPI-01 : définition de chaque indicateur (libellé, unité, sens de progrès, période, cible, formule).
func _legend() -> void:
	var box := Ui.vbox(Ui.panel(_teams), 4)
	box.name = "KpiLegend"
	box.add_child(Ui.label("Définitions des indicateurs", 0, Ui.ACCENT, true))
	for line: String in _meta_lines():
		box.add_child(Ui.label(line, 0, Ui.MUTED, true))


func _meta_lines() -> PackedStringArray:
	var out := PackedStringArray()
	for m: Dictionary in _meta:
		var unit := str(m.get("unit", ""))
		var text := "%s%s · %s · période : %s" % [m.get("label", m.get("id", "")), " (%s)" % unit if not unit.is_empty() else "", DIRECTION.get(m.get("direction"), str(m.get("direction", ""))), m.get("period", "")]
		if m.get("target") != null:
			text += " · cible %s" % GameText.kpi_value(unit, m["target"])
			if m.get("partial") != null:
				text += ", partiel %s" % GameText.kpi_value(unit, m["partial"])
		if not str(m.get("formula", "")).is_empty():
			text += " · %s" % m["formula"]
		out.append(text)
	return out


## Carte d'une équipe pour le formateur (FOR-01). `kpis == null` : « Non mesuré », jamais 0 (KPI-02).
func _trainer_card(row: Dictionary, team: Dictionary) -> void:
	var guided: bool = row.get("mode") == "guided"
	var lobby_id := str(row["lobby_id"])
	var team_name := str(row.get("name", ""))
	var box := Ui.vbox(Ui.panel(_teams), 6)
	box.name = "Team_%s" % team_name.validate_node_name()
	var heading := Ui.hbox(box)
	heading.add_child(Ui.label(team_name, 22, Color.WHITE, true))
	heading.add_child(Ui.badge(str(MODES.get(row.get("mode"), row.get("mode"))), Ui.ACCENT))
	heading.add_child(Ui.badge(str(TEAM_STATUS.get(row.get("status"), row.get("status"))), Ui.MUTED))
	if not (row.get("missions", []) as Array).is_empty():
		var pedagogy := Ui.button("Vue pédagogique", func() -> void: _pedagogy(lobby_id, team_name))
		pedagogy.name = "PedagogyButton"
		heading.add_child(pedagogy)
	if not guided:
		var factory := Ui.button("Détail d'usine", func() -> void: _overlay(GmixFactoryView.open(self, lobby_id, team_name)))
		factory.name = "FactoryButton"
		heading.add_child(factory)
	var open := Ui.button("Ouvrir l'équipe", func() -> void: _enter(lobby_id, false))
	open.name = "OpenTeamButton"
	heading.add_child(open)
	var progress := str(row.get("progress", ""))
	if row.get("game_status") == "finished":
		progress += " · partie terminée"
	if row.get("updated_at") != null:
		progress += " · modifiée à %s" % _local_time(str(row["updated_at"]))
	var counts := {}
	for m: Dictionary in row.get("missions", []):
		counts[m["status"]] = int(counts.get(m["status"], 0)) + 1
	if not counts.is_empty():
		progress += " · missions : " + ", ".join(counts.keys().map(func(k: String) -> String: return "%s (%d)" % [GmixEvidence.MISSION_STATUS.get(k, k), counts[k]]))
	_line(box, "Progression", progress)
	var p: Dictionary = row.get("participants", {})
	var roles: Array = (p.get("roles", []) as Array).map(func(r: String) -> String: return GmixEvidence.role({}, r))
	var people := "%s · %s · rôles : %s" % [_count(int(p.get("connected", 0)), "connecté"), _count(int(p.get("absent", 0)), "absent"), ", ".join(roles) if not roles.is_empty() else "aucun rôle pris"]
	if not guided:
		people += " · prêts %d/%d" % [int(p.get("ready", 0)), int(p.get("expected", 0))]
	var names := ", ".join((team.get("players", []) as Array).map(func(pl: Dictionary) -> String: return str(pl["display_name"])))
	if not names.is_empty():
		people += " · " + names
	_line(box, "Participants", people)
	var performance := _line(box, "Performance", _performance(row.get("kpis"), guided))
	if not guided:
		performance.tooltip_text = "\n".join(_meta_lines())
		performance.mouse_filter = Control.MOUSE_FILTER_PASS
	var details := Ui.vbox(box, 4)
	details.visible = _open_conditions.get(lobby_id, false)
	var toggle := Ui.button("Conditions et référence ▸", func() -> void: pass)
	toggle.pressed.connect(func() -> void:
		details.visible = not details.visible
		_open_conditions[lobby_id] = details.visible
		toggle.text = "Masquer les conditions ▾" if details.visible else "Conditions et référence ▸")
	box.add_child(toggle)
	box.move_child(toggle, details.get_index())
	var conditions: Variant = row.get("conditions")
	if conditions is Dictionary:
		_line(details, "Conditions", _conditions(conditions))
	if row.has("reference"):
		_line(details, "Référence", _reference(row.get("reference"), guided))
	if not guided and row.has("gaps"):
		_line(details, "Écarts", _gaps(row.get("gaps")))
	var critical := int(row.get("crises_critical", 0))
	var pending := int(row.get("to_evaluate", 0))
	var review := "%s (dont %s) · %s · %d à évaluer" % [_count(int(row.get("crises_active", 0)), "crise active", "crises actives"), _count(critical, "critique"), _count(int(row.get("evidence", 0)), "preuve déposée", "preuves déposées"), pending]
	_line(box, "À examiner", review, Ui.WARN if critical > 0 or pending > 0 else Ui.TEXT)

	if not guided:
		box.add_child(GmixPanelView.build({"title": "Performance au fil des semaines", "type": "chart", "source": "history", "columns": [
			{"key": "otif", "label": "OTIF", "format": "pct"}, {"key": "trs", "label": "TRS", "format": "pct"}]}, {"history": row.get("history", [])}))


## Indicateurs de la dernière semaine calculée (weekly) ou du bilan MODULIA (guided) ; une valeur absente n'est pas 0.
## Weekly : unités de `kpi_meta` ; les ruptures sont la somme de la partie (`stockouts_total`), pas la semaine.
func _performance(kpis: Variant, guided: bool) -> String:
	if not kpis is Dictionary:
		return "Non mesuré (aucune semaine calculée)"
	var k: Dictionary = kpis
	var fields := [["OTIF", "%", "otif"], ["TRS", "%", "trs"], ["Ruptures cumulées", "jours-ligne", "stockouts_total"], ["Trésorerie", "€", "cash"]]
	if not _meta.is_empty():
		fields = _meta.filter(func(m: Dictionary) -> bool: return SHORT_KPI.has(m["id"])).map(func(m: Dictionary) -> Array:
			return [SHORT_KPI[m["id"]], str(m.get("unit", "")), "stockouts_total" if m["id"] == "stockouts" else m["id"]])
	if guided:
		fields = [["Production", "", "production"], ["OTIF", "%", "otif"], ["Coût total", "€", "total_cost"]]
	if fields.all(func(f: Array) -> bool: return k.get(f[2]) == null):
		return "Non mesuré (scénario en cours)" if guided else "Non mesuré (aucune semaine calculée)"
	var parts := PackedStringArray()
	for f: Array in fields:
		parts.append("%s %s" % [f[0], "non mesuré" if k.get(f[2]) == null else GameText.kpi_value(f[1], k[f[2]])])
	return ("Bilan MODULIA : " if guided else "Dernière semaine calculée : ") + " · ".join(parts)


## « 2026-12-08T21:00:14.59+00:00 » (UTC) -> « 22:00:14 » à l'heure locale du poste.
static func _local_time(iso: String) -> String:
	var unix := Time.get_unix_time_from_datetime_string(iso.left(19))
	return Time.get_time_string_from_unix_time(unix + Time.get_time_zone_from_system()["bias"] * 60)


## « graine 7 · difficulté decouverte · 6 semaines · aléas rares (plan : S2 retard transport) · … »
static func _conditions(c: Dictionary) -> String:
	var plan := ", ".join((c.get("event_plan", []) as Array).map(func(e: Dictionary) -> String: return "S%d %s" % [int(e.get("week", 0)), str(e.get("event_id", "")).replace("_", " ")]))
	var forced := ", ".join((c.get("forced_events", []) as Array).map(func(e: Dictionary) -> String: return "S%d %s" % [int(e.get("week", 0)), str(e.get("event_id", "")).replace("_", " ")]))
	return "graine %s · difficulté %s · %s semaines · aléas %s (plan : %s) · politique : %s · aléas imposés : %s · décisions : %d du joueur, %d du pilote" % [
		GameText.number(c.get("seed")), str(c.get("difficulty", "?")).replace("_", " "), GameText.number(c.get("weeks")), c.get("events", "?"),
		plan if not plan.is_empty() else "aucun", POLICIES.get(c.get("event_policy"), str(c.get("event_policy", ""))),
		forced if not forced.is_empty() else "aucun", int(c.get("player_actions", 0)), int(c.get("pilot_actions", 0))]


static func _reference(ref: Variant, guided: bool) -> String:
	if not ref is Dictionary:
		return "sans objet en mode guidé" if guided else "non disponible"
	return "pilote automatique sur la même spécification : OTIF moyen %s · TRS moyen %s · trésorerie finale %s · %s" % [
		GameText.kpi_value("%", ref.get("otif")), GameText.kpi_value("%", ref.get("trs")), GameText.money(ref.get("cash")),
		_count(int(ref.get("stockout_weeks", 0)), "semaine avec rupture", "semaines avec rupture")]


## Écart des moyennes de partie à la référence, en points ; null : non mesuré.
static func _gaps(gaps: Variant) -> String:
	if not gaps is Dictionary:
		return "non mesuré (aucune semaine calculée)"
	var parts := PackedStringArray()
	for key: String in ["otif", "trs"]:
		var v: Variant = gaps.get(key)
		parts.append("%s %s" % [SHORT_KPI[key], "non mesuré" if v == null else "%s%s pts" % ["+" if float(v) > 0 else "", GameText.number(v)]])
	return " · ".join(parts) + " (moyenne de partie moins la référence)"


static func _count(n: int, one: String, many := "") -> String:
	return "%d %s" % [n, one if n <= 1 else (many if not many.is_empty() else one + "s")]


func _line(box: Control, key: String, value: String, color := Ui.TEXT) -> Label:
	var row := Ui.hbox(box, 12)
	var name_label := Ui.label(key, 0, Ui.MUTED)
	name_label.custom_minimum_size.x = 120
	row.add_child(name_label)
	var text := Ui.label(value, 0, color, true)
	row.add_child(text)
	return text


func _pedagogy(lobby_id: String, team_name: String) -> void:
	_overlay(GmixPedagogyView.open(self, lobby_id, team_name))


## Vue posée par-dessus la séance : la séance n'est plus à l'écran, la relecture périodique s'arrête (_tick).
func _overlay(view: Control) -> void:
	_main.visible = false
	view.connect("closed", func() -> void:
		_main.visible = true
		load_dashboard()
	)


func _enter(lobby_id: String, joining: bool) -> void:
	var res: Dictionary
	if joining:
		res = await Api.post_json("/api/v1/groups/join", {"code": join_code, "lobby_id": lobby_id})
	else:
		res = await Api.get_json("/api/v1/lobbies/%s" % lobby_id)
	if not res["ok"]:
		_status.text = res["error"]  # 409 : « Vous êtes déjà dans une autre équipe de ce groupe » / « Lobby complet » (messages de l'API)
		return
	join_code = ""  # une fois dans l'équipe, le groupe se relit par son id
	Session.open(res["data"])
	navigate.emit("lobby")


func _debrief() -> void:
	_status.text = await GmixDebrief.show_group(self, str(_group.get("id", current_id)))
