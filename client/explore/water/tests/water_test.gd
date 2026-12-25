extends SceneTree
## The water is a picture laid over a land whose rules never hear of it: the ground, its heights and
## what the pointer meets are what they are without it. It goes with its chunk of ground, stands
## still where it is out of sight and tells nothing the traveller does not know. What it looks like
## is checked by water_shot.gd, and its shape by crates/water.

const Driver := preload("res://explore/tests/driver.gd")
const Cases := preload("res://explore/tests/case_runner.gd")
const World := preload("res://explore/tests/scripted_world.gd")
const DrawnHit := preload("res://explore/tests/drawn_hit.gd")
const Kit := preload("res://explore/v1_look/kit.gd")
const Pointer := preload("res://explore/world_pointer.gd")
const SeeThrough := preload("res://explore/see_through/see_through.gd")
const Water := preload("res://explore/water/water.gd")
const SIZE := Vector2i(70, 40)
const START := Vector2(16.5, 16.5)

var drive: Driver
var world: World
var _clicks := 0


## A daylight with only what the water asks for.
class Sun extends Node:
	var shown := {"sky": [Color(0.2, 0.3, 0.4), Color(0.4, 0.5, 0.6)]}
	var sun := Node3D.new()

	func _init() -> void:
		sun.rotation_degrees.x = -50.0
		add_child(sun)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await Cases.run(self, [_only_the_picture_changes, _the_pointer_meets_the_same_tile, _goes_with_its_chunk,
			_dry_land_is_left_alone, _dry_ground_is_painted_alike, _rests_out_of_sight, _comes_back_as_it_was, _is_solved_once_a_journey,
			_rays_stop_above_all_there_is, _only_known_stones_show, _drawn_between_the_dimmed_and_the_seen_through], _close, func(count: int) -> String:
				return "water: %d cases, %d clicks" % [count, _clicks])


func _close() -> void:
	if drive != null:
		await drive.dispose()
		drive = null


## A river two to five wide between banks of uneven height, wholly in the western chunk.
static func _valley() -> Dictionary:
	var cells := World.meadow(SIZE)
	for corner in Rect2i(Vector2i.ZERO, SIZE).get_area():
		var at := Vector2i(corner % SIZE.x, corner / SIZE.x)
		World.set_corner(cells, at, 2 + posmod(hash(at), 3))
	for y in SIZE.y:
		for x in range(18, 21 + posmod(y, 5) / 2):
			var cell := Vector2i(x, y)
			cells[cell].ground = "water"
			for i in 4:
				World.set_corner(cells, cell + Vector2i(i % 2, i / 2), 2)
	return cells


func _begin(change := func(_cells: Dictionary) -> void: pass) -> void:
	await _close()
	var cells := _valley()
	change.call(cells)
	world = World.new(cells, START)
	drive = Driver.new(self, world)
	drive.frame()


func _patch() -> RefCounted:
	return drive.view.terrain._water._patches[0]


static func _share(patch: RefCounted, cell: Vector2i) -> float:
	return patch.sight.get_pixelv(cell - patch.area.position).r


func _only_the_picture_changes() -> String:
	await _begin()
	var terrain: Node3D = drive.view.terrain
	var chunk: Node3D = terrain.get_child(0)
	if chunk.get_node_or_null("Water/Face") == null or chunk.get_node_or_null("Water/Bed") == null:
		return "no water was laid"
	var bounds: Rect2i = chunk.get_meta("bounds")
	var plain := Kit.chunk(world.terrain(bounds.position - Vector2i.ONE, bounds.size + Vector2i(2, 2)), bounds, terrain.step_metres)
	var same: bool = plain.get_node("Ground").mesh.surface_get_arrays(0) == chunk.get_node("Ground").mesh.surface_get_arrays(0)
	plain.free()
	if not same:
		return "the ground under the picture changed"
	for cell: Vector2i in world.truth:
		if terrain.corners(cell) != world.truth[cell].corners:
			return "the corners of %s changed" % cell
		var c: Vector4i = world.truth[cell].corners
		var steep: bool = maxi(maxi(absi(c.x - c.y), absi(c.z - c.w)), maxi(absi(c.x - c.z), absi(c.y - c.w))) > terrain.SLOPE_LIMIT_STEPS
		if terrain.blocks_feet(cell) != (steep or world.truth[cell].ground == "water"):
			return "who can stand on %s changed" % cell
		var middle := Vector3(cell.x + 0.25, 0.0, cell.y + 0.75)
		if not is_equal_approx(terrain.height(middle), Kit.ground_height(world.truth[cell], terrain.step_metres, 0.25, 0.75)):
			return "the height of %s changed" % cell
	return ""


func _the_pointer_meets_the_same_tile() -> String:
	await _begin()
	var view: Node3D = drive.view
	for y in range(8, 24):
		for x in range(14, 25):
			# Off the edge between its two triangles.
			var spot := Vector3(x + 0.35, 0.0, y + 0.6)
			spot.y = view.terrain.height(spot)
			var screen: Vector2 = view.camera.unproject_position(spot)
			var drawn := DrawnHit.under(view.terrain, view.camera, screen)
			var met: Dictionary = view.pointer.at(screen)
			if met.get("kind") != Pointer.GROUND:
				continue
			_clicks += 1
			if drawn.is_empty() or met.cell != drawn.cell or met.point.distance_to(drawn.point) > 0.01:
				return "a click at %s meets %s, drawn is %s" % [Vector2i(x, y), met, drawn]
	return "" if _clicks > 120 else "only %d clicks met the ground" % _clicks


func _goes_with_its_chunk() -> String:
	await _begin()
	var terrain: Node3D = drive.view.terrain
	var before := (_patch() as RefCounted).get("node") as Node3D
	if terrain._water._patches.size() != 2:
		return "%d patches for the two chunks beside the river" % terrain._water._patches.size()
	terrain.open_ground(Vector2i(5, 5), true)
	drive.frame()
	if is_instance_valid(before):
		return "the water outlived its chunk"
	if terrain._water._patches.size() != 2 or terrain.get_node_or_null("Chunk_0_0/Water/Face") == null:
		return "a chunk drawn anew has no water, or it has it twice"
	# The ground of a stair mouth that opens there is drawn as the bank is.
	terrain.lay_lid(Vector2i(5, 5), 0.5, true)
	var bank: ShaderMaterial = terrain.get_node("Chunk_0_0/Ground").material_override
	var lid: ShaderMaterial = terrain.get_node("Lid_5_5/Ground").material_override
	if lid.shader != bank.shader or lid.get_shader_parameter("shore") != bank.get_shader_parameter("shore"):
		return "the ground over an opening stair mouth is not the bank's"
	if bank.get_shader_parameter("coverage") != null:
		return "the bank dissolves with the ground over a stair mouth"
	terrain.lift_lid(Vector2i(5, 5))
	return ""


func _dry_land_is_left_alone() -> String:
	await _begin()
	var far := drive.view.terrain.get_node_or_null("Chunk_2_0") as Node3D
	if far == null or far.has_node("Water") or (far.get_node("Ground") as MeshInstance3D).material_override != null:
		return "the chunk without water is not as the kit made it"
	await _begin(func(cells: Dictionary) -> void:
		for cell: Vector2i in cells:
			cells[cell].ground = "grass")
	return "" if drive.view.terrain._water == null else "a dry land has water"


## A chunk with water has a ground shader of its own. Away from the shore its ground must look as it
## does in any other chunk, whatever kinds of ground there are. No pixels are drawn here: held is
## that both paint it by the one shared function, tell it the same and give it the same pictures.
func _dry_ground_is_painted_alike() -> String:
	await _begin()
	var terrain: Node3D = drive.view.terrain
	var wet: ShaderMaterial = terrain.get_node("Chunk_0_0/Ground").material_override
	var dry: ShaderMaterial = terrain.get_node("Chunk_2_0/Ground").mesh.surface_get_material(0)
	var asked := []
	for material: ShaderMaterial in [dry, wet]:
		var code := material.shader.code
		if not code.contains("#include \"res://explore/v1_look/land.gdshaderinc\"") or not code.contains("dry_land(world, COLOR, UV.y)"):
			return "%s paints dry land its own way" % material.shader.resource_path
		asked.append(code.get_slice("void vertex() {", 1).get_slice("\n}", 0))
	if asked[0] != asked[1]:
		return "the two ground shaders tell the shared one different things"
	var pictures := 0
	for uniform: Dictionary in dry.shader.get_shader_uniform_list():
		var picture: Variant = dry.get_shader_parameter(uniform.name)
		if picture == null or picture != wet.get_shader_parameter(uniform.name):
			return "%s is %s beside water and %s elsewhere" % [uniform.name, wet.get_shader_parameter(uniform.name), picture]
		pictures += 1
	return "" if pictures == Kit.TILES.size() else "%d pictures for %d grounds" % [pictures, Kit.TILES.size()]


func _rests_out_of_sight() -> String:
	await _begin()
	var near := Vector2i(18, 16)
	var patch := _patch()
	if _share(patch, near) != 1.0:
		return "water in sight stands still from the start"
	if _share(patch, Vector2i(18, 30)) != 0.0:
		return "water nobody has seen moves"
	var sun := Sun.new()
	world.warp(START + Vector2(-8.0, 0.0))
	drive.frame(0.0)
	var last := 1.0
	for i in 12:
		drive.view.terrain.run_water(Water.SETTLES / 10.0, sun)
		var share := _share(patch, near)
		if last - share > 0.11 or share > last:
			sun.free()
			return "it went from %.2f to %.2f at once" % [last, share]
		last = share
	sun.free()
	if last != 0.0:
		return "it still moves by %.2f out of sight" % last
	world.warp(START)
	drive.frame(0.0)
	drive.frame(Water.SETTLES)
	return "" if _share(patch, near) == 1.0 else "it does not set off again in sight"


## A chunk drawn anew, and a journey taken up again, show what was shown.
func _comes_back_as_it_was() -> String:
	await _begin()
	world.warp(START + Vector2(0.0, 5.0))
	for i in 3:
		drive.frame(0.1)
	var held: PackedByteArray = _patch().sight.get_data()
	if held.count(0) + held.count(255) == held.size():
		return "nothing is on its way"
	drive.view.terrain.open_ground(Vector2i(5, 5), true)
	for patch: RefCounted in drive.view.terrain._water._patches:
		if patch.chunk.position == Vector2i.ZERO and is_instance_valid(patch.node) and patch.sight.get_data() != held:
			return "the chunk drawn anew has other water in sight"
	drive.frame(1.0)
	held = _patch_at_origin().sight.get_data()
	var loaded: World = world
	await _close()
	drive = Driver.new(self, loaded)
	drive.frame(0.0)
	return "" if _patch_at_origin().sight.get_data() == held else "the journey taken up again has other water in sight"


func _patch_at_origin() -> RefCounted:
	for patch: RefCounted in drive.view.terrain._water._patches:
		if patch.chunk.position == Vector2i.ZERO and is_instance_valid(patch.node):
			return patch
	return null


## Coming up from below ground opens the same land again.
func _is_solved_once_a_journey() -> String:
	await _begin()
	var before: RefCounted = drive.view.terrain._water
	var held: PackedByteArray = _patch_at_origin().sight.get_data()
	# After a stair the world tells the land it is on from the start.
	drive.view.port._revision = 0
	drive.view._change_floor()
	drive.frame()
	var after: RefCounted = drive.view.terrain._water
	if after == before or _patch_at_origin() == null:
		return "the water was not laid anew"
	if after._source != before._source:
		return "the same land was solved again"
	if _patch_at_origin().sight.get_data() != held:
		return "the land opened again has other water in sight"
	await _begin()
	return "" if drive.view.terrain._water._source != after._source else "another journey has the water of the last"


## A ray that is given up too low mirrors sky where a tree stands.
func _rays_stop_above_all_there_is() -> String:
	await _begin(func(cells: Dictionary) -> void: cells[Vector2i(16, 20)].feature = "tree")
	for patch: RefCounted in drive.view.terrain._water._patches:
		var tops: Image = patch.face.get_shader_parameter("tops").get_image()
		var most := -INF
		for i in tops.get_width() * tops.get_height():
			most = maxf(most, tops.get_pixel(i % tops.get_width(), i / tops.get_width()).r)
		if not is_equal_approx(patch.face.get_shader_parameter("highest"), most):
			return "rays stop at %s, the land goes up to %.2f" % [patch.face.get_shader_parameter("highest"), most]
	return ""


func _only_known_stones_show() -> String:
	var near := Vector2i(18, 16)
	var far := Vector2i(18, 26)
	await _begin(func(cells: Dictionary) -> void:
		for cell: Vector2i in [near, far]:
			cells[cell].feature = "stones")
	var water := _patch_at_origin().node as Node3D
	if not water.has_node("Foot_18_16"):
		return "known stones have no foot"
	if water.has_node("Foot_18_26") or drive.view.terrain._water._stones.has(far):
		return "stones nobody has seen show"
	world.warp(Vector2(16.5, 26.5))
	drive.frame()
	if not water.has_node("Foot_18_26") or not water.has_node("Foot_18_16"):
		return "stones seen later do not show, or those seen before are gone"
	world.truth[far].feature = ""
	world.warp(Vector2(16.5, 26.6))
	drive.frame()
	return "" if not water.has_node("Foot_18_26") else "stones that are gone still show"


func _drawn_between_the_dimmed_and_the_seen_through() -> String:
	await _begin()
	var face: MeshInstance3D = _patch_at_origin().node.get_node("Face")
	var at: int = face.material_override.render_priority
	if at <= SeeThrough.LAID_PRIORITY or at >= SeeThrough.LEAVING_PRIORITY or at >= SeeThrough.PRIORITIES.min():
		return "the water is drawn at %d" % at
	return ""
