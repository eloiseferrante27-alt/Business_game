extends Node
## Actual world-schema integration checks, with real usine options and generated-world fixture.
func _ready() -> void:
	var schema := GmixWorldSchema.new()
	add_child(schema)
	var pack: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/template_world/usine_options.json"))
	schema.setup(pack)
	await get_tree().process_frame
	var preview := schema._preview
	schema._change("options", {"lines":1})
	await get_tree().process_frame
	await get_tree().process_frame
	var one := _vertices(preview)
	assert(schema.locks["options"][0].button_pressed)
	assert(schema.locks["options"][1].call()["lines"] == 1)
	schema.locks["options"][2].call({"lines":3})
	await get_tree().process_frame
	await get_tree().process_frame
	var three := _vertices(preview)
	assert(three > one, "Number of lines must change real rendered geometry")
	var spec: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://scenes/tools/fixtures/usine_spec.json"))
	schema.show_spec(spec)
	await get_tree().process_frame
	assert(preview.placed_refs["machine:l1-m1"] == Vector3(-9,0,-6), "Preview must use Godot placement")
	var zone: Dictionary = preview._zones.filter(func(z: Dictionary) -> bool: return z["id"] == "production")[0]
	var a: Array = zone["area"]
	var point := Vector3((a[0]+a[2])/2.0,0,(a[1]+a[3])/2.0)
	var screen := preview._camera.unproject_position(point)*preview.size/Vector2(preview._viewport.size)
	preview._pick(screen)
	assert(schema._selected == "production", "Real camera ray must select production")
	assert(preview._selection.get_child_count() == 4)
	print("TEMPLATE_SCHEMA_OK lines vertices ", one, " -> ", three, "; Godot placement; real ray selection; locks")
	get_tree().quit()

func _vertices(preview: GmixTemplatePreview) -> int:
	return preview.rendered_vertices
