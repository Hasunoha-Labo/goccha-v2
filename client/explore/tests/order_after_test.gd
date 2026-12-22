extends "res://explore/tests/order_table_test.gd"
## The order table the other way round: every order given after something else the player did,
## on a target out of reach and on one within it, with an observation of the world between the
## two inputs and with none, both in one frame, when the screen has not seen what the first
## one began. An order takes the place of a walk to a place and of an earlier order: what it
## asks for is done, the character then stands, and what was begun before never happens. While
## a movement key steers no order is taken, only the blow that waits for its opening. Then a
## way the world refuses, and a target that a command of the same frame has taken away. Through
## mouse and key events alone. An order after F5 is on the game's own start, in
## order_save_test.gd.

const WALK := "a walk to the ground"
const KEY := "a held movement key"
const ORDER := "another order"
## Beside its target the character stands this far to the side of it [tiles], within every reach.
const ASIDE := Vector2(0.7, 0.0)
const AT := {Orders.LOOT: BODY_AT, Orders.PICK_UP: HERB_AT, Orders.ATTACK: FOE_AT, Orders.STAIRS: STAIRS_AT,
	Orders.APPROACH: PERSON_AT, Orders.TRADE: KEEPER_AT}


func _cases() -> Array:
	return [_every_order_after_every_input, _a_way_the_world_refuses, _a_thing_gone_in_the_same_frame]


func _every_order_after_every_input() -> String:
	await _open(_lay_out)
	_rest = drive.view.camera.state()
	for earlier: String in [WALK, KEY, ORDER]:
		for timing: String in [BETWEEN, AT_ONCE]:
			var line: Array[String] = []
			for verb: String in AT:
				for burden: String in LOADS:
					if burden != "" and verb != Orders.PICK_UP:
						continue
					_weigh(burden)
					for near: bool in [false, true]:
						var failure := await _after(earlier, verb, near, timing)
						# Under a held key nothing is ordered, so nothing is lifted.
						if failure == "" and burden != "" and earlier != KEY:
							failure = _lifted_once()
						var asked := "%s%s %s" % [verb, burden, "in reach" if near else "out of reach"]
						line.append("%s %s" % [asked, "ok" if failure == "" else "FAILED"])
						if failure != "":
							_failures.append("%s, then %s, %s: %s" % [earlier, asked, timing, failure])
						_put_back()
			print("%s, %s: %s" % [earlier, timing, ", ".join(line)])
	_weigh("")
	return "\n".join(_failures)


## A walk to a place is under way and the world refuses the way to the thing then clicked: the
## order is told to be impossible, and the character stands instead of walking on to a place
## the player has turned away from.
func _a_way_the_world_refuses() -> String:
	for timing: String in [BETWEEN, AT_ONCE]:
		_click_on(MOUSE_BUTTON_LEFT, _pixel(GROUND_AT, Pointer.GROUND))
		if timing == BETWEEN:
			drive.frame()
		field.refuse = "unreachable"
		_click_on(MOUSE_BUTTON_LEFT, _pixel(HERB_AT, Pointer.ITEM, HERB))
		var stood := field._position
		for i in 30:
			drive.frame()
		if drive.view.orders.active() or field._destination != null or field._position.distance_to(stood) > 0.01 \
				or not drive.view._status.text.contains("そこへは到達できない") or _done(Orders.PICK_UP):
			return "%s: order %s, toward %s, walked %.2f, told '%s'" % [timing, drive.view.orders.active(),
					field._destination, field._position.distance_to(stood), drive.view._status.text]
		_put_back()
	return ""


## What the last observation still shows may be gone by a command sent since: G takes the herb,
## and a click in the same frame finds it drawn as before. The order is given on what the
## player saw, the world answers that the thing is no longer there, so nothing is done for it,
## and the order ends with the next observation.
func _a_thing_gone_in_the_same_frame() -> String:
	field._position = HERB_AT + ASIDE
	for i in 3:
		drive.frame()
	field.log.clear()
	var at := _pixel(HERB_AT, Pointer.ITEM, HERB)
	drive.tap(KEY_G)
	if _sent("pick_up") != [["pick_up", HERB, ""]]:
		return "G did not take the herb at the feet: %s" % [field.log]
	_click_on(MOUSE_BUTTON_LEFT, at)
	var stood := field._position
	for i in 10:
		drive.frame()
	if drive.view.orders.active() or _sent("pick_up").size() != 1 or not _sent("move_to").is_empty() \
			or field._position.distance_to(stood) > 0.01 or drive.view._status.text.contains("拾えなかった"):
		return "the herb taken and clicked in one frame: order %s, told '%s', sent %s" % [drive.view.orders.active(),
				drive.view._status.text, field.log]
	_put_back()
	return ""


func _after(earlier: String, verb: String, near: bool, timing: String) -> String:
	if near:
		field._position = AT[verb] + ASIDE
		# The figure is drawn a tick behind the world, and the view follows the figure.
		for i in 3:
			drive.frame()
		field.log.clear()
	var stood := field._position
	match earlier:
		WALK:
			# As far from the character as GROUND_AT is from the start, wherever it stands.
			_click_on(MOUSE_BUTTON_LEFT, _pixel(stood + GROUND_AT - START, Pointer.GROUND))
			if _sent("move_to").size() != 1:
				return "no walk to the ground: %s" % [field.log]
		KEY:
			drive.hold(KEY_UP, true)
		ORDER:
			_click_on(MOUSE_BUTTON_LEFT, _pixel(SWORD_AT, Pointer.ITEM, SWORD))
			if not drive.view.orders.active():
				return "no order on the sword"
	if timing == BETWEEN:
		drive.frame()
	var before := field.log.size()
	var failure := await _ask(verb, near)
	if failure != "":
		return failure
	if earlier == KEY:
		return _steered(verb, near, stood)
	# A body or a shopkeeper within reach is turned to in the frame of the click; every other order
	# waits for the next observation.
	if drive.view.orders.active() == (verb in Orders.LOOKS and near):
		return "the order is %s: %s" % ["there" if drive.view.orders.active() else "not there", field.log]
	if not _until(func() -> bool: return _done(verb)):
		return "never carried out: %s" % [field.log.slice(before)]
	if near and (field._position.distance_to(stood) > 0.1 or field.log.slice(before).any(func(entry: Array) -> bool:
			return entry[0] == "move_to")):
		return "within reach the character walked %.2f: %s" % [field._position.distance_to(stood), field.log.slice(before)]
	var rest := field._position
	for i in 30:
		drive.frame()
		if drive.view.port.snapshot.player.destination != null or field._position.distance_to(rest) > 0.01:
			return "walked on after what was asked: toward %s, by %.2f" % [drive.view.port.snapshot.player.destination,
					field._position.distance_to(rest)]
	if verb == Orders.LOOT and not drive.view.loot.visible:
		return "the body's window did not stay open"
	if verb == Orders.TRADE and not drive.view.visit.active():
		return "the trade did not stay open"
	if _sent("pick_up").any(func(entry: Array) -> bool: return entry[1] == SWORD):
		return "the earlier order was carried out as well: %s" % [field.log]
	return ""


## Asks for `verb` by the mouse, as the menu words it within reach and out of it.
func _ask(verb: String, near: bool) -> String:
	match verb:
		Orders.LOOT:
			_click_on(MOUSE_BUTTON_LEFT, _pixel(BODY_AT, Pointer.BODY, BODY))
		Orders.PICK_UP:
			_click_on(MOUSE_BUTTON_LEFT, _pixel(HERB_AT, Pointer.ITEM, HERB))
		Orders.ATTACK:
			_click_on(MOUSE_BUTTON_LEFT, _pixel(FOE_AT, Pointer.FOE, FOE))
		Orders.STAIRS:
			return await _choose(STAIRS_AT, Pointer.STAIRS, 0, "迷宮へ下りる" if near else "近づいて迷宮へ下りる")
		Orders.APPROACH:
			return await _choose(PERSON_AT, Pointer.PERSON, PERSON, "近づく")
		Orders.TRADE:
			return await _choose(KEEPER_AT, Pointer.PERSON, KEEPER, "取引する" if near else "近づいて取引する")
	return ""


## Under a held key nothing is ordered and the key goes on steering. A click on a foe asks for
## the one blow, which lands at once within reach and waits for its opening out of it.
func _steered(verb: String, near: bool, stood: Vector2) -> String:
	for i in 5:
		drive.frame()
	var blows := _sent("attack").size()
	var waits: bool = drive.view._attack_target == FOE
	if drive.view.orders.active() or drive.view.loot.visible or drive.view.visit.active() or not _sent("pick_up").is_empty() or not _sent("use_stairs").is_empty() \
			or not _sent("move_to").is_empty():
		return "an order under a held key: %s" % [field.log]
	if verb != Orders.ATTACK and (blows != 0 or waits):
		return "a blow nobody asked for: %s" % [field.log]
	if verb == Orders.ATTACK and (blows != (1 if near else 0) or waits == near):
		return "the blow under a held key: %d struck, waiting %s" % [blows, waits]
	if _sent("set_move").is_empty() or field._destination != null or field._position.distance_to(stood) < 0.2:
		return "the key no longer steers: walked %.2f, sent %s" % [field._position.distance_to(stood), field.log]
	return ""
