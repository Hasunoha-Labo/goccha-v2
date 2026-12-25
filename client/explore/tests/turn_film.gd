extends SceneTree
## Offscreen film of how the traveller turns (#136), in the game's own start and region: a turn from a
## stand, one back while running, and a blow with the sword at the beetle by the start, from a stand
## with the back to it. All that from the camera's own place and from close by, where the soles can be
## seen, and the blow from there once more at a quarter of its speed. The same orders at the same
## frames whatever the build does, so two builds can be laid side by side.
## A test only: nothing here is part of the game.
## Writes the film as film.gd does, and /out/log.tsv with one line a frame. Through
## tools/offscreen/run.sh.

const Driver := preload("res://explore/tests/driver.gd")
const Film := preload("res://explore/tests/film.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const FPS := 30
## How near the traveller comes to the beetle [m].
const CLOSE := 0.85
## The camera close by: how far off and how high, and how far round from the way the blow goes.
const NEAR := 2.6
const LOW := 16.0
const ASIDE := -90.0
const SLOWER := 4

var drive: Driver
var view: Node3D
var fight: RealFight
var film := Film.new(FPS)
var _log: FileAccess
var _slow := 1


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_log = FileAccess.open("/out/log.tsv", FileAccess.WRITE)
	_log.store_line("frame\tcut\tstep\ttick\tx\ty\tshown\tphase\tapart\tfoe\thp\tfoot_l\tfoot_r")
	RenderingServer.render_loop_enabled = false
	var failure := ""
	# Each cut begins the game anew, so that none depends on how the last one went.
	for cut: Array in [["turns", _turns, false, 1], ["turns near", _turns, true, 1], ["blow", _blow, false, 1],
			["blow near", _blow, true, 1], ["blow slow", _blow, true, SLOWER]]:
		if failure == "":
			failure = await _cut(cut[0], cut[1], cut[2], cut[3])
	failure = film.finish(failure)
	RenderingServer.render_loop_enabled = true
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("video frames: %d at %d fps" % [film.frames, FPS])
	print("GOCCHA_TURN_FILM_OK")
	quit()


func _cut(title: String, plays: Callable, near: bool, slow: int) -> String:
	view = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)
	fight = RealFight.new(drive)
	fight.seconds = 1.0 / FPS
	_slow = 1
	var failure := await _arm()
	if failure == "":
		failure = await plays.call(title, near, slow)
	RenderingServer.render_loop_enabled = false
	await drive.dispose()
	return "" if failure == "" else "%s: %s" % [title, failure]


## In what lies at the start to wear.
func _arm() -> String:
	var failure := fight.find()
	for key: String in ["sword", "scale_armor"]:
		if failure == "":
			var id: int = await fight.carried(key)
			failure = await fight.wear(id) if id != 0 else "no %s at the start" % key
	return failure


func _look(near: bool, way: Vector2) -> void:
	if near:
		view.camera.distance = NEAR
		view.camera.pitch = LOW
		view.camera.yaw = rad_to_deg(atan2(way.x, way.y)) + ASIDE


func _turns(title: String, near: bool, _slower: int) -> String:
	# Out along the road first, where no house hides it.
	var way := Vector2.DOWN
	await _go(-way, 55)
	await _go(way, 4)
	for i in 20:
		drive.frame(1.0 / FPS)
	_look(near, way)
	await _shoot(title, "stands", 8)
	await _shoot(title, "turns from a stand", 16, -way)
	await _shoot(title, "stands", 14)
	await _shoot(title, "runs", 18, way)
	await _shoot(title, "turns back", 20, -way)
	await _shoot(title, "stands", 10)
	return ""


func _blow(title: String, near: bool, slow: int) -> String:
	var failure := await fight.approach(CLOSE)
	if failure != "":
		return failure
	var away := fight.apart().normalized()
	await _go(away, 3)
	_look(near, away)
	if slow == 1:
		await _shoot(title, "back to it", 10)
	else:
		for i in 10:
			drive.frame(1.0 / FPS)
	drive.tap(KEY_J)
	_slow = slow
	await _shoot(title, "strikes behind", (30 if slow == 1 else 26) * slow)
	return ""


func _go(way: Vector2, frames: int) -> void:
	for i in frames:
		view.port.set_move(way)
		drive.frame(1.0 / FPS)
	view.port.set_move(Vector2.ZERO)


## Films so many frames, walking `way`.
func _shoot(cut: String, beat: String, frames: int, way := Vector2.ZERO) -> void:
	RenderingServer.render_loop_enabled = true
	for i in frames:
		view.port.set_move(way)
		drive.frame(1.0 / FPS / _slow)
		await RenderingServer.frame_post_draw
		film.add(root.get_texture().get_image())
		var player: Dictionary = view.port.snapshot.player
		var foe := fight.foe()
		var row := [film.frames, cut, beat, view.port.snapshot.tick, "%.3f" % (player.position.x / 1024.0),
				"%.3f" % (player.position.y / 1024.0), "%.2f" % view.player.observe().heading, fight.me().get("phase", ""),
				"%.2f" % fight.apart().length() if not foe.is_empty() else "", foe.get("phase", ""), fight.me().get("hp", "")]
		var bones: Skeleton3D = view.player.skeleton()
		for foot: String in ["foot_l", "foot_r"]:
			var at: Vector3 = bones.global_transform * bones.get_bone_global_pose(bones.find_bone(foot)).origin
			row.append("%.3f,%.3f,%.3f" % [at.x, at.y - view.player.position.y, at.z])
		_log.store_line("\t".join(row))
	view.port.set_move(Vector2.ZERO)
