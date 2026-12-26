extends "res://explore/tests/world_target_test.gd"
## A talk on the scripted world, by mouse and keys alone: how it begins, what is said and answered,
## what ends it, and that nothing of it is left afterwards. The words are stand-ins; the game has
## none yet.

const Bubbles := preload("res://explore/talk/bubbles.gd")
const TalkScreen := preload("res://explore/talk/screen.gd")
const Shot := preload("res://explore/talk/shot.gd")
const FreeCamera := preload("res://explore/free_camera.gd")

const AT := Vector2(17.4, 20.0)
const FAR := Vector2(20.4, 18.4)
const SPEAKER := 31
const OTHER := 32
const SAYS := [[{"text": "（試しの言葉）これを", "strong": false}, {"text": "東", "strong": true}, {"text": "へ", "strong": false}],
	[{"text": "（二つめ）どうする？", "strong": false}]]
const REPLIES := [{"id": 1, "label": "（続ける）", "refusal": "", "then": "talk"},
	{"id": 2, "label": "（できない）", "refusal": "no", "then": "end"},
	{"id": 3, "label": "（中を見る）", "refusal": "", "then": "loot"},
	{"id": 4, "label": "（終える）", "refusal": "", "then": "end"}]


class Speaking extends Field:
	## By id: what they call.
	var calls := {}
	## The talks name also whom the traveller does not see, which breaks the contract.
	var leaks := false
	var says := SAYS
	var replies := REPLIES
	## Extra public fields of the hero's own row.
	var phase := "idle"

	func object_snapshot() -> Dictionary:
		var objects := super()
		objects.combatants[0].phase = "fallen" if hp == 0 else phase
		objects.talks = calls.keys().filter(func(id: int) -> bool: return people.has(id) and (leaks or not unseen_people.has(id))) \
				.map(func(id: int) -> Dictionary: return {"observed_id": id, "call": calls[id]})
		return objects

	func query_talk(id: Variant) -> Dictionary:
		var reason := "unavailable"
		if hp == 0:
			reason = "fallen"
		elif calls.has(id) and people.has(id) and not unseen_people.has(id):
			reason = "" if _distance(people[id]) <= 1.5 else "out_of_reach"
		return {"reason": reason, "says": says if reason == "" else [], "replies": replies if reason == "" else []}

	func talk_action(id: Variant, reply: Variant) -> String:
		log.append(["talk_action", id, reply])
		return ""

	func money() -> Variant:
		return null


func _cases() -> Array:
	return [_whoever_calls_is_heard, _a_talk_from_first_to_last, _what_ends_a_talk, _keys_and_pointer_are_the_talks,
			_the_view_comes_back, _the_view_fits_what_changes, _a_wall_behind_is_gone_round, _the_free_side_is_found, _what_hides_the_other_gives_way, _the_eye_stands_in_nothing, _a_blow_shows_the_bars_at_once, _the_two_turn_and_let_go,
			_who_can_be_talked_to]


func _set_up(more := func() -> void: pass, cells := {}) -> void:
	await _open(func() -> void:
		if not cells.is_empty():
			field.truth.merge(cells, true)
		var plain := field
		field = Speaking.new(plain.truth, START)
		field.people = {SPEAKER: AT}
		field.calls = {SPEAKER: "（呼ぶ声）"}
		more.call())


func _talk() -> TalkScreen:
	return drive.view.talk


func _begin(id := SPEAKER) -> String:
	_click_on(MOUSE_BUTTON_LEFT, _pixel(field.people[id], Pointer.PERSON, id))
	if not _until(func() -> bool: return _talk().active()):
		return "no talk began: %s" % [field.log]
	return ""


## With what a keyboard sends of a key, both of which the actions go by.
func _tap(code: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = code
		event.keycode = code
		event.pressed = pressed
		root.push_input(event)


func _frames(seconds: float) -> void:
	for i in ceili(seconds / Driver.DT):
		drive.frame()


func _hud() -> Control:
	return drive.view.pickup.get_parent()


## Calls stand by whom is seen and calls, never by anybody else; none while a talk goes on, and the one
## that was answered is not repeated until it changes.
func _whoever_calls_is_heard() -> String:
	await _set_up(func() -> void:
		field.people[OTHER] = Vector2(14.6, 19.4)
		field.calls[OTHER] = "")
	_frames(0.5)
	var bubbles := _talk().bubbles
	if bubbles.places().keys() != [SPEAKER]:
		return "calls of %s are shown, only %d calls" % [bubbles.places().keys(), SPEAKER]
	field.calls[OTHER] = "（もう一人）"
	_frames(0.5)
	if bubbles.places().size() != 2:
		return "two call and %s are shown" % [bubbles.places()]
	field.unseen_people[OTHER] = true
	field.leaks = true
	drive.frame()
	if bubbles.places().has(OTHER):
		return "somebody out of sight calls"
	if _talk().talk.rows(drive.view.port).size() != 1:
		return "a row for somebody out of sight is taken"
	field.leaks = false
	field.unseen_people.clear()
	_frames(0.5)
	var failure := _begin()
	if failure != "":
		return failure
	_frames(0.2)
	if not bubbles.places().is_empty():
		return "0.2 s into the talk there are calls: %s" % [bubbles.places()]
	_tap(KEY_ESCAPE)
	_frames(1.5)
	if bubbles.places().keys() != [OTHER]:
		return "after the talk there are calls of %s, active %s, %s, camera %s" % [bubbles.places().keys(), _talk().active(), bubbles._callers, drive.view.camera.state()]
	field.calls[SPEAKER] = "（新しい声）"
	_frames(0.5)
	return _calls_leave_the_compass_free() if bubbles.places().has(SPEAKER) else "a new call is not shown"


## Whoever calls from under the compass, or from beside it.
func _calls_leave_the_compass_free() -> String:
	var view := drive.view
	var area: Rect2 = view.compass.get_global_rect()
	var looked: Vector3 = view.camera.look
	var shown := 0
	view.camera.attached = false
	for i in 80:
		view.camera.look = looked
		view.camera.follow(looked, 0.0)
		var wanted := area.grow(40.0).position + Vector2(i % 10, i / 10) / Vector2(9, 7) * area.grow(40.0).size
		var body: Node3D = view.objects.shown(SPEAKER)
		var now: Vector2 = view.camera.unproject_position(body.position)
		var metre: float = view.camera.unproject_position(body.position + view.camera.global_basis.x).x - now.x
		var across := (now - wanted) / metre / Vector2(1.0, view.camera.global_basis.z.y)
		var by: Vector2 = view.camera.ground_direction(across.normalized()) * across.length()
		view.camera.look = looked + Vector3(by.x, 0.0, by.y)
		drive.frame()
		var bubbles: Bubbles = _talk().bubbles
		for id: int in bubbles.places():
			shown += 1
			# Its tail goes to whoever speaks, wherever they stand.
			var lies := Bubbles.body(bubbles._shown[id], bubbles._shown[id].place)
			for room: Rect2 in view.compass.rooms():
				if lies.intersects(room):
					return "with the caller near %s the call at %s covers the clock or the compass at %s" % [wanted, lies, room]
	return "" if shown > 30 else "only %d calls were shown near the compass" % shown


func _a_talk_from_first_to_last() -> String:
	await _set_up()
	field.people[SPEAKER] = FAR
	drive.frame()
	var failure := _begin()
	if failure != "":
		return failure
	if field._distance(FAR) > 1.5:
		return "the talk began %.1f tiles off" % field._distance(FAR)
	var talk := _talk().talk
	_frames(0.6)
	if talk.letters() != 0:
		return "%d letters are told before the view has come" % talk.letters()
	_frames(0.5)
	if talk.letters() < 4 or talk.is_whole():
		return "after 1.1 s %d letters are told" % talk.letters()
	_tap(KEY_ENTER)
	if not talk.is_whole() or talk.page != 0:
		return "Enter does not tell the rest of the page"
	_frames(1.0)
	if talk.can_answer():
		return "an answer can be given before the last page"
	_tap(KEY_SPACE)
	drive.frame()
	if talk.page != 1 or drive.view.port.paused:
		return "Space does not turn the page: page %d, paused %s" % [talk.page, drive.view.port.paused]
	_frames(2.0)
	if not talk.can_answer() or talk.chosen != 0:
		return "the replies do not come: chosen %d" % talk.chosen
	# Past the one that cannot be given, and round.
	var took: Array[int] = []
	for i in 3:
		_tap(KEY_DOWN)
		took.append(talk.chosen)
	if took != [2, 3, 0]:
		return "the down key chooses %s" % [took]
	var refused: Rect2 = _talk().band.plan().replies[1]
	drive.click(MOUSE_BUTTON_LEFT, refused.get_center())
	if not _sent("talk_action").is_empty():
		return "a reply that cannot be given was given"
	_tap(KEY_ENTER)
	drive.frame()
	if _sent("talk_action") != [["talk_action", SPEAKER, 1]] or talk.page != 0 or not talk.active():
		return "the first reply does not lead on: %s, page %d" % [field.log, talk.page]
	for i in 3:
		_tap(KEY_ENTER)
		drive.frame()
	_frames(0.6)
	drive.click(MOUSE_BUTTON_LEFT, _talk().band.plan().replies[2].get_center())
	drive.frame()
	if talk.active() or _sent("talk_action").back() != ["talk_action", SPEAKER, 3]:
		return "a click on the reply does not give it: %s" % [field.log]
	return "" if _sent("move_to").size() == 1 else "the talk sent the character elsewhere: %s" % [field.log]


## Whatever ends it, the bars and the view are back a second later and the world hears the keys again.
func _what_ends_a_talk() -> String:
	var ends := {
		"Esc": func() -> void: _tap(KEY_ESCAPE),
		"they walk off": func() -> void: field.people[SPEAKER] = AT + Vector2(2.5, 0),
		"out of sight": func() -> void: field.unseen_people[SPEAKER] = true,
		"no more to say": func() -> void: field.calls.clear(),
		"a wound": func() -> void: field.hp -= 1,
		"the fall": func() -> void: field.hp = 0,
	}
	for by: String in ends:
		for after: float in [0.0, 0.3, 2.0]:
			await _set_up()
			var rest: Dictionary = drive.view.camera.state()
			var failure := _begin()
			if failure != "":
				return "%s: %s" % [by, failure]
			_frames(after)
			ends[by].call()
			drive.frame()
			if _talk().active():
				return "%s after %.1f s does not end the talk" % [by, after]
			_frames(1.0)
			if drive.view.camera.state() != rest or drive.view.camera.shot != null or drive.view.camera.fov != 26.0:
				return "%s after %.1f s: the view is %s, not %s" % [by, after, drive.view.camera.state(), rest]
			if not _hud().visible or _hud().modulate.a != 1.0 or _talk().band.visible:
				return "%s after %.1f s: bars %s, band %s" % [by, after, _hud().modulate.a, _talk().band.visible]
			if by == "Esc":
				drive.hold(KEY_UP, true)
				drive.frame()
				drive.hold(KEY_UP, false)
				if _sent("set_move").is_empty():
					return "after the talk the keys do not move the character"
	return ""


## No key and no press of the talk reaches the world or a window. The wheel, the drags and the keys of
## the view reach the camera.
func _keys_and_pointer_are_the_talks() -> String:
	await _set_up()
	field.things = {SWORD: _thing("剣", START + Vector2(0.3, 0.2), "iron_sword")}
	drive.frame()
	var failure := _begin()
	if failure != "":
		return failure
	_frames(1.0)
	if drive.view.objects.shown(SWORD).get_node("Body/Ring").visible:
		return "what the hand would take is still marked"
	field.log.clear()
	var camera: FreeCamera = drive.view.camera
	for key: Key in [KEY_TAB, KEY_G, KEY_J, KEY_X, KEY_P, KEY_1, KEY_UP, KEY_RIGHT, KEY_HOME]:
		drive.hold(key, true)
		_tap(key)
		drive.frame()
		drive.hold(key, false)
		if not _talk().active() or not field.log.is_empty() or drive.view.port.paused or drive.view.pickup.is_bag_open():
			return "the key %s reaches past the talk: %s" % [OS.get_keycode_string(key), field.log]
	drive.click(MOUSE_BUTTON_RIGHT, _pixel(AT, Pointer.PERSON, SPEAKER))
	if drive.view.menu.is_open():
		return "the world's menu opens in a talk"
	_frames(1.0)
	var was := [camera.yaw, camera.distance]
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(100, 0))
	drive.wheel(MOUSE_BUTTON_WHEEL_DOWN)
	_frames(1.0)
	if not is_equal_approx(absf(camera.yaw - was[0]), 100 * Driver.DEGREES_PER_PIXEL) or camera.distance <= was[1]:
		return "the drag and the wheel leave the view at %s, it was %s" % [[camera.yaw, camera.distance], was]
	for i in 20:
		drive.wheel(MOUSE_BUTTON_WHEEL_UP)
	return "" if is_equal_approx(camera.distance, Shot.NEAREST) else "the wheel brings the view to %.2f" % camera.distance


## From many views and places round each other: the view stands over the traveller's shoulder with both
## heads whole above the band, a record meanwhile keeps the view from before, and that comes back,
## whether it travelled with them or not.
func _the_view_comes_back() -> String:
	var dice := RandomNumberGenerator.new()
	dice.seed = 7
	await _set_up(func() -> void: field.truth[Vector2i(13, 20)].feature = "")
	for i in 24:
		field.people[SPEAKER] = START + Vector2.from_angle(dice.randf() * TAU) * dice.randf_range(0.75, 1.4)
		var before := {"yaw": dice.randf_range(-400, 400), "pitch": dice.randf_range(25, 80), "distance": dice.randf_range(6, 25),
				"look": null if i % 2 else Vector3(START.x, 0.3, START.y) + Vector3(dice.randf_range(-1, 1), 0, 0.5)}
		var camera: FreeCamera = drive.view.camera
		camera.restore(before)
		drive.frame()
		var turned := camera.yaw
		drive.view.orders.give("talk", {"kind": Pointer.PERSON, "id": SPEAKER})
		if not _talk().active():
			return "round %d: no talk" % i
		for k in 40:
			drive.frame()
			if k % 10 == 0 and (camera.state() != before or not FreeCamera.reaches(camera.state())):
				return "round %d: a record in the talk keeps the view %s, it was %s" % [i, camera.state(), before]
		# The other shoulder would be as far to the other side of the line between the two.
		var line: Vector2 = START - field.people[SPEAKER]
		var past := 2.0 * rad_to_deg(atan2(line.x, line.y)) - camera.yaw
		if absf(camera.yaw - turned) > absf(wrapf(past - turned, -180.0, 180.0)) + 0.1:
			return "round %d: the view turns by %.0f degrees, the other way it is %.0f" % [i, camera.yaw - turned, wrapf(past - turned, -180.0, 180.0)]
		var clear: Rect2 = _talk().band.plan().clear
		var other: Node3D = drive.view.objects.shown(SPEAKER)
		for body: Node3D in [drive.view.player, other]:
			var at := camera.unproject_position(TalkScreen.head_of(body))
			if camera.is_position_behind(TalkScreen.head_of(body)) or not clear.has_point(at):
				return "round %d: a head is at %s, clear is %s" % [i, at, clear]
		var hero: Vector3 = drive.view.player.position
		if camera.position.distance_to(hero) >= camera.position.distance_to(other.position):
			return "round %d: the view stands behind the other" % i
		if _hud().visible:
			return "round %d: the bars show in the talk" % i
		_tap(KEY_ESCAPE)
		_frames(1.0)
		if camera.state() != before or camera.shot != null:
			return "round %d: the view is %s, it was %s" % [i, camera.state(), before]
	return ""


## The window becomes another, at once or drawn along, and later answers bring more or fewer replies,
## also while the view is still on its way: both heads are in the room left over soon after. What the
## hand made of the view stays, and the view from before comes back.
func _the_view_fits_what_changes() -> String:
	var dice := RandomNumberGenerator.new()
	dice.seed = 5
	var moved := 0
	for i in 16:
		root.size = Driver.game_window()
		await _set_up(func() -> void: field.truth[Vector2i(13, 20)].feature = "")
		field.people[SPEAKER] = START + Vector2.from_angle(dice.randf() * TAU) * dice.randf_range(0.75, 1.4)
		drive.frame()
		var camera: FreeCamera = drive.view.camera
		var before := camera.state()
		drive.view.orders.give("talk", {"kind": Pointer.PERSON, "id": SPEAKER})
		_frames(dice.randf_range(0.05, 0.6) if i % 2 else 1.2)
		var turned := 0.0
		if i % 4 == 0:
			turned = 90.0 * Driver.DEGREES_PER_PIXEL
			drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-90, 0))
			_frames(0.1)
		var yaw := camera.yaw
		for change in 4:
			var far := camera.distance
			if dice.randi() % 3 == 0:
				var count := dice.randi_range(1, 6)
				field.replies = range(count).map(func(k: int) -> Dictionary: return {"id": k + 1, "label": "（返事 %d）" % k, "refusal": "", "then": "talk"})
				while not _talk().talk.can_answer():
					_tap(KEY_ENTER)
					drive.frame()
				_tap(KEY_ENTER)
				drive.frame()
				if _talk().band.plan().replies.size() != count:
					return "round %d: %d replies stand for %d" % [i, _talk().band.plan().replies.size(), count]
			else:
				var goal := Vector2i(dice.randi_range(560, 1800), dice.randi_range(700, 1100))
				var from := root.size
				for step in 8 if change % 2 else 1:
					root.size = Vector2i(Vector2(from).lerp(goal, (step + 1) / (8.0 if change % 2 else 1.0)))
					drive.frame()
			# The talk may also end while the view still adapts.
			if change == 3 and i % 3 == 0:
				break
			_frames(1.5)
			moved += int(absf(camera.distance - far) > 0.02)
			var clear: Rect2 = _talk().band.plan().clear
			var room := root.get_visible_rect().size
			var heads: Array[Vector3] = [TalkScreen.head_of(drive.view.player), TalkScreen.head_of(drive.view.objects.shown(SPEAKER))]
			# As if the talk had begun in this room, to within a step of the search for the distance.
			var right := [Shot.distance(camera.yaw, camera.pitch, camera.look, heads, clear, room), Shot.dip(clear, room)]
			if turned == 0.0 and (absf(log(camera.distance / right[0])) > 1.5 * log(Shot.FARTHER) or absf(_talk().shot._dip - right[1]) > 0.05):
				return "round %d, change %d: distance and dip are %s, not %s" % [i, change, [camera.distance, _talk().shot._dip], right]
			for head in heads:
				var at := Shot.on_screen(camera.global_transform, head, camera.fov, room)
				if turned == 0.0 and not clear.grow(3.0).encloses(at):
					return "round %d, change %d: a head is at %s, clear is %s on %s" % [i, change, at, clear, root.size]
		if i % 2 == 0 and not is_equal_approx(camera.yaw, yaw):
			return "round %d: the view turned to %.1f from where it was put, %.1f" % [i, camera.yaw, yaw]
		_tap(KEY_ESCAPE)
		_frames(1.0)
		if camera.state() != before:
			return "round %d: the view is %s, it was %s" % [i, camera.state(), before]
	root.size = Driver.game_window()
	return "" if moved > 12 else "only %d changes asked for another distance" % moved


## A house of the towns whose wall begins with `cell` and which lies beyond it, `beyond`-wards.
func _wall(cell: Vector2i, beyond: Vector2i) -> void:
	var house: Dictionary = Field.houses("house")[1]
	var size := Vector2i(house.storeys[0].rows[0].length(), house.storeys[0].rows.size())
	var back := Vector2i(int(beyond.x < 0), int(beyond.y < 0)) * (size - Vector2i.ONE)
	field.build(house, cell - back - Vector2i(absi(beyond.y), absi(beyond.x)) * (size / 2))


## With a house at the traveller's back or the other's, whichever way they stand, nothing is before the
## two from head to foot, nor before their sides.
func _a_wall_behind_is_gone_round() -> String:
	for way: Vector2 in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
		for behind: float in [1.0, -2.0]:
			await _set_up(func() -> void:
				field.truth[Vector2i(13, 20)].feature = ""
				_wall(Vector2i((START + way * behind).floor()), Vector2i(way * signf(behind))))
			_stand_and_talk(START - way * 0.9)
			var hides := _before_the_two(drive.view.camera.global_position)
			if hides != "":
				return "a house at %s: %s" % [way * behind, hides]
	return ""


## Among towers or trees, however the two stand: where a level view from farther round shows both from
## side to side, the talk's view does so too, and from no higher up.
func _the_free_side_is_found() -> String:
	var dice := RandomNumberGenerator.new()
	var free := 0
	for i in 24:
		dice.seed = i + 1
		var cells := ScriptedWorld.meadow(Vector2i(34, 34))
		for k in 5:
			var aside := Vector2i(dice.randi_range(-2, 2), dice.randi_range(-2, 2))
			if aside != Vector2i.ZERO:
				cells[Vector2i(START.floor()) + aside].feature = ["landmark", "tree"][i % 2]
		var way := Vector2.from_angle(dice.randf() * TAU) * dice.randf_range(0.7, 1.4)
		cells[Vector2i((START + way).floor())].feature = ""
		await _set_up(func() -> void: field.truth[Vector2i(13, 20)].feature = "", cells)
		_stand_and_talk(START + way)
		var camera: FreeCamera = drive.view.camera
		var heads: Array[Vector3] = []
		for body: Node3D in _the_two():
			heads.append(TalkScreen.head_of(body))
		var open := false
		for wide: float in [50.0, 66.0, -50.0, -66.0]:
			var view := Shot.View.new()
			view.yaw = rad_to_deg(atan2(-way.x, -way.y)) + wide
			view.pitch = Shot.TILT
			view.look = camera.look
			view.far = log(Shot.distance(view.yaw, view.pitch, view.look, heads, _talk()._framed[0], _talk()._framed[1]))
			var eye := Shot.eye_of(view)
			open = open or _talk()._is_free(eye) and _before_the_two(eye) == ""
		if not open:
			continue
		free += 1
		var hides := _before_the_two(camera.global_position)
		if hides != "" or camera.pitch > Shot.TILT + 0.01:
			return "round %d: a level view is free, but this one looks %.0f down; %s" % [i, camera.pitch, hides]
	return "" if free > 12 else "only %d rounds had a free side" % free


func _stand_and_talk(at: Vector2) -> void:
	field.people[SPEAKER] = at
	drive.frame()
	drive.view.orders.give("talk", {"kind": Pointer.PERSON, "id": SPEAKER})
	_frames(1.0)


func _the_two() -> Array[Node3D]:
	return [drive.view.player, drive.view.objects.shown(SPEAKER)]


## What stands before the two from head to foot or before their sides, seen from `eye`; "" for nothing.
func _before_the_two(eye: Vector3) -> String:
	for body in _the_two():
		var across := eye.direction_to(body.position).cross(Vector3.UP).normalized()
		for middle: Vector3 in [TalkScreen.head_of(body), body.position + Vector3.UP * 0.15]:
			for side: float in [0.0, 0.3, -0.3]:
				var met: Dictionary = drive.view.pointer.land_between(eye, middle + across * side)
				if not met.is_empty():
					return "something in %s is before %s, seen from %s" % [met.cell, middle + across * side, eye]
	return ""


## A tree or a house before the other alone, after the player turned the view to there: it is seen
## through as it is before the traveller, and whole again once the view has left.
func _what_hides_the_other_gives_way() -> String:
	for kind: String in ["tree", "house"]:
		var beside := START.floor() + Vector2(1.5, 0.5)
		var cell := Vector2i(beside) + Vector2i.DOWN
		await _set_up(func() -> void:
			field.truth[Vector2i(13, 20)].feature = ""
			if kind == "house":
				_wall(cell, Vector2i.DOWN)
			else:
				field.truth[cell].feature = kind)
		field.people[SPEAKER] = beside
		_frames(0.5)
		drive.view.orders.give("talk", {"kind": Pointer.PERSON, "id": SPEAKER})
		_frames(1.5)
		# A house goes by the first of its cells.
		var place := cell if kind == "tree" else drive.view.houses.standing(cell).cell as Vector2i
		var thin := "Thin_%d_%d" % [place.x, place.y]
		var seen := {}
		for yaw: float in [0.0, 180.0]:
			drive.view.camera.yaw = yaw
			_frames(2.0)
			seen[yaw] = not drive.view.find_children(thin, "", true, false).is_empty()
		if not _talk().active() or seen != {0.0: true, 180.0: false}:
			return "a %s before the other is seen through: %s" % [kind, seen]
	return ""


## Beside a house, between towers, trees, rock and mounds: wherever the player turns the view, the eye is in none of it.
func _the_eye_stands_in_nothing() -> String:
	var dice := RandomNumberGenerator.new()
	dice.seed = 11
	var checked := 0
	var narrow := 0
	for i in 8:
		var cells := ScriptedWorld.meadow(Vector2i(34, 34))
		for k in 12:
			var cell := Vector2i(START.floor()) + Vector2i(dice.randi_range(-4, 4), dice.randi_range(-4, 4))
			if Vector2(cell - Vector2i(START.floor())).length() < 1.9:
				continue
			match dice.randi() % 4:
				0: cells[cell].feature = "landmark"
				1: cells[cell].feature = "tree"
				2: cells[cell].ground = "rock"
				3: ScriptedWorld.mound(cells, cell, dice.randi_range(1, 6))
		var side: Vector2i = [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT][i % 4]
		await _set_up(func() -> void: _wall(Vector2i(START.floor()) + side * 2, side), cells)
		var camera: FreeCamera = drive.view.camera
		drive.view.orders.give("talk", {"kind": Pointer.PERSON, "id": SPEAKER})
		_frames(0.8)
		for turn in 36:
			camera.yaw += 10.0
			camera.pitch = dice.randf_range(8.0, 80.0)
			drive.frame()
			checked += 1
			var eye := camera.global_position
			narrow += int(eye.distance_to(camera.look + Vector3.UP * FreeCamera.TARGET_HEIGHT) < camera.distance - 0.01)
			if eye.y < drive.view.terrain.height(eye) + 0.2:
				return "round %d, turn %d: the eye %s is in the ground" % [i, turn, eye]
			var cell := Vector2i(floori(eye.x), floori(eye.z))
			for x in range(-1, 2):
				for y in range(-1, 2):
					for box: AABB in drive.view.land.standing_in(cell + Vector2i(x, y)):
						if box.grow(0.2).has_point(eye):
							return "round %d, turn %d: the eye %s is in what stands in %s" % [i, turn, eye, cell + Vector2i(x, y)]
	judged.eyes = "%d views, %d drawn nearer" % [checked, narrow]
	return "" if narrow > 10 else "only %d of %d views met anything" % [narrow, checked]


## A blow, parried or not, and any other wound: that very frame shows the bars whole.
func _a_blow_shows_the_bars_at_once() -> String:
	for by: String in ["hurt", "block", "health"]:
		await _set_up()
		var failure := _begin()
		if failure != "":
			return failure
		_frames(1.2)
		if _hud().visible:
			return "%s: the bars show in the talk" % by
		if by == "health":
			field.hp -= 1
			drive.frame()
		else:
			_talk().heed({"kind": "combat", "cue": by, "observed_id": 0, "tick": 1})
			_talk().draw(Driver.DT)
		if _talk().active() or not _hud().visible or _hud().modulate.a != 1.0 or _talk().band.visible:
			return "%s: talk %s, bars %s, band %s" % [by, _talk().active(), _hud().modulate.a, _talk().band.visible]
	await _set_up()
	var failure := _begin()
	_talk().heed({"kind": "combat", "cue": "miss", "observed_id": 0, "tick": 1})
	_talk().heed({"kind": "combat", "cue": "hurt", "observed_id": FOE, "tick": 1})
	return failure if failure != "" else "" if _talk().active() else "a blow that does not reach the traveller ends the talk"


## The two face each other, by drawing alone: what the world is told and tells stays, and neither body
## turns by more in a frame than one that turns to walk.
func _the_two_turn_and_let_go() -> String:
	await _set_up()
	field.people[SPEAKER] = START + Vector2(-1.1, 0.3)
	drive.frame()
	var body: Node3D = drive.view.objects.shown(SPEAKER)
	var facing: float = field._facing
	drive.view.orders.give("talk", {"kind": Pointer.PERSON, "id": SPEAKER})
	_frames(1.0)
	var way: Vector3 = body.position - drive.view.player.position
	var to_other := atan2(way.x, way.z)
	if absf(angle_difference(body.rotation.y, to_other + PI)) > 0.02:
		return "the other faces %.2f, the traveller is at %.2f" % [body.rotation.y, to_other + PI]
	if absf(angle_difference(_talk().facing(facing), to_other)) > 0.02 or field._facing != facing:
		return "the traveller faces %.2f, the other is at %.2f" % [_talk().facing(facing), to_other]
	field.phase = "windup"
	drive.frame()
	if _talk().facing(facing) != facing:
		return "the traveller is held while they act"
	field.phase = "idle"
	# They walk on, still within reach, and are turned back in steps.
	field.strides = {SPEAKER: Vector2(0, 0.2 / 60)}
	var most := 0.0
	for i in 30:
		var was := body.rotation.y
		drive.frame()
		most = maxf(most, absf(angle_difference(body.rotation.y, was)))
	if most > 1.6 or absf(angle_difference(body.rotation.y, 0.0)) > 0.02:
		return "walking off they turn by %.2f in a frame and face %.2f" % [most, body.rotation.y]
	return ""


## The menu and the click offer a talk with whoever has something to say, calling or not, and a trade
## with a shopkeeper as before.
func _who_can_be_talked_to() -> String:
	await _set_up(func() -> void:
		field.people = {SPEAKER: AT, OTHER: Vector2(14.6, 19.4), KEEPER: Vector2(16.0, 18.0), PERSON: Vector2(18.6, 22.6)}
		field.calls = {SPEAKER: "", OTHER: "（呼ぶ声）", KEEPER: "（店の声）"}
		field.traders = [KEEPER])
	var wanted := {SPEAKER: ["話す"], OTHER: ["近づいて話す", "近づく"],
			KEEPER: ["近づいて取引する", "近づいて話す", "近づく"], PERSON: ["近づく"]}
	for id: int in wanted:
		var entries: Array = drive.view.menu._person_entries({"kind": Pointer.PERSON, "id": id, "point": Vector3.ZERO})
		var labels := entries.map(func(entry: Dictionary) -> String: return entry.label)
		if labels != wanted[id]:
			return "%d is offered %s, not %s" % [id, labels, wanted[id]]
	_click_on(MOUSE_BUTTON_LEFT, _pixel(field.people[KEEPER], Pointer.PERSON, KEEPER))
	if not _until(func() -> bool: return drive.view.visit.active()) or _talk().active():
		return "a click on the shopkeeper does not open the shop"
	drive.view._put_away()
	drive.frame()
	_click_on(MOUSE_BUTTON_LEFT, _pixel(field.people[SPEAKER], Pointer.PERSON, SPEAKER))
	return "" if _until(func() -> bool: return _talk().active()) else "a click on one who does not call begins no talk"
