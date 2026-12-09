extends Node
## Circulation du campus dans le jeu : pour chaque connexion de `world.paths`, le maillage de navigation relie les deux
## portes qui la servent (1,2 m à l'intérieur de chaque pièce). Sort en code 1 si un trajet est coupé.
##   Godot --path godot res://tests/campus_navigation.tscn -- --fixture=campus_circulation
## La fixture vient du générateur actuel (world.doors, world.paths) ; campus2 et campus3 le précèdent.

const WORLD := preload("res://scenes/world/world.tscn")


func _ready() -> void:
	var args := {}
	for arg in OS.get_cmdline_user_args():
		var pair := arg.trim_prefix("--").split("=", true, 1)
		args[pair[0]] = pair[1] if pair.size() > 1 else ""
	var name := str(args.get("fixture", "campus_circulation"))
	var loaded := {}
	for kind in ["spec", "state"]:
		loaded[kind] = JSON.parse_string(FileAccess.get_file_as_string("res://scenes/tools/fixtures/%s_%s.json" % [name, kind]))
	var spec: Dictionary = loaded["spec"]
	Session.open({"id": "fixture-%s" % name, "name": name, "status": "running", "join_code": "EXEMPLE", "is_manager": true,
		"my_role": null, "members": [], "spec": spec, "state": loaded["state"], "game_title": spec["meta"]["title"]})
	var world := WORLD.instantiate() as GmixWorld
	add_child(world)
	get_tree().create_timer(120.0).timeout.connect(func() -> void: get_tree().quit(1))
	while not world.is_navigation_ready():
		await get_tree().process_frame
	for i in 5:  # la carte de navigation se synchronise quelques images après l'ajout de la région
		await get_tree().physics_frame
	var map := world.get_world_3d().navigation_map
	var rooms := {}
	for room: Dictionary in spec["world"]["rooms"]:
		rooms[room["id"]] = room["area"]
	var cut := 0
	for path: Dictionary in spec["world"]["paths"]:
		var ends: Array[Vector3] = []
		for door: Dictionary in spec["world"]["doors"]:
			if (door["connects"] as Array).has(path["departments"]):
				ends.append(NavigationServer3D.map_get_closest_point(map, _inside(door["position"], rooms[door["room_id"]])))
		var route := NavigationServer3D.map_get_path(map, ends[0], ends[1], true) if ends.size() == 2 else PackedVector3Array()
		var ok := not route.is_empty() and route[route.size() - 1].distance_to(ends[1]) < 0.5
		cut += 0 if ok else 1
		print("CAMPUS_NAV %s : %s" % [path["id"], "ok" if ok else "COUPÉ"])
	print("CAMPUS_NAV coupés : %d / %d" % [cut, (spec["world"]["paths"] as Array).size()])
	get_tree().quit(1 if cut > 0 else 0)


## Point à 1,2 m de la porte, vers l'intérieur de la pièce (perpendiculaire au bord qui porte la porte).
func _inside(position: Array, area: Array) -> Vector3:
	var door := Vector3(position[0], 0, position[1])
	var center := Vector3((area[0] + area[2]) / 2.0, 0, (area[1] + area[3]) / 2.0)
	var on_side := absf(door.x - area[0]) < 0.05 or absf(door.x - area[2]) < 0.05
	var inward := Vector3(signf(center.x - door.x), 0, 0) if on_side else Vector3(0, 0, signf(center.z - door.z))
	return door + inward * 1.2
