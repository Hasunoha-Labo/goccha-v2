extends "res://explore/tests/world_target_test.gd"
## Every order on a target against everything the player can do while the character walks up
## to it, as a table. After each interruption the order and its walk are both there or both
## gone: never an order without its walk, and never a walk that outlives its order. A press
## that tells the character something new ends both; one that only moves the view or stops
## time ends neither. Orders are given and interrupted through mouse and key events alone.
##
## Every cell is run in two timings: with an observation of the world between the order and
## what the player does next, and with none, both in one frame, when the screen has not yet
## seen its own walk begin. The other way round, an order after something else, is in
## order_after_test.gd. Saving is on the game's own start, in order_save_test.gd.

const Rows := preload("res://explore/loot/loot_rows_test.gd")
const Orders := preload("res://explore/world_orders.gd")
const Shares := preload("res://actor/tests/shares.gd")

const FOE_AT := Vector2(17.5, 15.5)
const BODY_AT := Vector2(14.5, 17.0)
const HERB_AT := Vector2(20.0, 19.5)
const SWORD_AT := Vector2(14.5, 23.0)
const PERSON_AT := Vector2(19.5, 15.5)
const KEEPER_AT := Vector2(21.5, 17.5)
const STAIRS_AT := Vector2(18.5, 17.5)
const GROUND_AT := Vector2(19.0, 22.0)

## The two timings: a few observations between the two inputs, or both in one frame.
const BETWEEN := "an observation between"
const AT_ONCE := "the same frame"
const TIMINGS: Array[String] = [BETWEEN, AT_ONCE]

const GONE := "gone"
const ALIVE := "alive"
## What the player does meanwhile, and what is left of the order and its walk.
const MEANWHILE := {
	"Esc": GONE, "another key": GONE, "a movement key": GONE, "Tab": GONE, "J": GONE, "the ground": GONE,
	"nothing": GONE, "another target": GONE, "the menu": ALIVE, "a right drag": ALIVE, "the wheel": ALIVE,
	"a pause": ALIVE,
}
## The same for the blow that waits for its opening while a key steers (v1 queue_held_attack).
## Steering on is how it is given and does not end it; a pause always did.
const BLOW := {
	"Esc": GONE, "another key": GONE, "Tab": GONE, "the ground": GONE, "another movement key": ALIVE,
	"a right drag": ALIVE, "the wheel": ALIVE, "a pause": GONE,
}
## The actions of the input map that tell the character something. Every other one moves the
## view or stops time.
const TELLS := ["explore_move_left", "explore_move_right", "explore_move_forward", "explore_move_back",
	"explore_travel", "explore_aim"]

## How the herb is answered: light, refused when asked but not when lifted, refused both times, or
## only when lifted. The real world answers alike both times; here the hand decides whatever the
## question said. Each is lifted once, at the end of the walk.
const LOADS := {"": [{}, {}], " that looks too heavy": [{HERB: "looks_heavy"}, {}], " too heavy to see": [{HERB: "too_heavy"}, {}], " too heavy to lift": [{}, {HERB: "too_heavy"}]}

## The orders the table is played for.
var _verbs: Array[String] = [Orders.LOOT, Orders.PICK_UP, Orders.ATTACK, Orders.STAIRS, Orders.APPROACH, Orders.TRADE]
var _failures: Array[String] = []
## The view as the stage opened it.
var _rest := {}
## Where the world led the character in the first observation after the interruption.
var _toward: Variant = null


func _cases() -> Array:
	return [_every_order_against_every_input, _every_action_of_the_input_map, _the_waiting_blow]


func _timings() -> Array:
	return Shares.mine(get_script(), TIMINGS)


func _every_order_against_every_input() -> String:
	await _open(_lay_out)
	_rest = drive.view.camera.state()
	for timing: String in _timings():
		for verb: String in _verbs:
			for burden: String in LOADS:
				if burden != "" and verb != Orders.PICK_UP:
					continue
				_weigh(burden)
				var line: Array[String] = []
				for by: String in MEANWHILE:
					var failure := await _cell(verb, by, timing)
					if failure == "" and burden != "" and MEANWHILE[by] == ALIVE:
						failure = _lifted_once()
					line.append("%s %s" % [by, MEANWHILE[by] if failure == "" else "FAILED"])
					if failure != "":
						_failures.append("%s%s, %s, %s: %s" % [verb, burden, by, timing, failure])
					_put_back()
				print("%s%s, %s: %s" % [verb, burden, timing, ", ".join(line)])
	_weigh("")
	return "\n".join(_failures)


func _weigh(burden: String) -> void:
	field.answers = LOADS[burden][0]
	field.lifted = LOADS[burden][1]


## The herb was tried once, the order ended there, and only then was it told: too heavy, or taken
## for all it looked.
func _lifted_once() -> String:
	for i in 30:
		drive.frame()
	var light: bool = field.answers.get(HERB) == "looks_heavy"
	if _sent("pick_up") != [["pick_up", HERB, "" if light else "too_heavy"]] or drive.view.orders.active() \
			or not drive.view._status.text.contains("薬草を拾った" if light else "拾えなかった　重すぎる"):
		return "order %s, told '%s', sent %s" % [drive.view.orders.active(), drive.view._status.text, field.log]
	return ""


## A press of each action in the input map while the herb is walked up to: the ones that tell
## the character something end the order and its walk, every other leaves both.
func _every_action_of_the_input_map() -> String:
	for timing: String in _timings():
		var kept: Array[String] = []
		for action: StringName in InputMap.get_actions():
			if not action.begins_with("explore_"):
				continue
			var failure := await _give(Orders.PICK_UP, timing)
			if failure != "":
				return failure
			for pressed: bool in [true, false]:
				var event: InputEvent = InputMap.action_get_events(action)[0].duplicate()
				event.pressed = pressed
				root.push_input(event, true)
			var tells := String(action) in TELLS
			failure = _both(GONE if tells else ALIVE, Orders.PICK_UP, false)
			if failure != "":
				return "%s, %s: %s" % [action, timing, failure]
			if not tells:
				kept.append(String(action).trim_prefix("explore_"))
			_put_back()
		print("%s, the order stands under: %s" % [timing, ", ".join(kept)])
	return ""


func _the_waiting_blow() -> String:
	for timing: String in _timings():
		var failure := _the_waiting_blow_in(timing)
		if failure != "":
			return "%s: %s" % [timing, failure]
	return ""


## The key goes down, the click asks for the blow and the next input comes, each an observation
## after the one before or all three in one frame.
func _the_waiting_blow_in(timing: String) -> String:
	var line: Array[String] = []
	for by: String in BLOW:
		drive.hold(KEY_UP, true)
		if timing == BETWEEN:
			drive.frame()
		_click_on(MOUSE_BUTTON_LEFT, _pixel(FOE_AT, Pointer.FOE, FOE))
		if drive.view._attack_target != FOE or drive.view.orders.active() or not _sent("attack").is_empty():
			return "the click with a key held asked for no waiting blow: %s" % [field.log]
		if timing == BETWEEN:
			drive.frame()
		match by:
			"Esc":
				drive.tap(KEY_ESCAPE)
			"another key":
				drive.tap(KEY_H)
			"Tab":
				drive.tap(KEY_TAB)
			"the ground":
				_click_on(MOUSE_BUTTON_LEFT, _pixel(GROUND_AT, Pointer.GROUND))
			"another movement key":
				drive.hold(KEY_LEFT, true)
			"a right drag":
				drive.drag(MOUSE_BUTTON_RIGHT, Vector2(30, 0))
			"the wheel":
				drive.wheel(MOUSE_BUTTON_WHEEL_UP)
			"a pause":
				drive.tap(KEY_SPACE)
		var waits: bool = drive.view._attack_target == FOE
		if waits != (BLOW[by] == ALIVE) or drive.view.orders.active():
			return "the waiting blow, %s: the blow %s" % [by, "still waits" if waits else "is gone"]
		line.append("%s %s" % [by, BLOW[by]])
		_put_back()
	print("the waiting blow, %s: %s" % [timing, ", ".join(line)])
	return ""


func _lay_out() -> void:
	field.foes = {FOE: _foe(FOE_AT), BODY: _foe(BODY_AT, "fallen")}
	field.loot = {BODY: [Rows.good_row(31, {"name": "牙", "weight_g": 200, "slot": "", "identified": true,
		"description": "素材", "appearance": "", "actions": ["take"], "width": 1, "height": 1})]}
	field.people = {PERSON: PERSON_AT, KEEPER: KEEPER_AT}
	field.traders = [KEEPER]
	field.truth[Vector2i(STAIRS_AT.floor())].feature = "entrance"
	field.entrance = STAIRS_AT
	_things()


func _things() -> void:
	field.things = {HERB: _thing("薬草", HERB_AT), SWORD: _thing("剣", SWORD_AT, "iron_sword")}
	field.carried = [_thing("石", Vector2.ZERO, "salve")]


## The start again for the next cell: nothing asked, nothing open, everything where it lay.
func _put_back() -> void:
	for key: Key in [KEY_UP, KEY_LEFT, KEY_SHIFT]:
		drive.hold(key, false)
	# Esc also opens the journey's menu.
	if drive.view.get_node("PauseDesk").busy():
		drive.tap(KEY_ESCAPE)
	if drive.view.port.paused:
		drive.tap(KEY_SPACE)
	if drive.view.pickup.is_bag_open():
		drive.tap(KEY_TAB)
	drive.view.menu.close()
	drive.view.loot.close()
	drive.view.visit.close()
	drive.view.end_intent()
	field.stop()
	field._position = START
	field.recovering = 0
	_things()
	drive.view.camera.restore(_rest)
	# The figure is drawn a tick behind the world, and the view follows the figure: the next
	# cell begins once both stand at the start again.
	for i in 3:
		drive.frame()
	field.log.clear()


## Gives the order by the mouse. BETWEEN lets the walk begin and the screen see it; AT_ONCE
## returns in the frame of the click, before any observation.
func _give(verb: String, timing := BETWEEN) -> String:
	var failure := ""
	match verb:
		Orders.LOOT:
			_click_on(MOUSE_BUTTON_LEFT, _pixel(BODY_AT, Pointer.BODY, BODY))
		Orders.PICK_UP:
			_ask_for_the_herb()
		Orders.ATTACK:
			_click_on(MOUSE_BUTTON_LEFT, _pixel(FOE_AT, Pointer.FOE, FOE))
		Orders.STAIRS:
			failure = await _choose(STAIRS_AT, Pointer.STAIRS, 0, "近づいて迷宮へ下りる")
		Orders.APPROACH:
			failure = await _choose(PERSON_AT, Pointer.PERSON, PERSON, "近づく")
		Orders.TRADE:
			_click_on(MOUSE_BUTTON_LEFT, _pixel(KEEPER_AT, Pointer.PERSON, KEEPER))
	if failure != "":
		return failure
	if timing == AT_ONCE:
		return "" if drive.view.orders.active() and not _done(verb) else "no order: sent %s" % [field.log]
	for i in 3:
		drive.frame()
	if not drive.view.orders.active() or drive.view.port.snapshot.player.destination == null or _done(verb):
		return "no order on its way: order %s, toward %s, sent %s" % [drive.view.orders.active(),
				drive.view.port.snapshot.player.destination, field.log]
	return ""


func _ask_for_the_herb() -> void:
	_click_on(MOUSE_BUTTON_LEFT, _pixel(HERB_AT, Pointer.ITEM, HERB))


func _cell(verb: String, by: String, timing: String) -> String:
	var failure := await _give(verb, timing)
	if failure != "":
		return failure
	# Where the world leads now, which the screen has not seen in the frame of the order.
	var walk: Variant = field._destination
	match by:
		"Esc":
			drive.tap(KEY_ESCAPE)
		"another key":
			drive.tap(KEY_H)
		"a movement key":
			drive.hold(KEY_UP, true)
		"Tab":
			drive.tap(KEY_TAB)
		"J":
			drive.tap(KEY_J)
		"the ground":
			_click_on(MOUSE_BUTTON_LEFT, _pixel(GROUND_AT, Pointer.GROUND))
		"nothing":
			# Low enough for the sky to show above the land. The view is turned here and not by
			# a frame, which would be an observation of the world as well.
			drive.view.camera.pitch = drive.view.camera.PITCH_RANGE.x
			drive.view.camera.follow(drive.view.player.position, 0.0)
			var sky := _sky()
			if not sky.is_finite():
				return "no pixel shows nothing"
			drive.click(MOUSE_BUTTON_LEFT, sky)
		"another target":
			_click_on(MOUSE_BUTTON_LEFT, _pixel(SWORD_AT, Pointer.ITEM, SWORD))
		"the menu":
			drive.click(MOUSE_BUTTON_RIGHT, _pixel(GROUND_AT, Pointer.GROUND))
			if not _menu().is_open():
				return "no menu on the ground"
		"a right drag":
			drive.drag(MOUSE_BUTTON_RIGHT, Vector2(30, 0))
		"the wheel":
			drive.wheel(MOUSE_BUTTON_WHEEL_UP)
		"a pause":
			drive.tap(KEY_SPACE)
	if by == "another target":
		# The order on the sword takes the place of the first, which is never carried out.
		if not drive.view.orders.active():
			return "no order on the sword"
		var taken := func() -> bool: return _sent("pick_up").any(func(entry: Array) -> bool: return entry[1] == SWORD)
		if not _until(taken) or _sent("pick_up").size() != 1 or _done(verb):
			return "the sword clicked instead: %s" % [field.log]
		for i in 60:
			drive.frame()
		return "" if not _done(verb) else "the first order was carried out after the sword's: %s" % [field.log]
	failure = _both(MEANWHILE[by], verb, by in ["Esc", "another key", "Tab", "J", "nothing"])
	if failure != "":
		return failure
	match by:
		"a movement key":
			if _sent("set_move").is_empty() or _toward != null:
				return "the key did not take the walk: toward %s, sent %s" % [_toward, field.log]
		"the ground":
			if _toward == null or _toward == walk:
				return "no walk of its own to the ground: toward %s, was %s" % [_toward, walk]
	return ""


## In the first observation after the interruption what is left has to be `left`, of the order
## and of its walk alike, and stay so. `still` when nothing else moves the character.
func _both(left: String, verb: String, still: bool) -> String:
	var port: RefCounted = drive.view.port
	drive.frame()
	_toward = port.snapshot.player.destination
	var order: bool = drive.view.orders.active()
	if order != (left == ALIVE):
		return "the order is %s" % ("still there" if order else "gone")
	if port.paused:
		for i in 10:
			drive.frame()
		if not drive.view.orders.active() or port.snapshot.player.destination == null or _done(verb):
			return "paused, the order did not wait with its walk: %s" % [field.log]
		drive.tap(KEY_SPACE)
	if left == ALIVE:
		if _toward == null:
			return "the order stands and its walk is gone: %s" % [field.log]
		return "" if _until(func() -> bool: return _done(verb)) else "the order that stood was never carried out: %s" % [field.log]
	var stood := field._position
	if still and _toward != null:
		return "the order is gone and its walk goes on toward %s" % [_toward]
	for i in 60:
		drive.frame()
		if _done(verb):
			return "the order is gone and was carried out all the same: %s" % [field.log]
	if still and field._position.distance_to(stood) > 0.01:
		return "the order is gone and the character walked on by %.2f" % field._position.distance_to(stood)
	return ""


## Whether what the order asked for has happened.
func _done(verb: String) -> bool:
	match verb:
		Orders.LOOT:
			return drive.view.loot.visible and drive.view.loot.source_id > 0
		Orders.PICK_UP:
			return _sent("pick_up").any(func(entry: Array) -> bool: return entry[1] == HERB)
		Orders.ATTACK:
			return not _sent("attack").is_empty()
		Orders.STAIRS:
			return not _sent("use_stairs").is_empty()
		Orders.TRADE:
			return drive.view.visit.partner == KEEPER
	return not drive.view.orders.active() and field._distance(PERSON_AT) <= Orders.BESIDE


## A pixel that shows neither land nor anything on it.
func _sky() -> Vector2:
	var size := root.get_visible_rect().size
	for x in range(40, int(size.x), 80):
		var at := Vector2(x, 6)
		if drive.view.pointer.at(at).is_empty() and not drive.view.pointer.ground(at).is_finite():
			return at
	return Vector2.INF
