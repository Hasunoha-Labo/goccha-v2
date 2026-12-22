extends SceneTree
## Offscreen stills of one route at four times of day, to compare the light, the sky and what can
## be told apart under them. Each time begins a new journey at the hour and gives the same input:
## the start, the far land, the things on the ground, the creature's approach and warning, the
## gate, the floor below and the way back. It uses nothing of daylight.gd, so the same script
## films a build without it. Through tools/offscreen/run.sh; options after --: hours as minutes
## past midnight, by default all four.

const Driver := preload("res://explore/tests/driver.gd")
const JourneyStart := preload("res://explore/tests/journey_start.gd")
const UNIT := float(GocchaExplore.UNITS_PER_TILE)
const HOURS := [5 * 60 + 40, 12 * 60, 17 * 60 + 40, 22 * 60]
const FRAMES := 1500

var drive: Driver
var port: RefCounted
var _hour := ""
var _folder := DirAccess.create_temp("film")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var hours := []
	for argument in OS.get_cmdline_user_args():
		if argument.is_valid_int():
			hours.append(argument.to_int())
	var failure := ""
	for at: int in (hours if not hours.is_empty() else HOURS):
		_hour = "%02d%02d" % [at / 60, at % 60]
		JourneyStart.at(_folder, at / 60, at % 60)
		var view: Node3D = load(Driver.SCENE).instantiate()
		root.add_child(view)
		view.set_process(false)
		drive = Driver.new(self, null, null, view)
		port = view.port
		failure = await _play()
		await drive.dispose()
		if failure != "":
			push_error("%s: %s" % [_hour, failure])
			quit(1)
			return
	print("GOCCHA_DAYLIGHT_FILM_OK")
	quit()


func _play() -> String:
	drive.frame()
	await _still("1_start")
	drive.hold(KEY_F, true)
	for i in 22:
		drive.frame()
	drive.hold(KEY_F, false)
	for shown: String in ["2_far", "2_far_turned"]:
		await _still(shown)
		drive.drag(MOUSE_BUTTON_RIGHT, Vector2(180.0 / Driver.DEGREES_PER_PIXEL, 0))
		drive.frame()
	drive.tap(KEY_C)
	drive.frame()
	var failure := await _things()
	if failure == "":
		failure = await _creature()
	if failure == "":
		failure = await _descent()
	return failure


func _things() -> String:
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
	return ""


func _foe() -> Dictionary:
	for row: Dictionary in port.objects.combatants:
		if row.observed_id != 0 and row.phase != "fallen":
			return row
	return {}


func _me() -> Dictionary:
	for row: Dictionary in port.objects.combatants:
		if row.observed_id == 0:
			return row
	return {}


func _apart(foe: Dictionary) -> Vector2:
	return Vector2(foe.position - _me().position) / UNIT


## The creature seen from afar, its warning held still, and what it leaves.
func _creature() -> String:
	if _foe().is_empty():
		print(_hour, ": no creature in sight")
		return ""
	await _still("3_approach")
	var warned := false
	for i in FRAMES:
		var foe := _foe()
		if foe.is_empty():
			port.set_move(Vector2.ZERO)
			for settle in 60:
				drive.frame()
			await _still("5_left_behind")
			return "" if warned else "fell without a warning"
		if not warned and foe.phase == "windup" and foe.phase_end_tick - port.snapshot.tick <= 14:
			warned = true
			drive.tap(KEY_SPACE)
			drive.frame()
			await _still("4_warning")
			drive.tap(KEY_SPACE)
		if port.query_attack(foe.observed_id) == "" and warned:
			port.set_move(Vector2.ZERO)
			drive.tap(KEY_J)
		else:
			port.set_move(_apart(foe).normalized() if _apart(foe).length() > 0.8 else Vector2.ZERO)
		drive.frame(1.0 / 60.0)
	return "the creature did not fall"


func _descent() -> String:
	var quiet := func() -> String: return ""
	var marker: Vector3 = port.landmark_point()
	if not marker.is_finite():
		return "no guide to the entrance"
	var failure := drive.walk_to(Vector2(drive.here().x, marker.z + 4.0), quiet)
	drive.tap(KEY_C)
	drive.frame()
	await _still("6_road")
	for entity: Dictionary in port.snapshot.entities:
		if failure == "" and entity.visible and entity.kind == "dungeon_entrance":
			failure = drive.walk_to(Vector2(entity.position) / UNIT, quiet)
			break
	if failure != "" or not port.stairs.available:
		return "could not reach the entrance " + failure
	drive.tap(KEY_C)
	drive.frame()
	for shown: String in ["7_gate", "8_below", "9_back"]:
		await _still(shown)
		if shown != "9_back":
			_stairs()
			drive.frame(0.0)
	return ""


func _stairs() -> void:
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.physical_keycode = KEY_PERIOD
		key.shift_pressed = true
		key.pressed = pressed
		root.push_input(key)


func _still(shot: String) -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var clock: Dictionary = port.snapshot.clock
	print("%s %s at %02d:%02d, tick %d" % [_hour, shot, clock.hour, clock.minute, port.snapshot.tick])
	if root.get_texture().get_image().save_jpg("/out/%s_%s.jpg" % [_hour, shot], 0.92) != OK:
		push_error("could not write " + shot)
