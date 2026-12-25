extends SceneTree
## What always holds of where a talk is drawn, over generated screens, words, people and views: every
## call and every line lies whole on the screen and on nothing else, and both heads are clear of the
## band.

const CaseRunner := preload("res://explore/tests/case_runner.gd")
const Bubbles := preload("res://explore/talk/bubbles.gd")
const Band := preload("res://explore/talk/band.gd")
const Shot := preload("res://explore/talk/shot.gd")
const Ui := preload("res://explore/ui/ui_style.gd")

const ROUNDS := 400
## The least and the largest screen the game lays its windows on (ui/screen_scale.gd).
const LEAST := Vector2(560, 700)
const MOST := Vector2(2200, 1300)
const LETTERS := "そこの人薬はないか荷を取られた東へ逃げていったのだ……"

var _dice := RandomNumberGenerator.new()
var _seen := {}


func _initialize() -> void:
	_dice.seed = 115
	_run.call_deferred()


func _run() -> void:
	await CaseRunner.run(self, [_calls_lie_apart_on_the_screen, _a_call_alone_always_finds_room, _the_band_and_its_replies_fit,
			_both_heads_are_clear_of_the_band, _the_eye_gets_out], func() -> void: pass,
			func(ran: int) -> String: return "talk layout: %d cases %s" % [ran, _seen])


func _screen() -> Vector2:
	return Vector2(_dice.randf_range(LEAST.x, MOST.x), _dice.randf_range(LEAST.y, MOST.y)).round()


func _text(least: int, most: int) -> String:
	var text := ""
	for i in _dice.randi_range(least, most):
		text += LETTERS[_dice.randi() % LETTERS.length()]
	return text


func _bubble(room: Vector2) -> Dictionary:
	return {"wide": Bubbles.width(_text(1, 14)), "place": {}, "on": 0.0, "cell": _dice.randf_range(0.4, 9.0),
			"at": Vector2(_dice.randf() * room.x, _dice.randf() * room.y)}


func _judge(bubbles: Array[Dictionary], room: Vector2, taken: Array[Rect2]) -> String:
	var screen := Rect2(Vector2.ZERO, room)
	var bodies := taken.duplicate()
	for bubble in bubbles:
		if bubble.place.is_empty():
			continue
		var body := Bubbles.body(bubble, bubble.place)
		if not screen.encloses(body) or not screen.encloses(Bubbles.tail(bubble, bubble.place)):
			return "a call at %s lies at %s, off the screen %s" % [bubble.at, body, room]
		for other in bodies:
			if other.intersects(body):
				return "a call at %s lies on %s" % [body, other]
		bodies.append(body)
		# The tail still leads into the band it hangs from.
		var tail := Bubbles.tail(bubble, bubble.place)
		if tail.position.x < body.position.x - 5.0 * bubble.cell or tail.end.x > body.end.x + 5.0 * bubble.cell:
			return "the tail %s hangs beside its call %s" % [tail, body]
	return ""


## Up to six people, walking on for some frames, so that places are kept as well as found.
func _calls_lie_apart_on_the_screen() -> String:
	var placed := 0
	var asked := 0
	for i in ROUNDS:
		var room := _screen()
		var bubbles: Array[Dictionary] = []
		for k in _dice.randi_range(1, 6):
			bubbles.append(_bubble(room))
		var taken: Array[Rect2] = []
		if i % 2 == 0:
			taken.append(Rect2(12, 12, 230, 110))
		for step in 12:
			for bubble in bubbles:
				bubble.at = (bubble.at + Vector2(_dice.randf_range(-30, 30), _dice.randf_range(-30, 30))).clamp(Vector2.ZERO, room)
			Bubbles.settle(bubbles, Rect2(Vector2.ZERO, room), taken)
			var failure := _judge(bubbles, room, taken)
			if failure != "":
				return "round %d, step %d: %s" % [i, step, failure]
			asked += bubbles.size()
			placed += bubbles.filter(func(bubble: Dictionary) -> bool: return not bubble.place.is_empty()).size()
	_seen.calls = "%d of %d placed" % [placed, asked]
	return "" if placed > asked * 0.6 else "only %d of %d calls found a place" % [placed, asked]


func _a_call_alone_always_finds_room() -> String:
	for i in ROUNDS * 4:
		var room := _screen()
		var alone: Array[Dictionary] = [_bubble(room)]
		alone[0].cell = _dice.randf_range(0.4, 5.0)
		Bubbles.settle(alone, Rect2(Vector2.ZERO, room), [])
		if alone[0].place.is_empty():
			return "a call of %d cells of %.1f at %s finds no place on %s" % [alone[0].wide, alone[0].cell, alone[0].at, room]
	return ""


func _pages() -> Array:
	return range(_dice.randi_range(1, 4)).map(func(_i: int) -> String: return _text(1, 90))


func _labels() -> Array:
	return range(_dice.randi_range(0, 5)).map(func(_i: int) -> String: return _text(2, 14))


func _the_band_and_its_replies_fit() -> String:
	var above := 0
	for i in ROUNDS:
		var room := _screen()
		var pages := _pages()
		var labels := _labels()
		var plan := Band.lay(room, pages, labels)
		var screen := Rect2(Vector2.ZERO, room)
		var parts: Array[Rect2] = [plan.band, Rect2(plan.name, Vector2(300, 22))]
		parts.append_array(plan.replies)
		for k in parts.size():
			var hand := Vector2(Band.HAND, 0) if k > 1 else Vector2.ZERO
			var slid := Vector2(Band.SLIDE, 0) if k > 1 else Vector2.ZERO
			if not screen.encloses(Rect2(parts[k].position - hand, parts[k].size + hand + slid)):
				return "on %s part %d of %d replies lies at %s" % [room, k, labels.size(), parts[k]]
			for other in k:
				if parts[k].intersects(parts[other]):
					return "on %s part %d at %s covers part %d at %s" % [room, k, parts[k], other, parts[other]]
			if plan.clear.intersects(parts[k]):
				return "on %s the clear room %s holds part %d at %s" % [room, plan.clear, k, parts[k]]
		for page: String in pages:
			var words := RichTextLabel.new()
			words.add_theme_font_override("normal_font", Ui.bold_font())
			words.add_theme_font_size_override("normal_font_size", Band.TEXT_SIZE)
			words.add_theme_constant_override("line_separation", Band.LINE_GAP)
			words.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
			words.size = Vector2(plan.band.size.x - 2.0 * Band.INSIDE.x, 10)
			root.add_child(words)
			words.add_text(page)
			var high := words.get_content_height()
			words.free()
			if Band.INSIDE.y + high > plan.band.size.y:
				return "on %s %d letters are %d px high in a band of %s" % [room, page.length(), high, plan.band.size]
		above += int(not labels.is_empty() and plan.replies[0].end.y < plan.band.position.y)
	_seen.band = "%d of %d with the replies above" % [above, ROUNDS]
	return "" if above > 0 else "no screen was narrow enough for the replies to go above"


## Two people on level and sloping ground, standing and sitting, from both sides and at every tilt.
func _both_heads_are_clear_of_the_band() -> String:
	var farthest := 0.0
	for i in ROUNDS:
		var room := _screen()
		var clear: Rect2 = Band.lay(room, _pages().map(func(page: String) -> String: return page.left(40)), _labels().slice(0, 3)).clear
		var way := Vector3(0, _dice.randf_range(-0.4, 0.4), _dice.randf_range(0.3, 1.5))
		var heads: Array[Vector3] = [Vector3(0, 0.57, 0), way + Vector3.UP * _dice.randf_range(0.4, 0.8)]
		var look := way * 0.5 + Vector3.UP * (Shot.RISE - Shot.Camera.TARGET_HEIGHT)
		for tilt in Shot.TILTS:
			var yaw := 180.0 + Shot.ASIDE * (1 if i % 2 else -1)
			var far := Shot.distance(yaw, tilt, look, heads, clear, room)
			farthest = maxf(farthest, far)
			var focus := look + Vector3.UP * Shot.Camera.TARGET_HEIGHT
			var eye := Transform3D(Basis.IDENTITY, focus + Shot.arm(yaw, tilt) * far).looking_at(focus, Vector3.UP)
			eye = eye.rotated_local(Vector3.RIGHT, -deg_to_rad(Shot.dip(clear, room)))
			for head in heads:
				var lies := Shot.on_screen(eye, head, Shot.FOV, room)
				if not clear.encloses(lies):
					return "on %s, clear %s, tilt %d: from %.2f m a head lies at %s" % [room, clear, tilt, far, lies]
	var approved: Array[Vector3] = [Vector3(0, 0.57, 0), Vector3(0, 0.58, 1.15)]
	var usual := Vector2(1360, 820)
	var plan := Band.lay(usual, ["荷を取られた……\n東へ逃げていった"], ["手当てする", "荷物を見る", "立ち去る"])
	var stands := Shot.distance(180.0 - Shot.ASIDE, Shot.TILT, Vector3(0, 0.05, 0.575), approved, plan.clear, usual)
	_seen.view = "%.2f m at most, %.2f in the usual window" % [farthest, stands]
	return "" if stands == Shot.DISTANCE else "the approved view stands %.2f off" % stands


## Boxes and slopes of every size round the two: the eye ends up in none of them.
func _the_eye_gets_out() -> String:
	var moved := 0
	for i in ROUNDS * 4:
		var focus := Vector3(0, 0.75, 0)
		var boxes: Array[AABB] = []
		for k in _dice.randi_range(4, 12):
			var size := Vector3(_dice.randf_range(0.4, 6.0), _dice.randf_range(0.5, 6.0), _dice.randf_range(0.4, 6.0))
			var box := AABB(Vector3(_dice.randf_range(-5, 5), 0, _dice.randf_range(-5, 5)) - size * Vector3(0.5, 0, 0.5), size)
			# The two do not stand in it, nor so near that nothing is left between.
			if not box.grow(0.6).has_point(focus * Vector3(1, 0, 1) + Vector3.UP * 0.1):
				boxes.append(box)
		var slope := Vector2(_dice.randf_range(-0.6, 0.6), _dice.randf_range(-0.6, 0.6))
		var is_free := func(at: Vector3) -> bool:
			return at.y > slope.dot(Vector2(at.x, at.z)) + Shot.OFF_GROUND \
					and not boxes.any(func(box: AABB) -> bool: return box.grow(Shot.OFF_THINGS).has_point(at))
		var eye := focus + Shot.arm(_dice.randf() * 360.0, _dice.randf_range(8, 80)) * _dice.randf_range(Shot.NEAREST, 9.0)
		var out := Shot.escape(eye, focus, is_free)
		if not is_free.call(out):
			return "round %d: from %s the eye stays in something at %s: %s, slope %s" % [i, eye, out, boxes, slope]
		if out.distance_to(focus) < Shot.NEAREST - 0.001:
			return "round %d: the eye comes as near as %.2f" % [i, out.distance_to(focus)]
		if is_free.call(eye) and out != eye:
			return "round %d: a free eye was moved" % i
		moved += int(out != eye)
	_seen.eye = "%d of %d moved" % [moved, ROUNDS * 4]
	return "" if moved > ROUNDS / 2 else "only %d eyes stood in something" % moved
