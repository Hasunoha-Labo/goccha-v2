extends SceneTree
## Offscreen stills of the game's own dungeon fight, to judge whether the hero and the creature
## can be read past the walls in front of them. Plays the started game: wears
## the supplies, fells the first creature, takes the stairs down, meets the one below and
## pauses on its windups. Each held moment is shown from the camera's default view and turned a
## quarter at a time, with the share of each body that drawn walls hide. Nothing here places a
## body or asks for a wall to be lowered, so the same script films builds with and without it.
## Through tools/offscreen/run.sh; writes /out/*.jpg and /out/log.tsv.

const Driver := preload("res://explore/tests/driver.gd")
const CryptByStart := preload("res://explore/tests/crypt_by_start.gd")
const Cover := preload("res://explore/tests/drawn_cover.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const DrawnCave := preload("res://explore/tests/drawn_cave.gd")
const UNIT := float(GocchaExplore.UNITS_PER_TILE)
## Moments shown, and how late in the windup [ticks before the blow].
const MOMENTS := 3
const WINDUP := 14
const VIEWS := ["default", "turned_90", "turned_180", "turned_270"]
const FRAMES := 1500

var drive: Driver
var port: RefCounted
var _log: FileAccess


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_log = FileAccess.open("/out/log.tsv", FileAccess.WRITE)
	_log.store_line("shot\ttick\trange_m\thero_hidden\tfoe_hidden\tlow_walls")
	var view: Node3D = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)
	port = view.port
	var failure := await _play()
	await drive.dispose()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_FOREGROUND_FILM_OK")
	quit()


func _foe() -> Dictionary:
	var nearest := {}
	for row: Dictionary in port.objects.combatants:
		if row.observed_id != 0 and row.phase != "fallen" and (nearest.is_empty() or _apart(row).length() < _apart(nearest).length()):
			nearest = row
	return nearest


func _me() -> Dictionary:
	for row: Dictionary in port.objects.combatants:
		if row.observed_id == 0:
			return row
	return {}


func _apart(foe: Dictionary) -> Vector2:
	return Vector2(foe.position - _me().position) / UNIT


func _play() -> String:
	for key: String in ["sword", "scale_armor"]:
		for item: Dictionary in port.objects.items:
			if item.appearance == key and port.query_pick_up(item.observed_id) == "":
				port.pick_up(item.observed_id)
				drive.frame()
				break
		for item: Dictionary in port.objects.bag.items:
			if item.appearance == key:
				port.bag_action(item.observed_id, BagContract.EQUIP)
				drive.frame()
				break
	var failure := _fell()
	if failure == "":
		failure = _descend()
	if failure == "":
		failure = _meet()
	for moment in MOMENTS:
		if failure == "":
			failure = await _moment(moment)
	return failure


## Walks up and strikes until the nearest creature is down.
func _fell() -> String:
	for i in FRAMES:
		var foe := _foe()
		if foe.is_empty():
			port.set_move(Vector2.ZERO)
			return ""
		if port.query_attack(foe.observed_id) == "":
			port.set_move(Vector2.ZERO)
			drive.tap(KEY_J)
		else:
			port.set_move(_apart(foe).normalized() if _apart(foe).length() > 0.8 else Vector2.ZERO)
		drive.frame(1.0 / 60.0)
	return "the first creature did not fall"


func _descend() -> String:
	var quiet := func() -> String: return ""
	var marker: Vector3 = port.landmark_point()
	if not marker.is_finite():
		return "no guide to the entrance"
	var failure := drive.walk_to(Vector2(drive.here().x, marker.z + 4.0), quiet)
	var gate := Driver.nearest_gate(port)
	if failure == "" and not gate.is_empty():
		failure = drive.walk_to(Vector2(gate.position) / UNIT, quiet)
	if failure != "" or not port.stairs.available:
		return "could not reach the entrance " + failure
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.physical_keycode = KEY_PERIOD
		key.shift_pressed = true
		key.pressed = pressed
		root.push_input(key)
	drive.tap(KEY_C)
	drive.frame()
	return "" if port.stairs.return_at != null else "the stairs did not lead down"


func _meet() -> String:
	var step := drive.frame.bind(1.0 / 60.0)
	var failure := CryptByStart.go(port, CryptByStart.DOWN[0], step)
	if failure != "":
		return failure
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.physical_keycode = KEY_PERIOD
		key.shift_pressed = true
		key.pressed = pressed
		root.push_input(key)
	drive.frame()
	failure = CryptByStart.go(port, CryptByStart.BATS, step)
	return "nothing met below" if failure == "" and _foe().is_empty() else failure


## Waits for the next windup and shows it late in its course, held still.
func _moment(index: int) -> String:
	var since: int = port.snapshot.tick
	for i in FRAMES:
		var foe := _foe()
		if foe.is_empty() or _me().phase == "fallen":
			return "the fight ended before moment %d" % index
		if foe.phase == "windup" and foe.phase_start_tick > since and foe.phase_end_tick - port.snapshot.tick <= WINDUP:
			port.set_move(Vector2.ZERO)
			drive.tap(KEY_SPACE)
			drive.tap(KEY_C)
			for shown: String in VIEWS:
				# Long enough for any change of view to settle; the world is held.
				for settle in 12:
					drive.frame()
				await _shoot("%d_%s" % [index, shown], foe)
				drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-90.0 / Driver.DEGREES_PER_PIXEL, 0.0))
			drive.tap(KEY_C)
			drive.tap(KEY_SPACE)
			drive.frame()
			return ""
		port.set_move(_apart(foe).normalized() if _apart(foe).length() > 1.6 else Vector2.ZERO)
		drive.frame(1.0 / 60.0)
	return "no windup came"


func _shoot(shot: String, foe: Dictionary) -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	if root.get_texture().get_image().save_jpg("/out/%s.jpg" % shot, 0.92) != OK:
		push_error("could not write " + shot)
	var view := drive.view
	var walls := DrawnCave.joined(DrawnCave.faces(view))
	var shares := []
	for body: PackedVector3Array in [Cover.figure(view.player.position),
			Cover.drawn(view.combat.creatures[foe.observed_id], Probe.triangles(view.combat.creatures[foe.observed_id].skeleton))]:
		shares.append("%.2f" % Cover.hidden(body, walls, view.camera).share)
	var line := "\t".join([shot, port.snapshot.tick, "%.2f" % _apart(foe).length()] + shares
			+ [DrawnCave.low_cells(view)])
	print(line)
	_log.store_line(line)
