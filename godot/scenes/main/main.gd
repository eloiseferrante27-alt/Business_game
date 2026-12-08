extends Control
## Coquille du client : connexion, puis accueil selon le rôle (joueur, formateur, admin) et salle du lobby.
## Le monde 3D est une scène à part (scenes/world) ; au retour, on revient à la salle du lobby ouvert.
## Mode --smoke : écran de diagnostic headless (scripts\smoke.ps1). Modes --server et --presence-probe :
## serveur de partie et sonde de présence, sans interface (autoload Presence).

const BOOT := "res://scenes/boot/boot.tscn"
const WORLD := "res://scenes/world/world.tscn"
const SCREENS := {
	"login": preload("res://scenes/main/login_screen.gd"),
	"home": preload("res://scenes/main/home_screen.gd"),
	"lobby": preload("res://scenes/lobby/lobby_screen.gd"),
	"group": preload("res://scenes/group/group_screen.gd"),
	"draft": preload("res://scenes/draft/draft_screen.gd"),
}

var _screen: Control


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if "--server" in args or "--presence-probe" in args:
		return  # processus sans interface : l'autoload Presence fait tout
	if "--smoke" in args:
		get_tree().change_scene_to_file.call_deferred(BOOT)
		return
	RenderingServer.set_default_clear_color(Ui.BACKDROP)
	Api.unauthorized.connect(_on_unauthorized)
	var demo := _demo_args(args)
	if not demo.is_empty():
		_demo_join(demo["token"], demo["lobby"])  # mode démo (vidéo, second poste) : jamais sans ces deux arguments
		return
	if Api.token.is_empty():
		_show("login")
	elif not Session.lobby.is_empty():
		_show("lobby")
	else:
		_show("home")


func _show(target: String) -> void:
	match target:
		"diagnostic":
			get_tree().change_scene_to_file(BOOT)
			return
		"world":
			get_tree().change_scene_to_file(WORLD)
			return
		"logout":
			Session.close()
			Realtime.disconnect_from_server()
			Api.logout()
			target = "login"
		"home":
			Session.close()
			if not Realtime.is_open():
				Realtime.connect_to_server()
	if _screen != null:
		_screen.queue_free()
	_screen = SCREENS[target].new()
	_screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_screen.connect("navigate", _show)
	add_child(_screen)


func _on_unauthorized() -> void:
	_show("logout")

## `--demo-token <jwt> --demo-lobby <code>` (ou `=`) : connexion par jeton et entrée dans le lobby par son code, sans saisie
## (second poste de la vidéo de démonstration, client exporté sans clavier). Vide si l'un des deux manque.
func _demo_args(args: PackedStringArray) -> Dictionary:
	var found := {}
	for i in args.size():
		for key in ["token", "lobby"]:
			var flag: String = "--demo-" + key
			if args[i] == flag and i + 1 < args.size():
				found[key] = args[i + 1]
			elif args[i].begins_with(flag + "="):
				found[key] = args[i].trim_prefix(flag + "=")
	return found if found.has("token") and found.has("lobby") else {}


func _demo_join(token: String, code: String) -> void:
	Api.token = token
	var me: Dictionary = await Api.get_json("/api/v1/auth/me")
	if not me["ok"]:
		_show("login")
		return
	Api.user = me["data"]
	Realtime.connect_to_server()
	var res: Dictionary = await Api.post_json("/api/v1/lobbies/join", {"code": code})
	if not res["ok"]:
		_show("home")  # code refusé : l'utilisateur voit l'accueil et le message d'erreur de l'API reste dans les journaux
		push_warning("démo : lobby %s refusé : %s" % [code, res["error"]])
		return
	Session.open(res["data"])
	_show("lobby")
	Session.lobby_changed.connect(_demo_enter_world)
	_demo_enter_world()


## Dès que la partie est ouverte, le poste passe dans le monde 3D ; ensuite le client se comporte normalement.
func _demo_enter_world() -> void:
	if Session.state().get("status") == "running":
		Session.lobby_changed.disconnect(_demo_enter_world)
		_show("world")
