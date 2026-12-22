extends SceneTree
## Offscreen tour of the game as a player starts it, on the seeded region: a still at the
## start, then travel orders to places around it with a still where each walk ends. Nothing
## here knows the land, so it works for any seed; an order the world refuses, or a walk that
## does not arrive in time, is noted and the tour goes on from where the player stands.
## Run through tools/offscreen/run.sh; append -- --film to also film the walks as
## film.gd does.

const Driver := preload("res://explore/tests/driver.gd")
const Film := preload("res://explore/tests/film.gd")
const OUT := "/out"
## Places to walk to, in metres east and south of the start, in order.
const LEGS: Array[Vector2] = [Vector2(0, -24), Vector2(24, -24), Vector2(24, 8), Vector2(-16, 8)]
## Real seconds a walk may take before the tour moves on.
const LEG_SECONDS := 40.0
## A walk has arrived within this many metres of where it was sent.
const ARRIVE := 0.5

var drive: Driver
var failure := ""
var _film: Film


## Stills of the land far from the player: pulled all the way back and tilted low, then with
## the camera slid away over land nobody has walked, and back to the player.
func _look_far() -> void:
	for i in 8:
		drive.wheel(MOUSE_BUTTON_WHEEL_DOWN)
	for step: Array in [[KEY_F, 20, "region_0_far"], [KEY_W, 150, "region_0_far_away"]]:
		drive.hold(step[0], true)
		for i: int in step[1]:
			drive.frame()
		drive.hold(step[0], false)
		drive.frame()
		await _still(step[2])
	drive.tap(KEY_C)
	drive.frame()


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var view: Node3D = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame()
	var film := OS.get_cmdline_user_args().has("--film")
	if film:
		_film = Film.new(roundi(1.0 / Driver.DT))
	var start := drive.here()
	print("region of %s tiles, start at %s" % [view.port.area_size(), start])
	await _still("region_0_start")
	await _look_far()
	var walked := 0.0
	for i in LEGS.size():
		var goal := start + LEGS[i]
		var from := drive.here()
		var ground: Vector3 = view.land.on_ground(Vector3(goal.x, 0.0, goal.y), Vector3(goal.x, view.player.position.y, goal.y))
		var note := "arrived"
		if not view.port.move_to(ground):
			note = "refused (%s)" % view.port.last_refusal
		else:
			# The order shows in the observation that follows it; that frame already walks.
			drive.frame()
			if film:
				await _frame()
			var left := LEG_SECONDS
			while view.port.snapshot.player.destination != null and left > 0.0:
				drive.frame()
				left -= Driver.DT
				if film:
					await _frame()
			if left <= 0.0:
				note = "still walking after %d s" % LEG_SECONDS
		# The figure is shown up to one tick behind the world.
		for settle in 6:
			drive.frame()
		walked += drive.here().distance_to(from)
		if note == "arrived" and drive.here().distance_to(goal) > ARRIVE:
			var last: Dictionary = view.port.events[-1] if not view.port.events.is_empty() else {}
			note = "the world dropped the order (last event: %s)" % last.get("type", "none")
		print("leg %d to %s: %s at %s" % [i + 1, goal, note, drive.here()])
		await _still("region_%d" % (i + 1))
	var known: Dictionary = view.port.known_land()
	var grounds := {}
	var features := {}
	for cell: Vector2i in known:
		grounds[known[cell].ground] = true
		if known[cell].feature != "":
			features[known[cell].feature] = true
	print("walked %.1f m in a straight line per leg, %d tiles known, ground %s, standing %s" % [
			walked, known.size(), grounds.keys(), features.keys()])
	if walked < 1.0 and failure == "":
		failure = "the tour did not leave the start"
	if film:
		failure = _film.finish(failure)
		print("video frames: %d at %d fps" % [_film.frames, roundi(1.0 / Driver.DT)])
	await drive.dispose()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_REGION_TOUR_OK")
	quit()


func _still(label: String) -> void:
	drive.frame()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	if root.get_texture().get_image().save_png("%s/%s.png" % [OUT, label]) != OK and failure == "":
		failure = "could not save " + label


func _frame() -> void:
	await RenderingServer.frame_post_draw
	_film.add(root.get_texture().get_image())
