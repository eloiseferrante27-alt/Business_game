extends Node
## Reproducible visual check: Godot --path godot res://scenes/main/template_world/preview_check.tscn -- --capture=/tmp/template.png
## [--fixture=usine | --spec=/chemin/spec.json] [--played=production,pilotage] [--palette=moderne]
func _ready() -> void:
	var args := {}
	for arg in OS.get_cmdline_user_args():
		var pair := arg.trim_prefix("--").split("=", true, 1)
		args[pair[0]] = pair[1] if pair.size() > 1 else ""
	var preview := GmixTemplatePreview.new()
	preview.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(preview)
	var spec := {}
	if args.has("fixture"):
		spec = JSON.parse_string(FileAccess.get_file_as_string("res://scenes/tools/fixtures/%s_spec.json" % args["fixture"]))
	if args.has("spec"):
		spec = JSON.parse_string(FileAccess.get_file_as_string(args["spec"]))
	var played: Array = Array(str(args.get("played", "")).split(",", false))
	preview.configure(spec, int(args.get("lines", 2)), played, str(args.get("palette", "")))
	await get_tree().process_frame
	await get_tree().process_frame
	print("TEMPLATE_PREVIEW surfaces=", preview.rendered_surfaces, " vertices=", preview.rendered_vertices, " lines=", preview._lines)
	if args.has("capture"):
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(args["capture"])
		print("CAPTURE ", args["capture"])
	if args.has("check") or args.has("capture"):
		get_tree().quit()
