extends SceneTree
## Offscreen film of finding a chest and opening it on an ordinary expedition: the game's own
## start and region, down the stairs nearest to it, and by orders to walk to the room at the back
## where a chest stands. The chest is opened through the menu a right click gives,
## and one piece of what is inside is taken.
## A test only: nothing here is part of the game.
## Writes the film as film.gd does, /out/log.tsv with one line a frame, and stills of the chest
## shut and open. Through tools/offscreen/run.sh.

const Driver := preload("res://explore/tests/driver.gd")
const Film := preload("res://explore/tests/film.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const Pointer := preload("res://explore/world_pointer.gd")
const FPS := 30
const UNIT := float(GocchaExplore.UNITS_PER_TILE)
## Places to walk to, in tiles, from the landing of the crypt by the start to the door of the room
## with the chest. They hold for the region of WorldPort.SEED alone.
const WAY: Array[Vector2] = [Vector2(13.5, 21.5), Vector2(11.5, 16.5), Vector2(6.5, 16.5), Vector2(6.5, 11.5), Vector2(6.2, 8.4)]
## The film begins on the way to this one.
const FILMED_FROM := 2
const WALK_FRAMES := 400

var drive: Driver
var view: Node3D
var fight: RealFight
var _log: FileAccess
var film := Film.new(FPS)
var _beat := ""
var _filming := false


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_log = FileAccess.open("/out/log.tsv", FileAccess.WRITE)
	_log.store_line("frame\tstep\ttick\tat\tclip\tlid\twindow\twrist_to_edge_m")
	view = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)
	fight = RealFight.new(drive)
	fight.seconds = 1.0 / FPS
	var failure := await _play()
	failure = film.finish(failure)
	await drive.dispose()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("video frames: %d at %d fps" % [film.frames, FPS])
	print("GOCCHA_CHEST_FILM_OK")
	quit()


func _play() -> String:
	var failure := await _descend()
	if failure != "":
		return failure
	for i in WAY.size():
		_filming = i >= FILMED_FROM
		_beat = "walk"
		if not view.port.move_to(Vector3(WAY[i].x, 0, WAY[i].y)):
			return "the walk to %s was refused: %s" % [WAY[i], view.port.last_refusal]
		if not await _until(func() -> bool: return view.port.snapshot.player.destination == null and drive.here().distance_to(WAY[i]) < 0.6):
			return "stuck at %s on the way to %s" % [drive.here(), WAY[i]]
	var row := _seen()
	if row.is_empty():
		return "no chest in sight at %s" % drive.here()
	var id: int = row.observed_id
	_beat = "look"
	await _rest(1.0)
	await _still("closed")
	var at := camera().unproject_position(view.chests.shown(id).position + Vector3(0, 0.2, 0))
	if view.pointer.at(at).get("kind") != Pointer.CHEST:
		return "the pointer meets %s where the chest is" % view.pointer.at(at)
	_beat = "menu"
	drive.click(MOUSE_BUTTON_RIGHT, at)
	await _rest(0.8)
	for button: Button in view.menu.menu.find_children("*", "Button", true, false):
		if button.is_visible_in_tree() and button.text.ends_with("開ける"):
			drive.click(MOUSE_BUTTON_LEFT, button.get_global_rect().get_center())
			break
	_beat = "open"
	if not await _until(func() -> bool: return view.loot.visible):
		return "the chest did not open: %s" % [view.port.issued.slice(-3)]
	_beat = "inside"
	await _rest(1.5)
	await _still("inside")
	var items: Array = view.port.query_loot(id).items
	print("in the chest: %s" % [items.map(func(item: Dictionary) -> String: return "%s x%d" % [item.name, item.count])])
	drive.click(MOUSE_BUTTON_LEFT, view.loot.find_child("Loot%d" % items[0].observed_id, true, false).get_global_rect().get_center())
	_beat = "taken"
	await _rest(1.2)
	drive.tap(KEY_ESCAPE)
	_beat = "after"
	await _rest(0.6)
	await _still("open")
	drive.click(MOUSE_BUTTON_LEFT, _on_screen(drive.here() + Vector2(0.6, 1.8)))
	await _rest(1.5)
	return ""


## Past the beetle by the start, in what lies there to wear, and down the stairs.
func _descend() -> String:
	var failure := fight.find()
	for key: String in ["sword", "scale_armor"]:
		if failure == "":
			var id: int = await fight.carried(key)
			failure = await fight.wear(id) if id != 0 else "no %s at the start" % key
	if failure == "":
		failure = await fight.kill()
	fight.foe_id = 0
	return failure if failure != "" else await fight.descend()


func camera() -> Camera3D:
	return view.camera


func _on_screen(at: Vector2) -> Vector2:
	return camera().unproject_position(view.pointer.on_ground(Vector3(at.x, 0, at.y)))


func _seen() -> Dictionary:
	for row: Dictionary in view.port.objects.chests:
		if row.visible:
			return row
	return {}


func _until(done: Callable) -> bool:
	for i in WALK_FRAMES:
		await _step()
		if done.call():
			return true
	return false


func _rest(seconds: float) -> void:
	for i in roundi(seconds * FPS):
		await _step()


func _step() -> void:
	await fight.step()
	if not _filming:
		return
	await RenderingServer.frame_post_draw
	film.add(root.get_texture().get_image())
	var row := _seen()
	var lid := "-"
	var gap := "-"
	if not row.is_empty() and view.chests.shown(row.observed_id) != null:
		lid = "%.2f" % view.chests.raised(row.observed_id)
		var skeleton: Skeleton3D = view.player.skeleton()
		var wrist := skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone("hand_l")).origin
		gap = "%.3f" % wrist.distance_to(view.chests.shown(row.observed_id).get_node("Lid").global_transform * view.chests.EDGE)
	_log.store_line("\t".join([str(film.frames), _beat, str(view.port.snapshot.tick), str(drive.here()),
			view.player.observe().clip, lid, str(view.loot.visible), gap]))


func _still(label: String) -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("/out/%s.png" % label)
