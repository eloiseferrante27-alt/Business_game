extends Control
## Contrôle de l'onglet « Mission » de la tablette (scénario à décisions, pilote MODULIA) sans API : la vraie tablette
## reçoit les vues publiques produites par le serveur (fixtures/modulia_views.json, tirées de gmix.game.scenario) pour
## l'accueil, une étape en cours, une étape avec conséquences et le bilan. Échec (code 1) sur une erreur de script ou si
## une vue d'étape montre le corrigé.
##   Godot --path godot res://scenes/tools/scenario_check/scenario_check.tscn -- [--capture=/dossier]
func _ready() -> void:
	var args := {}
	for arg in OS.get_cmdline_user_args():
		var pair := arg.trim_prefix("--").split("=", true, 1)
		args[pair[0]] = pair[1] if pair.size() > 1 else ""
	var views: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://scenes/tools/fixtures/modulia_views.json"))
	var base: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://scenes/tools/fixtures/usine_state.json"))
	var spec: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://scenes/tools/fixtures/usine_spec.json"))
	var tablet := preload("res://scenes/tablet/tablet.tscn").instantiate() as GmixTablet
	tablet.instant = true
	add_child(tablet)
	var failed := false
	for step: String in views:
		Session.lobby = {"spec": spec, "state": base.merged({"scenario": views[step]}, true), "is_manager": false, "members": [], "my_role": ""}
		tablet.open("mission")
		await get_tree().process_frame
		await get_tree().process_frame
		var shown := _texts(tablet)
		var leaked := step != "bilan" and ("points (référence" in shown or "Corrigé" in shown)
		failed = failed or leaked or not ("Mission" in shown)
		print("SCENARIO_VIEW %s textes=%d corrigé_visible=%s" % [step, shown.length(), "bilan" == step])
		if args.has("capture"):
			await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_png(str(args["capture"]).path_join("mission_%s.png" % step))
		tablet.close()
	print("SCENARIO_CHECK ", "KO" if failed else "OK")
	get_tree().quit(1 if failed else 0)


func _texts(node: Node) -> String:
	var out := ""
	for child in node.get_children():
		if child is Label:
			out += (child as Label).text + "\n"
		elif child is Button:
			out += (child as Button).text + "\n"
		out += _texts(child)
	return out
