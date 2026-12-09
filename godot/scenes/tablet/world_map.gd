class_name GmixWorldMap
extends Control
## Plan vectoriel vivant : géométrie de la spec, position et chemin réels du joueur.
signal selected(department: Dictionary)
signal expanded
const PAD := 30.0
const GROUND := Color("#171C20")
const ROAD := Color("#697276")
const BLOCK := Color("#30393D")
const WHITE := Color("#E5EBE8")
const GPS := Color("#B69BFF")
var world: Dictionary = {}
var compact := false
var network := false
var zoom := 1.0
var center := Vector2.ZERO
var selected_id := ""
var _bounds := Rect2(-30, -21, 60, 42)
var _scale := 1.0
var _drag := false
var _moved := false
var _elapsed := 0.0
var _preview := PackedVector3Array()
static var _asset_sizes := {}

func _ready() -> void:
	custom_minimum_size = Vector2(210, 155) if compact else Vector2(0, 300)
	size_flags_horizontal = Control.SIZE_SHRINK_BEGIN if compact else Control.SIZE_EXPAND_FILL
	clip_contents = true
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if compact else Control.CURSOR_DRAG
	resized.connect(queue_redraw)
	reset_view()

func reset_view() -> void:
	_bounds = local_bounds(world)
	for dept: Dictionary in Session.spec().get("departments", []):
		if not dept.get("external", false) and dept.get("area") is Array:
			_bounds = _bounds.merge(_rect(dept["area"]))
	if network:
		for site: Dictionary in world.get("sites", []):
			_bounds = _bounds.merge(_rect(site["area"]))
		for link: Dictionary in world.get("links", []):
			for point: Array in link.get("points", []):
				_bounds = _bounds.expand(Vector2(point[0], point[1]))
	_bounds = _bounds.grow(6.0)
	center = _bounds.get_center()
	zoom = 1.0 if network or not industrial_yards(world).is_empty() else (1.5 if compact else 1.25)
	queue_redraw()

func change_zoom(factor: float) -> void:
	zoom = clampf(zoom * factor, 0.6, 8.0)
	queue_redraw()

func focus_player() -> void:
	var actor := _actor()
	if actor != null:
		center = Vector2(actor.global_position.x, actor.global_position.z)
	queue_redraw()

func _actor() -> Node3D:
	var scene := get_tree().get_first_node_in_group("gmix_world")
	return scene._player if scene != null else null

func _process(delta: float) -> void:
	_elapsed += delta
	if _elapsed >= 0.1 and is_visible_in_tree():
		_elapsed = 0
		queue_redraw()

func _screen(p: Vector2) -> Vector2:
	return size / 2.0 + (p - center) * _scale

func _world(p: Vector2) -> Vector2:
	return center + (p - size / 2.0) / maxf(_scale, 0.001)

func _draw() -> void:
	_scale = minf((size.x - PAD * 2) / maxf(_bounds.size.x, 1), (size.y - PAD * 2) / maxf(_bounds.size.y, 1)) * zoom
	draw_style_box(GmixGameSkin.box(GROUND, Color.TRANSPARENT, 0), Rect2(Vector2.ZERO, size))
	for yard: Rect2 in industrial_yards(world):
		draw_rect(Rect2(_screen(yard.position), yard.size * _scale), Color("#313C40"))
	for link: Dictionary in world.get("links", []):
		var points := PackedVector2Array()
		for p: Array in link.get("points", []):
			points.append(_screen(Vector2(p[0], p[1])))
		if points.size() >= 2:
			draw_polyline(points, Color("#101519"), 12, true)
			draw_polyline(points, ROAD, 7, true)
			if not compact:
				draw_polyline(points, Color("#929C9D"), 1, true)
	for site: Dictionary in world.get("sites", []):
		if not network and site.get("kind") != "usine":
			continue
		var rect := _rect(site["area"])
		var box := Rect2(_screen(rect.position), rect.size * _scale)
		draw_rect(box, Color("#232B2E"))
		draw_rect(box, Color("#737E7D"), false, 1)

	for building: Dictionary in world.get("buildings", []):
		var rect := _rect(building["area"])
		draw_rect(Rect2(_screen(rect.position), rect.size * _scale), BLOCK)
	for dept: Dictionary in Session.spec().get("departments", []):
		if not dept.get("area") is Array or (not network and dept.get("external", false)):
			continue
		var rect := _rect(dept["area"])
		var box := Rect2(_screen(rect.position), rect.size * _scale).grow(-1)
		draw_rect(box, Color("#374246"))
		draw_rect(box, Color("#828D8D"), false, 1)
	# Symboles simplifiés des objets aux positions réellement générées.
	if not network or zoom > 2.0:
		for object: Dictionary in world.get("objects", []):
			var asset := str(object.get("asset", ""))
			if asset.contains("floor") or asset.contains("wall") or asset.contains("label"):
				continue
			var p: Array = object.get("position", [])
			if p.size() < 2:
				continue
			var extent := Vector2(1.6, 0.8) * _scale
			draw_rect(Rect2(_screen(Vector2(p[0], p[1])) - extent / 2, extent), Color("#647071"))
	if network:
		for site: Dictionary in world.get("sites", []):
			var color := GmixGameSkin.AMBER if site.get("kind") == "fournisseur" else WHITE
			_marker(_screen(_rect(site["area"]).get_center()), str(site.get("label", "Site")), color, "●")
	var actor := _actor()
	if actor != null:
		var path: PackedVector3Array = _preview if not _preview.is_empty() else actor._nav.get_current_navigation_path()
		var points := PackedVector2Array()
		points.append(_screen(Vector2(actor.global_position.x, actor.global_position.z)))
		var first: int = 0 if not _preview.is_empty() else actor._nav.get_current_navigation_path_index()
		for i in range(first, path.size()):
			points.append(_screen(Vector2(path[i].x, path[i].z)))
		if points.size() > 1 and (not _preview.is_empty() or actor.is_walking()):
			draw_polyline(points, GPS, 4.0, true)
	for dept: Dictionary in Session.spec().get("departments", []):
		if not dept.get("area") is Array or (network and zoom < 2):
			continue
		var point := _screen(_rect(dept["area"]).get_center())
		var crisis := false
		for c: Dictionary in GmixCrisisView.crises():
			if GmixCrisisView.is_open(c) and dept["id"] in c.get("department_ids", []):
				crisis = true
		var color := GmixGameSkin.RED if crisis else (GPS if dept["id"] == selected_id else WHITE)
		_marker(point, str(dept.get("label", "Service")) if not compact and dept["id"] == selected_id else "", color, "!" if crisis else "•", "" if crisis else _department_icon(dept))
	if actor != null:
		var position := _screen(Vector2(actor.global_position.x, actor.global_position.z))
		draw_circle(position, 13, Color(GmixGameSkin.ACCENT, 0.14))
		var arrow := PackedVector2Array()
		for p: Vector2 in [Vector2(0, -10), Vector2(7, 7), Vector2(0, 3), Vector2(-7, 7)]:
			arrow.append(position + p.rotated(-actor.rotation.y))
		draw_colored_polygon(arrow, GmixGameSkin.ACCENT)
	var font := get_theme_default_font()
	draw_string(font, Vector2(size.x - 28, 25), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, WHITE)
	if not compact:
		var meters := 10.0 if not network else 50.0
		var length := meters * _scale
		draw_line(Vector2(18, size.y - 20), Vector2(18 + length, size.y - 20), WHITE, 2)
		draw_string(font, Vector2(18, size.y - 29), "%d m" % int(meters), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, WHITE)
	else:
		draw_string(font, Vector2(12, size.y - 12), "CARTE  ·  Cliquer pour ouvrir", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, WHITE)

func _marker(point: Vector2, text: String, color: Color, symbol: String, icon := "") -> void:
	if not Rect2(Vector2(12, 12), size - Vector2(24, 24)).has_point(point):
		return
	draw_circle(point, 8 if compact else 10, Color("#0C1115"))
	if icon.is_empty():
		draw_string(get_theme_default_font(), point + Vector2(-4, 5), symbol, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, color)
	else:
		draw_texture_rect(Ui.icon(icon), Rect2(point - Vector2(6, 6), Vector2(12, 12)), false, color)
	if text.is_empty():
		return
	# Les libellés complets restent dans l'info-bulle et le panneau de sélection.
	var limit := 14 if network else 24
	var short_text := text.replace("Fournisseur ", "F. ").replace("Usine à lignes de production", "Usine") if network else text
	var caption := short_text if short_text.length() < limit else short_text.left(limit - 2) + "…"
	var font := get_theme_default_font()
	var width := font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
	var at := Vector2(clampf(point.x - width / 2, 4, maxf(size.x - width - 4, 4)), point.y + 24)
	draw_rect(Rect2(at - Vector2(4, 13), Vector2(width + 8, 18)), Color(0.04, 0.06, 0.07, 0.9))
	draw_string(font, at, caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, color)

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if compact and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			expanded.emit()
			accept_event()
			return
		if event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			var before := _world(event.position)
			var previous_zoom := zoom
			change_zoom(1.2 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.2)
			_scale *= zoom / previous_zoom
			center += before - _world(event.position)
			accept_event()
		if event.button_index == MOUSE_BUTTON_LEFT:
			_drag = event.pressed
			if event.pressed:
				_moved = false
			elif not _moved:
				for dept: Dictionary in Session.spec().get("departments", []):
					if dept.get("area") is Array and _rect(dept["area"]).has_point(_world(event.position)):
						selected_id = str(dept["id"])
						_preview_route(dept)
						selected.emit(dept)
						queue_redraw()
						break
			accept_event()
	elif event is InputEventMouseMotion:
		if _drag:
			center -= event.relative / maxf(_scale, 0.001)
			_moved = _moved or event.relative.length() > 1
			queue_redraw()
		else:
			tooltip_text = "Glisser pour déplacer · Molette pour zoomer · Cliquer sur un service"
			for dept: Dictionary in Session.spec().get("departments", []):
				if dept.get("area") is Array and _rect(dept["area"]).has_point(_world(event.position)):
					tooltip_text = str(dept.get("label", "Service")) + " · Cliquer pour choisir"
					break

static func _rect(area: Array) -> Rect2:
	return Rect2(Vector2(area[0], area[1]), Vector2(area[2] - area[0], area[3] - area[1]))


static func _department_icon(dept: Dictionary) -> String:
	var id := str(dept.get("id", ""))
	if id.contains("maintenance"):
		return "maintenance"
	if id.contains("qualite"):
		return "qualite"
	if id.contains("pilotage"):
		return "dashboard"
	if id.contains("quai") or id.contains("reception"):
		return "transport"
	return "production" if dept.get("block") == "ligne" else "approvisionnement"


func _preview_route(dept: Dictionary) -> void:
	_preview.clear()
	var actor := _actor()
	var scene := get_tree().get_first_node_in_group("gmix_world")
	if actor == null or scene == null or not scene.is_navigation_ready() or dept.get("external", false):
		return
	var point := _rect(dept["area"]).get_center()
	var target := Vector3(point.x, 0, point.y)
	for station: Dictionary in Session.spec().get("stations", []):
		if station.get("department_id") == dept["id"] and not (station.get("modules", []) as Array).is_empty():
			target = scene._station_point(station)
			break
	_preview = NavigationServer3D.map_get_path(actor.get_world_3d().navigation_map, actor.global_position, target, true)


## Cours dérivées des emprises sérialisées : même géométrie pour le sol, le cadrage et la carte.
static func industrial_yards(data: Dictionary) -> Array[Rect2]:
	if _asset_sizes.is_empty():
		var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/catalog.json"))
		for entry: Dictionary in catalog.get("assets", []):
			_asset_sizes[entry["id"]] = Vector2(float(entry["footprint"]["w"]), float(entry["footprint"]["d"]))
	var groups := {}
	var middle := 0.0
	var sites: Array = data.get("sites", [])
	if not sites.is_empty():
		middle = _rect(sites[0]["area"]).get_center().x
	for object: Dictionary in data.get("objects", []):
		if not str(object.get("id", "")).begins_with("yard.dense."):
			continue
		var point := Vector2(object["position"][0], object["position"][1])
		var extent: Vector2 = _asset_sizes.get(str(object["asset"]), Vector2.ONE)
		if int(object.get("rotation", 0)) % 180 != 0:
			extent = Vector2(extent.y, extent.x)
		var rect := Rect2(point - extent / 2.0, extent)
		var side := "west" if point.x < middle else "east"
		groups[side] = (groups[side] as Rect2).merge(rect) if groups.has(side) else rect
	var result: Array[Rect2] = []
	for side: String in ["west", "east"]:
		if groups.has(side):
			result.append((groups[side] as Rect2).grow(1.5))
	return result

static func local_bounds(data: Dictionary) -> Rect2:
	var dimensions: Array = data.get("size", [60, 42])
	var result := Rect2(-Vector2(dimensions[0], dimensions[1]) / 2.0, Vector2(dimensions[0], dimensions[1]))
	for building: Dictionary in data.get("buildings", []):
		result = result.merge(_rect(building["area"]))
	for yard: Rect2 in industrial_yards(data):
		result = result.merge(yard)
	return result
