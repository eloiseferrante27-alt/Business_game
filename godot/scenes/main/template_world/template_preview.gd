class_name GmixTemplatePreview
extends SubViewportContainer
## Native viewer of the actual Three.js geometry. No browser or simulation runs here.
signal zone_selected(id: String)
var compact_labels := false
const DIRECTORY := "res://assets/template_world/"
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
static var _color_materials: Dictionary = {}
## Couleurs d'une palette d'ambiance (pack ambiances[].palette, backend spec.PALETTES ; spec world.palette) : sol, cour,
## dalle et pièces, façades selon le style du bâtiment, routes, clôture, portes piétonnes et logistiques.
const PALETTES := {
	"reference": {"ground": "9cc97a", "yard": "bfc3bb", "slab": "d9dcd6", "room": "eceee9", "bardage": "8e9aa3",
		"brique": "a5553f", "road": "4a4e52", "mark": "f2f2ee", "fence": "5f6b66", "pietonne": "2f8f5b", "logistique": "e08a1e"},
	"moderne": {"ground": "8fbf86", "yard": "c9cdd2", "slab": "e3e7eb", "room": "f5f7f9", "bardage": "4f6274",
		"brique": "6f7d88", "road": "393d43", "mark": "ffffff", "fence": "3f4a55", "pietonne": "1e88e5", "logistique": "f4a300"},
	"classique": {"ground": "a7b787", "yard": "b9ae9b", "slab": "d3cbbd", "room": "e5ddce", "bardage": "8a8f80",
		"brique": "9c4a32", "road": "55524d", "mark": "f0e6c8", "fence": "5a4a3a", "pietonne": "4c7a3a", "logistique": "c0632a"},
	"epure": {"ground": "c6dabd", "yard": "e6e8e5", "slab": "f1f2f0", "room": "fcfcfb", "bardage": "dde2e5",
		"brique": "d6cdc5", "road": "8d9196", "mark": "ffffff", "fence": "b4babe", "pietonne": "5fa587", "logistique": "e0ac55"},
}
const DOOR_WIDTH := {"logistique": 4.0, "pietonne": 2.0}  # backend layout.DOOR_M
const LABEL_FONT := 34
var palette_override := ""  # palette choisie dans le formulaire, avant que la spec ne soit reconçue
var _viewport: SubViewport
var _root: Node3D
var _content: Node3D
var _camera: Camera3D
var _yaw := 0.35
var _pitch := 0.80
var _distance := 95.0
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
var _world_assets: Array = []  # modèles 3D des produits et du décor (review.world_assets du jeu conçu)
var _assets_key := ""
const ASSET_SPACING := 8.0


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
	_camera.far = 700
	_root.add_child(_camera)
	_load_data()
	_rebuild()
	gui_input.connect(_on_input)


func configure(spec: Dictionary, lines: int, played: Array = [], palette: String = "") -> void:
	palette_override = palette
	var configuration := str(hash(spec)) + ":" + str(lines) + ":" + str(played) + ":" + palette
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
		label.set_meta("wanted", not compact_labels or label.get_meta("zone_id") == id)
	_place_labels()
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
	_distance = 95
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
	_place_world_assets()
	for zone: Dictionary in _zones:
		var area: Array = zone["area"]
		var label := Label3D.new()
		label.set_meta("zone_id", zone["id"])
		label.text = LABELS.get(zone.get("source_id",zone["id"]), LABELS.get(zone["id"], str(zone.get("label", zone["id"].replace("_", " ")))))
		if not _played.is_empty():
			label.text += " · " + ("Joué" if _played.has(zone["id"]) else "IA")
		label.set_meta("area", (area[2]-area[0]) * (area[3]-area[1]))
		label.set_meta("wanted", true)
		label.font_size = LABEL_FONT
		label.fixed_size = true
		label.pixel_size = 0.0006
		label.outline_size = 10
		label.modulate = Color("24483f")
		label.outline_modulate = Color("ffffff")
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = true
		label.position = Vector3((area[0]+area[2])/2.0, 3.4, (area[1]+area[3])/2.0)  # au-dessus des façades (2,6 m)
		_content.add_child(label)
		_labels.append(label)
	select_zone(_selected)
	_update_label_sizes()
	_update_camera()


func _update_label_sizes() -> void:
	for label: Label3D in _labels:
		label.pixel_size = 0.0006 * 720.0 / maxf(_viewport.size.y, 1)
	_place_labels()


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
	_build_surroundings()


const KENNEY := "res://assets/_sources/"
## Modèles réalistes Poly Haven (CC0, assets/_sources/polyhaven) à l'échelle réelle : [id, x, z, rotation en degrés].
const REAL_PROPS := [
	["Barrel_01", -44, -19, 0], ["Barrel_01", -43, -19, 30], ["barrel_03", -44, -18, 0], ["barrel_03", -43, -18, 60],
	["Barrel_01", -42, -19, 10], ["industrial_pastic_container", -40, -19, 0], ["industrial_pastic_container", -39.3, -19, 0],
	["plastic_crate_03", -38.5, -19, 0], ["metal_trash_can", -46, -14, 90],
	["metal_trash_can", -46, -11.5, 90], ["concrete_road_barrier", -88, -40, 0], ["concrete_road_barrier", -86.4, -40, 0],
	["concrete_road_barrier", -84.8, -40, 0],
	["power_box_01", 37, 18, 180], ["power_box_01", 37.6, 18, 180], ["utility_box_02", 39, 18, 180],
	["exterior_aircon_unit", 34, -21, 0], ["exterior_aircon_unit", 30, -21, 0], ["portable_generator", 41, 17, 45],
	["propane_tank", 42.5, 17.5, 0], ["propane_tank", 43, 17.5, 0], ["propane_tank", 42.7, 18, 0],
	["flood_lights", -62, -21, 45], ["flood_lights", 62, 20, -135],
]
## Zone industrielle autour de la parcelle du template (x -68..68, z -23..22, clôture comprise) : x -> est, z -> sud.
const NEIGHBOURS := [  # [modèle, x, z, emprise en m, rotation en degrés]
	["kenney-city-kit-industrial/building-q.glb", -70, -82, 44, 0], ["kenney-city-kit-industrial/building-e.glb", -18, -80, 34, 180],
	["kenney-city-kit-industrial/building-s.glb", 34, -80, 42, 0], ["kenney-city-kit-industrial/building-k.glb", 88, -78, 30, 90],
	["kenney-city-kit-industrial/building-i.glb", -72, 82, 30, 180], ["kenney-city-kit-industrial/building-o.glb", -24, 80, 28, 0],
	["kenney-city-kit-industrial/building-j.glb", 22, 82, 30, 180], ["kenney-city-kit-industrial/building-q.glb", 80, 84, 44, 180],
]


## Routes, usines voisines, cuves, conteneurs, parking de camions et lampadaires ; fusionné ensuite par _batch_meshes.
func _build_surroundings() -> void:
	_box(Vector3(0, -0.12, 0), Vector3(340, 0.1, 300), Color("a9b89a"))  # terrain de la zone
	for z: float in [-32.0, 31.0]:  # routes nord et sud, entre la clôture et les arbres
		_road(Vector3(0, 0, z), Vector3(300, 0, 8))
	_road(Vector3(-82, 0, 0), Vector3(8, 0, 280))  # route transversale ouest
	_road(Vector3(-75, 0, -0.5), Vector3(14, 0, 6))  # accès au quai depuis la route ouest
	for item: Array in NEIGHBOURS:
		_prop(item[0], Vector3(item[1], 0, item[2]), item[3], item[4])
		_box(Vector3(item[1], -0.06, item[2]), Vector3(item[3] + 12, 0.04, item[3] + 12), Color("b7b9b6"))  # parvis
	for i in 3:  # cuves à l'est
		_prop("kenney-city-kit-industrial/detail-tank-large.glb", Vector3(96, 0, -14 + i * 13), 11, 0)
	for row in 3:  # parc de conteneurs, deux de haut
		for col in 2:
			var height := 0.0
			for level in 2 - (row + col) % 2:
				var box := _prop("kenney-city-kit-industrial/shipping-container-a.glb", Vector3(118 + col * 6, height, -14 + row * 14), 12, 90 * (col % 2))
				height += box.size.y
	_box(Vector3(112, -0.06, 0), Vector3(50, 0.04, 56), Color("9a9d98"))
	_box(Vector3(-110, -0.06, 0), Vector3(40, 0.04, 70), Color("8f9290"))  # parking poids lourds
	for i in 6:
		_prop("kenney-car-kit/" + ("delivery.glb" if i % 2 == 0 else "van.glb"), Vector3(-104 - (i % 2) * 14, 0, -28 + i * 11), 9 if i % 2 == 0 else 6, 90)
	for x in range(-140, 150, 40):  # lampadaires réalistes le long des routes (17 600 sommets chacun : espacés)
		_prop(_real("street_lamp_01"), Vector3(x, 0, -37), 0, 0)
		_prop(_real("street_lamp_01"), Vector3(x, 0, 36), 0, 180)
	for x: float in [-70.0, 50.0]:  # bouches d'incendie (52 000 sommets chacune)
		_prop(_real("fire_hydrant"), Vector3(x, 0, -37.5), 0, 0)
	for item: Array in REAL_PROPS:
		_prop(_real(item[0]), Vector3(item[1], 0, item[2]), 0, item[3])


## Modèle posé au sol, mis à l'échelle pour que son emprise la plus grande vaille `footprint` mètres (0 : échelle réelle,
## modèles Poly Haven en mètres) ; renvoie sa boîte.
func _prop(path: String, position: Vector3, footprint: float, yaw_degrees: float) -> AABB:
	var node: Node3D = (load(KENNEY + path) as PackedScene).instantiate()
	_content.add_child(node)
	var box := AABB()
	var first := true
	for mesh: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		var b := node.global_transform.affine_inverse() * mesh.global_transform * mesh.get_aabb()
		box = b if first else box.merge(b)
		first = false
	var factor := 1.0 if footprint <= 0.0 else footprint / maxf(maxf(box.size.x, box.size.z), 0.001)
	node.scale = Vector3.ONE * factor
	node.rotation_degrees.y = yaw_degrees
	node.position = position - Vector3(0, box.position.y * factor, 0)
	return AABB(box.position * factor, box.size * factor)


func _real(id: String) -> String:
	return "polyhaven/%s/%s.gltf" % [id, id]


func _road(center: Vector3, size: Vector3) -> void:
	_box(center + Vector3(0, -0.04, 0), Vector3(size.x, 0.06, size.z), Color("4a4e52"))
	var along_x := size.x >= size.z
	var length := size.x if along_x else size.z
	for i in int(length / 10.0):  # marquage central en tirets
		var offset := -length / 2.0 + 5.0 + i * 10.0
		var dash := Vector3(offset, 0, 0) if along_x else Vector3(0, 0, offset)
		_box(center + dash + Vector3(0, 0.0, 0), Vector3(3, 0.02, 0.25) if along_x else Vector3(0.25, 0.02, 3), Color("f2f2ee"))


func _box(center: Vector3, size: Vector3, color: Color) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	if not _color_materials.has(color):  # une matière par couleur : _batch_meshes fusionne par matière
		var material := StandardMaterial3D.new()
		material.albedo_color = color
		material.roughness = 0.95
		_color_materials[color] = material
	mesh.material = _color_materials[color]
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.position = center
	_content.add_child(instance)


## Modèles du jeu conçu : Poly Haven (glTF servi par l'API, mis en cache dans user://) ou volumes simples de l'IA.
func set_world_assets(assets: Array) -> void:
	var key := str(hash(assets))
	if key == _assets_key: return
	_assets_key = key
	_world_assets = assets
	if is_node_ready() and _content != null:
		_place_world_assets()


## Une rangée devant l'usine (au sud des zones), un objet tous les ASSET_SPACING mètres, chacun nommé.
func _place_world_assets() -> void:
	var old := _content.get_node_or_null("WorldAssets")
	if old != null: old.queue_free()
	if _world_assets.is_empty(): return
	var holder := Node3D.new()
	holder.name = "WorldAssets"
	_content.add_child(holder)
	var front := 0.0
	for zone: Dictionary in _zones:
		front = maxf(front, float(zone["area"][3]))
	var start := -(_world_assets.size() - 1) * ASSET_SPACING / 2.0
	for i in _world_assets.size():
		var entry: Dictionary = _world_assets[i]
		var spot := Vector3(start + i * ASSET_SPACING, 0, front + 6.0)
		var label := Label3D.new()
		label.text = str(entry.get("name", ""))
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.fixed_size = true
		label.pixel_size = 0.0006
		label.font_size = 36
		label.outline_size = 8
		label.modulate = Color("24483f")
		label.position = spot + Vector3(0, 4.5, 0)
		holder.add_child(label)
		match str(entry.get("source", "")):
			"shapes": holder.add_child(_shape_node(entry.get("parts", []), spot))
			"polyhaven": _load_polyhaven(holder, entry, spot)


func _shape_node(parts: Array, spot: Vector3) -> Node3D:
	var node := Node3D.new()
	node.position = spot
	for part: Dictionary in parts:
		var size := Vector3(part["size"][0], part["size"][1], part["size"][2])
		var mesh: PrimitiveMesh
		match str(part["shape"]):
			"cylinder":
				var cylinder := CylinderMesh.new()
				cylinder.top_radius = maxf(size.x, size.z) / 2.0
				cylinder.bottom_radius = cylinder.top_radius
				cylinder.height = size.y
				mesh = cylinder
			"sphere":
				var sphere := SphereMesh.new()
				sphere.radius = maxf(size.x, size.z) / 2.0
				sphere.height = size.y
				mesh = sphere
			_:
				var box := BoxMesh.new()
				box.size = size
				mesh = box
		var material := StandardMaterial3D.new()
		material.albedo_color = Color(str(part.get("color", "#9aa0a6")))
		mesh.material = material
		var instance := MeshInstance3D.new()
		instance.mesh = mesh
		instance.position = Vector3(part["position"][0], part["position"][1], part["position"][2])
		node.add_child(instance)
	return node


## Télécharge les fichiers du modèle (une fois, cache user://world_assets/<id>/), puis le charge en glTF à l'exécution.
func _load_polyhaven(holder: Node3D, entry: Dictionary, spot: Vector3) -> void:
	var asset_id := str(entry["id"])
	var root := "user://world_assets/%s/" % asset_id
	for rel: String in entry.get("files", []):
		if FileAccess.file_exists(root + rel): continue
		var http := HTTPRequest.new()
		add_child(http)
		http.request("%s/api/v1/world-assets/polyhaven/%s/%s" % [AppConfig.api_base_url, asset_id, rel.uri_encode().replace("%2F", "/")])
		var result: Array = await http.request_completed
		http.queue_free()
		if result[0] != HTTPRequest.RESULT_SUCCESS or result[1] != 200:
			push_warning("modèle %s : %s non téléchargé (%s)" % [asset_id, rel, result[1]])
			return
		DirAccess.make_dir_recursive_absolute((root + rel).get_base_dir())
		var file := FileAccess.open(root + rel, FileAccess.WRITE)
		file.store_buffer(result[3])
		file.close()
	if not is_instance_valid(holder): return  # maquette reconstruite pendant le téléchargement
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	if document.append_from_file(ProjectSettings.globalize_path(root + "%s.gltf" % asset_id), state) != OK:
		push_warning("modèle %s : glTF illisible" % asset_id)
		return
	var scene := document.generate_scene(state) as Node3D
	if scene == null: return
	scene.position = spot
	holder.add_child(scene)


func _build_spec() -> void:
	# Godot's generated plan supplies positions. Models remain the original template meshes.
	var world: Dictionary = _spec["world"]
	var campus: bool = world.get("template", "") == "campus"
	var colors := _palette()
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(300, 240)
	ground.mesh = plane
	var grass := StandardMaterial3D.new()
	grass.albedo_color = Color(colors["ground"])
	ground.material_override = grass
	ground.position.y = -0.06
	_content.add_child(ground)
	if campus:
		_build_campus(world, colors)
	else:
		_build_surroundings()  # le monde conçu est implanté dans la zone industrielle du template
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
		if campus: continue  # le sol de la pièce est posé par _build_campus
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


func _palette() -> Dictionary:
	var key := palette_override if not palette_override.is_empty() else str(_spec.get("world", {}).get("palette", "reference"))
	return PALETTES.get(key, PALETTES["reference"])


## Campus de la spec (layout.place_campus) : cour clôturée, routes et liaisons du réseau, bâtiments (dalle, façades
## percées à l'entrée, aux quais et aux portes), pièces cloisonnées, portes typées et trajets des connexions.
func _build_campus(world: Dictionary, colors: Dictionary) -> void:
	var roads: Array = world.get("roads", [])
	var corners: Array[Vector2] = []  # cour : routes (bord de chaussée + 1 m) et bâtiments
	for road: Dictionary in roads:
		for p: Array in road["points"]:
			corners.append(Vector2(p[0], p[1]))
	for building: Dictionary in world.get("buildings", []):
		corners.append_array([Vector2(building["area"][0], building["area"][1]), Vector2(building["area"][2], building["area"][3])])
	var yard := Rect2(corners[0], Vector2.ZERO)
	for corner in corners:
		yard = yard.expand(corner)
	yard = yard.grow(4.0)
	_box(Vector3(yard.get_center().x, -0.05, yard.get_center().y), Vector3(yard.size.x, 0.04, yard.size.y), Color(colors["yard"]))
	var gates: Array = []  # [x, largeur] : les liaisons du réseau sortent par le sud de la clôture
	for link: Dictionary in world.get("links", []):
		var points: Array = link["points"]
		for i in points.size() - 1:
			_road_segment(points[i], points[i + 1], 6.0, colors, false)
			var a: Array = points[i]
			var b: Array = points[i + 1]
			if is_equal_approx(float(a[0]), float(b[0])) and (yard.end.y - float(a[1])) * (yard.end.y - float(b[1])) < 0:
				gates.append([float(a[0]), 8.0])
	_fence(yard, gates, Color(colors["fence"]))
	for site: Dictionary in world.get("sites", []):  # fournisseurs et client au bout des liaisons : cour et bâtiment
		if not site.get("external", false): continue
		var s: Array = site["area"]
		var third := (float(s[2]) - float(s[0])) / 3.0  # la liaison aboutit au milieu du bord nord (site.gate)
		var pad := Rect2(float(s[0]) + third, float(s[1]), third, third)
		_box(Vector3(pad.get_center().x, -0.04, pad.get_center().y), Vector3(pad.size.x, 0.04, pad.size.y), Color(colors["yard"]))
		_box(Vector3(pad.get_center().x, 2.0, pad.get_center().y + pad.size.y * 0.15), Vector3(pad.size.x * 0.5, 4.0, pad.size.y * 0.4), Color(colors["bardage"]))
	for road: Dictionary in roads:
		var points: Array = road["points"]
		for i in points.size() - 1:
			_road_segment(points[i], points[i + 1], float(road["width"]), colors, road["kind"] == "route")
	var kinds := {}  # position de porte -> type
	for door: Dictionary in world.get("doors", []):
		kinds[_key(door["position"])] = door["kind"]
	var docks: Array = []
	for item: Dictionary in world.get("objects", []):
		if item["asset"] == "prop_dock_door":
			docks.append(item["position"])
	var rooms: Array = world.get("rooms", [])
	for building: Dictionary in world.get("buildings", []):
		var a: Array = building["area"]
		var rect := Rect2(a[0], a[1], a[2] - a[0], a[3] - a[1])
		_box(Vector3(rect.get_center().x, -0.02, rect.get_center().y), Vector3(rect.size.x, 0.05, rect.size.y), Color(colors["slab"]))
		var wall := Color(colors.get(str(building.get("style", "bardage")), colors["bardage"]))
		var gaps := {"n": [[float(building["entrance"][0]), 4.0]], "s": [], "w": [], "e": []}
		for dock: Array in docks:
			if absf(float(dock[1]) - rect.end.y) < 2.0 and float(dock[0]) > rect.position.x and float(dock[0]) < rect.end.x:
				(gaps["s"] as Array).append([float(dock[0]), 4.0])
		for room: Dictionary in rooms:
			if room["building_id"] != building["id"]: continue
			var r: Array = room["area"]
			_box(Vector3((r[0] + r[2]) / 2.0, 0.01, (r[1] + r[3]) / 2.0), Vector3(r[2] - r[0], 0.03, r[3] - r[1]), Color(colors["room"]))
			_partitions(rect, room, kinds, colors, gaps)
		_wall(rect.position.y, rect.position.x, rect.end.x, true, 2.6, 0.3, wall, gaps["n"])
		_wall(rect.end.y, rect.position.x, rect.end.x, true, 2.6, 0.3, wall, gaps["s"])
		_wall(rect.position.x, rect.position.y, rect.end.y, false, 2.6, 0.3, wall, gaps["w"])
		_wall(rect.end.x, rect.position.y, rect.end.y, false, 2.6, 0.3, wall, gaps["e"])
		_threshold(building["entrance"], 4.0, true, Color(colors["logistique"]))
	for door: Dictionary in world.get("doors", []):
		var p: Array = door["position"]
		var room: Dictionary = rooms.filter(func(x: Dictionary) -> bool: return x["id"] == door["room_id"])[0]
		var r: Array = room["area"]
		_threshold(p, DOOR_WIDTH[door["kind"]], is_equal_approx(float(p[1]), float(r[1])) or is_equal_approx(float(p[1]), float(r[3])), Color(colors[door["kind"]]))
	for path: Dictionary in world.get("paths", []):  # trajets des connexions, tracés au sol
		var points: Array = path["points"]
		for i in points.size() - 1:
			_strip(points[i], points[i + 1], 0.35, 0.035, Color(colors[path["kind"]]).lerp(Color(colors["room"]), 0.35))


func _key(p: Array) -> String:
	return "%.2f:%.2f" % [float(p[0]), float(p[1])]


## Cloisons basses d'une pièce, percées à ses portes ; un côté en façade donne sa porte à la façade (`gaps`).
func _partitions(outer: Rect2, room: Dictionary, kinds: Dictionary, colors: Dictionary, gaps: Dictionary) -> void:
	var r: Array = room["area"]
	var edges := [["n", float(r[1]), float(r[0]), float(r[2]), true, outer.position.y], ["s", float(r[3]), float(r[0]), float(r[2]), true, outer.end.y],
		["w", float(r[0]), float(r[1]), float(r[3]), false, outer.position.x], ["e", float(r[2]), float(r[1]), float(r[3]), false, outer.end.x]]
	for edge: Array in edges:
		var openings: Array = []
		for door: Array in room["doors"]:
			if absf(float(door[1] if edge[4] else door[0]) - float(edge[1])) < 0.05:
				openings.append([float(door[0] if edge[4] else door[1]), DOOR_WIDTH.get(kinds.get(_key(door), "pietonne"), 2.0)])
		if absf(float(edge[1]) - float(edge[5])) < 1.5:
			(gaps[edge[0]] as Array).append_array(openings)
			continue
		_wall(float(edge[1]), float(edge[2]), float(edge[3]), bool(edge[4]), 1.2, 0.15, Color(colors["bardage"]).lerp(Color(colors["room"]), 0.55), openings)


## Mur droit le long de X (ou Z) à la coordonnée `fixed`, de `from` à `to`, interrompu aux `gaps` [centre, largeur].
func _wall(fixed: float, from: float, to: float, along_x: bool, height: float, thickness: float, color: Color, gaps: Array) -> void:
	gaps.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var cursor := from
	var pieces: Array[Vector2] = []
	for gap: Array in gaps:
		pieces.append(Vector2(cursor, float(gap[0]) - float(gap[1]) / 2.0))
		cursor = maxf(cursor, float(gap[0]) + float(gap[1]) / 2.0)
	pieces.append(Vector2(cursor, to))
	for piece in pieces:
		var length := piece.y - piece.x
		if length < 0.1: continue
		var middle := (piece.x + piece.y) / 2.0
		var center := Vector3(middle, height / 2.0, fixed) if along_x else Vector3(fixed, height / 2.0, middle)
		_box(center, Vector3(length, height, thickness) if along_x else Vector3(thickness, height, length), color)


## Seuil coloré d'une porte (type : couleur), en travers du mur, lisible de haut.
func _threshold(p: Array, width: float, along_x: bool, color: Color) -> void:
	_box(Vector3(float(p[0]), 0.05, float(p[1])), Vector3(width, 0.08, 1.2) if along_x else Vector3(1.2, 0.08, width), color)


## Chaussée d'un segment à angle droit, carré de carrefour à chaque bout, tirets au centre pour une route.
func _road_segment(p: Array, q: Array, width: float, colors: Dictionary, marked: bool) -> void:
	_strip(p, q, width, 0.0, Color(colors["road"]))
	for end: Array in [p, q]:
		_box(Vector3(float(end[0]), -0.02, float(end[1])), Vector3(width, 0.06, width), Color(colors["road"]))
	if not marked: return
	var from := Vector2(float(p[0]), float(p[1]))
	var to := Vector2(float(q[0]), float(q[1]))
	var length := from.distance_to(to)
	var along_x := absf(to.x - from.x) > absf(to.y - from.y)
	for i in int((length - width) / 6.0):
		var c := from.move_toward(to, width / 2.0 + 3.0 + i * 6.0)
		_box(Vector3(c.x, 0.015, c.y), Vector3(2.5, 0.02, 0.2) if along_x else Vector3(0.2, 0.02, 2.5), Color(colors["mark"]))


func _strip(p: Array, q: Array, width: float, lift: float, color: Color) -> void:
	var from := Vector2(float(p[0]), float(p[1]))
	var to := Vector2(float(q[0]), float(q[1]))
	var middle := (from + to) / 2.0
	var along_x := absf(to.x - from.x) >= absf(to.y - from.y)
	var length := from.distance_to(to)
	_box(Vector3(middle.x, -0.02 + lift, middle.y), Vector3(length, 0.06, width) if along_x else Vector3(width, 0.06, length), color)


## Clôture de la cour : poteaux et lisses, ouverte aux portails (sud) où passent les liaisons du réseau.
func _fence(rect: Rect2, gates: Array, color: Color) -> void:
	_wall(rect.position.y, rect.position.x, rect.end.x, true, 1.8, 0.08, color, [])
	_wall(rect.end.y, rect.position.x, rect.end.x, true, 1.8, 0.08, color, gates)
	_wall(rect.position.x, rect.position.y, rect.end.y, false, 1.8, 0.08, color, [])
	_wall(rect.end.x, rect.position.y, rect.end.y, false, 1.8, 0.08, color, [])


## Étiquettes sans chevauchement : de la plus grande zone à la plus petite, chacune garde sa place, se décale d'une
## ligne au-dessus ou en dessous, ou se masque (la sélection reste toujours visible) ; recalculé à chaque vue.
func _place_labels() -> void:
	if _labels.is_empty() or not _camera.is_inside_tree(): return
	# fixed_size : hauteur à l'écran (px) = font_size x pixel_size x hauteur de vue / (2 tan(fov / 2)), pixel_size
	# suivant 720 / hauteur de vue (_update_label_sizes) ; offset se compte en pixels de police
	var line := LABEL_FONT * 0.0006 * 720.0 / (2.0 * tan(deg_to_rad(_camera.fov / 2.0)))
	var taken: Array[Rect2] = []
	var ordered := _labels.duplicate()
	ordered.sort_custom(func(a: Label3D, b: Label3D) -> bool:
		return (a.get_meta("zone_id") == _selected) or (b.get_meta("zone_id") != _selected and float(a.get_meta("area")) > float(b.get_meta("area"))))
	for label: Label3D in ordered:
		label.offset = Vector2.ZERO
		label.visible = bool(label.get_meta("wanted"))
		if not label.visible or _camera.is_position_behind(label.global_position): continue
		var size := Vector2(label.text.length() * line * 0.55, line) + Vector2(line, line * 0.4)  # marge : deux étiquettes ne se lisent pas comme une
		var at := _camera.unproject_position(label.global_position)
		var placed := false
		for shift: float in [0.0, -1.15, 1.15]:
			var box := Rect2(at - size / 2.0 + Vector2(0, shift * size.y), size)
			if not taken.any(func(t: Rect2) -> bool: return t.intersects(box)):
				taken.append(box)
				label.offset = Vector2(0, -shift * LABEL_FONT)  # vers le haut en +y
				placed = true
				break
		label.visible = placed or label.get_meta("zone_id") == _selected


func _update_camera() -> void:
	for sprite: Sprite3D in _sprites:
		sprite.visible = _distance < 32
	_camera.position = _target + Vector3(sin(_yaw)*cos(_pitch),sin(_pitch),cos(_yaw)*cos(_pitch))*_distance
	_camera.look_at(_target)
	_place_labels()


func _on_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_distance = clampf(_distance*(0.9 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.1),12,320)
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
