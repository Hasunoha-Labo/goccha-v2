extends "save_stage.gd"
## F5 and F9 in the middle of the kneel that shows a pickup (#136), on the game's own start. The
## kneel is display only: the world took the thing when it accepted the pickup. So a record made
## with the thing in the hand holds it in the bag, one made before holds it on the ground, each
## is the very moment it was saved, and after the load nothing kneels, rises or is taken again.

const CLIP := "Interact_Stow"


func _cases() -> Array:
	return [_loaded_from_before_the_pickup, _saved_with_the_thing_in_the_hand, _saved_on_the_way_to_the_thing, _gathered_by_the_table]


## The distance the game takes a thing from, as its table has it; the driver's own is wider.
func _by_the_table() -> void:
	drive.view.pickup.take_within = drive.view._taking.take_within_percent / 100.0
	drive.view.orders.take_within = drive.view.pickup.take_within


func _rising() -> Array:
	return drive.view.objects.get_children().filter(func(node: Node) -> bool: return node.get_meta("kind", "") == "lift")


func _showing() -> bool:
	var told: Dictionary = drive.view.player.observe()
	return told.picking or told.clip == CLIP or drive.view.objects.lifting() != 0 or not _rising().is_empty()


func _on_the_ground(id: int) -> bool:
	return drive.view.port.objects.items.any(func(item: Dictionary) -> bool: return item.observed_id == id)


## G on what is offered, then on until the hand carries it. The thing's id, or 0 with `told`
## saying what went wrong.
func _into_the_hand(told: Array) -> int:
	var id: int = drive.view.pickup.target
	if id == 0:
		told.append("nothing is offered at the start")
		return 0
	var marker: Node3D = drive.view.objects.shown(id)
	var lay := marker.global_position.y
	drive.tap(KEY_G)
	for i in 60:
		drive.frame()
		if drive.view.player.observe().clip == CLIP and is_instance_valid(marker) and marker.global_position.y > lay + 0.08:
			break
	if drive.view.player.observe().clip != CLIP or _rising() != [marker] or drive.view.objects.lifting() != 1 or _on_the_ground(id):
		told.append("not carried: clip %s, lifting %d, still on the ground %s, sent %s" % [drive.view.player.observe().clip,
				drive.view.objects.lifting(), _on_the_ground(id), drive.view.port.issued])
		return 0
	return id


## After a load: the moment that was saved, nothing of the kneel, and nothing starts by itself.
func _as_saved(saved: Array) -> String:
	drive.frame(0.0)
	if _seen() != saved:
		return "the record is not the moment it was saved"
	if _showing():
		return "the load shows a pickup: %s, lifting %d, bodies %s" % [drive.view.player.observe(), drive.view.objects.lifting(), _rising()]
	for i in 30:
		drive.frame()
		if _showing() or drive.view.port.issued.any(func(command: Array) -> bool: return command[0] == "pick_up"):
			return "a pickup started by itself after the load: %s" % [drive.view.port.issued]
	return ""


func _loaded_from_before_the_pickup() -> String:
	await _open("before")
	_by_the_table()
	var failure := _save()
	if failure != "":
		return failure
	var saved := _seen()
	var told := []
	var id := _into_the_hand(told)
	if id == 0:
		return told[0]
	failure = await _load()
	if failure != "":
		return failure
	failure = _as_saved(saved)
	return failure if failure != "" or _on_the_ground(id) else "the thing is not back on the ground"


func _saved_with_the_thing_in_the_hand() -> String:
	await _open("carried")
	_by_the_table()
	var told := []
	var id := _into_the_hand(told)
	if id == 0:
		return told[0]
	var bag: int = drive.view.port.objects.bag.items.size()
	var failure := _save()
	if failure != "":
		return failure
	if not drive.view.player.observe().picking or drive.view.objects.lifting() != 1:
		return "saving ended the kneel"
	var saved := _seen()
	for i in 60:
		drive.frame()
	if _showing():
		return "the kneel never ended"
	failure = await _load()
	if failure != "":
		return failure
	failure = _as_saved(saved)
	if failure != "":
		return failure
	return "" if not _on_the_ground(id) and drive.view.port.objects.bag.items.size() == bag else "the thing saved in the hand is not in the bag"


## F5 on the short walk to a thing that G asked for. A record holds no order (#98): the walk
## ends there with the thing on the ground, and neither goes on after the save or the load.
func _saved_on_the_way_to_the_thing() -> String:
	await _open("on_the_way")
	_by_the_table()
	var port: RefCounted = drive.view.port
	var id: int = drive.view.pickup.target
	if id == 0:
		return "nothing is offered at the start"
	var sent := func(command: String) -> bool:
		return port.issued.any(func(entry: Array) -> bool: return entry[0] == command)
	drive.tap(KEY_G)
	drive.frame()
	drive.frame()
	if sent.call("pick_up") or not sent.call("move_to") or port.snapshot.player.destination == null:
		return "G began no walk to the thing: %s" % [port.issued]
	var failure := _save()
	if failure != "":
		return failure
	# The press ended the order before the record was made; what is seen of it comes after.
	drive.frame(0.0)
	var saved := _seen()
	for i in 60:
		drive.frame()
		if _showing() or sent.call("pick_up"):
			return "the walk went on to the thing after the save: %s" % [port.issued]
	if port.snapshot.player.destination != null or not _on_the_ground(id):
		return "after the save the character still walks, or the thing is gone"
	failure = await _load()
	if failure != "":
		return failure
	failure = _as_saved(saved)
	return failure if failure != "" or _on_the_ground(id) else "the thing is not on the ground after the load"

## A journey by the game's own table, from its start: G on four things one after another, each
## walked up to where it lies farther off than the hand goes down to, lands them in the bag
## with their weight. The record made then holds them, and so does the load.
func _gathered_by_the_table() -> String:
	await _open("gathered")
	_by_the_table()
	var port: RefCounted = drive.view.port
	var lying: int = port.objects.items.size()
	var taken: Array[int] = []
	var walks := 0
	for n in 4:
		var id: int = drive.view.pickup.target
		if id == 0:
			return "nothing is offered to G %d" % (n + 1)
		var weight: int = port.objects.bag.weight_g
		var stood := Vector2(port.snapshot.player.position)
		drive.tap(KEY_G)
		var idle := 0
		for i in 240:
			drive.frame()
			idle = idle + 1 if not drive.view.orders.active() and not _showing() else 0
			if idle >= 6:
				break
		var picks: Array = port.issued.filter(func(entry: Array) -> bool: return entry[0] == "pick_up" and entry[1] == id)
		var walked := stood.distance_to(Vector2(port.snapshot.player.position)) / GocchaExplore.UNITS_PER_TILE
		print("G %d by the table: walked %.2f tiles, the bag %d g to %d g" % [n + 1, walked, weight, port.objects.bag.weight_g])
		if idle < 6 or picks != [["pick_up", id, ""]] or _on_the_ground(id) or port.objects.bag.weight_g <= weight:
			return "G %d by the table: busy %s, sent %s, still on the ground %s, the bag %d g to %d g" % [
					n + 1, idle < 6, picks, _on_the_ground(id), weight, port.objects.bag.weight_g]
		walks += int(walked > 0.05)
		taken.append(id)
	if walks == 0 or port.objects.items.size() != lying - taken.size():
		return "%d of the takes walked, %d things lay and %d lie" % [walks, lying, port.objects.items.size()]
	var carried: int = port.objects.bag.weight_g
	var failure := _save()
	if failure != "":
		return failure
	drive.frame(0.0)
	var saved := _seen()
	failure = await _load()
	if failure != "":
		return failure
	failure = _as_saved(saved)
	if failure != "":
		return failure
	if drive.view.port.objects.bag.weight_g != carried or taken.any(_on_the_ground):
		return "after the load the bag weighs %d g of %d g, on the ground again: %s" % [
				drive.view.port.objects.bag.weight_g, carried, taken.filter(_on_the_ground)]
	return ""
