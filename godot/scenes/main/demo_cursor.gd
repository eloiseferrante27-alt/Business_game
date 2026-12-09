class_name GmixDemoCursor
extends CanvasLayer
## Mode démo : curseur dessiné dans le jeu (la capture Movie Maker n'enregistre pas le pointeur de Windows). Il glisse vers
## la cible, marque le clic (cercle), puis l'action scriptée s'exécute. Créé seulement en mode démo : sans lui, rien.

const TRAVEL_S := 0.5
const RING_S := 0.3
const ARROW := [Vector2(0, 0), Vector2(0, 26), Vector2(7, 20), Vector2(12, 31), Vector2(17, 29), Vector2(12, 18), Vector2(21, 18)]

static var speed := 1.0

var _arrow := Node2D.new()
var _ring := Node2D.new()
var _ring_r := 0.0
var _ring_a := 0.0


## Le curseur de la démo, créé à la demande sous la racine (sous DemoVeil : couche 90 < 100).
static func get_or_create(tree: SceneTree) -> GmixDemoCursor:
	var found := tree.root.get_node_or_null("DemoCursor") as GmixDemoCursor
	if found == null:
		found = GmixDemoCursor.new()
		found.name = "DemoCursor"
		tree.root.add_child(found)
	return found


func _ready() -> void:
	layer = 90
	_arrow.visible = false
	_arrow.draw.connect(_draw_arrow)
	_ring.draw.connect(_draw_ring)
	add_child(_ring)
	add_child(_arrow)


func _draw_arrow() -> void:
	var pts := PackedVector2Array(ARROW)
	_arrow.draw_colored_polygon(pts, Color.WHITE)
	_arrow.draw_polyline(pts + PackedVector2Array([ARROW[0]]), Color(0.05, 0.06, 0.08), 2.5, true)


func _draw_ring() -> void:
	_ring.draw_arc(Vector2.ZERO, maxf(_ring_r, 1.0), 0.0, TAU, 40, Color(Ui.ACCENT, _ring_a), 4.0, true)


## Glisse vers un Control (centre de son rectangle), un Node3D (projection caméra) ou un point d'écran, puis marque le clic.
func click(target: Variant) -> void:
	await point(target)
	if not _arrow.visible:
		return
	_ring.position = _arrow.position
	var ring := create_tween()
	ring.tween_method(func(v: float) -> void: _set_ring(v, 1.0 - v), 0.0, 1.0, RING_S / speed)
	await ring.finished
	_set_ring(0.0, 0.0)


## Sans clic : seulement se placer (le curseur reste sur le champ pendant une saisie).
func point(target: Variant) -> void:
	var to := _screen_pos(target)
	if not to.is_finite():
		return
	if not _arrow.visible:
		_arrow.position = Vector2(to.x - 140.0, to.y + 90.0)
		_arrow.visible = true
	var tween := create_tween().set_ease(Tween.EASE_IN_OUT).set_trans(Tween.TRANS_SINE)
	tween.tween_property(_arrow, "position", to, TRAVEL_S / speed)
	await tween.finished


func _set_ring(progress: float, alpha: float) -> void:
	_ring_r = 8.0 + 26.0 * progress
	_ring_a = alpha
	_ring.queue_redraw()


func _screen_pos(target: Variant) -> Vector2:
	if target is Control and is_instance_valid(target):
		return (target as Control).get_global_rect().get_center()
	if target is Node3D and is_instance_valid(target):
		var cam := (target as Node3D).get_viewport().get_camera_3d()
		if cam != null and not cam.is_position_behind((target as Node3D).global_position):
			return cam.unproject_position((target as Node3D).global_position)
	if target is Vector2:
		return target
	return Vector2(INF, INF)
