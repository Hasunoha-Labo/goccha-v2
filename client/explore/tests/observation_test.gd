extends SceneTree
## What the view reads of the world is always what a fresh look at it tells, whatever was done in
## between and by whom, and is built anew only when it has changed. Journeys through fights, the shop,
## the crypt and a rescue, with commands drawn at random all along the way, saved and gone on with from
## the file, and the recorded scenarios. What GocchaExplore can do is asked of the class itself: a new
## method that may change the world has to be taken here as well.

const Port := preload("res://explore/world_port.gd")
const Bag := preload("res://explore/inventory/bag_rows.gd")
const Loot := preload("res://explore/loot/loot_rows.gd")
const LootPanel := preload("res://explore/loot/loot_panel.gd")
const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const Crypt := preload("res://explore/tests/crypt_by_start.gd")
const Walk := preload("res://explore/chart/chart_walk.gd")
const Scripted := preload("res://explore/tests/scripted_world.gd")
const TICK := GocchaExplore.TICK_USEC
const UNIT := GocchaExplore.UNITS_PER_TILE
## Where the journey of Port.SEED begins [tiles].
const START := Vector2(768.5, 736.5)
## Real time in one go [µs]: none, less than a tick, a frame of 240, 120, 64, 60 and 30 a second, a stall.
const FRAMES: Array[int] = [0, 1, 4167, 8333, TICK, 16667, 33333, 600000]
## What the bridge registers so has no hold on the world to change it by: `&self` and no self at all.
const HARMLESS := METHOD_FLAG_CONST | METHOD_FLAG_STATIC
## The only others that are no commands. They keep what they told, for which the bridge has them `&mut self`.
const LOOKS: Array[String] = ["observation", "kept_loot", "kept_ground", "kept_trade", "kept_person"]
const REFUSED := {"reason": "unavailable", "items": [], "take_all_blocked": ""}

var dice := RandomNumberGenerator.new()
var port: Port
var world: GocchaExplore
var drive: Driver
var dir := DirAccess.create_temp("observation")
## How often each command changed what the view reads, and how often a look found nothing new.
var taken := {}
var looks := 0
var resumed := 0
var unchanged := 0
## The first look that was not the truth.
var wrong := ""
## The person or body the queries are about.
var other := 0
## The last fresh look, and the instances the port had then.
var _truth := []
var _held := []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Driver.game_window()
	dice.seed = 436
	await CaseRunner.run(self, [_a_journey, _a_fall, _the_scenarios, _every_command_was_taken, _nobody_can_edit_it, _stand_ins_are_asked_every_time, _windows],
			func() -> void:
				if drive != null:
					await drive.dispose(),
			func(_ran: int) -> String: return "observation: %d looks, %d of them without anything new, resumed %d times; %s" % [looks, unchanged, resumed, taken])


func _begin(on: GocchaExplore = null) -> void:
	other = 0
	_go_on_with(on if on != null else Port.begin(Port.SEED).world)


func _go_on_with(another: GocchaExplore) -> void:
	port = Port.new(another)
	world = another
	_truth = []
	port.observe()
	_look()


## What the view reads of the world, asked anew.
func _fresh() -> Array:
	return [world.snapshot(), world.object_snapshot(), world.stairs_snapshot(), world.money()]


## Compares what the port shows with a fresh look, and which instances it kept with what is new.
func _look() -> void:
	if wrong != "":
		return
	var truth := _fresh()
	port.observe()
	var last := "after %s" % [port.issued.slice(-2)]
	if [port.snapshot, port.objects, port.stairs, port.money] != truth or port.paused != truth[0].paused:
		wrong = "%s the port shows\n%s\nand not\n%s" % [last, [port.snapshot, port.objects, port.stairs, port.money], truth]
	var held := [port.snapshot.player, port.objects.combatants, port.stairs.ways, port.objects.bag, port.kept_person()]
	if not _truth.is_empty():
		looks += 1
		if truth == _truth:
			unchanged += 1
		# A command, even one that comes to nothing, may cost a new look. The bag does not.
		if truth[1].bag == _truth[1].bag and not is_same(held[3], _held[3]):
			wrong = "%s the same bag was built again" % last
		if held[4] == _held[4] and not is_same(held[4], _held[4]):
			wrong = "%s the same person was built again" % last
	_truth = truth
	_held = held
	port.observe()
	var again := [port.snapshot.player, port.objects.combatants, port.stairs.ways, port.objects.bag, port.kept_person()]
	for i in held.size():
		if not is_same(again[i], held[i]):
			wrong = "%s a second look built part %d again" % [last, i]
	if held[4] != port.person() or port.kept_ground() != port.query_ground():
		wrong = "%s the port keeps %s, %s" % [last, held[4], port.kept_ground()]
	for query: Array in [[port.kept_loot, port.query_loot], [port.kept_trade, port.query_trade]]:
		# Another question in between has the answer built anew.
		var kept: Dictionary = query[0].call(other)
		if kept != query[1].call(other) or not is_same(query[0].call(other), kept) \
				or query[0].call(0).reason != "unavailable" or query[0].call(other) != kept:
			wrong = "%s %s answers otherwise: %s" % [last, query[0].get_method(), kept]


## Time goes by. A look is kept through all that completes no tick.
func _pass(usec: int) -> void:
	var before: int = world.snapshot().tick
	if dice.randf() < 0.5:
		port.advance(usec / 1000000.0)
	else:
		world.advance(usec)
	port.observe()
	if world.snapshot().tick != before:
		taken["advance"] = taken.get("advance", 0) + 1
	elif wrong == "" and not is_same(port.snapshot.player, _held[0]):
		wrong = "%d µs without a tick built the observation again" % usec
	_look()


func _step() -> void:
	_pass(TICK)
	if dice.randf() < 0.02:
		_aside()


## Does `command` with `arguments`, through the port or past it, and looks.
func _do(command: String, arguments: Array) -> String:
	var result: Variant
	var before := _truth
	if command == "move_to" or command == "set_time_scale" or dice.randf() < 0.3:
		# What the port adds for the caller, the world wants to be told.
		var cells := [-1, -1] if command in ["pick_up", "loot_action", "trade_action"] else []
		result = world.callv(command, arguments + cells)
	else:
		result = port.callv(command, arguments)
		if command in ["bag_action", "loot_action", "trade_action", "exchange_action"] and port.objects != world.object_snapshot():
			wrong = "right after %s the port shows other objects" % [port.issued.back()]
	var refusal: String = result.reason if result is Dictionary else result if result is String \
			else "" if result == null or result == true else "refused"
	if result == null:
		refusal = port.issued.back()[2]
	_look()
	# One that leaves all as it was would not show that an old look was kept.
	if refusal == "" and _truth != before:
		taken[command] = taken.get(command, 0) + 1
	return refusal


## Saves the journey and goes on with it from the file. Neither shows in what the view reads.
func _resume() -> String:
	var path := dir.get_current_dir().path_join("journey")
	var before := [_truth, _kept()]
	var refusal := port.save_journey(path)
	port.observe()
	if refusal != "" or not is_same(port.snapshot.player, _held[0]):
		return "not saved, or not without a trace: %s" % refusal
	_look()
	var found := Port.resume_journey(path)
	if found.has("error"):
		return "not resumed: %s" % found.error
	_go_on_with(found.world)
	if wrong == "" and [_truth, _kept()] != before:
		wrong = "resumed, the port shows\n%s\nand not\n%s" % [[_truth, _kept()], before]
	resumed += 1
	return wrong


func _kept() -> Array:
	return [port.kept_person(), port.kept_ground(), port.kept_loot(other), port.kept_trade(other)]


## Something that leaves the way that is being walked as it is.
func _aside() -> void:
	match dice.randi() % 6:
		0:
			_do("set_paused", [true])
			_pass(FRAMES[dice.randi() % FRAMES.size()])
			_handle_the_bag()
			_do("set_paused", [false])
		1:
			_do("set_time_scale", [1, dice.randi_range(1, 3)])
			_pass(TICK)
			_do("set_time_scale", [1, 1])
		2:
			_handle_the_bag()
		3:
			_pass(FRAMES[dice.randi() % (FRAMES.size() - 1)])
		4:
			_do("attack", [99999])
			_do("bag_action", [99999, "drop", -1, -1])
		5:
			_do("set_crouched", [true])
			_pass(TICK)
			_do("set_crouched", [false])


func _handle_the_bag() -> void:
	var rows: Array = port.objects.bag.items
	if rows.is_empty():
		return
	var row: Dictionary = rows[dice.randi() % rows.size()]
	# What is used up or put down is missed later.
	var actions: Array = Array(row.actions).filter(func(action: String) -> bool: return action not in ["use", "drop", "teleport"])
	if not actions.is_empty():
		var to := Vector2i(dice.randi() % 8, dice.randi() % 4) if actions.has("move") else -Vector2i.ONE
		var action: String = actions[dice.randi() % actions.size()]
		_do("bag_action", [row.observed_id, action, to.x if action == "move" else -1, to.y if action == "move" else -1])


## Anything at all, wherever it leads.
func _anything(count: int) -> void:
	for i in count:
		var ids: Array = [other, 99999]
		for list: String in ["items", "chests", "combatants", "residents"]:
			ids += port.objects[list].map(func(row: Dictionary) -> int: return row.observed_id)
		var id: int = ids[dice.randi() % ids.size()]
		match dice.randi() % 11:
			0: _do("set_move", [Vector2.from_angle(dice.randf_range(-PI, PI)) * dice.randf_range(0.0, 1.5)])
			1: _do("move_to", [port.snapshot.player.position + Vector2i(dice.randi_range(-3000, 3000), dice.randi_range(-3000, 3000))])
			2: _do("stop", [])
			3: _do("set_paused", [dice.randf() < 0.3])
			4: _do("set_time_scale", [dice.randi_range(0, 2), dice.randi_range(1, 3)])
			5: _do("pick_up", [id])
			6: _handle_the_bag()
			7: _do("attack", [id])
			8: _do(["use_stairs", "rescue"][dice.randi() % 2], [])
			9: _do("set_crouched", [not port.snapshot.player.crouched])
			_: _pass(FRAMES[dice.randi() % FRAMES.size()])
	_do("set_time_scale", [1, 1])
	_do("set_paused", [false])
	_do("set_crouched", [false])
	_do("stop", [])


## The start, the creature there, the shop, the crypt and its chest.
func _a_journey() -> String:
	_begin()
	for item: Dictionary in port.objects.items:
		if _do("pick_up", [item.observed_id]) != "":
			return "%s was not taken: %s" % [item.name, wrong]
	_anything(40)
	_arm()
	var failure := _fell_it()
	if failure != "":
		return failure
	failure = _resume()
	if failure != "":
		return failure
	for row: Dictionary in port.query_loot(other).items:
		_do("loot_action", [other, row.observed_id, "take"])
	failure = _trade()
	if failure != "":
		return failure
	other = 0
	# From the store back by the start to the crypt.
	for at: Vector2 in [START] + Walk.ENTRANCE:
		if failure == "":
			failure = _go(Vector2i(at * UNIT), func() -> bool: return port.snapshot.player.destination == null)
	if not port.stairs.available:
		return "not at the crypt: %s %s" % [failure, port.snapshot.player]
	for way: Array in [Crypt.DOWN[0], Crypt.DOWN[1].slice(0, 4) + Crypt.TO_THE_CHEST]:
		if failure == "":
			failure = _do("use_stairs", [])
		if failure == "":
			failure = Crypt.go(port, way, func() -> void: _pass(8 * TICK))
		if failure != "" or wrong != "":
			return "%s %s" % [failure, wrong]
	var wooden: Array = port.objects.chests.filter(func(c: Dictionary) -> bool: return c.blocks)
	other = wooden[0].observed_id
	failure = _go(wooden[0].position, func() -> bool: return port.query_open_chest(other) == "")
	if failure != "" or _do("open_chest", [other]) != "":
		return "the chest stays shut: %s %s" % [failure, port.issued.back()]
	failure = _resume()
	if failure != "":
		return failure
	_do("loot_action", [other, 0, "take_all"])
	_anything(60)
	return wrong


## Puts on what fights best of the kit.
func _arm() -> void:
	for row: Dictionary in port.objects.bag.items.duplicate():
		if row.name in ["鉄製の剣", "鉄製の胸当て"] and not row.equipped:
			_do("bag_action", [row.observed_id, "equip", -1, -1])


func _go(to: Vector2i, there: Callable) -> String:
	_do("move_to", [to])
	for i in 4000:
		if there.call():
			_do("stop", [])
			return wrong
		if wrong != "":
			return wrong
		_step()
		if port.snapshot.player.destination == null and not there.call():
			_do("move_to", [to])
	return "never got to %s: %s" % [to, port.snapshot.player]


func _foe() -> Dictionary:
	for row: Dictionary in port.objects.combatants:
		if row.kind != "player" and other in [0, row.observed_id]:
			return row
	return {}


func _face_it() -> String:
	for i in 2000:
		if not _foe().is_empty():
			other = _foe().observed_id
			return ""
		if i % 60 == 0:
			_do("set_move", [Vector2.from_angle(dice.randf_range(-PI, PI))])
		_step()
	return "nothing to fight: %s" % wrong


func _fell_it() -> String:
	var failure := _face_it()
	for i in 4000:
		if failure != "" or wrong != "" or _foe().get("phase") == "fallen":
			break
		if port.query_attack(other) == "":
			_do("set_move", [Vector2.ZERO])
			_do("attack", [other])
		elif i % 16 == 0 and not _foe().is_empty():
			_do("move_to", [_foe().position])
		_step()
	_do("stop", [])
	return failure if failure != "" else wrong if wrong != "" \
			else "" if _foe().get("phase") == "fallen" else "it never fell: %s" % [port.objects.combatants]


func _trade() -> String:
	var way: Array[Vector2] = [START, Vector2(768.5, 754.5), Vector2(768.5, 763.5), Vector2(763.5, 763.5)]
	var leg := 0
	for i in 4000:
		if wrong != "":
			return wrong
		var near: Array = port.objects.residents.filter(func(row: Dictionary) -> bool:
			return row.visible and world.query_trade(row.observed_id).reason in ["", "out_of_reach"])
		if not near.is_empty():
			other = near[0].observed_id
			if world.query_trade(other).reason == "":
				break
			if i % 16 == 0:
				_do("move_to", [near[0].position])
		elif port.snapshot.player.destination == null:
			var town: Array = port.snapshot.entities.filter(func(each: Dictionary) -> bool: return each.get("building_role") == "general_store")
			var seen: Array = port.objects.residents.filter(func(row: Dictionary) -> bool:
				return row.visible and row.get("calling", "") == "shopkeeper")
			if not seen.is_empty():
				_do("move_to", [seen[0].position])
			elif not town.is_empty():
				_do("move_to", [town[0].position])
			elif leg < way.size():
				_do("move_to", [Vector2i(way[leg] * UNIT)])
				leg += 1
		_step()
	_do("stop", [])
	var failure := _resume()
	if failure != "":
		return failure
	var sold := 0
	for row: Dictionary in port.query_trade(other).get("bag", []):
		if sold < 2 and row.refusal == "" and _do("trade_action", [other, row.observed_id, "sell"]) == "":
			sold += 1
	for row: Dictionary in port.query_trade(other).shop:
		if row.refusal == "" and _do("trade_action", [other, row.observed_id, "buy"]) == "":
			break
	for mine: Dictionary in port.query_trade(other).bag:
		for goods: Dictionary in port.query_trade(other).shop:
			if not taken.has("exchange_action"):
				_do("exchange_action", [other, mine.observed_id, PackedInt64Array([goods.observed_id])])
	return wrong


## Stands before the creature until it is over, and is carried to the town.
func _a_fall() -> String:
	_begin()
	for item: Dictionary in port.objects.items:
		_do("pick_up", [item.observed_id])
	var failure := _face_it()
	for i in 8000:
		if failure != "" or wrong != "" or port.query_rescue().get("at_rest", false):
			break
		if i % 16 == 0 and not _foe().is_empty():
			_do("move_to", [_foe().position])
		_step()
	# Nothing happens to who lies there, however long.
	_pass(600000)
	_anything(30)
	if not taken.has("rescue"):
		_do("rescue", [])
	_anything(60)
	return failure if failure != "" else wrong


## Every recorded command and frame, one after the other.
func _the_scenarios() -> String:
	for file in DirAccess.get_files_at("res://scenarios"):
		var scenario := GocchaExplore.scenario(file.get_basename())
		if scenario == null:
			return "%s does not open" % file
		_begin(scenario)
		var before := _truth
		while not world.scenario_step().is_empty():
			_look()
			if _truth != before:
				taken["scenario_step"] = taken.get("scenario_step", 0) + 1
			before = _truth
		if wrong != "":
			return "%s: %s" % [file, wrong]
	return ""


func _every_command_was_taken() -> String:
	var names := ClassDB.class_get_method_list("GocchaExplore", true).filter(
			func(method: Dictionary) -> bool: return method.flags & HARMLESS == 0).map(
			func(method: Dictionary) -> String: return method.name)
	var gone := LOOKS.filter(func(look: String) -> bool: return look not in names)
	if not gone.is_empty():
		return "LOOKS names what GocchaExplore no longer has, or has as &self: %s" % [gone]
	var never := names.filter(func(command: String) -> bool: return command not in LOOKS and not taken.has(command))
	if not never.is_empty():
		return "GocchaExplore.%s may change the world (&mut self), but nothing here takes it to a change. Take it in a journey, or name it in LOOKS if it only reads. Taken: %s" % [
			", GocchaExplore.".join(never), taken]
	return "" if unchanged >= 100 and resumed > 0 else "%d looks without anything new, %d times resumed" % [unchanged, resumed]


## At any depth: an edit would last for as long as nothing changes. Only the outside is the port's
## own, and whatever is put into it is gone with the next look.
func _nobody_can_edit_it() -> String:
	_begin()
	for part: Dictionary in [port.snapshot, port.objects, port.stairs]:
		for key: String in part:
			var open := _open_part(part[key], key)
			if open != "":
				return open
	for part: Dictionary in [port.kept_ground(), port.kept_trade(1), port.kept_loot(1), port.kept_person()]:
		if _open_part(part, "answer") != "":
			return _open_part(part, "answer")
	port.objects["combatants"] = []
	port.snapshot.erase("tick")
	_look()
	# All else still gives copies.
	var copy := world.object_snapshot()
	copy.bag.items.clear()
	copy.clear()
	for answer: Dictionary in [port.query_ground(), port.query_trade(1), port.query_loot(1), port.person()]:
		answer.clear()
	_look()
	return wrong


func _open_part(part: Variant, path: String) -> String:
	if part is Dictionary or part is Array:
		if not part.is_read_only():
			return "%s can be edited" % path
		var inside: Array = part.values() if part is Dictionary else part
		for i in inside.size():
			var open := _open_part(inside[i], "%s/%d" % [path, i])
			if open != "":
				return open
	return ""


## A stand-in changes without telling anybody.
func _stand_ins_are_asked_every_time() -> String:
	var stage := Scripted.new(Scripted.meadow(Vector2i(12, 12)), Vector2(4.5, 4.5))
	var before := port
	port = Port.new(stage)
	for i in 40:
		match dice.randi() % 4:
			0: stage.warp(Vector2(dice.randf_range(1.0, 11.0), dice.randf_range(1.0, 11.0)))
			1: stage.time_scale = Vector2i(1, dice.randi_range(1, 4))
			2: stage.clock.minute = dice.randi() % 60
			3: port.set_paused(not port.paused)
		port.observe()
		if port.snapshot != stage.snapshot() or port.objects != stage.object_snapshot():
			return "%s and not %s" % [port.snapshot, stage.snapshot()]
	port = before
	return ""


## The folio, its page of the traveller, the quick slots and the ground's window in the game itself:
## in the very frame after a command they show the world as it is then, paused or not.
func _windows() -> String:
	drive = Driver.new(self, Port.begin(Port.SEED).world)
	port = drive.view.port
	world = port._world
	_truth = []
	await _frame(0.0)
	var ui: Control = drive.view.inventory
	var ground: LootPanel = drive.view.loot
	for item: Dictionary in port.objects.items.slice(0, 6):
		port.pick_up(item.observed_id)
	await _frame(0.0)
	drive.tap(KEY_TAB)
	ground.open_for(LootPanel.GROUND)
	for i in 160:
		if i == 80:
			ground.close()
			ui._turn_to("stats")
		var rows: Array = port.objects.bag.items
		var lying: Array = port.query_ground().items
		match dice.randi() % 5:
			0: port.set_paused(not port.paused)
			1 when not lying.is_empty(): _do("pick_up", [lying[dice.randi() % lying.size()].observed_id])
			2 when rows.size() > 2: _do("bag_action", [rows[dice.randi() % rows.size()].observed_id, "drop", -1, -1])
			3, 4: _handle_the_bag()
		await _frame([0.0, 1.0 / 240.0, 1.0 / 120.0, 1.0 / 60.0][dice.randi() % 4])
		var truth := Bag.read(world.object_snapshot().bag)
		if _told(ui.bag) != _told(truth) or ui.bag.weight_g != truth.weight_g:
			return "turn %d, after %s: the folio shows\n%s\nand not\n%s" % [i, port.issued.slice(-1), _told(ui.bag), _told(truth)]
		if ground.visible and _told(ground.loot) != _told(Loot.read(world.query_ground())):
			return "turn %d, after %s: the ground's window shows %s" % [i, port.issued.slice(-1), _told(ground.loot)]
		if ui.page == "stats" and ui._person != world.person():
			return "turn %d, after %s: the traveller's page shows %s" % [i, port.issued.slice(-1), ui._person]
		if wrong != "":
			return wrong
	return "" if ui.page == "stats" and port.query_loot(1) == REFUSED else "the page of the traveller was closed"


func _frame(seconds: float) -> void:
	drive.frame(seconds)
	await process_frame
	await process_frame


func _told(shown: RefCounted) -> Array:
	return shown.rows.map(func(row: Bag.Row) -> Array:
		return [row.id, row.name, row.count, row.cell, row.size, row.equipped, row.identified, row.actions])
