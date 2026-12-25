extends RefCounted
## The water of the land above ground, drawn as a clear sheet over a dug bed, the look the owner
## chose (#297). TerrainView lays it into each chunk of ground that water reaches into. The rules
## never hear of it: which tile is water, how high the land is and who can stand where stay as they
## were, and only the ground's picture is cut open.
##
## Where the water lies and how it runs comes from the public shape of the land (crates/water).
## The traveller's own knowledge adds only this: water out of sight stands still, and the current
## breaks at stepping stones once they are known.

const Features := preload("res://explore/v1_look/features.gd")
const Kit := preload("res://explore/v1_look/kit.gd")
const LandView := preload("res://explore/land_view.gd")
const SeeThrough := preload("res://explore/see_through/see_through.gd")
const SHORE := preload("res://explore/water/shore.gdshader")
const BED := preload("res://explore/water/bed.gdshader")
const FACE := preload("res://explore/water/face.gdshader")
## How long water takes to come to rest where it goes out of sight, or to set off again [s].
const SETTLES := 0.5
## Below the first the sun counts as low, above the second it does not [degrees].
const LOW_SUN := Vector2(16.0, 32.0)
## Under this name the port, one for a journey, keeps the water of its land above ground.
const SOLVED := &"solved_water"
## The water's clock starts over after this long [s] on one floor, before its numbers grow coarse.
## Its streaks jump once then.
const ROUND := 4.0 * 3600.0
## The foot of a stepping stone is a heap of this many courses, each this much deeper and wider [m].
const COURSES := 5
const COURSE := 0.24
const WIDER := 0.055

static var _feet := {}

var _source: GocchaWater
var _step: float
var _now := 0.0
## Cells in sight, and of those that just came into it or left it, how much of it is there.
var _in_sight := {}
var _turning := {}
## Known cells with stepping stones, and which stones.
var _stones := {}
var _patches: Array[Patch] = []
var _light := {}


## The water in one chunk of ground.
class Patch:
	## Its node; gone once the chunk is.
	var node: Node3D
	var chunk: Rect2i
	## The cells its pictures cover, and which of them lie in or beside water.
	var area: Rect2i
	var near: PackedByteArray
	var sight: Image
	var sight_texture: ImageTexture
	var shore := ShaderMaterial.new()
	var bed := ShaderMaterial.new()
	var face := ShaderMaterial.new()

	func tell(what: StringName, value: Variant) -> void:
		for material: ShaderMaterial in [shore, bed, face]:
			material.set_shader_parameter(what, value)

	func holds(cell: Vector2i) -> bool:
		return area.has_point(cell) and near[(cell.y - area.position.y) * area.size.x + cell.x - area.position.x] == 1


## Null for a land of `size` without water. `port` is asked for the shape of all of it once: it
## keeps the answer, since coming up from below ground builds the view of the same land anew.
static func of(port: RefCounted, size: Vector2i, step_metres: float) -> RefCounted:
	if not port.has_meta(SOLVED):
		port.set_meta(SOLVED, [GocchaWater.of(size, step_metres, port.terrain)])
	var source: GocchaWater = port.get_meta(SOLVED)[0]
	if source == null:
		return null
	var made: RefCounted = new()
	made._source = source
	made._step = step_metres
	return made


## Lays the water into a chunk of the kit's, over the cells of `bounds`.
func lay(chunk: Node3D, bounds: Rect2i) -> void:
	var made := _source.patch(bounds)
	var ground := chunk.get_node_or_null("Ground") as MeshInstance3D
	if made.is_empty() or ground == null:
		return
	var patch := Patch.new()
	patch.chunk = bounds
	patch.area = bounds.grow(GocchaWater.RIM)
	patch.near = made.near
	patch.node = Node3D.new()
	patch.node.name = "Water"
	# The water's places are the land's own.
	patch.node.position = -chunk.position
	var size := patch.area.size
	patch.shore.shader = SHORE
	patch.bed.shader = BED
	patch.face.shader = FACE
	Kit.paint(patch.shore)
	patch.bed.set_shader_parameter("dirt", Kit.TILES.dirt)
	patch.tell("shore", _picture(size * GocchaWater.FINE, Image.FORMAT_RF, made.shore))
	patch.tell("run", _picture(size * made.run_fine, Image.FORMAT_RGBAF, made.run))
	patch.tell("corner", Vector2(patch.area.position))
	patch.tell("side", Vector2(size))
	var over := bounds.grow(GocchaWater.TOPS_RIM).size + Vector2i.ONE
	patch.face.set_shader_parameter("tops", _picture(over, Image.FORMAT_RGF, made.tops))
	patch.face.set_shader_parameter("highest", made.highest)
	patch.face.set_shader_parameter("further", float(GocchaWater.TOPS_RIM - GocchaWater.RIM))
	patch.face.render_priority = SeeThrough.WATER_PRIORITY
	patch.sight = Image.create(size.x, size.y, false, Image.FORMAT_R8)
	for y in size.y:
		for x in size.x:
			var cell := patch.area.position + Vector2i(x, y)
			if patch.holds(cell):
				patch.sight.set_pixel(x, y, Color(_turning.get(cell, 1.0 if _in_sight.has(cell) else 0.0), 0, 0))
	patch.sight_texture = ImageTexture.create_from_image(patch.sight)
	patch.tell("sight", patch.sight_texture)
	for what: StringName in _light:
		patch.tell(what, _light[what])
	patch.tell("now", _now)

	ground.material_override = patch.shore
	if not made.bed.indices.is_empty():
		_add(patch.node, "Bed", _mesh(made.bed), patch.bed)
	if not made.face.indices.is_empty():
		var face := _add(patch.node, "Face", _mesh(made.face), patch.face)
		face.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_set_stones(patch)
	chunk.add_child(patch.node)
	_patches.append(patch)


## Takes the land that was observed since the last time (WorldPort.observe()).
func see(changed: Dictionary) -> void:
	_forget_freed()
	var first := _in_sight.is_empty()
	var stones := {}
	for cell: Vector2i in changed:
		var entry: Dictionary = changed[cell]
		if entry.visible != _in_sight.has(cell):
			if not first and _patches.any(func(patch: Patch) -> bool: return patch.holds(cell)):
				_turning.get_or_add(cell, 0.0 if entry.visible else 1.0)
			if entry.visible:
				_in_sight[cell] = true
			else:
				_in_sight.erase(cell)
		if (entry.feature == "stones") != _stones.has(cell):
			stones[cell] = true
			if entry.feature == "stones":
				_stones[cell] = LandView.variant(cell)
			else:
				_stones.erase(cell)
	for patch in _patches:
		if stones.keys().any(patch.area.has_point):
			_set_stones(patch)


## `delta` [s] of the player's own time: water runs on while the world is paused.
func advance(delta: float, daylight: Node) -> void:
	_forget_freed()
	_now = fmod(_now + delta, ROUND)
	var sky: Array = daylight.shown.sky
	var light := {"sky_low": _linear(sky[0]), "sky_high": _linear(sky[1]),
			"day": smoothstep(0.08, 0.30, (sky[1] as Color).get_luminance()),
			"low_sun": 1.0 - smoothstep(LOW_SUN.x, LOW_SUN.y, -daylight.sun.rotation_degrees.x)}
	var stale := {}
	for cell: Vector2i in _turning.keys():
		var goal := 1.0 if _in_sight.has(cell) else 0.0
		_turning[cell] = move_toward(_turning[cell], goal, delta / SETTLES)
		for patch in _patches:
			if patch.holds(cell):
				patch.sight.set_pixelv(cell - patch.area.position, Color(_turning[cell], 0, 0))
				stale[patch] = true
		if _turning[cell] == goal:
			_turning.erase(cell)
	for patch: Patch in stale:
		patch.sight_texture.update(patch.sight)
	for patch in _patches:
		patch.bed.set_shader_parameter("now", _now)
		patch.face.set_shader_parameter("now", _now)
		if light != _light:
			for what: StringName in light:
				patch.tell(what, light[what])
	_light = light


func _forget_freed() -> void:
	_patches = _patches.filter(func(patch: Patch) -> bool: return is_instance_valid(patch.node))


## The current breaks at the stones, and under each a heap reaches down to the bed.
func _set_stones(patch: Patch) -> void:
	for old in patch.node.get_children():
		if old.has_meta("foot"):
			old.free()
	var blocks: Array[Rect2] = []
	for cell: Vector2i in _stones:
		if not patch.area.has_point(cell):
			continue
		for slab in Features.slabs(_stones[cell]):
			blocks.append(Rect2(Vector2(cell) + slab.position, slab.size))
		if patch.chunk.has_point(cell):
			var foot := _add(patch.node, "Foot_%d_%d" % [cell.x, cell.y], _foot(_stones[cell]), patch.bed)
			foot.set_meta("foot", cell)
			foot.position = Vector3(cell.x, _source.level(cell), cell.y)
	patch.face.set_shader_parameter("stony", not blocks.is_empty())
	if not blocks.is_empty():
		patch.face.set_shader_parameter("stones", _picture(patch.area.size * GocchaWater.FINE, Image.FORMAT_RF,
				GocchaWater.beside(patch.chunk, blocks)))


## The heap under the stones of `variant`, from the water's face down.
static func _foot(variant: int) -> ArrayMesh:
	if not _feet.has(variant):
		var tool := SurfaceTool.new()
		tool.begin(Mesh.PRIMITIVE_TRIANGLES)
		for slab in Features.slabs(variant):
			var small := slab.grow_individual(-slab.size.x * 0.14, -slab.size.y * 0.14, -slab.size.x * 0.14, -slab.size.y * 0.14)
			for k in COURSES:
				var course := small.grow(-0.02 + WIDER * k)
				var box := BoxMesh.new()
				box.size = Vector3(course.size.x, 0.3, course.size.y)
				var middle := course.get_center()
				_append(tool, box, Vector3(middle.x, 0.02 - COURSE * k - 0.15, middle.y), 0.62 - 0.09 * k + 0.12 * (k % 2))
		_feet[variant] = tool.commit()
	return _feet[variant]


static func _append(tool: SurfaceTool, box: BoxMesh, at: Vector3, tone: float) -> void:
	var arrays := box.get_mesh_arrays()
	for i: int in arrays[Mesh.ARRAY_INDEX]:
		tool.set_normal(arrays[Mesh.ARRAY_NORMAL][i])
		tool.set_uv(Vector2.ZERO)
		tool.set_uv2(Vector2(2.0, tone))
		tool.add_vertex(arrays[Mesh.ARRAY_VERTEX][i] + at)


static func _mesh(made: Dictionary) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = made.vertices.to_vector3_array()
	arrays[Mesh.ARRAY_NORMAL] = made.normals.to_vector3_array()
	arrays[Mesh.ARRAY_TEX_UV] = made.levels.to_vector2_array()
	arrays[Mesh.ARRAY_TEX_UV2] = made.kinds.to_vector2_array()
	arrays[Mesh.ARRAY_INDEX] = made.indices.to_int32_array()
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


static func _add(to: Node3D, title: String, mesh: Mesh, material: Material) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.name = title
	node.mesh = mesh
	node.material_override = material
	to.add_child(node)
	return node


static func _picture(size: Vector2i, format: Image.Format, bytes: PackedByteArray) -> ImageTexture:
	return ImageTexture.create_from_image(Image.create_from_data(size.x, size.y, false, format, bytes))


static func _linear(tone: Color) -> Vector3:
	return Vector3(tone.r, tone.g, tone.b)
