extends Node
## Joue pour de vrai la partie de référence (ai/demo/usine-partie-reference.yaml) dans le vrai client, pour filmer la
## vidéo de démonstration : fenêtre 1920x1080, sous-titres, cartons, rythme réglable. Lancement : run_demo.ps1 (même
## dossier), qui crée les comptes jetables, convertit les YAML en JSON et appelle :
##   Godot --path godot --resolution 1920x1080 res://scenes/tools/demo_run/demo_run.tscn -- --api=URL --reference=ref.json
##       --captions=captions.json [--speed=1.0] [--out=%TEMP%\gmix_demo] [--no-llm]
## Jetons (variables d'environnement) : GMIX_DEMO_TRAINER_TOKEN, GMIX_DEMO_PLAYER1..4_TOKEN (dans l'ordre de role_plan).
## Le formateur crée le jeu par l'écran de création (graine du YAML), les quatre joueurs rejoignent, puis chaque semaine les
## décisions du YAML sont prises : par l'interface (tablette) pour les rôles de `ui_plan`, par l'API pour les autres. Après
## chaque semaine, les KPI réels sont comparés à ceux du YAML : au moindre écart, arrêt (code 1), jamais de suite divergente.
## Journal pour le montage : <out>\timeline.json (début et fin de chaque séquence et de chaque semaine).
## Limites assumées : la présence ENet (avatars des autres joueurs) est remplacée par une doublure inerte, comme flow_test.

const MAIN := "res://scenes/main/main.tscn"
const WORLD := "res://scenes/world/world.tscn"
const HOME_SCRIPT := "res://scenes/main/home_screen.gd"
const LOGIN_SCRIPT := "res://scenes/main/login_screen.gd"
const LOBBY_SCRIPT := "res://scenes/lobby/lobby_screen.gd"
const WAIT_S := 30.0
const WS_WAIT_S := 45.0
const TALK_WAIT_S := 240.0
const BAND_RESERVE := 150  # px réservés en bas pour le bandeau de sous-titres (écrans 2D et tablette)
const WALK_MAX_S := 16.0  # marche d'un poste à l'autre : au plus ce temps réel (4,5 m/s), jamais accélérée
const KPI_TOLERANCE := 0.051  # les pourcentages du YAML ont une décimale
const SEQUENCES := ["1_introduction", "2_lancement", "3_deroulement", "4_imprevus", "5_resultats", "6_conclusion"]


## Intercepte les erreurs du moteur et des scripts : une partie filmée n'en contient aucune.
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


var _ref := {}
var _caps := {}
var _rhythm := {}
var _speed := 1.0
var _no_llm := false
var _out_dir := ""
var _trainer_token := ""
var _tokens: Array[String] = []
var _names: Array[String] = []
var _roles: Array = []  # config.role_plan : le joueur i tient le rôle i
var _lobby_id := ""
var _join_code := ""
var _game: Dictionary = {}
var _vars := {}
var _events: Array = []
var _spoken: Array = []
var _kpi_checks: Array = []
var _dialogues: Array = []
var _started_unix := 0.0
var _started_ms := 0
var _started_video := 0.0  # secondes de la vidéo du client principal au départ du script
var _failures: Array[String] = []
var _catcher := ErrorCatcher.new()
var _done := false
var _layer: CanvasLayer
var _curtain: ColorRect
var _band: PanelContainer
var _band_label: Label
var _card: Control
var _card_kicker: Label
var _card_title: Label
var _card_text: Label
var _fade: Tween
var _remote_role := ""  # --remote-player : rôle tenu depuis un second poste (client démo), décisions par l'API
var _remote_index := -1
var _remote_cmd := ""
var _remote_api := ""
var _walk_shot := false  # une seule capture en marche
var _overlay := false  # --overlay=on : bandeau et cartons incrustés (répétitions) ; off (défaut) : image propre, textes ajoutés au montage
var _open_caption := {}
var _highlight := false  # temps fort : posé explicitement par chaque séquence (le reste est accéléré au montage)
var _segments: Array = []
var _sequence := 0
var _local_roles: Array[String] = []  # --local-players : rôles tenus par d'autres instances locales du client (décisions par l'API)
var _local_cmd := ""
var _external: Array[String] = []  # rôles joués depuis un autre client (distant + locaux) : jamais filmés par cette fenêtre
var _cursor: GmixDemoCursor
var _shots := false # --shots : une capture à la fin de chaque séquence et semaine (%TEMP%\gmix_imgs\demo)
var _shots_dir := OS.get_environment("TEMP").path_join("gmix_imgs/demo")


func _ready() -> void:
	if get_tree().current_scene == self:
		# Lancé comme scène principale : le jeu change de scène et détruirait ce nœud ; une seconde instance pilote.
		var runner: Node = (get_script() as GDScript).new()
		runner.name = "DemoRunner"
		get_tree().root.add_child.call_deferred(runner)
		return
	_run()


# --- déroulement -----------------------------------------------------------------------------------------------


func _run() -> void:
	var args := _arguments()
	_speed = maxf(float(args.get("speed", "1")), 0.05)
	GmixDemoCursor.speed = _speed
	_cursor = GmixDemoCursor.get_or_create(get_tree())
	_no_llm = args.has("no-llm")
	_shots = args.has("shots")
	_remote_role = str(args.get("remote-player", ""))
	_remote_cmd = str(args.get("remote-launcher", ""))
	_remote_api = str(args.get("remote-api", AppConfig.api_base_url))
	for role in str(args.get("local-players", "")).split(",", false):
		_local_roles.append(role)
	_local_cmd = str(args.get("local-launcher", ""))
	_external = _local_roles.duplicate()
	if not _remote_role.is_empty():
		_external.append(_remote_role)
	_out_dir = str(args.get("out", OS.get_environment("TEMP").path_join("gmix_demo")))
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_ref = _read_json(str(args.get("reference", "")))
	_caps = _read_json(str(args.get("captions", "")))
	if _ref.is_empty() or _caps.is_empty():
		_finish("fichiers --reference et --captions illisibles")
		return
	_rhythm = _caps["rhythm"]
	_roles = _ref["config"]["role_plan"]
	_overlay = str(args.get("overlay", "off")) == "on"
	if _overlay:
		GmixTablet.bottom_reserve = BAND_RESERVE
	OS.add_logger(_catcher)
	if _external.is_empty():
		_stub_presence()  # avec un second poste, la vraie présence réseau montre les avatars des deux côtés
	_build_overlay()
	_started_unix = Time.get_unix_time_from_system()
	_started_ms = Time.get_ticks_msec()
	_started_video = GmixDemoSync.video_s()
	add_child(GmixDemoSync.new("main", _out_dir))
	var watchdog := get_tree().create_timer(7200.0)
	watchdog.timeout.connect(func() -> void: _finish("délai global dépassé"))
	print("DEMO api=%s vitesse=%s llm=%s" % [AppConfig.api_base_url, _speed, "non" if _no_llm else "oui"])
	var steps: Array[Callable] = [_preflight, _seq_intro, _seq_tour, _seq_launch, _seq_weeks, _seq_results, _seq_conclusion]
	for step in steps:
		if not await step.call() or _done:
			break
	_finish("")


func _finish(reason: String) -> void:
	if _done:
		return
	_done = true
	_caption_end()
	var shown := 0.0
	var total := snappedf(_elapsed(), 0.01)
	if not _segments.is_empty():
		_segments.back()["t_end"] = total
	for segment: Dictionary in _segments:
		if segment["highlight"]:
			shown += float(segment["t_end"]) - float(segment["t_start"])
	print("DEMO temps forts : %.0f s sur %.0f s (à vitesse %s)" % [shown, total, _speed])
	if not reason.is_empty():
		_failures.append(reason)
	for entry in _catcher.take():
		_failures.append("erreur du moteur : " + entry)
	_flush_timeline()
	print("DEMO %s : %d semaine(s) contrôlée(s), %d séquence(s) journalisée(s)" % ["OK" if _failures.is_empty() else "KO", _kpi_checks.size(), _events.size() >> 1])
	for failure in _failures:
		print("DEMO ECHEC %s" % failure)
	if not _external.is_empty():  # les clients lancés tiennent la sortie du script ouverte : on les ferme ici
		OS.execute("powershell.exe", ["-NoProfile", "-Command", "Get-CimInstance Win32_Process | Where-Object { [string]$_.CommandLine -match '--demo-token=ey' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }"])
	get_tree().quit(0 if _failures.is_empty() else 1)


func _fail(message: String) -> bool:
	print("DEMO ECHEC %s" % message)
	_failures.append(message)
	return false


func _need(condition: bool, message: String) -> bool:
	if not condition:
		return _fail(message)
	return true


func _preflight() -> bool:
	var health: Dictionary = await Api.get_json("/health")
	if not _need(health["ok"], "API injoignable : " + str(health["error"])):
		return false
	_trainer_token = OS.get_environment("GMIX_DEMO_TRAINER_TOKEN")
	for i in _roles.size():
		_tokens.append(OS.get_environment("GMIX_DEMO_PLAYER%d_TOKEN" % (i + 1)))
		var me := await _raw(_tokens[i], HTTPClient.METHOD_GET, "/api/v1/auth/me")
		if not _need(me["ok"], "jeton du joueur %d invalide (lancer run_demo.ps1) : %s" % [i + 1, me["error"]]):
			return false
		_names.append(str(me["data"]["display_name"]))
	if not _remote_role.is_empty():
		_remote_index = _roles.find(_remote_role)
		if not _need(_remote_index >= 1 and not _remote_cmd.is_empty(), "--remote-player : rôle du plan autre que le premier, avec --remote-launcher"):
			return false
	if not _local_roles.is_empty():
		if not _need(not _local_cmd.is_empty() and _local_roles.all(func(r: String) -> bool: return _roles.find(r) >= 1), "--local-players : rôles du plan autres que le premier, avec --local-launcher"):
			return false
	var cfg: Dictionary = _ref["config"]
	var generated: Dictionary = cfg["generated"]
	var offers: Array = []
	for offer: Dictionary in generated["offers"]:
		offers.append("%s, %s, %d jour(s), %s €" % [offer["supplier"], offer["profile"], int(offer["lead_time"]), str(offer["unit_cost"]).replace(".", ",")])
	var targets: Dictionary = generated["targets"]
	_vars = {
		"company": generated["company"], "client": generated["client"], "pitch": generated["pitch"], "product": generated["product"]["name"],
		"suppliers": "; ".join(offers), "bottleneck": generated["bottleneck"],
		"otif_goal": GameText.number(targets["otif"]), "trs_goal": GameText.number(targets["trs"]), "cash_goal": GameText.number(targets["cash_final"]),
		"cash0": GameText.number(generated["initial_cash"]), "weeks": cfg["params"]["weeks"],
	}
	print("DEMO partie %s : %d semaines, graine %s, rôles %s" % [_ref["id"], (_ref["weeks"] as Array).size(), cfg["params"]["seed"], _roles])
	return true


# --- séquence 1 : introduction -----------------------------------------------------------------------------------


func _seq_intro() -> bool:
	_mark("start", "1_introduction")
	_set_highlight(true, "Introduction")
	await _curtain_to(1.0, 0.01)
	await _mark_ready()
	await _card_show("intro")
	_card.visible = false  # le pitch et les objectifs sont dits sur de vraies images (connexion, puis semaine 1)
	_mark("end", "1_introduction")
	return true


# --- tour de l'application : ce qui marche, montré une fois ----------------------------------------------------------


## Connexion saisie caractère par caractère dans l'écran du jeu, accueil du formateur et ses onglets (rien de grisé).
func _seq_tour() -> bool:
	_mark("start", "1b_tour")
	_set_highlight(true, "Tour de l'application")
	Api.token = ""
	Api.user = {}
	await _goto(MAIN)
	var login := await _wait_screen(LOGIN_SCRIPT)
	if not _need(login != null, "écran de connexion absent"):
		return false
	await _curtain_to(0.0)
	await _say(_caps["lines"]["s1_pitch"], false)  # lu pendant la saisie de la connexion
	await _wait(1.0)
	await _type(login.get("_username") as LineEdit, OS.get_environment("GMIX_DEMO_TRAINER_USER"))
	await _type(login.get("_password") as LineEdit, OS.get_environment("GMIX_DEMO_TRAINER_PASSWORD"))
	await _action_pause()
	await _click((login.get("_login_button") as Button))
	var home := await _wait_screen(HOME_SCRIPT)
	if not _need(home != null, "connexion refusée : l'accueil n'apparaît pas"):
		return false
	await _until(func() -> bool: return not ((home.get("_options") as Dictionary).is_empty()))
	await _say(_caps["lines"]["tour_home"])
	var tabs := home.find_children("*", "TabContainer", true, false)[0] as TabContainer
	var mode := home.get("_mode_select") as OptionButton
	await _pick(mode, 1)
	tabs.current_tab = 0
	await _say(_caps["lines"]["tour_design"])
	await _pick(mode, 0)
	await _say(_caps["lines"]["tour_params"])
	for step: Array in [[1, "tour_games"], [2, "tour_sessions"], [3, "tour_accounts"]]:
		tabs.current_tab = step[0]
		await _say(_caps["lines"][step[1]])
	await _curtain_to(1.0)
	_mark("end", "1b_tour")
	return true


# --- séquence 2 : lancement ------------------------------------------------------------------------------------------


func _seq_launch() -> bool:
	_mark("start", "2_lancement")
	_set_highlight(false, "Lancement")
	await _sign_in(_trainer_token)
	var home := await _wait_screen(HOME_SCRIPT)
	if not _need(home != null, "écran d'accueil du formateur absent"):
		return false
	await _until(func() -> bool: return not ((home.get("_options") as Dictionary).is_empty()))
	await _curtain_to(0.0)
	_set_highlight(true, "Formulaire de création")
	if not await _create_game(home):
		return false
	if not await _create_lobby(home):
		return false
	_set_highlight(false, "Rejoindre et lancer")
	if not await _join_players():
		return false
	if not await _start_game():
		return false
	return true


## Formulaire de création par paramètres (POST /games) rempli champ par champ avec les valeurs du YAML, graine comprise.
func _create_game(home: Control) -> bool:
	var params: Dictionary = _ref["config"]["params"]
	await _pick(home.get("_mode_select") as OptionButton, 0)
	await _frames(3)
	await _say(_caps["lines"]["s2_form"])
	var packs: Array = (home.get("_options") as Dictionary).get("packs", [])
	if packs.size() > 1 and int(home.get("_pack_index")) != _index_of(packs, str(params["pack"])):
		await _pick(home.get("_pack_select") as OptionButton, _index_of(packs, str(params["pack"])))
		await _frames(3)
	var pack: Dictionary = home.call("_current_pack")
	await _pick(home.get("_theme_select") as OptionButton, _index_of(pack["themes"], str(params["theme"])))
	await _action_pause()
	for pair: Array in (home.get("_module_checks") as Array):
		(pair[1] as CheckBox).button_pressed = pair[0] in params["modules"]
	await _action_pause()
	var toggle := _button(home, "Options avancées : caractère, difficulté, durée, aléas")
	if not _need(toggle != null, "bouton des options avancées absent"):
		return false
	if not (home.get("_advanced") as Control).visible:
		await _click(toggle)
	await _frames(3)
	for pair: Array in (home.get("_agent_checks") as Array):
		(pair[1] as CheckBox).button_pressed = pair[0] in params["extra_agents"]
	await _pick(home.get("_tone_select") as OptionButton, _index_of(pack["tones"], str(params["agent_tone"])))
	await _action_pause()
	await _say(_caps["lines"]["s2_form_level"])
	await _pick(home.get("_difficulty_select") as OptionButton, _index_of(pack["difficulties"], str(params["difficulty"])))
	await _pick(home.get("_events_select") as OptionButton, _index_of(pack["events"], str(params["events"])))
	(home.get("_weeks") as SpinBox).value = params["weeks"]
	(home.get("_products") as SpinBox).value = params["products"]
	var controls: Dictionary = home.get("_option_controls")
	for key: String in params.get("options", {}):
		if not _need(controls.has(key), "option du pack « %s » absente du formulaire" % key):
			return false
		(controls[key] as SpinBox).value = params["options"][key]
	(home.get("_players_min") as SpinBox).value = params["players_min"]
	(home.get("_players_max") as SpinBox).value = params["players_max"]
	await _action_pause()
	var seed_field := home.get("_seed") as LineEdit
	_reveal(seed_field)
	await _say(_caps["lines"]["s2_form_seed"], false)
	await _type(seed_field, str(int(params["seed"])))
	await _wait(_reading(_caps["lines"]["s2_form_seed"]) * 0.5)
	var button := home.get("_generate_button") as Button
	var status := home.get("_status") as Label
	status.text = ""
	_reveal(button)
	await _click(button)
	var done: Variant = await _until(func() -> bool: return not button.disabled and not status.text.is_empty(), 120.0)
	if not _need(done != null and status.text.begins_with("Business game prêt"), "génération du jeu en échec : " + status.text):
		return false
	_game = await _latest_game(_trainer_token)
	if not await _check_generated():
		return false
	await _say(_caps["lines"]["s2_generated"])
	return true


## Le jeu généré doit être celui du YAML (même graine, mêmes paramètres, même entreprise, mêmes objectifs).
func _check_generated() -> bool:
	if not _need(not _game.is_empty() and _game["status"] == "ready", "jeu créé introuvable ou non prêt"):
		return false
	var applied: Dictionary = _game["spec"]["params"]
	var params: Dictionary = _ref["config"]["params"]
	for key: String in params:
		if not _need(_same(applied.get(key), params[key]), "paramètre %s : le jeu a %s, le YAML %s" % [key, applied.get(key), params[key]]):
			return false
	var generated: Dictionary = _ref["config"]["generated"]
	var meta: Dictionary = _game["spec"]["meta"]
	if not _need(meta["company"] == generated["company"], "entreprise : %s au lieu de %s (graine différente ?)" % [meta["company"], generated["company"]]):
		return false
	var targets: Dictionary = _game["spec"]["targets"]
	for key: String in ["otif", "trs", "stockouts", "cash_final"]:
		if not _need(is_equal_approx(float(targets[key]), float(generated["targets"][key])), "objectif %s : %s au lieu de %s" % [key, targets[key], generated["targets"][key]]):
			return false
	var autopilot: Dictionary = _game["review"]["autopilot"]
	var expected: Dictionary = _ref["comparisons"]["pilote_automatique"]
	return _need(absf(float(autopilot["final_cash"]) - float(expected["cash"]["final"])) < 1.0, "pilote automatique : trésorerie %s au lieu de %s" % [autopilot["final_cash"], expected["cash"]["final"]])


## Égalité de valeurs JSON : 33 et 33.0, dictionnaires et listes comparés élément par élément.
func _same(a: Variant, b: Variant) -> bool:
	if a is Dictionary and b is Dictionary:
		return (a as Dictionary).size() == (b as Dictionary).size() and (a as Dictionary).keys().all(func(k: Variant) -> bool: return (b as Dictionary).has(k) and _same(a[k], b[k]))
	if a is Array and b is Array:
		return (a as Array).size() == (b as Array).size() and range((a as Array).size()).all(func(i: int) -> bool: return _same(a[i], b[i]))
	if (a is int or a is float) and (b is int or b is float):
		return is_equal_approx(float(a), float(b))
	return a == b


func _create_lobby(home: Control) -> bool:
	(home.find_children("*", "TabContainer", true, false)[0] as TabContainer).current_tab = 1  # onglet « Mes jeux »
	await _frames(3)
	var row: Variant = await _until(func() -> Variant: return _game_row(home, str(_game["title"])))
	if not _need(row != null, "ligne du jeu absente de la liste"):
		return false
	var launch := _button(row as Node, "Lancer une session")
	if not _need(launch != null, "bouton « Lancer une session » absent"):
		return false
	_reveal(launch)
	await _say(_caps["lines"]["s2_session"], false)
	await _action_pause()
	await _click(launch)
	var dialog: Variant = await _until(func() -> Variant: return _dialog(home))
	if not _need(dialog != null, "fenêtre du nom de session absente"):
		return false
	var edit := (dialog as ConfirmationDialog).find_children("*", "LineEdit", true, false)[0] as LineEdit
	await _type(edit, "Démonstration G-mix")
	await _click((dialog as ConfirmationDialog).get_ok_button())
	var lobby := await _wait_screen(LOBBY_SCRIPT)
	if not _need(lobby != null, "salle du lobby absente"):
		return false
	_lobby_id = str(Session.lobby["id"])
	_join_code = str(Session.lobby["join_code"])
	_vars["code"] = _join_code
	await _say(_caps["lines"]["s2_session"])
	return true


func _join_players() -> bool:
	await _say(_caps["lines"]["s2_join"], false)
	# Joueur 1 par l'écran d'accueil (code d'accès) ; les trois autres par l'API pendant qu'il voit la salle se remplir.
	await _curtain_to(1.0)
	await _sign_in(_tokens[0])
	var home := await _wait_screen(HOME_SCRIPT)
	await _curtain_to(0.0)
	if not _need(home != null, "accueil du joueur 1 absent"):
		return false
	var field := home.get("_code_field") as LineEdit
	await _type(field, _join_code)
	await _action_pause()
	var join := _button(home, "Rejoindre")
	if not _need(join != null, "bouton « Rejoindre » absent"):
		return false
	await _click(join)
	var lobby := await _wait_screen(LOBBY_SCRIPT)
	if not _need(lobby != null, "salle absente pour le joueur 1"):
		return false
	await _wait(_reading(_caps["lines"]["s2_join"]) * 0.5)
	for i in range(1, _tokens.size()):
		if _roles[i] in _external:
			continue
		var joined := await _raw(_tokens[i], HTTPClient.METHOD_POST, "/api/v1/lobbies/join", {"code": _join_code})
		if not _need(joined["ok"], "le joueur %d ne rejoint pas : %s" % [i + 1, joined["error"]]):
			return false
		await _wait(1.0)
	for k in _local_roles.size():  # instances locales : chacune enregistre sa propre image
		if not await _launch_client(_local_roles[k], _local_cmd, _api_here(), "local_player_%d.json" % (k + 1), "local_join"):
			return false
	if _remote_index >= 0 and not await _launch_client(_remote_role, _remote_cmd, _remote_api, "remote_player.json", "remote_join"):
		return false
	await Session.reload()
	var seated: Variant = await _until(func() -> bool: return (Session.lobby.get("members", []) as Array).size() == _tokens.size() and (Session.seats().get("roles", []) as Array).size() == _roles.size(), WS_WAIT_S)
	if not _need(seated != null, "salle : %d joueurs et plan à %d rôles attendus" % [_tokens.size(), _roles.size()]):
		return false
	var plan: Array = Session.seats()["roles"]
	if not _need(plan.size() == _roles.size() and _roles.all(func(r: Variant) -> bool: return r in plan), "plan de rôles %s différent du YAML %s" % [plan, _roles]):
		return false
	await _say(_caps["lines"]["s2_roles"], false)
	var title := GameText.role_title(Session.spec(), str(_roles[0]))
	var take: Button = null
	for candidate in _buttons(lobby, "Prendre ce rôle"):
		var card := candidate.get_parent().get_parent()
		if card.get_child(0).get_child(0) is Label and (card.get_child(0).get_child(0) as Label).text == title:
			take = candidate
	if not _need(take != null and not take.disabled, "bouton « Prendre ce rôle » du rôle %s absent ou grisé" % title):
		return false
	await _action_pause()
	await _click(take)
	if not _need(await _until(func() -> bool: return Session.my_role() == str(_roles[0])) != null, "le joueur 1 n'a pas obtenu son rôle"):
		return false
	await _wait(_reading(_caps["lines"]["s2_roles"]) * 0.4)
	for i in range(1, _tokens.size()):
		var chose := await _raw(_tokens[i], HTTPClient.METHOD_PUT, "/api/v1/lobbies/%s/role" % _lobby_id, {"game_role": _roles[i]})
		if not _need(chose["ok"], "le joueur %d ne prend pas le rôle %s : %s" % [i + 1, _roles[i], chose["error"]]):
			return false
		await _wait(0.8)
	await _wait(_reading(_caps["lines"]["s2_roles"]) * 0.3)
	return true


## Second poste (VM ou seconde instance locale) : jeton et code écrits dans remote_player.json, commande de lancement
## exécutée (`{api}`, `{token}`, `{code}`, `{role}` remplacés), puis attente de son entrée dans le lobby.
func _launch_client(role: String, template: String, api: String, file_name: String, line: String) -> bool:
	var token := _tokens[_roles.find(role)]
	var info := {"api": api, "token": token, "lobby_code": _join_code, "role": role}
	var file := FileAccess.open(_out_dir.path_join(file_name), FileAccess.WRITE)
	if not _need(file != null, "%s non écrit dans %s" % [file_name, _out_dir]):
		return false
	file.store_string(JSON.stringify(info, "\t"))
	file.close()
	var command := template.format({"api": api, "token": token, "code": _join_code, "role": role, "out": _out_dir.path_join("local_%s" % role)})
	var pid := OS.create_process("powershell.exe", ["-NoProfile", "-Command", command])
	if not _need(pid > 0, "commande de lancement d'un autre client impossible : %s" % template):
		return false
	await _say(str(_caps["lines"][line]).format({"role": GameText.role_title(Session.spec(), role)}), false)
	var me := await _raw(token, HTTPClient.METHOD_GET, "/api/v1/auth/me")
	var member: Variant = await _until(
		func() -> Variant:
			for m: Dictionary in Session.lobby.get("members", []):
				if str(m["user_id"]) == str(me["data"]["id"]):
					return m
			return null,
		120.0
	)
	return _need(member != null, "le client du rôle %s n'a pas rejoint le lobby en 120 s (commande : %s ; réseau %s joignable ?)" % [role, template, api])


func _api_here() -> String:
	return AppConfig.api_base_url


## Repère de mise en page pour le montage (grid = les deux vidéos côte à côte, focus = la fenêtre `target` seule).
## Aucune fenêtre ne bouge : le montage compose les deux captures.
func _layout(kind: String, target := "main") -> void:
	await _frames(2)
	_mark("layout", kind, {"window": target})

func _start_game() -> bool:
	await _curtain_to(1.0)
	var lobby := await _open_lobby_as(_trainer_token)
	await _curtain_to(0.0)
	if lobby == null:
		return false
	await _say(_caps["lines"]["s2_start"], false)
	var start := lobby.get("_start_button") as Button
	if not _need(start != null and start.visible and not start.disabled, "bouton « Lancer la partie » absent"):
		return false
	await _action_pause()
	await _click(start)
	if not _need(await _until(func() -> bool: return Session.state().get("status") == "running") != null, "la partie ne passe pas en cours"):
		return false
	await _wait(_reading(_caps["lines"]["s2_start"]))
	return true


# --- séquences 2 (semaine 1) à 4 : les semaines -----------------------------------------------------------------------------


func _seq_weeks() -> bool:
	var weeks: Array = _ref["weeks"]
	for key: String in ["s1_suppliers", "s1_bottleneck", "s1_goals"]:
		await _say(_caps["lines"][key])
	for entry: Dictionary in weeks:
		var week := int(entry["week"])
		if week == 2:
			_mark("end", "3_deroulement")
			_mark("start", "4_imprevus")
		if not await _play_week(entry):
			return false
	_mark("end", "4_imprevus")
	return true


func _play_week(entry: Dictionary) -> bool:
	var week := int(entry["week"])
	var detailed := week in (_caps["highlight_weeks"] as Array)  # semaine 1 : tout en détail ; les autres : seulement vue grid et Rejeu
	_set_highlight(detailed, "semaine %d" % week)
	_mark("start", "week_%d" % week, {"event": entry["event"]})
	_vars["week"] = week
	await _say(_caps["weeks"][str(week)])
	var plan: Dictionary = (_caps["ui_plan"] as Dictionary).get(str(week), {})
	var ui_roles: Array = (plan.get("before", []) as Array).filter(func(turn: Dictionary) -> bool: return turn["role"] not in _external).map(func(turn: Dictionary) -> Variant: return turn["role"])
	var by_role := _decisions_by_role(entry)
	var grid: String = str((_caps.get("layouts", {}) as Dictionary).get(str(week), ""))
	if not grid.is_empty() and not _external.is_empty():  # vue « 4 écrans » le temps que les autres rôles transmettent leurs décisions
		_vars["roles"] = ", ".join(_roles.map(func(r: String) -> String: return GameText.role_title(Session.spec(), r)))
		_set_highlight(true, "vue grid semaine %d" % week)
		await _layout("grid")
		await _wait(1.5)
		_shot("layout_grid_w%d" % week)
		await _say(_caps["lines"][grid], false)
	# 1. rôles joués par l'API (hors écran), 2. rôles filmés par l'interface (tablette), dans l'ordre du plan.
	for role: String in by_role:
		if role not in ui_roles and not await _api_turn(role, by_role[role]):
			return false
	if not grid.is_empty() and not _external.is_empty():
		await _layout("focus")
		await _wait(1.0)
		_shot("layout_focus_w%d" % week)
		_set_highlight(detailed, "semaine %d" % week)
	if entry.has("no_action") and entry["no_action"] != null:
		await _say(str(_caps["lines"]["no_action"]).format({"text": entry["no_action"]}))
	for turn: Dictionary in plan.get("before", []):
		if turn["role"] in _external:
			continue
		if not await _ui_turn(turn, by_role.get(turn["role"], []), true):
			return false
	for i in _roles.size():  # les autres déclarent « prêt » par l'API
		if _roles[i] not in ui_roles:
			var ready := await _raw(_tokens[i], HTTPClient.METHOD_POST, "/api/v1/lobbies/%s/ready" % _lobby_id, {"ready": true})
			if not _need(ready["ok"], "prêt du joueur %d refusé : %s" % [i + 1, ready["error"]]):
				return false
	if week == 1:
		_mark("end", "2_lancement")
		_mark("start", "3_deroulement")
	if not await _advance_week(entry):
		return false
	_mark("end", "week_%d" % week, {"event": entry["event"]})
	for turn: Dictionary in plan.get("after", []):
		if turn["role"] in _external:
			continue
		if not await _ui_turn(turn, [], false):
			return false
	return true


func _decisions_by_role(entry: Dictionary) -> Dictionary:
	var out := {}
	for decision: Dictionary in entry["decisions"]:
		if not out.has(decision["role"]):
			out[decision["role"]] = []
		(out[decision["role"]] as Array).append(decision)
	return out


## Décisions d'un rôle envoyées par l'API (le joueur n'est pas à l'écran) ; la réponse doit être le résumé du moteur du YAML.
func _api_turn(role: String, decisions: Array) -> bool:
	var token := _tokens[_roles.find(role)]
	var title := GameText.role_title(Session.spec(), role)
	await _say(str(_caps["lines"]["api_turn_remote" if role in _external else "api_turn"]).format({"role": title, "why": decisions[0]["why"]}))
	for d: Dictionary in decisions:
		var res := await _raw(token, HTTPClient.METHOD_POST, "/api/v1/lobbies/%s/actions" % _lobby_id, {"module": d["module"], "action": d["action"], "values": d["values"]})
		if not _need(res["ok"], "action %s/%s de %s refusée : %s" % [d["module"], d["action"], role, res["error"]]):
			return false
		if not _need(str(res["data"]["summary"]) == str(d["engine_summary"]), "action %s/%s : résumé « %s » au lieu de « %s »" % [d["module"], d["action"], res["data"]["summary"], d["engine_summary"]]):
			return false
		await _action_pause()
	return true


## Tour d'un joueur filmé : changement de compte, entrée dans le monde 3D, questions aux personnages, formulaires de la
## tablette (valeurs du YAML), puis « Prêt » dans la tablette (sauf tour `after`, sans décision ni appel).
func _ui_turn(turn: Dictionary, decisions: Array, ready: bool) -> bool:
	var role := str(turn["role"])
	var index := _roles.find(role)
	var title := GameText.role_title(Session.spec(), role)
	await _hush()
	await _curtain_to(1.0)
	var lobby := await _open_lobby_as(_tokens[index])
	if lobby == null:
		return false
	var world := await _enter_world(lobby)
	await _curtain_to(0.0)
	if world == null:
		return false
	var hud := world.get("_hud") as GmixHud
	await _say(str(_caps["lines"]["turn_switch"]).format({"name": _names[index], "role": title}), false)
	await _wait(1.2)
	for ask: Dictionary in turn.get("ask", []):
		if not await _ask(world, ask):
			return false
	var shown_why := ""
	var at := ""
	for d: Dictionary in decisions:
		if str(d["why"]) != shown_why:
			shown_why = str(d["why"])
			await _say(str(_caps["lines"]["decision"]).format({"role": title, "why": shown_why}), false)
		var station := _station_for(str(d["module"]), str(d["action"]))
		if int(_vars["week"]) == 1 and not station.is_empty() and str(station["id"]) != at:  # marche montrée une fois (semaine 1)
			at = str(station["id"])
			hud.close_panels()
			_vars["station"] = str(station["label"])
			await _say(_caps["lines"]["walk_station"], false)
			await _walk_to_station(world, station)
		if not await _decide(hud, d):
			return false
	if shown_why != "":
		await _wait(_reading(shown_why) * 0.4)
	if ready and not await _click_ready(hud):
		return false
	hud.close_panels()
	return true


## Question réelle à un personnage : le modèle de dialogue répond à partir des faits du moteur.
func _ask(world: Node, ask: Dictionary) -> bool:
	var hud := world.get("_hud") as GmixHud
	var agent := {}
	for candidate: Dictionary in Session.spec()["agents"]:
		if str(candidate["name"]).begins_with(str(ask["npc"])):
			agent = candidate
	if not _need(not agent.is_empty(), "personnage introuvable : %s" % ask["npc"]):
		return false
	hud.close_panels()
	for npc: GmixNpc in world.get("_agents"):  # il va voir le personnage avant de lui parler (montré en semaine 1 seulement)
		if npc.data["id"] == agent["id"] and int(_vars["week"]) == 1:
			_vars["npc"] = str(agent["name"])
			await _say(_caps["lines"]["walk_npc"], false)
			await _cursor.click(npc as Node3D)
			await _walk(world, func() -> void: world.call("_go_to_agent", npc, false))
	await hud.open_dialogue(agent)
	await _wait(1.5)
	var input := hud.get("_dialogue_input") as LineEdit
	var question := str(ask["q"])
	await _type(input, question)
	if _no_llm:
		hud.close_panels()
		return true
	var before := (hud.get("_exchanges") as Array).size()
	input.text_submitted.emit(question)
	var answered: Variant = await _until(func() -> bool: return input.editable, TALK_WAIT_S)
	var exchanges := hud.get("_exchanges") as Array
	if not _need(answered != null and exchanges.size() == before + 1, "%s ne répond pas (Ollama lancé ?)" % ask["npc"]):
		return false
	var reply := str(exchanges.back()["reply"]).strip_edges()
	if not _need(not reply.is_empty(), "réponse vide de %s" % ask["npc"]):
		return false
	_dialogues.append({"week": int(_vars["week"]), "npc": agent["name"], "question": question, "reply": reply})
	await _wait(_reading(reply) * 0.7)
	hud.close_panels()
	await _frames(2)
	return true


## Un formulaire de la tablette, rempli comme un joueur (liste de choix, nombre) puis validé ; le résumé affiché doit
## être celui du moteur dans le YAML.
func _decide(hud: GmixHud, d: Dictionary) -> bool:
	var tablet := hud.get("_tablet") as GmixTablet
	if not tablet.is_open():
		hud.close_panels()
		hud.open_tablet("")
		await _wait(0.6)
	var button: Button = null
	for attempt in 3:
		for tab: Array in tablet.call("_tabs"):
			if not (str(tab[0]).begins_with("dept:") or str(tab[0]).begins_with("module:")):
				continue
			tablet.select_tab(str(tab[0]))
			await _frames(2)
			button = _form_button(tablet, str(d["module"]), str(d["action"]))
			if button != null:
				break
		if not _need(button != null, "formulaire %s/%s absent de la tablette" % [d["module"], d["action"]]):
			return false
		if not _need(not button.disabled, "formulaire %s/%s fermé : %s" % [d["module"], d["action"], Session.action_block(str(d["module"]), str(d["action"]))]):
			return false
		var controls: Dictionary = button.get_meta("controls")
		for field: String in d["values"]:
			if not _need(controls.has(field), "champ %s absent du formulaire %s/%s" % [field, d["module"], d["action"]]):
				return false
			var control: Control = controls[field]
			if control is SpinBox:
				(control as SpinBox).value = float(d["values"][field])
			else:
				var at := (control.get_meta("ids") as Array).find(d["values"][field])
				if not _need(at >= 0, "choix %s absent de %s (%s)" % [d["values"][field], field, control.get_meta("ids")]):
					return false
				(control as OptionButton).select(at)
		_reveal(button)
		await _action_pause()
		if is_instance_valid(button) and not _doomed(button):
			break  # la tablette ne s'est pas reconstruite pendant la pause : les valeurs saisies sont gardées
		button = null
	if not _need(button != null, "formulaire %s/%s reconstruit sans cesse" % [d["module"], d["action"]]):
		return false
	var notices := hud.get("_notices") as Node
	var known := _children(notices)
	await _click(button)
	var notice: Variant = await _until(func() -> Variant: return _new_child(notices, known))
	if not _need(notice != null, "aucune réponse à %s/%s" % [d["module"], d["action"]]):
		return false
	var label := (notice as Node).get_child(0) as Label
	if not _need(label.get_theme_color("font_color") == Ui.OK, "action %s/%s refusée : %s" % [d["module"], d["action"], label.text]):
		return false
	if not _need(label.text == str(d["engine_summary"]), "action %s/%s : résumé « %s » au lieu de « %s »" % [d["module"], d["action"], label.text, d["engine_summary"]]):
		return false
	await _frames(2)
	return true


func _form_button(tablet: Node, module_id: String, action_id: String) -> Button:
	for node in tablet.find_children("*", "Button", true, false):
		var button := node as Button
		if button.has_meta("act") and button.get_meta("act") == [module_id, action_id] and button.is_visible_in_tree() and not _doomed(button):
			return button
	return null


func _click_ready(hud: GmixHud) -> bool:
	var tablet := hud.get("_tablet") as GmixTablet
	if not tablet.is_open():
		hud.close_panels()
		hud.open_tablet("")
		await _wait(0.6)
	var ready: Variant = await _until(func() -> Variant: return _button(tablet, "Prêt pour la semaine suivante"))
	if not _need(ready != null, "bouton « Prêt pour la semaine suivante » absent de la tablette"):
		return false
	if int(_vars["week"]) == 1:  # chaque geste n'est montré qu'une fois
		await _say(str(_caps["lines"]["turn_ready"]).format({"name": str(Api.user["display_name"])}), false)
	await _reveal(ready as Control)
	await _action_pause()
	# La tablette se reconstruit sur chaque changement d'état (décision, WebSocket) : pendant les pauses le bouton a pu être
	# libéré. On le cherche de nouveau à l'instant du clic ; s'il manque vraiment, l'échec est signalé.
	ready = _button(tablet, "Prêt pour la semaine suivante")
	if not _need(ready != null, "bouton « Prêt pour la semaine suivante » disparu de la tablette avant le clic"):
		return false
	await _click((ready as Button))
	var me := str(Api.user["id"])
	if not _need(await _until(func() -> bool: return me in Session.round_view().get("ready", [])) != null, "le joueur n'est pas passé « prêt » : tour %s, notices %s" % [str(Session.round_view()), ", ".join((hud.get("_notices") as Node).get_children().map(func(n: Node) -> String: return (n.get_child(0) as Label).text))]):
		return false
	await _action_pause()
	return true


## Le formateur fait avancer la semaine depuis la salle (bouton et confirmation), puis les KPI réels sont comparés à ceux du YAML.
func _advance_week(entry: Dictionary) -> bool:
	var week := int(entry["week"])
	await _hush()
	await _curtain_to(1.0)
	var lobby := await _open_lobby_as(_trainer_token)
	await _curtain_to(0.0)
	if lobby == null:
		return false
	var rnd := await _raw(_trainer_token, HTTPClient.METHOD_GET, "/api/v1/lobbies/%s" % _lobby_id)
	if rnd["ok"]:
		print("  semaine %d : prêts %s" % [week, str((rnd["data"].get("round", {}) as Dictionary).get("ready_count", "?"))])
	if week == 1:
		await _say(_caps["lines"]["s3_advance"], false)
		await _wait(_reading(_caps["lines"]["s3_advance"]) * 0.6)
	var advance := lobby.get("_advance_button") as Button
	if not _need(advance != null and advance.visible and not advance.disabled, "bouton « Simuler la semaine %d » absent" % week):
		return false
	var played_before := (Session.state()["history"] as Array).size()
	await _click(advance)
	var dialog: Variant = await _until(func() -> Variant: return _dialog(lobby))
	if not _need(dialog != null, "confirmation de l'avance absente"):
		return false
	await _action_pause()
	await _click((dialog as ConfirmationDialog).get_ok_button())
	var played: Variant = await _until(func() -> bool: return (Session.state()["history"] as Array).size() == played_before + 1, 120.0)
	if not _need(played != null, "semaine %d non simulée" % week):
		return false
	if not await _check_kpis(entry):
		return false
	await _frames(2)
	var last: Dictionary = Session.state()["last"]
	_vars.merge({
		"otif": GameText.number(last["kpis"]["otif"]), "trs": GameText.number(last["kpis"]["trs"]), "stockouts": int(last["kpis"].get("stockouts", 0)),
		"cash": GameText.number(Session.state()["cash"]), "shipped": GameText.number(last["totals"]["served"]),
	}, true)
	await _say(_caps["lines"]["s3_result"])
	if Session.state()["status"] == "running":
		var world := await _enter_world(lobby)
		if world != null:
			await _wait(2.0)
			if week == 1:
				await _say(_caps["lines"]["s3_loop"])
				await _say(_caps["lines"]["s3_world"], false)
				var hud := world.get("_hud") as GmixHud
				hud.open_tablet("")
				await _wait(3.0)
				hud.close_panels()
				await _cross_site(world)
			elif week == 3:
				_set_highlight(true, "Rejeu semaine 3")
				var replayed := await _show_replay(world, 3, "s4_replay_late")
				_set_highlight(false, "semaine 3")
				if not replayed:
					return false
			else:
				await _wait(3.0)
	return true


## Contrôle sans triche : l'historique de l'API (week, otif, trs, cash...) doit égaler expected_kpis du YAML.
func _check_kpis(entry: Dictionary) -> bool:
	var week := int(entry["week"])
	var view := await _raw(_trainer_token, HTTPClient.METHOD_GET, "/api/v1/lobbies/%s" % _lobby_id)
	if not _need(view["ok"], "lobby illisible après la semaine %d" % week):
		return false
	var history: Array = view["data"]["state"]["history"]
	if not _need(history.size() == week, "historique de %d semaines au lieu de %d" % [history.size(), week]):
		return false
	var real: Dictionary = history[-1]
	var expected: Dictionary = entry["expected_kpis"]
	var diffs: Array[String] = []
	for key: String in expected:
		if not real.has(key) or absf(float(real[key]) - float(expected[key])) > KPI_TOLERANCE:
			diffs.append("%s : réel %s, attendu %s" % [key, real.get(key, "absent"), expected[key]])
	_kpi_checks.append({"week": week, "ok": diffs.is_empty(), "expected": expected, "real": real})
	print("  semaine %d : OTIF %s, TRS %s, trésorerie %s (YAML : %s, %s, %s)" % [week, real.get("otif"), real.get("trs"), real.get("cash"), expected["otif"], expected["trs"], expected["cash"]])
	return _need(diffs.is_empty(), "PARTIE DIVERGENTE à la semaine %d : %s" % [week, "; ".join(diffs)])


# --- séquence 5 : résultats --------------------------------------------------------------------------------------------


func _seq_results() -> bool:
	_mark("start", "5_resultats")
	_set_highlight(true, "Résultats et débrief")
	var lobby := get_tree().current_scene.get("_screen") as Control
	if not _need(lobby != null and lobby.get_script().resource_path == LOBBY_SCRIPT, "salle du formateur absente après la dernière semaine"):
		return false
	var report := await _raw(_trainer_token, HTTPClient.METHOD_GET, "/api/v1/lobbies/%s/debrief" % _lobby_id)
	if not _need(report["ok"], "débrief illisible : " + str(report["error"])):
		return false
	if not _check_final(report["data"]):
		return false
	await _say(_caps["lines"]["s5_open"], false)
	var button := lobby.get("_debrief_button") as Button
	if not _need(button != null and button.visible, "bouton « Débrief » absent"):
		return false
	await _wait(_reading(_caps["lines"]["s5_open"]) * 0.5)
	await _click(button)
	var window: Variant = await _until(func() -> Variant: return _dialog(lobby))
	if not _need(window != null, "fenêtre du débrief absente"):
		return false
	_vars["cash"] = GameText.number(Session.state()["cash"])
	await _scroll_through(window as Node, [_caps["lines"]["s5_scroll"], _caps["lines"]["s5_hasard"], _caps["lines"]["s5_compare"]])
	await _frames(3)
	_mark("end", "5_resultats")  # la fenêtre du débrief reste ouverte : la séquence 6 en sort par « Revenir au monde »
	return true


## Verdict et critères finaux de l'API == YAML (final.verdict, final.criteria).
func _check_final(report: Dictionary) -> bool:
	var final: Dictionary = _ref["final"]
	# L'API n'a pas de champ « verdict » : « gagnant » = tous les critères atteints (règle du YAML de référence).
	var verdict := "gagnant" if (report.get("criteria", []) as Array).all(func(c: Dictionary) -> bool: return c["verdict"] == "atteint") else "autre"
	if not _need(verdict == str(final["verdict"]), "verdict final « %s » au lieu de « %s »" % [verdict, final["verdict"]]):
		return false
	var got := {}
	for criterion: Dictionary in report.get("criteria", []):
		got[criterion["id"]] = criterion
	for expected: Dictionary in final["criteria"]:
		var real: Variant = got.get(expected["id"])
		if not _need(real != null, "critère %s absent du débrief" % expected["id"]):
			return false
		if not _need(absf(float(real["final"]) - float(expected["final"])) <= KPI_TOLERANCE and str(real["verdict"]) == str(expected["verdict"]), "critère %s : %s (%s) au lieu de %s (%s)" % [expected["id"], real["final"], real["verdict"], expected["final"], expected["verdict"]]):
			return false
	print("  verdict final : %s ; critères : %s" % [verdict, ", ".join(final["criteria"].map(func(c: Dictionary) -> String: return "%s=%s" % [c["id"], c["final"]]))])
	return true


## Fait défiler le contenu de la fenêtre du débrief, avec un sous-titre à chaque tiers.
@warning_ignore("integer_division")
func _scroll_through(window: Node, captions: Array) -> void:
	var biggest: ScrollContainer = null
	for node in window.find_children("*", "ScrollContainer", true, false):
		var scroll := node as ScrollContainer
		if biggest == null or scroll.get_v_scroll_bar().max_value > biggest.get_v_scroll_bar().max_value:
			biggest = scroll
	var top := 0.0 if biggest == null else maxf(0.0, biggest.get_v_scroll_bar().max_value - biggest.size.y)
	var steps := captions.size() * 30
	for i in steps:
		if i % 30 == 0:
			await _say(captions[i / 30], false)
		if biggest != null:
			biggest.scroll_vertical = int(top * float(i + 1) / float(steps))
		await _wait(_reading(captions[i / 30]) / 30.0 * 1.2)


# --- séquence 6 : conclusion ------------------------------------------------------------------------------------------------


func _seq_conclusion() -> bool:
	_mark("start", "6_conclusion")
	_set_highlight(true, "Retour au monde et conclusion")
	var lobby := get_tree().current_scene.get("_screen") as Control
	var back := lobby.find_child("DebriefWorldButton", true, false) as Button if lobby != null else null
	if not _need(back != null, "bouton « Revenir au monde » absent du débrief"):
		return false
	await _say(_caps["lines"]["s6_back"], false)
	await _wait(1.5)
	await _curtain_to(1.0)
	await _click(back)
	var world: Variant = await _until(
		func() -> Variant:
			var scene := get_tree().current_scene
			return scene if scene != null and scene.scene_file_path == WORLD and (scene as GmixWorld).is_navigation_ready() else null,
		60.0
	)
	if not _need(world != null, "le monde 3D ne se rouvre pas après le débrief"):
		return false
	await _frames(3)
	await _curtain_to(0.0)
	await _wait(_reading(_caps["lines"]["s6_back"]) * 0.5)
	_shot("world_back")
	if not await _show_replay(world as Node, int(Session.state()["weeks"]), "s6_replay"):
		return false
	var sims := (world as GmixWorld).sims_view()
	sims.set("_distance_goal", sims.distance_max)  # vue d'ensemble du site
	await _say(_caps["lines"]["s6_world"])
	await _hush()
	await _card_show("conclusion")
	_mark("end", "6_conclusion")
	return true


## Rejeu de la tablette (outil « rejeu » du formateur) sur une semaine jouée ; le sous-titre reprend le résumé affiché.
func _show_replay(world: Node, week: int, caption: String) -> bool:
	var hud := world.get("_hud") as GmixHud
	var tablet := hud.get("_tablet") as GmixTablet
	hud.close_panels()
	tablet.set("_replay_week", week)
	hud.open_tablet("tools")
	await _wait(0.8)
	for tool: Dictionary in tablet.call("_tools"):
		if tool["kind"] == "rejeu":
			tablet.call("_use", tool)
	var text: Variant = await _until(
		func() -> Variant:
			var node := tablet.find_child("ReplayText", true, false) as RichTextLabel
			return node if node != null and not node.text.contains("Chargement") else null
	)
	if not _need(text != null and (text as RichTextLabel).text.begins_with("[b]Semaine %d" % week), "Rejeu de la semaine %d absent ou vide : %s" % [week, (text as RichTextLabel).text if text != null else "?"]):
		return false
	_vars["replay"] = (text as RichTextLabel).text.split("\n")[0].replace("[b]", "").replace("[/b]", "")
	await _say(_caps["lines"][caption])
	_shot("replay_w%d" % week)
	hud.close_panels()
	await _wait(0.5)
	return true


## Le formateur traverse le site à pied entre les deux postes les plus éloignés.
func _cross_site(world: Node) -> void:
	var stations: Array = Session.spec().get("stations", [])
	if stations.size() < 2:
		return
	var a: Dictionary = stations[0]
	var b: Dictionary = a
	for s: Dictionary in stations:
		if Vector2(s["position"][0], s["position"][1]).distance_to(Vector2(a["position"][0], a["position"][1])) > Vector2(b["position"][0], b["position"][1]).distance_to(Vector2(a["position"][0], a["position"][1])):
			b = s
	_vars["from"] = str(a["label"])
	_vars["to"] = str(b["label"])
	await _say(_caps["lines"]["s3_cross"], false)
	await _walk_to_station(world, a)
	await _walk_to_station(world, b)
	await _wait(1.0)


# --- sous-titres, cartons, rideau ------------------------------------------------------------------------------------------


func _build_overlay() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = 100
	get_tree().root.add_child(_layer)
	_card = Control.new()
	_layer.add_child(_card)
	_card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_card.visible = false
	var back := ColorRect.new()
	back.color = UiTokens.FORET
	_card.add_child(back)
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	back.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var center := CenterContainer.new()
	_card.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var column := VBoxContainer.new()
	column.custom_minimum_size.x = 960
	column.add_theme_constant_override("separation", 22)
	center.add_child(column)
	column.add_child(Ui.logo(72, true))
	_card_kicker = Ui.label("", 24, UiTokens.POUSSE, true)
	_card_title = Ui.label("", 52, UiTokens.PAPIER, true)
	_card_text = Ui.label("", 26, UiTokens.MENTHE, true)
	for label: Label in [_card_kicker, _card_title, _card_text]:
		column.add_child(label)
	_curtain = ColorRect.new()
	_curtain.color = UiTokens.FORET
	_layer.add_child(_curtain)
	_curtain.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_curtain.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_curtain.modulate.a = 0.0
	_band = PanelContainer.new()
	_layer.add_child(_band)
	_band.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_band.offset_left = 90.0
	_band.offset_right = -90.0
	_band.offset_top = -150.0
	_band.offset_bottom = -28.0
	_band.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_band.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(UiTokens.FORET, 0.94)
	style.border_color = UiTokens.POUSSE
	style.border_width_left = 6
	style.set_corner_radius_all(UiTokens.RADIUS_PANEL)
	style.content_margin_left = 24
	style.content_margin_right = 24
	style.content_margin_top = 12
	style.content_margin_bottom = 12
	_band.add_theme_stylebox_override("panel", style)
	_band_label = Ui.label("", 26, UiTokens.PAPIER, true)
	_band_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_band.add_child(_band_label)
	_band.modulate.a = 0.0


func _fmt(text: String) -> String:
	return text.format(_vars)


## Sous-titre dans le bandeau ; `hold` : attend le temps de lecture avant de rendre la main.
func _say(text: String, hold := true) -> void:
	var shown := _fmt(text)
	_band_label.text = shown
	_caption_log("caption", shown)
	if _overlay:
		create_tween().tween_property(_band, "modulate:a", 1.0, 0.25 / _speed if _speed < 1.0 else 0.25)
	if hold:
		await _wait(_reading(shown))


## Segment « temps fort » ou « à accélérer » pour le montage (timeline.json, segments) ; deux segments voisins de même sorte fusionnent.
func _set_highlight(on: bool, label := "") -> void:
	var now := snappedf(_elapsed(), 0.01)
	if not _segments.is_empty():
		if _segments.back()["highlight"] == on:
			return
		_segments.back()["t_end"] = now
	_highlight = on
	_segments.append({"highlight": on, "t_start": now, "t_end": now, "label": label})


## Journal des sous-titres et cartons (timeline.json) : le montage les incruste ; `read_s` = temps de lecture minimal.
func _caption_log(type: String, text: String) -> void:
	_caption_end()
	_open_caption = {"type": type, "text": text, "t_start": snappedf(_elapsed(), 0.01), "t_end": 0.0, "read_s": snappedf(_reading(text) / _speed, 0.01), "sequence": _sequence, "highlight": _highlight}
	_spoken.append(_open_caption)


func _caption_end() -> void:
	if not _open_caption.is_empty():
		_open_caption["t_end"] = snappedf(_elapsed(), 0.01)
		_open_caption = {}


func _hush() -> void:
	_caption_end()
	create_tween().tween_property(_band, "modulate:a", 0.0, 0.25)
	await _wait(0.3)


func _card_show(key: String) -> void:
	var card: Dictionary = _caps["cards"][key]
	_card_kicker.text = _fmt(str(card["kicker"]))
	_card_title.text = _fmt(str(card["title"]))
	_card_text.text = _fmt(str(card["text"]))
	_caption_log("card", "%s : %s : %s" % [_card_kicker.text, _card_title.text, _card_text.text])
	if not _overlay:  # plan propre pendant la durée du carton ; le montage l'ajoute
		await _wait(float(_rhythm["card_hold"]))  # 4 s au plus : introduction et conclusion seulement
		_caption_end()
		return
	_card.modulate.a = 0.0
	_card.visible = true
	var tween := create_tween()
	tween.tween_property(_card, "modulate:a", 1.0, 0.6)
	await tween.finished
	await _wait(float(_rhythm["card_hold"]))
	if key == "conclusion":
		return  # le dernier carton reste affiché
	var out := create_tween()
	out.tween_property(_card, "modulate:a", 0.0, 0.6)
	await out.finished
	_caption_end()


## Rideau uni (couleur du thème) pendant un changement de compte : jamais de coupe franche ni d'écran vide.
func _curtain_to(alpha: float, seconds := 0.45) -> void:
	if _fade != null:
		_fade.kill()
	if not _overlay:  # image propre : coupe franche, aucun fondu qui voile un écran montré (le montage ajoute ses transitions)
		_curtain.modulate.a = alpha
		await _frames(2)
		return
	_fade = create_tween()
	_fade.tween_property(_curtain, "modulate:a", alpha, maxf(seconds / _speed, 0.01))
	await _fade.finished


func _reading(text: String) -> float:
	return float(_rhythm["reading_base"]) + float(_rhythm["reading_per_char"]) * float(text.length())


func _wait(seconds: float) -> void:
	await get_tree().create_timer(maxf(seconds / _speed, 0.02)).timeout


## Le curseur de la démo glisse vers le contrôle et marque le clic, puis le signal part (inerte sans curseur).
func _click(button: Control, emit := true) -> void:
	await _cursor.click(button)
	if emit and is_instance_valid(button):
		(button as BaseButton).pressed.emit()


func _action_pause() -> void:
	await _wait(float(_rhythm["action_pause"]))


## Saisie lisible, lettre par lettre (en vitesse rapide : d'un coup).
func _type(edit: LineEdit, text: String) -> void:
	await _cursor.click(edit)  # le curseur reste sur le champ pendant la saisie
	edit.text = ""
	if _speed >= 4.0:
		edit.text = text
		return
	for i in text.length():
		edit.text = text.substr(0, i + 1)
		edit.caret_column = i + 1
		await _wait(0.045)
	await _wait(0.4)


func _reveal(control: Control) -> void:
	var node: Node = control.get_parent()
	while node != null and not node is ScrollContainer:
		node = node.get_parent()
	if node != null:
		await _frames(1)
		if is_instance_valid(control) and is_instance_valid(node):  # l'écran a pu se reconstruire pendant l'image
			(node as ScrollContainer).ensure_control_visible(control)


# --- journal de montage ----------------------------------------------------------------------------------------------------


func _elapsed() -> float:
	return GmixDemoSync.video_s() - _started_video


## Marqueur de début du montage : premier écran utile affiché ; tout ce qui précède est coupé.
func _mark_ready() -> void:
	await _frames(10)
	_events.append({"type": "ready", "kind": "ready", "id": "ready", "t": snappedf(_elapsed(), 0.01)})
	print("DEMO ready t=%.1fs" % _elapsed())
	_flush_timeline()


func _mark(kind: String, id: String, extra := {}) -> void:
	var entry := {"kind": kind, "id": id, "t": snappedf(_elapsed(), 0.01), "at": Time.get_datetime_string_from_system(false, true)}
	if kind == "start" and _caps["sequences"].has(id):
		entry["title"] = _caps["sequences"][id]
	entry.merge(extra)
	if kind == "start" and SEQUENCES.has(id):
		_sequence = SEQUENCES.find(id) + 1
	entry["highlight"] = _highlight
	_events.append(entry)
	if kind == "end" or id == "1_introduction":
		_shot("%s_%s" % [kind, id])
	print("DEMO %s %s t=%.1fs" % [kind, id, entry["t"]])
	_flush_timeline()


## Capture de la fenêtre (seulement avec --shots), rangée dans %TEMP%\gmix_imgs\demo.
func _shot(name: String) -> void:
	if _shots:
		DirAccess.make_dir_recursive_absolute(_shots_dir)
		get_viewport().get_texture().get_image().save_png(_shots_dir.path_join("demo_%s.png" % name))


func _flush_timeline() -> void:
	var data := {
		"reference": _ref.get("id"), "seed": _ref["config"]["params"]["seed"] if _ref.has("config") else null, "speed": _speed, "api": AppConfig.api_base_url,
		"started_unix": _started_unix, "t0_unix": _started_unix, "started_at": Time.get_datetime_string_from_system(false, true), "overlay": _overlay,"duration_s": snappedf(_elapsed(), 0.01), "result": "OK" if _failures.is_empty() and _done else ("KO" if not _failures.is_empty() else "en cours"),
		"failures": _failures, "segments": _segments, "events": _events, "kpi_checks": _kpi_checks, "dialogues": _dialogues, "captions": _spoken,
	}
	var file := FileAccess.open(_out_dir.path_join("timeline.json"), FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(data, "\t"))


# --- outils (mêmes gestes que flow_test) ------------------------------------------------------------------------------


func _read_json(path: String) -> Dictionary:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path)) if not path.is_empty() else null
	return data if data is Dictionary else {}


func _arguments() -> Dictionary:
	var result := {}
	for arg in OS.get_cmdline_user_args():
		var pair := arg.trim_prefix("--").split("=", true, 1)
		result[pair[0]] = pair[1] if pair.size() > 1 else ""
	return result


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


func _raw(token: String, method: HTTPClient.Method, path: String, body: Variant = null, timeout_s := 120.0) -> Dictionary:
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


func _latest_game(token: String) -> Dictionary:
	var list := await _raw(token, HTTPClient.METHOD_GET, "/api/v1/games")
	if not list["ok"] or (list["data"] as Array).is_empty():
		return {}
	return (await _raw(token, HTTPClient.METHOD_GET, "/api/v1/games/%s" % list["data"][0]["id"]))["data"]


func _doomed(node: Node) -> bool:
	var current: Node = node
	while current != null:
		if current.is_queued_for_deletion():
			return true
		current = current.get_parent()
	return false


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


func _dialog(parent: Node) -> AcceptDialog:
	for child in _children(parent):
		if child is AcceptDialog and (child as AcceptDialog).visible:
			return child as AcceptDialog
	return null


func _pick(select: OptionButton, index: int) -> void:
	await _click(select, false)
	select.select(index)
	select.item_selected.emit(index)


func _index_of(items: Array, id: String) -> int:
	for i in items.size():
		if items[i]["id"] == id:
			return i
	return 0


func _game_row(home: Control, title: String) -> Variant:
	for row in _children(home.get("_games") as Node):
		var label := row.get_child(0) as Label if row.get_child_count() > 0 else null
		if label != null and label.text.begins_with(title + "  ["):
			return row
	return null


## Connexion par jeton, comme après l'écran de connexion (les mots de passe des comptes jetables ne servent à personne).
func _sign_in(token: String) -> bool:
	Session.close()
	Realtime.disconnect_from_server()
	Api.logout()
	Api.token = token
	var me: Dictionary = await Api.get_json("/api/v1/auth/me")
	if not _need(me["ok"], "GET /auth/me : " + str(me["error"])):
		return false
	Api.user = me["data"]
	await _goto(MAIN)
	if _overlay:
		(get_tree().current_scene as Control).offset_bottom = -BAND_RESERVE  # les écrans 2D s'arrêtent au-dessus du bandeau de sous-titres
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


## Compte `token` : accueil puis salle du lobby de la partie. `fresh` : la salle vient d'être créée (rien à rouvrir si déjà ouverte).
func _open_lobby_as(token: String) -> Control:
	if not await _sign_in(token):
		return null
	var home := await _wait_screen(HOME_SCRIPT)
	if not _need(home != null, "accueil absent après la connexion"):
		return null
	await home.call("_open_lobby", _lobby_id)
	var lobby := await _wait_screen(LOBBY_SCRIPT)
	if not _need(lobby != null, "salle du lobby absente"):
		return null
	return lobby


## Poste où l'on utilise une action : celui que la barre d'outils de la spec lui donne (menu « station:<type> »), sinon un
## poste de son module ; vide si le monde n'en a pas.
func _station_for(module_id: String, action_id: String) -> Dictionary:
	var kinds: Array[String] = []
	for tool: Dictionary in Session.spec().get("tools", []):
		if tool.get("action_id") == action_id:
			for selector: String in tool.get("menu", []):
				if selector.begins_with("station:") and selector != "station:machine":
					kinds.append(selector.trim_prefix("station:"))
	var stations: Array = Session.spec().get("stations", [])
	for kind in kinds:
		for station: Dictionary in stations:
			if station["kind"] == kind:
				return station
	for station: Dictionary in stations:
		if module_id in station.get("modules", []):
			return station
	return {}


func _walk_to_station(world: Node, station: Dictionary) -> void:
	var node: Node3D = (world.get("_station_nodes") as Dictionary).get(str(station["id"]))
	await _cursor.click(node)
	await _walk(world, func() -> void: world.call("_go_to_station", station, node, false))


## Le joueur marche (navigation du monde, clic « S'y rendre » sans la souris) ; la durée est bornée, la caméra le suit.
func _walk(world: Node, order: Callable) -> void:
	var player := world.get("_player") as GmixPlayer
	world.sims_view().set_follow(true)
	order.call()
	var started := Time.get_ticks_msec()
	while player.is_walking() and Time.get_ticks_msec() - started < int(WALK_MAX_S * 1000.0):
		if not _walk_shot and Time.get_ticks_msec() - started > 2500:
			_walk_shot = true
			_shot("walk")
		await get_tree().process_frame
	if player.is_walking():
		world.call("_stop_order")  # trop long : on s'arrête là (jamais de téléportation)
	await _frames(2)


func _enter_world(lobby: Control) -> Node:
	var old_id := get_tree().current_scene.get_instance_id()
	var enter := lobby.get("_enter_button") as Button
	if not _need(enter != null and enter.visible and not enter.disabled, "bouton d'entrée dans le monde 3D absent"):
		return null
	await _click(enter)
	var world: Variant = await _until(
		func() -> Variant:
			var scene := get_tree().current_scene
			return scene if scene != null and scene.get_instance_id() != old_id and scene.scene_file_path == WORLD else null,
		60.0
	)
	if not _need(world != null, "monde 3D non chargé"):
		return null
	await _frames(3)
	await _until(func() -> bool: return (world as GmixWorld).is_navigation_ready(), 60.0)
	return world as Node
