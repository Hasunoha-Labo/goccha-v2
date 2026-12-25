extends "loot_journey.gd"
## The search of a body, interrupted. From out of reach a click on the body walks there and opens
## its window by itself, without a blow. A save on the way ends the order with its walk, for the
## journey that goes on and for its record alike, so both go on the same; a click after the save
## is carried out, and the record is the moment before it. And a key the window
## or its menu takes ends a pending save or load like any other key: one more F5 or F9 after it
## asks anew, writes nothing and leaves nothing behind.


func _cases() -> Array:
	return [_from_afar_and_saved_on_the_way, _a_taken_key_ends_the_question, _the_hand_ends_the_question,
			_the_ground_ends_the_question]


func _from_afar_and_saved_on_the_way() -> String:
	var body: Variant = await _beside_the_body("afar")
	if body is String:
		return body
	var failure := _back_off(body)
	if failure != "":
		return failure
	var port: RefCounted = drive.view.port
	var asked: int = port.issued.size()
	var far := _distance()
	failure = _set_out(body)
	if failure != "":
		return failure
	for i in 600:
		if _loot().visible or not drive.view.orders.active():
			break
		drive.frame(TICK)
	await _settle()
	var sent: Array = port.issued.slice(asked).map(func(entry: Array) -> String: return entry[0])
	if not _loot().visible or _loot().source_id != body or port.query_loot(body).reason != "" \
			or port.snapshot.player.destination != null or _distance() >= far or sent.has("attack"):
		return "the walk from %.2f ended at %.2f with the window %s, sent %s" % [far, _distance(), _loot().visible, sent]

	# Away again and back toward it, saved before the body is in reach: after five ticks on the
	# way, and in the very frame of the click, before the screen has seen its own walk begin.
	for on_the_way: int in [5, 0]:
		failure = _back_off(body)
		if failure != "":
			return "before the save %d ticks on: %s" % [on_the_way, failure]
		if _loot().visible:
			return "the window followed the traveller away"
		port = drive.view.port
		if on_the_way > 0:
			failure = _set_out(body)
			if failure != "":
				return "before the save %d ticks on: %s" % [on_the_way, failure]
			for i in on_the_way:
				drive.frame(TICK)
		else:
			var at := _pixel(Pointer.BODY, body)
			if not at.is_finite() or port.snapshot.player.destination != null:
				return "no body to click, or a walk under way: %s" % [port.snapshot.player.destination]
			drive.click(MOUSE_BUTTON_LEFT, at)
		if not drive.view.orders.active() or port.query_loot(body).reason != "out_of_reach":
			return "%d ticks on the way: order %s, the body says %s" % [on_the_way, drive.view.orders.active(), port.query_loot(body)]
		var stood: Vector2i = port.snapshot.player.position
		# The save ends the walk, and the traveller comes to rest after it.
		var rests: float = port.coast() * GocchaExplore.UNITS_PER_TILE + 1.0
		failure = await _saved_on_the_way(90)
		if failure != "":
			return "saved %d ticks on the way: %s" % [on_the_way, failure]
		port = drive.view.port
		if _loot().visible or drive.view.orders.active() or port.snapshot.player.destination != null \
				or port.query_loot(body).reason != "out_of_reach" or Vector2(port.snapshot.player.position - stood).length() > rests:
			return "saved %d ticks on, the walk went on to the body: window %s, order %s, toward %s, the body says %s" % [
					on_the_way, _loot().visible, drive.view.orders.active(), port.snapshot.player.destination,
					port.query_loot(body).reason]
		# What the save ended can be asked for again.
		failure = await _open_body(body)
		if failure != "":
			return "after the load %d ticks on: %s" % [on_the_way, failure]

	# The other way round, the body clicked after the save, a tick later and in the very frame
	# of the F5: the save ends nothing that comes after it, so the walk goes to the body and
	# its window opens, and the record is the moment before the click.
	for later: int in [1, 0]:
		# The record loaded the first time already stands away from the body.
		if drive.view.port.query_loot(body).reason != "out_of_reach":
			failure = _back_off(body)
			if failure != "":
				return "before the save %d ticks ahead: %s" % [later, failure]
		port = drive.view.port
		var at := _pixel(Pointer.BODY, body)
		if not at.is_finite() or drive.view.orders.active() or port.snapshot.player.destination != null:
			return "%d ticks ahead: no body to click (%s), or something under way: order %s, toward %s" % [later, at,
					drive.view.orders.active(), port.snapshot.player.destination]
		var stood: Vector2i = port.snapshot.player.position
		failure = _save()
		if failure != "":
			return failure
		for i in later:
			drive.frame(TICK)
		drive.click(MOUSE_BUTTON_LEFT, at)
		if not drive.view.orders.active():
			return "the click %d ticks after the save gave no order" % later
		for i in 600:
			if _loot().visible:
				break
			drive.frame(TICK)
		if not _loot().visible or _loot().source_id != body:
			return "the body clicked %d ticks after the save never opened" % later
		failure = await _load()
		if failure != "":
			return failure
		port = drive.view.port
		if _loot().visible or drive.view.orders.active() or port.snapshot.player.destination != null \
				or port.query_loot(body).reason != "out_of_reach" or port.snapshot.player.position != stood:
			return "the record %d ticks before the click: window %s, order %s, toward %s, the body says %s" % [later,
					_loot().visible, drive.view.orders.active(), port.snapshot.player.destination, port.query_loot(body).reason]
	return ""


func _a_taken_key_ends_the_question() -> String:
	var body: Variant = await _beside_the_body("asked")
	if body is String:
		return body
	var failure := await _open_body(body)
	if failure != "":
		return failure
	var armour: int = _loot().loot.rows[0].id
	failure = _save()
	if failure != "":
		return failure
	var slot := current_scene.get_node("JourneySave")
	var record := FileAccess.get_file_as_bytes(slot.path)
	# The journey moves on, so a second record would not be the first.
	for i in 3:
		drive.frame(TICK)

	# When the windows overlap, the folio itself receives no mouse input.
	root.size = Vector2i(520, 550)
	drive.tap(KEY_TAB)
	await _settle()
	if not drive.view.windows.folio_rests():
		return "the folio is not covered"
	drive.tap(KEY_F9)
	if not slot.notice.visible:
		return "no question over the resting folio"
	failure = await _menu_on(armour)
	if failure != "" or slot.notice.visible:
		return "opening the body's menu must withdraw F9 over the resting folio: %s" % failure
	drive.tap(KEY_ESCAPE)
	drive.tap(KEY_TAB)
	root.size = Driver.game_window()
	await _settle()

	# Esc in the window's menu, then Esc on the window.
	for closes: String in ["the menu", "the window"]:
		if closes == "the menu":
			failure = await _menu_on(armour)
			if failure != "":
				return failure
		drive.tap(KEY_F9)
		if FileAccess.get_file_as_bytes(slot.path) != record or not slot.notice.visible:
			return "F9 before Esc on %s did not ask first: %s" % [closes, slot.notice.text]
		drive.tap(KEY_ESCAPE)
		await _settle()
		if _loot().menu.visible or _loot().visible != (closes == "the menu"):
			return "Esc did not close %s alone" % closes
		if slot.notice.visible:
			return "Esc on %s left the question standing: %s" % [closes, slot.notice.text]
		var asked := current_scene
		drive.tap(KEY_F9)
		await _settle()
		if current_scene != asked or not slot.notice.visible:
			return "one F9 after Esc on %s went back to the record" % closes
		# Any key that reaches the slot ends the question this F9 asked.
		drive.tap(KEY_SHIFT)
		if slot.notice.visible:
			return "the question outlived another key: %s" % slot.notice.text

	# Esc in the world's menu on the body.
	var scene := current_scene
	var at := _pixel(Pointer.BODY, body)
	if not at.is_finite():
		return "the body %d is not on screen" % body
	drive.tap(KEY_F9)
	drive.click(MOUSE_BUTTON_RIGHT, at)
	await _settle()
	if not drive.view.menu.is_open() or not slot.notice.visible:
		return "no menu on the body, or the click answered F9: %s" % slot.notice.text
	drive.tap(KEY_ESCAPE)
	await _settle()
	if drive.view.menu.is_open() or slot.notice.visible:
		return "Esc on the world's menu left the question standing: %s" % slot.notice.text
	drive.tap(KEY_F9)
	await _settle()
	if current_scene != scene or not slot.notice.visible:
		return "one F9 after Esc on the world's menu went back to the record"
	drive.tap(KEY_SHIFT)

	# R takes all there is; the F9 after it must not undo that.
	failure = await _open_body(body)
	if failure != "":
		return "the second time: %s" % failure
	drive.tap(KEY_F9)
	if not slot.notice.visible:
		return "F9 did not ask"
	drive.tap(KEY_R)
	await _settle()
	if _row(armour).is_empty() or _places(armour) != 1:
		return "R did not take the armour: %s" % [drive.view.port.query_loot(body)]
	if slot.notice.visible:
		return "R left the question standing: %s" % slot.notice.text
	drive.tap(KEY_F9)
	await _settle()
	if current_scene != scene or _row(armour).is_empty() or not slot.notice.visible:
		return "one F9 after R went back to the record"
	if FileAccess.get_file_as_bytes(slot.path) != record:
		return "the record changed"
	return ""


## The corpse's window with the folio closed: whatever the hand does there, taking or not, ends the
## question, so that one more F9 asks anew instead of throwing away what came after the save.
func _the_hand_ends_the_question() -> String:
	var body: Variant = await _beside_the_body("hand")
	if body is String:
		return body
	var failure := await _open_body(body)
	if failure == "":
		failure = _save()
	if failure != "":
		return failure
	var armour: int = _loot().loot.rows[0].id
	var foot := _loot()._foot.get_global_rect().get_center()
	for hand: Array in [["a press beside the things", _carry.bind(foot, foot)],
			["a drag to nowhere", func() -> void: _carry(_lies(armour), Vector2(300, 300))],
			["the wheel", drive.click.bind(MOUSE_BUTTON_WHEEL_DOWN, foot)]]:
		failure = await _asks_anew(hand[0], hand[1])
		if failure != "":
			return failure
		if not _loot().visible or not _row(armour).is_empty():
			return "%s took something or closed the window" % hand[0]
	failure = await _asks_anew("a click that takes", func() -> void: drive.click(MOUSE_BUTTON_LEFT, _lies(armour)))
	if failure != "":
		return failure
	return "" if _places(armour) == 1 and not _row(armour).is_empty() else "the click took nothing"


## The window over the ground, beside the folio and alone: things carried up and down, a click,
## the button and the keys. And without it: a thing let go over the world, and G while Alt is held.
func _the_ground_ends_the_question() -> String:
	await _open("ground")
	_listen()
	var failure := _save()
	if failure != "":
		return failure
	_loot().open_for(_loot().GROUND)
	drive.tap(KEY_TAB)
	await _settle()
	if not _loot().visible or _loot().loot.rows.is_empty():
		return "nothing lies at the feet"
	var folio: Control = drive.view.inventory
	var ground := _loot()._scroll.get_global_rect().get_center()
	var first := func() -> Vector2: return _lies(_loot().loot.rows[0].id)
	var item := func() -> Vector2:
		return folio.find_child("Item%d" % folio.bag.rows[0].id, true, false).get_global_rect().get_center()
	var cell := [Vector2.ZERO]
	var down := func() -> void:
		cell[0] = item.call()
		_carry(cell[0], ground)
	var button := _loot()._take_all.get_global_rect().get_center()
	for step: Array in [["a click", func() -> void: drive.click(MOUSE_BUTTON_LEFT, first.call()), -1],
			["putting down", down, 1], ["carrying up", func() -> void: _carry(first.call(), cell[0]), -1],
			["putting down again", down, 1], ["take all", func() -> void: drive.click(MOUSE_BUTTON_LEFT, button), 0]]:
		var lay: int = _loot().loot.rows.size()
		failure = await _asks_anew(step[0], step[1])
		if failure != "":
			return failure
		if _loot().loot.rows.size() != (0 if step[2] == 0 else lay + step[2]):
			return "%s left %d of %d things" % [step[0], _loot().loot.rows.size(), lay]
	# Emptied, the window is closed, and what was under it is the world.
	if _loot().visible:
		return "the empty ground stayed open"
	failure = await _asks_anew("letting go over the world", down)
	if failure != "":
		return failure
	drive.tap(KEY_TAB)
	await _settle()
	for key: Key in [KEY_ESCAPE, KEY_R]:
		_loot().open_for(_loot().GROUND)
		await _settle()
		if not _loot().visible:
			return "nothing lies at the feet any more"
		failure = await _asks_anew(OS.get_keycode_string(key), drive.tap.bind(key))
		if failure != "" or _loot().visible:
			return failure if failure != "" else "%s did nothing" % OS.get_keycode_string(key)
	if not drive.view.port.query_ground().items.is_empty():
		return "R left something"
	drive.tap(KEY_TAB)
	await _settle()
	down.call()
	drive.tap(KEY_TAB)
	await _settle()
	failure = await _asks_anew("Alt and G", func() -> void:
		var event := InputEventKey.new()
		event.physical_keycode = KEY_G
		event.alt_pressed = true
		event.pressed = true
		root.push_input(event))
	return failure if failure != "" or drive.view.port.query_ground().items.is_empty() else "Alt and G took nothing"


## F9 asks, `hand` does something else, and F9 pressed once more only asks again.
func _asks_anew(what: String, hand: Callable) -> String:
	var scene := current_scene
	var slot := scene.get_node("JourneySave")
	var record := FileAccess.get_file_as_bytes(slot.path)
	drive.tap(KEY_F9)
	if not slot.notice.visible:
		return "before %s nothing was asked" % what
	hand.call()
	await _settle()
	if slot.notice.visible or slot._pending != "":
		return "%s left the question standing: %s" % [what, slot.notice.text]
	drive.tap(KEY_F9)
	await _settle()
	if current_scene != scene or not slot.notice.visible or FileAccess.get_file_as_bytes(slot.path) != record:
		return "after %s one press went back to the record" % what
	drive.tap(KEY_SHIFT)
	return ""


func _lies(id: int) -> Vector2:
	return _loot().find_child("Loot%d" % id, true, false).get_global_rect().get_center()


func _carry(from: Vector2, to: Vector2) -> void:
	_motion(from)
	for pressed: bool in [true, false]:
		if not pressed:
			_motion(from.lerp(to, 0.5))
			_motion(to)
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = from if pressed else to
		event.pressed = pressed
		root.push_input(event, true)


## Saves here, plays on, loads, and plays the same again, as save_stage's _twice does. The save
## ends the walk in the world, and the screen sees that with its next observation, so the
## moment the record has to match is read after one frame of no time.
func _saved_on_the_way(ticks: int) -> String:
	var failure := _save()
	if failure != "":
		return failure
	drive.frame(0.0)
	var saved := [_seen(), drive.view.camera.state()]
	var told: int = drive.view.port.events.size()
	var first := _play(ticks)
	var events: Array = drive.view.port.events.slice(told)
	failure = await _load()
	if failure != "":
		return failure
	var port: RefCounted = drive.view.port
	if [_seen(), drive.view.camera.state()] != saved or not port.events.is_empty():
		return "the record is not the moment it was saved:\n%s\n%s" % [saved, [_seen(), drive.view.camera.state()]]
	var again := _play(ticks)
	for i in ticks:
		if again[i] != first[i]:
			return "tick %d after the load differs:\n%s\n%s" % [i, first[i], again[i]]
	return "" if port.events == events else "other events after the load: %s / %s" % [events, port.events]


## A journey of its own up to the fallen beetle: the body's id, or what went wrong.
func _beside_the_body(slot: String) -> Variant:
	await _open(slot)
	_listen()
	var failure := await _take(["鉄製の剣", "薬草軟膏"])
	if failure != "":
		return failure
	var fell: Array = await _fell()
	return fell[0] if fell[1] == "" else fell[1]


## How far the traveller stands from the body [world units].
func _distance() -> float:
	return _toward_foe().length()


## Walks straight away from the body, by key, until it is out of reach and a good way beyond.
func _back_off(body: int) -> String:
	var port: RefCounted = drive.view.port
	drive.face(-_toward_foe())
	drive.hold(KEY_UP, true)
	var beyond := 0
	for i in 900:
		drive.frame(TICK)
		if port.query_loot(body).reason == "out_of_reach":
			beyond += 1
		if beyond > 60:
			break
	drive.hold(KEY_UP, false)
	drive.frame(TICK)
	return "" if beyond > 60 else "never left the body's reach: %s" % [port.query_loot(body)]


## Clicks the body from out of reach. The walk begins and nothing opens yet.
func _set_out(body: int) -> String:
	var port: RefCounted = drive.view.port
	var at := _pixel(Pointer.BODY, body)
	if not at.is_finite():
		return "the body %d is not on screen" % body
	if port.query_loot(body).reason != "out_of_reach":
		return "the body is in reach before the click: %s" % [port.query_loot(body)]
	drive.click(MOUSE_BUTTON_LEFT, at)
	drive.frame(TICK)
	if _loot().visible or not drive.view.orders.active() or port.snapshot.player.destination == null:
		return "the click from afar did not set out: order %s, toward %s" % [
				drive.view.orders.active(), port.snapshot.player.destination]
	return ""
