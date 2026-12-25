extends "res://explore/loot/loot_interrupted_test.gd"
## Saving while the character walks up to a target, on the game's own start and by the mouse
## and F5 alone, for each order: five ticks on the way, and in the very frame of the click. A
## record holds no order, so the save ends it together with its walk (owner decision, #98):
## the journey that goes on and the one loaded are the same tick for tick, the character
## stands where it was saved, and what was asked for happens in neither. And the other way
## round, the order given after the save, a tick later and in the very frame of the F5: the
## save ends nothing that comes after it, so the order is carried out, and the record is the
## moment before it. Searching a body is in loot_interrupted_test.gd and the stairs in
## order_save_stairs_test.gd, each a script of its own since a run ends after 120 frames.

const TICKS := 40

## How many commands the journey had sent when the order after a save was given.
var _asked := 0


func _cases() -> Array:
	return [_orders_on_the_way_at_the_start]


func _orders_on_the_way_at_the_start() -> String:
	await _open("orders")
	var port: RefCounted = drive.view.port
	var lying: Array = port.objects.items.filter(func(item: Dictionary) -> bool: return item.get("visible", true))
	if lying.is_empty():
		return "nothing lies at the start"
	var item: int = lying[0].observed_id
	# Away from the kit by key, until it is out of reach and a little beyond.
	drive.face(-_toward_foe())
	drive.hold(KEY_UP, true)
	var beyond := 0
	for i in 300:
		drive.frame(TICK)
		beyond += 1 if port.query_pick_up(item) == "out_of_reach" else 0
		if beyond > 20:
			break
	drive.hold(KEY_UP, false)
	drive.frame(TICK)
	for on_the_way: int in [5, 0]:
		var failure := await _saved_with(func() -> String: return _click(Pointer.ITEM, item), on_the_way, "pick_up")
		if failure != "":
			return "picking up, saved %d ticks on: %s" % [on_the_way, failure]
	for later: int in [1, 0]:
		var failure := await _ordered_after_saving(func() -> String: return _click(Pointer.ITEM, item), later,
				func() -> bool: return _issued("pick_up"))
		if failure != "":
			return "picking up %d ticks after the save: %s" % [later, failure]
	# Toward the beetle until it is in plain view, still far out of reach.
	var foe: int = _foe().observed_id
	for i in 40:
		if _pixel(Pointer.FOE, foe).is_finite():
			break
		drive.face(_toward_foe())
		drive.hold(KEY_UP, true)
		for step in 6:
			drive.frame(TICK)
		drive.hold(KEY_UP, false)
		drive.frame(TICK)
	var gives := {
		"striking": func() -> String: return _click(Pointer.FOE, foe),
		"approaching": func() -> String: return await _choose_on(_pixel(Pointer.FOE, foe), "近づく"),
	}
	for order: String in gives:
		for on_the_way: int in [5, 0]:
			if drive.view.port.query_attack(foe) != "out_of_reach":
				return "%s: the beetle says '%s' before the order" % [order, drive.view.port.query_attack(foe)]
			var failure := await _saved_with(gives[order], on_the_way, "attack")
			if failure != "":
				return "%s, saved %d ticks on: %s" % [order, on_the_way, failure]
		for later: int in [1, 0]:
			var far := _toward_foe().length()
			# The blow is struck; the approach ends beside the beetle with no blow of its own.
			var done := func() -> bool: return _issued("attack") if order == "striking" \
					else not drive.view.orders.active() and _toward_foe().length() < far * 0.5
			var failure := await _ordered_after_saving(gives[order], later, done)
			if failure != "":
				return "%s %d ticks after the save: %s" % [order, later, failure]
	return ""


## Whether the journey that is played now has sent `command` since `_ordered_after_saving` began.
func _issued(command: String) -> bool:
	return drive.view.port.issued.slice(_asked).any(func(entry: Array) -> bool: return entry[0] == command)


## Saves, gives the order `later` ticks after, in the very frame of the F5 for 0, and plays on
## until `done`. Then loads: the record is the moment before the order, the character standing
## where it was saved with no order, no walk and nothing of what was asked.
func _ordered_after_saving(give: Callable, later: int, done: Callable) -> String:
	var port: RefCounted = drive.view.port
	if drive.view.orders.active() or port.snapshot.player.destination != null:
		return "something is under way before the save: toward %s" % [port.snapshot.player.destination]
	# Nothing is under way, so the save ends nothing and this is the moment it keeps.
	var saved := [_seen(), drive.view.camera.state()]
	var failure := _save()
	if failure != "":
		return failure
	for i in later:
		drive.frame(TICK)
	_asked = port.issued.size()
	failure = await give.call()
	if failure != "":
		return failure
	if not drive.view.orders.active():
		return "the order given after the save is not there"
	for i in 1200:
		if done.call():
			break
		drive.frame(TICK)
	if not done.call():
		return "the order given after the save was never carried out: order %s, toward %s, sent %s" % [
				drive.view.orders.active(), port.snapshot.player.destination, port.issued.slice(_asked)]
	failure = await _load()
	if failure != "":
		return failure
	port = drive.view.port
	_asked = 0
	if [_seen(), drive.view.camera.state()] != saved:
		return "the record is not the moment before the order:\n%s\n%s" % [saved, [_seen(), drive.view.camera.state()]]
	if drive.view.orders.active() or port.snapshot.player.destination != null or not port.issued.is_empty():
		return "after the load: order %s, toward %s, sent %s" % [drive.view.orders.active(),
				port.snapshot.player.destination, port.issued]
	return ""


## Gives the order, saves `on_the_way` ticks later, and plays on and again from the record.
func _saved_with(give: Callable, on_the_way: int, deed: String) -> String:
	var port: RefCounted = drive.view.port
	if drive.view.orders.active() or port.snapshot.player.destination != null:
		return "something is under way before the order: toward %s" % [port.snapshot.player.destination]
	var failure: String = await give.call()
	if failure != "":
		return failure
	for i in on_the_way:
		drive.frame(TICK)
	if not drive.view.orders.active() or (on_the_way > 0 and port.snapshot.player.destination == null):
		return "no order on its way: order %s, toward %s" % [drive.view.orders.active(), port.snapshot.player.destination]
	var stood: Vector2i = port.snapshot.player.position
	# The save ends the walk, and the traveller comes to rest after it.
	var rests: float = port.coast() * GocchaExplore.UNITS_PER_TILE + 1.0
	failure = await _saved_on_the_way(TICKS)
	if failure != "":
		return failure
	port = drive.view.port
	if drive.view.orders.active() or port.snapshot.player.destination != null or Vector2(port.snapshot.player.position - stood).length() > rests \
			or port.issued.any(func(entry: Array) -> bool: return entry[0] == deed):
		return "after the load: order %s, toward %s, from %s to %s, sent %s" % [drive.view.orders.active(),
				port.snapshot.player.destination, stood, port.snapshot.player.position, port.issued]
	return ""


func _click(kind: String, id: int) -> String:
	var at := _pixel(kind, id)
	if not at.is_finite():
		return "%s %d is not on screen" % [kind, id]
	drive.click(MOUSE_BUTTON_LEFT, at)
	return ""


## Right-clicks `at` and presses the entry of the world's menu that ends in `label`.
func _choose_on(at: Vector2, label: String) -> String:
	if not at.is_finite():
		return "nothing on screen to ask about"
	drive.click(MOUSE_BUTTON_RIGHT, at)
	await process_frame
	for button: Button in drive.view.menu.menu.find_children("*", "Button", true, false):
		if button.text.ends_with(label) and button.is_visible_in_tree() and not button.disabled:
			drive.click(MOUSE_BUTTON_LEFT, button.get_global_rect().get_center())
			return ""
	return "no %s in the menu" % label
