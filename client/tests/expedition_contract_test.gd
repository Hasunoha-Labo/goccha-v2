extends SceneTree
## Cross-branch expedition contracts on the real new-game path (#74, #120, #157, #153).
## The game scene and a headless port grow the same world and see the same public
## rows; malformed and stale handles change nothing; a visible windup comes before any
## damage; only the controlled row shows health; the loot is in the fallen body alone
## and taken once by its own handle; and old handles stay dead across the stairs.
## Rows are chosen by public fields and handles, never by list order or position.

const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const OwnNumbers := preload("res://explore/tests/own_numbers.gd")
const WorldPort := preload("res://explore/world_port.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
const OPPONENT_KEYS := [
	"act", "armor", "heading", "kind", "observed_id", "phase", "phase_end_tick", "phase_start_tick",
	"position", "velocity", "weapon",
]
## Added to an opponent's row only while it winds up: the ground its blow covers and any rush length.
const TELL_KEYS := ["far", "far_half", "near", "near_half", "reach", "rush_ticks"]
const CONTROLLED_KEYS := [
	"act", "armor", "heading", "hp", "kind", "max_hp", "observed_id", "phase", "phase_end_tick",
	"phase_start_tick", "position", "velocity", "weapon",
]
const COMBAT_EVENT_KEYS := ["cue", "kind", "observed_id", "tick"]
## A swing also tells what it was made with.
const SWING_EVENT_KEYS := ["cue", "kind", "observed_id", "tick", "weapon"]
## And a block how much came through all the same.
const BLOCK_EVENT_KEYS := ["cue", "kind", "observed_id", "outside", "through", "tick"]
## A piece of armour that met the blow also tells its look.
const ARMOR_EVENT_KEYS := ["cue", "kind", "observed_id", "outside", "through", "tick", "worn"]
const HURT_EVENT_KEYS := ["cue", "kind", "observed_id", "outside", "tick"]
## What a row says of a piece in the hand and on the body, field by field.
const WORDS := {
	"hand": "^勢い (?<force>\\d+)　硬さ (?<hardness>\\d+)(　もろい)?　間合い (?<reach>[\\d.]+) m　予備 (?<windup>[\\d.]+) 秒 / 硬直 (?<recovery>[\\d.]+) 秒$",
	"body": "^厚さ (?<thickness>[\\d.]+) mm　硬さ (?<hardness>\\d+)(　もろい)?$",
}
const FIGHT_TICKS := 1200
## A resting world advances this far at once, and shows a new minute well within this many strides.
const STRIDE := GocchaExplore.MAX_TICKS_PER_ADVANCE
const MINUTE_STRIDES := 400

var drive: Driver
## The opponent fought on the surface and the item it left, as handles.
var foe_id := 0
var loot_id := 0
## What the game's own body laws say about rest, read once.
var rest := _rest_laws(WorldPort.definitions()[3])


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# With numbers of the tests' own, so that the fight below ends as it says whatever the game is tuned to.
	var own := DirAccess.create_temp("own")
	var failure := OwnNumbers.put(own.get_current_dir())
	if failure != "":
		push_error(failure)
		quit(1)
		return
	# Else start as `just run` does: the default scene picks its own world.
	var view: Node3D = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)
	var cases := [
		_scene_and_headless_ports_agree,
		_malformed_handles_change_nothing,
		_mixed_bag_shows_only_what_is_known,
		_gear_stats_need_identification,
		_only_a_fed_minute_justifies_a_rise,
		_windup_precedes_damage_and_loot_is_taken_once,
		_wounds_close_only_on_the_minute,
		_old_handles_stay_dead_across_the_stairs,
	]
	await CaseRunner.run(self, cases, _finish, func(ran: int) -> String:
		return "expedition contract: %d cases, foe %d, loot %d" % [ran, foe_id, loot_id])


func _finish() -> void:
	await drive.dispose()


func _port() -> RefCounted:
	return drive.view.port


func _tick_seconds() -> float:
	return 1.0 / _port().ticks_per_second()


## The renderer must not choose a different world or send commands of its own: a port with
## no scene, given the same orders, reports the same public state every tick.
func _scene_and_headless_ports_agree() -> String:
	var port: RefCounted = _port()
	var bare := WorldPort.new()
	bare.observe()
	if bare.area_size() != port.area_size():
		return "headless port grew %s, the game %s" % [bare.area_size(), port.area_size()]
	var failure := _same_public(port, bare, "at the start")
	if failure != "":
		return failure
	var foe := _nearest_opponent(port)
	if foe.is_empty():
		return "the new game shows no opponent on the surface: %s" % [port.objects.combatants]
	var issued: int = port.issued.size()
	var toward := Vector2(foe.position - _me(port).position).normalized()
	port.set_move(toward)
	bare.set_move(toward)
	for i in 60:
		drive.frame(_tick_seconds())
		bare.advance(_tick_seconds())
		bare.observe()
		failure = _same_public(port, bare, "after %d ticks walking" % (i + 1))
		if failure != "":
			return failure
	port.set_move(Vector2.ZERO)
	if port.issued.size() != issued + 2:
		return "the scene sent commands of its own: %s" % [port.issued.slice(issued)]
	return ""


func _same_public(a: RefCounted, b: RefCounted, when: String) -> String:
	if a.snapshot.tick != b.snapshot.tick:
		return "%s the game is at tick %d, headless at %d" % [when, a.snapshot.tick, b.snapshot.tick]
	if a.snapshot.player.position != b.snapshot.player.position:
		return "%s the players stand apart: %s vs %s" % [when, a.snapshot.player.position, b.snapshot.player.position]
	for key: String in ["combatants", "items", "bag"]:
		if a.objects.get(key) != b.objects.get(key):
			return "%s public %s differ:\n%s\n%s" % [when, key, a.objects.get(key), b.objects.get(key)]
	return _rows_are_public(a)


## Only the controlled row carries health; every opponent stands on land the observer
## sees now. A remembered or hidden fighter must not be listed.
func _rows_are_public(port: RefCounted) -> String:
	var controlled := 0
	var land: Dictionary = port.known_land()
	for row: Dictionary in port.objects.combatants:
		var keys := row.keys()
		keys.sort()
		if row.observed_id == 0:
			controlled += 1
			if keys != CONTROLLED_KEYS:
				return "controlled row fields %s" % [keys]
			continue
		var expected := OPPONENT_KEYS.duplicate()
		if row.phase == "windup":
			expected.append("tell")
			expected.sort()
			var tell: Array = row.tell.keys()
			tell.sort()
			if tell != TELL_KEYS:
				return "opponent tell exposes %s" % [tell]
		if keys != expected:
			return "opponent row exposes %s" % [keys]
		var cell := Vector2i((Vector2(row.position) / UNIT).floor())
		if (port.is_below() or port.is_near(row.position)) and (not land.has(cell) or not land[cell].visible):
			return "opponent %d listed at %s, which the observer does not see" % [row.observed_id, cell]
	if controlled != 1:
		return "expected one controlled row, got %d" % controlled
	return ""


func _me(port: RefCounted) -> Dictionary:
	for row: Dictionary in port.objects.combatants:
		if row.observed_id == 0:
			return row
	return {}


func _row(port: RefCounted, id: int) -> Dictionary:
	for row: Dictionary in port.objects.combatants:
		if row.observed_id == id:
			return row
	return {}


func _nearest_opponent(port: RefCounted) -> Dictionary:
	var me := _me(port)
	var best := {}
	for row: Dictionary in port.objects.combatants:
		if row.observed_id != 0 and (best.is_empty() or Vector2(row.position).distance_to(Vector2(me.position)) \
				< Vector2(best.position).distance_to(Vector2(me.position))):
			best = row
	return best


## Wrong types, guesses, the observer itself and handles of the wrong kind are refused
## the same way and leave the world untouched, without advancing time.
func _malformed_handles_change_nothing() -> String:
	var port: RefCounted = _port()
	var world: Object = port._world
	var foe := _nearest_opponent(port)
	var item := 0
	for row: Dictionary in port.objects.items:
		item = row.observed_id
	var before := [world.snapshot(), world.object_snapshot()]
	var fighters: Array = [null, "1", str(foe.observed_id), 1.5, float(foe.observed_id), true,
		-1, 0, 1 << 32, 99999, Vector2i.ONE, [foe.observed_id], {}]
	if item != 0:
		fighters.append(item)
	for guess: Variant in fighters:
		var asked: String = world.query_attack(guess)
		var sent: String = world.attack(guess)
		if asked != "unavailable" or sent != "unavailable":
			return "attack(%s) answered %s / %s" % [var_to_str(guess), asked, sent]
	if item == 0 or world.query_pick_up(item) == "unavailable":
		return "the new game shows no supply to test pickup handles on"
	var supplies: Array = [null, str(item), float(item), item + 0.5, true, false, Vector2i.ONE,
		[item], {}, -1, 0, 1 << 32, 99999, foe.observed_id]
	for guess: Variant in supplies:
		if world.query_pick_up(guess) != "unavailable" or world.pick_up(guess, -1, -1) != "unavailable":
			return "pick_up(%s) was not refused as unavailable" % var_to_str(guess)
	if [world.snapshot(), world.object_snapshot()] != before:
		return "a refused handle changed the world"
	return ""


## A bag holding an issued sword, the departure cache's unidentified sword and a salve
## shows the cache sword under its type, totals what the rows show, and nothing the bridge
## returns names the hidden material.
func _mixed_bag_shows_only_what_is_known() -> String:
	var port: RefCounted = _port()
	var taken := {}
	for name: String in ["鉄製の剣", "未鑑定の剣", "薬草軟膏"]:
		for row: Dictionary in port.objects.items:
			if row.visible and row.name == name:
				taken[name] = row.observed_id
				break
		if not taken.has(name):
			return "no %s among the departure supplies" % name
		var failure := _reach_and_take(taken[name])
		if failure != "":
			return "%s: %s" % [name, failure]
	var rows := {}
	var total := 0
	for row: Dictionary in port.objects.bag.items:
		rows[row.observed_id] = row
		total += row.weight_g
	if port.objects.bag.weight_g != total:
		return "bag total %d is not the sum %d of its rows" % [port.objects.bag.weight_g, total]
	var cache: Dictionary = rows[taken["未鑑定の剣"]]
	var issued: Dictionary = rows[taken["鉄製の剣"]]
	if cache.identified or cache.name != "未鑑定の剣" or cache.appearance != issued.appearance:
		return "the unidentified sword shows more than its type: %s" % [cache]
	var shown := var_to_str([port._world.snapshot(), port._world.object_snapshot()])
	for word: String in _cache_material():
		if shown.contains(word):
			return "the bridge names the hidden material"
	return ""


## The id and the bare label of what the shipped cache sword is made of.
func _cache_material() -> Array[String]:
	var read := func(file: String) -> Dictionary:
		return JSON.parse_string(FileAccess.get_file_as_string(WorldPort.content_root.path_join(file)))
	var cache: Dictionary = read.call("content/departure/departure.json").goods.filter(
			func(good: Dictionary) -> bool: return good.has("gear") and not good.gear.labelled)[0].gear
	var material: Dictionary = read.call("content/materials/materials.json").records.filter(
			func(record: Dictionary) -> bool: return record.id == cache.material)[0]
	return [material.id, material.name.trim_suffix("製")]


## The numbers of a piece as the same row says them in words, by field, and how far each may be off
## as those are rounded.
func _in_words(row: Dictionary) -> Dictionary:
	var said := RegEx.create_from_string(WORDS[row.slot]).search(row.description)
	if said == null:
		return {}
	var rounding := 0.005
	var numbers := {"hardness": [said.get_string("hardness").to_float(), 0.0]}
	if row.slot == "body":
		numbers.thickness = [said.get_string("thickness").to_float() * 100.0, 0.001]
		return numbers
	numbers.force = [said.get_string("force").to_float(), 0.0]
	numbers.reach = [said.get_string("reach").to_float() * UNIT, rounding * UNIT + 0.001]
	for part: String in ["windup", "recovery"]:
		var ticks: float = _port().ticks_per_second()
		numbers[part + "_ticks"] = [said.get_string(part).to_float() * ticks, rounding * ticks + 0.001]
	return numbers


## Rows carry gear_stats only for gear their holder has identified, with exactly the fields
## of its slot as integers, the same as the row says in words. Putting on another piece changes no
## other row's numbers, and knowing a piece changes nothing of its weight. Plays its own new game
## without a scene, so the fight below starts as before.
func _gear_stats_need_identification() -> String:
	var port := WorldPort.new()
	port.observe()
	var ids := {}
	for name: String in ["鉄製の剣", "鉄製の槍", "鉄製の胸当て", "鉄製の鱗鎧", "未鑑定の剣", "薬草軟膏"]:
		for row: Dictionary in port.objects.items:
			if row.visible and row.name == name:
				ids[name] = row.observed_id
				break
		if not ids.has(name):
			return "no %s among the departure supplies" % name
		var taken: String = port.pick_up(ids[name])
		if taken != "":
			return "%s: %s" % [name, taken]
		port.observe()
	var stats := {}
	var weights := {}
	for name: String in ids:
		var row := _carried(port, ids[name])
		stats[name] = null if name in ["未鑑定の剣", "薬草軟膏"] else row.get("gear_stats", {})
		weights[name] = row.get("weight_g")
	var slot := DirAccess.create_temp("gear")
	var path := slot.get_current_dir().path_join("旅.goccha")
	var failure := _rows_show(port, ids, stats)
	if failure == "":
		failure = _rows_survive_the_save(port, path, ids, stats)
	if failure != "":
		return "before wearing anything: " + failure
	# Wearing the cache sword identifies it. Going back to the issued one keeps it known.
	for name: String in ["鉄製の剣", "鉄製の鱗鎧", "未鑑定の剣", "鉄製の剣"]:
		var worn: String = port.bag_action(ids[name], BagContract.EQUIP)
		if worn != BagContract.ACCEPTED:
			return "could not wear %s: %s" % [name, worn]
		if name == "未鑑定の剣":
			stats[name] = _carried(port, ids[name]).get("gear_stats", {})
		failure = _rows_show(port, ids, stats)
		if failure != "":
			return "wearing %s: %s" % [name, failure]
		if _carried(port, ids[name]).weight_g != weights[name]:
			return "wearing %s changed its weight from %s" % [name, weights[name]]
	failure = _rows_survive_the_save(port, path, ids, stats)
	return "" if failure == "" else "with the cache sword known: " + failure


func _rows_survive_the_save(port: RefCounted, path: String, ids: Dictionary, stats: Dictionary) -> String:
	var saved: String = port.save_journey(path)
	if saved != "":
		return "could not save: " + saved
	var result: Dictionary = WorldPort.resume_journey(path)
	if not result.has("world"):
		return "could not resume: %s" % [result]
	var resumed := WorldPort.new(result.world)
	resumed.observe()
	if resumed.objects != port.objects:
		return "resuming changed the objects:\n%s\n%s" % [port.objects, resumed.objects]
	return _rows_show(resumed, ids, stats)


## `stats` maps each taken item to its expected gear_stats, or null for an absent key.
func _rows_show(port: RefCounted, ids: Dictionary, stats: Dictionary) -> String:
	for name: String in stats:
		var row := _carried(port, ids[name])
		if row.is_empty():
			return "%s has not one bag row" % name
		if stats[name] == null:
			if row.has("gear_stats"):
				return "%s exposes %s" % [name, row.gear_stats]
			continue
		if row.get("gear_stats") != stats[name]:
			return "%s shows %s, not %s" % [name, row.get("gear_stats"), stats[name]]
		var words := _in_words(row)
		if words.is_empty() or words.size() != row.gear_stats.size():
			return "%s shows %s and says '%s'" % [name, row.gear_stats, row.description]
		for field: String in words:
			var value: Variant = row.gear_stats.get(field)
			if typeof(value) != TYPE_INT or absf(value - words[field][0]) > words[field][1]:
				return "the %s of %s is %s, and the row says '%s'" % [field, name, value, row.description]
	return ""


## The one row of the bag for that handle, or {}.
func _carried(port: RefCounted, id: int) -> Dictionary:
	var rows: Array = port.objects.bag.items.filter(func(r: Dictionary) -> bool: return r.observed_id == id)
	return rows[0] if rows.size() == 1 else {}


## The rest rows of a body law table: every how many world minutes, how much, in which tiers.
func _rest_laws(text: String) -> Dictionary:
	var laws := {"tiers": []}
	for line: String in text.split("\n"):
		var row := line.split("\t")
		if row[0] == "hp_regen":
			laws.minutes = int(row[1])
			laws.points = int(row[2])
		elif row[0] == "tier" and row[3] == "1":
			laws.tiers.append(row[1])
	return laws


## The points due between two observations at most one shown minute apart.
func _recovery_due(laws: Dictionary, before: Dictionary, after: Dictionary) -> int:
	var clock: Dictionary = after.clock
	if clock == before.clock or before.vitals.hunger_tier not in laws.tiers:
		return 0
	# These runs stay within the first month.
	var minute: int = ((clock.day - 1) * 24 + clock.hour) * 60 + clock.minute
	return laws.points if minute % laws.minutes == 0 else 0


## "" when health rose by exactly the rest that was due.
func _unjustified_rise(laws: Dictionary, before: Dictionary, after: Dictionary, hp: int, now: int, max_hp: int) -> String:
	var due := mini(_recovery_due(laws, before, after), max_hp - hp)
	return "" if now - hp == due else "health went from %d to %d at tick %d with %d due" % [hp, now, after.tick, due]


## The rule the fight below relies on, on both of its sides: that fight may never need it.
## Laws of its own, unlike the shipped ones, so tuning those cannot pass or fail this.
func _only_a_fed_minute_justifies_a_rise() -> String:
	var laws := _rest_laws("tier\tnormal\t350\t1\t0\t0\ntier\thungry\t120\t0\t1\t0\nhp_regen\t2\t3\n")
	var at := func(minute: int, tier: String) -> Dictionary:
		return {"tick": 0, "clock": {"day": 1, "hour": 1, "minute": minute}, "vitals": {"hunger_tier": tier}}
	# Minute before and after, tier, health before and after of 36, and whether that is due.
	for case: Array in [
		[3, 4, "normal", 25, 28, true], [3, 4, "normal", 35, 36, true],
		[3, 4, "normal", 25, 26, false], [3, 4, "normal", 25, 29, false],
		[2, 3, "normal", 25, 28, false], [4, 4, "normal", 25, 28, false],
		[3, 4, "hungry", 25, 28, false], [3, 4, "normal", 36, 37, false],
	]:
		var told := _unjustified_rise(laws, at.call(case[0], case[2]), at.call(case[1], case[2]), case[3], case[4], 36)
		if (told == "") != case[5]:
			return "%s was judged '%s'" % [case, told]
	return ""


## Steer by observation only. Damage to the observer must follow a windup that was
## visible earlier, health rises only as a fed rest is due, max health stays put, the
## opponent never shows health, and its fall leaves nothing on the floor: what it holds is
## asked of its body and taken once by its handle.
func _windup_precedes_damage_and_loot_is_taken_once() -> String:
	var port: RefCounted = _port()
	var foe := _nearest_opponent(port)
	foe_id = foe.observed_id
	var floor_before := _floor_ids(port)
	var bag_before := _bag_ids(port)
	var me := _me(port)
	var max_hp: int = me.max_hp
	var hp: int = me.hp
	var windup_seen := false
	var hurt_ticks := []
	var last_tick: int = port.snapshot.tick
	var damaged := 0
	var swings := 0
	for i in FIGHT_TICKS:
		var row := _row(port, foe_id)
		if row.is_empty():
			return "the opponent left sight mid-fight at tick %d" % port.snapshot.tick
		if row.phase == "fallen":
			break
		if row.phase == "windup":
			windup_seen = true
		var reach: String = port.query_attack(foe_id)
		if reach == "":
			port.set_move(Vector2.ZERO)
			if port.attack(foe_id) != "":
				return "attack refused right after query allowed it"
			swings += 1
		elif reach == "out_of_reach" and row.phase != "windup":
			port.set_move(Vector2(row.position - _me(port).position).normalized())
		else:
			port.set_move(Vector2.ZERO)
		var previous: Dictionary = port.snapshot
		drive.frame(_tick_seconds())
		for event: Dictionary in port.events:
			if event.get("kind") != "combat" or event.tick <= last_tick:
				continue
			var keys := event.keys()
			keys.sort()
			var block := ARMOR_EVENT_KEYS if event.has("worn") else BLOCK_EVENT_KEYS
			if keys != {"swing": SWING_EVENT_KEYS, "block": block, "hurt": HURT_EVENT_KEYS}.get(event.get("cue"), COMBAT_EVENT_KEYS) or not event.observed_id in [0, foe_id]:
				return "combat event exposes %s" % [event]
			if event.cue == "hurt" and event.observed_id == 0:
				hurt_ticks.append(event.tick)
		last_tick = port.snapshot.tick
		var failure := _rows_are_public(port)
		if failure != "":
			return failure
		me = _me(port)
		if me.max_hp != max_hp:
			return "max health changed from %d to %d" % [max_hp, me.max_hp]
		if me.hp < hp:
			damaged += 1
			if not windup_seen:
				return "health fell at tick %d before any visible windup" % last_tick
			if hurt_ticks.is_empty() or hurt_ticks.back() <= previous.tick:
				return "health fell at tick %d without a hurt cue that tick (%s)" % [last_tick, hurt_ticks]
		elif me.hp > hp:
			failure = _unjustified_rise(rest, previous, port.snapshot, hp, me.hp, max_hp)
			if failure != "":
				return failure
		hp = me.hp
		if me.phase == "fallen":
			return "the observer fell (hp %d) after %d swings; tuning or targeting changed" % [hp, swings]
	var gone := _row(port, foe_id)
	if not gone.is_empty() and gone.phase != "fallen":
		return "the opponent stood after %d ticks and %d swings" % [FIGHT_TICKS, swings]
	if damaged == 0 or hurt_ticks.size() != damaged:
		return "expected a hurt cue for every loss: %d losses, cues %s" % [damaged, hurt_ticks]
	# The fallen opponent is no target, now or a frame later.
	drive.frame(0.0)
	for when in ["fallen", "next frame"]:
		var before := [port._world.snapshot(), port._world.object_snapshot()]
		if port.query_attack(foe_id) == "" or port.attack(foe_id) == "":
			return "the fallen opponent is still a target (%s)" % when
		if [port._world.snapshot(), port._world.object_snapshot()] != before:
			return "attacking the fallen opponent changed the world (%s)" % when
		drive.frame(_tick_seconds())
	var new_items := []
	for id: int in _floor_ids(port):
		if not floor_before.has(id):
			new_items.append(id)
	if not new_items.is_empty() or not _drops(port).is_empty():
		return "the fall left %s on the floor and announced %s" % [new_items, _drops(port)]
	var falls: Array = port.events.filter(func(e: Dictionary) -> bool: return e.get("cue") == "fall")
	if falls.size() != 1 or falls[0].observed_id != foe_id:
		return "expected one fall of %d, got %s" % [foe_id, falls]
	var failure := _reach_the_body()
	if failure != "":
		return failure
	var offer: Dictionary = port.query_loot(foe_id)
	if offer.reason != "" or offer.items.size() != 1:
		return "the body should hold one thing: %s" % [offer]
	loot_id = offer.items[0].observed_id
	if _bag_ids(port).has(loot_id) or _row(port, loot_id).size() != 0 or _floor_ids(port).has(loot_id):
		return "the loot handle is shared with the bag, a fighter or the floor"
	failure = "" if port.loot_action(foe_id, loot_id, "take") == "" else "the body kept its loot: %s" % [port.issued.back()]
	drive.frame(0.0)
	if failure != "":
		return failure
	var bag := _bag_ids(port)
	if bag.size() != bag_before.size() + 1 or bag.count(loot_id) != 1:
		return "bag %s after taking %d (was %s)" % [bag, loot_id, bag_before]
	if _floor_ids(port).has(loot_id):
		return "the taken loot is still listed on the floor"
	if port.query_pick_up(loot_id) != "unavailable" or port.loot_action(foe_id, loot_id, "take") != "unavailable":
		return "the loot could be taken twice"
	if _bag_ids(port).size() != bag.size():
		return "a refused second pickup changed the bag"
	print("surface fight: foe %d fell after %d swings, %d hurt cues, hp %d/%d, loot %d" % [
		foe_id, swings, hurt_ticks.size(), hp, max_hp, loot_id])
	return _disjoint(port)


## Standing still after the fight, the wound stays as it is until a rest is due, however the
## laws space them: one of the next `rest.minutes` shown minutes must give it.
func _wounds_close_only_on_the_minute() -> String:
	var port: RefCounted = _port()
	port.set_move(Vector2.ZERO)
	var me := _me(port)
	var hp: int = me.hp
	if hp >= me.max_hp:
		return "the fight left no wound to rest"
	var minutes := 0
	var strides := 0
	while minutes < rest.minutes and strides < MINUTE_STRIDES:
		var previous: Dictionary = port.snapshot
		port.advance(STRIDE * _tick_seconds())
		port.observe()
		var now: int = _me(port).hp
		var failure := _unjustified_rise(rest, previous, port.snapshot, hp, now, me.max_hp)
		if failure != "":
			return failure
		if now > hp:
			drive.frame(0.0)
			print("rest: hp %d -> %d by tick %d" % [hp, now, port.snapshot.tick])
			return ""
		strides += 1
		if port.snapshot.clock != previous.clock:
			minutes += 1
			strides = 0
	return "no rest in %d shown minutes, %d strides into the next" % [minutes, strides]


## The loot_dropped events the port logged.
func _drops(port: RefCounted) -> Array:
	return port.events.filter(func(e: Dictionary) -> bool: return e.get("kind") == "loot_dropped")


func _reach_the_body() -> String:
	var port: RefCounted = _port()
	return _walk_to(_row(port, foe_id).position, func() -> String: return port.query_loot(foe_id).reason)


func _reach_and_take(id: int) -> String:
	var port: RefCounted = _port()
	var item: Dictionary = port.objects.items.filter(func(row: Dictionary) -> bool: return row.observed_id == id)[0]
	var failure := _walk_to(item.position, port.query_pick_up.bind(id))
	if failure != "":
		return failure
	var reason: String = port.query_pick_up(id)
	if reason != "":
		return "it cannot be taken: %s" % reason
	if port.pick_up(id) != "":
		return "pickup refused after the query allowed it"
	drive.frame(0.0)
	return ""


## Walks until the query answers anything but "out_of_reach".
func _walk_to(at: Vector2i, query: Callable) -> String:
	if query.call() == "out_of_reach":
		if not _port().move_to(Vector3(at.x, 0, at.y) / UNIT):
			return "could not order a walk"
		for i in 600:
			drive.frame(_tick_seconds())
			if query.call() != "out_of_reach":
				break
	return ""


func _floor_ids(port: RefCounted) -> Array:
	var ids := []
	for row: Dictionary in port.objects.items:
		if row.visible:
			ids.append(row.observed_id)
	return ids


func _bag_ids(port: RefCounted) -> Array:
	var ids := []
	for row: Dictionary in port.objects.bag.items:
		ids.append(row.observed_id)
	return ids


## No handle is in two places at once.
func _disjoint(port: RefCounted) -> String:
	var bag := _bag_ids(port)
	var seen := {}
	for id: int in bag:
		if seen.has(id):
			return "bag lists %d twice" % id
		seen[id] = true
	for row: Dictionary in port.objects.items:
		if seen.has(row.observed_id):
			return "%d is both on the floor and in the bag" % row.observed_id
	for row: Dictionary in port.objects.combatants:
		if row.observed_id != 0 and seen.has(row.observed_id):
			return "%d is both a fighter and a bag item" % row.observed_id
	return ""


func _stairs(unicode: int) -> void:
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.physical_keycode = KEY_COMMA if unicode == 60 else KEY_PERIOD
		key.shift_pressed = true
		key.unicode = unicode
		key.pressed = pressed
		root.push_input(key)
	drive.frame(0.0)


## Below, the surface handles mean nothing: the fallen opponent cannot be struck through
## its old handle, the loot stays in the bag under its handle and is not on any floor,
## and coming back neither restores the opponent nor lays the loot down again.
func _old_handles_stay_dead_across_the_stairs() -> String:
	var port: RefCounted = _port()
	var gate := Vector2.INF
	var marker: Vector3 = port.landmark_point()
	var seen := Driver.nearest_gate(port)
	if not seen.is_empty():
		gate = Vector2(seen.position) / UNIT
	if not gate.is_finite():
		if not marker.is_finite():
			return "neither the entrance nor the guide is visible after the fight"
		var walked := drive.walk_to(Vector2(drive.here().x, marker.z + 4.0), func() -> String: return "")
		if walked != "":
			return "walking towards the guide: " + walked
		seen = Driver.nearest_gate(port)
		if not seen.is_empty():
			gate = Vector2(seen.position) / UNIT
	if not gate.is_finite():
		return "no visible entrance"
	var walk := drive.walk_to(gate, func() -> String: return "")
	if walk != "" or not port.stairs.available:
		return "could not reach the entrance " + walk
	var surface_floor := _floor_ids(port)
	var bag := _bag_ids(port)
	_stairs(62)
	if port.stairs.return_at == null:
		return "the stairs did not take the observer down"
	var below := _nearest_opponent(port)
	for row: Dictionary in port.objects.combatants:
		if row.observed_id == foe_id:
			return "the surface handle %d names a fighter below" % foe_id
	var before := [port._world.snapshot(), port._world.object_snapshot()]
	for id: int in [foe_id, loot_id]:
		if port.query_attack(id) != "unavailable" or port.attack(id) != "unavailable":
			return "old handle %d is a target below" % id
		if port.query_pick_up(id) != "unavailable":
			return "old handle %d can be picked up below" % id
	if [port._world.snapshot(), port._world.object_snapshot()] != before:
		return "an old handle changed the floor below"
	if _bag_ids(port) != bag or _floor_ids(port).has(loot_id):
		return "the loot changed handle or lies below: bag %s, floor %s" % [_bag_ids(port), _floor_ids(port)]
	var failure := _disjoint(port)
	if failure != "":
		return failure
	_stairs(60)
	if port.stairs.return_at != null:
		return "the stairs did not bring the observer back"
	drive.frame(_tick_seconds())
	if not _row(port, foe_id).is_empty():
		return "the defeated opponent came back on the surface"
	for row: Dictionary in port.objects.combatants:
		if row.observed_id != 0:
			return "a surface opponent appeared after the return: %s" % [row]
	if _bag_ids(port) != bag or _floor_ids(port).has(loot_id):
		return "after the return the loot changed: bag %s, floor %s" % [_bag_ids(port), _floor_ids(port)]
	for id: int in _floor_ids(port):
		if not surface_floor.has(id):
			return "the return laid a new floor sighting %d (before %s)" % [id, surface_floor]
	if not _drops(port).is_empty():
		return "the stairs announced a drop: %s" % [_drops(port)]
	print("stairs: below opponent %s, old handles %d/%d refused, bag %s kept" % [
		below.get("observed_id", "none"), foe_id, loot_id, bag])
	return _disjoint(port)
