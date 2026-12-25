extends SceneTree
## Move the camera faster than the streaming budget, then stop and return.
## Count actual builds, since releases in the same frame hide them in a net count.

const CaseRunner := preload("res://explore/tests/case_runner.gd")
const FreeCamera := preload("res://explore/free_camera.gd")
const Graphics := preload("res://explore/graphics/graphics.gd")
const Terrain := preload("res://explore/terrain_view.gd")
const WorldPort := preload("res://explore/world_port.gd")

## Counts how often the ground's data is asked for.
class CountingPort extends WorldPort:
	var reads := 0

	func terrain(area: Rect2i) -> Dictionary:
		reads += 1
		return super(area)


var terrain := Terrain.new()
var built := 0
## Screen points looked at, and those left out: `bare_on_screen`.
var points: Array[int] = [0, 0]
## Chunks and microseconds of the largest update after arrival, each on its own.
var most: Array[int] = [0, 0]


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.add_child(terrain)
	terrain.child_entered_tree.connect(func(_node: Node) -> void: built += 1)
	await CaseRunner.run(self, [_travel, _any_view, _things_far_off], terrain.free, _summary)


func _summary(_ran: int) -> String:
	return "terrain streaming: %d builds, prefetch, remote footing and return; %d screen points drawn, %d in the sky, off the land or past the reach; after arrival at most %d chunks and, maybe in another update, at most %.1f ms" % [
			built, points[0], points[1], most[0], most[1] / 1000.0]


## A screen point whose ground is not drawn, or "". Each is looked at where it meets the lowest
## and the highest land. Sky, land past the reach or the camera's own limit and what lies off the
## map is counted in `tally` as not looked at.
static func bare_on_screen(camera: Camera3D, land: Node3D, tally: Array[int] = [0, 0]) -> String:
	var size := camera.get_viewport().get_visible_rect().size
	var high := GocchaExplore.MAX_HEIGHT_STEPS * float(GocchaExplore.MILLIMETRES_PER_HEIGHT_STEP) / GocchaExplore.MILLIMETRES_PER_TILE
	var centre := Vector2(camera.look.x, camera.look.z) / Terrain.CHUNK
	for i in 50:
		var screen := size * Vector2(i % 5, i / 5 % 5) / 4.0
		var ray := camera.project_ray_normal(screen)
		# How far along the ray it meets that height, which may lie above a camera looking up.
		var along := ((high if i >= 25 else 0.0) - camera.global_position.y) / ray.y if ray.y != 0.0 else -1.0
		var key := Vector2i.MIN
		if along > 0.0:
			var point := camera.global_position + ray * along
			if camera.to_local(point).z >= -camera.far:
				key = Vector2i((Vector2(point.x, point.z) / Terrain.CHUNK).floor())
		if key == Vector2i.MIN or not land._bounds(key).has_area() or Terrain._away(key, centre) > land.reach:
			tally[1] += 1
			continue
		tally[0] += 1
		if not land._chunks.has(key):
			return "missing ground %s under screen point %s of %s" % [key, screen, camera.state()]
	return ""


## Whatever the controls and the settings can make of the view from one update to the next, the
## screen has ground, and what lies behind the camera keeps to the budget.
func _any_view() -> String:
	var port := WorldPort.new()
	port.observe(true)
	var land: Node3D
	var camera := FreeCamera.new()
	root.add_child(camera)
	var random := RandomNumberGenerator.new()
	random.seed = 1
	var feet := Vector3(768.5, 0, 736.5)
	var failure := ""
	var fresh: Array[Node] = []
	for i in 60:
		# Gone on with every fifth time, looking down and often from beyond the edge of the map. The
		# next update only tilts that view to the horizon.
		var arrives := i % 5 == 0
		if arrives:
			if land != null:
				land.free()
			land = Terrain.new()
			root.add_child(land)
			land.open(port)
			land.child_entered_tree.connect(func(node: Node) -> void: fresh.append(node))
		if i % 5 != 1:
			land.reach = Graphics.CHUNKS[random.randi() % Graphics.CHUNKS.size()]
		if i % 5 == 1:
			camera.pitch = random.randf_range(FreeCamera.PITCH_RANGE.x, 20.0)
		else:
			# One view in five stays where it was: only the tilt, the turn and the zoom change.
			if i % 5 != 2:
				var middle := feet if i % 10 < 5 else Vector3(feet.x, 0, port.area_size().y)
				camera.look = middle + Vector3(random.randf_range(-250, 250), 0, random.randf_range(-250, 250))
			camera.attached = i % 5 == 4
			camera.yaw = random.randf_range(-180, 180)
			camera.pitch = random.randf_range(FreeCamera.PITCH_RANGE.x, FreeCamera.PITCH_RANGE.y)
			camera.distance = random.randf_range(FreeCamera.DISTANCE_RANGE.x, FreeCamera.DISTANCE_RANGE.y)
		if arrives:
			camera.pitch = FreeCamera.PITCH_RANGE.y
		camera.follow(feet, 0.0)
		fresh.clear()
		var at := Time.get_ticks_usec()
		land.show_around(camera.look, feet, camera)
		if not arrives:
			most[0] = maxi(most[0], fresh.size())
			most[1] = maxi(most[1], Time.get_ticks_usec() - at)
		var behind := 0
		for chunk: Node3D in fresh:
			behind += int(_is_behind(camera, chunk.position))
		# The chunk underfoot is always drawn, wherever the camera has gone.
		if behind > Terrain.BUILT_PER_FRAME + 1:
			failure = "built %d chunks behind the camera of %s at once" % [behind, camera.state()]
			break
		failure = bare_on_screen(camera, land, points)
		if failure != "":
			break
	camera.free()
	land.free()
	return failure


func _travel() -> String:
	var port := WorldPort.new()
	port.observe(true)
	terrain.open(port)
	terrain.reach = 3.0
	var start := Vector3(20.375, 0, 20.5) * Terrain.CHUNK
	var home := Vector2i(20, 20)
	var cell := home * Terrain.CHUNK
	var camera := FreeCamera.new()
	root.add_child(camera)
	camera.follow(start, 0.0)
	terrain.show_around(start, start, camera)
	var first := terrain.get_child_count()
	# The first view needs the whole screen, even near a chunk boundary.
	var bare := bare_on_screen(camera, terrain)
	if bare != "":
		return bare + " on arrival"
	camera.free()
	var settled := _settle(start)
	if settled != "":
		return settled
	if first >= terrain.get_child_count():
		return "arrival built the entire distant ring"
	var old: Node = terrain._chunks[home]
	var heights := terrain.corners(cell)
	var ahead := home + Vector2i(3, 0)
	if terrain._chunks.has(ahead):
		return "built past the initial reach"
	terrain.show_around(start + Vector3.RIGHT * 0.5, start)
	if not terrain._chunks.has(ahead):
		return "did not use spare capacity on the leading edge"
	# Keep the player where they were while the camera detaches.
	for step in range(1, 13):
		var target := Vector3(5.25 + (step * 7) % 36, 0, 5.5 + (step * 13) % 36) * Terrain.CHUNK
		var feet := start if step == 1 else target
		var failure := _frame(target, feet)
		if failure != "":
			return failure
		if step == 1 and terrain._chunks.get(home) != old:
			return "released the player's footing"
		if step % 4 == 0:
			failure = _settle(target)
			if failure != "":
				return failure
	if is_instance_valid(old) or terrain._data.has(home):
		return "retained the first mesh or its height patch"
	var failure := _settle(start)
	if failure != "":
		return failure
	if terrain.corners(cell) != heights:
		return "the ground changed on return"
	return ""


## Whether a chunk and what may lean out of it lie wholly behind the camera.
static func _is_behind(camera: Camera3D, corner: Vector3) -> bool:
	for x: float in [-Terrain.BORDER, Terrain.CHUNK + Terrain.BORDER]:
		for z: float in [-Terrain.BORDER, Terrain.CHUNK + Terrain.BORDER]:
			for y: float in [0.0, Terrain.TALLEST]:
				if not camera.is_position_behind(corner + Vector3(x, y, z)):
					return false
	return true


func _frame(look: Vector3, feet: Vector3) -> String:
	var before := built
	terrain.show_around(look, feet)
	if built - before > Terrain.BUILT_PER_FRAME:
		return "built %d chunks in a single update" % (built - before)
	var under := Vector2i(floori(feet.x / Terrain.CHUNK), floori(feet.z / Terrain.CHUNK))
	if not terrain._chunks.has(under):
		return "missing footing at %s" % under
	if terrain._data.size() > terrain.get_child_count() + Terrain.SPARE_PATCHES:
		return "surface height cache grew beyond its limit"
	return ""


func _settle(look: Vector3) -> String:
	var centre := Vector2(look.x, look.z) / Terrain.CHUNK
	var radius := ceili(terrain.reach)
	for i in (2 * radius + 1) ** 2:
		var before := built
		var failure := _frame(look, look)
		if failure != "":
			return failure
		if built == before:
			break
	for y in range(-radius, radius + 1):
		for x in range(-radius, radius + 1):
			var key := Vector2i(centre.floor()) + Vector2i(x, y)
			if (Vector2(key) + Vector2.ONE * 0.5).distance_to(centre) <= terrain.reach:
				if not terrain._chunks.has(key) or not terrain._data.has(key):
					return "missing ground at %s after settling" % key
	return ""


## However many things lie remembered far away, whose ground every update asks about, standing
## still reads no ground again, and once nothing asks the heights are back within their limit.
func _things_far_off() -> String:
	var port := CountingPort.new()
	port.observe(true)
	var land := Terrain.new()
	root.add_child(land)
	land.open(port)
	land.reach = 2.0
	var here := Vector3(20.5, 0, 20.5) * Terrain.CHUNK
	for i in 30:
		land.show_around(here, here)
	var last: Vector2i = port.area_size() / Terrain.CHUNK - Vector2i.ONE
	var random := RandomNumberGenerator.new()
	random.seed = 1
	var failure := ""
	for count: int in [0, 1, Terrain.SPARE_PATCHES, Terrain.SPARE_PATCHES + 1, random.randi_range(26, 60), 80]:
		var things := {}
		while things.size() < count:
			var key := Vector2i(random.randi_range(0, last.x), random.randi_range(0, last.y))
			if not land._chunks.has(key):
				things[key] = Vector3(key.x + random.randf(), 0, key.y + random.randf()) * Terrain.CHUNK
		var heights := {}
		for update in 4:
			if update == 1:
				port.reads = 0
			land.show_around(here, here)
			for key: Vector2i in things:
				var height: float = land.height(things[key])
				if heights.get_or_add(key, height) != height:
					failure = "the ground of %s changed" % key
		if port.reads > 0:
			failure = "%d things far off had the ground read %d times again" % [count, port.reads]
		for update in 2:
			land.show_around(here, here)
		if land._data.size() > land._chunks.size() + Terrain.SPARE_PATCHES:
			failure = "kept %d heights for %d chunks after %d things" % [land._data.size(), land._chunks.size(), count]
		if failure != "":
			break
	land.free()
	return failure
