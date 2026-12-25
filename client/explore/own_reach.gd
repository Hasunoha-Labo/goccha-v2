extends MeshInstance3D
## How far the traveller's own steps are heard by an ordinary ear, faintly on the floor while they
## keep low, and with each step a ripple that runs out to there. It goes round corners as the sound
## does. The world tells it by what the traveller knows; here it is only drawn, and only as far as it
## comes out from under them.

const WorldPort := preload("res://explore/world_port.gd")
const PAINT := preload("res://explore/own_reach.gdshader")
const LIFT := 0.012
## So far their own body covers the ground, and the two grains of an edge beside it [m]. An edge drawn
## nearer lies in pieces between the feet.
static var covered := WorldPort.body_radius() + 2.0 / 18.0
## Coming and going [s].
const FADE := 0.25
## How fast what is drawn follows the world, which counts in cells [m/s].
const FOLLOW := 2.4
## How fast a step's ripple runs out [m/s], and how many run at once.
const RIPPLE := 6.0
const RIPPLES := 3
## Cells to a side of the picture the shader reads. No step carries further than half of it.
const SIDE := 48
## In the picture, where there is no way for a sound.
const CLOSED := -1.0

## Cell to how far away it is drawn now [m].
var _shown: Dictionary[Vector2i, float] = {}
var _told := {}
var _reach := 0.0
var _here := Vector2.ZERO
var _laid: Array = []
## Which ground that lies on. Every floor has one of its own.
var _on := 0
var _strength := 0.0
var _ripples := PackedFloat32Array()
var _picture := Image.create_empty(SIDE, SIDE, false, Image.FORMAT_RF)
var _texture := ImageTexture.create_from_image(_picture)


func _init() -> void:
	name = "OwnReach"
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	visible = false
	_ripples.resize(RIPPLES)
	_ripples.fill(-1.0)
	var paint := ShaderMaterial.new()
	paint.shader = PAINT
	paint.set_shader_parameter("away", _texture)
	material_override = paint


## A foot of theirs came down.
func step(_foot: StringName = &"") -> void:
	if _told.is_empty():
		return
	for i in range(RIPPLES - 1, 0, -1):
		_ripples[i] = _ripples[i - 1]
	_ripples[0] = 0.0


func refresh(port: RefCounted, terrain: Node3D, real_delta: float) -> void:
	_told = port.own_reach()
	if _on != terrain.get_instance_id():
		_on = terrain.get_instance_id()
		_shown.clear()
		_ripples.fill(-1.0)
	var delta := 0.0 if port.paused else real_delta
	var comes_out: bool = not _told.is_empty() and _told.reach > covered
	_strength = move_toward(_strength, 1.0 if comes_out else 0.0, real_delta / FADE)
	visible = _strength > 0.0
	if not visible:
		_shown.clear()
		_ripples.fill(-1.0)
		return
	if not _told.is_empty():
		var at: Vector3 = port.player_point()
		_here = Vector2(at.x, at.z)
		_follow(delta)
		_lay(terrain)
	for i in RIPPLES:
		if _ripples[i] >= 0.0:
			_ripples[i] = _ripples[i] + RIPPLE * delta if _ripples[i] < _reach else -1.0
	var paint: ShaderMaterial = material_override
	paint.set_shader_parameter("reach", _reach)
	paint.set_shader_parameter("here", _here)
	paint.set_shader_parameter("strength", _strength)
	paint.set_shader_parameter("ripples", _ripples)


func _follow(delta: float) -> void:
	var cells: PackedVector2Array = _told.cells
	var away: PackedFloat32Array = _told.away
	var anew := _shown.is_empty()
	# One that shrinks under the body stops round it, and goes there.
	var reach := maxf(_told.reach, covered)
	_reach = reach if anew else move_toward(_reach, reach, FOLLOW * delta)
	var now: Dictionary[Vector2i, float] = {}
	for i in cells.size():
		var cell := Vector2i(cells[i])
		var from: float = away[i] if anew else _shown.get(cell, _next_to(cell, away[i]))
		now[cell] = move_toward(from, away[i], FOLLOW * delta)
	for cell in _shown:
		if not now.has(cell) and _shown[cell] + FOLLOW * delta < _reach + sqrt(2.0):
			now[cell] = _shown[cell] + FOLLOW * delta
	_shown = now
	var corner := Vector2i(_here.floor()) - Vector2i.ONE * (SIDE / 2)
	_picture.fill(Color(CLOSED, 0.0, 0.0))
	for cell in _shown:
		var at := cell - corner
		if Rect2i(0, 0, SIDE, SIDE).has_point(at):
			_picture.set_pixelv(at, Color(_shown[cell], 0.0, 0.0))
	_texture.update(_picture)
	(material_override as ShaderMaterial).set_shader_parameter("corner", Vector2(corner))


## A cell that comes into it goes on from those round it as they are drawn, or it would stand out.
func _next_to(cell: Vector2i, otherwise: float) -> float:
	var least := INF
	for x in [-1, 0, 1]:
		for y in [-1, 0, 1]:
			least = minf(least, _shown.get(cell + Vector2i(x, y), INF) + Vector2(x, y).length())
	return least if is_finite(least) else otherwise


## On the ground of every cell it covers.
func _lay(terrain: Node3D) -> void:
	var due := [_shown.keys(), _on]
	if due == _laid:
		return
	_laid = due
	var points := PackedVector3Array()
	for cell in _shown:
		for quarter in 4:
			var from := Vector2(cell) + Vector2(quarter % 2, quarter / 2) * 0.5
			for corner: Vector2 in [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 0), Vector2(1, 1), Vector2(0, 1)]:
				var at := from + corner * 0.5
				var ground: float = terrain.height_in(cell, Vector3(at.x, 0.0, at.y))
				points.append(Vector3(at.x, ground + LIFT, at.y))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	var made := ArrayMesh.new()
	if not points.is_empty():
		made.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh = made
