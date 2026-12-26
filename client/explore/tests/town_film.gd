extends SceneTree
## The town a journey begins at, walked as a player walks it: from the gate up the high street to the
## well, then along every other way of it. Writes /out/gate.png, /out/street.png, /out/square.png and
## /out/whole.png, the last from higher than the game's camera goes. The street is drawn once more with
## the ground of a chunk that has water, far from its shore, which has to give the same picture.
## Through tools/offscreen/run.sh; after `--`, `seed=<number>` names the land and `--film` also films
## the last FILMED tiles up to the well, as film.gd does. The rest of the way is passed undrawn.

const Driver := preload("res://explore/tests/driver.gd")
const Film := preload("res://explore/tests/film.gd")
const Kit := preload("res://explore/v1_look/kit.gd")
const SHORE := preload("res://explore/water/shore.gdshader")
const PAVED := ["cartway", "footway"]
const CALL := 0.25
const FILMED := 36.0
const STEP := 6.0
## How near one has to come to a stretch of a way to have walked it [cells].
const WALKED := 5.0

var drive: Driver
var view: Node3D
var _film: Film


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	RenderingServer.render_loop_enabled = false
	root.size = Driver.game_window()
	view = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	if OS.get_cmdline_user_args().has("--film"):
		_film = Film.new(roundi(1.0 / Driver.DT))
	drive.frame()
	var failure := await _walk()
	if _film != null:
		failure = _film.finish(failure)
		print("%d frames filmed" % _film.frames)
	await drive.dispose()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_TOWN_FILM_OK")
	quit()


func _walk() -> String:
	await _still("gate")
	var facing: float = view.port.snapshot.player.facing
	# In with the back to the land.
	var along := -Vector2(sin(facing), cos(facing)).round()
	var start := drive.here()
	var well := Vector2.INF
	while well == Vector2.INF:
		if start.distance_to(drive.here()) > 80.0:
			return "no well up the street"
		var stuck := drive.walk_to(drive.here() + along * STEP, _unseen)
		if stuck != "":
			return stuck
		for entity: Dictionary in view.port.snapshot.entities:
			if entity.get("site_role") == "plaza_well":
				well = Vector2(entity.cell) + Vector2(0.5, 0.5)
	# It shows only from near by, so the way is gone back and then up again.
	var failure := drive.walk_to(drive.here() + along * ((well - drive.here()).dot(along) - FILMED), _unseen)
	if failure != "":
		return failure
	if _film != null:
		failure = await _filmed(drive.here() + along * (FILMED - 4.0))
		if failure != "":
			return failure
	for stand: Array in [["street", 14.0], ["square", 4.0]]:
		failure = drive.walk_to(drive.here() + along * ((well - drive.here()).dot(along) - stand[1]), _unseen)
		if failure == "":
			failure = await _still(stand[0])
		if failure == "" and stand[0] == "street":
			failure = await _beside_water()
		if failure != "":
			return failure
	return await _whole(well)


## Goes there as after a click on the ground, seen from the side the game begins with.
func _filmed(to: Vector2) -> String:
	view.camera.reset()
	for i in 12:
		drive.frame(CALL)
	if not view.port.move_to(Vector3(to.x, 0.0, to.y)):
		return "the way up the street is refused: " + view.port.last_refusal
	RenderingServer.render_loop_enabled = true
	drive.frame()
	while view.port.snapshot.player.destination != null:
		drive.frame()
		await RenderingServer.frame_post_draw
		_film.add(root.get_texture().get_image())
	RenderingServer.render_loop_enabled = false
	return ""


## Along every way that is known, to its end, and then all of it from above.
func _whole(well: Vector2) -> String:
	RenderingServer.render_loop_enabled = false
	var walked: Array[Vector2] = [drive.here()]
	for leg in 90:
		var next := Vector2.INF
		var land: Dictionary = view.port.known_land()
		for cell: Vector2i in land:
			var at := Vector2(cell) + Vector2(0.5, 0.5)
			if land[cell].ground != "cartway" or walked.any(func(w: Vector2) -> bool: return w.distance_to(at) < WALKED):
				continue
			if drive.here().distance_to(at) < drive.here().distance_to(next):
				next = at
		if next == Vector2.INF:
			break
		walked.append(next)
		if view.port.move_to(Vector3(next.x, 0.0, next.y)):
			drive.frame(CALL)
			while view.port.snapshot.player.destination != null:
				drive.frame(CALL)
	var paved := Rect2(well, Vector2.ZERO)
	var land: Dictionary = view.port.known_land()
	for cell: Vector2i in land:
		if land[cell].ground in PAVED:
			paved = paved.expand(Vector2(cell))
	print("%d places walked to, paving %s, %d houses" % [walked.size(), paved, view.houses._houses.size()])
	view.terrain.reach *= 4
	view.camera.far = 600.0
	root.world_3d.environment.fog_enabled = false
	var middle := paved.get_center()
	view.camera.restore({"yaw": 0.0, "pitch": 55.0, "distance": paved.size.length() * 1.9, "look": Vector3(middle.x, drive.view.player.position.y, middle.y)})
	return await _still("whole")


func _unseen() -> String:
	return ""


func _still(title: String) -> String:
	if title != "whole":
		view.camera.reset()
	RenderingServer.render_loop_enabled = false
	for i in 12:
		drive.frame(CALL)
	RenderingServer.render_loop_enabled = true
	var told := "" if (await _drawn()).save_png("/out/%s.png" % title) == OK else "could not write " + title
	RenderingServer.render_loop_enabled = false
	return told


func _drawn() -> Image:
	for i in 2:
		await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


## Paints every chunk's ground as if its water lay far off, and back.
func _beside_water() -> String:
	RenderingServer.render_loop_enabled = true
	var dry := await _drawn()
	var material := ShaderMaterial.new()
	material.shader = SHORE
	Kit.paint(material)
	var far := Image.create(1, 1, false, Image.FORMAT_RF)
	far.set_pixel(0, 0, Color(-9.0, 0, 0))
	material.set_shader_parameter("shore", ImageTexture.create_from_image(far))
	var before := {}
	for key: Vector2i in view.terrain._chunks:
		var ground := view.terrain._chunks[key].get_node_or_null("Ground") as MeshInstance3D
		if ground != null:
			before[ground] = ground.material_override
			ground.material_override = material
	var wet := await _drawn()
	for ground: MeshInstance3D in before:
		ground.material_override = before[ground]
	RenderingServer.render_loop_enabled = false
	var unlike := _unlike(dry, wet)
	print("%d bytes painted otherwise in a chunk with water" % unlike)
	return "" if unlike < 100 else "the ground is painted otherwise in a chunk with water"


## In how many bytes two pictures differ by more than the rounding of two shaders.
static func _unlike(one: Image, other: Image) -> int:
	var a := one.get_data()
	var b := other.get_data()
	var count := 0
	for i in a.size():
		if absi(a[i] - b[i]) > 4:
			count += 1
	return count
