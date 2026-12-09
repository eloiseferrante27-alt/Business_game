extends Control
## Accueil après connexion. Joueur : rejoindre une partie avec son code, reprendre ses parties.
## Formateur et admin : business games (génération par paramètres, import, relecture, export), lobbies, comptes.
## L'interface masque ce que le rôle ne permet pas, mais seule l'API fait foi (docs/roles.md).

signal navigate(target: String)

const ROLE_NAMES := {"player": "joueur", "trainer": "formateur", "admin": "administrateur"}
const GAME_STATUS := {"draft": "brouillon", "generating": "conception en cours", "ready": "prêt", "failed": "échec"}
const DESIGN_EXAMPLE := "Une usine de fabrication de vélos électriques qui peine à tenir ses délais : deux lignes d'assemblage, des pannes fréquentes sur la ligne de soudure et des fournisseurs de batteries parfois en retard."
## Étapes de la conception (GET /games/{id}/job, `stage`) dans l'ordre, avec leur libellé.
const DESIGN_STAGES := [["brief", "Lecture de votre brief"], ["domaine", "Choix du domaine"], ["pack", "Écriture de votre usine (secteur, produits, machines)"], ["assets", "Recherche des modèles 3D"], ["concept", "Idée générale du scénario"], ["simulation", "Construction de la simulation"], ["monde", "Plan du monde"], ["placement", "Placement des bâtiments"], ["personnages", "Personnages"], ["parcours", "Parcours pédagogique"], ["controle", "Vérifications"], ["done", "Jeu prêt à relire"]]
const DESIGN_POLL_S := 2.0  # l'API ne relaie pas encore generation.* par le WebSocket : interrogation
const LOBBY_STATUS :={"ready": "ouvert", "running": "en cours", "closed": "terminé", "draft": "brouillon"}
## Conversation de conception : section régénérée (POST /games/{id}/design/regenerate) selon les mots du message.
# shortcut: mots-clés fixes, la première section trouvée gagne ; passer par un classement du modèle si les demandes ratent leur section
const CHAT_SECTIONS := [
	["pack", ["produit", "fabrique", "machine", "cadence", "prix", "secteur", "matière", "matiere", "fournisseur", "voiture", "modèle 3d"]],
	["monde", ["bâtiment", "batiment", "campus", "plan", "hall", "entrepôt", "entrepot", "ambiance", "monde", "décor", "decor"]],
	["personnages", ["personnage", "pnj", "agent", "caractère", "caractere", "ton ", "employé", "employe"]],
	["objectifs", ["objectif", "difficult", "niveau", "aléa", "alea", "panne", "événement", "evenement", "pédagog", "pedagog", "facile", "dur"]],
]
const CHAT_SECTION_LABELS := {"pack": "usine (secteur, produits, machines)", "entreprise": "entreprise", "objectifs": "objectifs et difficulté", "personnages": "personnages", "monde": "monde"}
## Sections du rapport de conception (`usage.sections`) -> libellé.
const DESIGN_SECTION_LABELS := {"concept": "entreprise", "world": "monde", "cast": "personnages", "journey": "objectifs pédagogiques"}

var _status: Label
var _tabs: TabContainer
var _documents: GmixDocumentsPanel
var _code_field: LineEdit
var _games: VBoxContainer
var _games_load := 0  # génération du chargement de « Mes jeux » (abandon des chargements périmés)
var _lobbies: VBoxContainer
var _users: VBoxContainer
var _options: Dictionary = {}  # GET /api/v1/games/options
var _form: VBoxContainer
var _advanced: VBoxContainer  # options avancées repliables du formulaire
var _pack_select: OptionButton  # seulement s'il y a plusieurs packs (`packs[]` des options)
var _pack_index := 0
var _option_getters: Dictionary = {}  # id d'une option du pack -> Callable qui lit sa valeur
var _option_controls: Dictionary = {}  # id d'une option du pack -> contrôle de saisie
var _theme_select: OptionButton
var _theme_info: Label
var _module_checks: Array = []  # [[id, CheckBox]]
var _agent_checks: Array = []
var _tone_select: OptionButton
var _difficulty_select: OptionButton
var _events_select: OptionButton
var _weeks: SpinBox
var _products: SpinBox
var _clients: SpinBox
var _buildings: SpinBox
var _company: LineEdit
var _players_min: SpinBox
var _players_max: SpinBox
var _generate_button: Button
var _mode_row: Control  # « Mode de création » : seulement pour un pack qui se conçoit avec l'IA (usine)
var _mode_select: OptionButton  # 0 : par paramètres (défaut), 1 : conception par l'IA
var _design: VBoxContainer  # colonne du mode « Concevoir avec l'IA »
var _brief: TextEdit
var _design_button: Button
var _domain_select: OptionButton  # « Domaine » : 0 = choisi par l'IA, puis les packs du moteur factory
var _domain_ids: Array = []
var _design_state: VBoxContainer  # avancement puis résultat de la conception
var _design_fixed: VBoxContainer  # contraintes imposables à l'IA (F1) : remplies quand les options du pack arrivent
var _locks: Dictionary = {}  # clé de DesignRequest.fixed -> [CheckBox « Imposer », Callable de lecture]
var _design_players_min: SpinBox
var _design_players_max: SpinBox
var _design_started_ms := 0
var _design_game := ""  # jeu en cours de conception (suivi par GET /games/{id}/job)
var _schema: GmixWorldSchema  # schéma du monde : ses réglages rejoignent `_locks`
var _designed: Dictionary = {}  # jeu conçu (GET /games/{id}) : ses params sont la base de « Appliquer »
var _chat: VBoxContainer  # fil de la conversation de conception
var _chat_section := ""  # section en cours de régénération ; "" : conception complète ; "pack" : usine réécrite
var _chat_brief := ""  # premier message de la conversation : base des réécritures du pack
var _new_username: LineEdit
var _new_name: LineEdit
var _new_password: LineEdit
var _new_role: OptionButton
var _roles_offered: Array = []


func _ready() -> void:
	var column := Ui.vbox(Ui.screen_margin(self), 14)
	var header := Ui.hbox(column)
	var brand := TextureRect.new()
	brand.texture = load("res://assets/branding/gmix-logo.svg")
	brand.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	brand.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	brand.custom_minimum_size = Vector2(184, 82)
	brand.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(brand)
	var hello := Ui.vbox(header, 2)
	hello.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hello.add_child(Ui.label("Bonjour %s" % Api.user.get("display_name", ""), 28, Color.WHITE, true))
	var welcome := Ui.label(ROLE_NAMES.get(Api.role(), Api.role()).capitalize(), 16, Ui.MUTED, true)
	welcome.tooltip_text = "Identifiant : %s, rôle : %s" % [Api.user.get("username", ""), ROLE_NAMES.get(Api.role(), Api.role())]
	hello.add_child(welcome)
	header.add_child(Ui.button("Actualiser", _refresh))
	header.add_child(Ui.button("Diagnostic", func() -> void: navigate.emit("diagnostic")))
	header.add_child(Ui.button("Se déconnecter", func() -> void: navigate.emit("logout")))
	_status = Ui.label("", 0, Ui.ACCENT, true)
	column.add_child(_status)
	if Api.role() == "player":
		_build_player(column)
	else:
		_build_staff(column)
	_refresh()


func _message(text: String, error := false) -> void:
	_status.text = text
	_status.add_theme_color_override("font_color", Ui.ERROR if error else Ui.OK)


# --- construction ---------------------------------------------------------------------------------------


func _build_player(column: VBoxContainer) -> void:
	var box := Ui.vbox(Ui.panel(column))
	box.add_child(Ui.label("Rejoindre une partie", 22))
	var row := Ui.hbox(box)
	var code := Ui.field("Code d’accès", false, 280)
	code.max_length = 8
	row.add_child(code)
	_code_field = code
	code.text_submitted.connect(func(text: String) -> void: _join(text))
	row.add_child(Ui.button("Rejoindre", func() -> void: _join(code.text), true))
	code.grab_focus.call_deferred()
	var mine := Ui.panel(column)
	mine.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var list_box := Ui.vbox(mine)
	list_box.add_child(Ui.label("Mes parties", 22))
	_lobbies = Ui.scroll_list(list_box)


func _build_staff(column: VBoxContainer) -> void:
	var tabs := TabContainer.new()
	_tabs = tabs
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.tab_changed.connect(func(_index: int) -> void: _status.text = "")
	column.add_child(tabs)

	var form_panel := PanelContainer.new()  # onglet « Nouveau jeu » : le formulaire seul, sur toute la largeur
	form_panel.name = "Nouveau jeu"
	tabs.add_child(form_panel)
	var form_box := Ui.vbox(form_panel)
	var mode := Ui.hbox(form_box)
	_mode_row = mode
	mode.add_child(Ui.label("Mode de création", 22))
	# Deux voies de création visibles : paramètres ou brief IA.
	_mode_select = Ui.select(["Choisir les paramètres", "Concevoir avec l'IA"])
	_mode_select.custom_minimum_size.x = 320
	_mode_select.selected = 1
	_mode_select.visible = true
	_mode_select.item_selected.connect(func(_index: int) -> void: _apply_mode())
	mode.add_child(_mode_select)
	_form = Ui.scroll_list(form_box)
	_design = Ui.scroll_list(form_box)
	_build_design_panel()
	var path_hint := Ui.label("1. Créer le monde et son scénario   →   2. Relire le jeu   →   3. Créer une séance et ses équipes   →   4. Superviser et débriefer", Ui.MIN_FONT, Ui.MUTED, true)
	form_box.add_child(path_hint)
	_generate_button = Ui.button("Générer le business game", _generate, true)
	form_box.add_child(_generate_button)
	_apply_mode()

	var scenarios_tab := PanelContainer.new()
	scenarios_tab.name = "Scénarios prêts à jouer"
	tabs.add_child(scenarios_tab)
	var scenarios := Ui.scroll_list(scenarios_tab)
	_load_scenarios(scenarios)

	var games_tab := PanelContainer.new()
	games_tab.name = "Mes jeux"
	tabs.add_child(games_tab)
	var list_box := Ui.vbox(games_tab)
	var list_header := Ui.flow(list_box)  # le bouton passe sous le titre quand le panneau est étroit
	var list_title := Ui.label("Mes business games", 22)
	list_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	list_header.add_child(list_title)
	list_header.add_child(Ui.button("Importer une spec JSON", _import_spec))
	_games = Ui.scroll_list(list_box)

	var lobbies_tab := PanelContainer.new()
	lobbies_tab.name = "Mes sessions"
	tabs.add_child(lobbies_tab)
	var lobbies_box := Ui.vbox(lobbies_tab)
	_lobbies = Ui.scroll_list(lobbies_box)

	var accounts_tab := HBoxContainer.new()
	accounts_tab.name = "Comptes"
	accounts_tab.add_theme_constant_override("separation", 16)
	tabs.add_child(accounts_tab)
	var account_panel := Ui.panel(accounts_tab)
	account_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	account_panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN  # un panneau s'étire sinon à la hauteur de l'onglet
	_build_account_form(account_panel)
	var users_panel := Ui.panel(accounts_tab)
	users_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var users_box := Ui.vbox(users_panel)
	users_box.add_child(Ui.label("Comptes que vous avez créés" if Api.role() == "trainer" else "Tous les comptes", 22))
	_users = Ui.scroll_list(users_box)
	if Api.role() == "admin":
		var ai_tab := PanelContainer.new()
		ai_tab.name = "IA"
		tabs.add_child(ai_tab)
		ai_tab.add_child(GmixAISettings.new())


## Pack choisi dans le formulaire (GET /games/options, `packs[]`) ; un ancien serveur sans `packs` : les clés de premier
## niveau (pack atelier, bornes dans `ranges`).
func _current_pack() -> Dictionary:
	var packs: Array = _options.get("packs", [])
	if packs.is_empty():
		return _options.duplicate().merged({"id": "atelier", "limits": _options.get("ranges", {}), "params": []})
	return packs[clampi(_pack_index, 0, packs.size() - 1)]


## Paramètres proposés par l'API pour le pack choisi (ai/simulation.yaml ou ai/packs/<id>.yaml) : secteur, modules,
## agents, caractère, difficulté, durée, options propres au pack (lignes de production de l'usine…).
func _build_generation_form() -> void:
	var kept_company := _company.text if _company != null else ""
	Ui.clear(_form)
	var box := _form
	var pack := _current_pack()
	var packs: Array = _options.get("packs", [])
	if packs.size() > 1:  # un seul pack : rien à choisir
		_pack_select = _select(packs, "label")
		_pack_select.selected = _pack_index
		_pack_select.item_selected.connect(_choose_pack)
		_form_row(box, "Type de jeu", _pack_select)
	var about := str(pack.get("description", ""))
	if not about.is_empty() and packs.size() > 1:
		box.add_child(Ui.label(about, 16, Ui.MUTED, true))
	_theme_select = _select(pack["themes"], "label")
	_theme_select.item_selected.connect(func(_index: int) -> void: _show_theme())
	_form_row(box, "Secteur", _theme_select)
	_theme_info = Ui.label("", 16, Ui.MUTED, true)
	box.add_child(_theme_info)
	_show_theme()
	var advanced_open := _advanced != null and _advanced.visible
	var toggle := Ui.button("Options avancées", func() -> void: _advanced.visible = not _advanced.visible)
	box.add_child(toggle)  # en haut du formulaire : visible sans défiler
	box.add_child(Ui.label("Modules joués", 0, Color.WHITE, true))
	_module_checks = _checks(box, pack["modules"])
	_advanced = Ui.vbox(box)
	_advanced.visible = advanced_open
	box = _advanced
	_agent_checks = []
	if not (pack["extra_agents"] as Array).is_empty():
		box.add_child(Ui.label("Agents en plus des responsables de module", 0, Color.WHITE, true))
		_agent_checks = _checks(box, pack["extra_agents"])
	_tone_select = _select(pack["tones"], "label")
	_tone_select.selected = 1 if pack["tones"].size() > 1 else 0
	_form_row(box, "Caractère des agents", _tone_select)
	_difficulty_select = _select(pack["difficulties"], "label")
	_difficulty_select.selected = 1 if pack["difficulties"].size() > 1 else 0
	_form_row(box, "Difficulté", _difficulty_select)
	_events_select = _select(pack["events"], "label")
	_events_select.selected = 1 if pack["events"].size() > 1 else 0
	_form_row(box, "Aléas", _events_select)
	var limits: Dictionary = pack["limits"]  # [min, max, défaut], le même format que `ranges`
	_weeks = _spin(limits["weeks"][0], limits["weeks"][1], limits["weeks"][2], 1)
	_form_row(box, "Semaines", _weeks, false)
	_products = _spin(limits["products"][0], limits["products"][1], limits["products"][2], 1)
	if limits["products"][1] > limits["products"][0]:  # un pack à produit unique n'en demande pas le nombre
		_form_row(box, "Produits", _products, false)
	_clients = _spin(limits.get("clients", [1, 1, 1])[0], limits.get("clients", [1, 1, 1])[1], limits.get("clients", [1, 1, 1])[2], 1)
	if _clients.max_value > _clients.min_value:  # absent ou fixe : champ masqué, rien envoyé
		_form_row(box, "Clients", _clients, false)
	_buildings = _spin(limits.get("buildings", [1, 1, 1])[0], limits.get("buildings", [1, 1, 1])[1], limits.get("buildings", [1, 1, 1])[2], 1)
	if _buildings.max_value > _buildings.min_value:
		_form_row(box, "Bâtiments", _buildings, false)
	_option_getters = {}
	_option_controls = {}
	for option: Dictionary in pack.get("params", []):
		_build_option(box, option)
	_company = Ui.field("tirée au hasard si vide")
	_company.max_length = 40
	_company.text = kept_company
	_form_row(box, "Nom de l'entreprise", _company)
	var players := HBoxContainer.new()
	_players_min = _spin(1, 60, 2, 1)
	_players_max = _spin(1, 60, 6, 1)
	players.add_child(_players_min)
	players.add_child(Ui.label(" à "))
	players.add_child(_players_max)
	_form_row(box, "Joueurs", players, false)
	_apply_mode()


## Option d'un pack (format ActionField : entier borné ou choix) ; sa valeur se lit par `_option_getters[id]`.
func _build_option(box: Node, option: Dictionary) -> void:
	var control: Control
	if option["type"] == "int" and option.get("min") == 0 and option.get("max") == 1:
		var toggle := CheckButton.new()
		toggle.text = "Activer"
		toggle.button_pressed = int(option.get("default", 0)) == 1
		_option_getters[option["id"]] = func() -> Variant: return 1 if toggle.button_pressed else 0
		control = toggle
	elif option["type"] == "int":
		var spin := _spin(option["min"], option["max"], option["default"] if option.get("default") != null else option["min"], option["step"] if option.get("step") != null else 1)
		_option_getters[option["id"]] = func() -> Variant: return int(spin.value)
		control = spin
	else:
		var choices: Array = option.get("options", [])
		var select := _select(choices, "label")
		_option_getters[option["id"]] = func() -> Variant: return choices[select.selected]["id"]
		control = select
	_option_controls[option["id"]] = control
	_form_row(box, str(option["label"]), control, option["type"] != "int")


func _choose_pack(index: int) -> void:
	_pack_index = index
	_build_generation_form.call_deferred()  # le formulaire se reconstruit : pas pendant le signal de la liste qui le porte


## Liste de choix : libellé = item[key] ; l'infobulle reprend la description de l'API.
func _select(items: Array, key: String) -> OptionButton:
	var labels := []
	for item: Dictionary in items:
		labels.append(item[key])
	var select := Ui.select(labels)
	for i in items.size():
		select.set_item_tooltip(i, items[i].get("description", items[i].get("detail", "")))
	return select


## Cases à cocher sur deux colonnes, toutes cochées au départ ; renvoie [[id, CheckBox]]. Le texte passe à la ligne :
## un titre long ne pousse pas le formulaire hors de l'écran.
func _checks(parent: Node, items: Array) -> Array:
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 12)
	parent.add_child(grid)
	var checks := []
	for item: Dictionary in items:
		var check := CheckBox.new()
		check.text = item["title"]
		check.tooltip_text = item["description"]
		check.button_pressed = true
		check.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		check.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(check)
		checks.append([item["id"], check])
	return checks


func _show_theme() -> void:
	var sector: Dictionary = _current_pack()["themes"][_theme_select.selected]
	_theme_info.text = "%s Produits : %s." % [sector["description"], ", ".join(sector["products"])]


func _build_account_form(panel: PanelContainer) -> void:
	var box := Ui.vbox(panel)
	box.add_child(Ui.label("Créer un compte", 22))
	_new_username = Ui.field("lettres, chiffres, . _ -")
	_account_row(box, "Identifiant", _new_username)
	_new_name = Ui.field("Prénom Nom")
	_account_row(box, "Nom affiché", _new_name)
	_new_password = Ui.field("mot de passe")
	_account_row(box, "Mot de passe provisoire", _new_password)
	_roles_offered = [["player", "Joueur"]]
	if Api.role() == "admin":
		_roles_offered += [["trainer", "Formateur"], ["admin", "Administrateur"]]
	_new_role = Ui.select(_roles_offered.map(func(role: Array) -> String: return role[1]))
	_account_row(box, "Rôle", _new_role)
	box.add_child(Ui.button("Créer le compte", _create_account, true))


func _account_row(parent: Node, caption: String, control: Control) -> void:
	var row := Ui.vbox(parent, 4)
	row.add_child(Ui.label(caption, 16, Ui.MUTED))
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)


## Ligne « légende + champ » ; la légende garde une largeur fixe et passe à la ligne si elle est longue.
## `expand` : le champ prend toute la largeur (faux pour les nombres).
func _form_row(parent: Node, caption: String, control: Control, expand := true) -> void:
	var row := Ui.hbox(parent)
	var title := Ui.label(caption, 0, Color.WHITE, true)
	title.size_flags_horizontal = Control.SIZE_FILL
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	title.custom_minimum_size.x = 190
	row.add_child(title)
	if control is OptionButton:  # sur un onglet pleine largeur, une liste de 1000 px déborde de la marge à l'ouverture
		control.custom_minimum_size.x = 420
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL if expand and not control is OptionButton else Control.SIZE_SHRINK_BEGIN
	control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(control)


func _spin(low: float, high: float, value: float, step: float) -> SpinBox:
	var spin := SpinBox.new()
	spin.min_value = low
	spin.max_value = high
	spin.step = step
	spin.value = value
	spin.custom_minimum_size.x = 110
	return spin


# --- conception par l'IA (pack usine) ---------------------------------------------------------------------


## L'écran ne propose que la conception par l'IA (usine) ; l'index 0 (paramètres) ne sert qu'aux contrôles automatiques.
func _apply_mode() -> void:
	var designing := _mode_select.selected == 1
	_form.get_parent().visible = not designing
	_generate_button.visible = not designing
	_design.get_parent().visible = designing
	_chat_reset()  # changer de mode (contrôles automatiques) repart d'un nouveau jeu


func _build_design_panel() -> void:
	_design.add_child(Ui.label("Conversation avec l'IA", 0, Color.WHITE))
	_chat = Ui.vbox(_design, 6)
	_brief = TextEdit.new()
	_brief.placeholder_text = "Décrivez l'usine, ses difficultés, ce que vos joueurs doivent apprendre. Ensuite, demandez des changements : « passe à 2 bâtiments », « des personnages plus exigeants »…"
	_brief.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_brief.custom_minimum_size.y = 80
	_brief.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_design.add_child(_brief)
	_domain_select = OptionButton.new()
	_domain_select.add_item("Choisi par l'IA d'après votre demande")
	_form_row(_design, "Domaine", _domain_select, false)
	_domain_select.get_parent().visible = false  # page réduite au brief et à la maquette : l'IA choisit le domaine
	var row := Ui.flow(_design)
	_design_button = Ui.button("Concevoir avec l'IA", _design_start, true, "play")
	row.add_child(_design_button)
	row.add_child(Ui.button("Utiliser l'exemple", func() -> void: _brief.text = DESIGN_EXAMPLE))
	row.add_child(Ui.button("Nouvelle conversation", _chat_reset))
	_design_state = Ui.vbox(_design, 8)
	# Contraintes, réglages du schéma et documents masqués (valeurs par défaut envoyées) : l'IA décide de tout.
	_design_fixed = Ui.vbox(_design, 8)
	_design_fixed.visible = false
	_schema = GmixWorldSchema.new()
	_schema.show_settings = false
	_design.add_child(_schema)
	_documents = GmixDocumentsPanel.new()
	_documents.visible = false
	_design.add_child(_documents)


## F1 : ce que le formateur impose à l'IA (`fixed`) ; une valeur non cochée est laissée au modèle. Les joueurs partent toujours.
func _build_fixed_form() -> void:
	Ui.clear(_design_fixed)
	_locks = {}
	_domain_select.clear()
	_domain_select.add_item("Choisi par l'IA d'après votre demande")
	_domain_ids = []
	for entry: Dictionary in _options.get("packs", []):
		if str(entry.get("engine", "factory")) == "factory":  # `engine` supposé dans les options ; absent : proposé
			_domain_ids.append(str(entry["id"]))
			_domain_select.add_item(str(entry.get("label", entry["id"])))
	var found: Array = (_options.get("packs", []) as Array).filter(func(entry: Dictionary) -> bool: return entry["id"] == "usine")
	if found.is_empty():
		return
	var pack: Dictionary = found[0]
	var limits: Dictionary = pack["limits"]
	var theme := _select(pack["themes"], "label")
	_lock_choice(_design_fixed, "Secteur", "theme", theme, pack["themes"])
	var weeks := _spin(limits["weeks"][0], limits["weeks"][1], limits["weeks"][2], 1)
	_lock_row(_design_fixed, "Durée (semaines)", "weeks", weeks, func() -> Variant: return int(weeks.value), func(v: Variant) -> void: weeks.set_value_no_signal(float(v)))
	var level := _select(pack["difficulties"], "label")
	level.selected = 1 if pack["difficulties"].size() > 1 else 0
	_lock_choice(_design_fixed, "Niveau", "difficulty", level, pack["difficulties"])
	var players := HBoxContainer.new()
	_design_players_min = _spin(1, 60, 2, 1)
	_design_players_max = _spin(1, 60, 6, 1)
	players.add_child(_design_players_min)
	players.add_child(Ui.label(" à "))
	players.add_child(_design_players_max)
	_form_row(_design_fixed, "Joueurs", players, false)
	var more := VBoxContainer.new()
	more.add_theme_constant_override("separation", 8)
	more.visible = false
	_design_fixed.add_child(Ui.button("Options avancées", func() -> void: more.visible = not more.visible))
	_design_fixed.add_child(more)
	var events := _select(pack["events"], "label")
	events.selected = 1 if pack["events"].size() > 1 else 0
	_lock_choice(more, "Aléas", "events", events, pack["events"])
	if limits["products"][1] > limits["products"][0]:
		var products := _spin(limits["products"][0], limits["products"][1], limits["products"][2], 1)
		_lock_row(more, "Produits", "products", products, func() -> Variant: return int(products.value), func(v: Variant) -> void: products.set_value_no_signal(float(v)))
	var company := Ui.field("nom de l'entreprise")
	company.max_length = 40
	_lock_row(more, "Nom de l'entreprise", "company_name", company, func() -> Variant: return company.text.strip_edges(), func(v: Variant) -> void: company.text = "" if v == null else str(v))
	if not (pack.get("world", {}).get("blocks", []) as Array).is_empty():
		_schema.setup(pack)
		_locks.merge(_schema.locks)


## Rangée « légende, champ, Imposer » ; la valeur partira dans `fixed` si la case est cochée. Modifier le champ coche
## « Imposer » ; `setter` le préremplit (valeurs de l'IA) sans le cocher.
func _lock_row(parent: Node, caption: String, key: String, control: Control, getter: Callable, setter: Callable) -> void:
	var check := CheckBox.new()
	check.text = "Imposer"
	check.name = "Lock_%s" % key
	_form_row(parent, caption, control, not control is SpinBox)
	parent.get_child(parent.get_child_count() - 1).add_child(check)  # la rangée que _form_row vient d'ajouter
	var touched := func(_value: Variant = null) -> void: check.button_pressed = true
	if control is OptionButton:
		(control as OptionButton).item_selected.connect(touched)
	elif control is SpinBox:
		(control as SpinBox).value_changed.connect(touched)
	elif control is LineEdit:
		(control as LineEdit).text_changed.connect(touched)
	_locks[key] = [check, getter, setter]


## `_lock_row` d'une liste de choix du pack ({id, label}) : la valeur est l'id du choix.
func _lock_choice(parent: Node, caption: String, key: String, control: OptionButton, items: Array) -> void:
	var ids: Array = items.map(func(item: Dictionary) -> String: return item["id"])
	_lock_row(parent, caption, key, control, func() -> Variant: return ids[control.selected], func(v: Variant) -> void: control.select(maxi(ids.find(v), 0)))


## `brief` et `said` : réécriture du pack depuis la conversation (brief complet envoyé, message affiché).
func _design_start(brief := "", said := "") -> void:
	if brief.is_empty() and not _designed.is_empty():  # jeu déjà conçu dans cette conversation : consigne
		await _design_iterate(_brief.text.strip_edges())
		return
	var text := brief if not brief.is_empty() else _brief.text.strip_edges()
	if text.length() < 20:
		_message("Votre brief est un peu court : décrivez l'usine en une ou deux phrases (20 caractères au moins).", true)
		return
	var fixed := {}
	for key: String in _locks:
		var value: Variant = (_locks[key][1] as Callable).call()
		if (_locks[key][0] as CheckBox).button_pressed and not str(value).is_empty():
			fixed[key] = value
	var domain := "" if _domain_select.selected < 1 else str(_domain_ids[_domain_select.selected - 1])
	if not domain.is_empty() and domain != "usine":
		fixed = {}  # les champs du formulaire sont ceux du pack usine
	var body := {"pack": domain if not domain.is_empty() else "usine", "brief": text, "fixed": fixed}
	if not domain.is_empty():
		body["domain"] = domain
	if _design_players_min != null:
		if _design_players_min.value > _design_players_max.value:
			_message("Le nombre minimal de joueurs dépasse le maximum.", true)
			return
		body["players_min"] = int(_design_players_min.value)
		body["players_max"] = int(_design_players_max.value)
	var doc_ids := _documents.ingested_ids()
	if not doc_ids.is_empty():
		body["document_ids"] = doc_ids  # 5 au plus ; lus par l'IA en T9, jamais source d'une valeur
	_design_button.disabled = true
	_design_started_ms = Time.get_ticks_msec()
	var res: Dictionary = await Api.post_json("/api/v1/games/designs", body)
	if not res["ok"]:
		_design_button.disabled = false
		_message(res["error"], true)  # 409 : une conception est déjà en cours ; 422 : pack non couvert
		return
	_message("", true)
	_design_game = str(res["data"]["game_id"])
	_chat_section = "pack" if not said.is_empty() else ""
	if said.is_empty():
		_chat_brief = text
		_chat_say(true, text)
	_brief.text = ""
	await _design_follow()


## Consigne d'un message suivant : régénère la section qu'il vise sur le jeu de la conversation.
func _design_iterate(text: String) -> void:
	if text.is_empty():
		return
	var section := _chat_section_for(text)
	_chat_say(true, text)
	_brief.text = ""
	if section == "pack":  # produits, machines, secteur : l'usine entière est réécrite, nouveau jeu
		await _design_start(("%s\nChangement demandé : %s" % [_chat_brief, text]).left(2000), text)
		return
	_design_button.disabled = true
	_design_started_ms = Time.get_ticks_msec()
	var res: Dictionary = await Api.post_json("/api/v1/games/%s/design/regenerate" % str(_designed["id"]), {"section": section, "note": text.left(300)})
	if not res["ok"]:
		_design_button.disabled = false
		_chat_say(false, "Je n'ai pas pu lancer ce changement : %s" % res["error"])  # 409 : conception en cours ou partie lancée
		return
	_design_game = str(_designed["id"])
	_chat_section = section
	await _design_follow()


func _chat_section_for(text: String) -> String:
	var lower := text.to_lower() + " "
	for entry: Array in CHAT_SECTIONS:
		if (entry[1] as Array).any(func(word: String) -> bool: return lower.contains(word)):
			return entry[0]
	return "entreprise"


func _chat_say(mine: bool, text: String) -> void:
	var bubble := Ui.vbox(Ui.panel(_chat), 2)
	bubble.add_child(Ui.label("Vous" if mine else "IA", 15, Color.WHITE if mine else Ui.ACCENT))
	bubble.add_child(Ui.label(text, 0, Color.WHITE, true))


func _chat_reset() -> void:
	if _chat == null:
		return
	Ui.clear(_chat)
	Ui.clear(_design_state)
	_designed = {}
	_design_game = ""
	_chat_section = ""
	_chat_brief = ""
	if _schema != null:
		_schema.show_spec({})  # maquette du pack, sans jeu conçu


## Réponse de l'IA dans le fil : ce qui a été fait, le jeu obtenu, ce qui a été complété par les règles de base.
func _chat_reply(game: Dictionary, usage: Dictionary) -> String:
	var spec: Dictionary = game["spec"] if game.get("spec") is Dictionary else {}
	var meta: Dictionary = spec.get("meta", {})
	var params: Dictionary = spec.get("params", {})
	var lines: Array[String] = []
	lines.append(("C'est fait : j'ai refait la partie « %s » selon votre demande." % CHAT_SECTION_LABELS[_chat_section]) if not _chat_section.is_empty() else "Voici votre usine.")
	lines.append("%s · %s, %s semaines." % [str(game.get("title", "")), str(meta.get("difficulty_label", params.get("difficulty", ""))), str(int(params.get("weeks", 0)))])
	var products: Array = (spec.get("products", []) as Array).map(func(p: Dictionary) -> String: return str(p["name"]))
	if not products.is_empty():
		lines.append("Produits : %s." % ", ".join(products))
	var buildings: Array = (spec.get("world", {}) as Dictionary).get("buildings", [])
	lines.append("%d bâtiment%s, ambiance %s." % [maxi(buildings.size(), 1), "s" if buildings.size() > 1 else "", str(params.get("ambiance", "par défaut")).replace("_", " ")])
	var sections: Dictionary = usage.get("sections", {}) if usage.get("sections") is Dictionary else {}
	var fallback: Array = sections.keys().filter(func(key: String) -> bool: return sections[key] == "repli" and key != "domain")
	if not fallback.is_empty():
		lines.append("Complété par les règles de base : %s." % ", ".join(fallback.map(func(key: String) -> String: return DESIGN_SECTION_LABELS.get(key, key))))
	var unmet := _list_text(usage.get("unmet"))
	if not unmet.is_empty():
		lines.append("Pas simulé : %s" % unmet)
	var review: Dictionary = game["review"] if game.get("review") is Dictionary else {}
	var models: Array = (review.get("world_assets", []) as Array).map(func(a: Dictionary) -> String:
		return "%s (%s)" % [a.get("name", ""), {"polyhaven": "modèle Poly Haven", "shapes": "volumes simples"}.get(a.get("source"), "sans modèle")])
	if not models.is_empty():
		lines.append("Modèles 3D : %s." % ", ".join(models))
	lines.append("La maquette 3D est à jour. Demandez un autre changement, ou « Relire et publier ».")
	return "\n".join(lines)


## Interroge le job toutes les 2 s jusqu'à son terme, puis charge le jeu conçu.
func _design_follow() -> void:
	while is_inside_tree():
		var res: Dictionary = await Api.get_json("/api/v1/games/%s/job" % _design_game)
		if not res["ok"]:
			_message("Suivi de la conception impossible : %s" % res["error"], true)
			break
		var job: Dictionary = res["data"]
		if job["status"] == "succeeded":
			var game: Dictionary = await Api.get_json("/api/v1/games/%s" % _design_game)
			_design_show(job, game["data"] if game["ok"] else {})
			await _load_games()
			break
		_design_show(job)
		if job["status"] == "failed":
			break
		await get_tree().create_timer(DESIGN_POLL_S).timeout
	_design_button.disabled = false


func _list_text(value: Variant) -> String:
	if value is Array:
		return "; ".join((value as Array).map(func(item: Variant) -> String: return str(item)))
	return "" if value == null else str(value)


## Valeurs du jeu conçu dans les champs et le schéma ; les cases « Imposer » ne bougent pas.
func _prefill(game: Dictionary) -> void:
	_designed = game
	var spec: Dictionary = game["spec"] if game.get("spec") is Dictionary else {}
	var params: Dictionary = spec.get("params", {})
	for key: String in _locks:
		if params.has(key) and params[key] != null:
			(_locks[key][2] as Callable).call(params[key])
	if _design_players_min != null:
		_design_players_min.set_value_no_signal(float(params.get("players_min", _design_players_min.value)))
		_design_players_max.set_value_no_signal(float(params.get("players_max", _design_players_max.value)))
	_schema.show_spec(spec)
	_schema.show_world_assets(game["review"].get("world_assets", []) if game.get("review") is Dictionary else [])


## PUT /games/{id}/params : les params du jeu conçu, remplacés par les valeurs des champs et du schéma (même graine).
func _apply_changes() -> void:
	var spec: Dictionary = _designed["spec"] if _designed.get("spec") is Dictionary else {}
	if spec.is_empty():
		return
	var params: Dictionary = (spec["params"] as Dictionary).duplicate(true)
	for key: String in _locks:
		params[key] = (_locks[key][1] as Callable).call()
	if str(params.get("company_name", "")).is_empty():
		params.erase("company_name")  # vide : nom tiré au hasard
	if params.get("buildings") != spec["params"].get("buildings"):
		params["world_plan"] = []  # plan de l'IA pour l'ancien nombre de bâtiments : celui du pack le remplace
	params["players_min"] = int(_design_players_min.value)
	params["players_max"] = int(_design_players_max.value)
	var res: Dictionary = await Api.put_json("/api/v1/games/%s/params" % _designed["id"], params)
	if not res["ok"]:
		_message(res["error"], true)
		return
	_prefill(res["data"])
	_message("Modifications appliquées · %s · Brouillon" % res["data"]["title"], false)
	await _load_games()


## Avancement (étapes + barre), résultat ou échec d'une conception, d'après le job de l'API (et le jeu s'il est prêt).
func _design_show(job: Dictionary, game: Dictionary = {}) -> void:
	Ui.clear(_design_state)
	var state := _design_state
	var status := str(job.get("status", "queued"))
	var usage: Dictionary = job["usage"].get("design", {}) if job.get("usage") is Dictionary and job["usage"].get("design") is Dictionary else {}
	if status == "failed":
		state.add_child(Ui.label("La conception n'a pas abouti", 22, Ui.ERROR))
		var why := str(job.get("error", ""))
		if job.get("stage") == "interrupted":
			why = "La conception a été interrompue (le service a redémarré). " + why
		state.add_child(Ui.label(why.strip_edges(), 0, Color.WHITE, true))
		_chat_say(false, "Je n'ai pas réussi. %s" % why.strip_edges())
		return
	if status == "succeeded":
		state.add_child(Ui.label("Votre usine est conçue", 22, Ui.OK))
		state.add_child(Ui.label(str(game.get("title", "")), 0, Color.WHITE, true))
		var fallback := bool(usage.get("fallback", false))
		var unmet := _list_text(usage.get("unmet"))
		var reasons := _list_text(usage.get("reasons"))
		if fallback:
			var cause := " Raisons : %s." % reasons if not reasons.is_empty() else ""
			state.add_child(Ui.label("L'IA n'a pas pu tenir tout votre brief : le scénario a été complété par des règles de base, relisez-le avec attention.%s" % cause, 0, Ui.WARN, true))
		if not unmet.is_empty():
			state.add_child(Ui.label("Attentes de votre brief non satisfaites : %s." % unmet, 0, Ui.WARN, true))
		var buttons := Ui.flow(state)
		if not game.is_empty():
			_prefill(game)
			_chat_say(false, _chat_reply(game, usage))
			buttons.add_child(Ui.button("Appliquer mes modifications", _apply_changes, false, "refresh"))
			buttons.add_child(Ui.button("Relire et publier", func() -> void: _open_review(_designed), true, "play"))
		return
	var current := -1
	if status == "running":
		current = maxi(DESIGN_STAGES.map(func(stage: Array) -> String: return stage[0]).find(str(job.get("stage", ""))), 0)
	var seconds := (Time.get_ticks_msec() - _design_started_ms) / 1000 if _design_started_ms > 0 else 0
	state.add_child(Ui.label("Conception en cours (%d %%) · %s" % [int(job.get("progress", 0)), GmixDraftScreen.elapsed(seconds)], 22, Ui.ACCENT, true))
	var bar := ProgressBar.new()
	bar.max_value = 100
	bar.value = float(job.get("progress", 0))
	bar.show_percentage = false
	bar.custom_minimum_size.y = 16
	state.add_child(bar)
	for i in DESIGN_STAGES.size():
		var color := Ui.OK if i < current else (Ui.ACCENT if i == current else Ui.MUTED)
		state.add_child(Ui.label("%s  %s%s" % ["●" if i <= current else "○", DESIGN_STAGES[i][1], " (en cours)" if i == current else ""], 0, color, true))
	if status == "queued":
		state.add_child(Ui.label("Votre demande attend son tour : le service de conception ne l'a pas encore prise en charge. S'il ne démarre pas, il n'est sans doute pas lancé (worker « generation »).", 0, Ui.WARN, true))


# --- données ------------------------------------------------------------------------------------------


func _refresh() -> void:
	if Api.role() != "player":
		if _options.is_empty():
			await _load_options()
		await _load_games()
		await _load_users()
	await _load_lobbies()


func _load_options() -> void:
	var res: Dictionary = await Api.get_json("/api/v1/games/options")
	if not res["ok"]:
		_message(res["error"], true)
		return
	_options = res["data"]
	_build_generation_form()
	_build_fixed_form()


func _load_games() -> void:
	var res: Dictionary = await Api.get_json("/api/v1/games")
	if not res["ok"]:
		_message(res["error"], true)
		return
	_games_load += 1
	var ticket := _games_load
	Ui.clear(_games)
	if res["data"].is_empty():
		Ui.empty_state(_games, "Aucun business game", "Créer mon premier jeu", func() -> void: _tabs.current_tab = 0, "plus")
	for game: Dictionary in res["data"]:
		# Une carte : titre, état distinct et actions, avec retour à la ligne dans les titres longs.
		var card := Ui.panel(_games)
		card.set_meta("game_title", str(game["title"]))
		card.set_meta("game_id", str(game["id"]))
		var row := Ui.vbox(card, 8)
		var status: String = game["status"]
		var color := Ui.OK if status == "ready" else (Ui.ERROR if status == "failed" else Ui.WARN)
		var progress := ""
		if status == "generating":  # F2 : avancement du job dans la liste
			var job: Dictionary = await Api.get_json("/api/v1/games/%s/job" % game["id"])
			if ticket != _games_load or not is_inside_tree():
				return  # un chargement plus récent a reconstruit la liste
			if job["ok"]:
				progress = " (%d %%)" % int(job["data"].get("progress", 0))
		var heading := Ui.hbox(row)
		heading.add_child(Ui.label(str(game["title"]), 20, Color.WHITE, true))
		heading.add_child(Ui.badge("%s%s" % [GAME_STATUS.get(status, status), progress], color))
		var buttons := Ui.flow(row)
		buttons.add_child(Ui.button("Relire", func() -> void: _show_game(str(game["id"]))))
		if status == "ready":
			buttons.add_child(Ui.button("Lancer une session", func() -> void: _ask_lobby_name(game), true, "play"))
		elif status == "draft":
			buttons.add_child(Ui.button("Publier", func() -> void: _publish(str(game["id"]))))


func _load_lobbies() -> void:
	var res: Dictionary = await Api.get_json("/api/v1/lobbies")
	if not res["ok"]:
		_message(res["error"], true)
		return
	Ui.clear(_lobbies)
	var group_count := 0
	if Api.role() != "player":  # groupes d'équipes du formateur, avant ses sessions seules
		var groups: Dictionary = await Api.get_json("/api/v1/groups")
		for group: Dictionary in groups["data"] if groups["ok"] else []:
			group_count += 1
			var group_row := Ui.hbox(Ui.panel(_lobbies))
			var group_text := "Groupe  ·  %s" % group["name"]
			if group.get("join_code"):
				group_text += "  ·  code [%s]" % group["join_code"]
			group_row.add_child(Ui.label(group_text, 0, Ui.ACCENT, true))
			var open_group := Ui.button("Ouvrir le groupe", func() -> void: _open_group(str(group["id"])))
			open_group.name = "OpenGroupButton"
			group_row.add_child(open_group)
	if res["data"].is_empty() and group_count == 0:
		if Api.role() == "player":
			Ui.empty_state(_lobbies, "Aucune partie", "Saisir un code", func() -> void: _code_field.grab_focus(), "play")
		else:
			Ui.empty_state(_lobbies, "Aucune session", "Voir mes jeux", func() -> void: _tabs.current_tab = 1, "play")
	for lobby: Dictionary in res["data"]:
		var row := Ui.hbox(Ui.panel(_lobbies))
		var text := "%s  ·  %s  ·  %s" % [lobby["name"], lobby.get("game_title", ""), LOBBY_STATUS.get(lobby["status"], lobby["status"])]
		if lobby.get("join_code") and lobby["status"] != "closed":  # un code ne sert plus une fois la partie terminée
			text += "  ·  code [%s]" % lobby["join_code"]
		row.add_child(Ui.label(text, 0, Color.WHITE, true))
		row.add_child(Ui.button("Ouvrir", func() -> void: _open_lobby(str(lobby["id"]))))


func _load_users() -> void:
	var res: Dictionary = await Api.get_json("/api/v1/users")
	if not res["ok"]:
		return
	Ui.clear(_users)
	for user: Dictionary in res["data"]:
		var pending := "  (mot de passe provisoire)" if user["must_change_password"] else ""
		var text := "%s  ·  %s  ·  %s%s" % [user["display_name"], user["username"], ROLE_NAMES.get(user["role"], user["role"]), pending]
		_users.add_child(Ui.label(text, 0, Color.WHITE, true))


# --- actions -------------------------------------------------------------------------------------------


func _join(code: String) -> void:
	if code.strip_edges().is_empty():
		_message("Saisissez le code donné par le formateur", true)
		return
	# Code de groupe d'abord (choix de l'équipe) ; 404 : ce n'est pas un groupe, repli sur le code d'une session seule.
	# Les codes de groupe et de session sont tirés séparément : un code peut exister des deux côtés (rare), le groupe l'emporte.
	var group: Dictionary = await Api.post_json("/api/v1/groups/join", {"code": code.strip_edges()})
	if group["ok"]:
		_open_group(str(group["data"]["id"]), code.strip_edges().to_upper())
		return
	if group["status"] != 404:
		_message(group["error"], true)
		return
	var res: Dictionary = await Api.post_json("/api/v1/lobbies/join", {"code": code.strip_edges()})
	if not res["ok"]:
		_message(res["error"], true)
		return
	Session.open(res["data"])
	navigate.emit("lobby")


func _open_group(group_id: String, code := "") -> void:
	GmixGroupScreen.current_id = group_id
	GmixGroupScreen.join_code = code
	navigate.emit("group")


func _open_lobby(lobby_id: String) -> void:
	var res: Dictionary = await Api.get_json("/api/v1/lobbies/%s" % lobby_id)
	if not res["ok"]:
		_message(res["error"], true)
		return
	Session.open(res["data"])
	navigate.emit("lobby")


func _publish(game_id: String) -> void:
	var res: Dictionary = await Api.post_json("/api/v1/games/%s/publish" % game_id, {})
	if not res["ok"]:
		_message(res["error"], true)  # 409 : message + raisons
		return
	_message("Jeu publié", false)
	await _load_games()


func _load_scenarios(host: VBoxContainer) -> void:
	host.add_child(Ui.label("Démarrer avec un scénario jouable", 24, Ui.ACCENT))
	host.add_child(Ui.label("Le monde, les missions, les pannes et le calendrier sont liés. Créez le jeu, relisez-le dans Mes jeux, puis créez une séance et ses équipes.", 0, Ui.MUTED, true))
	var res: Dictionary = await Api.get_json("/api/v1/scenario-templates")
	if not is_instance_valid(host):
		return
	if not res["ok"]:
		host.add_child(Ui.label("Scénarios indisponibles : %s" % res["error"], 0, Ui.WARN, true))
		return
	for template: Dictionary in res["data"]:
		var box := Ui.vbox(Ui.panel(host), 8)
		box.add_child(Ui.label(str(template["title"]), 22, Ui.ACCENT, true))
		box.add_child(Ui.label(str(template["description"]), 0, Ui.TEXT, true))
		box.add_child(Ui.label("Mode guidé, quatre décisions et bilan" if template["mode"] == "guided" else "%s semaines · %d objectifs pédagogiques" % [GameText.number(template.get("weeks")), (template.get("objectives", []) as Array).size()], 0, Ui.MUTED, true))
		var create := Ui.button("Créer ce monde et son scénario", func() -> void: pass, true)
		create.pressed.connect(func() -> void:
			create.disabled = true
			var result: Dictionary = await Api.post_json("/api/v1/scenario-templates/%s/games" % template["id"])
			if not is_instance_valid(create):
				return
			create.disabled = false
			if not result["ok"]:
				_message(result["error"], true)
				return
			_message("Jeu créé : %s. Créez maintenant une séance depuis Mes jeux." % result["data"]["title"])
			await _load_games()
			_tabs.current_tab = 2
		)
		box.add_child(create)


func _generate() -> void:
	if _options.is_empty():
		_message("Paramètres indisponibles : vérifiez la connexion au serveur.", true)
		return
	var modules := _checked(_module_checks)
	if modules.is_empty():
		_message("Cochez au moins un module.", true)
		return
	var pack := _current_pack()
	var body := {
		"pack": pack["id"],
		"theme": pack["themes"][_theme_select.selected]["id"],
		"modules": modules,
		"extra_agents": _checked(_agent_checks),
		"agent_tone": pack["tones"][_tone_select.selected]["id"],
		"difficulty": pack["difficulties"][_difficulty_select.selected]["id"],
		"events": pack["events"][_events_select.selected]["id"],
		"weeks": int(_weeks.value),
		"products": int(_products.value),
		"players_min": int(_players_min.value),
		"players_max": int(_players_max.value),
	}
	if _clients.max_value > _clients.min_value:
		body["clients"] = int(_clients.value)
	if _buildings.max_value > _buildings.min_value:
		body["buildings"] = int(_buildings.value)
	if not _option_getters.is_empty():
		var chosen := {}
		for option_id: String in _option_getters:
			chosen[option_id] = (_option_getters[option_id] as Callable).call()
		body["options"] = chosen
	var company := _company.text.strip_edges()
	if not company.is_empty():
		body["company_name"] = company
	_generate_button.disabled = true
	var forced: bool = pack.get("audit") == "a_signer" and Api.role() == "admin"  # pack non audité : l'administrateur passe avec force (audité)
	var res: Dictionary = await Api.post_json("/api/v1/games?force=true" if forced else "/api/v1/games", body)
	_generate_button.disabled = false
	if not res["ok"]:
		_message(res["error"], true)
		return
	var autopilot: Dictionary = res["data"]["review"].get("autopilot", {})
	_message((
		"Business game prêt : %s. Partie de référence en pilote automatique : OTIF moyen %s %%, trésorerie finale %s. Relisez-le, puis créez un lobby."
		% [res["data"]["title"], GameText.number(autopilot.get("otif_mean")), GameText.money(autopilot.get("final_cash"))]
	), false)
	await _load_games()


func _checked(checks: Array) -> Array:
	var ids := []
	for pair: Array in checks:
		if (pair[1] as CheckBox).button_pressed:
			ids.append(pair[0])
	return ids


func _show_game(game_id: String) -> void:
	var res: Dictionary = await Api.get_json("/api/v1/games/%s" % game_id)
	if not res["ok"]:
		_message(res["error"], true)
		return
	_open_review(res["data"])


## Revue F3 : le jeu en lecture ; un brouillon se publie depuis cette fenêtre.
func _open_review(game: Dictionary) -> void:
	var game_id := str(game["id"])
	if game.get("review") is Dictionary and (game["review"] as Dictionary).has("attempts"):  # conçu par l'IA : écran de brouillon
		GmixDraftScreen.current_id = game_id
		navigate.emit("draft")
		return
	var actions := {}
	if game.get("spec") is Dictionary:
		actions["Exporter la spec"] = func() -> void: _export_spec(game)
		actions["Remplacer par un fichier"] = func() -> void: _replace_spec(game_id)
	if game.get("status") == "draft":
		actions["Publier"] = func() -> void: _publish(game_id)
	Ui.show_text(self, game["title"], GameText.game_bbcode(game), actions)


func _export_spec(game: Dictionary) -> void:
	var on_path := func(path: String) -> void:
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file == null:
			_message("Écriture impossible : %s" % error_string(FileAccess.get_open_error()), true)
			return
		file.store_string(JSON.stringify(game["spec"], "  "))
		_message("Spec exportée : %s (modifiable puis réimportable)" % path, false)
	Ui.pick_json(self, true, on_path, "%s.json" % str(game["title"]).validate_filename())


func _replace_spec(game_id: String) -> void:
	Ui.pick_json(self, false, func(path: String) -> void: _send_spec(path, "/api/v1/games/%s/spec" % game_id, true))


func _import_spec() -> void:
	Ui.pick_json(self, false, func(path: String) -> void: _send_spec(path, "/api/v1/games/import", false))


func _send_spec(path: String, endpoint: String, replace: bool) -> void:
	var json := JSON.new()  # JSON.parse_string journalise une erreur du moteur sur un fichier vide ou absent
	var spec: Variant = json.data if json.parse(FileAccess.get_file_as_string(path)) == OK else null
	if not spec is Dictionary:
		_message("Fichier illisible : JSON attendu", true)
		return
	var res: Dictionary
	if replace:
		res = await Api.put_json(endpoint, spec)
	else:
		res = await Api.post_json(endpoint, spec)
	if not res["ok"]:
		_message("Spec refusée : %s" % res["error"], true)
		return
	_message("Spec enregistrée : %s (vérifiée par une partie en pilote automatique, voir « Relire »)." % res["data"]["title"], false)
	await _load_games()


func _ask_lobby_name(game: Dictionary) -> void:
	var dialog := ConfirmationDialog.new()
	dialog.title = "Lancer une session"
	dialog.ok_button_text = "Lancer"
	dialog.cancel_button_text = "Annuler"
	var box := Ui.vbox(dialog, 8)
	box.custom_minimum_size.x = 600
	box.add_child(Ui.label("Nom de la session", 0, Color.WHITE))
	var edit := Ui.field("", false, 0)
	edit.name = "SessionName"
	edit.text = "%s : groupe du %s" % [game["title"], Time.get_date_string_from_system()]
	box.add_child(edit)
	box.add_child(Ui.label("Nombre d'équipes"))
	var teams := SpinBox.new()
	teams.name = "TeamCount"
	teams.min_value = 1
	teams.max_value = 12
	teams.value = 1
	box.add_child(teams)
	box.add_child(Ui.label("Avancée des semaines", 0, Color.WHITE))
	var mode := Ui.select(["Manuelle : le formateur fait avancer", "Automatique : quand tous les joueurs sont prêts"])
	mode.set_item_tooltip(1, "Indisponible")
	mode.set_item_disabled(1, true)  # l'API n'a pas encore de mode d'avancée (étape 5)
	box.add_child(mode)
	dialog.register_text_enter(edit)
	dialog.confirmed.connect(func() -> void:
		dialog.queue_free()
		_create_lobby(game, edit.text.strip_edges(), int(teams.value)))
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered_clamped(Vector2i(760, 0), Ui.DIALOG_RATIO)
	edit.grab_focus()


func _create_lobby(game: Dictionary, lobby_name: String, teams := 1) -> void:
	if lobby_name.is_empty():
		return
	if teams > 1:
		var created: Dictionary = await Api.post_json("/api/v1/groups", {"name": lobby_name, "business_game_id": game["id"], "teams": teams})
		if not created["ok"]:
			_message(created["error"], true)
			return
		_open_group(str(created["data"]["id"]))
		return
	var res: Dictionary = await Api.post_json("/api/v1/lobbies", {"name": lobby_name, "business_game_id": game["id"]})
	if not res["ok"]:
		_message(res["error"], true)
		return
	Session.open(res["data"])
	navigate.emit("lobby")


func _create_account() -> void:
	var body := {
		"username": _new_username.text.strip_edges(),
		"display_name": _new_name.text.strip_edges(),
		"password": _new_password.text,
		"role": _roles_offered[_new_role.selected][0],
	}
	var res: Dictionary = await Api.post_json("/api/v1/users", body)
	if not res["ok"]:
		_message("Compte refusé : %s" % res["error"], true)
		return
	_message("Compte créé : %s. Transmettez l'identifiant et le mot de passe provisoire." % body["username"], false)
	_new_username.text = ""
	_new_name.text = ""
	_new_password.text = ""
	await _load_users()
