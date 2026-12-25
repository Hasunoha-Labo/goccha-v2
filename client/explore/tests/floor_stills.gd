extends SceneTree
## Stills of a floor below ground where laid stone meets earth: the crypt's by the start of the game,
## and a drawn-up hall with a passage of an abandoned mine's walls. Writes /out/crypt.png and
## /out/hall.png. Through tools/offscreen/run.sh.

const Driver := preload("res://explore/tests/driver.gd")
const PastCreature := preload("res://explore/tests/past_creature.gd")
const CryptByStart := preload("res://explore/tests/crypt_by_start.gd")
const Below := preload("res://explore/tests/below_world.gd")

var drive: Driver


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	RenderingServer.render_loop_enabled = false
	var failure := await _crypt()
	if failure == "":
		var world: Variant = Below.hall("abandoned_mine")
		for cell: Vector2i in world.truth:
			if world.truth[cell].ground == "stone" and (cell.x + cell.y / 3) % 7 < 3:
				world.truth[cell].ground = "dirt"
		drive = Driver.new(self, world)
		for i in 30:
			drive.frame()
		await _still("hall")
		await drive.dispose()
	RenderingServer.render_loop_enabled = true
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_FLOOR_STILLS_OK")
	quit()


func _crypt() -> String:
	var view: Node3D = load(Driver.SCENE).instantiate()
	view.get_node("JourneySave").path = DirAccess.create_temp("floor").get_current_dir().path_join("journey")
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)
	var port: RefCounted = view.port
	var failure := PastCreature.walk(drive, Vector2(drive.here().x, port.landmark_point().z + 4.0))
	var gate := Driver.nearest_gate(port)
	if failure == "" and not gate.is_empty():
		failure = drive.walk_to(Vector2(gate.position) / GocchaExplore.UNITS_PER_TILE, func() -> String: return "")
	if failure == "" and not port.stairs.available:
		failure = "no way in"
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.physical_keycode = KEY_PERIOD
		key.shift_pressed = true
		key.unicode = 62
		key.pressed = pressed
		root.push_input(key)
	for i in 30:
		drive.frame()
	if failure == "" and view.terrain.cave == null:
		failure = "still above ground"
	if failure == "":
		# To the stairs down, then aside, so that nobody stands on the edge of the floor.
		failure = CryptByStart.go(port, CryptByStart.DOWN[0] + [Vector2(5.0, 22.5)], drive.frame)
	if failure == "":
		await _still("crypt")
	RenderingServer.render_loop_enabled = false
	await drive.dispose()
	return failure


func _still(title: String) -> void:
	RenderingServer.render_loop_enabled = true
	for i in 2:
		await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("/out/%s.png" % title)
	RenderingServer.render_loop_enabled = false
