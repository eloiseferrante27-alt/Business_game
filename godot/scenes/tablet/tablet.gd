class_name GmixTablet
extends Control
## Tablette : mode d'affichage des panneaux et des outils de la spec (`spec.panels`, `spec.tools`, modèle Panel et Tool de
## backend/gmix/game/spec.py), à côté du menu contextuel (qui reste au clic sur un objet). Elle monte du bas de l'écran
## dans un cadre de tablette fabriqué en code, et redescend à la fermeture (touche `toggle_tablet`, Échap, clic hors du
## cadre ou bouton « Ranger »). Le contenu ne change qu'avec la spec : le formateur voit la supervision et ses outils, le
## joueur ses indicateurs, son tableau de bord et ses outils ; une spec sans panneaux (atelier) montre le tableau de bord
## d'`GameText`. Aucune règle de jeu : un outil d'action affiche le formulaire de son module (fourni par le HUD via
## `action_builder`), les outils du formateur sont rendus au HUD par `tool_requested`.
## Principe repris du jeu de référence Business_game : calque modal « tablette » avec en-tête et bouton de rangement,
## animation de sortie, dock d'onglets (Indicateurs, Outils…) puis scène défilante.

signal opened
signal closed
signal tool_requested(tool: Dictionary)
## Refus de l'API pour un appel de la barre « prêt » ou d'une alerte (le HUD l'annonce).
signal failed(message: String)
## Bouton d'une alerte : {module_id, action_id, values} prérempli par le moteur (le HUD l'envoie à /actions).
signal alert_action(action: Dictionary)

const SLIDE_S := 0.28
const RAIL_WIDTH := 224
const SCREEN_MARGIN := 24  # écart entre la tablette et le bord de la fenêtre
## Outils que la tablette ne sait pas encore exécuter : affichés mais inactifs, avec la raison.
const UNSUPPORTED := {
	"camera": "La caméra se règle au clavier et à la souris (voir l'aide).",
	"memoire": "La mémoire d'un agent s'ouvre depuis son menu (clic sur l'agent).",
}

## Marge basse ajoutée sous la tablette (px) : l'outil de démonstration y place ses sous-titres sans masquer de contrôle.
static var bottom_reserve := 0

## (parent, module, action) -> void : construit le formulaire d'une action de module (fourni par le HUD).
var action_builder := Callable()
## Sans animation (contrôles automatiques qui photographient l'écran tout de suite).
var instant := false

var _is_open := false
var _tab := ""
var _tool_id := ""
var _slide: Control
var _dim: ColorRect
var _rail: VBoxContainer
var _bar: RichTextLabel
var _alerts: VBoxContainer
var _round_bar: GmixRoundBar
var _stage: VBoxContainer
var _week: Label
var _tween: Tween
var _replay_week := 0  # semaine du Rejeu (0 : la dernière jouée)
var _basic_tool := "surexel"  # outil de base ouvert
var _sheet: Array = []  # cellules SurExel, gardées tant que la tablette existe


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	_dim = ColorRect.new()
	_dim.color = Color(UiTokens.BACKDROP, 0.6)
	_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dim.gui_input.connect(
		func(event: InputEvent) -> void:
			if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
				close()  # clic hors du cadre
	)
	add_child(_dim)
	_slide = Control.new()
	_slide.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_slide.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_slide)
	var margin := Ui.screen_margin(_slide, SCREEN_MARGIN)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_bottom", SCREEN_MARGIN + bottom_reserve)
	var shell := PanelContainer.new()
	var bezel := StyleBoxFlat.new()
	bezel.bg_color = UiTokens.BEZEL
	bezel.set_corner_radius_all(30)
	bezel.border_color = UiTokens.EDGE
	bezel.set_border_width_all(3)
	bezel.set_content_margin_all(14)
	bezel.shadow_color = Color(Color.BLACK, 0.5)
	bezel.shadow_size = 18
	shell.add_theme_stylebox_override("panel", bezel)
	margin.add_child(shell)
	var column := Ui.vbox(shell, 10)
	var header := Ui.hbox(column)
	var tablet_icon := TextureRect.new()
	tablet_icon.texture = Ui.icon("tablet")
	tablet_icon.modulate = Ui.ACCENT
	tablet_icon.custom_minimum_size = Vector2(24, 24)
	tablet_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tablet_icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(tablet_icon)
	header.add_child(Ui.label("Bonjour %s" % Api.user.get("display_name", ""), 22, Ui.ACCENT))
	_week = Ui.label("", 0, Ui.MUTED, true)
	header.add_child(_week)
	header.add_child(Ui.button("Ranger la tablette (T)", close))
	_bar = Ui.rich()  # barre toujours visible : indicateurs clés de la semaine
	column.add_child(_bar)
	_alerts = Ui.vbox(column, 4)  # alertes de la semaine (state.alerts[], annexe 0010 §2)
	_round_bar = GmixRoundBar.new()  # appel « prêt », vote, pilotage du formateur
	_round_bar.failed.connect(func(message: String) -> void: failed.emit(message))
	column.add_child(_round_bar)
	var body := Ui.hbox(column, 10)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var rail_scroll := Ui.scroll_list(body, 100)  # rail des départements (modules de la spec) puis outils
	var rail_box := rail_scroll.get_parent() as ScrollContainer
	rail_box.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	rail_box.custom_minimum_size.x = RAIL_WIDTH
	_rail = rail_scroll
	var screen := PanelContainer.new()  # l'écran : fond des champs, les cartes (panneaux) se détachent dessus
	screen.size_flags_vertical = Control.SIZE_EXPAND_FILL
	screen.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var glass := StyleBoxFlat.new()
	glass.bg_color = UiTokens.FIELD
	glass.set_corner_radius_all(UiTokens.RADIUS_PANEL)
	glass.set_content_margin_all(12)
	screen.add_theme_stylebox_override("panel", glass)
	body.add_child(screen)
	_stage = Ui.scroll_list(screen, 120)
	Session.lobby_changed.connect(func() -> void: if _is_open: _render())


func is_open() -> bool:
	return _is_open


func toggle() -> void:
	if _is_open:
		close()
	else:
		open()


## Ouvre la tablette sur un onglet (`dashboard`, `indicators`, `supervision`, `tools`) ; vide : le premier.
func open(tab := "") -> void:
	if _is_open:
		return
	_is_open = true
	_tab = tab
	_tool_id = ""
	visible = true
	_render()
	_animate(true)
	opened.emit()


func close() -> void:
	if not _is_open:
		return
	_is_open = false
	_animate(false)
	closed.emit()


func select_tab(tab: String) -> void:
	_tab = tab
	_tool_id = ""
	_render()


func _animate(opening: bool) -> void:
	if _tween != null:
		_tween.kill()
	var hidden_y := get_viewport_rect().size.y
	if instant:
		_slide.position = Vector2.ZERO if opening else Vector2(0, hidden_y)
		_dim.modulate.a = 1.0 if opening else 0.0
		visible = opening
		return
	_tween = create_tween().set_parallel(true)
	var ease_type := Tween.EASE_OUT if opening else Tween.EASE_IN
	if opening:
		_slide.position = Vector2(0, hidden_y)
		_dim.modulate.a = 0.0
	_tween.tween_property(_slide, "position:y", 0.0 if opening else hidden_y, SLIDE_S).set_trans(Tween.TRANS_CUBIC).set_ease(ease_type)
	_tween.tween_property(_dim, "modulate:a", 1.0 if opening else 0.0, SLIDE_S)
	if not opening:
		_tween.chain().tween_callback(func() -> void: visible = _is_open)


# --- contenu ---------------------------------------------------------------------------------------------


func _audience() -> String:
	return "formateur" if Session.is_manager() else "joueur"


## [[id, titre]] des pages du rail, selon la spec et le public : vue d'ensemble, un département par module, outils.
func _tabs() -> Array:
	var spec := Session.spec()
	var tabs: Array = []
	if _audience() == "formateur" and not GmixPanelView.panels_for(spec, "supervision", "formateur").is_empty():
		tabs.append(["supervision", "Supervision"])
	else:
		if _audience() == "joueur" and not GmixPanelView.panels_for(spec, "bandeau", "joueur").is_empty():
			tabs.append(["indicators", "Indicateurs"])
		tabs.append(["dashboard", "Tableau de bord"])  # sans panneau déclaré : le tableau de bord générique
	if (spec.get("departments", []) as Array).is_empty():  # pack sans départements : une page par module
		for module: Dictionary in spec.get("modules", []):
			tabs.append(["module:%s" % module["id"], str(module["title"])])
	else:
		for dept: Dictionary in spec["departments"]:
			tabs.append(["dept:%s" % dept["id"], str(dept["label"])])
		var placed: Array = []
		for dept: Dictionary in spec["departments"]:
			placed.append_array(_dept_modules(str(dept["id"])))
		for module: Dictionary in spec.get("modules", []):  # module rattaché à aucun département : sa propre page
			if not placed.has(module["id"]):
				tabs.append(["module:%s" % module["id"], str(module["title"])])
	if not (Session.state().get("factory", {}) as Dictionary).is_empty():
		tabs.append(["blocks", "KPI par bloc"])
	if not _tools().is_empty():
		tabs.append(["tools", "Outils"])
	tabs.append(["basics", "Outils de base"])
	return tabs


func _tools() -> Array:
	var audience := _audience()
	return (Session.spec().get("tools", []) as Array).filter(
		func(tool: Dictionary) -> bool: return tool.get("audience", "joueur") == audience and tool.get("bar", true)
	)


func _render() -> void:
	var state := Session.state()
	var tabs := _tabs()
	if not tabs.any(func(tab: Array) -> bool: return tab[0] == _tab):
		_tab = tabs[0][0]
	match str(state.get("status", "")):
		"waiting":
			_week.text = "En attente du lancement"
		"finished":
			_week.text = "Partie terminée"
		_:
			_week.text = "Semaine %s sur %s" % [GameText.number(state.get("week")), GameText.number(state.get("weeks"))]
	_bar.text = GameText.kpis_line(state)
	_bar.visible = not _bar.text.is_empty()
	_render_alerts(state)
	Ui.clear(_rail)
	for tab: Array in tabs:
		var button := Ui.button(_rail_title(tab), select_tab.bind(tab[0]), tab[0] == _tab, _rail_icon(str(tab[0])))
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_rail.add_child(button)
	Ui.clear(_stage)
	var spec := Session.spec()
	match _tab:
		"supervision":
			_cards(GmixPanelView.panels_for(spec, "supervision", "formateur"), state)
		"indicators":
			_cards(GmixPanelView.panels_for(spec, "bandeau", "joueur"), state)
		"tools":
			_render_tools(state)
		"blocks":
			GmixBlockKpis.build(_stage, spec, state)
		"basics":
			var basics := GmixBasicTools.new()
			basics.tool = _basic_tool
			basics.sheet = _sheet
			basics.picked.connect(func(id: String) -> void:
				_basic_tool = id
				_render())
			_stage.add_child(basics)
		_ when _tab.begins_with("module:"):
			_render_module(_tab.trim_prefix("module:"))
		_ when _tab.begins_with("dept:"):
			var ids := _dept_modules(_tab.trim_prefix("dept:"))
			for module_id: String in ids:
				_render_module(module_id)
			if ids.is_empty():
				_stage.add_child(Ui.label("Aucune action de joueur dans ce département : lecture seule.", 0, Ui.MUTED, true))
		_:
			var panels := GmixPanelView.panels_for(spec, "tableau_de_bord", _audience())
			if panels.is_empty():
				var text := Ui.rich()
				text.text = GameText.dashboard_bbcode(spec, state)
				_stage.add_child(text)
			else:
				_cards(panels, state)


func _render_alerts(state: Dictionary) -> void:
	Ui.clear(_alerts)
	# Une alerte s'affiche sur la page de son département (repli : son module) et dans la vue générale.
	var general := _tab in ["supervision", "dashboard", "indicators", "tools", "blocks", "basics"]
	var alerts: Array = (state.get("alerts", []) as Array).filter(
		func(alert: Dictionary) -> bool:
			return general or _tab in ["dept:%s" % alert.get("department_id"), "module:%s" % alert.get("module_id")]
	)
	_alerts.visible = not alerts.is_empty()
	for alert: Dictionary in alerts:
		var color: Color = {"critical": Ui.ERROR, "warning": Ui.WARN}.get(str(alert.get("level", "info")), Ui.MUTED)
		var row := Ui.hbox(_alerts, 10)
		var text := Ui.label(str(alert.get("text", "")), 0, color, true)
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(text)
		var action: Variant = alert.get("action")
		if action is Dictionary:
			var reason := Session.action_block(str(action.get("module_id", "")), str(action.get("action_id", "")))
			var button := Ui.button("Faire", func() -> void: alert_action.emit(action))
			button.disabled = not reason.is_empty()
			button.tooltip_text = reason
			row.add_child(button)
			if not reason.is_empty():
				var why := Ui.label(reason, 0, Ui.MUTED, true)
				why.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				why.custom_minimum_size.x = 120
				row.add_child(why)


func _cards(panels: Array, state: Dictionary) -> void:
	for panel: Dictionary in panels:
		_stage.add_child(GmixPanelView.build(panel, state))


func _render_tools(state: Dictionary) -> void:
	var row := Ui.flow(_stage, 10)
	for tool: Dictionary in _tools():
		var reason := _blocked(tool, state)
		var button := Ui.button(str(tool["label"]), _use.bind(tool), str(tool["id"]) == _tool_id)
		button.disabled = not reason.is_empty()
		button.tooltip_text = reason
		row.add_child(button)
	for tool: Dictionary in _tools():
		if str(tool["id"]) == _tool_id and tool["kind"] == "action":
			_action_card(tool)
		elif str(tool["id"]) == _tool_id and tool["kind"] == "rejeu":
			_replay_card(state)
	var notes: Array = _tools().filter(func(tool: Dictionary) -> bool: return not _blocked(tool, state).is_empty())
	for tool: Dictionary in notes:
		_stage.add_child(Ui.label("%s : %s" % [tool["label"], _blocked(tool, state)], 0, Ui.MUTED, true))


## Raison pour laquelle un outil est inactif (texte vide : utilisable).
func _blocked(tool: Dictionary, state: Dictionary) -> String:
	if UNSUPPORTED.has(tool["kind"]):
		return UNSUPPORTED[tool["kind"]]
	var status := str(state.get("status", ""))
	match tool["kind"]:
		"demarrer":
			return "" if status == "waiting" else "La partie est déjà lancée."
		"avancer":
			return "" if status == "running" else "La partie n'est pas en cours."
		"action":
			for module: Dictionary in Session.spec().get("modules", []):
				if module["actions"].any(func(action: Dictionary) -> bool: return action["id"] == tool.get("action_id")):
					return Session.action_block(str(module["id"]), str(tool.get("action_id")))
	return ""


func _use(tool: Dictionary) -> void:
	match tool["kind"]:
		"tableau_de_bord":
			select_tab("supervision" if _tabs().any(func(tab: Array) -> bool: return tab[0] == "supervision") else "dashboard")
		"action", "rejeu":
			_tool_id = "" if _tool_id == str(tool["id"]) else str(tool["id"])
			_render()
		_:
			tool_requested.emit(tool)


## Formulaire de l'action d'un module (spec.modules[].actions[]), construit par le HUD.
func _action_card(tool: Dictionary) -> void:
	for module: Dictionary in Session.spec().get("modules", []):
		for action: Dictionary in module["actions"]:
			if action["id"] != tool.get("action_id"):
				continue
			var box := Ui.vbox(Ui.panel(_stage), 8)
			box.add_child(Ui.label(str(module["title"]), 20, Ui.ACCENT, true))
			box.add_child(Ui.label(str(module["description"]), 0, Ui.MUTED, true))
			if action_builder.is_valid():
				action_builder.call(box, module, action)
			return
	_stage.add_child(Ui.label("Action « %s » absente de cette partie." % tool.get("action_id"), 0, Ui.WARN, true))


## Rejeu : chronologie de la semaine choisie (GET /lobbies/{id}/weeks/{week}/timeline), en texte : le monde 3D montre l'état
## de la semaine, pas son déroulement. Aucun calcul : seuls les événements du moteur sont listés.
func _replay_card(state: Dictionary) -> void:
	var box := Ui.vbox(Ui.panel(_stage), 8)
	box.add_child(Ui.label("Rejeu d'une semaine jouée", 20, Ui.ACCENT, true))
	var played := (state.get("history", []) as Array).size()
	if played == 0:
		box.add_child(Ui.label("Aucune semaine n'a encore été simulée.", 0, Ui.MUTED, true))
		return
	if _replay_week < 1 or _replay_week > played:
		_replay_week = played
	var picker := Ui.select(range(1, played + 1).map(func(w: int) -> String: return "Semaine %d" % w))
	picker.name = "ReplayWeek"
	picker.select(_replay_week - 1)
	picker.item_selected.connect(func(index: int) -> void:
		_replay_week = index + 1
		_render()
	)
	box.add_child(picker)
	var text := Ui.rich()
	text.name = "ReplayText"
	text.text = "[color=#%s]Chargement…[/color]" % Ui.MUTED.to_html(false)
	box.add_child(text)
	var res: Dictionary = await Api.get_json(Session.url("/weeks/%d/timeline" % _replay_week))
	if not is_instance_valid(text):
		return
	text.text = GameText.esc(str(res["error"])) if not res["ok"] else _replay_text(res["data"])


## Résumé puis liste datée des faits marquants (livraisons, camions, pannes, commandes, expéditions) d'une chronologie.
@warning_ignore("integer_division")
func _replay_text(timeline: Dictionary) -> String:
	var per_day := int(timeline["minutes_per_day"])
	var kinds := {
		"camion_arrive": "Camion arrivé", "camion_part": "Camion reparti", "livraison_mp": "Livraison de matière",
		"non_conforme": "Matière non conforme", "panne": "Panne", "attente_piece": "Attente d'une pièce",
		"preventif": "Maintenance préventive", "commande_client": "Commande du client", "expedition": "Expédition",
	}
	var labels := {"quantity": "quantité", "duration_min": "durée (min)", "due_day": "échéance (jour)", "by": "par", "component_id": "composant"}
	var lines: Array[String] = []
	var counts := {}
	for event: Array in timeline["events"]:
		var kind := str(event[1])
		if not kinds.has(kind):
			continue
		counts[kind] = int(counts.get(kind, 0)) + 1
		var minute := int(float(event[0]))
		var data: Dictionary = event[3]
		var detail: Array[String] = []
		for key: String in data:
			if key == "on_time":
				detail.append("à l'heure" if data[key] else "en retard")
			elif key != "site_id":
				var value := GameText.number(data[key]) if (data[key] is float or data[key] is int) else GameText.esc(str(data[key]))
				detail.append("%s %s" % [labels.get(key, key), value])
		var clock := int(timeline["day_start_h"]) * 60 + minute % per_day
		lines.append("[b]Jour %d, %02d h %02d[/b] : %s, %s (%s)" % [minute / per_day + 1, clock / 60, clock % 60, kinds[kind], GameText.esc(str(event[2])), ", ".join(detail)])
	var summary: Array[String] = []
	for kind: String in kinds:
		if counts.has(kind):
			summary.append("%d × %s" % [counts[kind], str(kinds[kind]).to_lower()])
	if lines.is_empty():
		return "Aucun fait marquant dans cette semaine."
	return "[b]Semaine %d[/b] : %s.\n%s" % [int(timeline["week"]), ", ".join(summary), "\n".join(lines)]


## Rôle de la spec qui tient ce module : {role, holder} ; `holder` : nom du joueur qui l'a pris ("" : personne).
func _role_of(module_id: String) -> Dictionary:
	var mine := Session.owns_in_module(module_id)  # plans de rôles : une page est à moi si une de ses actions l'est
	for role: Dictionary in Session.spec().get("roles", []):
		if role["module_id"] != module_id:
			continue
		for member: Dictionary in Session.lobby.get("members", []):
			if member.get("game_role") == role["id"]:
				return {"role": role, "holder": str(member["display_name"]), "mine": mine or Session.lobby.get("my_role") == role["id"]}
		return {"role": role, "holder": "", "mine": mine or Session.my_role() == role["id"]}  # sans titulaire dans members[] : le mien aussi
	return {"mine": mine} if mine else {}


## Icône d'une page du rail (fichier de scenes/common/icons du même nom que le module ; inconnu : icône générique).
func _rail_icon(tab_id: String) -> String:
	match tab_id:
		"supervision": return "supervision"
		"dashboard", "indicators", "blocks": return "dashboard"
		"tools", "basics": return "tools"
	return tab_id.get_slice(":", 1)


## Ids des modules d'un département (ceux de ses rôles, `roles[].department_id`).
func _dept_modules(dept_id: String) -> Array:
	var ids: Array = []
	for role: Dictionary in Session.spec().get("roles", []):
		if role.get("department_id") == dept_id and not ids.has(role["module_id"]):
			ids.append(role["module_id"])
	return ids


## Un point devant mon département ; les autres sont en lecture seule.
func _rail_title(tab: Array) -> String:
	var id := str(tab[0])
	var mine := false
	if id.begins_with("module:"):
		mine = _role_of(id.trim_prefix("module:")).get("mine", false)
	elif id.begins_with("dept:"):
		mine = _dept_modules(id.trim_prefix("dept:")).any(func(module_id: String) -> bool: return _role_of(module_id).get("mine", false))
	return "● %s" % tab[1] if mine else str(tab[1])


## Page d'un département : qui le tient, puis les formulaires de ses actions (le HUD dit pourquoi un formulaire est fermé).
func _render_module(module_id: String) -> void:
	for module: Dictionary in Session.spec().get("modules", []):
		if module["id"] != module_id:
			continue
		var box := Ui.vbox(Ui.panel(_stage), 8)
		box.add_child(Ui.label(str(module["title"]), 20, Ui.ACCENT, true))
		box.add_child(Ui.label(str(module["description"]), 0, Ui.MUTED, true))
		var owner := _role_of(module_id)
		var who := ""
		if owner.get("mine", false):
			who = "C'est votre département : vous agissez ici."
		elif Session.is_manager():
			who = "Vous pilotez la partie : vous pouvez agir sur tous les départements."
		elif not Session.seats().is_empty():
			who = "Les actions des autres rôles sont en lecture seule pour vous."  # le titulaire de chaque action est nommé ci-dessous
		elif not str(owner.get("holder", "")).is_empty():
			who = "Tenu par %s : lecture seule pour vous." % GameText.esc(owner["holder"])
		else:
			who = "Département sans titulaire : lecture seule pour vous."
		box.add_child(Ui.label(who, 0, Ui.OK if owner.get("mine", false) else Ui.MUTED, true))
		if not Session.seats().is_empty():
			for action: Dictionary in module["actions"]:
				var role_id := Session.action_owner(module_id, str(action["id"]))
				var holders := Session.role_holders(role_id)
				box.add_child(Ui.label("%s : %s (%s)" % [action["label"], GameText.role_title(Session.spec(), role_id), ", ".join(holders) if not holders.is_empty() else "vacant"], 0, Ui.MUTED, true))
		if action_builder.is_valid():
			for action: Dictionary in module["actions"]:
				action_builder.call(box, module, action)
		return
