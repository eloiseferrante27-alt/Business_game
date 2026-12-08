extends Control
## Accueil après connexion. Joueur : rejoindre une partie avec son code, reprendre ses parties.
## Formateur et admin : business games (génération par paramètres, import, relecture, export), lobbies, comptes.
## L'interface masque ce que le rôle ne permet pas, mais seule l'API fait foi (docs/roles.md).

signal navigate(target: String)

const ROLE_NAMES := {"player": "joueur", "trainer": "formateur", "admin": "administrateur"}
const WELCOME := {
	"player": "Joueur : rejoignez une partie avec le code de votre formateur, ou reprenez là où vous en étiez.",
	"trainer": "Formateur : créez un business game, publiez-le, puis lancez une session pour votre groupe.",
	"admin": "Administration : vous avez accès à tous les jeux, sessions et comptes.",
}
const GAME_STATUS := {"draft": "brouillon", "generating": "conception en cours", "ready": "prêt", "failed": "échec"}
const DESIGN_EXAMPLE := "Une usine de fabrication de vélos électriques qui peine à tenir ses délais : deux lignes d'assemblage, des pannes fréquentes sur la ligne de soudure et des fournisseurs de batteries parfois en retard."
## Étapes de la conception (GET /games/{id}/job, `stage`) dans l'ordre, avec leur libellé.
const DESIGN_STAGES := [["brief", "Lecture de votre brief"], ["domaine", "Choix du domaine"], ["concept", "Idée générale du scénario"], ["simulation", "Construction de la simulation"], ["monde", "Plan du monde"], ["placement", "Placement des bâtiments"], ["personnages", "Personnages"], ["parcours", "Parcours pédagogique"], ["controle", "Vérifications"], ["done", "Jeu prêt à relire"]]
const DESIGN_POLL_S := 2.0  # l'API ne relaie pas encore generation.* par le WebSocket : interrogation
const LOBBY_STATUS :={"ready": "ouvert", "running": "en cours", "closed": "terminé", "draft": "brouillon"}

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
var _option_controls: Dictionary = {}  # id d'une option du pack -> SpinBox ou OptionButton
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
var _seed: LineEdit  # graine du monde (option avancée) : vide = tirée au hasard par l'API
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
var _new_username: LineEdit
var _new_name: LineEdit
var _new_password: LineEdit
var _new_role: OptionButton
var _roles_offered: Array = []


func _ready() -> void:
	var column := Ui.vbox(Ui.screen_margin(self), 14)
	var header := Ui.hbox(column)
	var hello := Ui.vbox(header, 2)
	hello.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hello.add_child(Ui.label("Bonjour %s" % Api.user.get("display_name", ""), 28, Color.WHITE, true))
	var welcome := Ui.label(WELCOME.get(Api.role(), ""), 0, Ui.MUTED, true)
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


# --- construction ---------------------------------------------------------------------------------------


func _build_player(column: VBoxContainer) -> void:
	var box := Ui.vbox(Ui.panel(column))
	box.add_child(Ui.label("Rejoindre une partie", 22))
	box.add_child(Ui.label("Votre formateur vous a donné un code : saisissez-le pour entrer dans la salle.", 0, Ui.MUTED, true))
	var row := Ui.hbox(box)
	var code := Ui.field("Code donné par le formateur", false, 340)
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
	column.add_child(tabs)

	var form_panel := PanelContainer.new()  # onglet « Nouveau jeu » : le formulaire seul, sur toute la largeur
	form_panel.name = "Nouveau jeu"
	tabs.add_child(form_panel)
	var form_box := Ui.vbox(form_panel)
	var mode := Ui.hbox(form_box)
	_mode_row = mode
	mode.add_child(Ui.label("Mode de création : Concevoir avec l'IA", 0, Color.WHITE))
	# shortcut: « Choisir les paramètres » retiré de l'écran ; le formulaire reste pour flow_test (qui choisit l'index 0)
	_mode_select = Ui.select(["Choisir les paramètres", "Concevoir avec l'IA"])
	_mode_select.selected = 1
	_mode_select.visible = false
	_mode_select.item_selected.connect(func(_index: int) -> void: _apply_mode())
	mode.add_child(_mode_select)
	_form = Ui.scroll_list(form_box)
	_design = Ui.scroll_list(form_box)
	_build_design_panel()
	_generate_button = Ui.button("Générer le business game", _generate, true)
	form_box.add_child(_generate_button)
	_apply_mode()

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
	lobbies_box.add_child(Ui.label("Une session réunit votre groupe autour d'un business game : lancez-la depuis un jeu prêt, puis donnez le code aux joueurs.", 0, Ui.MUTED, true))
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
	var toggle := Ui.button("Options avancées : caractère, difficulté, durée, aléas", func() -> void: _advanced.visible = not _advanced.visible)
	box.add_child(toggle)  # en haut du formulaire : visible sans défiler
	box.add_child(Ui.label("Modules joués (les autres tournent en pilote automatique)", 0, Color.WHITE, true))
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
	_seed = Ui.field("tirée au hasard si vide")
	_seed.max_length = 10
	_form_row(box, "Graine", _seed)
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
	if option["type"] == "int":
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
	_form_row(box, "Identifiant", _new_username)
	_new_name = Ui.field("Prénom Nom")
	_form_row(box, "Nom affiché", _new_name)
	_new_password = Ui.field("8 caractères minimum")
	_form_row(box, "Mot de passe provisoire", _new_password)
	_roles_offered = [["player", "Joueur"]]
	if Api.role() == "admin":
		_roles_offered += [["trainer", "Formateur"], ["admin", "Administrateur"]]
	_new_role = Ui.select(_roles_offered.map(func(role: Array) -> String: return role[1]))
	_form_row(box, "Rôle", _new_role)
	box.add_child(Ui.button("Créer le compte", _create_account, true))
	box.add_child(Ui.label("La personne change ce mot de passe à sa première connexion.", 0, Ui.MUTED, true))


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


func _build_design_panel() -> void:
	_design.add_child(Ui.label("Décrivez l'usine que vous voulez faire jouer : l'IA préremplit les champs et le schéma du monde ci-dessous, puis la simulation est assemblée et vérifiée. Comptez de 10 à 30 secondes. Ensuite, modifiez ce que vous voulez et appliquez.", 0, Ui.MUTED, true))
	_design.add_child(Ui.label("Brève description (brief)", 0, Color.WHITE))
	_brief = TextEdit.new()
	_brief.placeholder_text = "Décrivez l'usine, ses difficultés, ce que vos joueurs doivent apprendre."
	_brief.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_brief.custom_minimum_size.y = 110
	_brief.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_design.add_child(_brief)
	_design.add_child(Ui.label("Exemple : %s" % DESIGN_EXAMPLE, 16, Ui.MUTED, true))
	_domain_select = OptionButton.new()
	_domain_select.add_item("Choisi par l'IA d'après votre demande")
	_form_row(_design, "Domaine", _domain_select, false)
	_design_fixed = Ui.vbox(_design, 8)
	_schema =GmixWorldSchema.new()
	_design.add_child(_schema)
	_documents = GmixDocumentsPanel.new()
	_design.add_child(_documents)
	var row := Ui.flow(_design)
	_design_button = Ui.button("Concevoir avec l'IA", _design_start, true, "play")
	row.add_child(_design_button)
	row.add_child(Ui.button("Utiliser l'exemple", func() -> void: _brief.text = DESIGN_EXAMPLE))
	_design_state = Ui.vbox(_design, 8)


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
	_design_fixed.add_child(Ui.label("Champs préremplis par l'IA d'après votre description. Un champ que vous modifiez est imposé (case « Imposer » cochée) : l'IA le respecte.", 16, Ui.MUTED, true))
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
	_design_fixed.add_child(Ui.button("Options avancées : aléas, produits, nom de l'entreprise", func() -> void: more.visible = not more.visible))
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
	_form_row(parent, caption, control, true)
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


func _design_start() -> void:
	if _brief.text.strip_edges().length() < 20:
		_status.text = "Votre brief est un peu court : décrivez l'usine en une ou deux phrases (20 caractères au moins)."
		return
	var fixed := {}
	for key: String in _locks:
		var value: Variant = (_locks[key][1] as Callable).call()
		if (_locks[key][0] as CheckBox).button_pressed and not str(value).is_empty():
			fixed[key] = value
	var domain := "" if _domain_select.selected < 1 else str(_domain_ids[_domain_select.selected - 1])
	if not domain.is_empty() and domain != "usine":
		fixed = {}  # les champs du formulaire sont ceux du pack usine
	var body := {"pack": domain if not domain.is_empty() else "usine", "brief": _brief.text.strip_edges(), "fixed": fixed}
	if not domain.is_empty():
		body["domain"] = domain
	if _design_players_min != null:
		if _design_players_min.value > _design_players_max.value:
			_status.text = "Le nombre minimal de joueurs dépasse le maximum."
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
		_status.text = res["error"]  # 409 : une conception est déjà en cours ; 422 : pack non couvert
		return
	_status.text = ""
	_design_game = str(res["data"]["game_id"])
	await _design_follow()


## Interroge le job toutes les 2 s jusqu'à son terme, puis charge le jeu conçu.
func _design_follow() -> void:
	while is_inside_tree():
		var res: Dictionary = await Api.get_json("/api/v1/games/%s/job" % _design_game)
		if not res["ok"]:
			_status.text = "Suivi de la conception impossible : %s" % res["error"]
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
		_status.text = res["error"]
		return
	_prefill(res["data"])
	_status.text = "Modifications appliquées : %s. Le jeu est en brouillon, relisez-le puis publiez-le." % res["data"]["title"]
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
		state.add_child(Ui.label("Votre brief est conservé : vous pouvez relancer la conception ou passer par les paramètres.", 0, Ui.MUTED, true))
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
		if not fallback and unmet.is_empty():
			state.add_child(Ui.label("Aucune attente de votre brief n'a été laissée de côté. Relisez le jeu avant de le publier.", 0, Ui.MUTED, true))
		var buttons := Ui.flow(state)
		if not game.is_empty():
			_prefill(game)
			state.add_child(Ui.label("Les champs et le schéma du monde montrent maintenant les choix de l'IA : modifiez-les puis appliquez, ou relisez directement.", 0, Ui.MUTED, true))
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
		_status.text = res["error"]
		return
	_options = res["data"]
	_build_generation_form()
	_build_fixed_form()


func _load_games() -> void:
	var res: Dictionary = await Api.get_json("/api/v1/games")
	if not res["ok"]:
		_status.text = res["error"]
		return
	_games_load += 1
	var ticket := _games_load
	Ui.clear(_games)
	if res["data"].is_empty():
		Ui.empty_state(_games, "Aucun jeu pour l'instant : créez votre premier business game, il sera prêt en quelques secondes.", "Créer mon premier jeu", func() -> void: _tabs.current_tab = 0, "plus")
	for game: Dictionary in res["data"]:
		# Une ligne = le titre (retour à la ligne), puis ses boutons, puis un filet : lisible même dans un panneau étroit.
		var row := Ui.vbox(_games, 6)
		var status: String = game["status"]
		var color := Ui.OK if status == "ready" else (Ui.ERROR if status == "failed" else Ui.WARN)
		var progress := ""
		if status == "generating":  # F2 : avancement du job dans la liste
			var job: Dictionary = await Api.get_json("/api/v1/games/%s/job" % game["id"])
			if ticket != _games_load or not is_inside_tree():
				return  # un chargement plus récent a reconstruit la liste
			if job["ok"]:
				progress = " (%d %%)" % int(job["data"].get("progress", 0))
		row.add_child(Ui.label("%s  [%s%s]" % [game["title"], GAME_STATUS.get(status, status), progress], 0, color, true))
		var buttons := Ui.flow(row)
		buttons.add_child(Ui.button("Relire", func() -> void: _show_game(str(game["id"]))))
		if status == "ready":
			buttons.add_child(Ui.button("Lancer une session", func() -> void: _ask_lobby_name(game), true, "play"))
		elif status == "draft":
			buttons.add_child(Ui.button("Publier", func() -> void: _publish(str(game["id"]))))
		row.add_child(HSeparator.new())


func _load_lobbies() -> void:
	var res: Dictionary = await Api.get_json("/api/v1/lobbies")
	if not res["ok"]:
		_status.text = res["error"]
		return
	Ui.clear(_lobbies)
	var group_count := 0
	if Api.role() != "player":  # groupes d'équipes du formateur, avant ses sessions seules
		var groups: Dictionary = await Api.get_json("/api/v1/groups")
		for group: Dictionary in groups["data"] if groups["ok"] else []:
			group_count += 1
			var group_row := Ui.hbox(_lobbies)
			var group_text := "Groupe  ·  %s" % group["name"]
			if group.get("join_code"):
				group_text += "  ·  code [%s]" % group["join_code"]
			group_row.add_child(Ui.label(group_text, 0, Ui.ACCENT, true))
			var open_group := Ui.button("Ouvrir le groupe", func() -> void: _open_group(str(group["id"])))
			open_group.name = "OpenGroupButton"
			group_row.add_child(open_group)
	if res["data"].is_empty() and group_count == 0:
		if Api.role() == "player":
			Ui.empty_state(_lobbies, "Aucune partie pour l'instant : saisissez le code de votre formateur pour rejoindre la première.", "Saisir un code", func() -> void: _code_field.grab_focus(), "play")
		else:
			Ui.empty_state(_lobbies, "Aucune session pour l'instant : choisissez un jeu prêt et lancez-y votre groupe.", "Voir mes jeux", func() -> void: _tabs.current_tab = 1, "play")
	for lobby: Dictionary in res["data"]:
		var row := Ui.hbox(_lobbies)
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
		_status.text = "Saisissez le code donné par le formateur"
		return
	# Code de groupe d'abord (choix de l'équipe) ; 404 : ce n'est pas un groupe, repli sur le code d'une session seule.
	# Les codes de groupe et de session sont tirés séparément : un code peut exister des deux côtés (rare), le groupe l'emporte.
	var group: Dictionary = await Api.post_json("/api/v1/groups/join", {"code": code.strip_edges()})
	if group["ok"]:
		_open_group(str(group["data"]["id"]), code.strip_edges().to_upper())
		return
	if group["status"] != 404:
		_status.text = group["error"]
		return
	var res: Dictionary = await Api.post_json("/api/v1/lobbies/join", {"code": code.strip_edges()})
	if not res["ok"]:
		_status.text = res["error"]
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
		_status.text = res["error"]
		return
	Session.open(res["data"])
	navigate.emit("lobby")


func _publish(game_id: String) -> void:
	var res: Dictionary = await Api.post_json("/api/v1/games/%s/publish" % game_id, {})
	if not res["ok"]:
		_status.text = res["error"]  # 409 : message + raisons
		return
	_status.text = "Jeu publié : vous pouvez lancer une session."
	await _load_games()


func _generate() -> void:
	if _options.is_empty():
		_status.text = "Paramètres indisponibles : vérifiez la connexion au serveur."
		return
	var modules := _checked(_module_checks)
	if modules.is_empty():
		_status.text = "Cochez au moins un module."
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
	if _seed.text.strip_edges().is_valid_int() and int(_seed.text) >= 0 and int(_seed.text) <= 2147483647:
		body["seed"] = int(_seed.text)
	elif not _seed.text.strip_edges().is_empty():
		_status.text = "La graine est un entier de 0 à 2 147 483 647."
		return
	_generate_button.disabled = true
	var forced: bool = pack.get("audit") == "a_signer" and Api.role() == "admin"  # pack non audité : l'administrateur passe avec force (audité)
	var res: Dictionary = await Api.post_json("/api/v1/games?force=true" if forced else "/api/v1/games", body)
	_generate_button.disabled = false
	if not res["ok"]:
		_status.text = res["error"]
		return
	var autopilot: Dictionary = res["data"]["review"].get("autopilot", {})
	_status.text = (
		"Business game prêt : %s. Partie de référence en pilote automatique : OTIF moyen %s %%, trésorerie finale %s. Relisez-le, puis créez un lobby."
		% [res["data"]["title"], GameText.number(autopilot.get("otif_mean")), GameText.money(autopilot.get("final_cash"))]
	)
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
		_status.text = res["error"]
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
			_status.text = "Écriture impossible : %s" % error_string(FileAccess.get_open_error())
			return
		file.store_string(JSON.stringify(game["spec"], "  "))
		_status.text = "Spec exportée : %s (modifiable puis réimportable)" % path
	Ui.pick_json(self, true, on_path, "%s.json" % str(game["title"]).validate_filename())


func _replace_spec(game_id: String) -> void:
	Ui.pick_json(self, false, func(path: String) -> void: _send_spec(path, "/api/v1/games/%s/spec" % game_id, true))


func _import_spec() -> void:
	Ui.pick_json(self, false, func(path: String) -> void: _send_spec(path, "/api/v1/games/import", false))


func _send_spec(path: String, endpoint: String, replace: bool) -> void:
	var json := JSON.new()  # JSON.parse_string journalise une erreur du moteur sur un fichier vide ou absent
	var spec: Variant = json.data if json.parse(FileAccess.get_file_as_string(path)) == OK else null
	if not spec is Dictionary:
		_status.text = "Fichier illisible : JSON attendu"
		return
	var res: Dictionary
	if replace:
		res = await Api.put_json(endpoint, spec)
	else:
		res = await Api.post_json(endpoint, spec)
	if not res["ok"]:
		_status.text = "Spec refusée : %s" % res["error"]
		return
	_status.text = "Spec enregistrée : %s (vérifiée par une partie en pilote automatique, voir « Relire »)." % res["data"]["title"]
	await _load_games()


func _ask_lobby_name(game: Dictionary) -> void:
	var dialog := ConfirmationDialog.new()
	dialog.title = "Lancer une session"
	dialog.ok_button_text = "Lancer"
	dialog.cancel_button_text = "Annuler"
	var box := Ui.vbox(dialog, 8)
	box.custom_minimum_size.x = 600
	var intro := Ui.label("%s, donnez un nom à cette session : vos joueurs le verront en la rejoignant." % Api.user.get("display_name", "Bonjour"), 0, Ui.MUTED, true)
	intro.custom_minimum_size = Vector2(600, 56)  # même piège que `reason` plus bas
	box.add_child(intro)
	box.add_child(Ui.label("Nom de la session", 0, Color.WHITE))
	var edit := Ui.field("", false, 0)
	edit.name = "SessionName"
	edit.text = "%s : groupe du %s" % [game["title"], Time.get_date_string_from_system()]
	box.add_child(edit)
	var teams_hint := Ui.label("Nombre d'équipes (1 : une seule partie ; 2 à 12 : un groupe d'équipes qui jouent le même jeu)", 0, Color.WHITE, true)
	teams_hint.custom_minimum_size = Vector2(600, 56)  # même piège que `reason`
	box.add_child(teams_hint)
	var teams := SpinBox.new()
	teams.name = "TeamCount"
	teams.min_value = 1
	teams.max_value = 12
	teams.value = 1
	box.add_child(teams)
	box.add_child(Ui.label("Avancée des semaines", 0, Color.WHITE))
	var mode := Ui.select(["Manuelle : le formateur fait avancer", "Automatique : quand tous les joueurs sont prêts"])
	mode.set_item_disabled(1, true)  # l'API n'a pas encore de mode d'avancée (étape 5)
	box.add_child(mode)
	var reason := Ui.label("Automatique indisponible pour l'instant : l'avance quand tous sont prêts arrive à l'étape suivante.", 16, Ui.MUTED, true)
	reason.custom_minimum_size = Vector2(600, 48)  # un texte qui passe à la ligne gonfle la fenêtre sans largeur ni hauteur de départ
	box.add_child(reason)
	dialog.register_text_enter(edit)
	dialog.confirmed.connect(func() -> void:
		dialog.queue_free()
		_create_lobby(game, edit.text.strip_edges(), int(teams.value), "manual" if mode.selected == 0 else "auto"))
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered_clamped(Vector2i(760, 0), Ui.DIALOG_RATIO)
	edit.grab_focus()


func _create_lobby(game: Dictionary, lobby_name: String, teams := 1, advance_mode := "manual") -> void:
	if lobby_name.is_empty():
		return
	if teams > 1:
		var created: Dictionary = await Api.post_json("/api/v1/groups", {"name": lobby_name, "business_game_id": game["id"], "teams": teams})
		if not created["ok"]:
			_status.text = created["error"]
			return
		_open_group(str(created["data"]["id"]))
		return
	var res: Dictionary = await Api.post_json("/api/v1/lobbies", {"name": lobby_name, "business_game_id": game["id"], "advance_mode": advance_mode})
	if not res["ok"]:
		_status.text = res["error"]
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
		_status.text = "Compte refusé : %s" % res["error"]
		return
	_status.text = "Compte créé : %s. Transmettez l'identifiant et le mot de passe provisoire." % body["username"]
	_new_username.text = ""
	_new_name.text = ""
	_new_password.text = ""
	await _load_users()
