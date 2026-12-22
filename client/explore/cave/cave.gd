extends Node
## What the land below ground is drawn with besides its ground: which walls are low, how the
## dark lies over what is out of sight, and the walls. TerrainView keeps one for a floor below.
## It is told only what the character has perceived.

const Field := preload("res://explore/cave/cave_field.gd")
const Look := preload("res://explore/cave/cave_look.gd")
const SeeThrough := preload("res://explore/see_through/see_through.gd")
const Walls := preload("res://explore/cave/cave_walls.gd")
const Kit := preload("res://explore/v1_look/kit.gd")
const DARKNESS := preload("res://explore/cave/darkness.gdshader")
const GROUND := preload("res://explore/cave/ground.gdshader")
const BODY := preload("res://explore/cave/body_dark.gdshader")

var field: Field
var walls: Walls
var ground := ShaderMaterial.new()
var _body := ShaderMaterial.new()
## The same over opponents in sight.
var _foe := ShaderMaterial.new()
var _darkness := SubViewport.new()
## Bodies the dark lies over now, by instance.
var _darkened: Dictionary[int, bool] = {}


func _init(area: Vector2i, place: String) -> void:
	name = "Cave"
	field = Field.new(area)
	var fine := mini(Look.DARK_TEXELS, Look.DARK_SIDE / maxi(area.x, area.y))
	_darkness.size = area * maxi(fine, 1)
	_darkness.disable_3d = true
	_darkness.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var sheet := ColorRect.new()
	sheet.size = _darkness.size
	var paint := ShaderMaterial.new()
	paint.shader = DARKNESS
	paint.set_shader_parameter("veil", field.texture)
	paint.set_shader_parameter("blur", Look.BLUR)
	paint.set_shader_parameter("remembered_dark", Look.REMEMBERED_DARK)
	paint.set_shader_parameter("floor_edge", Look.FLOOR_EDGE)
	paint.set_shader_parameter("wall_edge", Look.WALL_EDGE)
	sheet.material = paint
	_darkness.add_child(sheet)
	add_child(_darkness)
	ground.shader = GROUND
	for tile: String in ["dirt", "stone", "rock"]:
		ground.set_shader_parameter(tile, Kit.TILES[tile])
	_body.shader = BODY
	_foe.shader = BODY
	_foe.set_shader_parameter("kept", Look.FOE_LIGHT)
	for laid: ShaderMaterial in [_body, _foe]:
		laid.render_priority = SeeThrough.LAID_PRIORITY
	for material: ShaderMaterial in [ground, _body, _foe]:
		material.set_shader_parameter("veil", field.texture)
		material.set_shader_parameter("darkness", _darkness.get_texture())
		material.set_shader_parameter("dark_colour", Look.DARK)
	dress(place)


## Walls as in `place`, for what is built from now on.
func dress(place: String) -> void:
	walls = Walls.new(field, Look.walls(place))
	walls.set_darkness(_darkness.get_texture())


## `yaw` is the camera's [radians], `bodies` where those stand who are to be read past the walls.
func advance(yaw: float, bodies: Array[Vector2], delta: float) -> void:
	field.advance(yaw, bodies, delta)
	if field.take_light():
		_darkness.render_target_update_mode = SubViewport.UPDATE_ONCE


## `data` with the ground under the enclosed rock the field fills in.
func filled(data: Dictionary) -> Dictionary:
	var rock: int = data.ground_names.find("rock")
	var kinds: PackedByteArray = data.ground
	for i in kinds.size():
		var cell: Vector2i = data.origin + Vector2i(i % data.size.x, i / data.size.x)
		if field.kind(cell) == Field.ENCLOSED:
			kinds[i] = rock
	data.ground = kinds
	return data


## Lays the dark of the floor over `things` and over `foes`, the opponents in sight, or takes it
## off where all about them is in sight. A body that something else is laid over just now, as a
## blow's flash, keeps that.
func shade(things: Array, foes: Array) -> void:
	_lay(_body, things)
	_lay(_foe, foes)


func _lay(over: Material, bodies: Array) -> void:
	for body: Variant in bodies:
		if not is_instance_valid(body) or not body is Node3D:
			continue
		var id: int = body.get_instance_id()
		var dark := field.dark_about(Vector2i(floori(body.global_position.x), floori(body.global_position.z)))
		if not dark and not _darkened.has(id):
			continue
		if dark:
			_darkened[id] = true
		else:
			_darkened.erase(id)
		for part: MeshInstance3D in body.find_children("*", "MeshInstance3D", true, false):
			if dark and part.material_overlay == null and part.name != "Ring":
				part.material_overlay = over
			elif not dark and part.material_overlay == over:
				part.material_overlay = null
