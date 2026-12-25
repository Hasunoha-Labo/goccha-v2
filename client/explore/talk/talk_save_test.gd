extends "res://explore/tests/save_stage.gd"
## A journey saved with F5 in the middle of a talk and loaded with F9, through the real record: the
## world and the view come back as they were before the talk, and nothing of the talk does. The person
## and the words are stand-ins; the rest is the game's own start.

const Spoken := preload("res://explore/talk/spoken_world.gd")
const Orders := preload("res://explore/world_orders.gd")
const Pointer := preload("res://explore/world_pointer.gd")
const SAYS := [[{"text": "（試しの言葉）", "strong": false}], [{"text": "（二つめ）", "strong": false}]]
const REPLIES := [{"id": 1, "label": "（終える）", "refusal": "", "then": "end"}]


func _cases() -> Array:
	return [_in_a_talk, _a_key_of_the_talk_takes_the_question_back]


## On the way over the shoulder, with the words half told, with the view turned and with the replies up.
func _in_a_talk() -> String:
	for after: float in [0.2, 1.2, 4.0]:
		await _open("talk_%d" % int(after * 10))
		drive.drag(MOUSE_BUTTON_RIGHT, Vector2(33, 12))
		_play(3)
		var camera: Camera3D = drive.view.camera
		var before: Dictionary = camera.state()
		var port: RefCounted = drive.view.port
		var spoken := _begin()
		_play(roundi(after / TICK))
		if not drive.view.talk.active():
			return "no talk after %.1f s" % after
		if after > 1.0:
			drive.drag(MOUSE_BUTTON_RIGHT, Vector2(80, 0))
			_play(1)
		var saved: Array = [port.snapshot, spoken.world.object_snapshot()]
		var failure := _save()
		if failure != "":
			return "%.1f s into a talk: %s" % [after, failure]
		if not drive.view.talk.active():
			return "the save ended the talk"
		failure = await _load()
		if failure != "":
			return failure
		var view: Node3D = drive.view
		if view.talk.active() or view.camera.shot != null or not view.pickup.get_parent().visible or view.talk.band.visible:
			return "something of the talk came back %.1f s into it" % after
		if view.camera.state() != before or view.camera.fov != 26.0:
			return "%.1f s into a talk: the view is %s, it was %s" % [after, view.camera.state(), before]
		if [view.port.snapshot, view.port.objects] != saved:
			return "the world is not as it was saved:\n%s\n%s" % [saved, [view.port.snapshot, view.port.objects]]
	return ""


func _begin() -> Spoken:
	var port: RefCounted = drive.view.port
	var spoken := Spoken.new(port._world)
	port._world = spoken
	var id := spoken.put("（試しの人）", Vector2(port.snapshot.player.position) / Spoken.UNIT + Vector2(0.9, 0.3), "", SAYS, REPLIES)
	_play(2)
	drive.view.orders.give(Orders.TALK, {"kind": Pointer.PERSON, "id": id})
	return spoken


## F9 asks before it loads, and any other key takes the question back, also one that the talk takes.
func _a_key_of_the_talk_takes_the_question_back() -> String:
	await _open("question")
	_play(2)
	var failure := _save()
	if failure != "":
		return failure
	_begin()
	_play(5)
	var old := current_scene
	for key: Key in [KEY_ENTER, KEY_DOWN, KEY_X]:
		drive.tap(KEY_F9)
		if old.get_node("JourneySave").notice.text == "":
			return "F9 asks nothing in a talk"
		drive.tap(key)
		if not drive.view.talk.active():
			return "%s ended the talk" % OS.get_keycode_string(key)
		if old.get_node("JourneySave")._pending != "":
			return "%s leaves the question open" % OS.get_keycode_string(key)
		drive.tap(KEY_F9)
		await process_frame
		await process_frame
		if current_scene != old:
			return "F9, %s, F9 loads" % OS.get_keycode_string(key)
		drive.tap(key)
	return ""
