extends "save_stage.gd"
## The view a journey is saved with: back as it was, refused when damaged, and
## v1's quarter view for a journey that has none.
const FreeCamera := preload("res://explore/free_camera.gd")
const Stream := preload("res://explore/tests/terrain_stream_test.gd")


func _cases() -> Array:
	return [_modes, _refused, _fresh, _back_from_afar]


## Following and free, at the ends of the tilt and the zoom, walking and paused. Nothing of the
## hand that set the view comes back: no drag, aim or blow.
func _modes() -> String:
	await _open("modes")
	for free: bool in [false, true]:
		for ends: Array in [[2000.0, MOUSE_BUTTON_WHEEL_UP], [-2000.0, MOUSE_BUTTON_WHEEL_DOWN]]:
			drive.drag(MOUSE_BUTTON_RIGHT, Vector2(33, ends[0]))
			for i in 20:
				drive.wheel(ends[1])
			if free:
				drive.hold(KEY_W, true)
				_play(7)
				drive.hold(KEY_W, false)
				drive.drag(MOUSE_BUTTON_MIDDLE, Vector2(40, -25))
			drive.tap(KEY_SPACE)
			drive.frame(0.0)
			var port: RefCounted = drive.view.port
			var camera: Camera3D = drive.view.camera
			if camera.attached == free:
				return "the view is not %s" % ("free" if free else "following")
			var paused: bool = port.paused
			var seen := camera.global_transform
			var state: Dictionary = camera.state()
			var failure := _save()
			if failure != "":
				return "%s: %s" % [state, failure]
			camera.reset()
			drive.view._attack_target = 1
			_play(2)
			camera._orbiting = true
			failure = await _load()
			if failure != "":
				return failure
			camera = drive.view.camera
			if camera.state() != state or camera.global_transform != seen or drive.view.port.paused != paused:
				return "another view: %s, not %s" % [camera.state(), state]
			if camera._orbiting or camera._panning or drive.view._attack_target != 0:
				return "a drag or a blow came back"
			# A view that was let go stays where it was put.
			drive.frame(TICK)
			if free and camera.look != state.look:
				return "the free view moved"
	return ""


## A view no control reaches is a damaged record: nothing of the journey under way changes, and
## neither does the file.
func _refused() -> String:
	await _open("refused")
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(50, 10))
	_play(3)
	var port: RefCounted = drive.view.port
	var slot := current_scene.get_node("JourneySave")
	var good: Dictionary = drive.view.view_state()
	for change: Array in [["pitch", 7.9], ["pitch", 80.1], ["distance", 5.9], ["distance", 40.1]]:
		var view := good.duplicate(true)
		view.camera[change[0]] = change[1]
		if port.save_journey(slot.path, view) != "":
			return "could not write the damaged record"
		var bytes := FileAccess.get_file_as_bytes(slot.path)
		var scene := current_scene
		var before := [_seen(), drive.view.camera.state()]
		drive.tap(KEY_F9)
		drive.tap(KEY_F9)
		if current_scene != scene or [_seen(), drive.view.camera.state()] != before or not slot.notice.text.contains("壊れ"):
			return "%s was taken: %s" % [change, slot.notice.text]
		if FileAccess.get_file_as_bytes(slot.path) != bytes:
			return "the refused record changed"
	# What no file may say is not written either, and the record there stays.
	var kept := FileAccess.get_file_as_bytes(slot.path)
	for change: Array in [["yaw", NAN], ["pitch", INF], ["distance", -1.0], ["look", Vector3(0, INF, 0)]]:
		var view := good.duplicate(true)
		view.camera[change[0]] = change[1]
		if port.save_journey(slot.path, view) != "save_failed" or FileAccess.get_file_as_bytes(slot.path) != kept:
			return "%s was written" % [change]
	return _save()


## A new game after all that starts as it always did. So does a record without a screen.
func _fresh() -> String:
	await _open("fresh")
	var quarter := {"yaw": FreeCamera.QUARTER_YAW, "pitch": FreeCamera.QUARTER_PITCH, "distance": FreeCamera.QUARTER_DISTANCE, "look": null}
	if drive.view.camera.state() != quarter:
		return "a new game starts at %s" % drive.view.camera.state()
	var slot := current_scene.get_node("JourneySave")
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(50, 10))
	if drive.view.port.save_journey(slot.path) != "":
		return "could not save without a screen"
	var failure := await _load()
	if failure != "":
		return failure
	return "" if drive.view.camera.state() == quarter else "an unrecorded view is %s" % drive.view.camera.state()


## Gone on with while the view is far from the player, then sent back to them at once: the first
## picture of the player has ground all over, as the first picture of the journey does.
func _back_from_afar() -> String:
	await _open("afar")
	for by: Vector3 in [Vector3(128, 0, 0), Vector3(0, 0, 128), Vector3(-400, 0, 300)]:
		var view: Dictionary = drive.view.view_state()
		view.camera.look = drive.view.player.position + by
		var slot := current_scene.get_node("JourneySave")
		if drive.view.port.save_journey(slot.path, view) != "":
			return "could not save a view %s away" % by
		var failure := await _load()
		if failure != "":
			return failure
		for step: String in ["gone on", "back"]:
			if step == "back":
				drive.tap(KEY_C)
			drive.frame()
			if drive.view.camera.attached != (step == "back"):
				return "the view is not where it should be when %s" % step
			failure = Stream.bare_on_screen(drive.view.camera, drive.view.terrain)
			if failure != "":
				return "%s, %s from %s" % [failure, step, by]
	return ""
