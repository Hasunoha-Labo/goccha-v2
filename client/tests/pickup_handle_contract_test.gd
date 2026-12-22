extends SceneTree
## The pickup handle is an int from object_snapshot, on the real bridge and through WorldPort.
## Any other value names nothing: it is refused as "unavailable", logged as given, and
## changes neither the world nor what the character carries. Before this contract, a float
## or bool equal to a real handle (1.0, 1.4, true) picked that item up.
## A refusal names the rule that stopped the pickup: the bag's weight and slot limits each
## reach the client under their own reason, which the pickup prompt words differently.

const WorldPort := preload("res://explore/world_port.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var failed := 0
	for check: Callable in [_bridge, _port, _refusals, _chosen_cell]:
		var failure: String = check.call()
		if failure != "":
			push_error("%s: %s" % [check.get_method(), failure])
			failed += 1
	await process_frame
	await process_frame
	if failed > 0:
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


## Handle 1 is what `true` and 1.0 convert to, so every impostor case aims at it. The world is
## the generated start the game opens, made here rather than by the port's default, so other
## items in reach cannot change which handle is tested.
const HANDLE := 1


func _world() -> GocchaExplore:
	return GocchaExplore.seeded(WorldPort.SEED, GocchaExplore.DEFAULT_RADIUS_M)


## Values that equal or convert to `id` without being the int handle, plus types that
## convert to nothing. Each must be refused without touching the world.
func _impostors(id: int) -> Array:
	return [
		float(id), float(id) + 0.4, true, false, null, str(id), StringName(str(id)),
		Vector2i(id, 0), [id], {"observed_id": id},
	]


func _bridge() -> String:
	var world := _world()
	var id := HANDLE
	# Checked before the impostors so a refusal below cannot pass vacuously.
	if world.query_pick_up(id) != "":
		return "handle %d is not an item in reach at the generated start" % id
	var before := [world.snapshot(), world.object_snapshot()]
	for value: Variant in _impostors(id) + [0, -1, 4294967296 + id]:
		var shown := "%s %s" % [type_string(typeof(value)), value]
		if world.query_pick_up(value) != "unavailable":
			return "query_pick_up(%s) was not refused" % shown
		if world.pick_up(value, -1, -1) != "unavailable":
			return "pick_up(%s) was not refused" % shown
		if [world.snapshot(), world.object_snapshot()] != before:
			return "refused pick_up(%s) changed the world" % shown
	if world.pick_up(id, -1, -1) != "":
		return "the int handle %d was refused" % id
	var carried: Array = world.object_snapshot().bag.items
	if carried.size() != 1 or carried[0].observed_id != id:
		return "the int handle did not move item %d into the bag: %s" % [id, carried]
	return ""


func _port() -> String:
	var port := WorldPort.new(_world())
	port.observe()
	var id := HANDLE
	if port.query_pick_up(id) != "":
		return "handle %d is not an item in reach through the port" % id
	var before := port.objects.duplicate(true)
	for value: Variant in _impostors(id):
		port.issued.clear()
		if port.query_pick_up(value) != "unavailable" or port.pick_up(value) != "unavailable":
			return "the port let %s %s through" % [type_string(typeof(value)), value]
		port.observe()
		if port.objects != before:
			return "refused %s %s changed what the port observes" % [type_string(typeof(value)), value]
		# The log keeps the value as given, so a float cannot be recorded as handle 1.
		var logged: Array = port.issued[0]
		if logged[0] != "pick_up" or typeof(logged[1]) != typeof(value) or logged[2] != "unavailable":
			return "the port logged %s for %s %s" % [logged, type_string(typeof(value)), value]
	if port.pick_up(id) != "" or port.last_refusal != "":
		return "the port refused the int handle %d" % id
	port.observe()
	var carried: Array = port.objects.bag.items
	if carried.size() != 1 or carried[0].observed_id != id:
		return "the port's pickup did not move item %d into the bag: %s" % [id, carried]
	return ""


## A pickup may name the bag cell: there or nowhere. What is no cell is no pickup at all, and the
## bridge without a cell answers as the port's own default does.
func _chosen_cell() -> String:
	var port := WorldPort.new(_world())
	port.observe()
	var before := [port._world.snapshot(), port._world.object_snapshot()]
	for cell: Array in [[2.0, 1], [2, 1.0], [true, 1], [null, null], ["2", "1"], [-1, 0], [0, -1], [-2, -2], [256, 0], [1 << 32, 0]]:
		if port._world.pick_up(HANDLE, cell[0], cell[1]) != "unavailable":
			return "cell %s was not refused" % [cell]
	if port.pick_up(HANDLE, Vector2i(8, 0)) != "no_space" or port.issued.back() != ["pick_up", HANDLE, "no_space"]:
		return "a cell beyond the bag: %s" % [port.issued.back()]
	if [port._world.snapshot(), port._world.object_snapshot()] != before:
		return "a refused cell changed the world"
	if port.pick_up(HANDLE, Vector2i(2, 1)) != "":
		return "the free cell was refused: %s" % port.last_refusal
	port.observe()
	var carried: Array = port.objects.bag.items
	if carried.size() != 1 or [carried[0].observed_id, carried[0].x, carried[0].y] != [HANDLE, 2, 1]:
		return "the piece is not in the chosen cell: %s" % [carried]
	return ""


## Real refusals from the bridge's own pickup rule, through the port the game uses. Nothing
## else reaches the weight or slot limit, so a swap of their reasons went unnoticed.
func _refusals() -> String:
	var port := WorldPort.new(GocchaExplore.scenario("pickup_refusals"))
	port.observe()
	var bag: Dictionary = port.objects.bag
	var boulder := 0
	var pebbles: Array[int] = []
	for item: Dictionary in port.objects.items:
		if item.name == "Boulder":
			boulder = item.observed_id
		elif item.name.begins_with("Pebble"):
			pebbles.append(item.observed_id)
	if not boulder or pebbles.size() != bag.max_slots + 1:
		return "expected one boulder and %d pebbles in reach, got %s" % [bag.max_slots + 1, port.objects.items]
	# The boulder alone outweighs the empty bag, which has every slot free.
	if port.query_pick_up(boulder) != "too_heavy" or port.pick_up(boulder) != "too_heavy":
		return "a boulder over the weight limit was not refused as too heavy"
	for id in pebbles.slice(0, bag.max_slots):
		if port.pick_up(id) != "":
			return "pebble %d was refused before the bag was full: %s" % [id, port.last_refusal]
	port.observe()
	if port.objects.bag.used_slots != bag.max_slots:
		return "the bag is not full after %d pebbles: %s" % [bag.max_slots, port.objects.bag]
	var before := port.objects.duplicate(true)
	# A light pebble fits the weight but no slot is left.
	if port.query_pick_up(pebbles[-1]) != "no_space" or port.pick_up(pebbles[-1]) != "no_space":
		return "a pebble for a full bag was not refused for space"
	port.observe()
	if port.objects != before:
		return "refused pickups changed the world"
	return ""
