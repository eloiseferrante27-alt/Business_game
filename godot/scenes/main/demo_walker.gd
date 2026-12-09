class_name GmixDemoWalker
extends Node
## Mode démo `--demo-walk` : ce client marche, de poste en poste, dans le monde 3D (navigation et ordres du monde,
## comme un clic « S'y rendre »), pour que les autres clients voient son avatar bouger. Il ne décide rien : les actions
## du joueur passent par l'API. Sans l'argument, ce nœud n'existe pas.

const PAUSE_S := 2.5
const WALK_MAX_MS := 20000


func _ready() -> void:
	_loop()


func _loop() -> void:
	var index := 0
	while true:
		await get_tree().process_frame
		var world := get_tree().current_scene as GmixWorld
		if world == null or not world.is_navigation_ready():
			continue
		var stations: Array = Session.spec().get("stations", [])
		if stations.is_empty():
			continue
		var station: Dictionary = stations[index % stations.size()]
		index += 1
		var player := world.get("_player") as GmixPlayer
		var node: Node3D = (world.get("_station_nodes") as Dictionary).get(str(station["id"]))
		await GmixDemoCursor.get_or_create(get_tree()).click(node)  # clic au sol montré avant l'ordre
		world.call("_go_to_station", station, node, false)
		var started := Time.get_ticks_msec()
		while player != null and is_instance_valid(player) and player.is_walking() and Time.get_ticks_msec() - started < WALK_MAX_MS:
			await get_tree().process_frame
		await get_tree().create_timer(PAUSE_S).timeout
