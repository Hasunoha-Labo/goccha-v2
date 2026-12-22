extends SceneTree
## A fallen creature's things through the real bridge and WorldPort: beat the first creature in
## ordinary combat, read what its body offers, take it, save and resume. First in the game as it
## starts, where the body holds scraps of its shell, then with an armour on it, which falls beside it.
## Handles and verbs are exact types, as in pickup_handle_contract_test.

const CladBeetle := preload("res://explore/tests/clad_beetle.gd")
const HeavyCache := preload("res://explore/tests/heavy_cache.gd")
const WorldPort := preload("res://explore/world_port.gd")
const ROW := ["actions", "appearance", "count", "description", "equipped", "height", "identified", "name",
	"observed_id", "rotated", "slot", "weight_g", "width", "x", "y"]

## The same shape whatever the refusal, with nothing about what the body holds.
const REFUSED := {"reason": "unavailable", "items": [], "take_all_blocked": ""}
const EMPTIED := {"reason": "", "items": [], "take_all_blocked": ""}
const DROP := ["kind", "observed_id", "source_observed_id", "tick"]

var _path := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var dir := DirAccess.create_temp("corpse")
	_path = dir.get_current_dir().path_join("journey")
	var failed := 0
	for check: Callable in [_vocabulary, _stop, _scraps, _armour, _into_a_cell, _equip_after_resume, _crowded]:
		var failure: String = check.call()
		if failure != "":
			push_error("%s: %s" % [check.get_method(), failure])
			failed += 1
	await process_frame
	if failed > 0:
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _vocabulary() -> String:
	var expected := {
		"row_actions": ["take", "take_equip", "take_use"],
		"body_actions": ["take_all"],
		"refusals": ["fallen", "unavailable", "out_of_reach", "closed", "pulled", "no_space", "too_heavy", "no_effect"],
	}
	var actual: Dictionary = GocchaExplore.loot_vocabulary()
	if actual.size() != expected.size():
		return "unexpected vocabulary %s" % [actual]
	for key: String in expected:
		if Array(actual[key]) != expected[key]:
			return "%s: %s" % [key, actual[key]]
	return ""


## The traveller after beating the first creature bare-handed, beside its body.
func _victor() -> WorldPort:
	var port := WorldPort.new()
	port.observe()
	return _beat(port)


func _beat(port: WorldPort) -> WorldPort:
	var dt := 1.0 / port.ticks_per_second()
	var rows: Array = port.objects.combatants
	var foe: int = rows[1].observed_id
	if port.query_loot(foe) != REFUSED \
			or port.loot_action(foe, 0, "take_all") != "unavailable":
		return null
	port.set_move(Vector2(rows[1].position - rows[0].position).normalized())
	for i in 800:
		if port.query_attack(foe) == "":
			port.set_move(Vector2.ZERO)
			port.attack(foe)
		port.advance(dt)
		port.observe()
		if port.objects.combatants.size() > 1 and port.objects.combatants[1].phase == "fallen":
			return port
	return null


func _state(port: WorldPort) -> Array:
	return [port._world.snapshot(), port._world.object_snapshot(), port._world.query_loot(_body(port))]


func _body(port: WorldPort) -> int:
	return port.objects.combatants[1].observed_id


## The game as it starts: the scraps are in the body and nowhere else, one or two of them.
func _scraps() -> String:
	var port := _victor()
	if port == null:
		return "the living creature opened, or never fell"
	var failure := _take(port, "chitin_scrap", "キチンの素材片", ["take"])
	if failure != "":
		return failure
	var bag: Dictionary = port.objects.bag.items[0]
	if bag.count not in [1, 2] or not bag.identified or bag.weight_g != 180 * bag.count \
			or port.events.any(func(e: Dictionary) -> bool: return e.kind == "loot_dropped"):
		return "not one or two scraps, or they were seen to fall: %s" % [bag]
	return ""


## Every check from here on meets a creature that wears something, in a journey of its own.
func _armour() -> String:
	_path += "_armour"
	var failure := CladBeetle.put(_path.get_base_dir())
	if failure != "":
		return failure
	var port := _victor()
	if port == null:
		return "the living creature opened, or never fell"
	failure = _dropped_beside(port)
	if failure == "":
		failure = _take(port, "scale_armor", "未鑑定の鱗鎧", ["take", "take_equip"])
	return failure if failure != "" or not port.objects.bag.items[0].identified else "taking it told what it is"


## The fall announces its one drop by the row on the ground and the body it fell from, no more,
## and the body does not cover it.
func _dropped_beside(port: WorldPort) -> String:
	var fallen: Dictionary = port.objects.combatants[1]
	var drops: Array = port.events.filter(func(e: Dictionary) -> bool: return e.kind == "loot_dropped")
	if drops.size() != 1:
		return "expected one drop, got %s" % [drops]
	var keys: Array = drops[0].keys()
	keys.sort()
	if keys != DROP or typeof(drops[0].source_observed_id) != TYPE_INT \
			or drops[0].source_observed_id != fallen.observed_id or drops[0].tick != port.snapshot.tick:
		return "the drop does not come from %s: %s" % [fallen, drops[0]]
	var lying: Array = port.objects.items.filter(func(item: Dictionary) -> bool:
		return item.observed_id == drops[0].observed_id and item.visible and item.appearance == "scale_armor")
	if lying.size() != 1 or port.query_loot(fallen.observed_id).items[0].observed_id != drops[0].observed_id:
		return "the worn piece and the one on the ground are not one: %s" % [port.objects.items]
	var land: Dictionary = port.known_land()
	var cell := Vector2i((Vector2(lying[0].position) / GocchaExplore.UNITS_PER_TILE).floor())
	if Vector2(lying[0].position - fallen.position).length() < GocchaExplore.UNITS_PER_TILE * 0.5 \
			or not land.has(cell) or not land[cell].visible:
		return "the drop at %s is not beside its body %s" % [lying[0].position, fallen]
	return "" if port.query_pick_up(drops[0].observed_id) == "" else "the drop fell out of reach of the blow that caused it"


## Reads the one thing the body holds, tries every wrong way to it, saves, then takes it.
func _take(port: WorldPort, look: String, title: String, actions: Array) -> String:
	var body := _body(port)
	var before := _state(port)
	var offer: Dictionary = port.query_loot(body)
	if offer.size() != 3 or offer.reason != "" or offer.take_all_blocked != "" or offer.items.size() != 1:
		return "expected one thing, got %s" % [offer]
	var row: Dictionary = offer.items[0]
	var keys := row.keys()
	keys.sort()
	if keys != ROW:
		return "the row does not have a bag row's keys: %s" % [keys]
	if Array(row.actions) != actions or row.name != title or row.appearance != look \
			or [row.x, row.y, row.equipped, row.rotated] != [-1, -1, false, false]:
		return "unexpected row %s" % [row]
	var id: int = row.observed_id
	for value: Variant in _impostors(body) + [0, -1, 1 << 32, id, 99999]:
		if port.query_loot(value) != REFUSED \
				or port.loot_action(value, id, "take") != "unavailable":
			return "source %s %s was not refused" % [type_string(typeof(value)), value]
	for value: Variant in _impostors(id) + [0, -1, 1 << 32, body, 99999]:
		if port.loot_action(body, value, "take") != "unavailable":
			return "item %s %s was not refused" % [type_string(typeof(value)), value]
	for value: Variant in _impostors(0) + [id]:
		if port.loot_action(body, value, "take_all") != "unavailable":
			return "take_all of %s %s was not refused" % [type_string(typeof(value)), value]
	for verb: Variant in ["equip", "take_use", "TAKE", "", &"take", null, 1]:
		if port.loot_action(body, id, verb) != "unavailable":
			return "verb %s %s was not refused" % [type_string(typeof(verb)), verb]
	if _state(port) != before:
		return "a refused action changed the world"
	if port.save_journey(_path) != "":
		return "the journey was not saved beside the body"
	if port.loot_action(body, 0, "take_all") != "" or port.issued.back() != ["loot_action", [body, 0, "take_all"], ""]:
		return "take_all was refused: %s" % [port.issued.back()]
	# The port already shows it, before the next observation.
	var bag: Array = port.objects.bag.items
	if bag.size() != 1 or bag[0].observed_id != id or bag[0].equipped:
		return "the piece is not in the bag: %s" % [bag]
	for key: String in ["name", "weight_g", "description", "width", "height", "slot", "count", "appearance"]:
		if bag[0][key] != row[key]:
			return "%s changed on the way to the bag" % key
	if port.objects.items.any(func(item: Dictionary) -> bool: return item.observed_id == id):
		return "the piece is on the ground"
	if port.query_loot(body) != EMPTIED or port.loot_action(body, id, "take") != "unavailable":
		return "the emptied body still offers something"
	return ""


## The same piece lies within reach, so the ground shows it in the row the body shows, with the one
## thing the ground offers. A take may name the bag cell, there or nowhere.
func _into_a_cell() -> String:
	var port := WorldPort.new(WorldPort.resume_journey(_path).world)
	port.observe()
	var body := _body(port)
	var row: Dictionary = port.query_loot(body).items[0]
	var id: int = row.observed_id
	var ground: Dictionary = port.query_ground()
	var same: Array = ground.items.filter(func(item: Dictionary) -> bool: return item.observed_id == id)
	if ground.reason != "" or ground.take_all_blocked != "" or same.size() != 1:
		return "the ground does not show the piece: %s" % [ground]
	if Array(same[0].actions) != ["take"] or same[0].merged({"actions": row.actions}, true) != row:
		return "the ground shows %s and the body %s" % [same[0], row]
	var before := _state(port)
	for cell: Array in [[2.0, 1], [2, true], [null, null], [-1, 0], [0, -2], [256, 0]]:
		if port._world.loot_action(body, id, "take", cell[0], cell[1]) != "unavailable":
			return "cell %s was not refused" % [cell]
	for attempt: Array in [[id, "take_equip"], [0, "take_all"]]:
		if port.loot_action(body, attempt[0], attempt[1], Vector2i(2, 1)) != "unavailable":
			return "%s took a cell" % [attempt]
	if port.loot_action(body, id, "take", Vector2i(7, 0)) != "no_space" or _state(port) != before:
		return "a cell the piece hangs over the edge of: %s" % [port.issued.back()]
	if port.loot_action(body, id, "take", Vector2i(2, 1)) != "" \
			or port.issued.back() != ["loot_action", [body, id, "take"], ""]:
		return "the free cell was refused: %s" % [port.issued.back()]
	var taken := _carried(port, id)
	if [taken.x, taken.y] != [2, 1] or not port.query_loot(body).items.is_empty() \
			or port.query_ground().items.any(func(item: Dictionary) -> bool: return item.observed_id == id):
		return "the piece is not in the chosen cell alone: %s" % [taken]
	return ""


## The file was written with the armor still by the body.
func _equip_after_resume() -> String:
	var result := WorldPort.resume_journey(_path)
	if not result.has("world"):
		return "could not resume: %s" % [result]
	var port := WorldPort.new(result.world)
	port.observe()
	var body := _body(port)
	var offer: Dictionary = port.query_loot(body)
	if offer.items.size() != 1:
		return "the piece did not come back with the journey: %s" % [offer]
	var id: int = offer.items[0].observed_id
	if port.loot_action(body, id, "take_equip") != "":
		return "take_equip was refused: %s" % port.refusals.back()
	if port.objects.combatants[0].armor != "scale_armor" or port.query_loot(body).items.size() != 0:
		return "the armor is not worn: %s" % [port.objects.combatants[0]]
	# Saved after taking: the piece is in one place, and the body cannot give it again.
	if port.save_journey(_path) != "":
		return "the journey was not saved after taking"
	result = WorldPort.resume_journey(_path)
	if not result.has("world"):
		return "could not resume after taking: %s" % [result]
	port = WorldPort.new(result.world)
	port.observe()
	if port.query_loot(body) != EMPTIED:
		return "the emptied body offers something after a resume"
	for attempt: Array in [[id, "take"], [id, "take_equip"], [0, "take_all"]]:
		if port.loot_action(body, attempt[0], attempt[1]) != "unavailable":
			return "%s took from the emptied body" % [attempt]
	if port.pick_up(id) != "unavailable":
		return "the worn piece was picked up again"
	var places: Array = (port.objects.bag.items + port.objects.items).filter(func(item: Dictionary) -> bool:
		return item.appearance == "scale_armor" and item.observed_id == id)
	if places.size() != 1 or not places[0].equipped:
		return "the piece is not in exactly one place: %s" % [places]
	return ""


## Cells of the departure goods, laid so that no 2x2 square stays free: [type, x, y, rotated].
## Twelve cells are left and the creature's armor needs four.
const LAYOUT := [
	["scale_armor", 0, 2, false], ["vest", 2, 2, false], ["sword", 4, 2, true], ["salve", 7, 2, false],
	["sword", 0, 1, true], ["spear", 3, 1, true], ["whetstone", 7, 1, false]]


## The same creature, with everything packed before the fight: cells are free, but not in the
## armor's shape. Repacking makes room, and then the weight refuses, as announced.
func _crowded() -> String:
	var shipped := WorldPort.content_root
	var failure := HeavyCache.put(_path.get_base_dir())
	if failure == "":
		failure = _crowded_with_gold()
	WorldPort.content_root = shipped
	return failure


func _crowded_with_gold() -> String:
	var port := WorldPort.new()
	port.observe()
	for piece: Array in LAYOUT:
		var found: Array = port.objects.items.filter(func(item: Dictionary) -> bool:
			return item.appearance == piece[0] and port.query_pick_up(item.observed_id) == "")
		if found.is_empty():
			return "no %s at the start" % piece[0]
		var id: int = found[0].observed_id
		if port.pick_up(id) != "":
			return "could not pack %s" % piece[0]
		port.observe()
		var row := _carried(port, id)
		if row.rotated != piece[3] and port.bag_action(id, "rotate") != "":
			return "could not turn %s: %s" % [piece[0], row]
		row = _carried(port, id)
		if Vector2i(row.x, row.y) != Vector2i(piece[1], piece[2]) \
				and port.bag_action(id, "move", piece[1], piece[2]) != "":
			return "could not lay %s from %s" % [piece, row]
	port = _beat(port)
	if port == null:
		return "the laden traveller did not beat the creature"
	var body := _body(port)
	var before := _state(port)
	var offer: Dictionary = port.query_loot(body)
	if offer.reason != "" or offer.items.size() != 1 or offer.take_all_blocked != "no_space":
		return "expected a body blocked by the shape of the free cells: %s" % [offer]
	if port.objects.bag.max_slots - port.objects.bag.used_slots < 4:
		return "too few cells were free to show it"
	if port.loot_action(body, 0, "take_all") != "no_space" or _state(port) != before:
		return "take_all did not refuse as announced"
	if port.bag_action(0, "pack") != "":
		return "could not repack"
	# Now the cells allow it, and the weight does not. One of the two swords is of gold: not
	# appraised, it still shows what it weighs, so the excess is seen and told before trying.
	var bag: Dictionary = port.objects.bag
	before = _state(port)
	offer = port.query_loot(body)
	if bag.weight_g + offer.items[0].weight_g <= bag.max_weight_g or offer.take_all_blocked != "too_heavy":
		return "the shown weights should refuse it: %s of %s, %s" % [bag.weight_g, bag.max_weight_g, offer]
	if port.loot_action(body, 0, "take_all") != "too_heavy" or _state(port) != before:
		return "the weight did not refuse at the attempt as announced"
	return ""


func _carried(port: WorldPort, id: int) -> Dictionary:
	for row: Dictionary in port.objects.bag.items:
		if row.observed_id == id:
			return row
	return {}


## An approach to a body ends where the traveller is, without a goal left over.
func _stop() -> String:
	var port := WorldPort.new()
	port.observe()
	var dt := 1.0 / port.ticks_per_second()
	var from: Vector2i = port.snapshot.player.position
	if not port.move_to(port.player_point() + Vector3(0, 0, -1)):
		return "no order to stop"
	for i in 5:
		port.advance(dt)
	port.stop()
	port.observe()
	var at: Vector2i = port.snapshot.player.position
	for i in 20:
		port.advance(dt)
	port.observe()
	if at == from or port.snapshot.player.position != at or port.destination_point().is_finite():
		return "the order went on from %s to %s" % [at, port.snapshot.player]
	return ""


## Values that equal or convert to `id` without being the int handle.
func _impostors(id: int) -> Array:
	return [float(id), float(id) + 0.4, true, false, null, str(id), StringName(str(id)), Vector2i(id, 0), [id]]
