extends "res://explore/tests/glass_shot.gd"
## Holds three things of walls of masonry. What is set into one changes nothing of the stone about it:
## behind every piece with the mount "recess", in every place people built, the stone that is left is
## drawn to the pixel as the same faces of a wall that has nothing in it. Under dungeon light every
## recessed shelf hewn from the wall's own stone stays close to the plain crypt wall beside it (the
## town's dressed-stone shelves are excluded by the definition's `wall_stone` property). And plain
## masonry (side and top) keeps its brightness against a white reference drawn in the same renderer,
## so a change to it fails without comparing GPU pixels with Mesa pixels.
## Through tools/offscreen/run.sh.
## just pixels:

const Below := preload("res://explore/tests/below_world.gd")
const Look := preload("res://explore/cave/cave_look.gd")
const SetIn := preload("res://explore/cave/cave_set_in.gd")
## The two sides of it that stand before the camera hold all pieces, with a plain wall beside each
## row. It lies in one piece of floor.
const ROOM := Rect2i(7, 8, 11, 11)
const MIDDLE := Vector2(12.5, 13.5)
## How many stand on the north side.
const ALONG := 8
## About the stone behind a piece [px], and how many pixels there may differ, for smoothed edges.
const ABOUT := 24
const EDGES := 4
## The room whose north and east walls the plain masonry is measured on.
const PLAIN_ROOM := Rect2i(8, 9, 8, 8)
const PLAIN_MIDDLE := Vector2(12.0, 13.0)
## Half-size of each plain masonry sample [px], and allowed relative drift from baseline albedo.
const SAMPLE := 10
const BRIGHTNESS_DRIFT := 0.06
## Expected linear albedo luminance [side, top] of plain masonry, relative to white under the same
## ambient light in the same renderer.
const PLAIN_LUMA := {
	"crypt": Vector2(0.0718, 0.0556),
	"ruins": Vector2(0.0701, 0.0602),
	"watchtower": Vector2(0.0743, 0.0924),
}
## Under dungeon light, every wall-stone recessed shelf's front stays within these shares of a plain
## crypt wall's brightness (mean between FRONT_MIN and FRONT_MEAN_LIMIT, 80th percentile at most
## FRONT_HI_LIMIT).
const FRONT_MIN := 0.50
const FRONT_MEAN_LIMIT := 1.40
const FRONT_HI_LIMIT := 1.50


func _check() -> void:
	var places := Look.places()
	for place: String in places:
		if places[place].stone == Look.BUILT:
			await _stone_is_as_elsewhere(place)
			await _plain_masonry_keeps_brightness(place)


func _stone_is_as_elsewhere(place: String) -> void:
	var world: Below = Below.dug(Vector2i(32, 32), [ROOM], MIDDLE, place)
	var furniture: GDScript = load(SetIn.FURNITURE)
	for id: String in furniture.ids():
		if furniture.row(id).mount == "recess":
			var i := world.things.size()
			var north := i < ALONG
			world.things.append({"piece": id, "facing": Vector2i(0, 1) if north else Vector2i(1, 0),
				"cell": Vector2i(ROOM.position.x + 2 + i, ROOM.position.y) if north else Vector2i(ROOM.position.x, ROOM.position.y + 2 + i - ALONG)})
	var drive := _drive(world, 1)
	for i in 3:
		drive.wheel(MOUSE_BUTTON_WHEEL_DOWN)
	# Everything is found from around the room, and lies in the light then.
	for corner: Vector2 in [Vector2(4, 4), Vector2(-4, 4), Vector2(4, -4), Vector2(-4, -4), Vector2(0, -4), Vector2(-4, 0), Vector2.ZERO]:
		world.warp(MIDDLE + corner)
		for i in 15:
			drive.frame()
	drive.view.terrain.cave.walls.set_darkness(null)
	if place == "crypt":
		await _fronts_match_wall(drive, world)
	drive.view.daylight.environment.ambient_light_energy = 4.0
	for part: ShaderMaterial in drive.view.terrain.cave.walls._materials.values():
		# Corners of a wall stray from their place, those behind a piece do not.
		part.set_shader_parameter("jag", 0.0)
	var here: Array[Node3D] = []
	var elsewhere: Array[Node3D] = []
	for chunk: Node3D in drive.view.terrain.get_children():
		for node in chunk.get_children():
			if node is MultiMeshInstance3D and node.name.ends_with("_Walls"):
				for i: int in node.multimesh.instance_count:
					var at: Transform3D = node.multimesh.get_instance_transform(i)
					var arrays := _stone(node.multimesh.mesh)
					here.append(_put(chunk, node.material_override, arrays, at))
					elsewhere.append(_put(chunk, node.material_override, _of_a_wall(arrays, at, chunk.position), Transform3D.IDENTITY))
				node.visible = false
	var pictures: Array[Image] = []
	for shown: Array[Node3D] in [here, elsewhere, [] as Array[Node3D]]:
		for node in here + elsewhere:
			node.visible = node in shown
		pictures.append(await _shot())
	for i in 2:
		pictures[i].save_png("/out/%s_%s.png" % [place, ["here", "elsewhere"][i]])
	for thing in world.things:
		var on := Vector2(thing.cell) + Vector2(0.5, 0.5) - Vector2(thing.facing) * 1.25
		var pixel := Vector2i(drive.view.camera.unproject_position(Vector3(on.x, Look.HEIGHT, on.y)))
		var box := Rect2i(pixel - Vector2i(ABOUT, ABOUT), Vector2i(ABOUT, ABOUT) * 2)
		if not Rect2i(Vector2i.ZERO, pictures[0].get_size()).encloses(box):
			failures.append("%s: %s is out of the picture" % [place, thing.piece])
			continue
		var cut := pictures.map(func(picture: Image) -> Image: return picture.get_region(box))
		var stone := _pixels(cut[1], cut[2])
		var differ := _pixels(cut[0], cut[1])
		print("%s: %s has %d pixels of stone, %d differ" % [place, thing.piece, stone, differ])
		if stone < COVERED or differ > EDGES:
			failures.append("%s: of %d pixels of stone behind %s %d are drawn otherwise than in a wall" % [place, stone, thing.piece, differ])
	await drive.dispose()


## Under the dungeon's own light and AgX tone mapping (without the hero's local lamp, so every cell
## along a wall is lit alike), every recessed shelf cut from the wall's own stone (`wall_stone`)
## matches the plain crypt wall beside it. What lies loose in one, such as a skull, is not its stone
## and is left out of the picture.
func _fronts_match_wall(drive: Driver, world: Below) -> void:
	var furniture: GDScript = load(SetIn.FURNITURE)
	var env: Environment = drive.view.daylight.environment
	var lamp: OmniLight3D = drive.view.daylight.lamp
	var was_lamp := lamp.visible
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	lamp.visible = false
	var whole := {}
	for chunk: Node3D in drive.view.terrain.get_children():
		for node in chunk.get_children():
			if node is MultiMeshInstance3D and node.name.ends_with("_Walls"):
				whole[node] = node.multimesh.mesh
				node.multimesh.mesh = _bare(SetIn._meshes.find_key(node.multimesh.mesh))
	var picture := await _shot()
	for node: MultiMeshInstance3D in whole:
		node.multimesh.mesh = whole[node]
	picture.save_png("/out/crypt_shelves_lit.png")
	lamp.visible = was_lamp
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var camera: Camera3D = drive.view.camera
	var walls := {
		Vector2i(0, 1): _face_luma(picture, camera, Vector2i(ROOM.position.x + 1, ROOM.position.y), Vector2i(0, 1)),
		Vector2i(1, 0): _face_luma(picture, camera, Vector2i(ROOM.position.x, ROOM.position.y + 1), Vector2i(1, 0)),
	}
	print("crypt wall front brightness (dungeon light): north=%.4f, west=%.4f" % [walls[Vector2i(0, 1)][0], walls[Vector2i(1, 0)][0]])
	var checked := 0
	for thing in world.things:
		if not furniture.row(thing.piece).wall_stone:
			continue
		checked += 1
		var got := _face_luma(picture, camera, thing.cell, thing.facing)
		var base: float = walls[thing.facing][0]
		var ratio: float = got[0] / maxf(base, 0.001)
		var hi_ratio: float = got[1] / maxf(walls[thing.facing][1], 0.001)
		print("crypt front: %s mean=%.4f (%.2fx wall) p80=%.4f (%.2fx wall)" % [thing.piece, got[0], ratio, got[1], hi_ratio])
		if ratio < FRONT_MIN or ratio > FRONT_MEAN_LIMIT or hi_ratio > FRONT_HI_LIMIT:
			failures.append("crypt: %s front is %.2fx (p80 %.2fx) of wall brightness (allowed %.2f..%.2fx, p80 <= %.2fx)" % [thing.piece, ratio, hi_ratio, FRONT_MIN, FRONT_MEAN_LIMIT, FRONT_HI_LIMIT])
	if checked == 0:
		failures.append("crypt: no wall-stone recessed pieces were checked")


## The piece as cave_set_in.gd makes it, without what lies loose in it.
static func _bare(id: String) -> ArrayMesh:
	var lying: Array = load(SetIn.FURNITURE).loose(id)
	var kept := lying.duplicate()
	lying.clear()
	var made := SetIn._made(id)
	lying.append_array(kept)
	return made


## [mean, p80] luminance across the front face of the wall behind floor cell `cell` facing `facing`.
static func _face_luma(picture: Image, camera: Camera3D, cell: Vector2i, facing: Vector2i) -> Array[float]:
	var wall := Vector3(cell.x - facing.x + 0.5, 0.0, cell.y - facing.y + 0.5)
	var out := Vector3(facing.x, 0.0, facing.y)
	var across := Vector3(-facing.y, 0.0, facing.x)
	var samples: Array[float] = []
	for iy in 7:
		var up := lerpf(0.16, 0.88, iy / 6.0)
		for ix in 7:
			var side := lerpf(-0.34, 0.34, ix / 6.0)
			var at := camera.unproject_position(wall + out * 0.46 + across * side + Vector3.UP * up)
			var px := Vector2i(at).clamp(Vector2i.ZERO, picture.get_size() - Vector2i.ONE)
			var c := picture.get_pixelv(px)
			samples.append(0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b)
	samples.sort()
	var total := 0.0
	for v in samples:
		total += v
	return [total / samples.size(), samples[int(samples.size() * 0.8)]]


## Plain masonry walls (with no furniture and no cracks) keep their physical albedo brightness on
## both side faces and top caps, measured against a white StandardMaterial3D in the same renderer.
func _plain_masonry_keeps_brightness(place: String) -> void:
	var world: Below = Below.dug(Vector2i(32, 32), [PLAIN_ROOM], PLAIN_MIDDLE, place)
	var drive := _drive(world, 0)
	for corner: Vector2 in [Vector2(3, 3), Vector2(-3, 3), Vector2(3, -3), Vector2(-3, -3), Vector2.ZERO]:
		world.warp(PLAIN_MIDDLE + corner)
		for i in 15:
			drive.frame()
	var env: Environment = drive.view.daylight.environment
	env.ssao_enabled = false
	env.ambient_light_color = Color.WHITE
	env.ambient_light_energy = 1.0
	env.tonemap_exposure = 1.0
	env.background_color = Color.BLACK
	drive.view.daylight.sun.visible = false
	drive.view.daylight.lamp.visible = false
	drive.view.player.visible = false
	drive.view.terrain.cave.walls.set_darkness(null)
	for part: ShaderMaterial in drive.view.terrain.cave.walls._materials.values():
		part.set_shader_parameter("jag", 0.0)
	var walls: Array[MeshInstance3D] = []
	for chunk: Node3D in drive.view.terrain.get_children():
		for node: Node in chunk.get_children():
			if node is MeshInstance3D and node.name == "Walls":
				walls.append(node)
			elif node is Node3D:
				node.visible = false
	var drawn := await _shot()
	var ref := StandardMaterial3D.new()
	ref.albedo_color = Color.WHITE
	ref.roughness = 0.95
	ref.metallic = 0.0
	ref.metallic_specular = 0.25
	var orig: Array[Material] = []
	for wall in walls:
		orig.append(wall.material_override)
		wall.material_override = ref
	var white := await _shot()
	for i in walls.size():
		walls[i].material_override = orig[i]
	# Sample standing north and east plain walls (side faces and top caps).
	var side_pts: Array[Vector3] = [
		Vector3(10.5, 0.55, 8.93), Vector3(12.5, 0.55, 8.93), Vector3(14.5, 0.55, 8.93),
		Vector3(16.07, 0.55, 11.5), Vector3(16.07, 0.55, 13.5),
	]
	var top_pts: Array[Vector3] = [
		Vector3(10.5, Look.HEIGHT, 8.5), Vector3(12.5, Look.HEIGHT, 8.5), Vector3(14.5, Look.HEIGHT, 8.5),
		Vector3(16.5, Look.HEIGHT, 11.5), Vector3(16.5, Look.HEIGHT, 13.5),
	]
	var cam: Camera3D = drive.view.camera
	var side := _albedo_ratio(drawn, white, cam, side_pts)
	var top := _albedo_ratio(drawn, white, cam, top_pts)
	print("%s plain masonry albedo luma: side=%.4f (%d px), top=%.4f (%d px)" % [place, side[0], side[1], top[0], top[1]])
	if not PLAIN_LUMA.has(place):
		failures.append("%s: missing expected plain masonry brightness" % place)
	else:
		var want: Vector2 = PLAIN_LUMA[place]
		for pair: Array in [["side", side, want.x], ["top", top, want.y]]:
			if pair[1][1] < COVERED:
				failures.append("%s: plain masonry %s sampled only %d pixels" % [place, pair[0], pair[1][1]])
			elif pair[2] <= 0.0 or absf(pair[1][0] / pair[2] - 1.0) > BRIGHTNESS_DRIFT:
				failures.append("%s: plain masonry %s brightness %.4f drifted from %.4f" % [place, pair[0], pair[1][0], pair[2]])
	await drive.dispose()


static func _albedo_ratio(drawn: Image, white: Image, cam: Camera3D, pts: Array[Vector3]) -> Array:
	var sum_drawn := 0.0
	var sum_white := 0.0
	var count := 0
	var bounds := Rect2i(Vector2i.ZERO, drawn.get_size())
	for pt in pts:
		var centre := Vector2i(cam.unproject_position(pt))
		for dy in range(-SAMPLE, SAMPLE + 1):
			for dx in range(-SAMPLE, SAMPLE + 1):
				var at := centre + Vector2i(dx, dy)
				if not bounds.has_point(at):
					continue
				var w := _lin_luma(white.get_pixelv(at))
				if w < 0.15:
					continue
				sum_drawn += _lin_luma(drawn.get_pixelv(at))
				sum_white += w
				count += 1
	return [sum_drawn / maxf(sum_white, 0.0001), count]


static func _lin_luma(c: Color) -> float:
	var lin := c.srgb_to_linear()
	return 0.2126 * lin.r + 0.7152 * lin.g + 0.0722 * lin.b


static func _pixels(a: Image, b: Image) -> int:
	var count := 0
	for y in a.get_height():
		for x in a.get_width():
			var off := a.get_pixel(x, y) - b.get_pixel(x, y)
			count += int(maxf(absf(off.r), maxf(absf(off.g), absf(off.b))) * 255.0 > TOLD)
	return count


## Of a mesh of cave_set_in.gd the faces that are still the wall.
static func _stone(mesh: ArrayMesh) -> Array:
	var arrays := mesh.surface_get_arrays(0)
	var order := PackedInt32Array()
	for t in range(0, arrays[Mesh.ARRAY_INDEX].size(), 3):
		var corners: PackedInt32Array = arrays[Mesh.ARRAY_INDEX].slice(t, t + 3)
		if arrays[Mesh.ARRAY_CUSTOM0][corners[0] * 4] == SetIn.WALL:
			order.append_array(corners)
	arrays[Mesh.ARRAY_INDEX] = order
	return arrays


## The same faces as cave_walls.gd tells those of a wall that has nothing in it and no cracks.
static func _of_a_wall(arrays: Array, at: Transform3D, chunk: Vector3) -> Array:
	var told := arrays.duplicate()
	var count: int = arrays[Mesh.ARRAY_VERTEX].size()
	var middle := chunk + at.origin
	var cells := PackedVector2Array()
	cells.resize(count)
	cells.fill(Vector2(floorf(middle.x), floorf(middle.z)))
	var light := PackedColorArray()
	light.resize(count)
	light.fill(Color.WHITE)
	var cracks := PackedFloat32Array()
	cracks.resize(count * 4)
	told[Mesh.ARRAY_VERTEX] = at * (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array)
	told[Mesh.ARRAY_NORMAL] = Transform3D(at.basis, Vector3.ZERO) * (arrays[Mesh.ARRAY_NORMAL] as PackedVector3Array)
	told[Mesh.ARRAY_TEX_UV] = cells
	told[Mesh.ARRAY_TEX_UV2] = Transform2D(0.0, Vector2(0.0, at.origin.y)) * (arrays[Mesh.ARRAY_TEX_UV2] as PackedVector2Array)
	told[Mesh.ARRAY_COLOR] = light
	told[Mesh.ARRAY_CUSTOM0] = cracks
	return told


static func _put(chunk: Node3D, material: Material, arrays: Array, at: Transform3D) -> Node3D:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
			Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.transform = at
	node.material_override = material
	chunk.add_child(node)
	return node
