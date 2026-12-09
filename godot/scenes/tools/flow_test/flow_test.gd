extends Node
## Parcours scripté de bout en bout (headless) : génération par paramètres -> lobby -> partie -> agents -> semaines
## -> débrief, en pilotant les vrais écrans (main.gd, home_screen, lobby_screen, world + HUD) comme le ferait un
## utilisateur : cases à cocher, listes, boutons, boîtes de dialogue. Chaque étape vérifie l'interface ET l'API.
##   Godot_console.exe --headless --path godot res://scenes/tools/flow_test/flow_test.tscn -- --api=http://127.0.0.1:8000
##       [--only=A,B,V,D : D = conception par l'IA, brouillon F3, régénération ; hors défaut] [--no-llm : saute les dialogues avec les agents (A.8), donc tout appel à Ollama]
## Jetons de comptes jetables dans l'environnement : GMIX_FLOW_TRAINER_TOKEN, GMIX_FLOW_PLAYER_TOKEN,
## GMIX_FLOW_PLAYER2_TOKEN (scripts\godot.ps1 -Flow les crée et les supprime). Code de sortie 0 si tout passe.
## La présence ENet (autoload Presence) n'est pas l'objet : elle est remplacée par une doublure inerte.

const MAIN := "res://scenes/main/main.tscn"
const WORLD := "res://scenes/world/world.tscn"
const HOME_SCRIPT := "res://scenes/main/home_screen.gd"
const LOBBY_SCRIPT := "res://scenes/lobby/lobby_screen.gd"
const GROUP_SCRIPT := "res://scenes/group/group_screen.gd"
const DRAFT_SCRIPT := "res://scenes/draft/draft_screen.gd"
const WAIT_S := 20.0  # attente par défaut d'une condition (réseau local, Kafka)
const WS_WAIT_S := 45.0  # relais Kafka -> WebSocket
const TALK_WAIT_S := 120.0  # réponse d'un agent : le modèle de dialogue peut devoir se charger
const COMPANY := "Maison [QA] [b]Test[/b]"  # crochets volontaires : le texte de l'API doit être échappé
const STAND_IN := "prop_scene_absente_test"  # id d'asset qu'aucun catalogue ne contient (monde d'exemple)
const MESSAGE := "Bonjour, pouvez-vous me résumer la situation de la semaine ?"
## Paramètres du parcours formateur : tous différents des valeurs par défaut du formulaire (sauf les produits, dont la
## valeur par défaut est aussi la plus courante) ; transport et finance décochés pour couvrir les postes sans module.
const MAIN_PARAMS := {
	"theme": "agroalimentaire",
	"modules": ["approvisionnement", "production", "maintenance", "qualite", "commercial"],
	"agents": ["client", "fournisseur", "direction"],
	"tone": "exigeant",
	"difficulty": "expert",
	"events": "frequents",
	"weeks": 5,
	"products": 3,
	"company": COMPANY,
	"players": [2, 6],
}

## Parcours `--pack=usine` (ADR 0007) : pack usine choisi dans le formulaire, ses options (nombre de lignes) non par défaut ;
## jusqu'à l'entrée dans le monde (rejeu, postes et semaines : mission suivante, avec la génération du pack côté serveur).
const USINE_PARAMS := {
	"pack": "usine",
	"theme": "automobile",
	"modules": ["pilotage", "production", "maintenance"],
	"agents": [],
	"tone": "exigeant",
	"difficulty": "expert",
	"events": "frequents",
	"weeks": 5,
	"products": 1,
	"options": {"lines": 3},
	"company": COMPANY,
	"players": [2, 6],
}

## Parcours `--pack=finance_entreprise` (ADR 0013 §4 bis) : domaine `a_signer`, donc créé par l'administrateur (le jeton
## « formateur » du parcours est un compte admin) avec `force` ; la finance seule se joue, l'usine tourne en pilote automatique.
const FINANCE_PARAMS := {
	"pack": "finance_entreprise",
	"theme": "industrie",
	"modules": ["credit_clients", "fournisseurs", "financement", "investissement"],
	"agents": [],
	"tone": "exigeant",
	"difficulty": "equilibre",
	"events": "rares",
	"weeks": 10,
	"products": 1,
	"options": {"lines": 3},
	"company": COMPANY,
	"players": [2, 6],
}
const FACTORY_PACKS := ["usine", "finance_entreprise"]

## Intercepte les erreurs du moteur et des scripts (SCRIPT ERROR, ERROR:) pour les attribuer à l'étape en cours.
class ErrorCatcher:
	extends Logger

	var _mutex := Mutex.new()
	var _entries: Array[String] = []

	func _log_error(
		function: String, file: String, line: int, code: String, rationale: String,
		_editor_notify: bool, error_type: int, _backtraces: Array[ScriptBacktrace]
	) -> void:
		if error_type == ERROR_TYPE_WARNING:
			return
		_mutex.lock()
		_entries.append("%s:%d (%s) %s %s" % [file, line, function, code, rationale])
		_mutex.unlock()

	func take() -> Array[String]:
		_mutex.lock()
		var out := _entries.duplicate()
		_entries.clear()
		_mutex.unlock()
		return out


var _only: PackedStringArray = []
var _pack := "atelier"  # --pack=usine : parcours du pack usine
var _buildings := 0  # --buildings=2|3 (avec --pack=usine) : jeu créé en campus, contrôlé par _check_campus
var _products := 0  # --products=<n> (avec --pack=usine) : nombre de produits, 0 = valeur du formulaire
var _clients := 0  # --clients=<m> (avec --pack=usine) : nombre de clients, 0 = défaut du moteur
var _catcher :=ErrorCatcher.new()
var _checks := 0
var _failures: Array[String] = []
var _step := ""
var _done := false
var _ws_states := 0  # messages lobby.state reçus par le WebSocket
var _ws_members := 0
var _trainer := ""
var _player := ""
var _player2 := ""
var _debrief_text := ""  # texte de la fenêtre du débrief, gardé par _play_to_the_end
var _accepted := 0 # actions acceptées par l'API dans le lobby du parcours formateur (journal complet du débrief)


func _ready() -> void:
	if get_tree().current_scene == self:
		# Lancé comme scène principale : le jeu change de scène (main.gd, monde) et détruirait ce nœud.
		# Une seconde instance, sous la racine, pilote le jeu pendant ce temps.
		var runner: Node = (get_script() as GDScript).new()
		runner.name = "FlowRunner"
		get_tree().root.add_child.call_deferred(runner)
		return
	_run()


# --- déroulement ----------------------------------------------------------------------------------------------


func _run() -> void:
	var args := _arguments()
	_only = str(args.get("only", "A,B,V")).split(",")
	_pack = str(args.get("pack", "atelier"))
	_buildings = int(args.get("buildings", "0"))
	_products = int(args.get("products", "0"))
	_clients = int(args.get("clients", "0"))
	OS.add_logger(_catcher)
	get_window().size = Vector2i(1280, 720)  # sans fenêtre, la taille serait 64 x 64 : la zone visible et les rayons du curseur divergeraient
	_stub_presence()
	Realtime.message_received.connect(_on_ws_message)
	var watchdog := get_tree().create_timer(float(args.get("timeout", "1500")))
	watchdog.timeout.connect(func() -> void: _finish("délai global dépassé pendant : " + _step))
	print("FLOW api=%s parcours=%s pack=%s" % [AppConfig.api_base_url, ",".join(_only), _pack])
	if args.has("fixture"):  # monde construit depuis les fichiers d'exemple (scenes/tools/fixtures), sans API
		await _fixture_world(str(args["fixture"]))
		_finish("")
		return

	_begin("0", "Prérequis : API joignable, jetons des comptes jetables")
	var health: Dictionary = await Api.get_json("/health")
	_check(health["ok"], "GET /health répond", str(health["error"]))
	_trainer = OS.get_environment("GMIX_FLOW_TRAINER_TOKEN")
	_player = OS.get_environment("GMIX_FLOW_PLAYER_TOKEN")
	_player2 = OS.get_environment("GMIX_FLOW_PLAYER2_TOKEN")
	_check(not _trainer.is_empty(), "jeton formateur fourni")
	_check(not _player.is_empty() and not _player2.is_empty() or not ("B" in _only), "jetons joueurs fournis")
	if _failures.is_empty() and "A" in _only:
		await _trainer_journey()
	if _failures.is_empty() and "B" in _only:
		await _player_journey()
	if _failures.is_empty() and "D" in _only:
		await _design_journey()
	if _failures.is_empty() and "R" in _only:
		await _roles_journey()
	_finish("")


func _finish(reason: String) -> void:
	if _done:
		return
	_done = true
	_end_step()
	if not reason.is_empty():
		_failures.append(reason)
	print("FLOW %s : %d vérification(s), %d échec(s)" % ["OK" if _failures.is_empty() else "KO", _checks, _failures.size()])
	for failure in _failures:
		print("FLOW ECHEC %s" % failure)
	get_tree().quit(0 if _failures.is_empty() else 1)


# --- monde d'exemple (sans API) ----------------------------------------------------------------------------------


## `--fixture=usine` : construit le monde depuis scenes/tools/fixtures/<pack>_spec.json et <pack>_state.json (annexe de l'ADR
## 0007) et contrôle le monde, les figurants et la marche des agents sur le maillage de navigation. Aucun appel réseau.
func _fixture_world(pack: String) -> void:
	_begin("F.1", "Monde %s construit depuis les fichiers d'exemple (sans API)" % pack)
	var loaded := {}
	for kind in ["spec", "state"]:
		var path := "res://scenes/tools/fixtures/%s_%s.json" % [pack, kind]
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not _check(data is Dictionary, "fichier d'exemple lisible : %s" % path):
			return
		loaded[kind] = data
	# Un asset inconnu du catalogue Godot (scène pas encore fabriquée) : le monde doit afficher un volume neutre.
	(loaded["spec"]["world"]["objects"] as Array).append({"asset": STAND_IN, "position": [-6.0, -12.5], "rotation": 0, "label": "Étagère à bacs : scène absente", "ref": null})
	Session.open({"id": "fixture-%s" % pack, "name": "Exemple", "status": "running", "join_code": "EXEMPLE", "is_manager": true, "my_role": null, "members": [], "spec": loaded["spec"], "state": loaded["state"]})
	var world := (load(WORLD) as PackedScene).instantiate() as GmixWorld
	get_tree().root.add_child(world)
	await _frames(3)
	var stand_in: Variant = (world.get("_placed") as Array).filter(func(entry: Dictionary) -> bool: return entry["asset"] == STAND_IN)
	if _check(not (stand_in as Array).is_empty(), "asset sans scène : l'objet est quand même posé (volume neutre)"):
		var volume := ((stand_in as Array)[0]["node"] as Node3D).find_children("*", "MeshInstance3D", true, false)
		_check(not volume.is_empty() and (volume[0] as MeshInstance3D).mesh is BoxMesh, "asset sans scène : un volume plein à la place")
	_check(await _until(func() -> bool: return world.is_navigation_ready(), 60.0) != null, "le maillage de navigation est cuit")
	await _check_world(world)
	if loaded["spec"]["world"]["template"] == "campus":
		_check_campus(world)
	var fixture_decor: Variant = (loaded["spec"]["world"] as Dictionary).get("decor")
	var decor: Array = (fixture_decor as Dictionary).get("items", []) if fixture_decor is Dictionary else []
	if not decor.is_empty():
		_check(world.get("_decor_count") == decor.size(), "le décor affiché vient de world.decor (%s sur %d éléments)" % [world.get("_decor_count"), decor.size()])
	var checked := 0
	for npc: GmixNpc in (world.get("_agents") as Array) + (world.get("_crew") as Array):
		if npc.activity == "deplacement":  # marche entre les points de sa route : il bouge et reste sur le maillage
			var start := npc.position
			await get_tree().create_timer(4.0).timeout
			_check(npc.position.distance_to(start) > 1.0, "%s en déplacement : il marche (%.1f m en 4 s)" % [npc.data["id"], npc.position.distance_to(start)])
			var map := world.get_world_3d().navigation_map
			var snapped := NavigationServer3D.map_get_closest_point(map, npc.position)
			_check(Vector2(snapped.x - npc.position.x, snapped.z - npc.position.z).length() < 0.4, "%s : sur le maillage de navigation (%.2f m d'écart)" % [npc.data["id"], Vector2(snapped.x - npc.position.x, snapped.z - npc.position.z).length()])
			checked += 1
	_check(checked > 0 or loaded["spec"]["world"]["template"] == "campus", "au moins un agent en déplacement dans l'état d'exemple")
	var absent: Array = (world.get("_agents") as Array).filter(func(npc: GmixNpc) -> bool: return npc.activity == "absent")
	for npc: GmixNpc in absent:
		_check(not (npc.get_child(0) as Node3D).visible, "%s absent : son modèle est masqué" % npc.data["id"])
	world.queue_free()


# --- parcours A : formateur ----------------------------------------------------------------------------------


func _trainer_journey() -> void:
	_begin("A.1", "Formateur : connexion, écran d'accueil, formulaire de génération")
	if not await _sign_in(_trainer):
		return
	var home := await _wait_screen(HOME_SCRIPT)
	if not _check(home != null, "l'écran d'accueil s'affiche après la connexion"):
		return
	if not await _check_home_form(home):
		return

	_begin("A.1b", "Choix du pack de jeu dans le formulaire (GET /games/options, packs[])")
	await _check_pack_choice(home)

	_begin("A.1c", "Conception par l'IA (pack usine) : refus hors usine, puis conception réelle sans --no-llm")
	await _check_design(home)

	var params: Dictionary = USINE_PARAMS if _pack == "usine" else (FINANCE_PARAMS if _pack == "finance_entreprise" else MAIN_PARAMS)
	_begin("A.2","Génération par paramètres non par défaut (pack %s)" % _pack)
	var game: Dictionary = await _generate_campus(home, params) if _buildings > 0 or _products > 0 or _clients > 0 else await _generate(home, params)
	if game.is_empty():
		return

	_begin("A.3", "Relecture du business game (« Relire »)")
	await _read_game(home, game, params)
	await _import_and_replace(home, game)

	_begin("A.3b", "Publication des jeux en brouillon (bouton « Publier »)")
	var published := 0
	while published < 4:
		var draft: Variant = _game_row(home, str(game["title"]))
		while draft != null and _button(draft as Node, "Publier") == null:
			draft = _next_row(home, draft as Node, str(game["title"]))
		if draft == null:
			break
		if not _click(_button(draft as Node, "Publier"), "bouton « Publier » d'un jeu brouillon"):
			return
		published += 1
		await _frames(2)
		await home.call("_load_games")
		await _frames(2)
	_check(published >= 1, "au moins un jeu brouillon publié (%d)" % published)
	var ready_row: Variant = _game_row(home, str(game["title"]))
	_check(ready_row != null and _button(ready_row as Node, "Publier") == null, "plus de bouton « Publier » une fois publié")
	_check(ready_row != null and _button(ready_row as Node, "Lancer une session") != null, "bouton « Lancer une session » après publication")

	_begin("A.4", "Création du lobby depuis la liste")
	var lobby := await _create_lobby_from_list(home, game)
	if lobby == null:
		return

	_begin("A.5", "Salle du lobby : formateur, lancement de la partie")
	if not await _lobby_waiting_then_start(lobby, game):
		return

	_begin("A.5b", "Barre d'appel de la salle : pause, reprise, aléa déclenché")
	await _check_round_bar(lobby)

	_begin("A.5d", "Tablette d'un joueur titulaire : page de son département active, autres en lecture seule, alerte grisée")
	await _check_tablet_roles()

	_begin("A.5c", "Groupe de 2 équipes : création, écran groupe, entrée d'un joueur, 409, débrief comparé")
	var reopened := await _check_group(lobby, game)
	if reopened == null:
		return
	lobby = reopened

	_begin("A.6", "Monde 3D : construction depuis la spec")
	var world := await _enter_world(lobby)
	if world == null:
		return
	await _check_world(world)
	var served_decor: Variant = Session.spec().get("world", {}).get("decor")
	var served: Array = (served_decor as Dictionary).get("items", []) if served_decor is Dictionary else []
	_check(world.get("_decor_count") == served.size(), "le décor affiché vient de world.decor (%s sur %d éléments)" % [world.get("_decor_count"), served.size()])
	if _pack == "usine":
		_check(served.size() > 0, "pack usine : décor non vide (%d éléments)" % served.size())
	await _check_zone_click(world)
	if _buildings > 0:
		_check(Session.spec()["world"]["template"] == "campus" and (Session.spec()["world"]["buildings"] as Array).size() == _buildings, "campus de %d bâtiment(s) servi par l'API" % _buildings)
		_check_campus(world as GmixWorld)
	if _pack == "finance_entreprise":
		_begin("A.7f", "Pack finance : vue publique, banque dans le monde, postes, listes de choix, actions, débrief des investissements")
		await _check_finance(world as GmixWorld)
		return
	if _pack == "usine":
		_begin("A.12u","Pack usine : semaines simulées jusqu'à la fin, débrief (goulots exigés)")
		var factory_back := await _leave_world()
		if factory_back == null:
			return
		await _play_to_the_end(factory_back)
		if _products > 0:  # §3 bis : une ligne par produit dans l'état public
			_check(((Session.state().get("factory", {}) as Dictionary).get("by_product", []) as Array).size() == _products, "état public : factory.by_product a %d ligne(s)" % _products)
		_begin("A.12v", "Pack usine à 8 fournisseurs : les 8 offres de « commander_mp » dans le poste, sans débordement")
		await _check_eight_suppliers()
		return

	_begin("A.6b", "Vue Sims par défaut : clic pour marcher, menu contextuel, caméra, bascule de vue")
	await _check_sims_view(world as GmixWorld)

	_begin("A.7", "Postes : panneaux et formulaires d'action avec leurs valeurs par défaut")
	await _visit_stations(world, true)

	_begin("A.8", "Dialogues avec chaque agent, puis mémoire au second dialogue")
	if _arguments().has("no-llm"):
		print("  ignoré (--no-llm) : aucun appel au modèle de langue")
	else:
		await _talk_to_agents(world, -1)

	_begin("A.9", "Touche d'interaction, tableau de bord, menu, débrief du formateur")
	await _interact_and_panels(world)

	_begin("A.10", "Une semaine simulée ailleurs arrive par le WebSocket")
	await _remote_advance_seen_by_hud(world)

	_begin("A.11", "Retour à la salle du lobby par le menu")
	var back := await _leave_world()
	if back == null:
		return

	_begin("A.12", "Semaines simulées depuis la salle du lobby jusqu'à la fin, débrief")
	await _play_to_the_end(back)

	_begin("A.13", "Retour à l'accueil : le lobby terminé figure dans la liste")
	await _back_home_lists_lobby()


# --- groupes d'équipes ---------------------------------------------------------------------------------------


## Joue un groupe de 2 équipes puis rouvre le lobby du parcours (sa partie reste en cours) ; null si le parcours s'arrête.
func _check_group(lobby: Control, game: Dictionary) -> Control:
	var lobby_id := str(Session.lobby["id"])
	_click(_button(lobby, "Retour à l'accueil"), "bouton « Retour à l'accueil »")
	var home := await _wait_screen(HOME_SCRIPT)
	if not _check(home != null, "l'accueil revient avant le groupe"):
		return null
	var row: Variant = await _until(func() -> Variant: return _game_row(home, str(game["title"])))  # liste rechargée à l'arrivée
	if not _check(row != null and _button(row as Node, "Lancer une session") != null, "ligne du jeu avec « Lancer une session »"):
		return null
	_click(_button(row as Node, "Lancer une session"), "bouton « Lancer une session »")
	var dialog: Variant = await _until(func() -> Variant: return _dialog(home))
	if not _check(dialog != null, "la fenêtre de session s'ouvre"):
		return null
	var window := dialog as ConfirmationDialog
	(window.find_child("SessionName", true, false) as LineEdit).text = "QA groupe %d" % (Time.get_ticks_msec() % 100000)
	(window.find_child("TeamCount", true, false) as SpinBox).value = 2
	window.get_ok_button().pressed.emit()
	var screen := await _wait_screen(GROUP_SCRIPT)
	if not _check(screen != null, "l'écran groupe s'affiche (POST /groups)"):
		return null
	if not _check(await _until(func() -> bool: return (screen.get("_group") as Dictionary).has("teams")) != null, "le groupe est chargé"):
		return null
	var group: Dictionary = screen.get("_group")
	var cards := screen.find_children("Team_*", "VBoxContainer", true, false)
	_check(cards.size() == 2 and (group["teams"] as Array).size() == 2, "2 cartes d'équipe", str(cards.size()))
	var code := str(group.get("join_code", ""))
	_check(not code.is_empty() and (screen.find_child("GroupCode", true, false) as Label).text.contains(code), "code du groupe affiché", code)
	if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):  # absent en affichage headless
		_click(screen.find_child("CopyCodeButton", true, false) as Button, "bouton « Copier le code »")
		await _frames(2)
		_check(DisplayServer.clipboard_get() == code, "le presse-papiers contient le code", DisplayServer.clipboard_get())
	else:
		print("  presse-papiers indisponible (affichage headless) : « Copier le code » non vérifié")
	_check(screen.find_children("OpenTeamButton", "Button", true, false).size() == 2, "le formateur peut ouvrir chaque équipe")

	var team1 := str(group["teams"][0]["lobby_id"])
	var team2 := str(group["teams"][1]["lobby_id"])
	var joined := await _raw(_player, HTTPClient.METHOD_POST, "/api/v1/groups/join", {"code": code, "lobby_id": team1})
	_check(joined["ok"], "un joueur entre dans l'équipe 1", str(joined["error"]))
	var other := await _raw(_player, HTTPClient.METHOD_POST, "/api/v1/groups/join", {"code": code, "lobby_id": team2})
	_check(other["status"] == 409, "409 : le joueur ne peut pas rejoindre l'équipe 2", str(other["error"]))
	var denied := await _raw(_player, HTTPClient.METHOD_GET, "/api/v1/groups/%s/debrief" % group["id"])
	_check(denied["status"] == 409, "409 : débrief comparé refusé au joueur tant qu'une équipe n'a pas fini", str(denied["error"]))

	_click(screen.find_child("RefreshButton", true, false) as Button, "bouton « Actualiser »")
	var seen: Variant = await _until(
		func() -> bool:
			var teams: Array = (screen.get("_group") as Dictionary).get("teams", [])
			return not teams.is_empty() and not (teams[0]["players"] as Array).is_empty()
	)
	_check(seen != null, "l'équipe 1 montre son joueur après actualisation")
	# le formateur n'est pas bloqué par le 409 (réservé aux joueurs) : le débrief s'ouvre, même sans équipe finie
	_click(screen.find_child("GroupDebriefButton", true, false) as Button, "bouton de débrief comparé")
	var report: Variant = await _until(func() -> Variant: return _dialog(screen))
	if _check(report != null, "le débrief comparé s'ouvre pour le formateur"):
		var shown := _all_text(report as Node)
		_check(shown.contains(str(group["teams"][0]["name"])) and shown.contains(str(group["teams"][1]["name"])), "le débrief nomme les deux équipes", shown.left(120))
		_check(shown.contains("Courbes comparées"), "débrief comparé : titre « Courbes comparées »")
		var charts := (report as Node).find_children("*", "Control", true, false).filter(func(node: Node) -> bool: return node is GmixPanelView.LineChart)
		# équipes non jouées ici : séries vides, donc « Courbe indisponible » et aucune courbe, mais chaque critère est nommé
		var compared := await _raw(_trainer, HTTPClient.METHOD_GET, "/api/v1/groups/%s/debrief" % group["id"])
		var criteria: Array = compared["data"]["teams"][0]["debrief"]["criteria"] if compared["ok"] else []
		_check(not criteria.is_empty(), "débrief comparé : l'API renvoie des critères", str(compared["error"]))
		var plotted := criteria.filter(func(c: Dictionary) -> bool: return not (c.get("series", []) as Array).is_empty()).size()
		_check(charts.size() == plotted, "débrief comparé : une courbe par critère avec série (%d)" % plotted, str(charts.size()))
		for c: Dictionary in criteria:
			_check(shown.contains(str(c["label"])), "débrief comparé : critère « %s »" % c["label"])
		_close_dialog(report as AcceptDialog)
		await _frames(2)
	_check(not (screen.get("_status") as Label).text.begins_with("HTTP"), "pas d'erreur brute affichée", (screen.get("_status") as Label).text)

	_click(screen.find_child("BackButton", true, false) as Button, "bouton de retour du groupe")
	home = await _wait_screen(HOME_SCRIPT)
	if not _check(home != null, "retour à l'accueil depuis le groupe"):
		return null
	await home.call("_open_lobby", lobby_id)
	var back := await _wait_screen(LOBBY_SCRIPT)
	_check(back != null and Session.lobby.get("id") == lobby_id, "le lobby du parcours est rouvert")
	return back


# --- parcours B : joueur (code, groupe, rôle, tablette, action, prêt, vote sur un absent, semaine, débrief) -------


## Contrôle AZERTY : les actions de l'Input Map reposent sur la touche physique (keycode logique = 0), donc ZQSD
## (AZERTY) occupe la place de WASD (QWERTY). Tab (world._input) est la seule lecture de keycode, indépendante de la disposition.
func _check_azerty() -> void:
	var logical: Array[String] = []
	for action in InputMap.get_actions():
		if str(action).begins_with("ui_"):
			continue
		for event in InputMap.action_get_events(action):
			if event is InputEventKey and ((event as InputEventKey).keycode != 0 or (event as InputEventKey).physical_keycode == 0):
				logical.append(str(action))
	_check(logical.is_empty(), "aucune action ne repose sur un keycode logique", ", ".join(logical))
	# Touche posée sur le W d'un clavier QWERTY = Z sur AZERTY : l'action « avancer » répond au même emplacement physique.
	var press := func(physical: Key, label: Key) -> InputEventKey:
		var event := InputEventKey.new()
		event.physical_keycode = physical
		event.keycode = label
		event.pressed = true
		return event
	_check(InputMap.event_is_action(press.call(KEY_W, KEY_Z), "move_forward"), "AZERTY : Z (emplacement de W) avance")
	_check(InputMap.event_is_action(press.call(KEY_A, KEY_Q), "move_left"), "AZERTY : Q (emplacement de A) va à gauche")
	_check(InputMap.event_is_action(press.call(KEY_S, KEY_S), "move_back"), "AZERTY : S recule")
	_check(InputMap.event_is_action(press.call(KEY_D, KEY_D), "move_right"), "AZERTY : D va à droite")
	_check(not InputMap.event_is_action(press.call(KEY_Q, KEY_A), "move_left"), "AZERTY : A (emplacement de Q) ne va pas à gauche")
	_check(GmixHud.HELP_THIRD.contains("ZQSD") and GmixHud.HELP_SIMS.contains("ZQSD"), "aide à l'écran : ZQSD (WASD en QWERTY)")


## Texte du bouton « Rejoindre » de l'accueil : code saisi comme le ferait un joueur.
func _join_by_code(home: Control, code: String) -> void:
	(home.get("_code_field") as LineEdit).text = code
	_click(_button(home, "Rejoindre"), "bouton « Rejoindre »")


func _button_with(root: Node, prefix: String) -> Button:
	for node in root.find_children("*", "Button", true, false):
		var button := node as Button
		if button.text.begins_with(prefix) and button.is_visible_in_tree() and not _doomed(button):
			return button
	return null


## Page de la tablette d'un rôle : son département si la spec en a, sinon son module.
func _tab_of(spec: Dictionary, role: Dictionary) -> Array:
	if not (spec.get("departments", []) as Array).is_empty() and role.get("department_id") != null:
		for dept: Dictionary in spec["departments"]:
			if dept["id"] == role["department_id"]:
				return ["dept:%s" % dept["id"], str(dept["label"])]
	return ["module:%s" % role["module_id"], GameText.module_title(spec, role["module_id"])]


func _player_journey() -> void:
	_begin("B.0", "Clavier AZERTY : touches physiques, aide à l'écran")
	_check_azerty()

	_begin("B.1", "Jeu, session et groupe créés par le formateur (API) ; joueur : connexion, code d'accès")
	var params := MAIN_PARAMS.duplicate()
	params["weeks"] = 4
	params["company"] = "QA Joueur"
	var made := await _raw(_trainer, HTTPClient.METHOD_POST, "/api/v1/games", params, 120.0)
	if not _check(made["ok"] and made["data"]["status"] == "ready", "jeu généré et prêt (POST /games)", str(made["error"])):
		return
	var game_id := str(made["data"]["id"])
	var spec: Dictionary = made["data"]["spec"]
	var roles: Array = spec["roles"]
	if not _check(roles.size() >= 2, "la spec a au moins 2 rôles", str(roles.size())):
		return
	var tag := Time.get_ticks_msec() % 100000
	var created := await _raw(_trainer, HTTPClient.METHOD_POST, "/api/v1/lobbies", {"name": "QA joueur %d" % tag, "business_game_id": game_id, "advance_mode": "auto"})
	var grouped := await _raw(_trainer, HTTPClient.METHOD_POST, "/api/v1/groups", {"name": "QA groupe joueur %d" % tag, "business_game_id": game_id, "teams": 2})
	if not _check(created["ok"] and grouped["ok"], "session (mode automatique) et groupe de 2 équipes créés", str(created["error"]) + str(grouped["error"])):
		return
	var lobby_id := str(created["data"]["id"])
	var code := str(created["data"]["join_code"])
	var group_code := str(grouped["data"]["join_code"])
	if not await _sign_in(_player):
		return
	var home := await _wait_screen(HOME_SCRIPT)
	if not _check(home != null and _button(home, "Rejoindre") != null, "accueil du joueur : champ de code et « Rejoindre »"):
		return
	_join_by_code(home, "ZZZZZZ")
	_check(await _until(func() -> bool: return (home.get("_status") as Label).text.contains("Code inconnu")) != null, "code inconnu : message de l'API", (home.get("_status") as Label).text)
	_join_by_code(home, code)
	var lobby := await _wait_screen(LOBBY_SCRIPT)
	if not _check(lobby != null and Session.lobby.get("id") == lobby_id, "code d'une session seule : la salle s'ouvre"):
		return
	_check(not Session.is_manager() and not (lobby.get("_code") as Label).visible, "joueur : pas de code d'accès ni de pilotage")
	_check((lobby.get("_role_box") as Control).visible and not (lobby.get("_start_button") as Button).visible, "joueur : choix du rôle, pas de « Lancer la partie »")

	_begin("B.2", "Choix du rôle ; un second joueur inscrit par l'API prend un autre rôle et reste absent")
	# Une entrée avant le lancement efface les rôles déjà choisis (U1) : le second joueur entre d'abord.
	var me2 := await _raw(_player2, HTTPClient.METHOD_GET, "/api/v1/auth/me")
	var joined := await _raw(_player2, HTTPClient.METHOD_POST, "/api/v1/lobbies/join", {"code": code})
	var takes := _buttons(lobby, "Prendre ce rôle")
	_check(takes.size() == roles.size(), "un bouton « Prendre ce rôle » par rôle", str(takes.size()))
	if not _click(takes[0], "bouton « Prendre ce rôle » (%s)" % roles[0]["title"]):
		return
	_check(await _until(func() -> bool: return Session.my_role() == roles[0]["id"]) != null, "mon rôle est enregistré", Session.my_role())
	_check(_texts(lobby.get("_roles") as Node).has("Votre rôle"), "la carte du rôle indique « Votre rôle »")
	_check((lobby.get("_welcome") as Label).text.begins_with("Votre rôle est choisi"), "message : rôle choisi")
	var chosen := await _raw(_player2, HTTPClient.METHOD_PUT, "/api/v1/lobbies/%s/role" % lobby_id, {"game_role": roles[1]["id"]})
	_check(me2["ok"] and joined["ok"] and chosen["ok"], "second joueur inscrit avec le rôle %s (API)" % roles[1]["title"], str(joined["error"]) + str(chosen["error"]))
	var other_name := str(me2["data"]["display_name"])
	var seen_role: Variant = await _until(func() -> bool: return (Session.lobby.get("members", []) as Array).any(func(m: Dictionary) -> bool: return m.get("game_role") == roles[1]["id"]), WS_WAIT_S)
	_check(seen_role != null, "le WebSocket apporte le second joueur et son rôle (lobby.members)")

	_begin("B.3", "Code d'un groupe : choix de l'équipe, une seule équipe par groupe")
	_click(_button(lobby, "Retour à l'accueil"), "bouton « Retour à l'accueil »")
	home = await _wait_screen(HOME_SCRIPT)
	if not _check(home != null, "retour à l'accueil"):
		return
	_join_by_code(home, group_code)
	var group_screen := await _wait_screen(GROUP_SCRIPT)
	if not _check(group_screen != null, "code de groupe : l'écran groupe s'ouvre"):
		return
	await _until(func() -> bool: return (group_screen.get("_group") as Dictionary).has("teams"))
	var team_notice := (group_screen.get("_status") as Label).text
	_check(team_notice.contains("équipe") and team_notice.contains("définitif"), "choix d'équipe définitif signalé", team_notice)
	var join_buttons := group_screen.find_children("JoinTeamButton", "Button", true, false)
	if not _check(join_buttons.size() == 2, "un bouton « Rejoindre » par équipe", str(join_buttons.size())):
		return
	_click(join_buttons[0] as Button, "bouton « Rejoindre » de l'équipe 1")
	var team := await _wait_screen(LOBBY_SCRIPT)
	_check(team != null and Session.lobby.get("group_id") == str(grouped["data"]["id"]) and not Session.lobby.get("my_role") is String, "équipe 1 rejointe : salle du groupe, sans rôle")
	_check(not (team.get("_code") as Label).visible, "l'équipe du groupe n'affiche pas le code")
	_click(_button(team, "Retour à l'accueil"), "bouton « Retour à l'accueil » (équipe)")
	home = await _wait_screen(HOME_SCRIPT)
	if home == null:
		return
	await home.call("_open_lobby", lobby_id)
	lobby = await _wait_screen(LOBBY_SCRIPT)
	if not _check(lobby != null and Session.lobby.get("id") == lobby_id and Session.my_role() == roles[0]["id"], "la session par code est rouverte avec mon rôle"):
		return

	_begin("B.4", "Lancement par le formateur, entrée dans l'atelier")
	var started := await _raw(_trainer, HTTPClient.METHOD_POST, "/api/v1/lobbies/%s/start" % lobby_id)
	_check(started["ok"], "POST /start par le formateur", str(started["error"]))
	_check(await _until(func() -> bool: return Session.state().get("status") == "running", WS_WAIT_S) != null, "le WebSocket annonce la partie en cours")
	_check((lobby.get("_enter_button") as Button).text.begins_with("Entrer dans"), "bouton « Entrer dans … 3D »", (lobby.get("_enter_button") as Button).text)
	var world := await _enter_world(lobby)
	if world == null:
		return
	var hud := _hud_of(world)
	var tablet := hud.get("_tablet") as GmixTablet
	tablet.instant = true

	_begin("B.5", "Tablette : ma page modifiable, les autres en lecture seule avec la raison ; une action sur mon module")
	var mine := _tab_of(spec, roles[0])
	var theirs := _tab_of(spec, roles[1])
	hud.open_tablet(str(mine[0]))
	await _frames(3)
	_check(tablet.is_open(), "la tablette s'ouvre sur ma page", str(mine[0]))
	_check(tablet._tab == str(mine[0]), "page de mon département active", str(mine[1]))
	var forms := _buttons(tablet, "Valider")
	_check(not forms.is_empty() and not forms.any(func(b: Button) -> bool: return b.disabled), "ma page : formulaires ouverts", str(forms.size()))
	if theirs[0] == mine[0]:
		print("  note : les deux rôles partagent la page %s, lecture seule non vérifiée" % mine[0])
	else:
		tablet.select_tab(str(theirs[0]))
		await _frames(3)
		forms = _buttons(tablet, "Valider")
		_check(not forms.is_empty() and forms.all(func(b: Button) -> bool: return b.disabled), "page d'un autre rôle : formulaires fermés", str(forms.size()))
		var texts := _texts(tablet)
		# T7 : la lecture seule est dite en tête, le titulaire de chaque action nommé dans une ligne à part
		_check(texts.any(func(t: String) -> bool: return t.contains("lecture seule")) and texts.any(func(t: String) -> bool: return t.contains(other_name)), "la page dit la lecture seule et nomme le titulaire", str(texts))
		_check(texts.any(func(t: String) -> bool: return t.contains("revient au rôle") or t.contains("Revient à")), "la raison du refus est affichée")
		tablet.select_tab(str(mine[0]))
		await _frames(3)
	var module: Dictionary = (spec["modules"] as Array).filter(func(m: Dictionary) -> bool: return m["id"] == roles[0]["module_id"])[0]
	forms = _buttons(tablet, "Valider")
	if not forms.is_empty():
		await _submit_form(hud, forms[0], str(module["id"]), str(module["actions"][0]["id"]))

	_begin("B.6", "« Prêt », vote sur l'absent (attendre puis ignorer), passage de semaine")
	var week := int(Session.state()["week"])
	var ready_button := _button(tablet, "Prêt pour la semaine suivante")
	if not _click(ready_button, "bouton « Prêt pour la semaine suivante »"):
		return
	var me := str(Api.user["id"])
	_check(await _until(func() -> bool: return me in Session.round_view().get("ready", [])) != null, "mon « prêt » est enregistré (POST /ready)")
	_check(await _until(func() -> bool: return Session.round_view().get("vote", {}).get("open", false)) != null, "le vote sur les absents s'ouvre", str(Session.round_view().get("vote")))
	await _frames(3)
	_check(_texts(tablet).any(func(t: String) -> bool: return t.begins_with("Absent : ") and t.contains(other_name)), "le vote nomme l'absent", other_name)
	if not _click(_button_with(tablet, "Attendre son retour"), "bouton « Attendre son retour »"):
		return
	_check(await _until(func() -> bool: return Session.round_view().get("vote", {}).get("wait", 0) == 1) != null, "bulletin « attendre » compté")
	_check(int(Session.state()["week"]) == week, "attendre : la semaine n'avance pas")
	if not _click(_button_with(tablet, "Ignorer : pilote automatique"), "bouton « Ignorer : pilote automatique »"):
		return
	var advanced: Variant = await _until(func() -> bool: return int(Session.state()["week"]) == week + 1 and (Session.state()["history"] as Array).size() == 1, 60.0)
	_check(advanced != null, "majorité des connectés : la semaine %d est simulée sans l'absent" % week)
	await _frames(3)
	_check(_button(tablet, "Prêt pour la semaine suivante") != null, "nouvelle semaine : l'appel « prêt » repart de zéro")
	var after := await _raw(_player, HTTPClient.METHOD_GET, "/api/v1/lobbies/%s" % lobby_id)
	_check(after["ok"] and int(after["data"]["state"]["week"]) == week + 1, "API : semaine %d" % (week + 1), str(after["error"]))

	_begin("B.7", "Fin de partie par le formateur, débrief du joueur")
	for i in int(spec["meta"]["weeks"]) - week:
		var step := await _raw(_trainer, HTTPClient.METHOD_POST, "/api/v1/lobbies/%s/advance" % lobby_id, null, 120.0)
		if not _check(step["ok"], "formateur : semaine suivante simulée", str(step["error"])):
			return
	var back := await _leave_world()
	if back == null:
		return
	_check(await _until(func() -> bool: return Session.state().get("status") == "finished", WS_WAIT_S) != null, "la salle apprend la fin de la partie")
	await _frames(2)
	var debrief := back.get("_debrief_button") as Button
	if not _click(debrief, "bouton « Débrief » du joueur"):
		return
	var window: Variant = await _until(func() -> Variant: return _dialog(back))
	if not _check(window != null, "la fenêtre du débrief s'ouvre"):
		return
	var text := _all_text(window as Node)
	_check(text.contains("Semaines jouées") and text.contains("S1 : OTIF"), "débrief joueur : semaines jouées et OTIF", text.left(100))
	_check(_bbcode_leak(text, "").is_empty(), "débrief joueur : aucune balise visible", _bbcode_leak(text, ""))
	_close_dialog(window as AcceptDialog)


# --- parcours R : 6 joueurs, rôles répartis (ADR 0013 §3 ter), `--only=R` ------------------------------------------


func _lobby_view(token: String, lobby_id: String) -> Dictionary:
	var view := await _raw(token, HTTPClient.METHOD_GET, "/api/v1/lobbies/%s" % lobby_id)
	return view["data"] if view["ok"] else {}


## Valeurs minimales valides d'une action : entier au minimum, choix au premier élément de sa source ou de ses options.
func _action_values(spec: Dictionary, module_id: String, action_id: String) -> Dictionary:
	var values := {}
	for module: Dictionary in spec["modules"]:
		for action: Dictionary in module["actions"]:
			if module["id"] != module_id or action["id"] != action_id:
				continue
			for field: Dictionary in action["fields"]:
				if field["type"] == "int":
					values[field["id"]] = field["min"]
				else:
					values[field["id"]] = (spec[field["source"]] if field.has("source") and field["source"] != null else field["options"])[0]["id"]
	return values


func _roles_journey() -> void:
	_begin("R.1", "Pack usine, 6 joueurs rejoignent le lobby : le plan suit le nombre de joueurs")
	var tokens: Array[String] = [_player, _player2]
	for i in range(3, 7):
		tokens.append(OS.get_environment("GMIX_FLOW_PLAYER%d_TOKEN" % i))
	if not _check(tokens.all(func(t: String) -> bool: return not t.is_empty()), "6 jetons joueurs fournis (GMIX_FLOW_PLAYER..PLAYER6)"):
		return
	var params := USINE_PARAMS.duplicate()
	params["company"] = "QA Rôles"
	var made := await _raw(_trainer, HTTPClient.METHOD_POST, "/api/v1/games", params, 120.0)
	if not _check(made["ok"] and made["data"]["status"] == "ready", "jeu usine généré (POST /games)", str(made["error"])):
		return
	var spec: Dictionary = made["data"]["spec"]
	var created := await _raw(_trainer, HTTPClient.METHOD_POST, "/api/v1/lobbies", {"name": "QA rôles %d" % (Time.get_ticks_msec() % 100000), "business_game_id": made["data"]["id"], "advance_mode": "manual"})
	if not _check(created["ok"], "session créée", str(created["error"])):
		return
	var lobby_id := str(created["data"]["id"])
	var code := str(created["data"]["join_code"])
	for i in tokens.size():
		var joined := await _raw(tokens[i], HTTPClient.METHOD_POST, "/api/v1/lobbies/join", {"code": code})
		var seats: Dictionary = (await _lobby_view(_trainer, lobby_id)).get("seats", {})
		_check(joined["ok"] and (seats.get("roles", []) as Array).size() == mini(i + 1, 5), "%d joueur(s) : plan à %d rôle(s)" % [i + 1, mini(i + 1, 5)], str(joined["error"]) + str(seats))
	var view := await _lobby_view(_trainer, lobby_id)
	var plan: Array = view["seats"]["roles"]
	var owners: Dictionary = view["seats"]["owners"]
	var titles := {}
	for role: Dictionary in spec["roles"]:
		titles[role["id"]] = role["title"]
	_check(plan.size() == 5 and owners.size() >= 5 and (owners.values() as Array).all(func(r: Variant) -> bool: return r in plan), "6 joueurs : plan à 5 rôles, chaque action a un titulaire du plan", str(view["seats"]))

	var leave_path := "/api/v1/lobbies/%s/leave" % lobby_id
	var left := await _raw(tokens[5], HTTPClient.METHOD_POST, leave_path)
	var after: Dictionary = (await _lobby_view(_trainer, lobby_id)).get("seats", {})
	_check(left["ok"] and int(after.get("players", 0)) == 5 and (await _lobby_view(tokens[5], lobby_id)).is_empty(), "le joueur 6 quitte : 204, plan à 5 joueurs, salle fermée pour lui", str(left["error"]) + str(after))
	var again := await _raw(tokens[5], HTTPClient.METHOD_POST, leave_path)
	_check(again["status"] == 404 or again["status"] == 409, "second départ refusé", str(again["status"]))
	var back := await _raw(tokens[5], HTTPClient.METHOD_POST, "/api/v1/lobbies/join", {"code": code})
	_check(back["ok"] and int(((await _lobby_view(_trainer, lobby_id)).get("seats", {}) as Dictionary).get("players", 0)) == 6, "le joueur 6 revient avec le code : 6 joueurs", str(back["error"]))

	_begin("R.2", "Choix de rôle : 422 hors plan, 409 tant qu'un rôle est libre, puis choix des 4 derniers rôles du plan")
	var outside := (spec["roles"] as Array).filter(func(r: Dictionary) -> bool: return not r["id"] in plan)
	if not _check(not outside.is_empty(), "la spec déclare un rôle hors du plan à 5"):
		return
	var refused := await _raw(tokens[0], HTTPClient.METHOD_PUT, "/api/v1/lobbies/%s/role" % lobby_id, {"game_role": outside[0]["id"]})
	_check(refused["status"] == 422 and str(refused["error"]).contains("Ce rôle n'est pas proposé à 6 joueurs"), "rôle hors plan : 422 « pas proposé à 6 joueurs »", str(refused["error"]))
	var first := await _raw(tokens[0], HTTPClient.METHOD_PUT, "/api/v1/lobbies/%s/role" % lobby_id, {"game_role": plan[1]})
	var taken := await _raw(tokens[1], HTTPClient.METHOD_PUT, "/api/v1/lobbies/%s/role" % lobby_id, {"game_role": plan[1]})
	_check(first["ok"] and taken["status"] == 409 and str(taken["error"]).contains("déjà pris"), "rôle pris alors qu'un autre est libre : 409", str(taken["error"]))
	for i in range(1, 4):  # joueurs 2 à 4 : plan[2..4] ; plan[0] reste libre pour le joueur 5, le 6e le double
		var chose := await _raw(tokens[i], HTTPClient.METHOD_PUT, "/api/v1/lobbies/%s/role" % lobby_id, {"game_role": plan[i + 1]})
		_check(chose["ok"], "joueur %d prend « %s »" % [i + 1, plan[i + 1]], str(chose["error"]))

	_begin("R.3", "Lancement : rôles attribués, le 6e joueur double « %s »" % plan[0])
	var started := await _raw(_trainer, HTTPClient.METHOD_POST, "/api/v1/lobbies/%s/start" % lobby_id)
	_check(started["ok"], "POST /start", str(started["error"]))
	var members: Array = (await _lobby_view(_trainer, lobby_id)).get("members", [])
	var held := {}
	for member: Dictionary in members:
		held[member["game_role"]] = int(held.get(member["game_role"], 0)) + 1
	_check(members.size() == 6 and held.size() == 5 and held.get(plan[0]) == 2, "6 joueurs, 5 rôles tenus, « %s » en double" % plan[0], str(held))
	var role_of := {}  # jeton -> rôle
	for i in tokens.size():
		role_of[i] = str((await _lobby_view(tokens[i], lobby_id)).get("my_role"))
	_check(role_of[0] == plan[1] and role_of[4] == plan[0] and role_of[5] == plan[0], "ordre : choix respectés, joueur 5 le rôle libre, joueur 6 en double", str(role_of))
	var late := await _raw(tokens[0], HTTPClient.METHOD_PUT, "/api/v1/lobbies/%s/role" % lobby_id, {"game_role": plan[2]})
	_check(late["status"] == 409, "rôle figé après le lancement : 409", str(late["error"]))
	var too_late := await _raw(tokens[5], HTTPClient.METHOD_POST, leave_path)
	_check(too_late["status"] == 409 and str(too_late["error"]).contains("La partie est lancée"), "départ après le lancement : 409", str(too_late["error"]))

	_begin("R.4", "Actions : permise pour son rôle, 409 nommant le rôle pour un autre ; le formateur agit sur chaque rôle")
	var module_of := {}  # action -> module
	for module: Dictionary in spec["modules"]:
		for action: Dictionary in module["actions"]:
			module_of[action["id"]] = module["id"]
	var path := "/api/v1/lobbies/%s/actions" % lobby_id
	for i in [0, 1, 4, 5]:
		var mine: Array = owners.keys().filter(func(a: String) -> bool: return owners[a] == role_of[i])
		var other: Array = owners.keys().filter(func(a: String) -> bool: return owners[a] != role_of[i])
		if not _check(not mine.is_empty() and not other.is_empty(), "joueur %d : une action à lui, une à un autre" % (i + 1)):
			return
		var ok := await _raw(tokens[i], HTTPClient.METHOD_POST, path, {"module": module_of[mine[0]], "action": mine[0], "values": _action_values(spec, module_of[mine[0]], mine[0])})
		_check(ok["ok"], "joueur %d (%s) : « %s » permise" % [i + 1, role_of[i], mine[0]], str(ok["error"]))
		var no := await _raw(tokens[i], HTTPClient.METHOD_POST, path, {"module": module_of[other[0]], "action": other[0], "values": {}})
		var message := "Cette action revient au rôle « %s »" % titles[owners[other[0]]]
		_check(no["status"] == 409 and str(no["error"]).contains(message), "joueur %d : « %s » refusée (409)" % [i + 1, other[0]], str(no["error"]))
	var done := {}
	for action: String in owners:
		if done.has(owners[action]):
			continue
		done[owners[action]] = true
		var by_trainer := await _raw(_trainer, HTTPClient.METHOD_POST, path, {"module": module_of[action], "action": action, "values": _action_values(spec, module_of[action], action)})
		_check(by_trainer["ok"], "formateur : « %s » (rôle %s)" % [action, owners[action]], str(by_trainer["error"]))

	_begin("R.5", "HUD du joueur 1 : tablette, seules les actions de son rôle sont ouvertes")
	if not await _sign_in(_player):
		return
	var home := await _wait_screen(HOME_SCRIPT)
	if home == null:
		return
	await home.call("_open_lobby", lobby_id)
	var lobby := await _wait_screen(LOBBY_SCRIPT)
	if not _check(lobby != null and Session.my_role() == plan[1], "salle rouverte avec mon rôle", Session.my_role()):
		return
	var world := await _enter_world(lobby)
	if world == null:
		return
	var tablet := _hud_of(world).get("_tablet") as GmixTablet
	tablet.instant = true
	var mine_count := owners.keys().filter(func(a: String) -> bool: return owners[a] == plan[1]).size()
	var enabled := 0
	var closed := 0
	_hud_of(world).open_tablet(str((tablet.call("_tabs") as Array)[0][0]))
	for tab: Array in tablet.call("_tabs"):
		tablet.select_tab(str(tab[0]))
		await _frames(2)
		for form in _buttons(tablet, "Valider"):
			if form.disabled:
				closed += 1
			else:
				enabled += 1
	_check(enabled == mine_count and closed >= owners.size() - mine_count, "formulaires ouverts : %d (attendu %d), grisés : %d" % [enabled, mine_count, closed])


# --- parcours D : conception, brouillon F3, régénération ---------------------------------------------------------


## Clés de GameParams que régénère la section « personnages » (spec.py FACTORY_SECTIONS) : les autres restent celles du jeu.
const SECTION_KEYS := ["agent_tone", "extra_agents"]
const NOT_DESIGNED := "Ce jeu n'a pas été conçu par l'IA"
const DESIGN_BRIEF := "Une usine de fabrication de vélos électriques avec un atelier d'assemblage, un entrepôt de composants et un quai d'expédition, pour apprendre à tenir le taux de service."


func _design_journey() -> void:
	var no_llm := _arguments().has("no-llm")
	_begin("D.1", "F1 : champs imposables du mode « Concevoir avec l'IA »")
	if not await _sign_in(_trainer):
		return
	var home := await _wait_screen(HOME_SCRIPT)
	if not _check(home != null and await _check_home_form(home), "l'accueil formateur s'affiche"):
		return
	var games := home.get("_games") as Control
	await home.call("_load_games")
	await _frames(3)  # Ui.clear libère en différé : compter après coup
	var rows := games.get_child_count()
	home.call("_load_games")  # deux chargements qui se chevauchent : pas de doublon dans « Mes jeux »
	await home.call("_load_games")
	await _frames(3)
	_check(games.get_child_count() == rows, "« Mes jeux » : aucun doublon après deux chargements simultanés", "%d lignes au lieu de %d" % [games.get_child_count(), rows])
	await _select_pack(home, "usine")
	var mode := home.get("_mode_select") as OptionButton
	_pick(mode, 1)
	await _frames(2)
	var locks: Dictionary = home.get("_locks")
	for key in ["theme", "weeks", "difficulty", "events", "company_name"]:
		_check(locks.has(key) and not (locks[key][0] as CheckBox).button_pressed, "« %s » : case « Imposer » décochée au départ" % key)
	var refused := await _raw(_trainer, HTTPClient.METHOD_POST, "/api/v1/games/designs", {"pack": "usine", "brief": DESIGN_BRIEF, "fixed": {"modules": "x"}})
	_check(refused["status"] == 422, "une contrainte invalide est refusée (422)", str(refused["error"]))
	var game_id := ""
	if no_llm:
		_begin("D.2", "Brouillon obtenu par POST /games puis PUT /params (sans modèle)")
		_pick(mode, 0)
		await _frames(2)
		var made := await _generate(home, USINE_PARAMS)
		if made.is_empty():
			return
		game_id = str(made["id"])
		var saved := await _raw(_trainer, HTTPClient.METHOD_PUT, "/api/v1/games/%s/params" % game_id, made["spec"]["params"])
		_check(saved["ok"] and saved["data"]["status"] == "draft", "PUT /params : le jeu est un brouillon", str(saved["error"]))
	else:
		_begin("D.2", "F1 avec champs imposés, conception réelle et progression")
		var pack: Dictionary = (home.get("_options")["packs"] as Array).filter(func(entry: Dictionary) -> bool: return entry["id"] == "usine")[0]
		var weeks := clampi(6, int(pack["limits"]["weeks"][0]), int(pack["limits"]["weeks"][1]))
		var level_id := str(pack["difficulties"][0]["id"])
		(locks["weeks"][0] as CheckBox).button_pressed = true
		for node in (locks["weeks"][0] as CheckBox).get_parent().find_children("*", "SpinBox", true, false):
			(node as SpinBox).value = weeks
		(locks["difficulty"][0] as CheckBox).button_pressed = true
		_pick((locks["difficulty"][0] as CheckBox).get_parent().find_children("*", "OptionButton", true, false)[0] as OptionButton, 0)
		(home.get("_design_players_min") as SpinBox).value = 3
		(home.get("_design_players_max") as SpinBox).value = 4
		(home.get("_brief") as TextEdit).text = DESIGN_BRIEF
		var started_ms := Time.get_ticks_msec()
		if not _click(home.get("_design_button") as Button, "bouton « Concevoir l'usine »"):
			return
		var seen: Array[bool] = [false]
		var done: Variant = await _until(func() -> bool:
			seen[0] = seen[0] or "".join(_texts(home.get("_design_state") as Control)).contains(" %) · ")
			return not (home.get("_design_button") as Button).disabled, 600.0)
		_check(done != null, "la conception se termine")
		var took_s := (Time.get_ticks_msec() - started_ms) / 1000.0
		var job_end := await _raw(_trainer, HTTPClient.METHOD_GET, "/api/v1/games/%s/job" % str(home.get("_design_game")))
		var stages_ms: Variant = null
		if job_end["data"] is Dictionary and job_end["data"].get("usage") is Dictionary and job_end["data"]["usage"].get("design") is Dictionary:
			stages_ms = job_end["data"]["usage"]["design"].get("stages_ms")
		var per_stage := ""
		if stages_ms is Dictionary:
			var parts := PackedStringArray()
			for stage: String in stages_ms:
				parts.append("%s %.1f s" % [stage, float(stages_ms[stage]) / 1000.0])
			per_stage = " ; étapes : %s" % ", ".join(parts)
		print("  durée de la conception : %.1f s (de la demande au brouillon prêt)%s" % [took_s, per_stage])
		_check(seen[0], "la progression affiche pourcentage et temps écoulé")
		game_id = str(home.get("_design_game"))
		var drafted := await _raw(_trainer, HTTPClient.METHOD_GET, "/api/v1/games/%s" % game_id)
		if not _check(drafted["ok"] and drafted["data"]["status"] == "draft", "le jeu conçu est un brouillon"):
			return
		var params: Dictionary = drafted["data"]["spec"]["params"]
		_check(int(params["weeks"]) == weeks and params["difficulty"] == level_id, "les paramètres imposés sont respectés", "durée %s, niveau %s" % [params["weeks"], params["difficulty"]])
		_check(int(params["players_min"]) == 3 and int(params["players_max"]) == 4, "les joueurs demandés sont respectés")
	var before: Dictionary = (await _raw(_trainer, HTTPClient.METHOD_GET, "/api/v1/games/%s" % game_id))["data"]["spec"]["params"]

	_begin("D.3", "F3 : écran de brouillon, une carte par section")
	GmixDraftScreen.current_id = game_id
	home.emit_signal("navigate", "draft")
	var draft := await _wait_screen(DRAFT_SCRIPT)
	if not _check(draft != null, "l'écran de brouillon s'affiche"):
		return
	await _until(func() -> bool: return not (draft.get("_game") as Dictionary).is_empty())
	for card in ["entreprise", "objectifs", "personnages", "parametres"]:
		_check(draft.find_child("Card_%s" % card, true, false) != null, "carte « %s »" % card)
	for section in ["entreprise", "objectifs", "personnages"]:
		_check(_button_named(draft, "Regenerate_%s" % section) != null, "bouton « Régénérer » de la section %s" % section)
	_check((draft.get("_title") as Label).text.begins_with("Brouillon"), "titre « Brouillon : … »")
	var unknown := await _raw(_trainer, HTTPClient.METHOD_POST, "/api/v1/games/00000000-0000-4000-8000-000000000000/design/regenerate", {"section": "personnages"})
	_check(unknown["status"] == 404, "régénérer un jeu inconnu : 404", str(unknown["error"]))
	if not _player.is_empty():
		var forbidden := await _raw(_player, HTTPClient.METHOD_POST, "/api/v1/games/%s/design/regenerate" % game_id, {"section": "personnages"})
		_check(forbidden["status"] == 403, "régénérer en joueur : 403", str(forbidden["error"]))

	_begin("D.4", "Régénérer la section « personnages » (%s)" % ("jeu non conçu par l'IA : 409" if no_llm else "réel, avec le modèle"))
	var status := draft.get("_status") as Label
	(draft.find_child("Note_personnages", true, false) as LineEdit).text = "Des personnages plus directs."
	if not _click(_button_named(draft, "Regenerate_personnages"), "bouton « Régénérer » (personnages)"):
		return
	await _until(func() -> bool: return not status.text.is_empty() and not bool(draft.get("_busy")), 20.0 if no_llm else 600.0)
	if no_llm:
		_check(status.text.contains(NOT_DESIGNED), "le 409 est expliqué à l'écran", status.text)
	else:
		_check(status.text == GmixDraftScreen.FALLBACK_TEXT or status.text.contains("régénérée"), "le résultat est annoncé (repli accepté)", status.text)
		var after := await _raw(_trainer, HTTPClient.METHOD_GET, "/api/v1/games/%s" % game_id)
		var changed: Array[String] = []
		for key: String in before:
			if not (key in SECTION_KEYS) and JSON.stringify(before[key]) != JSON.stringify(after["data"]["spec"]["params"].get(key)):
				changed.append(key)
		_check(changed.is_empty(), "les clés hors section ne changent pas", ", ".join(changed))
		_check(after["data"]["status"] == "draft", "le jeu est revenu en brouillon")

	_begin("D.5", "Publication depuis l'écran de brouillon")
	var publish := _button_named(draft, "PublishButton")
	_check(publish != null and not publish.disabled, "« Publier » actif sur un brouillon")
	if publish != null:
		_click(publish, "bouton « Publier »")
		await _until(func() -> bool: return status.text.begins_with("Jeu publié"), WAIT_S)
		var published := await _raw(_trainer, HTTPClient.METHOD_GET, "/api/v1/games/%s" % game_id)
		_check(published["data"]["status"] == "ready", "le jeu est publié (prêt)")
	_click(_button_named(draft, "BackButton"), "bouton « Retour à l'accueil »")
	_check(await _wait_screen(HOME_SCRIPT) != null, "retour à l'accueil")
	await _documents_journey()


## Dépôt `text/plain` en corps brut (`_raw` n'envoie que du JSON).
func _upload(token: String, title: String, text: String) -> Dictionary:
	var http := HTTPRequest.new()
	add_child(http)
	var headers := PackedStringArray(["Accept: application/json", "Authorization: Bearer " + token, "Content-Type: text/plain"])
	var err := http.request_raw(AppConfig.api_base_url + "/api/v1/documents?title=" + title.uri_encode(), headers, HTTPClient.METHOD_POST, text.to_utf8_buffer())
	if err != OK:
		http.queue_free()
		return {"ok": false, "status": 0, "data": null, "error": error_string(err)}
	var response: Array = await http.request_completed
	http.queue_free()
	var parsed: Variant = JSON.parse_string((response[3] as PackedByteArray).get_string_from_utf8())
	return {"ok": int(response[1]) < 400, "status": int(response[1]), "data": parsed, "error": "HTTP %d" % int(response[1])}


## Relit `path` jusqu'à ce que `done` accepte la réponse (pas de sleep fixe : 0,5 s entre deux lectures).
func _poll(path: String, done: Callable, timeout_s: float) -> Dictionary:
	var deadline := Time.get_ticks_msec() + int(timeout_s * 1000.0)
	var last := {}
	while Time.get_ticks_msec() <= deadline:
		last = await _raw(_trainer, HTTPClient.METHOD_GET, path)
		if last["ok"] and done.call(last["data"]):
			break
		await get_tree().create_timer(0.5).timeout
	return last


## D.6 (T8 étape 7) : document du formateur, passages validés, conception avec `document_ids`, citation, publication.
func _documents_journey() -> void:
	_begin("D.6", "Documents du formateur : dépôt, indexation, passages, citation, publication")
	var salt := "%d-%d" % [Time.get_unix_time_from_system(), Time.get_ticks_msec()]
	var para_a := "Note interne %s : le seuil de réapprovisionnement du magasin central est revu chaque lundi par le responsable des achats, qui compare les consommations des quatre dernières semaines avant de lancer une commande groupée. Ce rythme évite les ruptures sur les composants à délai long et limite le stock dormant. Il s'applique à tous les composants critiques de l'atelier." % salt
	var para_b := "Consigne de sécurité %s : tout arrêt d'une machine pour un réglage est consigné sur la fiche de poste avant la reprise, puis validé par le chef d'équipe. Cette règle d'atelier protège les opérateurs, elle ne remplace pas les procédures du constructeur et doit être relue à chaque changement de série fabriquée." % salt
	var up := await _upload(_trainer, "Document de test %s" % salt, para_a + "\n\n" + para_b)
	if not _check(up["status"] == 201 and up["data"]["status"] == "pending", "dépôt : 201 et statut « pending »", str(up["error"])):
		return
	var doc_id := str(up["data"]["document_id"])
	var doc_path := "/api/v1/documents/" + doc_id
	var again := await _upload(_trainer, "Document de test %s" % salt, para_a + "\n\n" + para_b)
	_check(again["status"] == 200 and str(again["data"]["document_id"]) == doc_id, "même fichier redéposé : 200 et même document", str(again["error"]))
	var doc := await _poll(doc_path, func(d: Dictionary) -> bool: return d["status"] != "pending", 60.0)
	if not _check(doc["ok"] and doc["data"]["status"] == "ingested", "le document passe à « ingested » (worker rag)", str(doc["data"].get("error") if doc["data"] is Dictionary else doc["error"])):
		return
	var excerpts: Array = doc["data"]["excerpts"]
	if not _check(excerpts.size() >= 2 and int(doc["data"]["excerpts_count"]) == excerpts.size(), "au moins deux passages, comptés", str(excerpts.size())):
		return
	var first: Dictionary = excerpts[0]
	var second: Dictionary = excerpts[1]
	_check(not bool(first["validated"]) and not bool(second["validated"]), "aucun passage n'est validé au départ")
	var ok1 := await _raw(_trainer, HTTPClient.METHOD_PUT, "%s/excerpts/%d" % [doc_path, int(first["n"])], {"validated": true})
	_check(ok1["status"] == 200 and ok1["data"]["validated"] == true, "passage 1 validé", str(ok1["error"]))
	_check((await _raw(_trainer, HTTPClient.METHOD_PUT, "%s/excerpts/9999" % doc_path, {"validated": true}))["status"] == 404, "passage inconnu : 404")
	if not _player.is_empty():
		_check((await _raw(_player, HTTPClient.METHOD_GET, "/api/v1/documents"))["status"] == 403, "joueur : GET /documents refusé (403)")
		_check((await _raw(_player, HTTPClient.METHOD_GET, doc_path))["status"] == 403, "joueur : GET d'un document refusé (403)")
	var listed := await _raw(_trainer, HTTPClient.METHOD_GET, "/api/v1/documents")
	_check(listed["ok"] and (listed["data"] as Array).any(func(d: Dictionary) -> bool: return str(d["document_id"]) == doc_id), "GET /documents liste le document")

	# Conception avec document_ids : le jeu est créé tout de suite, la spec vient du worker (repli accepté).
	var unknown := await _raw(_trainer, HTTPClient.METHOD_POST, "/api/v1/games/designs", {"pack": "usine", "brief": DESIGN_BRIEF, "document_ids": ["00000000-0000-4000-8000-000000000000"]})
	_check(unknown["status"] == 404, "conception avec un document inconnu : 404", str(unknown["error"]))
	var design := await _raw(_trainer, HTTPClient.METHOD_POST, "/api/v1/games/designs", {"pack": "usine", "brief": DESIGN_BRIEF, "document_ids": [doc_id]})
	if not _check(design["status"] == 202, "conception avec document_ids : 202", str(design["error"])):
		return
	var game_id := str(design["data"]["game_id"])
	var game_path := "/api/v1/games/" + game_id
	var job := await _poll(game_path + "/job", func(j: Dictionary) -> bool: return j["status"] == "succeeded" or j["status"] == "failed", 600.0)
	_check(job["ok"] and job["data"]["status"] == "succeeded", "la conception se termine", str(job["data"]))
	var game := await _raw(_trainer, HTTPClient.METHOD_GET, game_path)
	if not _check(game["ok"] and game["data"]["spec"] is Dictionary and not ((game["data"]["spec"] as Dictionary)["modules"] as Array).is_empty(), "le brouillon porte une spec", str(game["error"])):
		return
	_check((game["data"]["document_ids"] as Array).has(doc_id), "le jeu est lié au document (document_ids)")

	# Citation : avec le modèle, l'IA doit citer un passage validé (excerpt_ids des objectifs) ; sans modèle, le repli
	# ne cite rien et les objectifs du `design` produit sont complétés à la main pour éprouver la publication.
	var spec: Dictionary = game["data"]["spec"]
	var design_block: Variant = spec.get("design")
	if not _check(design_block is Dictionary and not ((design_block as Dictionary).get("objectives", []) as Array).is_empty(), "la spec porte un bloc design avec objectifs"):
		return
	var objectives: Array = (design_block as Dictionary)["objectives"]
	if not _arguments().has("no-llm"):
		var cited_by_ai := objectives.any(func(o: Dictionary) -> bool: return (o.get("excerpt_ids", []) as Array).any(func(i: Variant) -> bool: return str(i).begins_with(doc_id + "#")))
		_check(cited_by_ai, "avec le modèle : un objectif cite un passage validé du document")
	var ids: Array = []
	var cited: Array = []
	for excerpt: Dictionary in [first, second]:
		ids.append("%s#%d" % [doc_id, int(excerpt["n"])])
		cited.append({"id": ids[-1], "document_id": doc_id, "title": doc["data"]["title"], "text": excerpt["text"], "validated": false})
	spec["trainer_excerpts"] = cited
	# Les deux passages sont portés par le premier objectif du design produit (indicateur et notions déjà cohérents).
	for o: Dictionary in objectives:
		o["excerpt_ids"] = []
	(objectives[0] as Dictionary)["excerpt_ids"] = ids
	var saved := await _raw(_trainer, HTTPClient.METHOD_PUT, game_path + "/spec", spec)
	_check(saved["ok"], "spec citant deux passages enregistrée", str(saved["error"]) + " " + str(saved["data"]))
	var forged: Dictionary = spec.duplicate(true)
	forged["trainer_excerpts"][0]["text"] = "Texte modifié à la main, absent du document."
	var refused := await _raw(_trainer, HTTPClient.METHOD_PUT, game_path + "/spec", forged)
	_check(refused["status"] == 422 and str(refused["data"]).contains("Passages du formateur refusés"), "passage modifié : écriture refusée (422)", str(refused["error"]))
	var blocked := await _raw(_trainer, HTTPClient.METHOD_POST, game_path + "/publish")
	_check(blocked["status"] == 409 and str(blocked["data"]).contains("Passages du formateur à valider"), "passage non validé : publication refusée (409)", str(blocked["error"]))
	var ok2 := await _raw(_trainer, HTTPClient.METHOD_PUT, "%s/excerpts/%d" % [doc_path, int(second["n"])], {"validated": true})
	_check(ok2["status"] == 200, "passage 2 validé", str(ok2["error"]))
	var published := await _raw(_trainer, HTTPClient.METHOD_POST, game_path + "/publish")
	if not _check(published["ok"] and published["data"]["status"] == "ready", "les deux passages validés : publication acceptée", str(published["error"]) + " " + str(published["data"])):
		return
	var kept: Array = published["data"]["spec"]["trainer_excerpts"]
	_check(kept.size() == 2 and kept.all(func(e: Dictionary) -> bool: return e["validated"] == true), "la spec publiée recopie validated: true")
	var review := GameText.game_bbcode(published["data"])
	_check(review.contains("Passages du formateur cités") and review.contains("validé") and review.contains("non vérifiée par G-mix"), "relecture : « Passages du formateur cités »")
	var sources: Array = []
	for e: Dictionary in kept:
		sources.append({"id": e["id"], "title": e["title"], "n": int(str(e["id"]).get_slice("#", 1)), "text": e["text"]})
	_check(GameText.debrief_bbcode({"trainer_sources": sources}).contains("Sources du formateur"), "débrief : « Sources du formateur »")
	_check((await _raw(_trainer, HTTPClient.METHOD_PUT, "%s/excerpts/%d" % [doc_path, int(first["n"])], {"validated": false}))["status"] == 409, "retirer la validation d'un passage cité : 409")
	_check((await _raw(_trainer, HTTPClient.METHOD_DELETE, doc_path))["status"] == 409, "supprimer un document cité par un jeu publié : 409")


func _button_named(root: Node, node_name: String) -> Button:
	return root.find_child(node_name, true, false) as Button


# --- accueil et génération -------------------------------------------------------------------------------------


func _check_design(home: Control) -> void:
	var brief := "Une usine de fabrication de vélos électriques avec un atelier d'assemblage, un entrepôt de composants et un quai d'expédition, pour apprendre à tenir le taux de service."
	var refused := await _raw(_trainer, HTTPClient.METHOD_POST, "/api/v1/games/designs", {"pack": "main", "brief": brief})
	_check(refused["status"] == 422, "conception refusée hors du pack usine (422)", str(refused["error"]))
	if _arguments().has("no-llm"):
		print("  conception réelle ignorée (--no-llm)")
		return
	var packs: Array = (home.get("_options") as Dictionary).get("packs", [])
	var index := packs.find_custom(func(pack: Dictionary) -> bool: return pack["id"] == "usine")
	if not _check(index >= 0, "le pack usine est proposé"):
		return
	(home.get("_pack_select") as OptionButton).select(index)
	(home.get("_pack_select") as OptionButton).item_selected.emit(index)
	await _frames(4)
	var mode := home.get("_mode_select") as OptionButton
	mode.select(1)
	mode.item_selected.emit(1)
	await _frames(2)
	(home.get("_brief") as TextEdit).text = brief
	if not _click(home.get("_design_button") as Button, "bouton « Concevoir l'usine »"):
		return
	var done: Variant = await _until(func() -> bool: return not (home.get("_design_button") as Button).disabled, 600.0)
	_check(done != null, "la conception se termine (réussie, repli ou échec expliqué)")
	var state := home.get("_design_state") as Control
	_check(state != null and state.get_child_count() > 0, "le résultat de la conception est affiché")
	var job := await _raw(_trainer, HTTPClient.METHOD_GET, "/api/v1/games/%s/job" % str(home.get("_design_game")))
	var status := str((job["data"] as Dictionary).get("status", "")) if job["data"] is Dictionary else ""
	_check(status == "succeeded" or status == "failed", "tâche de conception terminée", status)
	if status == "succeeded":
		var drafted := await _raw(_trainer, HTTPClient.METHOD_GET, "/api/v1/games/%s" % str(home.get("_design_game")))
		_check((drafted["data"] as Dictionary).get("status", "") == "draft", "le jeu conçu est un brouillon à relire")
		_check((drafted["data"] as Dictionary).has("review"), "la revue du brouillon est fournie")
	mode.select(0)  # retour au formulaire : A.2 clique « Générer »
	mode.item_selected.emit(0)
	await _frames(2)


func _check_home_form(home: Control) -> bool:
	var loaded: Variant = await _until(
		func() -> Variant:
			var options: Variant = home.get("_options")
			return options if options is Dictionary and not (options as Dictionary).is_empty() else null
	)
	if not _check(loaded != null, "les options de génération sont chargées (GET /games/options)"):
		return false
	var options: Dictionary = loaded
	var raw := await _raw(_trainer, HTTPClient.METHOD_GET, "/api/v1/games/options")
	_check(raw["data"] == options, "les options affichées sont celles de l'API")
	for key in ["themes", "modules", "extra_agents", "tones", "difficulties", "events"]:
		_check(not (options[key] as Array).is_empty(), "options : « %s » non vide" % key)
	var themes := home.get("_theme_select") as OptionButton
	_check(themes.item_count == (options["themes"] as Array).size(), "liste des secteurs : %d choix" % themes.item_count)
	_check((home.get("_module_checks") as Array).size() == (options["modules"] as Array).size(), "une case par module")
	_check((home.get("_agent_checks") as Array).size() == (options["extra_agents"] as Array).size(), "une case par agent en plus")
	for pair: Array in (home.get("_module_checks") as Array) + (home.get("_agent_checks") as Array):
		_check((pair[1] as CheckBox).button_pressed, "case « %s » cochée au départ" % (pair[1] as CheckBox).text)
	var ranges: Dictionary = options["ranges"]
	var weeks := home.get("_weeks") as SpinBox
	var products := home.get("_products") as SpinBox
	_check(weeks.min_value == ranges["weeks"][0] and weeks.max_value == ranges["weeks"][1], "semaines : bornes de l'API")
	_check(int(weeks.value) == int(ranges["weeks"][2]), "semaines : valeur par défaut de l'API")
	_check(products.min_value == ranges["products"][0] and products.max_value == ranges["products"][1], "produits : bornes de l'API")
	var sector: Dictionary = (options["themes"] as Array)[themes.selected]
	var info := (home.get("_theme_info") as Label).text
	_check(info.contains(str(sector["description"])) and info.contains(str(sector["products"][0])), "description du secteur et ses produits")
	var status := home.get("_status") as Label
	_check(status.text.is_empty(), "aucun message d'erreur à l'ouverture", status.text)
	_check(await _until(func() -> bool: return Realtime.is_open()) != null, "le WebSocket s'ouvre après la connexion")

	var games := home.get("_games") as VBoxContainer
	var listed: Variant = await _until(func() -> bool: return not _children(games).is_empty())  # la liste arrive après les options
	_check(listed != null, "la liste des business games est affichée (même vide)")
	return true


## Choix du pack : format de `packs[]`, limites au format de `ranges`, un formulaire par pack avec ses options ; revient à l'atelier.
func _check_pack_choice(home: Control) -> void:
	var options: Dictionary = home.get("_options")
	var packs: Array = options.get("packs", [])
	if not _check(not packs.is_empty(), "options : « packs » non vide"):
		return
	_check(packs[0]["id"] == "atelier" and packs[0]["limits"] == options["ranges"], "le pack atelier vient en premier avec les limites de « ranges »")
	for pack: Dictionary in packs:
		var missing: Array[String] = []
		for key in ["id", "label", "description", "domain", "engine", "params", "themes", "modules", "extra_agents", "tones", "difficulties", "events", "limits"]:
			if not pack.has(key):
				missing.append(key)
		_check(missing.is_empty(), "pack %s : toutes les clés présentes" % pack["id"], ", ".join(missing))
		for key in ["weeks", "products"]:
			var bounds: Array = pack["limits"].get(key, [])
			_check(bounds.size() == 3 and bounds[0] <= bounds[2] and bounds[2] <= bounds[1], "pack %s : limites « %s » = [min, max, défaut]" % [pack["id"], key], str(bounds))
	if packs.size() < 2:
		return
	var select := home.get("_pack_select") as OptionButton
	_check(select != null and select.item_count == packs.size(), "liste « Type de jeu » : un choix par pack")
	for index in range(1, packs.size()):
		var pack: Dictionary = packs[index]
		await _select_pack(home, str(pack["id"]))
		var weeks := home.get("_weeks") as SpinBox
		var bounds: Array = pack["limits"]["weeks"]
		_check(weeks.min_value == bounds[0] and weeks.max_value == bounds[1] and int(weeks.value) == int(bounds[2]), "pack %s : semaines aux bornes du pack" % pack["id"])
		_check((home.get("_theme_select") as OptionButton).item_count == (pack["themes"] as Array).size(), "pack %s : ses secteurs" % pack["id"])
		_check((home.get("_module_checks") as Array).size() == (pack["modules"] as Array).size(), "pack %s : ses modules" % pack["id"])
		var controls: Dictionary = home.get("_option_controls")
		for option: Dictionary in pack["params"]:
			var shown := controls.has(option["id"])
			_check(shown, "pack %s : option « %s » dans le formulaire" % [pack["id"], option["label"]])
			if shown and option["type"] == "int":
				var spin := controls[option["id"]] as SpinBox
				_check(spin.min_value == option["min"] and spin.max_value == option["max"] and int(spin.value) == int(option["default"]), "option « %s » : bornes et valeur par défaut du pack" % option["id"])
		_check(controls.size() == (pack["params"] as Array).size(), "pack %s : aucune option en trop" % pack["id"])
	await _select_pack(home, "atelier")
	_check((home.get("_option_controls") as Dictionary).is_empty(), "retour à l'atelier : plus d'option de pack")


## Sélectionne un pack dans la liste « Type de jeu » (le formulaire se reconstruit à l'image suivante).
func _select_pack(home: Control, pack_id: String) -> void:
	var packs: Array = (home.get("_options") as Dictionary).get("packs", [])
	var index := _index_of(packs, pack_id)
	if packs.size() > 1 and int(home.get("_pack_index")) != index:
		_pick(home.get("_pack_select") as OptionButton, index)
		await _frames(3)


## `--buildings=n` : le formulaire n'a pas de champ « bâtiments », le jeu est donc créé par POST /games (mêmes clés que le
## formulaire, plus `buildings`) ; un refus de l'API (borne du pack, 422) est un échec explicite.
func _generate_campus(home: Control, params: Dictionary) -> Dictionary:
	if not _check(_pack == "usine" and (_buildings == 0 or (_buildings >= 2 and _buildings <= 3)), "--buildings=%d : exige --pack=usine et 2 ou 3" % _buildings):
		return {}
	var body := {
		"pack": params["pack"], "theme": params["theme"], "modules": params["modules"], "extra_agents": params["agents"],
		"agent_tone": params["tone"], "difficulty": params["difficulty"], "events": params["events"], "weeks": params["weeks"],
		"products": _products if _products > 0 else params["products"], "options": params["options"], "company_name": params["company"],
		"players_min": params["players"][0], "players_max": params["players"][1],
	}
	if _buildings > 0:
		body["buildings"] = _buildings
	if _clients > 0:
		body["clients"] = _clients
	var res := await _raw(_trainer, HTTPClient.METHOD_POST, "/api/v1/games", body, 120.0)
	if not _check(res["ok"], "création du jeu usine avec %d bâtiments" % _buildings, "refusée par l'API (%s) : limits.buildings du pack usine ?" % res["error"]):
		return {}
	var title := str(res["data"]["title"])
	var detail := await _find_game(_trainer, title)
	if not _check(not detail.is_empty(), "le jeu est dans GET /games", title):
		return {}
	if _buildings > 0:
		_check(int(detail["spec"]["params"]["buildings"]) == _buildings, "paramètre buildings conservé dans la spec")
	if _clients > 0:
		_check(int(detail["spec"]["params"]["clients"]) == _clients, "paramètre clients conservé dans la spec")
	await _check_generated(detail, params)
	await home.call("_load_games")
	await _frames(2)
	return detail


## Remplit le formulaire (cases, listes, nombres, nom) puis clique « Générer » ; renvoie le détail API du jeu créé.
func _generate(home: Control, params: Dictionary) -> Dictionary:
	_pick(home.get("_mode_select") as OptionButton, 0)  # mode « paramètres » : masqué à l'écran (défaut : IA)
	await _frames(2)
	await _select_pack(home, str(params.get("pack", "atelier")))
	_fill_form(home, params)
	var options: Dictionary = home.call("_current_pack")  # les choix du pack sélectionné (le pack atelier : les clés d'origine)
	var sector: Dictionary = (options["themes"] as Array)[_index_of(options["themes"], params["theme"])]
	var info := (home.get("_theme_info") as Label).text
	_check(info.contains(str(sector["description"])), "le choix du secteur met à jour sa description")
	var status := home.get("_status") as Label
	var button := home.get("_generate_button") as Button
	status.text = ""
	if not _click(button, "bouton « Générer »"):
		return {}
	_check(button.disabled, "le bouton est désactivé pendant la génération")
	var done: Variant = await _until(func() -> bool: return not button.disabled and not status.text.is_empty(), 60.0)
	if not _check(done != null, "la génération se termine"):
		return {}
	if not _check(status.text.begins_with("Business game prêt"), "message de succès", status.text):
		return {}
	var company: String = params.get("company", "")
	var title := "%s · %s" % [company, sector["label"]]
	var detail := await _find_game(_trainer, title)
	if not _check(not detail.is_empty(), "le jeu est dans GET /games", title):
		return {}
	title = str(detail["title"])
	var autopilot: Dictionary = detail["review"]["autopilot"]
	_check(status.text.contains("OTIF moyen %s %%" % GameText.number(autopilot["otif_mean"])), "le message affiche la partie de référence de l'API")
	_check(status.text.contains(GameText.money(autopilot["final_cash"])), "le message affiche la trésorerie finale de référence")
	var row: Variant = await _until(func() -> Variant: return _game_row(home, title))
	_check(row != null, "le jeu apparaît dans la liste", title)
	if row != null:
		var texts := _texts(row as Node)
		_check(texts.any(func(text: String) -> bool: return text == "prêt" or text.ends_with("[prêt]")), "état « prêt » affiché", str(texts))
		_check(_button(row as Node, "Lancer une session") != null, "bouton « Lancer une session » sur un jeu prêt")
	await _check_generated(detail, params)
	return detail


func _check_generated(detail: Dictionary, params: Dictionary) -> void:
	var spec: Dictionary = detail["spec"]
	var applied: Dictionary = spec["params"]
	_check(detail["status"] == "ready", "statut API « ready »")
	_check(applied["theme"] == params["theme"], "secteur envoyé : %s" % params["theme"])
	var modules: Array = params["modules"]
	var sent_modules: Array = applied["modules"]
	sent_modules.sort()
	var wanted: Array = modules.duplicate()
	wanted.sort()
	_check(sent_modules == wanted, "modules envoyés : %s" % ", ".join(wanted))
	var agents: Array = params["agents"]
	var sent_agents: Array = applied["extra_agents"]
	sent_agents.sort()
	var wanted_agents: Array = agents.duplicate()
	wanted_agents.sort()
	_check(sent_agents == wanted_agents, "agents en plus envoyés : %s" % ", ".join(wanted_agents))
	_check(applied["agent_tone"] == params["tone"], "caractère des agents : %s" % params["tone"])
	_check(applied["difficulty"] == params["difficulty"], "difficulté : %s" % params["difficulty"])
	_check(applied["events"] == params["events"], "aléas : %s" % params["events"])
	_check(int(applied["weeks"]) == int(params["weeks"]) and int(spec["meta"]["weeks"]) == int(params["weeks"]), "durée : %d semaines" % params["weeks"])
	var n_products := _products if _products > 0 else int(params["products"])  # --products l'emporte sur le formulaire
	_check(int(applied["products"]) == n_products and (spec["products"] as Array).size() == n_products, "%d produits" % n_products)
	_check((spec["modules"] as Array).size() == modules.size(), "%d modules dans la spec" % modules.size())
	if params.has("pack"):
		_check(applied["pack"] == params["pack"] and spec["meta"]["pack"] == params["pack"], "pack envoyé : %s" % params["pack"])
		for key: String in params.get("options", {}):
			_check(applied["options"].get(key) == params["options"][key], "option du pack « %s » : %s" % [key, params["options"][key]])
	if params.get("pack", "atelier") in FACTORY_PACKS:  # un agent parlant par département (10, 13 avec la finance) + les agents en plus, plus des figurants
		var raw := await _raw(_trainer, HTTPClient.METHOD_GET, "/api/v1/games/options")  # gabarit attendu : minimum de limits.buildings du pack
		var pack_entry: Array = (raw["data"]["packs"] as Array).filter(func(p: Dictionary) -> bool: return p["id"] == params["pack"])
		var min_buildings := int(pack_entry[0]["limits"]["buildings"][0]) if not pack_entry.is_empty() and pack_entry[0]["limits"].has("buildings") else 0
		var talking := 10 + (3 if _pack == "finance_entreprise" else 0)
		_check((spec["agents"] as Array).size() == talking + agents.size(), "%d agents dans la spec (%d départements + en plus)" % [talking + agents.size(), talking])
		_check((spec["factory"]["crew"] as Array).size() > 0 and spec["world"]["template"] == ("campus" if _buildings > 0 or min_buildings >= 2 else "usine"), "spec usine : figurants et gabarit du monde")
		_check(maxi(int(spec["params"]["options"]["lines"]), n_products if _products > 0 else 0) == (spec["lines"] as Array).size(), "une ligne de la spec par ligne demandée (au moins une par produit)")
	else:
		_check((spec["agents"] as Array).size() == modules.size() + agents.size(), "%d agents dans la spec (modules + en plus)" % (modules.size() + agents.size()))
	var role_ids: Array = (spec["roles"] as Array).map(func(r: Dictionary) -> String: return r["id"])
	if params.get("pack", "atelier") in FACTORY_PACKS:  # T7 : les rôles du pack s'ajoutent à ceux des modules
		_check((spec["modules"] as Array).all(func(m: Dictionary) -> bool: return m["role_id"] in role_ids), "le rôle de chaque module est dans la spec")
	else:
		_check(role_ids.size() == modules.size(), "un rôle par module")
	_check(int(spec["meta"]["players"]["min"]) == int(params["players"][0]) and int(spec["meta"]["players"]["max"]) == int(params["players"][1]), "joueurs : %d à %d" % params["players"])
	var company: String = params.get("company", "")
	if not company.is_empty():
		_check(spec["meta"]["company"] == company, "nom de l'entreprise conservé tel quel")
	_check(detail["review"]["autopilot"] is Dictionary and not (detail["review"]["autopilot"] as Dictionary).is_empty(), "partie de référence en pilote automatique")


func _read_game(home: Control, game: Dictionary, params: Dictionary) -> void:
	var row: Variant = _game_row(home, str(game["title"]))
	if not _check(row != null, "ligne du jeu dans la liste"):
		return
	if not _click(_button(row as Node, "Relire"), "bouton « Relire »"):
		return
	var dialog: Variant = await _until(func() -> Variant: return _dialog(home))
	if not _check(dialog != null, "la fenêtre de relecture s'ouvre"):
		return
	var window := dialog as AcceptDialog
	_check(window.title == str(game["title"]), "titre de la fenêtre = titre du jeu")
	var text := _parsed(window)
	var spec: Dictionary = game["spec"]
	_check(not text.is_empty(), "le texte de relecture n'est pas vide")
	_check(text.contains(str(params.get("company", spec["meta"]["company"]))), "le nom de l'entreprise s'affiche tel quel, crochets compris")
	_check(text.contains("Partie de référence (pilote automatique)"), "partie de référence")
	_check(text.contains(str(spec["meta"]["pitch"]).left(40)), "contexte du jeu")
	for module: Dictionary in spec["modules"]:
		_check(text.contains(str(module["title"])), "module « %s » relu" % module["title"])
	for agent: Dictionary in spec["agents"]:
		_check(text.contains(str(agent["name"])) and text.contains(str(agent["personality"]["label"])), "agent « %s » relu" % agent["name"])
	for product: Dictionary in spec["products"]:
		_check(text.contains(str(product["name"])), "produit « %s » relu" % product["name"])
	for section in ["Objectifs", "Modules et rôles", "Agents", "Aléas possibles", "Notions et sources"]:
		_check(text.contains(section), "section « %s »" % section)
	var leak := _bbcode_leak(text, str(spec["meta"]["company"]))
	_check(leak.is_empty(), "aucune balise BBCode visible dans la relecture", leak)
	_check(_button(window, "Exporter la spec") != null and _button(window, "Remplacer par un fichier") != null, "actions d'export et de remplacement proposées")
	_close_dialog(window)
	await _frames(2)
	_check(_dialog(home) == null, "la fenêtre se ferme")


## Importer une spec exportée, puis la remplacer (mêmes appels que les boutons, sans boîte de fichier native).
func _import_and_replace(home: Control, game: Dictionary) -> void:
	var path := "user://flow_test_spec.json"
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(game["spec"], "  "))
	file.close()
	var status := home.get("_status") as Label
	status.text = ""
	await home.call("_send_spec", path, "/api/v1/games/import", false)
	_check(status.text.begins_with("Spec enregistrée"), "import d'une spec JSON", status.text)
	status.text = ""
	await home.call("_send_spec", path, "/api/v1/games/%s/spec" % game["id"], true)
	_check(status.text.begins_with("Spec enregistrée"), "remplacement de la spec d'un jeu existant", status.text)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	await _frames()
	var twins := 0
	for row in _children(home.get("_games") as Node):
		if _row_has_title(row, str(game["title"])):
			twins += 1
	_check(twins == 2, "la liste montre le jeu et son import (%d lignes)" % twins)
	status.text = ""
	await home.call("_send_spec", "user://absent.json", "/api/v1/games/import", false)
	_check(not status.text.is_empty(), "un fichier illisible est signalé", status.text)


func _create_lobby_from_list(home: Control, game: Dictionary) -> Control:
	var row: Variant = _game_row(home, str(game["title"]))
	if not _check(row != null, "ligne du jeu dans la liste"):
		return null
	if not _click(_button(row as Node, "Lancer une session"), "bouton « Lancer une session »"):
		return null
	var dialog: Variant = await _until(func() -> Variant: return _dialog(home))
	if not _check(dialog != null, "la fenêtre « Nom de la session » s'ouvre"):
		return null
	var window := dialog as ConfirmationDialog
	var edit := window.find_children("*", "LineEdit", true, false)[0] as LineEdit
	_check(edit.text.begins_with(str(game["title"])), "nom proposé : titre du jeu + date", edit.text)
	_check(edit.text.ends_with(Time.get_date_string_from_system()), "nom proposé : date du jour")
	edit.text = "QA flux %d" % (Time.get_ticks_msec() % 100000)
	var lobby_name := edit.text
	window.get_ok_button().pressed.emit()
	var screen := await _wait_screen(LOBBY_SCRIPT)
	if not _check(screen != null, "la salle du lobby s'affiche"):
		return null
	var view := Session.lobby
	_check(view.get("name") == lobby_name, "lobby créé avec le nom saisi", str(view.get("name")))
	_check(str(view.get("join_code", "")).length() == 6, "code d'accès à 6 caractères", str(view.get("join_code")))
	_check(view.get("is_manager") == true, "le formateur pilote son lobby")
	var server := await _raw(_trainer, HTTPClient.METHOD_GET, "/api/v1/lobbies/%s" % view["id"])
	_check(server["ok"] and server["data"]["spec"]["meta"]["title"] == game["title"], "le lobby porte la spec du jeu (GET /lobbies/{id})")
	return screen


func _lobby_waiting_then_start(lobby: Control, game: Dictionary) -> bool:
	var view := Session.lobby
	var spec := Session.spec()
	_check((lobby.get("_title") as Label).text.contains(str(view["name"])) and (lobby.get("_subtitle") as Label).text.contains(str(game["title"])), "titre : lobby et business game")
	_check((lobby.get("_pitch") as Label).text == spec["meta"]["pitch"], "présentation du jeu")
	var code := lobby.get("_code") as Label
	_check(code.visible and code.text == "Code d'accès : %s" % view["join_code"], "code d'accès affiché au formateur", code.text)
	var week_text := _parsed(lobby.get("_week") as Node)
	_check(week_text.contains("En attente du lancement") and week_text.contains(str(spec["meta"]["company"])), "état : en attente du lancement", week_text)
	_check(_parsed(lobby.get("_kpis") as Node).contains("Trésorerie"), "indicateurs affichés")
	_check((lobby.get("_start_button") as Button).visible, "bouton « Lancer la partie » visible")
	_check(not (lobby.get("_advance_button") as Button).visible, "« Simuler la semaine » masqué avant le lancement")
	_check(not (lobby.get("_debrief_button") as Button).visible, "débrief masqué avant la première semaine")
	_check((lobby.get("_enter_button") as Button).text == "Observer %s 3D" % GameText.world_noun(spec), "le formateur observe l'atelier")
	_check(_buttons(lobby, "Prendre ce rôle").is_empty(), "pas de choix de rôle pour le formateur (il voit au plus le plan)")
	_check(_texts(lobby.get("_members") as Node).has("Aucun participant"), "aucun participant au départ")

	var before := _ws_states
	_check(_click(lobby.get("_start_button") as Button, "bouton « Lancer la partie »"), "lancement demandé")
	var running: Variant = await _until(func() -> bool: return Session.state().get("status") == "running")
	if not _check(running != null, "la partie passe en cours"):
		return false
	var announced: Variant = await _until(func() -> bool: return (lobby.get("_status") as Label).text.begins_with("Partie lancée"))  # le WebSocket peut devancer la réponse HTTP
	_check(announced != null, "message de lancement", (lobby.get("_status") as Label).text)
	_check(not (lobby.get("_start_button") as Button).visible and (lobby.get("_advance_button") as Button).visible, "boutons : lancer masqué, simuler visible")
	_check((lobby.get("_advance_button") as Button).text == "Simuler la semaine 1", "libellé « Simuler la semaine 1 »", (lobby.get("_advance_button") as Button).text)
	_check(_parsed(lobby.get("_week") as Node).contains("Semaine 1 / %d" % int(spec["meta"]["weeks"])), "état : semaine 1 en cours")
	_check(await _until(func() -> bool: return _ws_states > before, WS_WAIT_S) != null, "le WebSocket relaie l'état (lobby.state)")
	var server := await _raw(_trainer, HTTPClient.METHOD_GET, "/api/v1/lobbies/%s" % view["id"])
	_check(server["data"]["state"]["status"] == "running" and server["data"]["status"] == "running", "API : lobby en cours")
	return true


## Tablette sur un lobby fabriqué (deux départements, mon rôle dans « prod ») : le droit est celui de engine.act.
func _check_tablet_roles() -> void:
	var module := func(id: String) -> Dictionary: return {"id": id, "title": id, "description": "d", "role_id": "r_" + id, "actions": [{"id": "a", "label": "Agir", "fields": []}]}
	var spec := {
		"departments": [{"id": "prod", "label": "Production"}, {"id": "ach", "label": "Achats"}],
		"modules": [module.call("prod"), module.call("ach")],
		"roles": [{"id": "r_prod", "title": "Chef de production", "module_id": "prod", "department_id": "prod"}, {"id": "r_ach", "title": "Acheteur", "module_id": "ach", "department_id": "ach"}],
		"panels": [], "tools": [],
	}
	var alerts := [
		{"id": "a1", "level": "warning", "department_id": "ach", "module_id": "ach", "text": "Stock bas", "action": {"module_id": "ach", "action_id": "a", "values": {}}},
		{"id": "a2", "level": "warning", "department_id": "prod", "module_id": "prod", "text": "Ligne arrêtée", "action": {"module_id": "prod", "action_id": "a", "values": {}}}]
	var saved := Session.lobby
	Session.lobby = {"id": "fixture", "name": "Exemple", "spec": spec, "state": {"status": "running", "week": 1, "weeks": 5, "alerts": alerts}, "is_manager": false, "my_role": "r_prod", "members": []}
	_check(Session.module_block("prod").is_empty(), "mon module : aucune raison de blocage")
	_check(Session.module_block("ach").contains("Acheteur"), "module d'un autre rôle : refus nommant le rôle", Session.module_block("ach"))
	var tablet := (load("res://scenes/tablet/tablet.tscn") as PackedScene).instantiate() as GmixTablet
	tablet.instant = true
	tablet.action_builder = func(parent: Node, mod: Dictionary, _action: Dictionary) -> void: parent.add_child(_form_stub(mod))
	add_child(tablet)
	tablet.open()
	var tabs: Array = tablet.call("_tabs").map(func(tab: Array) -> String: return tab[0])
	_check("dept:prod" in tabs and "dept:ach" in tabs and not tabs.any(func(id: String) -> bool: return id.begins_with("module:")), "une page par département", str(tabs))
	tablet.select_tab("decisions")
	_check(_button(tablet, "● Production") != null and _button(tablet, "Achats") != null, "point devant mon département seulement")
	spec["modules"].append(module.call("orph"))  # module sans rôle de département : garde sa page
	var orphan_tabs: Array = tablet.call("_tabs").map(func(tab: Array) -> String: return tab[0])
	_check("module:orph" in orphan_tabs and orphan_tabs.count("dept:prod") == 1, "module orphelin : sa page module", str(orphan_tabs))
	spec["modules"].pop_back()
	tablet.select_tab("dept:prod")
	_check(_button(tablet, "Faire") != null and not _button(tablet, "Faire").disabled, "page active : « Faire » de mon module actif")
	_check(_button(tablet, "Agir prod") != null and not _button(tablet, "Agir prod").disabled, "page active : formulaire ouvert")
	_check(_buttons(tablet, "Faire").size() == 1, "page active : seule l'alerte de ce département")
	tablet.select_tab("dept:ach")
	_check(_button(tablet, "Faire") != null and _button(tablet, "Faire").disabled, "page en lecture seule : « Faire » grisé")
	_check(_button(tablet, "Agir ach") != null and _button(tablet, "Agir ach").disabled, "page en lecture seule : formulaire fermé")
	tablet.select_tab("dashboard")
	_check(_button(tablet, "Voir les alertes") != null and _buttons(tablet, "Faire").is_empty(), "vue générale : résumé sans actions directes")
	tablet.select_tab("decisions")
	_check(_buttons(tablet, "Faire").size() == 2, "interventions : les deux alertes accessibles")
	Session.lobby["my_role"] = null
	_check(Session.module_block("prod").contains("Choisissez un rôle"), "sans rôle : « Choisissez un rôle »")
	Session.lobby["is_manager"] = true
	_check(Session.module_block("ach").is_empty(), "formateur : tout actionnable")
	tablet.queue_free()
	Session.lobby = saved


## Bouton factice d'un formulaire de module, ouvert ou fermé comme le fait le HUD (raison de Session.module_block).
func _form_stub(mod: Dictionary) -> Button:
	var button := Button.new()
	button.text = "Agir %s" % mod["id"]
	button.disabled = not Session.module_block(str(mod["id"])).is_empty()
	return button


func _check_round_bar(lobby: Control) -> void:
	var bar: Node = null
	for node in lobby.find_children("*", "VBoxContainer", true, false):
		if node is GmixRoundBar:
			bar = node
	if not _check(bar != null and (bar as Control).visible, "barre d'appel visible pour le formateur"):
		return
	var host := bar.get_parent()
	_check(not Session.round_view().get("paused", true), "partie non en pause au départ")
	if not _click(_button(bar, "Mettre en pause"), "bouton « Mettre en pause »"):
		return
	_check(await _until(func() -> bool: return Session.round_view().get("paused", false)) != null, "la pause est enregistrée (round.paused)")
	if not _click(_button(bar, "Reprendre la partie"), "bouton « Reprendre la partie »"):
		return
	_check(await _until(func() -> bool: return not Session.round_view().get("paused", true)) != null, "la reprise est enregistrée")
	var events: Array = Session.spec().get("events", [])
	if events.is_empty():
		print("  aucun aléa dans la spec : déclenchement non testé")
		return
	var chosen: Dictionary = events[0]
	if not _click(_button(bar, "Déclencher l'aléa"), "bouton « Déclencher l'aléa »"):
		return
	var dialog: Variant = await _until(func() -> Variant: return _dialog(host))
	if not _check(dialog != null, "aléa : confirmation demandée"):
		return
	(dialog as ConfirmationDialog).get_ok_button().pressed.emit()
	var seen: Variant = await _until(func() -> bool: return (Session.state().get("event") as Dictionary).get("id") == chosen["id"] if Session.state().get("event") is Dictionary else false)
	_check(seen != null, "l'aléa choisi est dans state.event", str(Session.state().get("event")))


# --- monde 3D --------------------------------------------------------------------------------------------------


func _enter_world(lobby: Control) -> Node:
	var old_id := get_tree().current_scene.get_instance_id()
	if not _click(lobby.get("_enter_button") as Button, "bouton « Observer l'atelier 3D »"):
		return null
	var world: Variant = await _until(
		func() -> Variant:
			var scene := get_tree().current_scene
			return scene if scene != null and scene.get_instance_id() != old_id and scene.scene_file_path == WORLD else null,
		60.0
	)
	await _frames(3)
	_check(world != null, "la scène du monde est chargée")
	return world as Node


func _hud_of(world: Node) -> GmixHud:
	return world.get("_hud") as GmixHud


## Clic sur une zone de département (ADR 0012 §3) : la tablette s'ouvre sur la page `dept:<id>`.
func _check_zone_click(world: Node) -> void:
	var departments: Array = Session.spec().get("departments", [])
	if departments.is_empty():
		print("  clic de zone ignoré : ce pack n'a pas de départements")
		return
	var hud := _hud_of(world)
	var rect := GmixFactoryState.area_rect(departments[0]["area"])
	world.call("_on_ground_clicked", Vector3(rect.get_center().x, 0.0, rect.get_center().y))
	await _frames(3)
	var tablet := hud.get("_tablet") as GmixTablet
	_check(hud.is_tablet_open(), "clic sur la zone « %s » : la tablette s'ouvre" % departments[0]["label"])
	_check(str(tablet.get("_tab")) == "dept:" + str(departments[0]["id"]), "clic sur la zone : page dept:%s" % departments[0]["id"], str(tablet.get("_tab")))
	tablet.close()
	await _frames(3)
	# Joueur dans la zone : un second clic dans la même zone ne rouvre pas la tablette.
	var player := world.get("_player") as Node3D
	player.global_position = Vector3(rect.get_center().x, player.global_position.y, rect.get_center().y)
	world.call("_on_ground_clicked", Vector3(rect.get_center().x, 0.0, rect.get_center().y))
	await _frames(3)
	_check(not hud.is_tablet_open(), "second clic dans la même zone : la tablette ne se rouvre pas")


## Débrief J3 : verdicts et courbes par critère (`criteria[].series`), causes en trois colonnes. Sans `series` (backend
## plus ancien) : trace sans courbe, sans échec.
func _check_debrief_view(root: Node, report: Dictionary) -> void:
	var text := _all_text(root)
	var sections: Array = ["Objectifs", "À retenir", "Notions et sources"]
	if not (report.get("log", []) as Array).is_empty():
		sections.append_array(["Causes", "Vos décisions", "Pilote automatique", "Ce que le hasard a imposé"])
	for section: String in sections:
		_check(text.contains(section), "débrief : « %s »" % section)
	var criteria: Array = report.get("criteria", [])
	var charts := root.find_children("*", "Control", true, false).filter(func(node: Node) -> bool: return node is GmixPanelView.LineChart)
	var with_series := criteria.filter(func(c: Dictionary) -> bool: return c.get("series") is Array and not (c["series"] as Array).is_empty())
	if with_series.size() < criteria.size():
		print("  NOTE : %d critère(s) sans `series` dans l'API : débrief sans courbe pour eux" % (criteria.size() - with_series.size()))
	_check(charts.size() == with_series.size(), "débrief : une courbe par critère avec série (%d)" % with_series.size(), str(charts.size()))
	for c: Dictionary in with_series:
		_check(c.get("final") == null or is_equal_approx(float((c["series"] as Array)[-1]), float(c["final"])), "débrief : series[-1] == final (%s)" % c["id"])
	var bottlenecks: Array = report.get("bottlenecks", [])
	if _pack == "usine":
		_check(not bottlenecks.is_empty(), "débrief usine : l'API transmet des goulots", str(report.keys()))
	if not bottlenecks.is_empty():
		print("  goulots vérifiés : %d" % bottlenecks.size())
		_check(text.contains("Pannes et arrêt des goulots"), "débrief : section des goulots")
		for b: Dictionary in bottlenecks:
			_check(text.contains(str(b["label"])), "débrief : goulot « %s »" % b["label"])
	for c: Dictionary in criteria:
		_check(text.contains(str(c["label"])), "débrief : critère « %s »" % c["label"])
	_check(_bbcode_leak(text, str(Session.spec()["meta"]["company"])).is_empty(), "débrief : aucune balise visible", _bbcode_leak(text, ""))


func _all_text(root: Node) -> String:
	var out := PackedStringArray([_parsed(root)])
	for node in root.find_children("*", "Label", true, false):
		out.append((node as Label).text)
	return "
".join(out)


func _check_world(world: Node) -> void:
	var spec := Session.spec()
	var hud := _hud_of(world)
	_check(hud != null, "le HUD est construit")
	var agents := world.get("_agents") as Array
	_check(agents.size() == (spec["agents"] as Array).size(), "un PNJ par agent de la spec (%d)" % agents.size())
	var refs := world.get("_refs") as Dictionary
	var factory := GmixFactoryState.is_factory(spec)
	var wanted: Array[String] = ["dock_in", "dock_out", "kpi"]
	if factory:  # usine : une machine et une table par machine, une zone par département, le quai et les stocks
		wanted = ["kpi", "dock", "pf"]
		for machine: Dictionary in spec["factory"]["machines"]:
			wanted.append("machine:" + str(machine["id"]))
			wanted.append("buffer:" + str(machine["id"]))
		for department: Dictionary in spec["departments"]:
			wanted.append("dept:" + str(department["id"]))
		for component: Dictionary in spec["components"]:
			wanted.append("mp:" + str(component["id"]))
	else:
		for product: Dictionary in spec["products"]:
			wanted.append("stock:" + str(product["id"]))
		for component: Dictionary in spec["components"]:
			wanted.append("component:" + str(component["id"]))
		for line: Dictionary in spec["lines"]:
			wanted.append("line:" + str(line["id"]))
	for ref in wanted:
		_check(refs.has(ref), "objet animé « %s » présent dans le monde" % ref)
	if factory:
		_check_factory_world(world as GmixWorld)
	var missing: Array[String] = []
	for item: Dictionary in spec["world"]["objects"]:
		if item["asset"] != STAND_IN and world.call("_scene", item["asset"]) == null:
			missing.append(str(item["asset"]))
	for agent: Dictionary in spec["agents"]:
		if world.call("_scene", agent["character"]) == null:
			missing.append(str(agent["character"]))
	_check(missing.is_empty(), "tous les assets de la spec existent au catalogue Godot", ", ".join(missing))
	var player := world.get("_player") as GmixPlayer
	_check(player != null and is_equal_approx(player.position.x, spec["world"]["spawn"][0]) and is_equal_approx(player.position.z, spec["world"]["spawn"][1]), "le joueur apparaît au point de départ de la spec")
	var week := _parsed(hud.get("_week") as Node)
	_check(week.contains("Semaine %d / %d" % [int(Session.state().get("week", 1)), int(spec["meta"]["weeks"])]) and week.contains(str(spec["meta"]["company"])), "HUD : semaine et entreprise", week)
	_check(_parsed(hud.get("_kpis") as Node).contains("OTIF"), "HUD : indicateurs")
	_check((hud.get("_role") as Label).text.contains("accès complet"), "HUD : accès du formateur indiqué", (hud.get("_role") as Label).text)
	var screen: Variant = refs.get("kpi")
	if screen != null:
		_check(str((screen as Node).get("title")) == "Semaine %d / %d" % [int(Session.state().get("week", 1)), int(spec["meta"]["weeks"])], "écran des indicateurs synchronisé")
	if factory:
		return
	for line: Dictionary in Session.state()["lines"]:
		var node: Variant = refs.get("line:" + str(line["id"]))
		if node != null:
			_check(str((node as Node).get("state")) == str(line["status"]), "voyant de la ligne %s = %s" % [line["id"], line["status"]])


## Monde usine : hall de la taille de la spec, une zone par département, voyants des machines et tables d'attente de
## l'état public, un figurant par membre de `crew`, agents et figurants à l'état de `state.factory.agents`.
func _check_factory_world(world: GmixWorld) -> void:
	var spec := Session.spec()
	var state := Session.state()
	var hall: Vector2 = world.get("_hall")
	_check(is_equal_approx(hall.x, spec["world"]["size"][0]) and is_equal_approx(hall.y, spec["world"]["size"][1]), "hall de la taille de spec.world.size (%s)" % hall)
	var refs := world.get("_refs") as Dictionary
	for department: Dictionary in spec["departments"]:
		var zone: Node = refs.get("dept:" + str(department["id"]))
		if zone != null:
			var area: Array = department["area"]
			var size: Vector2 = zone.get("size")
			_check(is_equal_approx(size.x, float(area[2]) - float(area[0])) and is_equal_approx(size.y, float(area[3]) - float(area[1])), "zone « %s » : taille de son area" % department["label"])
			_check(str(zone.get("title")) == str(department["label"]), "zone « %s » : étiquette" % department["label"])
	for machine: Dictionary in state["factory"]["machines"]:
		var node: Node = refs.get("machine:" + str(machine["id"]))
		if node != null:
			_check(str(node.get("state")) == str(machine["state"]), "machine %s : voyant = %s" % [machine["id"], machine["state"]])
		var table: Node = refs.get("buffer:" + str(machine["id"]))
		if table != null:
			_check(int(table.get("capacity")) == int(machine["buffer_max"]), "table de %s : capacité %d" % [machine["id"], int(machine["buffer_max"])])
	var crew := world.get("_crew") as Array
	_check(crew.size() == (spec["factory"]["crew"] as Array).size(), "un figurant par membre de spec.factory.crew (%d)" % crew.size())
	for npc: GmixNpc in (world.get("_agents") as Array) + crew:
		var entry := GmixFactoryState.agent(state, str(npc.data["id"]))
		if not entry.is_empty():
			_check(npc.activity == str(entry["state"]), "%s : état « %s »" % [npc.data["id"], entry["state"]])


## Campus (spec.world.template == "campus") : autant de bâtiments, de pièces et de portes instanciés que la spec en déclare,
## murs de façade posés, caméra qui cadre `bounds`, un clic de zone par département logé dans une pièce.
func _check_campus(world: GmixWorld) -> void:
	var spec := Session.spec()
	var buildings: Array = spec["world"]["buildings"]
	var rooms: Array = spec["world"]["rooms"]
	var doors := buildings.size()
	for room: Dictionary in rooms:
		doors += (room["doors"] as Array).size()
	_check((world.get("_buildings") as Array).size() == buildings.size(), "campus : %d bâtiment(s) construit(s)" % buildings.size())
	_check((world.get("_rooms_built") as Dictionary).size() == rooms.size(), "campus : %d pièce(s) construite(s)" % rooms.size())
	_check((world.get("_doors") as Array).size() == doors, "campus : %d porte(s) posée(s) (entrées et portes de pièces)" % doors, str((world.get("_doors") as Array).size()))
	_check((world.get("_walls") as Array).size() >= 4 * buildings.size(), "campus : murs en modules (%d)" % (world.get("_walls") as Array).size())
	var bounds := GmixFactoryState.area_rect(spec["world"]["bounds"])
	_check(world.sims_view().bounds == bounds, "campus : la caméra Sims est bornée par world.bounds")
	_check(world.sims_view().distance_max * 1.15 >= (world.call("_campus_rect") as Rect2).size.x, "campus : la caméra peut s'éloigner assez pour cadrer la rangée")
	for room: Dictionary in rooms:
		var area := GmixFactoryState.area_rect(room["area"])
		var inside: String = world.call("_zone_at", Vector3(area.get_center().x + 0.3, 0.0, area.get_center().y + 0.3))
		_check((room["department_ids"] as Array).has(inside), "campus : un clic dans la pièce %s ouvre son département (%s)" % [room["id"], inside])


## Ouvre chaque poste de la spec ; avec `forms`, valide chaque formulaire d'action avec ses valeurs par défaut.
func _visit_stations(world: Node, forms: bool) -> void:
	var hud := _hud_of(world)
	var spec := Session.spec()
	var visited := 0
	for station: Dictionary in spec["stations"]:
		await _visit_station(hud, station, forms)
		visited += 1
	_check(visited == (spec["stations"] as Array).size(), "%d postes visités" % visited)
	hud.close_panels()


func _visit_station(hud: GmixHud, station: Dictionary, forms: bool) -> void:
	var spec := Session.spec()
	var id := str(station["id"])
	hud.open_station(station)
	await _frames(2)
	var panel := (hud.get("_panels") as Dictionary)["station"] as Control
	if not _check(panel.visible and hud.is_modal(), "poste %s : panneau ouvert" % id):
		return
	_check((hud.get("_station_title") as Label).text == station["label"], "poste %s : titre « %s »" % [id, station["label"]])
	var info := _parsed(hud.get("_station_info") as Node)
	_check(not info.is_empty(), "poste %s : informations affichées" % id)
	var leak := _bbcode_leak(info, "")
	_check(leak.is_empty(), "poste %s : aucune balise visible" % id, leak)
	_check_station_numbers(station, info)
	var actions := hud.get("_station_actions") as VBoxContainer
	var module_ids: Array = station["modules"]
	if module_ids.is_empty():
		var message := _texts(actions)
		var expects: bool = station["kind"] != "ecran_kpi" and station["kind"] != "rack_produit"
		_check(message.any(func(t: String) -> bool: return t.contains("géré automatiquement")) == expects, "poste %s : sans module -> %s" % [id, "géré automatiquement" if expects else "rien à décider"])
		_check(_buttons(actions, "Valider").is_empty(), "poste %s : aucun formulaire" % id)
		return
	var todo: Array = []  # [module_id, action_id] dans l'ordre d'affichage
	for module: Dictionary in spec["modules"]:
		if module["id"] in module_ids:
			for action: Dictionary in module["actions"]:
				todo.append([module["id"], action["id"]])
	var buttons := _buttons(actions, "Valider")
	_check(buttons.size() == todo.size(), "poste %s : %d formulaire(s) d'action" % [id, todo.size()], str(buttons.size()))
	if not forms:
		return
	for i in todo.size():
		buttons = _buttons(actions, "Valider")
		if not _check(i < buttons.size(), "poste %s : formulaire %s/%s" % [id, todo[i][0], todo[i][1]]):
			return
		await _submit_form(hud, buttons[i], todo[i][0], todo[i][1])
		await _frames(2)  # le panneau se reconstruit avec le nouvel état


## Clique « Valider » et vérifie la réponse affichée (notification) et le journal du lobby.
func _submit_form(hud: GmixHud, button: Button, module_id: String, action_id: String) -> void:
	var label := "%s/%s" % [module_id, action_id]
	var known := _children(hud.get("_notices") as Node)
	var log_before := (Session.state().get("log", []) as Array).size()
	if not _click(button, "bouton « Valider » (%s)" % label):
		return
	var notice: Variant = await _until(func() -> Variant: return _new_child(hud.get("_notices") as Node, known))
	if not _check(notice != null, "action %s : une notification répond" % label):
		return
	var text := _notice_text(notice as Node)
	var accepted := _notice_color(notice as Node) == Ui.OK
	if not _check(accepted, "action %s acceptée avec ses valeurs par défaut" % label, text):
		return
	_accepted += 1
	var log: Array = Session.state()["log"]
	var last: Dictionary = log.back()
	_check(last["module"] == module_id and last["action"] == action_id and last["summary"] == text, "action %s : le journal du lobby se met à jour" % label, str(last))
	_check(log.size() == mini(15, log_before + 1), "action %s : le journal s'allonge (%d -> %d, plafonné à 15)" % [label, log_before, log.size()])
	_check(last["name"] == Api.user["display_name"], "action %s : signée par le joueur" % label)


func _check_station_numbers(station: Dictionary, info: String) -> void:
	var state := Session.state()
	var ref: Variant = station.get("ref")
	match station["kind"]:
		"rack_produit":
			for stock: Dictionary in state["stocks"]:
				if stock["id"] == ref:
					_check(info.contains(GameText.number(stock["quantity"])), "poste %s : stock %s affiché" % [station["id"], GameText.number(stock["quantity"])])
		"rack_composant":
			for part: Dictionary in state["components"]:
				if part["id"] == ref:
					_check(info.contains(GameText.number(part["quantity"])) and info.contains(GameText.number(part["reorder_point"])), "poste %s : stock et point de commande" % station["id"])
		"ligne":
			for line: Dictionary in state["lines"]:
				if line["id"] == ref:
					_check(info.contains("TRS") and info.contains(GameText.number(line["trs"])), "poste %s : TRS de la ligne" % station["id"])
		"bureau":
			_check(info.contains(GameText.money(state["cash"])), "poste %s : trésorerie affichée" % station["id"])
		"ecran_kpi":
			_check(info.contains("OTIF") and info.contains("Aucune semaine jouée") == (state["history"] as Array).is_empty(), "poste %s : indicateurs et historique" % station["id"])


func _talk_to_agents(world: Node, limit: int) -> void:
	var hud := _hud_of(world)
	var agents: Array = Session.spec()["agents"]
	var count := agents.size() if limit < 0 else mini(limit, agents.size())
	for i in count:
		await _talk_to(hud, agents[i])
	hud.close_panels()


func _talk_to(hud: GmixHud, agent: Dictionary) -> void:
	var id := str(agent["id"])
	var name_ := str(agent["name"])
	await hud.open_dialogue(agent)
	var panel := (hud.get("_panels") as Dictionary)["dialogue"] as Control
	if not _check(panel.visible and hud.is_modal(), "%s : dialogue ouvert" % name_):
		return
	var title := (hud.get("_dialogue_title") as Label).text
	_check(title.contains(name_) and title.contains(str(agent["job"])) and title.contains(str(agent["personality"]["label"])), "%s : nom, métier et caractère" % name_, title)
	_check((hud.get("_dialogue_tasks") as Label).text.contains(str(agent["tasks"][0])), "%s : ses tâches" % name_)
	var opening := _parsed(hud.get("_dialogue_log") as Node)
	var briefing: Dictionary = Session.state()["briefings"].get(id, {})
	var said: Variant = briefing.get("line")
	if said == null and not (briefing.get("facts", []) as Array).is_empty():
		said = briefing["facts"][0]
	_check(opening.contains(name_) and (said == null or opening.contains(str(said))), "%s : première réplique tirée de ses informations de la semaine" % name_, opening)
	var memory_before := (hud.get("_exchanges") as Array).size()

	var input := hud.get("_dialogue_input") as LineEdit
	input.text = MESSAGE
	input.text_submitted.emit(MESSAGE)
	_check(not input.editable, "%s : saisie bloquée pendant la réponse" % name_)
	var answered: Variant = await _until(func() -> bool: return input.editable, TALK_WAIT_S)
	if not _check(answered != null, "%s : une réponse arrive (modèle de dialogue)" % name_):
		return
	var exchanges := hud.get("_exchanges") as Array
	if not _check(exchanges.size() == memory_before + 1, "%s : l'échange s'ajoute au fil" % name_, "%d échanges, notices : %s" % [exchanges.size(), _notice_texts(hud)]):
		return
	var last: Dictionary = exchanges.back()
	var reply := str(last["reply"]).strip_edges()
	_check(not reply.is_empty(), "%s : réponse non vide" % name_, reply)
	_check(last["message"] == MESSAGE and int(last["week"]) == int(Session.state()["week"]), "%s : échange daté de la semaine en cours" % name_)
	var log := _parsed(hud.get("_dialogue_log") as Node)
	_check(log.contains(MESSAGE) and log.contains(reply), "%s : question et réponse visibles" % name_)
	_check(_bbcode_leak(log, "").is_empty(), "%s : aucune balise visible dans le dialogue" % name_, _bbcode_leak(log, ""))
	_check(input.text.is_empty(), "%s : champ vidé après envoi" % name_)

	hud.close_panels()
	await _frames()
	await hud.open_dialogue(agent)  # l'agent se souvient : le fil revient depuis l'API
	var back := hud.get("_exchanges") as Array
	_check(back.size() >= 1 and str(back.back()["message"]) == MESSAGE and str(back.back()["reply"]).strip_edges() == reply, "%s : l'historique revient à la réouverture (mémoire)" % name_)
	_check(_parsed(hud.get("_dialogue_log") as Node).contains(reply), "%s : la réponse mémorisée est affichée" % name_)
	var memory := await _raw(_api_token(), HTTPClient.METHOD_GET, "/api/v1/lobbies/%s/npcs/%s/memory" % [Session.lobby["id"], id])
	_check(memory["ok"] and (memory["data"] as Array).size() >= 1 and memory["data"].back()["message"] == MESSAGE, "%s : l'API garde l'échange (GET /npcs/%s/memory)" % [name_, id])
	hud.close_panels()


## E près d'un PNJ puis d'un poste (focus et invite du monde), Tab (tableau de bord), Échap (menu), débrief du menu.
func _interact_and_panels(world: Node) -> void:
	var hud := _hud_of(world)
	var player := world.get("_player") as GmixPlayer
	var agents := world.get("_agents") as Array
	if not agents.is_empty():
		var npc := agents[0] as GmixNpc
		player.global_position = npc.global_position + Vector3(0, 0, 1.2)
		await _frames(3)
		var prompt := (hud.get("_prompt") as Label).text
		_check(prompt.begins_with("E : parler à %s" % npc.data["name"]), "invite près d'un agent", prompt)
		await _press_action("interact")
		await _frames(2)
		_check(hud.is_modal() and (hud.get("_dialogue_title") as Label).text.contains(str(npc.data["name"])), "E ouvre le dialogue de l'agent")
		hud.close_panels()
	var free_station := _station_far_from_agents(world)
	if not free_station.is_empty():
		var at: Array = free_station["position"]
		player.global_position = Vector3(at[0], 0.1, at[1])
		await _frames(3)
		var prompt := (hud.get("_prompt") as Label).text
		_check(prompt == "E : %s" % free_station["label"], "invite près d'un poste", prompt)
		await _press_action("interact")
		await _frames(2)
		_check(hud.is_modal() and (hud.get("_station_title") as Label).text == free_station["label"], "E ouvre le poste")
		hud.close_panels()
	player.global_position = Vector3(-60, 0.1, -60)  # loin de tout
	await _frames(3)
	_check((hud.get("_prompt") as Label).text.is_empty(), "plus d'invite loin des postes et des agents")

	var state := Session.state()
	await _press_key(KEY_TAB)
	await _frames(2)
	var dashboard := (hud.get("_panels") as Dictionary)["dashboard"] as Control
	_check(dashboard.visible, "Tab ouvre le tableau de bord")
	var text := _parsed(hud.get("_dashboard") as Node)
	for section in ["Produits finis", "Composants", "Lignes", "Commandes en cours", "Dernières actions"]:
		_check(text.contains(section), "tableau de bord : « %s »" % section)
	for stock: Dictionary in state["stocks"]:
		_check(text.contains(str(stock["name"])), "tableau de bord : %s" % stock["name"])
	_check(text.contains("Aucune semaine jouée") == (state["history"] as Array).is_empty(), "tableau de bord : historique des semaines")
	_check(_bbcode_leak(text, str(Session.spec()["meta"]["company"])).is_empty(), "tableau de bord : aucune balise visible", _bbcode_leak(text, str(Session.spec()["meta"]["company"])))
	await _press_key(KEY_TAB)
	await _frames(2)
	_check(not dashboard.visible and not hud.is_modal(), "Tab referme le tableau de bord")

	await _press_action("toggle_menu")
	await _frames(2)
	var menu := (hud.get("_panels") as Dictionary)["menu"] as Control
	_check(menu.visible, "Échap ouvre le menu")
	_check(_buttons(menu, "Reprendre").size() == 1 and _buttons(menu, "Tableau de bord").size() == 1, "menu : Reprendre et Tableau de bord")
	_click(_button(menu, "Tableau de bord"), "menu > Tableau de bord")
	await _frames(2)
	_check(dashboard.visible, "menu > Tableau de bord ouvre le tableau")
	await _press_action("toggle_menu")
	await _frames(2)
	_check(not hud.is_modal(), "Échap referme le panneau")
	await _press_action("toggle_menu")
	await _frames(2)
	var debrief_button := _button(menu, "Débrief")
	_check(debrief_button != null, "menu : « Débrief » pour le formateur")
	if _click(debrief_button, "menu > Débrief"):
		var debrief := (hud.get("_panels") as Dictionary)["debrief"] as Control
		var shown: Variant = await _until(func() -> bool: return debrief.visible)
		_check(shown != null, "le débrief s'ouvre")
		var api_report := await _raw(_trainer, HTTPClient.METHOD_GET, "%s/debrief" % _lobby_url())
		_check_debrief_view(hud.get("_debrief_box") as Node, api_report["data"] if api_report["ok"] else {})
	_click(_button(hud.get("_panels")["debrief"] as Node, "Fermer"), "débrief > Fermer")
	await _frames(2)
	_check(not hud.is_modal(), "Fermer referme le débrief")


## Pack finance (annexe 0013 §4 bis) : vue publique, site de la banque et son banquier, postes de la finance (semaine 1 :
## échéanciers vides, listes de choix vides et boutons fermés ; semaine 2 : listes remplies), trois actions jouées depuis le
## poste (escompte, crédit, investissement), puis les semaines jusqu'au débrief et son bloc « Investissements ».
func _check_finance(world: GmixWorld) -> void:
	var spec := Session.spec()
	var fin: Variant = Session.state().get("finance")
	if not _check(spec.get("finance") is Dictionary and fin is Dictionary, "spec.finance et state.finance présents"):
		return
	var absent := ["receivables", "payables", "loans", "dossiers", "overdraft_limit", "agios", "finance_cost", "targets"].filter(func(key: String) -> bool: return not (fin as Dictionary).has(key))
	_check(absent.is_empty(), "vue publique de la finance : toutes les clés", str(absent))
	var offers: Array = spec["finance"]["loan_offers"]
	var dossiers: Array = spec["finance"]["investments"]
	_check(not offers.is_empty() and (fin["dossiers"] as Array).size() == dossiers.size() and not dossiers.is_empty(), "un dossier par investissement de la spec (%d), %d offre(s) de prêt" % [dossiers.size(), offers.size()])
	_check((Session.state()["kpis"] as Dictionary).has("net_cash") and (fin["targets"] as Dictionary).has("net_cash"), "indicateurs financiers et cibles dans l'état public")
	_check((world.get("_placed") as Array).any(func(entry: Dictionary) -> bool: return entry["asset"] == "bld_bank_branch"), "site de la banque : l'agence est posée dans le monde")
	_check((world.get("_agents") as Array).any(func(npc: GmixNpc) -> bool: return str(npc.data.get("name")) == "M. Garnier"), "le banquier M. Garnier est dans le monde")
	var hud := _hud_of(world)
	for kind: String in ["poste_clients", "poste_fournisseurs", "poste_tresorerie", "bureau_daf"]:  # les postes de l'usine tournent en pilote automatique
		await _visit_station(hud, _station_of(spec, kind), false)
	hud.close_panels()
	var clients := _station_of(spec, "poste_clients")
	hud.open_station(clients)
	await _frames(2)
	_check(_parsed(hud.get("_station_info") as Node).contains("Aucune facture en cours"), "semaine 1 : le poste clients annonce un échéancier vide")
	var submit := _buttons(hud.get("_station_actions") as Node, "Valider")
	_check(not submit.is_empty() and submit.all(func(button: Button) -> bool: return button.disabled), "semaine 1 : aucune facture, boutons fermés")
	hud.close_panels()
	var week := int(Session.state()["week"])
	var res := await _raw(_trainer, HTTPClient.METHOD_POST, "%s/advance" % _lobby_url())
	if not _check(res["ok"], "POST /advance : la semaine 1 est simulée", str(res["error"])):
		return
	if not _check(await _until(func() -> bool: return int(Session.state()["week"]) == week + 1, WS_WAIT_S) != null, "l'état public passe à la semaine %d" % (week + 1)):
		return
	fin = Session.state()["finance"]
	var receivables: Array = fin["receivables"]
	_check(not receivables.is_empty() and receivables.all(func(r: Dictionary) -> bool: return r.has("counterparty") and r.has("due_week") and r["status"] in ["a_echoir", "en_retard"]), "semaine 2 : des créances dans la vue publique (%d)" % receivables.size())
	_check(not (fin["payables"] as Array).is_empty(), "semaine 2 : des dettes fournisseurs (%d)" % (fin["payables"] as Array).size())
	for entry: Array in [["poste_clients", "receivables", "Factures clients"], ["poste_fournisseurs", "payables", "Factures fournisseurs"]]:
		var station := _station_of(spec, entry[0])
		hud.open_station(station)
		await _frames(2)
		var info := _parsed(hud.get("_station_info") as Node)
		var due: Dictionary = (fin[entry[1]] as Array)[0]
		_check(info.contains(entry[2]) and info.contains(GameText.money(due["amount"])), "poste %s : l'échéancier affiche la première facture" % entry[0])
		_check(_bbcode_leak(info, "").is_empty(), "poste %s : aucune balise visible" % entry[0], _bbcode_leak(info, ""))
		var selects := (hud.get("_station_actions") as Node).find_children("*", "OptionButton", true, false)
		_check(not selects.is_empty() and selects.all(func(select: OptionButton) -> bool: return select.item_count == (fin[entry[1]] as Array).size()), "poste %s : chaque liste de factures propose les %d facture(s)" % [entry[0], (fin[entry[1]] as Array).size()])
		if entry[0] == "poste_clients":  # escompte sur la première facture : la créance est marquée payée d'avance
			var first: Dictionary = (fin["receivables"] as Array)[0]
			await _submit_form(hud, _buttons(hud.get("_station_actions") as Node, "Valider")[0], "credit_clients", "proposer_escompte")
			await _frames(2)
			var now: Array = (Session.state()["finance"]["receivables"] as Array).filter(func(r: Dictionary) -> bool: return r["id"] == first["id"])
			_check(now.size() == 1 and float(now[0]["amount"]) < float(first["amount"]) and int(now[0]["due_week"]) == int(Session.state()["week"]) + 1, "escompte accordé : la créance baisse et s'encaisse la semaine suivante")
		hud.close_panels()
	var treasury := _station_of(spec, "poste_tresorerie")
	hud.open_station(treasury)
	await _frames(2)
	var selects := (hud.get("_station_actions") as Node).find_children("*", "OptionButton", true, false)
	_check(selects.size() >= 2 and (selects[0] as OptionButton).item_count == offers.size(), "poste de trésorerie : la liste des offres de crédit (%d)" % offers.size())
	_check(_parsed(hud.get("_station_info") as Node).contains("Aucun prêt en cours"), "poste de trésorerie : aucun prêt avant l'emprunt")
	await _submit_form(hud, _buttons(hud.get("_station_actions") as Node, "Valider")[0], "financement", "emprunter")
	await _frames(2)
	var loans: Array = Session.state()["finance"]["loans"]
	_check(loans.size() == 1 and _parsed(hud.get("_station_info") as Node).contains(GameText.money(loans[0]["principal"])), "crédit contracté : le prêt est dans la vue publique et le poste (%d)" % loans.size())
	hud.close_panels()
	var daf := _station_of(spec, "bureau_daf")
	hud.open_station(daf)
	await _frames(2)
	selects = (hud.get("_station_actions") as Node).find_children("*", "OptionButton", true, false)
	_check(not selects.is_empty() and (selects[0] as OptionButton).item_count == dossiers.size(), "bureau du DAF : la liste des dossiers (%d)" % dossiers.size())
	_check(_parsed(hud.get("_station_info") as Node).contains(GameText.money(dossiers[0]["capex"])), "bureau du DAF : le dossier et son investissement")
	await _submit_form(hud, _buttons(hud.get("_station_actions") as Node, "Valider")[0], "investissement", "investir")
	await _frames(2)
	_check((Session.state()["finance"]["dossiers"] as Array)[0]["done"], "investissement réalisé : le dossier est marqué fait")
	hud.close_panels()
	var dashboard := GameText.dashboard_bbcode(spec, Session.state())
	_check(dashboard.contains("Dossiers d'investissement") and dashboard.contains("Prêts en cours") and dashboard.contains("Factures clients"), "tableau de bord : échéanciers, prêts et dossiers")
	var back := await _leave_world()
	if back == null:
		return
	await _play_to_the_end(back)
	var report := await _raw(_trainer, HTTPClient.METHOD_GET, "%s/debrief" % _lobby_url())
	var investments: Array = report["data"].get("investments", []) if report["ok"] else []
	_check(investments.size() == 1 and investments[0].has("npv_planned") and investments[0].has("text"), "API : le débrief porte l'investissement réalisé", str(investments))
	var shown := _debrief_text
	_check(shown.contains("Investissements") and (investments.is_empty() or shown.contains(str(investments[0]["label"]))), "débrief : bloc « Investissements » avec le dossier")


func _station_of(spec: Dictionary, kind: String) -> Dictionary:
	return (spec["stations"] as Array).filter(func(station: Dictionary) -> bool: return station["kind"] == kind)[0]


## Ce que fait l'API pendant que le formateur est dans l'atelier (autre poste, autre onglet) : le HUD reçoit
## l'événement par le WebSocket, affiche l'annonce et l'atelier suit l'état public.
func _remote_advance_seen_by_hud(world: Node) -> void:
	var hud := _hud_of(world)
	var known := _children(hud.get("_notices") as Node)
	var before := _ws_states
	var week := int(Session.state()["week"])
	var res := await _raw(_trainer, HTTPClient.METHOD_POST, "%s/advance" % _lobby_url())
	if not _check(res["ok"], "POST /advance depuis un autre poste", str(res["error"])):
		return
	var seen: Variant = await _until(func() -> bool: return _ws_states > before and int(Session.state()["week"]) == week + 1, WS_WAIT_S)
	_check(seen != null, "l'état public change par le WebSocket (semaine %d)" % (week + 1))
	var notice: Variant = await _until(func() -> Variant: return _notice_with(hud, "Semaine %d simulée" % week, known), WAIT_S)
	_check(notice != null, "annonce « Semaine %d simulée » dans le HUD" % week, str(_notice_texts(hud)))
	if notice != null:
		_check(_notice_text(notice as Node).contains("OTIF") and _notice_text(notice as Node).contains("trésorerie"), "l'annonce reprend les indicateurs de la semaine")
	var weeks := int(Session.spec()["meta"]["weeks"])
	var refs := world.get("_refs") as Dictionary
	if refs.get("kpi") != null:
		_check(str((refs["kpi"] as Node).get("title")) == "Semaine %d / %d" % [week + 1, weeks], "l'écran de l'atelier passe à la semaine %d" % (week + 1))
	_check(_parsed(hud.get("_week") as Node).contains("Semaine %d / %d" % [week + 1, weeks]), "le HUD passe à la semaine %d" % (week + 1))
	_check(not Session.state()["last"] is Dictionary or (Session.state()["last"] as Dictionary)["week"] == week, "le rapport de la semaine %d est dans l'état" % week)


func _leave_world() -> Control:
	var world := get_tree().current_scene
	var hud := _hud_of(world)
	hud.close_panels()
	hud.toggle_menu()
	await _frames(2)
	var menu := (hud.get("_panels") as Dictionary)["menu"] as Control
	var back_button := _button(menu, "Retour à la salle du lobby")
	if not _check(back_button != null, "menu : « Retour à la salle du lobby »"):
		return null
	_click(back_button, "menu > Retour à la salle du lobby")
	var screen := await _wait_screen(LOBBY_SCRIPT)
	_check(screen != null, "retour à la salle du lobby ouvert")
	_check(Session.lobby.has("id"), "le lobby reste ouvert dans la session")
	return screen


func _play_to_the_end(lobby: Control) -> void:
	var spec := Session.spec()
	var weeks := int(spec["meta"]["weeks"])
	var advance := lobby.get("_advance_button") as Button
	while Session.state()["status"] == "running":
		var state := Session.state()
		var week := int(state["week"])
		var history := (state["history"] as Array).size()
		var expected := "Simuler la dernière semaine" if week >= weeks else "Simuler la semaine %d" % week
		_check(advance.visible and advance.text == expected, "bouton « %s »" % expected, advance.text)
		if not _click(advance, "bouton « %s »" % expected):
			return
		var dialog: Variant = await _until(func() -> Variant: return _dialog(lobby))
		if not _check(dialog != null, "semaine %d : confirmation demandée" % week):
			return
		_check((dialog as AcceptDialog).title == expected, "la confirmation porte le titre du bouton")
		(dialog as ConfirmationDialog).get_ok_button().pressed.emit()
		var played: Variant = await _until(func() -> bool: return (Session.state()["history"] as Array).size() == history + 1, 60.0)
		if not _check(played != null, "semaine %d simulée" % week):
			return
		var after := Session.state()
		var last: Dictionary = after["last"]
		_check(last["week"] == week and last["kpis"] is Dictionary and last["totals"] is Dictionary, "semaine %d : rapport de simulation" % week)
		await _frames(2)
		if after["status"] == "running":
			_check(int(after["week"]) == week + 1, "semaine %d -> %d" % [week, week + 1])
			_check(_parsed(lobby.get("_week") as Node).contains("Semaine %d / %d" % [week + 1, weeks]), "la salle affiche la semaine %d" % (week + 1))
			_check(_parsed(lobby.get("_kpis") as Node).contains(GameText.number(last["kpis"]["otif"])), "indicateurs de la salle mis à jour (OTIF)")
	var ended := Session.state()
	_check(ended["status"] == "finished" and (ended["history"] as Array).size() == weeks, "partie terminée après %d semaines" % weeks)
	await _frames(2)
	_check(not advance.visible and not (lobby.get("_enter_button") as Button).visible, "plus de simulation ni d'atelier une fois terminé")
	_check(not (lobby.get("_code") as Label).visible, "le code d'accès disparaît")
	_check(_parsed(lobby.get("_week") as Node).contains("Partie terminée"), "état : partie terminée")
	_check(Session.lobby["status"] == "closed", "lobby fermé côté client")
	var server := await _raw(_trainer, HTTPClient.METHOD_GET, "/api/v1/lobbies/%s" % Session.lobby["id"])
	_check(server["data"]["status"] == "closed" and server["data"]["state"]["status"] == "finished", "API : lobby terminé")

	var debrief := lobby.get("_debrief_button") as Button
	if not _click(debrief, "bouton « Débrief »"):
		return
	var window: Variant = await _until(func() -> Variant: return _dialog(lobby))
	if not _check(window != null, "la fenêtre du débrief s'ouvre"):
		return
	var text := _all_text(window as Node)
	_debrief_text = text
	var api_report := await _raw(_trainer, HTTPClient.METHOD_GET, "%s/debrief" % _lobby_url())
	_check_debrief_view(window as Node, api_report["data"] if api_report["ok"] else {})
	_check(text.contains("Semaines jouées"), "débrief : « Semaines jouées »")
	for week in range(1, weeks + 1):
		_check(text.contains("S%d : OTIF" % week), "débrief : ligne de la semaine %d" % week)
	_check(text.contains("atteint"), "débrief : objectifs atteints ou non")
	_check(_bbcode_leak(text, "").is_empty(), "débrief : aucune balise visible", _bbcode_leak(text, ""))
	var report := await _raw(_trainer, HTTPClient.METHOD_GET, "%s/debrief" % _lobby_url())
	_check(report["ok"] and int(report["data"]["weeks_played"]) == weeks, "API : débrief de %d semaines" % weeks)
	var decisions := (report["data"]["log"] as Array).filter(func(entry: Variant) -> bool: return entry is Dictionary and entry.get("kind") == "decision")
	_check(decisions.size() == _accepted, "le journal du débrief garde les %d actions acceptées" % _accepted, str(decisions.size()))
	_close_dialog(window as AcceptDialog)


## Jeu usine à 8 fournisseurs (API), session ouverte sans la lancer : le poste de commande liste les 8 offres dans une liste
## de choix (OptionButton : sa fenêtre défile seule) qui reste dans la largeur de la tablette.
func _check_eight_suppliers() -> void:
	var params := USINE_PARAMS.duplicate()
	params["suppliers"] = 8
	params["company"] = "QA 8 fournisseurs"
	var made := await _raw(_trainer, HTTPClient.METHOD_POST, "/api/v1/games", params, 120.0)
	if not _check(made["ok"] and made["data"]["status"] == "ready", "jeu à 8 fournisseurs généré", str(made["error"])):
		return
	var spec: Dictionary = made["data"]["spec"]
	_check((spec["suppliers"] as Array).size() == 8 and (spec["offers"] as Array).size() == 8, "la spec compte 8 fournisseurs et 8 offres", "%d / %d" % [(spec["suppliers"] as Array).size(), (spec["offers"] as Array).size()])
	var created := await _raw(_trainer, HTTPClient.METHOD_POST, "/api/v1/lobbies", {"name": "QA 8 fournisseurs %d" % (Time.get_ticks_msec() % 100000), "business_game_id": made["data"]["id"], "advance_mode": "auto"})
	var lobby := await _raw(_trainer, HTTPClient.METHOD_GET, "/api/v1/lobbies/%s" % created["data"]["id"]) if created["ok"] else created
	if not _check(lobby["ok"], "session du jeu à 8 fournisseurs", str(lobby["error"])):
		return
	Session.open(lobby["data"])
	var world := (load(WORLD) as PackedScene).instantiate() as GmixWorld
	get_tree().root.add_child(world)
	await _frames(3)
	var hud := _hud_of(world)
	for station: Dictionary in Session.spec()["stations"]:
		var has_order := false
		for module: Dictionary in Session.spec()["modules"]:
			if module["id"] in station["modules"]:
				has_order = has_order or (module["actions"] as Array).any(func(a: Dictionary) -> bool: return a["id"] == "commander_mp")
		if not has_order:
			continue
		hud.open_station(station)
		await _frames(3)
		var panel := (hud.get("_panels") as Dictionary)["station"] as Control
		var selects := (hud.get("_station_actions") as Node).find_children("*", "OptionButton", true, false).filter(func(n: Node) -> bool: return (n as OptionButton).item_count == 8)
		if _check(not selects.is_empty(), "poste %s : une liste de 8 offres" % station["id"]):
			var select := selects[0] as OptionButton
			var names: Dictionary = {}
			for i in 8:
				names[select.get_item_text(i)] = true
			_check(names.size() == 8, "les 8 offres sont distinctes", str(names.keys()))
			var inside := get_tree().root.get_visible_rect().encloses(panel.get_global_rect()) and select.get_global_rect().end.x <= panel.get_global_rect().end.x + 1.0
			_check(inside, "le poste et la liste restent dans la fenêtre", "%s / %s" % [panel.get_global_rect(), select.get_global_rect()])
		hud.close_panels()
		break
	world.queue_free()


func _back_home_lists_lobby() -> void:
	var lobby := get_tree().current_scene.get("_screen") as Control
	var name_ := str(Session.lobby["name"])
	_click(_button(lobby, "Retour à l'accueil"), "bouton « Retour à l'accueil »")
	var home := await _wait_screen(HOME_SCRIPT)
	if not _check(home != null, "l'accueil revient"):
		return
	_check(Session.lobby.is_empty(), "la session du lobby est fermée à l'accueil")
	var tabs := home.find_children("*", "TabContainer", true, false)[0] as TabContainer
	tabs.current_tab = tabs.get_children().map(func(n: Node) -> String: return str(n.name)).find("Mes sessions")
	var row: Variant = await _until(
		func() -> Variant:
			for child in _children(home.get("_lobbies") as Node):
				if _texts(child).any(func(text: String) -> bool: return text.begins_with(name_)):
					return child
			return null
	)
	if not _check(row != null, "le lobby figure dans la liste « Lobbies »", name_):
		return
	var text := "\n".join(_texts(row as Node))
	_check(text.contains("terminé"), "état « terminé » affiché", text)
	_check(not text.contains("code ["), "plus de code d'accès une fois terminé", text)
	tabs.current_tab = 0


# --- formulaire de génération --------------------------------------------------------------------------------


func _fill_form(home: Control, params: Dictionary) -> void:
	var options: Dictionary = home.call("_current_pack")
	var controls: Dictionary = home.get("_option_controls")
	for key: String in params.get("options", {}):
		_check(controls.has(key), "option du pack « %s » dans le formulaire" % key)
		if controls.has(key):
			(controls[key] as SpinBox).value = params["options"][key]
	_pick(home.get("_theme_select") as OptionButton, _index_of(options["themes"], params["theme"]))
	for pair: Array in (home.get("_module_checks") as Array):
		(pair[1] as CheckBox).button_pressed = pair[0] in params["modules"]
	for pair: Array in (home.get("_agent_checks") as Array):
		(pair[1] as CheckBox).button_pressed = pair[0] in params["agents"]
	_pick(home.get("_tone_select") as OptionButton, _index_of(options["tones"], params["tone"]))
	_pick(home.get("_difficulty_select") as OptionButton, _index_of(options["difficulties"], params["difficulty"]))
	_pick(home.get("_events_select") as OptionButton, _index_of(options["events"], params["events"]))
	(home.get("_weeks") as SpinBox).value = params["weeks"]
	(home.get("_products") as SpinBox).value = params["products"]
	(home.get("_company") as LineEdit).text = params.get("company", "")
	(home.get("_players_min") as SpinBox).value = params["players"][0]
	(home.get("_players_max") as SpinBox).value = params["players"][1]


func _pick(select: OptionButton, index: int) -> void:
	select.select(index)
	select.item_selected.emit(index)


func _index_of(items: Array, id: String) -> int:
	for i in items.size():
		if items[i]["id"] == id:
			return i
	return 0


## Ligne suivante portant le même titre (jeu et son import ont le même titre).
func _next_row(home: Control, after: Node, title: String) -> Variant:
	var seen := false
	for row in _children(home.get("_games") as Node):
		if row == after:
			seen = true
		elif seen:
			if _row_has_title(row, title):
				return row
	return null


func _game_row(home: Control, title: String) -> Variant:
	(home.find_children("*", "TabContainer", true, false)[0] as TabContainer).current_tab = 2  # onglet « Mes jeux »
	for row in _children(home.get("_games") as Node):
		if _row_has_title(row, title):
			return row
	return null


func _row_has_title(row: Node, title: String) -> bool:
	if row.get_meta("game_title", "") == title:
		return true
	for label: Node in row.find_children("*", "Label", true, false):
		var text := (label as Label).text
		if text == title or text.begins_with(title + "  ["):
			return true
	return false


# --- vue Sims ----------------------------------------------------------------------------------------------------


## Vue Sims jouée comme un utilisateur : clics gauches synthétiques poussés dans la fenêtre (survol, sol, agent, poste),
## touches de caméra, bascule de vue. Les positions d'écran viennent de la caméra Sims ; les ordres, le maillage de
## navigation et l'ouverture des panneaux sont ceux du vrai monde.
func _check_sims_view(world: GmixWorld) -> void:
	var hud := _hud_of(world)
	var player := world.get("_player") as GmixPlayer
	var sims := world.sims_view()
	var spec := Session.spec()
	_check(world.view() == GmixWorld.View.SIMS, "la vue Sims est la vue par défaut")
	_check(sims.camera.current and not player.is_third_person(), "caméra Sims courante, joueur déplacé par le clic")
	_check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "curseur visible en vue Sims")
	var indicator := (hud.get("_view_label") as Label).text
	_check(indicator.begins_with("Vue Sims") and indicator.contains("suivie"), "HUD : vue et mode de caméra indiqués", indicator)
	_check((hud.get("_help") as Label).text.contains("Clic : marcher"), "HUD : aide des touches de la vue Sims")
	var ready: Variant = await _until(func() -> bool: return world.is_navigation_ready(), 30.0)
	if not _check(ready != null, "le maillage de navigation est cuit à l'exécution"):
		return
	_check(not (world.get("_roof") as Node3D).visible, "toit enlevé en vue Sims")

	# Tous les postes se rejoignent à pied depuis le point de départ : le plan généré ne bouche aucun passage.
	var map := world.get_world_3d().navigation_map
	var unreachable: Array[String] = []
	for station: Dictionary in spec["stations"]:
		var at := Vector3(station["position"][0], 0, station["position"][1])
		var goal := NavigationServer3D.map_get_closest_point(map, at)
		var path := NavigationServer3D.map_get_path(map, player.global_position, goal, true)
		if Vector2(goal.x - at.x, goal.z - at.z).length() > GmixPlayer.MAX_SNAP or path.size() < 2 or path[path.size() - 1].distance_to(goal) > 0.6:
			unreachable.append(str(station["id"]))
	_check(unreachable.is_empty(), "les %d postes sont accessibles à pied" % (spec["stations"] as Array).size(), ", ".join(unreachable))
	_check(not player.walk_to(Vector3(120, 0, 120)), "une destination hors du site est refusée")

	await _sims_walk(world, player)
	await _sims_agent(world, player, hud)
	await _sims_station(world, player, hud)
	await _sims_camera(world, player, hud)
	await _sims_toggle(world, player, hud)


func _sims_walk(world: GmixWorld, player: GmixPlayer) -> void:
	var sims := world.sims_view()
	var start := player.global_position
	var target := Vector3.ZERO
	for offset: Vector3 in [Vector3(3, 0, -2), Vector3(-3, 0, -2), Vector3(0, 0, -4), Vector3(4, 0, 0)]:
		var spot := _navigable(world, start + offset)
		if Vector2(spot.x - start.x - offset.x, spot.z - start.z - offset.z).length() < 0.05:
			target = spot
			break
	if not _check(target != Vector3.ZERO, "un point libre du sol près du joueur pour le clic"):
		return
	var screen := world.screen_point(target)
	var hit := sims.pick(screen)
	var flat := Vector2(hit["point"].x - target.x, hit["point"].z - target.z).length()  # le maillage flotte à 0,3 m du sol
	_check(not hit.has("target") and flat < 0.5, "le rayon du curseur retrouve le point du sol (%.2f m d'écart)" % flat, str(hit))
	_mouse(screen, true)
	_check(player.is_walking(), "un clic sur le sol lance la marche")
	_check((world.get("_marker") as Node3D).visible, "repère de destination affiché")
	var arrived: Variant = await _until(func() -> bool: return not player.is_walking(), 25.0)
	_check(arrived != null, "la marche se termine")
	var left := Vector2(player.global_position.x - target.x, player.global_position.z - target.z).length()
	_check(left < 0.8, "le joueur arrive à destination (%.2f m du but)" % left)
	_check(not (world.get("_marker") as Node3D).visible, "repère effacé à l'arrivée")
	await _frames(3)
	_check(player.animation_name() == "idle", "animation au repos à l'arrivée", player.animation_name())
	_check(not _hud_of(world).is_modal(), "aucun panneau ouvert par un simple clic au sol")


## Clic sur un agent : survol et info-bulle, menu contextuel, « Parler à… », marche jusqu'à portée, dialogue ouvert.
func _sims_agent(world: GmixWorld, player: GmixPlayer, hud: GmixHud) -> void:
	var agents := world.get("_agents") as Array
	if agents.is_empty():
		return
	var npc := agents[0] as GmixNpc
	var name_ := str(npc.data["name"])
	await _teleport_near(world, player, npc.global_position + Vector3(3, 0, 5))
	var screen := world.screen_point(npc.global_position + Vector3(0, 0.9, 0))
	_mouse(screen, false)
	await _frames(3)
	var tooltip := hud.get("_hover") as Control
	_check(tooltip.visible and _hover_text(hud).contains(name_), "survol : info-bulle de %s" % name_, _hover_text(hud))
	_mouse(screen, true)
	await _frames(3)
	var menu := hud.get("_context_menu") as Control
	if not _check(hud.is_context_menu_open() and menu != null, "clic sur %s : menu contextuel" % name_):
		return
	_check(_texts(menu).any(func(text: String) -> bool: return text.contains(name_)), "menu : titre au nom de l'agent")
	_check(_button(menu, "S'approcher") != null, "menu : « S'approcher »")
	await _escape_closes_menu(hud)
	_mouse(screen, true)  # le menu est refermé : un nouveau clic le rouvre
	await _frames(3)
	menu = hud.get("_context_menu") as Control
	var talk := _button(menu, "Parler à %s" % name_)
	if not _check(talk != null, "menu : « Parler à %s »" % name_):
		return
	var from := Vector2(player.global_position.x - npc.global_position.x, player.global_position.z - npc.global_position.z).length()
	_click(talk, "« Parler à %s »" % name_)
	_check(not hud.is_context_menu_open(), "le choix referme le menu")
	_check(player.is_walking() and npc.busy, "le joueur marche vers l'agent, qui l'attend (%.1f m)" % from)
	var opened: Variant = await _until(func() -> bool: return hud.is_modal(), 25.0)
	_check(opened != null, "le dialogue s'ouvre à l'arrivée")
	_check((hud.get("_dialogue_title") as Label).text.contains(name_), "dialogue avec %s" % name_, (hud.get("_dialogue_title") as Label).text)
	var close := Vector2(player.global_position.x - npc.global_position.x, player.global_position.z - npc.global_position.z).length()
	_check(close <= GmixWorld.TALK_DISTANCE, "le joueur est à portée de voix (%.1f m)" % close)
	_check(not player.is_walking(), "le joueur ne marche plus")
	hud.close_panels()
	await _frames(2)
	_check(not npc.busy, "l'agent reprend sa ronde à la fermeture")


## Clic sur l'objet d'un poste : menu, « Utiliser le poste », marche jusqu'au point du poste, panneau du poste ouvert.
func _sims_station(world: GmixWorld, player: GmixPlayer, hud: GmixHud) -> void:
	var station := _station_far_from_agents(world)
	if station.is_empty():
		return
	var node := _station_node(world, station)
	if not _check(node != null, "le poste « %s » a un objet sélectionnable" % station["label"]):
		return
	var at := Vector3(station["position"][0], 0, station["position"][1])
	await _teleport_near(world, player, node.global_position + Vector3(0, 0, 8))
	var screen := world.screen_point(node.global_position + Vector3(0, 0.8, 0))
	var hit := world.sims_view().pick(screen)
	_check(hit.get("node") == node, "le rayon du curseur touche l'objet du poste « %s »" % station["label"], str(hit))
	_mouse(screen, false)
	await _frames(3)
	_check((hud.get("_hover") as Control).visible and _hover_text(hud).contains(str(station["label"])), "survol : info-bulle du poste", "%s visible=%s menu=%s" % [_hover_text(hud), (hud.get("_hover") as Control).visible, hud.is_context_menu_open()])
	_check(_overlaid(node), "survol : l'objet est surligné")
	_mouse(screen, true)
	await _frames(3)
	var menu := hud.get("_context_menu") as Control
	if not _check(hud.is_context_menu_open() and menu != null, "clic sur le poste : menu contextuel"):
		return
	var use := _button(menu, "Utiliser le poste")
	if use == null:
		use = _button(menu, "Utiliser : %s" % station["label"])
	_check(_button(menu, "S'y rendre") != null, "menu : « S'y rendre »")
	if not _click(use, "« Utiliser le poste »"):
		return
	_check(player.is_walking(), "le joueur marche vers le poste")
	var opened: Variant = await _until(func() -> bool: return hud.is_modal(), 25.0)
	_check(opened != null, "le panneau du poste s'ouvre à l'arrivée")
	_check((hud.get("_station_title") as Label).text == station["label"], "panneau du poste « %s »" % station["label"], (hud.get("_station_title") as Label).text)
	var left := Vector2(player.global_position.x - at.x, player.global_position.z - at.z).length()
	_check(left <= GmixWorld.STATION_DISTANCE, "le joueur est au poste (%.2f m)" % left)
	hud.close_panels()
	await _frames(2)
	# Un clic ailleurs referme le menu sans donner d'ordre.
	screen = world.screen_point(node.global_position + Vector3(0, 0.8, 0))
	_mouse(screen, true)
	await _frames(3)
	var menu_box := (hud.get("_context_menu") as Control).get_global_rect() if hud.is_context_menu_open() else Rect2()
	var elsewhere := Vector2.ZERO
	for offset: Vector3 in [Vector3(2, 0, 2), Vector3(-2, 0, 2), Vector3(2, 0, -2), Vector3(-2, 0, -2), Vector3(0, 0, 4), Vector3(0, 0, -4)]:
		var spot := world.screen_point(_navigable(world, player.global_position + offset))
		if not menu_box.grow(8.0).has_point(spot) and not world.sims_view().pick(spot).has("target"):
			elsewhere = spot
			break
	if _check(hud.is_context_menu_open() and elsewhere != Vector2.ZERO, "menu rouvert et un point du sol libre hors du menu"):
		_mouse(elsewhere, true)
		await _frames(2)
		_check(not hud.is_context_menu_open() and not player.is_walking(), "un clic ailleurs referme le menu sans marcher")


## Rotation, zoom, caméra libre puis suivie, murs abaissés côté caméra.
func _sims_camera(world: GmixWorld, player: GmixPlayer, hud: GmixHud) -> void:
	var sims := world.sims_view()
	var yaw := sims.yaw()
	Input.action_press("camera_rotate_right")
	await _frames(20)
	Input.action_release("camera_rotate_right")
	_check(sims.yaw() > yaw + 0.1, "camera_rotate_right : la caméra tourne (%.2f -> %.2f rad)" % [yaw, sims.yaw()])
	var distance := float(sims.get("_distance_goal"))
	await _press_action("camera_zoom_out")
	await _press_action("camera_zoom_out")
	_check(float(sims.get("_distance_goal")) > distance + 1.0, "molette arrière : la caméra s'éloigne")
	await _press_action("camera_zoom_in")
	_check(float(sims.get("_distance_goal")) < distance * 1.3, "molette avant : la caméra se rapproche")
	# ZQSD ou flèches : le joueur marche (sans clic) et la caméra le suit ; la touche de suivi libère puis rattache.
	var start := player.global_position
	Input.action_press("move_forward")
	await _frames(30)
	Input.action_release("move_forward")
	_check(sims.follow and player.global_position.distance_to(start) > 0.5, "ZQSD : le joueur marche, la caméra le suit (%.1f m)" % player.global_position.distance_to(start))
	Input.action_press("move_back")  # retour au point de départ : la suite du parcours part de la même place
	await _frames(30)
	Input.action_release("move_back")
	await _press_action("camera_follow")
	_check(not sims.follow and (hud.get("_view_label") as Label).text.contains("libre"), "touche de suivi : caméra libre indiquée", (hud.get("_view_label") as Label).text)
	await _press_action("camera_follow")
	await _frames(60)
	_check(sims.follow and (hud.get("_view_label") as Label).text.contains("suivie"), "touche de suivi : la caméra suit de nouveau le joueur")
	_check(sims.global_position.distance_to(player.global_position) < 1.0, "la caméra est revenue sur le joueur")
	# Caméra au nord du mur du fond : ce mur s'abaisse, il ne cache plus l'intérieur.
	var back := ((world.get("_walls") as Array)[0] as Dictionary)["node"] as Node3D
	sims.set_follow(false)
	sims.set("_focus", Vector3(0, 0, -10))
	sims.set("_yaw_goal", PI)
	sims.snap()
	await _frames(60)
	_check(back.scale.y < 0.5, "mur du fond abaissé quand la caméra est derrière (échelle %.2f)" % back.scale.y)
	sims.set("_yaw_goal", 0.0)
	sims.snap()
	await _frames(90)
	_check(back.scale.y > 0.95, "mur du fond relevé quand la caméra est devant (échelle %.2f)" % back.scale.y)
	sims.set("_yaw_goal", deg_to_rad(GmixSimsView.YAW_DEFAULT))
	sims.set_follow(true)
	sims.snap()


## Bascule vers la troisième personne (clavier, souris capturée, toit en place) et retour.
func _sims_toggle(world: GmixWorld, player: GmixPlayer, hud: GmixHud) -> void:
	var sims := world.sims_view()
	await _press_action("toggle_view")
	await _frames(3)
	_check(world.view() == GmixWorld.View.THIRD_PERSON and player.is_third_person(), "la touche de bascule passe à la troisième personne")
	_check(not sims.camera.current, "la caméra Sims n'est plus courante")
	_check((world.get("_roof") as Node3D).visible, "toit remis en place")
	if DisplayServer.get_name() != "headless":  # sans fenêtre, le mode de la souris reste « visible »
		_check(Input.mouse_mode == Input.MOUSE_MODE_CAPTURED, "souris capturée à la troisième personne")
	_check((hud.get("_view_label") as Label).text.contains("troisième personne"), "HUD : vue à la troisième personne indiquée", (hud.get("_view_label") as Label).text)
	_check((hud.get("_help") as Label).text.contains("Maj : courir"), "HUD : aide des touches de la troisième personne")
	var before := player.global_position
	Input.action_press("move_forward")
	await _frames(25)
	Input.action_release("move_forward")
	_check(player.global_position.distance_to(before) > 0.5, "ZQSD déplace le joueur à la troisième personne")
	await _press_action("toggle_view")
	await _frames(3)
	_check(world.view() == GmixWorld.View.SIMS and sims.camera.current and not player.is_third_person(), "retour à la vue Sims")
	_check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE and not (world.get("_roof") as Node3D).visible, "curseur visible, toit enlevé")


## Texte de l'info-bulle de survol sur une seule ligne (le HUD le coupe en lignes de 360 px au plus).
func _hover_text(hud: GmixHud) -> String:
	return (hud.get("_hover_label") as Label).text.replace("\n", " ")


## Ferme le menu contextuel par la touche Échap (action toggle_menu) sans ouvrir le menu du jeu.
func _escape_closes_menu(hud: GmixHud) -> void:
	await _press_action("toggle_menu")
	await _frames(2)
	_check(not hud.is_context_menu_open() and not hud.is_modal(), "Échap referme le menu contextuel sans ouvrir le menu du jeu")


## Point du maillage de navigation le plus proche (le sol libre : ni rayonnage ni machine).
func _navigable(world: GmixWorld, point: Vector3) -> Vector3:
	return NavigationServer3D.map_get_closest_point(world.get_world_3d().navigation_map, Vector3(point.x, 0.0, point.z))


## Déplace le joueur (et sa caméra) près d'un point : pour avoir l'objet visé au milieu de l'écran, hors du bandeau.
func _teleport_near(world: GmixWorld, player: GmixPlayer, point: Vector3) -> void:
	player.global_position = _navigable(world, point) + Vector3(0, 0.05, 0)
	world.sims_view().snap()
	await _frames(4)


## Objet du décor qui porte la cible du poste (métadonnée de la vue Sims).
func _station_node(world: GmixWorld, station: Dictionary) -> Node3D:
	for child in world.get_children():
		if child.has_meta(GmixSimsView.META):
			var target: Dictionary = child.get_meta(GmixSimsView.META)
			if target["kind"] == "station" and (target["stations"] as Array).any(func(entry: Dictionary) -> bool: return entry["id"] == station["id"]):
				return child as Node3D
	return null


func _overlaid(node: Node3D) -> bool:
	for mesh in node.find_children("*", "MeshInstance3D", true, false):
		if (mesh as MeshInstance3D).material_overlay != null:
			return true
	return false


## Curseur à un point de l'écran (zone visible), avec un clic gauche si `click` : événements poussés comme par la fenêtre.
func _mouse(at: Vector2, click: bool) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	get_viewport().push_input(motion, true)
	if click:
		for pressed in [true, false]:
			var button := InputEventMouseButton.new()
			button.button_index = MOUSE_BUTTON_LEFT
			button.position = at
			button.global_position = at
			button.pressed = pressed
			get_viewport().push_input(button, true)


# --- API hors interface ------------------------------------------------------------------------------------


func _lobby_url() -> String:
	return "/api/v1/lobbies/%s" % Session.lobby["id"]


func _api_token() -> String:
	return Api.token


## Requête avec le jeton d'un autre compte (un second poste), sans toucher à la session du client.
func _raw(token: String, method: HTTPClient.Method, path: String, body: Variant = null, timeout_s := 60.0) -> Dictionary:
	var http := HTTPRequest.new()
	http.timeout = timeout_s
	add_child(http)
	var headers := PackedStringArray(["Accept: application/json", "Authorization: Bearer " + token])
	var payload := ""
	if body != null:
		headers.append("Content-Type: application/json")
		payload = JSON.stringify(body)
	var err := http.request(AppConfig.api_base_url + path, headers, method, payload)
	if err != OK:
		http.queue_free()
		return {"ok": false, "status": 0, "data": null, "error": error_string(err)}
	var response: Array = await http.request_completed
	http.queue_free()
	var status: int = response[1]
	var text := (response[3] as PackedByteArray).get_string_from_utf8()
	var data: Variant = JSON.parse_string(text) if not text.is_empty() else null
	var detail := ""
	if data is Dictionary and (data as Dictionary).has("detail"):
		detail = str(data["detail"])
	return {"ok": response[0] == HTTPRequest.RESULT_SUCCESS and status < 400, "status": status, "data": data, "error": "HTTP %d %s" % [status, detail]}


func _find_game(token: String, title: String) -> Dictionary:
	var list := await _raw(token, HTTPClient.METHOD_GET, "/api/v1/games")
	if not list["ok"]:
		return {}
	for game: Dictionary in list["data"]:
		if game["title"] == title:
			return (await _raw(token, HTTPClient.METHOD_GET, "/api/v1/games/%s" % game["id"]))["data"]
	return {}


func _latest_game(token: String) -> Dictionary:
	var list := await _raw(token, HTTPClient.METHOD_GET, "/api/v1/games")
	if not list["ok"] or (list["data"] as Array).is_empty():
		return {}
	return (await _raw(token, HTTPClient.METHOD_GET, "/api/v1/games/%s" % list["data"][0]["id"]))["data"]


# --- recherche et lecture dans l'interface ---------------------------------------------------------------------


func _doomed(node: Node) -> bool:
	var current: Node = node
	while current != null:
		if current.is_queued_for_deletion():
			return true
		current = current.get_parent()
	return false


## Enfants directs encore vivants (Ui.clear() retire les anciens à la fin de l'image).
func _children(node: Node) -> Array[Node]:
	var out: Array[Node] = []
	for child in node.get_children():
		if not child.is_queued_for_deletion():
			out.append(child)
	return out


func _new_child(node: Node, known: Array[Node]) -> Variant:
	for child in _children(node):
		if not known.has(child):
			return child
	return null


func _buttons(root: Node, caption: String) -> Array[Button]:
	var out: Array[Button] = []
	for node in root.find_children("*", "Button", true, false):
		var button := node as Button
		if button.text == caption and button.is_visible_in_tree() and not _doomed(button):
			out.append(button)
	return out


func _button(root: Node, caption: String) -> Button:
	var found := _buttons(root, caption)
	return found[0] if not found.is_empty() else null


## Clic réel : un bouton absent ou désactivé n'est pas cliquable par un utilisateur.
func _click(button: Button, label: String) -> bool:
	if not _check(button != null and button.is_visible_in_tree() and not button.disabled, "%s est cliquable" % label):
		return false
	button.pressed.emit()
	return true


func _dialog(parent: Node) -> AcceptDialog:
	for child in _children(parent):
		if child is AcceptDialog and (child as AcceptDialog).visible:
			return child as AcceptDialog
	return null


func _close_dialog(dialog: AcceptDialog) -> void:
	dialog.get_ok_button().pressed.emit()


func _texts(root: Node) -> Array[String]:
	var out: Array[String] = []
	for node in root.find_children("*", "Label", true, false):
		if not _doomed(node):
			out.append((node as Label).text)
	return out


## Texte affiché (sans balises) de tous les RichTextLabel sous `root`, ou du nœud lui-même.
func _parsed(root: Node) -> String:
	if root is RichTextLabel:
		return (root as RichTextLabel).get_parsed_text()
	var out := PackedStringArray()
	for node in root.find_children("*", "RichTextLabel", true, false):
		out.append((node as RichTextLabel).get_parsed_text())
	return "\n".join(out)


## Première balise BBCode encore visible dans un texte affiché (hors `allowed`, texte qui en contient légitimement).
func _bbcode_leak(shown: String, allowed: String) -> String:
	var text := shown.replace(allowed, "") if not allowed.is_empty() else shown
	var found := RegEx.create_from_string("\\[/?(b|i|u|color|font_size|lb|rb|center|url)(=[^\\]]*)?\\]").search(text)
	return found.get_string() if found != null else ""


func _notice_text(panel: Node) -> String:
	return (panel.get_child(0) as Label).text


func _notice_color(panel: Node) -> Color:
	return (panel.get_child(0) as Label).get_theme_color("font_color")


func _notice_texts(hud: GmixHud) -> PackedStringArray:
	var out := PackedStringArray()
	for panel in _children(hud.get("_notices") as Node):
		out.append(_notice_text(panel))
	return out


func _notice_with(hud: GmixHud, fragment: String, known: Array[Node]) -> Variant:
	for panel in _children(hud.get("_notices") as Node):
		if not known.has(panel) and _notice_text(panel).contains(fragment):
			return panel
	return null


## Poste du monde sans agent à moins de 3 m : l'invite « E » y désigne alors le poste.
func _station_far_from_agents(world: Node) -> Dictionary:
	for station: Dictionary in Session.spec()["stations"]:
		var at: Array = station["position"]
		var free := true
		for npc in (world.get("_agents") as Array):
			var p := (npc as Node3D).global_position
			if Vector2(p.x, p.z).distance_to(Vector2(at[0], at[1])) < 3.0:
				free = false
		if free:
			return station
	return {}


# --- entrées simulées ------------------------------------------------------------------------------------------


func _press_action(action: String) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	Input.parse_input_event(event)
	await get_tree().process_frame
	var release := InputEventAction.new()
	release.action = action
	release.pressed = false
	Input.parse_input_event(release)


func _press_key(keycode: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = true
	Input.parse_input_event(event)
	await get_tree().process_frame
	var release := InputEventKey.new()
	release.keycode = keycode
	release.physical_keycode = keycode
	release.pressed = false
	Input.parse_input_event(release)


# --- étapes, vérifications, erreurs moteur ---------------------------------------------------------------------


func _begin(id: String, title: String) -> void:
	_end_step()
	_step = "%s %s" % [id, title]
	print("STEP %s" % _step)


func _end_step() -> void:
	if _step.is_empty():
		return
	var errors := _catcher.take()
	_check(errors.is_empty(), "aucune erreur moteur ni script", "\n    ".join(errors))


func _check(condition: bool, label: String, detail := "") -> bool:
	_checks += 1
	if condition:
		print("  ok  %s" % label)
	else:
		var text := label if detail.is_empty() else "%s : %s" % [label, detail]
		_failures.append("%s > %s" % [_step, text])
		print("  KO  %s" % text)
	return condition


func _arguments() -> Dictionary:
	var result := {}
	for arg in OS.get_cmdline_user_args():
		var pair := arg.trim_prefix("--").split("=", true, 1)
		result[pair[0]] = pair[1] if pair.size() > 1 else ""
	return result


## Attend qu'une condition devienne vraie (image par image) ; renvoie sa valeur, ou null après le délai.
func _until(condition: Callable, timeout_s := WAIT_S) -> Variant:
	var deadline := Time.get_ticks_msec() + int(timeout_s * 1000.0)
	while Time.get_ticks_msec() <= deadline:
		var value: Variant = condition.call()
		if value:
			return value
		await get_tree().process_frame
	return null


func _frames(count := 2) -> void:
	for i in count:
		await get_tree().process_frame


func _stub_presence() -> void:
	var stub := GDScript.new()
	stub.source_code = (
		"extends Node\nsignal peers_changed(states: Dictionary)\nsignal status_changed(text: String)\n"
		+ "func join(_lobby_id: String, _avatar: Node3D) -> void:\n\tpass\nfunc leave() -> void:\n\tpass\n"
	)
	stub.reload()
	Presence.set_script(stub)


func _on_ws_message(type: String, _payload: Dictionary) -> void:
	match type:
		"lobby.state":
			_ws_states += 1
		"lobby.members":
			_ws_members += 1


# --- session et navigation (comme main.gd) --------------------------------------------------------------------


## Connexion par jeton (déjà obtenu par le script) puis ouverture de l'application, comme après l'écran de connexion.
func _sign_in(token: String) -> bool:
	Session.close()
	Realtime.disconnect_from_server()
	Api.logout()
	Api.token = token
	var me: Dictionary = await Api.get_json("/api/v1/auth/me")
	if not _check(me["ok"], "GET /auth/me avec le jeton", str(me["error"])):
		return false
	Api.user = me["data"]
	print("  compte %s (%s)" % [Api.user["username"], Api.user["role"]])
	await _goto(MAIN)
	return true


func _goto(scene_path: String) -> void:
	var old := get_tree().current_scene
	var old_id := old.get_instance_id() if old != null else 0
	get_tree().change_scene_to_file(scene_path)
	await _until(
		func() -> bool:
			var current := get_tree().current_scene
			return current != null and current.get_instance_id() != old_id and current.scene_file_path == scene_path
	)
	await _frames()


## Écran affiché par main.gd (accueil, lobby…), identifié par son script.
func _wait_screen(script_path: String, timeout_s := WAIT_S) -> Control:
	var screen: Variant = await _until(
		func() -> Variant:
			var main := get_tree().current_scene
			var current: Variant = main.get("_screen") if main != null else null
			if current is Control and is_instance_valid(current) and not (current as Control).is_queued_for_deletion():
				var script := (current as Control).get_script() as Script
				if script != null and script.resource_path == script_path:
					return current
			return null,
		timeout_s
	)
	return screen as Control
