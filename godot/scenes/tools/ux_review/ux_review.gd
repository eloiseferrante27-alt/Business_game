extends Control
## Revue visuelle du jeu. Sans jeton : démonstration locale, aucune commande envoyée au serveur.
## -- --capture-dir=/dossier : rend le cockpit, les commandes, le tableur et la vue d'usine.
## GMIX_REVIEW_TOKEN : ouvre les vrais écrans avec une session jetable contre --api=…

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var token := OS.get_environment("GMIX_REVIEW_TOKEN")
	if not token.is_empty():
		Api.token = token
		var me: Dictionary = await Api.get_json("/api/v1/auth/me")
		if not me["ok"]:
			push_error("Session de revue indisponible : %s" % me["error"])
			return
		Api.user = me["data"]
		get_tree().change_scene_to_file("res://scenes/main/main.tscn")
		return
	_launch.call_deferred()

func _launch() -> void:
	var spec: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://scenes/tools/fixtures/learning_spec.json"))
	var views: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://scenes/tools/fixtures/learning_views.json"))
	var state: Dictionary = views["annoncee"]
	var dense_review := false
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--world-fixture="):
			var payload: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(arg.trim_prefix("--world-fixture=")))
			spec = payload["spec"]
			state = payload["state"]
			dense_review = true
	Api.user = {"id": "u1", "display_name": "Camille", "role": "player"}
	Session.lobby = {"id": "fixture-review", "spec": spec, "state": state, "my_role": "responsable_usine" if dense_review else "responsable_production", "members": [], "is_manager": false}
	var world := (load("res://scenes/world/world.tscn") as PackedScene).instantiate() as GmixWorld
	add_child(world)
	Session.lobby.erase("id")
	for connection: Dictionary in Presence.status_changed.get_connections():
		Presence.status_changed.disconnect(connection["callable"])
	var directory := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--capture-dir="):
			directory = arg.trim_prefix("--capture-dir=")
	if directory.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(directory)
	world._hud._tablet.instant = true
	await get_tree().process_frame
	if dense_review:
		await _dense_capture(world, directory)
		return
	world._hud.start_guidance(true)
	await _capture(directory.path_join("00-decouverte.png"))
	for entry: Array in [["cockpit", "01-cockpit"], ["commands", "02-commandes"], ["basics", "03-tableur"]]:
		world._hud.open_tablet(str(entry[0]))
		await _capture(directory.path_join(str(entry[1]) + ".png"))
	if world._hud._guide != -1:
		push_error("Le guide doit terminer après commandes puis SurExel")
		get_tree().quit(1)
		return
	world._hud.open_tablet("cockpit")
	await _capture(directory.path_join("10-pilotage.png"))
	world._hud.open_tablet("commands")
	await _capture(directory.path_join("11-commandes.png"))
	world._hud.open_tablet("basics")
	world._hud._tablet.open_basic("carte")
	await _capture(directory.path_join("12-carte-usine.png"))
	var maps := world._hud._tablet.find_children("*", "GmixWorldMap", true, false)
	for node: Node in maps:
		var map := node as GmixWorldMap
		if not map.is_queued_for_deletion():
			var dept: Dictionary = Session.spec()["departments"][0]
			var point := map._screen(GmixWorldMap._rect(dept["area"]).get_center())
			for down: bool in [true, false]:
				var click := InputEventMouseButton.new()
				click.position = point
				click.button_index = MOUSE_BUTTON_LEFT
				click.pressed = down
				map._gui_input(click)
			if map.selected_id != str(dept["id"]):
				push_error("Sélection du service sur la carte")
				get_tree().quit(1)
				return
			if world.is_navigation_ready() and map._preview.size() < 2:
				push_error("La destination accessible doit posséder un chemin de navigation")
				get_tree().quit(1)
				return
			await _capture(directory.path_join("14-destination.png"))
			map.change_zoom(100)
			if map.zoom != 8.0:
				push_error("Borne du zoom de la carte")
				get_tree().quit(1)
				return
			map.network = true
			map.reset_view()
	await _capture(directory.path_join("13-carte-reseau.png"))
	world._hud.open_tablet("crisis:retard_transport@s2")
	await _capture(directory.path_join("08-crise.png"))
	world._hud._guide = -1
	world._hud._tablet.guide_step = -1
	world._hud.close_panels()
	for card: PanelContainer in world._hud._crisis_cards.duplicate():
		world._hud._close_card(card)
	world._hud.overview_requested.emit()
	for i in 100:
		world._sims._process(0.05)
		world._process(0.05)
	await _capture(directory.path_join("04-usine.png"))
	var fx: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://scenes/tools/fixtures/trainer_views.json"))
	GmixDebrief.fill(world._hud._debrief_box, [{"name": "Camille", "report": fx["debrief"]}])
	world._hud._open("debrief")
	await _capture(directory.path_join("05-bilan-resultats.png"))
	var visual := world._hud._debrief_box.get_child(0) as GmixVisualDebrief
	visual.page = "moments"
	visual.render()
	await _capture(directory.path_join("06-bilan-moments.png"))
	visual.page = "learning"
	visual.render()
	await _capture(directory.path_join("07-bilan-apprentissages.png"))
	visual.entries = [{"name": "", "report": fx["debrief_guided"]}]
	visual.page = "results"
	visual.render()
	await _capture(directory.path_join("09-bilan-modulia.png"))
	get_tree().quit()

func _capture(path: String) -> void:
	for i in 8:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var result := get_viewport().get_texture().get_image().save_png(path)
	print("REVUE ", path, " : ", error_string(result))


func _dense_capture(world: GmixWorld, directory: String) -> void:
	world._hud._dismiss_intro()
	world._hud._guide = -1
	world._hud._tablet.guide_step = -1
	world._hud.close_panels()
	for i in 300:
		if world.is_navigation_ready():
			break
		await get_tree().process_frame
	if not world.is_navigation_ready():
		push_error("Navigation du monde dense non prête")
		get_tree().quit(1)
		return
	await get_tree().physics_frame
	await get_tree().physics_frame
	print("DENSE_NAV actor=", world._player.global_position, " nearest=", NavigationServer3D.map_get_closest_point(world._player.get_world_3d().navigation_map, world._player.global_position))
	var failed := false
	var checks := []
	for station: Dictionary in Session.spec().get("stations", []):
		if (station.get("modules", []) as Array).is_empty():
			continue
		var target := world._station_point(station)
		var path := NavigationServer3D.map_get_path(world._player.get_world_3d().navigation_map, world._player.global_position, target, true)
		var gap := path[-1].distance_to(target) if not path.is_empty() else INF
		checks.append({"station": station["id"], "path_points": path.size(), "gap_m": gap})
		if path.is_empty() or gap > 1.5:
			push_error("Poste inaccessible : %s (%.2f m)" % [station["id"], gap])
			failed = true
	var file := FileAccess.open(directory.path_join("navigation.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify(checks, "  "))
	file.close()
	world._hud.overview_requested.emit()
	await _settle(world)
	await _capture(directory.path_join("01-site-complet.png"))
	var dimensions: Array = Session.spec()["world"].get("size", [60, 42])
	world._sims.overview(Rect2(-Vector2(dimensions[0], dimensions[1]) / 2, Vector2(dimensions[0], dimensions[1])).grow(2))
	await _settle(world)
	await _capture(directory.path_join("02-interieur.png"))
	var yards := GmixWorldMap.industrial_yards(Session.spec()["world"])
	for i in yards.size():
		world._sims.overview(yards[i].grow(5))
		world._sims._pitch_goal = 48
		world._sims._yaw_goal = -0.25
		await _settle(world)
		await _capture(directory.path_join("0%d-cour.png" % (i + 3)))
	world._hud.toggle_map()
	await _capture(directory.path_join("05-carte-site.png"))
	print("DENSE_REVIEW ", "KO" if failed else "OK", " · %d postes contrôlés" % checks.size())
	get_tree().quit(1 if failed else 0)

func _settle(world: GmixWorld) -> void:
	for i in 100:
		world._sims._process(0.05)
		world._process(0.05)
	await get_tree().process_frame
