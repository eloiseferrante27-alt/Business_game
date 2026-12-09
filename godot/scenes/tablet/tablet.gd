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

signal page_changed(tab: String)
signal guidance_requested
var guide_step := -1

signal opened
signal closed
signal tool_requested(tool: Dictionary)
## Refus de l'API pour un appel de la barre « prêt » ou d'une alerte (le HUD l'annonce).
signal failed(message: String)
## Bouton d'une alerte : {module_id, action_id, values} prérempli par le moteur (le HUD l'envoie à /actions).
signal alert_action(action: Dictionary)
## Confirmation d'un enregistrement (preuve, prise en charge, import) : le HUD l'annonce.
signal info(message: String)
signal visit_requested(department_id: String)

const SLIDE_S := 0.28
const RAIL_WIDTH := 174
const SCREEN_MARGIN := 24  # écart entre la tablette et le bord de la fenêtre
## Outils que la tablette ne sait pas encore exécuter : affichés mais inactifs, avec la raison.
const DRAFT_SAVE_MS := 1500  # brouillon de preuve enregistré après ce délai sans frappe (EVA-02)
const SHEET_SAVE_S := 1.5  # délai entre la dernière cellule modifiée et l'enregistrement de la feuille (TAB-06)
const UNSUPPORTED := {
	"camera": "La caméra se règle au clavier et à la souris (voir l'aide).",
	"rejeu": "Le rejeu n'est pas encore dans la tablette.",
	"memoire": "La mémoire d'un agent s'ouvre depuis son menu (clic sur l'agent).",
}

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
var _round_host: VBoxContainer
var _stage: VBoxContainer
var _week: Label
var _tween: Tween
var _basic_tool := "surexel"  # outil de base ouvert
## Feuilles SurExel de la tentative : sheet_id -> {cells, revision, mission_id, key, dirty, saving} (GET/PUT /worksheets).
var _sheets := {}
var _sheet_id := "libre-1"
var _sheet_note := ""
var _sheets_lobby := ""  # lobby dont les feuilles sont chargées (reconnexion : rechargées à l'ouverture)
var _save_timer: Timer
## Brouillons de preuve par mission et de prise en charge par crise (voir GmixLearningView, GmixCrisisView).
var drafts := {}
var ack_drafts := {}
var evidence: Array = []  # GET /evidence (mes dépôts et ceux partagés par l'équipe)
var evidence_loaded := false
var last_deposit: Dictionary = {}  # dernière réponse de POST /evidence (contrôles : `replayed`)
var notifications: Array = []  # historique des notifications de crise (tenu par le HUD)
var command_id := ""
var crisis_id := ""  # dossier ouvert dans l'onglet « Crises » ("" : la liste)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	visible = false
	theme = GmixGameSkin.theme()
	mouse_filter = Control.MOUSE_FILTER_STOP
	_dim = ColorRect.new()
	_dim.color = Color(0.015, 0.035, 0.05, 0.74)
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
	var shell := PanelContainer.new()
	var bezel := StyleBoxFlat.new()
	bezel.bg_color = GmixGameSkin.BACK
	bezel.set_corner_radius_all(34)
	bezel.border_color = Color(0.68, 0.76, 0.81, 0.38)
	bezel.set_border_width_all(1)
	bezel.set_content_margin_all(18)
	bezel.shadow_color = Color(0.0, 0.0, 0.0, 0.4)
	bezel.shadow_size = 20
	shell.add_theme_stylebox_override("panel", bezel)
	margin.add_child(shell)
	var column := Ui.vbox(shell, 10)
	var status := Ui.hbox(column, 8)
	status.add_child(Ui.label("G MIX", Ui.MIN_FONT, GmixGameSkin.MUTED))
	Ui.spacer(status)
	var camera := ColorRect.new()
	camera.color = Color(0.03, 0.07, 0.09)
	camera.custom_minimum_size = Vector2(7, 7)
	camera.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	status.add_child(camera)
	Ui.spacer(status)
	status.add_child(Ui.label("[T]  Tablette", Ui.MIN_FONT, GmixGameSkin.MUTED))
	var header := Ui.hbox(column, 12)
	header.add_child(Ui.label("Poste de pilotage" if Session.is_manager() else "Ma tablette", 26, GmixGameSkin.TEXT))
	_week = Ui.label("", Ui.MIN_FONT, GmixGameSkin.MUTED, true)
	header.add_child(_week)
	var close_button := Ui.button("Fermer  ×", close)
	GmixGameSkin.navigation(close_button, false)
	header.add_child(close_button)
	_bar = Ui.rich()  # barre toujours visible : indicateurs clés de la semaine
	column.add_child(_bar)
	_bar.visible = false
	_alerts = VBoxContainer.new()  # alertes de la semaine (state.alerts[], annexe 0010 §2)
	_round_host = Ui.vbox(column, 4)
	_round_bar = GmixRoundBar.new()  # appel « prêt », vote, pilotage du formateur
	_round_bar.failed.connect(func(message: String) -> void: failed.emit(message))
	_round_host.add_child(_round_bar)
	var body := Ui.hbox(column, 16)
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
	glass.bg_color = GmixGameSkin.BACK
	glass.set_corner_radius_all(UiTokens.RADIUS_PANEL)
	glass.set_content_margin_all(6)
	screen.add_theme_stylebox_override("panel", glass)
	body.add_child(screen)
	_stage = Ui.scroll_list(screen, 120)
	_stage.add_theme_constant_override("separation", 16)
	var home := Ui.button("", close)
	home.tooltip_text = "Ranger la tablette · T"
	home.custom_minimum_size = Vector2(112, 10)
	home.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var home_style := GmixGameSkin.box(Color(0.94, 0.97, 0.98, 0.55), Color.TRANSPARENT, 0)
	home_style.set_corner_radius_all(3)
	for state: String in ["normal", "hover", "pressed"]:
		home.add_theme_stylebox_override(state, home_style)
	column.add_child(home)
	_save_timer = Timer.new()
	_save_timer.one_shot = true
	_save_timer.wait_time = SHEET_SAVE_S
	_save_timer.timeout.connect(_save_sheets)
	add_child(_save_timer)
	var draft_timer := Timer.new()
	draft_timer.wait_time = 0.5
	draft_timer.timeout.connect(_save_drafts.bind(false))
	add_child(draft_timer)
	draft_timer.start()
	Session.lobby_changed.connect(_on_lobby_changed)


func is_open() -> bool:
	return _is_open


func toggle() -> void:
	if _is_open:
		close()
	else:
		open()


## Ouvre la tablette sur un onglet (`dashboard`, `indicators`, `supervision`, `tools`, `learning`, `crises`,
## `crisis:<id>` : dossier d'une crise) ; vide : le premier. Déjà ouverte : va à cet onglet.
func open(tab := "") -> void:
	if tab == "crises":
		crisis_id = ""  # l'onglet seul : la liste et l'historique des notifications
	elif tab.begins_with("crisis:"):
		crisis_id = tab.trim_prefix("crisis:")
		tab = "crises"
	if _is_open:
		if not tab.is_empty():
			select_tab(tab)
		return
	_is_open = true
	_tab = tab
	_tool_id = ""
	visible = true
	_render()
	(_stage.get_parent() as ScrollContainer).scroll_vertical = 0
	_animate(true)
	opened.emit()
	if Session.state().get("learning") is Dictionary and Session.lobby.has("id"):
		load_evidence()
		if _sheets_lobby != str(Session.lobby["id"]):
			_load_sheets()
			_load_drafts()


func close() -> void:
	if not _is_open:
		return
	_is_open = false
	get_viewport().gui_release_focus()  # la cellule en cours d'édition est écrite avant l'enregistrement
	_save_sheets()
	_save_drafts(true)
	_animate(false)
	closed.emit()


## Tablette détruite (retour au lobby, fin de séance) : les feuilles et brouillons pas encore enregistrés partent quand même.
func _exit_tree() -> void:
	if not Session.lobby.has("id"):
		return
	get_viewport().gui_release_focus()
	for id: String in _sheets:
		var sheet: Dictionary = _sheets[id]
		if sheet["dirty"] and not sheet["saving"]:
			Session.put_later(Session.url("/worksheets/%s" % id), {"cells": sheet["cells"], "mission_id": sheet["mission_id"], "expected_revision": sheet["revision"], "idempotency_key": idempotency_key("ws")})
	for mission_id: String in drafts:
		var draft: Dictionary = drafts[mission_id]
		if draft.get("dirty", false) and not draft.get("saving_draft", false) and draft.get("parent_id") == null:
			Session.put_later(Session.url("/drafts/%s" % mission_id), {"objective_id": draft["objective_id"], "mission_id": mission_id, "diagnostic": draft["diagnostic"],
				"justification": draft["justification"], "action_refs": draft["refs"], "shared": draft["shared"],
				"expected_revision": int(draft["draft_revision"]), "idempotency_key": idempotency_key("dr")})


## Reconstruit la page (après une saisie gardée dans un brouillon, un envoi, un chargement).
func refresh() -> void:
	if _is_open:
		_render()


## Un état reçu ne reconstruit pas la page sous un champ en cours de saisie : elle le sera à la sortie du champ.
func _on_lobby_changed() -> void:
	if not _is_open:
		return
	var focus := get_viewport().gui_get_focus_owner()
	if (focus is LineEdit or focus is TextEdit) and _stage.is_ancestor_of(focus):
		if not focus.focus_exited.is_connected(_render):
			focus.focus_exited.connect(_render, CONNECT_ONE_SHOT | CONNECT_DEFERRED)
		return
	_render()


func select_tab(tab: String) -> void:
	_tab = tab
	_tool_id = ""
	_render()
	(_stage.get_parent() as ScrollContainer).scroll_vertical = 0  # nouvelle page (ou nouveau dossier) : en haut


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
	if not Session.guided():
		tabs.append(["cockpit", "Vue rapide"])
		tabs.append(["commands", "Mes commandes"])
	var learning: Variant = Session.state().get("learning")
	if learning is Dictionary and learning.get("mode") == "weekly":  # jeux hebdomadaires : « Ma mission » en tête (TAB-01)
		tabs.append(["learning", "Ma mission"])
	if Session.state().has("scenario"):  # scénario à décisions : la mission passe avant tout
		tabs.append(["mission", "Mission"])
	if learning is Dictionary and not (learning.get("crises", []) as Array).is_empty():
		var open_count := (learning["crises"] as Array).filter(GmixCrisisView.is_open).size()
		tabs.append(["crises", "Crises ouvertes : %d" % open_count if open_count > 0 else "Crises"])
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
	tabs.append(["basics", "Tableur et calculs"])
	if not Session.guided():
		tabs.append(["decisions", "Interventions"])
	if Session.is_manager():
		tabs.append(["session", "Piloter la séance"])
	tabs.append(["help", "Commandes et aide"])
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
		_ when Session.guided():
			_week.text = "Mode guidé : pas de semaines"
		_:
			_week.text = "Semaine %s sur %s" % [GameText.number(state.get("week")), GameText.number(state.get("weeks"))]
	_bar.text = GameText.kpis_line(state)
	_bar.visible = false  # les valeurs ont leurs cartes ; pas de doublon dans l'en-tête
	_bar.tooltip_text = "\n".join(_kpi_meta().map(func(kpi: Dictionary) -> String: return "%s : %s" % [kpi["label"], kpi["formula"]]))
	_round_host.visible = _tab == "session" or not Session.is_manager()
	Ui.clear(_rail)
	_rail.add_child(Ui.label("ESPACE DE TRAVAIL", Ui.MIN_FONT, GmixGameSkin.MUTED))
	for section: Array in [["observe", "Pilotage", "cockpit", "dashboard"], ["act", "Commandes", "commands", "production"], ["calculate", "Outils", "basics", "tools"]]:
		var target := str(section[2])
		if Session.guided() and section[0] != "calculate":
			target = "mission"
		var button := Ui.button(str(section[1]), select_tab.bind(target), false, str(section[3]))
		GmixGameSkin.navigation(button, _section(_tab) == section[0])
		button.custom_minimum_size.y = 52
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		_rail.add_child(button)
	_rail.add_child(Ui.label("RACCOURCIS\nT · Fermer\n1–9 · Commande", Ui.MIN_FONT, GmixGameSkin.MUTED, true))
	_rail.add_child(Ui.button("Commandes et aide", select_tab.bind("help")))
	if _alerts.get_parent() != null:
		_alerts.get_parent().remove_child(_alerts)
	Ui.clear(_stage)
	if guide_step >= 0:
		var guide := Ui.vbox(Ui.panel(_stage), 5)
		GmixVisualCards.steps(guide, ["Ouvre la tablette", "Explore les commandes", "Ouvre le tableur"], guide_step)
		guide.add_child(Ui.label(["Appuie sur T ou ouvre la tablette.", "Clique sur Commandes : découvre une vraie décision.", "Clique sur Outils, puis SurExel : prépare ton calcul."][mini(guide_step, 2)], Ui.MIN_FONT, GmixGameSkin.ACCENT, true))
	var nav := Ui.flow(_stage, 6)
	for tab: Array in tabs:
		if _section(str(tab[0])) == _section(_tab) and not str(tab[0]).begins_with("dept:") and not str(tab[0]).begins_with("module:") and tab[0] not in ["help", "tools", "decisions", "indicators", "dashboard", "supervision"]:
			var segment := Ui.button(str(tab[1]), select_tab.bind(str(tab[0])))
			GmixGameSkin.navigation(segment, tab[0] == _tab)
			nav.add_child(segment)
	nav.visible = _tab != "basics"
	_stage.add_child(_alerts)
	_render_alerts(state)
	if _section(_tab) == "act" and _tab not in ["commands", "learning", "crises"] and not Session.guided():
		var locations := Ui.flow(_stage, 6)
		locations.add_child(Ui.label("Intervenir dans un service :", Ui.MIN_FONT, Ui.MUTED))
		for dept: Dictionary in Session.spec().get("departments", []):
			if not _dept_modules(str(dept["id"])).is_empty():
				locations.add_child(Ui.button(_rail_title(["dept:%s" % dept["id"], str(dept["label"])]), visit.bind(str(dept["id"]))))
	var spec := Session.spec()
	match _tab:
		"cockpit":
			_cockpit(state)
		"commands":
			GmixCommandDeck.build(_stage, self)
		"mission":
			var step := str(state["scenario"].get("step", ""))
			var mission_id := "etape_%s" % step.to_lower() if state.has("learning") and step.length() == 1 else ""
			GmixScenarioView.build(_stage, state["scenario"],
				func(action_id: String, values: Dictionary) -> void:
					alert_action.emit({"module_id": "scenario", "action_id": action_id, "values": values}),
				func(rows: Array) -> void: copy_sheet(rows, mission_id),
				Session.learning(), _attempt)
		"learning":
			if state.get("learning") is Dictionary:
				GmixLearningView.build(_stage, self)
		"crises":
			GmixCrisisView.build(_stage, self)
		"decisions":
			_stage.add_child(Ui.label("Observer, calculer, puis intervenir", 24, Ui.ACCENT))
			_stage.add_child(Ui.label("Choisissez un service ci-dessus : votre joueur rejoint son poste, qui s'ouvre à l'arrivée. Les réglages disponibles et leurs droits viennent du scénario. Les effets sont mesurés à la simulation de la semaine.", 0, Ui.MUTED, true))
			if (spec.get("departments", []) as Array).is_empty():
				for module: Dictionary in spec.get("modules", []):
					_render_module(str(module["id"]))
		"session":
			_stage.add_child(Ui.label("Piloter la séance", 22, Ui.ACCENT))
			_stage.add_child(Ui.label("La pause et les aléas imposés se règlent ici. Les joueurs prennent leurs décisions avant de se déclarer prêts.", 0, Ui.MUTED, true))
		"help":
			_stage.add_child(Ui.label("À toi de jouer", 24, Ui.ACCENT))
			var keys := Ui.flow(_stage, 10)
			for key: Array in [["T / Tab", "Tablette"], ["M", "Carte du monde"], ["ZQSD / ↑↓←→", "Marcher"], ["E", "Interagir au poste"], ["V", "Changer de caméra"], ["Molette", "Zoomer"], ["Clic droit + glisser", "Tourner la vue"], ["Échap", "Fermer / menu"]]:
				var card := Ui.vbox(Ui.panel(keys), 8)
				card.custom_minimum_size.x = 210
				card.add_child(Ui.badge(str(key[0]), GmixGameSkin.ACCENT))
				card.add_child(Ui.label(str(key[1]), 0, GmixGameSkin.TEXT))
			_stage.add_child(Ui.button("Rejouer la découverte de la tablette", func() -> void: guidance_requested.emit(), true))

		"supervision":
			_overview(state, true)
		"indicators":
			_cards(GmixPanelView.panels_for(spec, "bandeau", "joueur"), state)
			_kpi_legend()
		"tools":
			_render_tools(state)
		"blocks":
			GmixBlockKpis.build(_stage, spec, state)
		"basics":
			var basics := GmixBasicTools.new()
			basics.tool = _basic_tool
			basics.sheet = sheet_cells(_sheet_id)
			basics.sheet_id = _sheet_id
			basics.sheet_ids = _sheets.keys()
			basics.sheet_note = _sheet_note
			basics.picked.connect(open_basic)
			basics.visit_requested.connect(visit)
			basics.sheet_picked.connect(func(id: String) -> void: open_sheet(id if not id.is_empty() else _next_sheet("libre-1")))
			basics.sheet_edited.connect(_sheet_edited)
			basics.import_rows.connect(copy_sheet)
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
			_overview(state, Session.is_manager())

	GmixGameSkin.apply(_slide)
	page_changed.emit(_tab)


func choose_command(action_id: String) -> void:
	command_id = action_id
	select_tab("commands")


func _unhandled_key_input(event: InputEvent) -> void:
	if not _is_open or _tab != "commands" or not event is InputEventKey or not event.pressed or event.echo:
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit:
		return
	var key := (event as InputEventKey).physical_keycode
	if key >= KEY_1 and key <= KEY_9:
		var actions := GmixCommandDeck.actions()
		var index := key - KEY_1
		if index < actions.size():
			choose_command(str(actions[index]["action"]["id"]))
			get_viewport().set_input_as_handled()


func _cockpit(state: Dictionary) -> void:
	var spec := Session.spec()
	var panels := GmixPanelView.panels_for(spec, "supervision" if Session.is_manager() else "bandeau", _audience())
	var kpi_panels := panels.filter(func(p: Dictionary) -> bool: return p.get("type") == "kpis")
	if not kpi_panels.is_empty():
		var panel: Dictionary = kpi_panels[0]
		var data: Variant = GmixPanelView.resolve(state, str(panel.get("source", "kpis")))
		var metrics := Ui.hbox(_stage, 8)
		if data is Dictionary:
			for column: Dictionary in panel.get("columns", []):
				var tile := Ui.panel(metrics)
				tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				tile.size_flags_stretch_ratio = 1.0
				var inner := Ui.vbox(tile, 6)
				inner.add_child(Ui.label(str(column["label"]), Ui.MIN_FONT, GmixGameSkin.MUTED, true))
				var value: Variant = data.get(column["key"])
				var formatted := "—" if value == null else GmixPanelView.format_value(value, column)
				if value != null and column.get("format") == "money" and absf(float(value)) >= 1000000.0:
					formatted = ("%.2f M€" % (float(value) / 1000000.0)).replace(".", ",")
				inner.add_child(Ui.label(formatted, 26, GmixGameSkin.TEXT))
				var verdict: Variant = GmixPanelView.verdict(column, value, state)
				var caption := "Non mesuré" if value == null else "État actuel"
				var color := GmixGameSkin.MUTED
				if column.get("target") != null:
					var target: Variant = GmixPanelView.resolve(state, str(column["target"]))
					caption = ("Fin : " if str(column["target"]).ends_with("cash_final") else "Cible : ") + GmixPanelView.format_value(target, column)
				if verdict != null:
					color = GmixGameSkin.ink(verdict[0])
				inner.add_child(Ui.label(caption, Ui.MIN_FONT, color, true))
				tile.tooltip_text = "%s : %s" % [column["label"], "Non mesuré" if value == null else GmixPanelView.format_value(value, column)]
	var layout := Ui.hbox(_stage, 12)
	var charts := Ui.vbox(layout, 8)
	charts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	charts.size_flags_stretch_ratio = 1.7
	var history_panels := GmixPanelView.panels_for(spec, "supervision" if Session.is_manager() else "tableau_de_bord", _audience()).filter(func(p: Dictionary) -> bool: return p.get("type") == "chart")
	if history_panels.is_empty():
		var summary := Ui.rich()
		summary.text = GameText.kpis_line(state)
		charts.add_child(summary)
	for panel: Dictionary in history_panels.slice(0, 1):
		charts.add_child(GmixPanelView.build(panel.merged({"compact_legend": true}), state))
	var side := Ui.vbox(layout, 10)
	side.custom_minimum_size.x = 250
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var mission_card := Ui.vbox(Ui.panel(side), 8)
	mission_card.add_child(Ui.label("Votre objectif", Ui.MIN_FONT, GmixGameSkin.ACCENT))
	var missions: Array = state.get("learning", {}).get("missions", [])
	var focus: Array = state.get("learning", {}).get("focus", [])
	var active: Array = missions.filter(func(m: Dictionary) -> bool: return m["id"] in focus)
	if active.is_empty():
		active = missions
	if not active.is_empty():
		var mission: Dictionary = active[0]
		mission_card.add_child(Ui.label(str(mission["title"]), 22, GmixGameSkin.TEXT, true))
		mission_card.add_child(Ui.button("Voir l'objectif", select_tab.bind("learning")))
	else:
		mission_card.add_child(Ui.label("Piloter votre service", 22, GmixGameSkin.TEXT, true))
	mission_card.add_child(Ui.button("Prendre une décision", select_tab.bind("commands"), true))
	var crises := GmixCrisisView.crises().filter(GmixCrisisView.is_open)
	var events := Ui.vbox(Ui.panel(side), 6)
	events.add_child(Ui.label("Incidents · %d" % crises.size(), Ui.MIN_FONT, GmixGameSkin.AMBER))
	for crisis: Dictionary in crises.slice(0, 3):
		var button := Ui.button("%s  %s" % [GmixCrisisView.severity(crisis.get("severity"))["symbol"], crisis.get("title", "")], open_crisis.bind(str(crisis["id"])))
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		events.add_child(button)
	if crises.is_empty():
		events.add_child(Ui.label("Aucun incident actif", 0, GmixGameSkin.MUTED))
	var more := Ui.flow(_stage, 8)
	more.add_child(Ui.button("État détaillé de l'usine", select_tab.bind("supervision" if Session.is_manager() else "dashboard")))
	more.add_child(Ui.button("Calculer dans SurExel", open_basic.bind("surexel")))


func _overview(state: Dictionary, manager: bool) -> void:
	var spec := Session.spec()
	var panels := GmixPanelView.panels_for(spec, "supervision" if manager else "tableau_de_bord", _audience())
	var kpis := GmixPanelView.panels_for(spec, "supervision" if manager else "bandeau", _audience()).filter(func(p: Dictionary) -> bool: return p.get("type") == "kpis")
	_cards(kpis.slice(0, 1), state)
	if (state.get("history", []) as Array).is_empty():
		_stage.add_child(Ui.label("Les courbes apparaîtront après la première semaine simulée. Les réglages et stocks actuels restent consultables.", 0, Ui.MUTED, true))
	_cards(panels.filter(func(p: Dictionary) -> bool: return p.get("type") == "chart"), state)
	_cards(kpis.slice(1), state)
	_cards(panels.filter(func(p: Dictionary) -> bool: return p.get("type") not in ["chart", "kpis"]), state)
	if panels.is_empty():
		var text := Ui.rich()
		text.text = GameText.dashboard_bbcode(spec, state)
		_stage.add_child(text)
	_kpi_legend()


func visit(department_id: String) -> void:
	close()
	visit_requested.emit(department_id)


func _section(tab: String) -> String:
	if tab in ["basics", "help"]:
		return "calculate"
	if tab in ["mission", "learning", "crises", "tools", "decisions", "commands"] or tab.begins_with("dept:") or tab.begins_with("module:"):
		return "act"
	return "observe"


## Définitions des indicateurs servies par le lobby (`kpi_meta`, KPI-01) : unité, période, formule, objectif.
func _kpi_meta() -> Array:
	var meta: Variant = Session.lobby.get("kpi_meta")
	return meta if meta is Array else []


func _kpi_legend() -> void:
	if _kpi_meta().is_empty():
		return
	var box := Ui.vbox(Ui.panel(_stage), 4)
	box.add_child(Ui.label("Définition des indicateurs", 20, Ui.ACCENT))
	for kpi: Dictionary in _kpi_meta():
		var goal := ""
		if kpi.get("target") != null:
			goal = " · objectif %s %s" % ["≥" if kpi.get("direction") == "hausse" else "≤", GameText.kpi_value(str(kpi.get("unit", "")), kpi["target"])]
		box.add_child(Ui.label("%s (%s) · période : %s%s" % [kpi["label"], kpi.get("unit", ""), kpi.get("period", ""), goal], 0, Ui.TEXT, true))
		box.add_child(Ui.label("    %s" % kpi.get("formula", ""), Ui.MIN_FONT, Ui.MUTED, true))


# --- outils, feuilles SurExel (TAB-06/07), preuves, crises ----------------------------------------------------------


func open_basic(tool_id: String) -> void:
	_basic_tool = tool_id
	select_tab("basics")


func open_sheet(sheet_id: String) -> void:
	_sheet_id = sheet_id
	sheet_cells(sheet_id)
	open_basic("surexel")


func open_crisis(id: String) -> void:
	crisis_id = id
	select_tab("crises")


## Page du département qui porte ce module (formulaires du HUD) ; repli : la page du module.
func open_action(module_id: String) -> void:
	for role: Dictionary in Session.spec().get("roles", []):
		if role["module_id"] == module_id and role.get("department_id") != null:
			if _tabs().any(func(tab: Array) -> bool: return tab[0] == "dept:%s" % role["department_id"]):
				select_tab("dept:%s" % role["department_id"])
				return
	select_tab("module:%s" % module_id)


func visit_action(module_id: String) -> void:
	for station: Dictionary in Session.spec().get("stations", []):
		if module_id in station.get("modules", []) and station.get("department_id") != null:
			visit(str(station["department_id"]))
			return
	open_action(module_id)


## Feuille d'une mission : `m_app-1` ; feuille libre : `libre-1`.
static func mission_sheet(mission_id: String) -> String:
	return "%s-1" % mission_id


## Clé d'idempotence (contrat : 8 à 64 caractères [A-Za-z0-9_.:-]), une par intention de l'utilisateur.
static func idempotency_key(prefix: String) -> String:
	return "%s-%x-%08x" % [prefix, Time.get_ticks_usec(), randi()]


## Cellules d'une feuille (créée vide si inconnue) : le tableau reste le même, SurExel l'édite en place.
func sheet_cells(sheet_id: String) -> Array:
	if not _sheets.has(sheet_id):
		var prefix := sheet_id.rsplit("-", true, 1)[0]
		_sheets[sheet_id] = {"cells": GmixSurExel.blank(), "revision": 0, "mission_id": null if prefix == "libre" else prefix, "key": "", "dirty": false, "saving": false}
	return _sheets[sheet_id]["cells"]


## Prochaine feuille libre de la même série : `m_app-1` -> `m_app-2`.
func _next_sheet(sheet_id: String) -> String:
	var prefix := sheet_id.rsplit("-", true, 1)[0]
	var n := 1
	while _sheets.has("%s-%d" % [prefix, n]):
		n += 1
	sheet_cells("%s-%d" % [prefix, n])
	return "%s-%d" % [prefix, n]


## Données brutes dans SurExel (les calculs de l'étudiant restent dans les autres feuilles) : feuille de la mission, sinon
## la feuille ouverte. Feuille non vide : nouvelle feuille ou remplacement, au choix du joueur (TAB-06).
func copy_sheet(rows: Array, mission_id := "") -> void:
	var target := mission_sheet(mission_id) if not mission_id.is_empty() else _sheet_id
	if GmixSurExel.extent(sheet_cells(target)) == Vector2i.ZERO:
		_import(target, rows)
		return
	Ui.show_text(self, "Feuille déjà remplie",
		"La feuille « %s » contient déjà des saisies. Copier les données dans une [b]nouvelle feuille[/b] (rien n'est perdu), ou [b]remplacer[/b] son contenu, formules comprises ?" % target,
		{"Nouvelle feuille": func() -> void: _import(_next_sheet(target), rows), "Remplacer": _import.bind(target, rows)})


func _import(sheet_id: String, rows: Array) -> void:
	var width := 0
	for row: Array in rows:
		width = maxi(width, row.size())
	if not GmixSurExel.fill(sheet_cells(sheet_id), rows):
		failed.emit("Import refusé : %d lignes × %d colonnes, une feuille en accepte %d × %d. Rien n'a été copié." % [rows.size(), width, GmixSurExel.MAX_ROWS, GmixSurExel.MAX_COLS])
		return
	if rows.size() > GmixSurExel.ROWS or width > GmixSurExel.COLS:
		info.emit("Import complet de %d lignes × %d colonnes dans « %s » : la grille en montre 20 × 6, parcourez-la avec les boutons de pages." % [rows.size(), width, sheet_id])
	open_sheet(sheet_id)
	_sheet_edited()


func _sheet_edited() -> void:
	var sheet: Dictionary = _sheets[_sheet_id]
	sheet["dirty"] = true
	sheet["key"] = ""  # nouveau contenu : nouvelle clé
	_save_timer.start()


## Feuilles de la tentative en cours (reconnexion : la feuille est retrouvée) ; une feuille modifiée ici n'est pas écrasée.
func _load_sheets() -> void:
	var lobby_id := str(Session.lobby["id"])
	var res: Dictionary = await Api.get_json(Session.url("/worksheets"))
	if not res["ok"] or str(Session.lobby.get("id")) != lobby_id:
		_sheet_note = "Feuilles non rechargées : %s" % res["error"] if not res["ok"] else ""
		return
	_sheets_lobby = lobby_id
	for row: Dictionary in res["data"]:
		var id := str(row["sheet_id"])
		var cells := sheet_cells(id)
		var sheet: Dictionary = _sheets[id]
		if sheet["dirty"]:
			continue
		GmixSurExel.fill(cells, row["cells"])
		sheet["revision"] = int(row["revision"])
		sheet["mission_id"] = row.get("mission_id")
	refresh()


func _save_sheets() -> void:
	for id: String in _sheets.keys():
		if _sheets[id]["dirty"]:
			await _save_sheet(id)


## PUT de la feuille avec la révision attendue ; une erreur garde la feuille modifiée et la même clé (renvoi identique).
func _save_sheet(sheet_id: String) -> void:
	var sheet: Dictionary = _sheets[sheet_id]
	if sheet["saving"] or not Session.lobby.has("id"):
		return  # contrôles hors ligne (fixtures) : rien à enregistrer
	if str(sheet["key"]).is_empty():
		sheet["key"] = idempotency_key("ws")
	var sent: Array = (sheet["cells"] as Array).duplicate(true)
	sheet["saving"] = true
	sheet["dirty"] = false
	var res: Dictionary = await Api.put_json(Session.url("/worksheets/%s" % sheet_id), {"cells": sent, "mission_id": sheet["mission_id"], "expected_revision": sheet["revision"], "idempotency_key": sheet["key"]})
	sheet["saving"] = false
	if res["ok"]:
		sheet["revision"] = int(res["data"]["revision"])
		sheet["key"] = ""
		_sheet_note = "« %s » enregistrée (révision %d)." % [sheet_id, sheet["revision"]]
	else:
		_sheet_note = "« %s » non enregistrée : %s Nouvel essai à la prochaine modification ou à la fermeture." % [sheet_id, res["error"]]
		failed.emit(_sheet_note)
	if sheet["cells"] != sent:  # modifiée pendant l'envoi : un nouvel enregistrement suit
		sheet["dirty"] = true
		sheet["key"] = ""
		_save_timer.start()
	elif not res["ok"]:
		sheet["dirty"] = true


## Brouillons de preuve de la tentative (reconnexion : le formulaire est rouvert avec les saisies du serveur).
func _load_drafts() -> void:
	var res: Dictionary = await Api.get_json(Session.url("/drafts"))
	if not res["ok"]:
		return
	for row: Dictionary in res["data"]:
		var mission_id := str(row["draft_key"])
		if drafts.has(mission_id) and drafts[mission_id].get("dirty", false):
			continue
		for mission: Dictionary in Session.learning().get("missions", []):
			if mission["id"] == mission_id:
				var draft := GmixLearningView.new_draft(mission, row["content"])
				draft["draft_revision"] = int(row["revision"])
				draft["draft_note"] = "Brouillon retrouvé (révision %d)." % int(row["revision"])
				drafts[mission_id] = draft
	refresh()


## Enregistre les brouillons modifiés depuis DRAFT_SAVE_MS (tous si `now`) ; une correction n'a pas de brouillon serveur.
func _save_drafts(now: bool) -> void:
	if not Session.lobby.has("id"):
		return
	for mission_id: String in drafts.keys():
		var draft: Dictionary = drafts[mission_id]
		if not draft.get("dirty", false) or draft.get("saving_draft", false) or draft.get("parent_id") != null:
			continue
		if not now and Time.get_ticks_msec() - int(draft["edited_at"]) < DRAFT_SAVE_MS:
			continue
		if str(draft["diagnostic"]).length() > GmixLearningView.DIAGNOSTIC_MAX or str(draft["justification"]).length() > GmixLearningView.JUSTIFICATION_MAX:
			draft["draft_note"] = "Brouillon trop long : non enregistré sur le serveur."
			draft["dirty"] = false
			continue
		if str(draft["draft_key"]).is_empty():
			draft["draft_key"] = idempotency_key("dr")
		var body := {"objective_id": draft["objective_id"], "mission_id": mission_id, "diagnostic": draft["diagnostic"],
			"justification": draft["justification"], "action_refs": draft["refs"], "shared": draft["shared"],
			"expected_revision": int(draft["draft_revision"]), "idempotency_key": draft["draft_key"]}
		draft["saving_draft"] = true
		draft["dirty"] = false
		var res: Dictionary = await Api.put_json(Session.url("/drafts/%s" % mission_id), body)
		draft["saving_draft"] = false
		if res["ok"]:
			draft["draft_revision"] = int(res["data"]["revision"])
			draft["draft_note"] = "Enregistré (révision %d)." % draft["draft_revision"]
		elif res["status"] == 409:  # modifié ailleurs : on repart de la révision du serveur, saisies d'ici gardées
			var list: Dictionary = await Api.get_json(Session.url("/drafts"))
			for row: Variant in (list["data"] if list["ok"] else []):
				if row["draft_key"] == mission_id:
					draft["draft_revision"] = int(row["revision"])
			draft["draft_key"] = ""
			draft["dirty"] = true
			draft["draft_note"] = "Brouillon modifié sur un autre appareil : votre version le remplacera."
		else:
			draft["dirty"] = true
			draft["edited_at"] = Time.get_ticks_msec() + 5000  # hors ligne : nouvel essai dans quelques secondes
			draft["draft_note"] = "Brouillon non enregistré : %s" % res["error"]
		_on_lobby_changed()  # note d'enregistrement à jour, sans reconstruire sous un champ en saisie


func load_evidence() -> void:
	if not Session.lobby.has("id"):
		return
	var res: Dictionary = await Api.get_json(Session.url("/evidence?limit=100"))
	if not res["ok"]:
		failed.emit("Preuves non chargées : %s" % res["error"])
		return
	evidence = res["data"].get("items", [])
	evidence_loaded = true
	if _tab == "learning":
		refresh()


## Mode guidé (MOD-03) : `request` -> le joueur demande à rejouer ; `new` -> le formateur ouvre une nouvelle tentative.
func _attempt(kind: String) -> void:
	var res: Dictionary = await Api.post_json(Session.url("/attempts/request" if kind == "request" else "/attempts"))
	if not res["ok"]:
		failed.emit(res["error"])
		return
	info.emit("Demande envoyée au formateur." if kind == "request" else "Nouvelle tentative ouverte ; les bilans précédents restent consultables.")
	Session.apply_state(res["data"]["state"])


func _render_alerts(state: Dictionary) -> void:
	Ui.clear(_alerts)
	# Une alerte s'affiche sur la page de son département (repli : son module) et dans la vue générale.
	var general := _tab in ["mission", "learning", "crises", "supervision", "dashboard", "indicators", "tools", "blocks", "basics", "decisions"]
	var alerts: Array = (state.get("alerts", []) as Array).filter(
		func(alert: Dictionary) -> bool:
			return general or _tab in ["dept:%s" % alert.get("department_id"), "module:%s" % alert.get("module_id")]
	)
	_alerts.visible = not alerts.is_empty() and _tab not in ["help", "cockpit", "commands", "basics"]
	if _tab != "decisions" and not _tab.begins_with("dept:") and not _tab.begins_with("module:") and not alerts.is_empty():
		var summary := Ui.flow(_alerts, 8)
		summary.add_child(Ui.label("%d alerte(s) opérationnelle(s) · consulter avant de décider" % alerts.size(), Ui.MIN_FONT, Ui.WARN, true))
		var target := "crises" if not GmixCrisisView.crises().is_empty() else "learning" if state.has("learning") else "tools"
		summary.add_child(Ui.button("Voir les alertes", select_tab.bind(target)))
		return
	for alert: Dictionary in alerts:
		var color: Color = {"critical": Ui.ERROR, "warning": Ui.WARN}.get(str(alert.get("level", "info")), Ui.MUTED)
		var row := Ui.hbox(_alerts, 10)
		var text := Ui.label(str(alert.get("text", "")), 0, color, true)
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(text)
		var action: Variant = alert.get("action")
		if action is Dictionary:
			if Session.guided():
				continue  # usine en observation (MOD-01) : aucune action d'usine proposée
			var reason := Session.action_block(str(action.get("module_id", "")), str(action.get("action_id", "")))
			var button := Ui.button("Faire", func() -> void: alert_action.emit(action))
			button.disabled = not reason.is_empty()
			button.tooltip_text = reason
			row.add_child(button)
			if not reason.is_empty():
				row.add_child(Ui.label(reason, 0, Ui.MUTED))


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
			if Session.guided():
				return "Mode guidé : pas de semaines."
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
		"action":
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
			box.tooltip_text = str(module["description"])
			if action_builder.is_valid():
				action_builder.call(box, module, action)
			return
	_stage.add_child(Ui.label("Action « %s » absente de cette partie." % tool.get("action_id"), 0, Ui.WARN, true))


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
		"mission", "learning", "crises": return "dashboard"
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
		box.tooltip_text = str(module["description"])
		var owner := _role_of(module_id)
		var who := ""
		if owner.get("mine", false):
			who = "Votre département"
		elif Session.is_manager():
			who = "Formateur · accès complet"
		elif not Session.seats().is_empty():
			who = "Les actions des autres rôles sont en lecture seule pour vous."  # le titulaire de chaque action est nommé ci-dessous
		elif not str(owner.get("holder", "")).is_empty():
			who = "Tenu par %s · lecture seule" % GameText.esc(owner["holder"])
		else:
			who = "Sans titulaire · lecture seule"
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
