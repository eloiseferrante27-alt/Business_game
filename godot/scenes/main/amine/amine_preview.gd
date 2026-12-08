class_name GmixAminePreview
extends SubViewportContainer
## Native viewer of the actual Three.js geometry. No browser or simulation runs here.
signal zone_selected(id: String)
var compact_labels := false
const DIRECTORY := "res://assets/amine_world/"
const ASSETS := {
	"prop_machine": "machine", "prop_cnc_machine": "machine", "prop_production_line": "machine",
	"prop_buffer_table": "table_attente", "prop_pallet_rack": "rack_palettes",
	"prop_pallet": "palette_mp", "prop_pallet_stack": "palette_pf_filmee",
	"prop_conveyor": "convoyeur", "prop_dock_door": "quai_porte_sectionnelle",
	"prop_inspection_table": "table_controle", "prop_scrap_bin": "bac_rebut",
	"prop_packing_table": "table_emballage", "prop_pallet_wrapper": "filmeuse",
	"prop_workbench": "etabli_etau", "prop_wall_board": "tableau_planning",
	"prop_part_token": "piece_en_cours", "prop_bin_shelf": "etagere_bacs",
	"veh_forklift": "chariot_elevateur", "veh_pallet_jack": "transpalette",
	"veh_box_truck": "camion_livraison", "veh_semi_truck": "camion_livraison",
	"prop_desk_computer": "bureau_chaise", "furn_desk": "bureau_chaise",
	"furn_computer_screen": "ordinateur", "prop_kpi_screen": "tableau_ligne",
	"prop_meeting_table": "table_controle", "furn_table": "table_controle",
}
const ZONE_IDS := {"quai_dechargement":"quai", "bureau_reception":"reception", "stock_mp":"stock_mp",
	"stock_sf":"stock_mp", "stock_pf":"entrepot_pf", "chaine_production":"production",
	"controle_qualite":"qualite", "emballage":"emballage", "maintenance_pdr":"maintenance",
	"logistique_transport":"quai", "bureau_etude":"pilotage"}
const LABELS := {"stock_mp":"Stock MP", "stock_sf":"Stock SF", "entrepot_pf":"Stock PF",
	"stock_pf":"Stock PF", "logistique_transport":"Logistique", "quai_dechargement":"Quai réception",
	"production":"Production", "qualite":"Qualité", "emballage":"Emballage",
	"reception":"Réception", "maintenance":"Maintenance", "quai":"Quai", "pilotage":"Pilotage"}
static var _data: Dictionary = {}
static var _materials: Dictionary = {}
static var _meshes: Dictionary = {}
static var _library: Dictionary = {}
static var _instance_materials: Dictionary = {}
var _viewport: SubViewport
var _root: Node3D
var _content: Node3D
var _camera: Camera3D
var _yaw := 0.35
var _pitch := 0.80
var _distance := 58.0
var _target := Vector3.ZERO
var _dragging := false
var _moved := false
var _zones: Array = []
var _spec: Dictionary = {}
var _lines := 2
var _configuration := ""
var _selected := ""
var _selection: Node3D
var _played: Array = []
var _sprites: Array[Sprite3D] = []
var _labels: Array[Label3D] = []
var placed_refs: Dictionary = {}
var rendered_vertices := 0
var rendered_surfaces := 0


func _ready() -> void:
	custom_minimum_size = Vector2(0, 300)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_viewport = SubViewport.new()
	_viewport.own_world_3d = true
	_viewport.size = Vector2i(1100, 440)
	_viewport.msaa_3d = Viewport.MSAA_2X
	add_child(_viewport)
	_viewport.size_changed.connect(_update_label_sizes)
	_root = Node3D.new()
	_viewport.add_child(_root)
	var environment := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("dce9ef")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("dcefff")
	env.ambient_light_energy = 0.35
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	environment.environment = env
	_root.add_child(environment)
	var sun := DirectionalLight3D.new()
	sun.light_color = Color("fff0d4")
	sun.light_energy = 1.0
	sun.rotation_degrees = Vector3(-55, -32, 0)
	sun.shadow_enabled = true
	_root.add_child(sun)
	_camera = Camera3D.new()
	_camera.fov = 50
	_camera.far = 300
	_root.add_child(_camera)
	_load_data()
	_rebuild()
	gui_input.connect(_on_input)


func configure(spec: Dictionary, lines: int, played: Array = []) -> void:
	var configuration := str(hash(spec)) + ":" + str(lines) + ":" + str(played)
	if configuration == _configuration: return
	_configuration = configuration
	_spec = spec
	_lines = lines
	_played = played
	if is_node_ready():
		_rebuild()


func focus_zone(id: String) -> void:
	select_zone(id)
	for zone: Dictionary in _zones:
		if zone["id"] == id:
			var area: Array = zone["area"]
			_target = Vector3((area[0] + area[2]) / 2.0, 0, (area[1] + area[3]) / 2.0)
			_distance = 24
			_update_camera()
			return


func select_zone(id: String) -> void:
	_selected = id
	for label: Label3D in _labels:
		label.visible = not compact_labels or label.get_meta("zone_id") == id
	if _selection != null:
		_selection.queue_free()
	_selection = Node3D.new()
	_root.add_child(_selection)
	for zone: Dictionary in _zones:
		if zone["id"] != id: continue
		var a: Array = zone["area"]
		var material := StandardMaterial3D.new()
		material.albedo_color = Color("256c5b")
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		for side in 4:
			var marker := MeshInstance3D.new()
			var box := BoxMesh.new()
			box.size = Vector3(a[2]-a[0], 0.08, 0.18) if side < 2 else Vector3(0.18, 0.08, a[3]-a[1])
			marker.mesh = box
			marker.material_override = material
			marker.position = Vector3((a[0]+a[2])/2.0,0.12,a[1] if side == 0 else a[3]) if side < 2 else Vector3(a[0] if side == 2 else a[2],0.12,(a[1]+a[3])/2.0)
			_selection.add_child(marker)


func reset_view() -> void:
	_target = Vector3.ZERO
	_distance = 58
	_pitch = 0.80
	_yaw = 0.35
	_update_camera()


func _load_data() -> void:
	if not _data.is_empty():
		return
	_data = JSON.parse_string(FileAccess.get_file_as_string(DIRECTORY + "scene.json"))
	_index_library(_data["tree"])
	for id: String in _data["materials"]:
		var source: Dictionary = _data["materials"][id]
		var material := StandardMaterial3D.new()
		material.albedo_color = Color(source["color"])
		material.albedo_color.a = source["opacity"]
		material.roughness = source["roughness"]
		material.metallic = source["metalness"]
		if source["transparent"]:
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		if source["unshaded"]:
			material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		if source["double_sided"]:
			material.cull_mode = BaseMaterial3D.CULL_DISABLED
		if source["emissive_intensity"] > 0:
			material.emission_enabled = true
			material.emission = Color(source["emissive"])
			material.emission_energy_multiplier = source["emissive_intensity"]
		if source["map"] != null:
			var map: Dictionary = source["map"]
			material.albedo_texture = load(DIRECTORY + map["image"])
			material.uv1_scale = Vector3(map["repeat"][0], map["repeat"][1], 1)
			material.uv1_offset = Vector3(map["offset"][0], map["offset"][1], 0)
		_materials[id] = material


func _index_library(node: Dictionary) -> void:
	if node.get("asset") != null and not _library.has(node["asset"]):
		_library[node["asset"]] = node
	for child: Dictionary in node.get("children", []):
		_index_library(child)


func _mesh(id: String, materials: Array) -> ArrayMesh:
	var key := id + str(materials)
	if _meshes.has(key):
		return _meshes[key]
	var g: Dictionary = _data["geometries"][id]
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uv := PackedVector2Array()
	for i in range(0, g["position"].size(), 3):
		vertices.append(Vector3(g["position"][i], g["position"][i+1], g["position"][i+2]))
	for i in range(0, g["normal"].size(), 3):
		normals.append(Vector3(g["normal"][i], g["normal"][i+1], g["normal"][i+2]))
	for i in range(0, g["uv"].size(), 2):
		uv.append(Vector2(g["uv"][i], 1.0 - g["uv"][i+1]))
	var original: Array = g["index"]
	if original.is_empty():
		for i in vertices.size(): original.append(i)
	var indices := PackedInt32Array()
	for i in range(0, original.size(), 3):
		indices.append_array(PackedInt32Array([original[i], original[i+2], original[i+1]]))
	arrays[Mesh.ARRAY_VERTEX] = vertices
	if normals.size() == vertices.size(): arrays[Mesh.ARRAY_NORMAL] = normals
	if uv.size() == vertices.size(): arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, _materials[materials[0]])
	_meshes[key] = mesh
	return mesh


func _node(source: Dictionary, parent: Node3D, original_position: bool = true) -> Node3D:
	if source.has("instances"):
		var group := Node3D.new()
		parent.add_child(group)
		var model := source.duplicate()
		model.erase("instances")
		for entry: Dictionary in source["instances"]:
			var matrix: Array = entry["matrix"]
			var instance := _node(model, group)
			if entry["color"] != null and instance is MeshInstance3D:
				var key: String = str(instance.mesh.surface_get_material(0).get_instance_id()) + str(entry["color"])
				if not _instance_materials.has(key):
					var material: StandardMaterial3D = instance.mesh.surface_get_material(0).duplicate()
					material.albedo_color = Color(entry["color"])
					_instance_materials[key] = material
				instance.material_override = _instance_materials[key]
			instance.transform = Transform3D(Basis(Vector3(matrix[0],matrix[1],matrix[2]),Vector3(matrix[4],matrix[5],matrix[6]),Vector3(matrix[8],matrix[9],matrix[10])),Vector3(matrix[12],matrix[13],matrix[14]))
		return group
	var node: Node3D
	if source.has("geometry"):
		var mesh := MeshInstance3D.new()
		mesh.mesh = _mesh(source["geometry"], source["materials"])
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if source.get("shadow", true) else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node = mesh
	elif source.has("sprite"):
		var sprite := Sprite3D.new()
		var mat: StandardMaterial3D = _materials[source["sprite"]]
		sprite.texture = mat.albedo_texture
		sprite.pixel_size = 1.0 / float(sprite.texture.get_width())
		sprite.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		sprite.shaded = false
		sprite.no_depth_test = false
		_sprites.append(sprite)
		node = sprite
	else:
		node = Node3D.new()
	parent.add_child(node)
	node.name = str(source["name"]).validate_node_name()
	var p: Array = source["position"]
	var q: Array = source["quaternion"]
	var s: Array = source["scale"]
	if original_position: node.position = Vector3(p[0], p[1], p[2])
	node.quaternion = Quaternion(q[0], q[1], q[2], q[3])
	node.scale = Vector3(s[0], s[1], s[2])
	if node is Sprite3D:
		node.scale.y *= float(node.texture.get_width()) / float(node.texture.get_height())
	node.visible = source["visible"]
	for child: Dictionary in source.get("children", []):
		_node(child, node)
	return node


func _rebuild() -> void:
	if _content != null:
		_root.remove_child(_content)
		_content.queue_free()
	_content = Node3D.new()
	_root.add_child(_content)
	_sprites = []
	_labels = []
	placed_refs = {}
	_zones = []
	if not _spec.get("world", {}).get("objects", []).is_empty():
		_build_spec()
	else:
		_build_original()
	_batch_meshes()
	for zone: Dictionary in _zones:
		var area: Array = zone["area"]
		var label := Label3D.new()
		label.set_meta("zone_id", zone["id"])
		label.text = LABELS.get(zone.get("source_id",zone["id"]), LABELS.get(zone["id"], str(zone.get("label", zone["id"].replace("_", " ")))))
		if not _played.is_empty():
			label.text += " · " + ("Joué" if _played.has(zone["id"]) else "IA")
		label.font_size = 40
		label.fixed_size = true
		label.pixel_size = 0.0006
		label.outline_size = 8
		label.modulate = Color("24483f")
		label.outline_modulate = Color("ffffff")
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = true
		label.position = Vector3((area[0]+area[2])/2.0, 2.5, (area[1]+area[3])/2.0)
		_content.add_child(label)
		_labels.append(label)
	select_zone(_selected)
	_update_label_sizes()
	_update_camera()


func _update_label_sizes() -> void:
	for label: Label3D in _labels:
		label.pixel_size = 0.0006 * 720.0 / maxf(_viewport.size.y, 1)


func _batch_meshes() -> void:
	# Original assets contain thousands of small primitives. Preserve their exact transformed
	# vertices while batching by material (one draw surface per material, no 20k MeshInstances).
	var batches := {}
	var meshes := _content.find_children("*", "MeshInstance3D", true, false)
	for child: MeshInstance3D in meshes:
		if not child.is_visible_in_tree(): continue
		var mesh := child.mesh
		for surface in mesh.get_surface_count():
			var mat: Material = child.material_override if child.material_override != null else mesh.surface_get_material(surface)
			if mat == null: continue
			if not batches.has(mat):
				var tool := SurfaceTool.new()
				tool.begin(Mesh.PRIMITIVE_TRIANGLES)
				tool.set_material(mat)
				batches[mat] = tool
			(batches[mat] as SurfaceTool).append_from(mesh, surface, _content.global_transform.affine_inverse()*child.global_transform)
	var combined := ArrayMesh.new()
	var batch_index := 0
	rendered_vertices = 0
	rendered_surfaces = 0
	for mat: Material in batches:
		if combined.get_surface_count() >= 200:
			_add_batch(combined, batch_index)
			batch_index += 1
			combined = ArrayMesh.new()
		(batches[mat] as SurfaceTool).commit(combined)
	for child: MeshInstance3D in meshes:
		child.visible = false
		child.mesh = null
	_add_batch(combined, batch_index)


func _add_batch(mesh: ArrayMesh, index: int) -> void:
	if mesh.get_surface_count() == 0: return
	var instance := MeshInstance3D.new()
	instance.name = "BatchedGeometry%d" % index
	instance.mesh = mesh
	_content.add_child(instance)
	rendered_surfaces += mesh.get_surface_count()
	for surface in mesh.get_surface_count(): rendered_vertices += mesh.surface_get_array_len(surface)


func _build_original() -> void:
	for id: String in _data["zones"]:
		if id == "bureau_etude": continue  # Original renderer folds engineering into production.
		var z: Dictionary = _data["zones"][id]
		_zones.append({"id":ZONE_IDS.get(id,id), "source_id":id, "label":z.get("title",ZONE_IDS.get(id,id).replace("_"," ")), "area":[z["x"]-z["w"]/2.0,z["z"]-z["d"]/2.0,z["x"]+z["w"]/2.0,z["z"]+z["d"]/2.0]})
	for source: Dictionary in _data["tree"]["children"]:
		if source.get("asset") == "panneau_bloc": continue  # Native zone labels replace the original signs.
		var p: Array = source["position"]
		# Production rows come from the source renderer; omit rows above the chosen count.
		var row := -1
		for i in 4:
			if absf(float(p[2]) - (-4.0 + i * 1.5)) < 0.12 and absf(float(p[0])) < 10:
				row = i
		if row >= _lines:
			continue
		_node(source, _content)


func _build_spec() -> void:
	# Godot's generated plan supplies positions. Models remain the original Amine meshes.
	var world: Dictionary = _spec["world"]
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(300, 240)
	ground.mesh = plane
	var grass := StandardMaterial3D.new()
	grass.albedo_color = Color("9cc97a")
	ground.material_override = grass
	ground.position.y = -0.06
	_content.add_child(ground)
	if world.get("template", "") != "campus":
		for source: Dictionary in _data["tree"]["children"]:
			var p: Array = source["position"]
			if source.has("geometry") and is_zero_approx(float(p[0])) and is_zero_approx(float(p[1])) and is_equal_approx(float(p[2]),-0.5):
				var floor_node := _node(source, _content)
				var size: Array = world.get("size",[48,30])
				floor_node.position = Vector3.ZERO
				floor_node.scale = Vector3(float(size[0])/68.0,1,float(size[1])/34.0)
				break
	for dep: Dictionary in _spec.get("departments", []):
		if dep.get("external", false): continue
		_zones.append(dep)
		var a: Array = dep["area"]
		var floor_mesh := MeshInstance3D.new()
		var floor_box := BoxMesh.new()
		floor_box.size = Vector3(a[2]-a[0], 0.04, a[3]-a[1])
		floor_mesh.mesh = floor_box
		floor_mesh.position = Vector3((a[0]+a[2])/2.0, 0, (a[1]+a[3])/2.0)
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color("e3e8df") if _zones.size()%2 else Color("d7e5df")
		floor_mesh.material_override = mat
		_content.add_child(floor_mesh)
	var objects: Array = world.get("objects", []).duplicate(true)
	var line_rows := {}
	for item: Dictionary in objects:
		var ref: String = str(item["ref"]) if item.get("ref") != null else ""
		if ref.begins_with("machine:l"):
			line_rows[int(ref.split(":")[1].trim_prefix("l").split("-")[0])] = item["position"][1]
	if not line_rows.is_empty() and _lines > line_rows.size():
		var stride: float = float(line_rows.get(2, float(line_rows[1])+3.0)) - float(line_rows[1])
		var originals := objects.duplicate()
		for number in range(line_rows.size()+1, _lines+1):
			for item: Dictionary in originals:
				var ref: String = str(item["ref"]) if item.get("ref") != null else ""
				if not (ref.begins_with("machine:l1-") or ref.begins_with("buffer:l1-")): continue
				var extra: Dictionary = item.duplicate(true)
				extra["ref"] = ref.replace(":l1-", ":l%d-" % number)
				extra["position"][1] += stride*(number-1)
				objects.append(extra)
	for item: Dictionary in objects:
		var ref: String = str(item["ref"]) if item.get("ref") != null else ""
		if ref.begins_with("machine:l") or ref.begins_with("buffer:l"):
			var number := int(ref.split(":")[1].trim_prefix("l").split("-")[0])
			if number > _lines: continue
		var id: String = ASSETS.get(item["asset"], "")
		if id.is_empty() or not _library.has(id): continue
		var node := _node(_library[id], _content, false)
		var p: Array = item["position"]
		node.position = Vector3(p[0], 0, p[1])
		if not ref.is_empty(): placed_refs[ref] = node.position
		node.rotation.y = deg_to_rad(float(item.get("rotation", 0)))
	if not _zones.is_empty():
		var bounds := Rect2()
		for z: Dictionary in _zones:
			var a: Array = z["area"]
			bounds = bounds.merge(Rect2(a[0],a[1],a[2]-a[0],a[3]-a[1]))
		_target = Vector3(bounds.get_center().x,0,bounds.get_center().y)
		_distance = maxf(48, maxf(bounds.size.x, bounds.size.y)*1.3)


func _update_camera() -> void:
	for sprite: Sprite3D in _sprites:
		sprite.visible = _distance < 32
	_camera.position = _target + Vector3(sin(_yaw)*cos(_pitch),sin(_pitch),cos(_yaw)*cos(_pitch))*_distance
	_camera.look_at(_target)


func _on_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_distance = clampf(_distance*(0.9 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.1),12,160)
			_update_camera()
		elif event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				_dragging = true
				_moved = false
			else:
				_dragging = false
				if not _moved: _pick(event.position)
	elif event is InputEventMouseMotion and _dragging:
		if event.relative.length() > 1: _moved = true
		_yaw -= event.relative.x*0.008
		_pitch = clampf(_pitch+event.relative.y*0.005,0.25,1.4)
		_update_camera()


func _pick(point: Vector2) -> void:
	var screen := point * Vector2(_viewport.size) / size
	var start := _camera.project_ray_origin(screen)
	var ray := _camera.project_ray_normal(screen)
	var hit: Variant = Plane(Vector3.UP,0).intersects_ray(start,ray)
	if hit == null: return
	for zone: Dictionary in _zones:
		var a: Array = zone["area"]
		if Rect2(a[0],a[1],a[2]-a[0],a[3]-a[1]).has_point(Vector2(hit.x,hit.z)):
			select_zone(zone["id"])
			zone_selected.emit(zone["id"])
			return
