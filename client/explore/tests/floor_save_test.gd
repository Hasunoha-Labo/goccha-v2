extends "save_stage.gd"
## A view saved below ground comes back there, and the stairs still bring it along.

const PastCreature := preload("res://explore/tests/past_creature.gd")


func _cases() -> Array:
	return [_ground_below]


## From the start of a journey to the stairs down, by the road.
func _reach_the_stairs() -> String:
	var port: RefCounted = drive.view.port
	# The cemetery road towards the light, round the beetle that comes to meet the walker (#176).
	var failed := PastCreature.walk(drive, Vector2(drive.here().x, port.landmark_point().z + 4.0))
	if failed != "":
		return failed
	var gate := {}
	for i in 600:
		drive.frame(16 * TICK)
		for e: Dictionary in port.snapshot.entities:
			if e.visible and e.kind == "dungeon_entrance" and gate.is_empty():
				gate = e
				port.move_to(port.point(e.position, 0))
		if port.stairs.available:
			break
	if not port.stairs.available:
		return "never reached the stairs"
	return ""


## The saved floor is the one the saved view belongs to.
func _ground_below() -> String:
	await _open("below")
	var failure := _reach_the_stairs()
	if failure != "":
		return failure
	var port: RefCounted = drive.view.port
	drive.drag(MOUSE_BUTTON_MIDDLE, Vector2(120, 80))
	var above: Dictionary = drive.view.camera.state()
	_use_stairs()
	if port.stairs.return_at == null or not drive.view.camera.attached:
		return "the stairs did not bring the view along"
	drive.drag(MOUSE_BUTTON_MIDDLE, Vector2(-60, 45))
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-70, 0))
	drive.frame(0.0)
	var below: Dictionary = drive.view.camera.state()
	var seen := _seen()
	failure = _save()
	if failure != "":
		return failure
	_use_stairs()
	failure = await _load()
	if failure != "":
		return failure
	if drive.view.camera.state() != below or below.look == above.look or _seen() != seen:
		return "not the floor and view that were saved"
	_use_stairs()
	return "" if drive.view.camera.attached and drive.view.port.stairs.return_at == null else "the way up is lost"


func _use_stairs() -> void:
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.physical_keycode = KEY_PERIOD
		key.shift_pressed = true
		key.pressed = pressed
		root.push_input(key)
	drive.frame(0.0)
