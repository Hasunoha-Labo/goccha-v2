extends SceneTree
## Offscreen film of how the traveller gains and loses speed (#136): the game's own start and
## region, and the camera from its own place. By key on open ground a start and a stop, then a
## start and a turn about; below, the stairs taken undrawn, a click on a place round a corner,
## and at full speed a click on the chest of the back room. The same keys and clicks at the same
## frames whatever the build does, so two builds can be laid side by side.
## A test only: nothing here is part of the game.
## Writes the film as film.gd does, and /out/log.tsv with one line a frame. Through
## tools/offscreen/run.sh.

const Driver := preload("res://explore/tests/driver.gd")
const Film := preload("res://explore/tests/film.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const Pointer := preload("res://explore/world_pointer.gd")
const FPS := 30
## Open ground west of the start, out of the beetle's sight.
const OPEN := Vector2(760.5, 757.5)
## [key or none, frames].
const KEYS := [[KEY_NONE, 12], [KEY_RIGHT, 36], [KEY_NONE, 36], [KEY_LEFT, 36], [KEY_RIGHT, 48], [KEY_NONE, 32]]
## From the landing of the crypt by the start to where the filmed walk begins, undrawn; the place
## clicked then, and the door of the room with the chest. For the region of WorldPort.SEED alone.
const UNSEEN: Array[Vector2] = [Vector2(13.5, 21.5), Vector2(11.5, 16.5), Vector2(8.5, 16.5)]
const CORNER := Vector2(6.5, 11.5)
const DOOR := Vector2(6.2, 8.4)
const CORNER_FRAMES := 105
const CHEST_FRAMES := 150

var drive: Driver
var view: Node3D
var fight: RealFight
var film := Film.new(FPS)
var _log: FileAccess
var _beat := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_log = FileAccess.open("/out/log.tsv", FileAccess.WRITE)
	_log.store_line("frame\tstep\ttick\tx\ty\tspeed\tclip")
	view = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)
	fight = RealFight.new(drive)
	fight.seconds = 1.0 / FPS
	RenderingServer.render_loop_enabled = false
	var failure := await _play()
	failure = film.finish(failure)
	RenderingServer.render_loop_enabled = true
	await drive.dispose()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("video frames: %d at %d fps" % [film.frames, FPS])
	print("GOCCHA_PACE_FILM_OK")
	quit()


func _play() -> String:
	var failure := await _clear_the_road()
	if failure == "":
		failure = await _go(OPEN)
	if failure != "":
		return failure
	for part: Array in KEYS:
		_beat = OS.get_keycode_string(part[0]) if part[0] != KEY_NONE else "none"
		if part[0] != KEY_NONE:
			drive.hold(part[0], true)
		for i: int in part[1]:
			await _shoot()
		if part[0] != KEY_NONE:
			drive.hold(part[0], false)
	RenderingServer.render_loop_enabled = false
	fight.foe_id = 0
	failure = await fight.descend()
	for place in UNSEEN:
		if failure == "":
			failure = await _go(place)
	if failure != "":
		return failure
	_beat = "corner"
	view.port.move_to(Vector3(CORNER.x, 0, CORNER.y))
	for i in CORNER_FRAMES:
		await _shoot()
	view.port.move_to(Vector3(DOOR.x, 0, DOOR.y))
	_beat = "chest"
	var clicked := false
	for i in CHEST_FRAMES:
		await _shoot()
		var row: Array = view.port.objects.chests.filter(func(chest: Dictionary) -> bool: return chest.visible)
		if clicked or i < 24 or row.is_empty():
			continue
		var at: Vector2 = view.camera.unproject_position(view.chests.shown(row[0].observed_id).position + Vector3(0, 0.2, 0))
		if view.pointer.at(at).get("kind") == Pointer.CHEST:
			drive.click(MOUSE_BUTTON_LEFT, at)
			print("clicked the chest at frame %d, %.2f m off" % [film.frames, drive.here().distance_to(Vector2(row[0].position) / 1024.0)])
			clicked = true
	return "" if clicked else "the chest was never clicked"


## In what lies at the start to wear, past the beetle by it.
func _clear_the_road() -> String:
	var failure := fight.find()
	for key: String in ["sword", "scale_armor"]:
		if failure == "":
			var id: int = await fight.carried(key)
			failure = await fight.wear(id) if id != 0 else "no %s at the start" % key
	return failure if failure != "" else await fight.kill()


## Walks to `place` by an order, drawing nothing.
func _go(place: Vector2) -> String:
	if not view.port.move_to(Vector3(place.x, 0, place.y)):
		return "the walk to %s was refused" % place
	for i in 2000:
		await fight.step()
		if view.port.snapshot.player.destination == null:
			for j in 20:
				await fight.step()
			return "" if drive.here().distance_to(place) < 0.3 else "stood at %s, not at %s" % [drive.here(), place]
	return "never came to %s" % place


func _shoot() -> void:
	RenderingServer.render_loop_enabled = true
	drive.frame(1.0 / FPS)
	await RenderingServer.frame_post_draw
	film.add(root.get_texture().get_image())
	var player: Dictionary = view.port.snapshot.player
	_log.store_line("%d\t%s\t%d\t%.3f\t%.3f\t%.2f\t%s" % [film.frames, _beat, view.port.snapshot.tick, player.position.x / 1024.0,
			player.position.y / 1024.0, player.velocity.length(), view.player.observe().clip])
