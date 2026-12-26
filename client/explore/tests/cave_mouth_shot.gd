extends "res://explore/tests/glass_shot.gd"
## Holds that the mouth of a small cave closes the ground it opens: on every slope one can walk on
## and from every side, no void shows through it, also while its rocks are see-through;
## and that the turf around it is as bright as the ground there without a mouth, on every slope, by day,
## in the low sun and at night, in sight and remembered.
## The void is drawn in a colour nothing else has. Through tools/offscreen/run.sh.
## just pixels: -- --variant 0
## just pixels: -- --variant 1
## just pixels: -- --variant 2
## just pixels: -- --variant 3

const World := preload("res://explore/tests/scripted_world.gd")
const LandView := preload("res://explore/land_view.gd")
const CaveMouth := preload("res://explore/v1_look/cave_mouth.gd")
const Kit := preload("res://explore/v1_look/kit.gd")
const STEP := 0.3
const APART := 14
const LOW := 2
const TURNS := 8
## Where the figure stands, hidden by nothing, from the north-west corner of the cell.
const BESIDE := Vector2(-1.6, 1.6)
## What is looked at about the mouth [px], from this near [m].
const ABOUT := Vector2i(460, 400)
const DISTANCE := 6.0
## Meshes that share an edge leave single pixels of it open, an entrance too: up to 4 were counted.
const HAIRLINE := 8
## The share of its brightness the turf may be off, of what is drawn there without a mouth.
const ALIKE := Vector2(0.97, 1.03)
const HOURS: Array[int] = [12, 18, 23]
## From here the mouth is only remembered.
const AWAY := Vector2(0.5, 9.0)
## So steeply [degrees] the turf is looked down on from the open south side, and at so many places.
const FROM_ABOVE := 78.0
const SPOTS := 100

var _game: Driver
var _world: World


func _check() -> void:
	var options := OS.get_cmdline_user_args()
	var variant := options[options.find("--variant") + 1].to_int()
	var slopes := World.walkable_slopes()
	var cells := World.meadow(Vector2i(APART * slopes.size() + 14, 26))
	for cell: Vector2i in cells:
		cells[cell].corners = Vector4i.ONE * LOW
	var mouths: Array[Vector2i] = []
	for i in slopes.size():
		var at := Vector2i(7 + APART * i, 12)
		while LandView.variant(at) != variant:
			at.x += 1
		mouths.append(at)
		# The slope of the cell runs on around it.
		for y in range(-4, 6):
			for x in range(-4, 6):
				World.set_corner(cells, at + Vector2i(x, y), LOW + slopes[i][int(x > 0) + 2 * int(y > 0)])
		cells[at].feature = "cave_mouth"
	_world = World.new(cells, Vector2(mouths[0]) + BESIDE)
	_world.clock.hour = 12
	_game = _drive(_world, 0)
	for i in slopes.size():
		await _closed(mouths[i], slopes[i], variant)
	await _game.dispose()
	await _like_the_ground(cells, mouths, slopes, variant)


func _closed(mouth: Vector2i, slope: Vector4i, variant: int) -> void:
	_world.warp(Vector2(mouth) + BESIDE)
	for i in 30:
		_game.frame()
	for turn in TURNS:
		var open := _void(await _view(mouth, slope, turn * 360.0 / TURNS))
		if open > HAIRLINE:
			failures.append("variant %d on %s: %d pixels of the void at %d degrees" % [variant, slope, open, turn * 360 / TURNS])
	# The part that turns see-through ends above the ground, also where that is highest.
	if maxi(maxi(slope.x, slope.y), maxi(slope.z, slope.w)) > 1:
		var image := await _view(mouth, slope, -45.0, true)
		if _game.view.land.find_child("Thin_%d_%d" % [mouth.x, mouth.y], true, false) == null:
			failures.append("variant %d on %s does not turn see-through" % [variant, slope])
		if _void(image) > HAIRLINE:
			failures.append("variant %d on %s: %d pixels of the void where it is see-through" % [variant, slope, _void(image)])


## The turf a mouth leaves of its cell is what lies at the same places on the same land without the mouth.
func _like_the_ground(cells: Dictionary, mouths: Array[Vector2i], slopes: Array[Vector4i], variant: int) -> void:
	var bare := cells.duplicate(true)
	for mouth in mouths:
		bare[mouth].feature = ""
	var spots := []
	var with := await _turf(cells, mouths, slopes, variant, spots)
	var without := await _turf(bare, mouths, slopes, variant, spots)
	var worst := Vector2.ONE
	for seen: String in with:
		var share: float = with[seen] / without[seen]
		worst = Vector2(minf(worst.x, share), maxf(worst.y, share))
		if share < ALIKE.x or share > ALIKE.y:
			failures.append("variant %d %s: the turf is %.2f times as bright as without the mouth" % [variant, seen, share])
	print("variant %d: the turf is %.3f to %.3f times as bright as without the mouth in %d pictures" % [variant, worst.x, worst.y, with.size()])


## How bright each mouth's turf is drawn at each hour, in sight and remembered. The first call tells
## `spots`, where in the picture one looks at turf and at nothing before it.
func _turf(cells: Dictionary, mouths: Array[Vector2i], slopes: Array[Vector4i], variant: int, spots: Array) -> Dictionary:
	var found := {}
	var world := World.new(cells, Vector2(mouths[0]) + BESIDE)
	world.clock.hour = HOURS[0]
	var game := _drive(world, 0)
	var camera: Camera3D = game.view.camera
	# Rocks shade the turf before them. That is no part of how it is drawn.
	game.view.daylight.environment.ssao_enabled = false
	game.view.daylight.cast_shadows(0.0, camera)
	game.view.daylight.lamp.shadow_enabled = false
	game.view.player.hide()
	var measured := not spots.is_empty()
	for i in slopes.size():
		for place: Vector2 in [BESIDE, AWAY]:
			world.warp(Vector2(mouths[i]) + place)
			for k in 20:
				game.frame(0.1)
			_look(camera, mouths[i], slopes[i], 0.0)
			camera.pitch = FROM_ABOVE
			for hour in HOURS:
				world.clock.hour = hour
				for k in 3:
					game.frame()
				for plant in game.view.terrain.find_children("*", "MultiMeshInstance3D", true, false):
					plant.hide()
				if not measured and spots.size() == i:
					spots.append(_turf_seen(game, mouths[i], variant))
					if spots[i].size() < SPOTS:
						failures.append("variant %d on %s: turf is seen at %d places only" % [variant, slopes[i], spots[i].size()])
				var image := await _shot()
				var bright := 0.0
				for at: Vector2i in spots[i]:
					bright += image.get_pixelv(at).srgb_to_linear().get_luminance()
				found["on %s at %d:00, %s" % [slopes[i], hour, "in sight" if place == BESIDE else "remembered"]] = bright
			if game.view.port.land_at(mouths[i]).visible != (place == BESIDE):
				failures.append("%s is not seen or remembered as it should be" % mouths[i])
	await game.dispose()
	return found


## The pixels that show the turf of `mouth`, well beside its edge and beside all that stands there.
func _turf_seen(game: Driver, mouth: Vector2i, variant: int) -> Array[Vector2i]:
	const FINE := 64
	var brink := PackedVector2Array()
	for at in CaveMouth.EDGE:
		brink.append(CaveMouth._turned(at, variant) / 32.0)
	var hole: PackedVector2Array = Geometry2D.offset_polygon(brink, 0.03)[0]
	var node: MeshInstance3D = game.view.land.get_node("Cell_%d_%d" % [mouth.x, mouth.y])
	var camera: Camera3D = game.view.camera
	var faces := Kit.Picking.new()
	var found: Array[Vector2i] = []
	for z in FINE:
		for x in FINE:
			var at := (Vector2(x, z) + Vector2(0.5, 0.5)) / FINE
			if Geometry2D.is_point_in_polygon(at, hole):
				continue
			var point := Vector3(mouth.x + at.x, 0.0, mouth.y + at.y)
			point.y = game.view.terrain.height(point)
			var pixel := camera.unproject_position(point)
			var clear := true
			for beside: Vector2 in [Vector2.ZERO, Vector2(-3, 0), Vector2(3, 0), Vector2(0, -3), Vector2(0, 3)]:
				clear = clear and faces.distance(node.mesh, node.global_transform, camera.project_ray_origin(pixel + beside), camera.project_ray_normal(pixel + beside)) == INF
			if clear:
				found.append(Vector2i(pixel))
	return found


func _view(mouth: Vector2i, slope: Vector4i, yaw: float, thin := false) -> Image:
	_look(_game.view.camera, mouth, slope, yaw)
	for i in 15:
		_game.frame()
	for i in 15 if thin else 0:
		_game.view.land.thin({mouth: true}, 0.1)
	var environment: Environment = _game.view.daylight.environment
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color.MAGENTA
	environment.background_energy_multiplier = 8.0
	environment.fog_enabled = false
	return await _shot()


static func _look(camera: Camera3D, mouth: Vector2i, slope: Vector4i, yaw: float) -> void:
	camera.attached = false
	camera.look = Vector3(mouth.x + 0.5, (LOW + (slope.x + slope.y + slope.z + slope.w) * 0.25) * STEP - 0.2, mouth.y + 0.5)
	camera.yaw = yaw
	camera.distance = DISTANCE


static func _void(image: Image) -> int:
	var part := image.get_region(Rect2i((image.get_size() - ABOUT) / 2, ABOUT))
	part.convert(Image.FORMAT_RGB8)
	var bytes := part.get_data()
	var count := 0
	for i in range(0, bytes.size(), 3):
		if bytes[i] > 178 and bytes[i + 2] > 178 and bytes[i + 1] < 153:
			count += 1
	return count
