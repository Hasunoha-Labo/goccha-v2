extends Node
## v1's pickup outline (pickup_outline.gd, mesh_outline.gd and pickup_outline.gdshader at
## ba6af630): the marked bodies are drawn again, alone and numbered, into a mask the size of
## the screen, and a pass in the scene rims what the mask covers wherever nothing stands in
## front of it (see the shader). Only bodies a sight line from the camera reaches past the
## ground, the land and the people are marked at all, as in v1. The bodies themselves are not
## touched: the mask draws copies in a world of its own. Nothing renders while nothing is marked.
## Bodies too far for the hand get a pale rim in place of the gold one.

const EDGE := preload("res://explore/pickup_outline.gdshader")
const Picking := preload("res://explore/v1_look/picking.gd")
## A mask number is three digits of this base, one per colour channel.
const DIGITS := 6
## Mask numbers 1..215, one per rimmed body. Any further bodies share the last two, those at hand
## the one and those too far the other, so that every rim keeps its colour.
const NUMBERS := DIGITS * DIGITS * DIGITS - 1
## Sight lines end this far short of the point aimed at, so the ground an item lies on does not
## count as standing in front of it.
const SIGHT_SLACK := 0.02
## Where on a body sight lines aim: its centre, then near both ends of each axis (v1 art bible).
const AIMS: Array[Vector3] = [Vector3.ZERO, Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN,
	Vector3.BACK, Vector3.FORWARD]
const AIM_REACH := 0.35
const NUMBER_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;
uniform vec3 number;
void fragment() {
	ALBEDO = number;
}
"""

var _mask := SubViewport.new()
var _lens := Camera3D.new()
var _screen := MeshInstance3D.new()
var _paint := ShaderMaterial.new()
var _marked: Array[Node3D] = []
var _far: Array[Node3D] = []
## Mask copies, each [copy, the body part it copies, its number].
var _copies: Array[Array] = []
## Intersection trees for the figures' meshes, shared for the lifetime of the game.
static var _picking := Picking.new()
static var _numbers: Array[ShaderMaterial] = []


func _ready() -> void:
	_mask.own_world_3d = true
	_mask.transparent_bg = true
	_mask.gui_disable_input = true
	_mask.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_mask)
	_mask.add_child(_lens)
	_paint.shader = EDGE
	_paint.set_shader_parameter("mask", _mask.get_texture())
	var quad := QuadMesh.new()
	quad.size = Vector2(2, 2)
	_screen.mesh = quad
	_screen.material_override = _paint
	_screen.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Drawn over the whole screen wherever the camera looks.
	_screen.custom_aabb = AABB(Vector3.ONE * -1e5, Vector3.ONE * 2e5)
	_screen.visible = false
	add_child(_screen)


## The bodies rimmed now, or only the pale ones, for checks.
func marked(only_far := false) -> Array[Node3D]:
	return _marked.filter(func(body: Node3D) -> bool: return not only_far or body in _far)


## The mask copies as [copy, original part, number], for checks.
func copies() -> Array[Array]:
	return _copies.duplicate()


## Whether the rim is drawn.
func showing() -> bool:
	return _screen.visible


## Rims exactly `bodies` as seen by `camera`, those of `far` pale; makes new copies only when
## either set changes.
func show_bodies(bodies: Array[Node3D], far: Array[Node3D], camera: Camera3D) -> void:
	if bodies.is_empty() or camera == null:
		clear()
		return
	if bodies != _marked or far != _far:
		_drop_copies()
		_marked = bodies.duplicate()
		_far = far.duplicate()
		var gold := PackedFloat32Array()
		gold.resize(NUMBERS + 1)
		for i: int in _marked.size():
			var pale := _marked[i] in _far
			var number := i + 1 if i + 1 < NUMBERS - 1 else NUMBERS - int(pale)
			gold[number] = float(not pale)
			_copy(_marked[i], number)
		_paint.set_shader_parameter("at_hand", gold)
	var view := camera.global_transform.affine_inverse()
	var nearest := PackedFloat32Array()
	nearest.resize(NUMBERS + 1)
	nearest.fill(INF)
	for entry: Array in _copies:
		var copy: MeshInstance3D = entry[0]
		var part: MeshInstance3D = entry[1]
		copy.global_transform = part.global_transform
		var box: AABB = part.global_transform * part.get_aabb()
		for corner: int in 8:
			nearest[entry[2]] = minf(nearest[entry[2]], -(view * box.get_endpoint(corner)).z)
	_paint.set_shader_parameter("nearest", nearest)
	_mask.size = get_viewport().get_visible_rect().size
	_lens.global_transform = camera.global_transform
	_lens.projection = camera.projection
	_lens.keep_aspect = camera.keep_aspect
	_lens.size = camera.size
	_lens.fov = camera.fov
	_lens.frustum_offset = camera.frustum_offset
	_lens.h_offset = camera.h_offset
	_lens.v_offset = camera.v_offset
	_lens.near = camera.near
	_lens.far = camera.far
	_mask.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_screen.visible = true


func clear() -> void:
	if _marked.is_empty() and not _screen.visible:
		return
	_drop_copies()
	_mask.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_screen.visible = false


func _drop_copies() -> void:
	for entry: Array in _copies:
		entry[0].free()
	_copies.clear()
	_marked.clear()
	_far.clear()


## Copies the body's own meshes; its selection ring is not part of its silhouette.
func _copy(body: Node3D, number: int) -> void:
	for part: Node in body.get_children():
		if part is MeshInstance3D and part.name != "Ring":
			var copy := MeshInstance3D.new()
			copy.mesh = (part as MeshInstance3D).mesh
			copy.material_override = _number(number)
			copy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_mask.add_child(copy)
			_copies.append([copy, part, number])


static func _number(number: int) -> ShaderMaterial:
	if _numbers.is_empty():
		var shader := Shader.new()
		shader.code = NUMBER_SHADER
		for n: int in NUMBERS + 1:
			var paint := ShaderMaterial.new()
			paint.shader = shader
			# The mask holds these values as painted (Compatibility, no environment): explore_items_test.gd
			# reads them back in a captured run.
			paint.set_shader_parameter("number",
				Vector3(n % DIGITS, n / DIGITS % DIGITS, n / DIGITS / DIGITS) / (DIGITS - 1))
			_numbers.append(paint)
	return _numbers[number]


## The number a mask pixel holds, as the shader's item() reads it, for checks.
static func number_in(dot: Color) -> int:
	var digits := Vector3(dot.r, dot.g, dot.b) * (DIGITS - 1)
	return roundi(digits.x) + DIGITS * (roundi(digits.y) + DIGITS * roundi(digits.z))


## Whether a sight line from `eye` reaches `body` past the ground and the things of `land`,
## the boxes in `blockers` and the faces of `figures`: any aim point of the body is enough, as
## in v1. `level` is the ground outside the land.
static func exposed(body: Node3D, eye: Vector3, land: Node, blockers: Array[AABB],
		figures: Array[MeshInstance3D], level: float) -> bool:
	var box := AABB()
	var found := false
	for part: Node in body.get_children():
		if part is MeshInstance3D and part.name != "Ring":
			var placed: AABB = part.global_transform * part.get_aabb()
			box = placed if not found else box.merge(placed)
			found = true
	if not found:
		return false
	for aim: Vector3 in AIMS:
		var point := box.get_center() + aim * box.size * AIM_REACH
		if _clear(eye, point, land, blockers, figures, level):
			return true
	return false


static func _clear(eye: Vector3, point: Vector3, land: Node, blockers: Array[AABB],
		figures: Array[MeshInstance3D], level: float) -> bool:
	var span := eye.distance_to(point) - SIGHT_SLACK
	if span <= 0.0:
		return true
	var end := eye.lerp(point, span / eye.distance_to(point))
	for blocker: AABB in blockers:
		if blocker.intersects_segment(eye, end) != null:
			return false
	var along := (point - eye).normalized()
	for figure: MeshInstance3D in figures:
		var placement := figure.global_transform
		var inward := along * placement.basis
		var met := _picking.distance(figure.mesh, placement, eye, along)
		if met < INF and eye.distance_to(placement * (eye * placement + inward.normalized() * met)) < span:
			return false
	if land == null:
		return true
	# The cell walk of world_pointer.gd _follow(), stopped at the point aimed at.
	var cell := Vector2i(floori(eye.x), floori(eye.z))
	var turn := Vector2i(int(signf(along.x)), int(signf(along.z)))
	var enter := 0.0
	while enter < span:
		var east := (cell.x + maxi(turn.x, 0) - eye.x) / along.x if turn.x != 0 else INF
		var south := (cell.y + maxi(turn.y, 0) - eye.z) / along.z if turn.y != 0 else INF
		var leave := minf(minf(east, south), span)
		if land.ground_met(cell, eye, along, enter, leave, level) < INF:
			return false
		if not land.pointed_in(cell, eye, along, leave).is_empty():
			return false
		if east < south:
			cell.x += turn.x
		else:
			cell.y += turn.y
		enter = leave
	return true
