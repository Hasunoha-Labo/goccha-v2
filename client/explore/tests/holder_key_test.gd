extends "res://explore/tests/world_target_test.gd"
## G on what holds goods, on the scripted world: over generated scenes what G looks into is the one
## the ring lies around, and that is the nearest the world offers, whatever kind it is, and only
## where no thing near can be taken along: G never says that one stays while it could open something,
## and X reaches all that G could take. The rows of the world are the test's own; which of them the
## real one gives is held in crates/sim (combat/tests/sources.rs).

const HolderRing := preload("res://explore/holder_ring.gd")
const PickupHud := preload("res://explore/pickup_hud.gd")
const LISTS := ["chests", "sacks", "carts", "bodies"]
const FIRST := 50
## How often X went round among things at hand, and how often past one that stays, beside a holder.
var gone_round := 0
var gone_past := 0


## A world with things that hold goods: id -> {list, at, heading, opened, visible, pulled}. What is
## in one is in `loot`.
class Stores extends Field:
	var holders := {}

	func _rows(list: String) -> Array:
		return holders.keys().filter(func(id: int) -> bool: return holders[id].list == list).map(func(id: int) -> Dictionary:
			return holders[id].merged({"observed_id": id, "position": Vector2i(holders[id].at * UNIT), "last_seen_tick": 0}))

	func object_snapshot() -> Dictionary:
		var rows := super()
		for list: String in ["chests", "sacks", "carts"]:
			rows[list] = _rows(list)
		for body: Dictionary in _rows("bodies"):
			if body.visible:
				rows.combatants.append(body.merged({"kind": "iron_beetle", "phase": "fallen", "phase_start_tick": 0,
						"phase_end_tick": 0, "weapon": "", "armor": ""}))
		return rows

	func query_sources() -> Array[Dictionary]:
		var rows: Array[Dictionary] = []
		for id: int in holders:
			var holder: Dictionary = holders[id]
			if hp > 0 and holder.visible and not holder.pulled:
				rows.append({"observed_id": id, "position": Vector2i(holder.at * UNIT), "opened": holder.opened})
		return rows

	func query_loot(id: Variant) -> Dictionary:
		var reason := "unavailable"
		if hp == 0:
			reason = "fallen"
		elif holders.has(id) and holders[id].visible:
			reason = "pulled" if holders[id].pulled else "out_of_reach" if _distance(holders[id].at) > 1.0 \
					else "" if holders[id].opened else "closed"
		return {"reason": reason, "items": loot.get(id, []).duplicate(true) if reason == "" else [], "take_all_blocked": ""}

	## What stays behind, by id: the refusal of taking it, wherever it lies.
	func query_carry(id: Variant) -> String:
		return answers.get(id, "")

	func query_open_chest(id: Variant) -> String:
		if not holders.has(id) or not holders[id].visible or holders[id].opened:
			return "unavailable"
		return "" if _distance(holders[id].at) <= 1.42 else "out_of_reach"

	func open_chest(id: Variant) -> String:
		var answer := query_open_chest(id)
		log.append(["open_chest", id, answer])
		if answer == "":
			holders[id].opened = true
		return answer


func _cases() -> Array:
	return [_what_is_marked_is_the_nearest_and_opens, _one_of_each_kind_opens, _a_thing_comes_first,
			_no_flicker_on_the_way_past, _an_empty_one_is_passed_over_once_seen, _nothing_under_a_window_or_a_pause]


func _holder(list: String, at: Vector2, changes := {}) -> Dictionary:
	return {"list": list, "at": at, "heading": 0.0, "opened": list != "chests", "blocks": true, "visible": true, "pulled": false}.merged(changes, true)


func _goods(id: int) -> Array:
	return [LootRows.good_row(id + 100, {"name": "薬草", "weight_g": 100, "slot": "", "identified": true,
			"description": "", "appearance": "", "actions": ["take"], "width": 1, "height": 1})]


func _store(holders: Dictionary, things := {}) -> void:
	if drive != null and is_instance_valid(drive.view):
		await drive.dispose()
	field = Stores.new(ScriptedWorld.meadow(Vector2i(34, 34)), START)
	_fill(holders, things)
	drive = Driver.new(self, field, Dummy.new())
	drive.frame(0.0)
	drive.frame(0.6)
	field.log.clear()


func _fill(holders: Dictionary, things := {}) -> void:
	field.holders = holders
	field.things = things
	for id: int in holders:
		field.loot[id] = _goods(id)


func _hud() -> PickupHud:
	return drive.view.pickup


func _ring() -> HolderRing:
	return drive.view.holder_ring


## Everything the ground shows a ring for: the items' own and the one for what holds goods.
func _rings() -> Array:
	var found := []
	for id: int in field.things:
		var marker: Node3D = drive.view.objects.shown(id)
		if marker != null and marker.get_node("Body/Ring").visible:
			found.append(id)
	if _ring().visible:
		found.append("holder")
	return found


## The holder that is nearest among those `fits` takes, straight across the ground, or 0.
func _nearest(within: float) -> int:
	var best := 0
	for id: int in field.holders:
		var holder: Dictionary = field.holders[id]
		var away := field._distance(holder.at)
		if holder.visible and not holder.pulled and away <= within and (best == 0 or away < field._distance(field.holders[best].at)):
			best = id
	return best


## Whether every point of what is drawn of `id` lies inside the ring, and the ring close to it.
func _ringed(id: int) -> String:
	var faces: PackedVector3Array = _faces({"chests": drive.view.chests.shown, "sacks": drive.view.sacks.shown, "carts": drive.view.carts.shown,
			"bodies": func(of: int) -> Node3D: return drive.view.combat.creatures.get(of)}[field.holders[id].list].call(id))
	var box := _ring().mesh.get_aabb()
	var middle := Vector2(box.get_center().x, box.get_center().z)
	var radius := box.size.x * 0.5 - 0.035
	var out := 0.0
	for point in faces:
		out = maxf(out, middle.distance_to(Vector2(point.x, point.z)))
	judged[field.holders[id].list] = "%.2f of %.2f" % [out, radius]
	return "" if out <= radius and out >= radius * 0.6 else "the ring of %.2f m lies around %s of %.2f m" % [radius, field.holders[id], out]


func _what_is_marked_is_the_nearest_and_opens() -> String:
	var dice := RandomNumberGenerator.new()
	dice.seed = 120
	await _store({})
	var met := {"nothing": 0, "taken": 0, "stays": 0, "opened": 0, "opened beside what stays": 0}
	for scene in 400:
		var somewhere := func(far: float) -> Vector2:
			return START + Vector2.from_angle(dice.randf_range(-PI, PI)) * dice.randf_range(0.6, far)
		var holders := {}
		for i in dice.randi_range(0, 5):
			var list: String = LISTS[dice.randi_range(0, 3)]
			holders[FIRST + scene * 10 + i] = _holder(list, somewhere.call(4.5), {"heading": dice.randf_range(-PI, PI),
					"opened": list != "chests" or dice.randf() < 0.3, "blocks": true, "visible": dice.randf() < 0.75,
					"pulled": list == "carts" and dice.randf() < 0.5})
		var things := {}
		field.answers = {}
		# Every third time all of them lie at hand, for X to go round.
		var at_hand := dice.randf() < 0.33
		for id: int in [SWORD, HERB, ARMOR].slice(0, 3 if at_hand else maxi(dice.randi_range(-2, 3), 0)):
			things[id] = _thing("剣", somewhere.call(0.98 if at_hand else 5.0), "iron_sword")
			things[id].visible = dice.randf() < 0.8
			field.answers[id] = ["", "too_heavy", "no_space"][dice.randi_range(0, 2)]
		drive.view.orders.end()
		drive.view._put_away()
		field._position = START
		_fill(holders, things)
		drive.frame(0.0)
		drive.frame(0.0)
		var near := things.keys().filter(func(id: int) -> bool: return things[id].visible and field._distance(things[id].at) <= 3.0)
		var can := near.filter(func(id: int) -> bool: return field.answers[id] == "")
		var due := _nearest(3.0)
		var marked := _hud().marked()
		var what := "scene %d, %s, %s and %s" % [scene, holders, things, field.answers]
		# With nothing to open G means one of the things by their own order, as X leaves it.
		var allowed := [due] if near.is_empty() or can.is_empty() and due != 0 else near if due == 0 else can
		if not marked in allowed:
			return "%s: G means %d, not of %s" % [what, marked, allowed]
		if _rings() != ([] if marked == 0 else ["holder"] if holders.has(marked) else [marked]):
			return "%s: the rings are %s" % [what, _rings()]
		var failure := _x_goes_round(near, can, due)
		if failure != "":
			return "%s: %s" % [what, failure]
		marked = _hud().marked()
		field.log.clear()
		drive.view._pickup_notice = ""
		if not holders.has(marked):
			drive.tap(KEY_G)
			drive.frame(0.0)
			if marked == 0 and not field.log.is_empty() or drive.view.loot.visible:
				return "%s: with nothing to open G sent %s" % [what, field.log]
			if not _until(func() -> bool: return not drive.view.orders.active()) or marked in can and field.things.has(marked):
				return "%s: G on %d sent %s" % [what, marked, field.log]
			if marked != 0 and drive.view._pickup_notice.begins_with("拾えなかった") == (marked in can):
				return "%s: G on %d says %s" % [what, marked, drive.view._pickup_notice]
			met["nothing" if marked == 0 else "taken" if marked in can else "stays"] += 1
			continue
		failure = _ringed(due)
		if failure == "":
			failure = _opens(due)
		if failure == "":
			failure = drive.view._pickup_notice
		if failure != "":
			return "%s: %s" % [what, failure]
		met["opened" if near.is_empty() else "opened beside what stays"] += 1
	print("generated scenes: %s, X went round in %d, past what stays in %d" % [met, gone_round, gone_past])
	if gone_round < 15 or gone_past < 5:
		return "X went round in %d scenes, past what stays in %d" % [gone_round, gone_past]
	return "" if met.values().all(func(n: int) -> bool: return n >= 15) else "too few of a kind: %s" % met


## What lies at hand comes before what does not. X goes round all of it that G could mean, and comes
## back to the first; the ring goes with it. Beside something to look into, `due`, only what can be
## taken along is among them.
func _x_goes_round(near: Array, can: Array, due: int) -> String:
	var round := (can if due != 0 else near).filter(
			func(id: int) -> bool: return field.query_pick_up(id) != "out_of_reach")
	if not round.is_empty() and not _hud().marked() in round:
		return "G means %d and not one of %s at hand" % [_hud().marked(), round]
	if round.size() < 2:
		return ""
	gone_round += 1
	if due != 0 and near.any(func(id: int) -> bool: return not id in can and id > round.min() and id < round.max()):
		gone_past += 1
	var first := _hud().marked()
	var met := []
	for press in round.size():
		met.append(_hud().marked())
		drive.tap(KEY_X)
		drive.frame(0.0)
		if _rings() != [_hud().marked()]:
			return "after X the rings are %s" % [_rings()]
	met.sort()
	round.sort()
	return "" if met == round and _hud().marked() == first else "X went round %s of %s" % [met, round]


## One G, and the window on `id` opens, and no other before it.
func _opens(id: int) -> String:
	var shut: bool = not field.holders[id].opened
	drive.tap(KEY_G)
	if not _until(func() -> bool: return drive.view.loot.visible):
		return "G on %d opened nothing: %s" % [id, field.log]
	if drive.view.loot.source_id != id:
		return "G on %d opened %d" % [id, drive.view.loot.source_id]
	if _sent("open_chest") != ([["open_chest", id, ""]] if shut else []) or not _sent("pick_up").is_empty():
		return "G on %d sent %s" % [id, field.log]
	drive.frame()
	return "" if not _ring().visible else "the ring lies on under the window"


func _one_of_each_kind_opens() -> String:
	for list: String in LISTS:
		await _store({FIRST: _holder(list, START + Vector2(1.2, -2.2), {"heading": 0.4})})
		if _hud().marked() != FIRST:
			return "%s two and a half tiles off is not marked" % list
		var failure := _ringed(FIRST)
		if failure == "":
			failure = _opens(FIRST)
		if failure != "":
			return "%s: %s" % [list, failure]
		if _sent("move_to").is_empty():
			return "%s was opened from afar" % list
	return ""


## A thing that can be taken keeps G for itself anywhere G reaches, though a chest is nearer. Taken, it leaves G to the chest.
func _a_thing_comes_first() -> String:
	await _store({FIRST: _holder("chests", START + Vector2(0.0, -1.2))}, {SWORD: _thing("剣", START + Vector2(2.4, 0.0), "iron_sword")})
	if _hud().marked() != SWORD or _rings() != [SWORD]:
		return "G means %d with the rings %s" % [_hud().marked(), _rings()]
	drive.tap(KEY_G)
	if not _until(func() -> bool: return field.things.is_empty()):
		return "the thing was not taken: %s" % [field.log]
	drive.frame()
	if _hud().marked() != FIRST or _rings() != ["holder"]:
		return "after the thing G means %d with the rings %s" % [_hud().marked(), _rings()]
	field.log.clear()
	return _opens(FIRST)


## Past two on either side of the way, with steps that are never quite straight: the mark goes over
## at most once, and only to one that is clearly nearer. Where none is clearly nearer it stays.
func _no_flicker_on_the_way_past() -> String:
	var dice := RandomNumberGenerator.new()
	dice.seed = 121
	var turns := 0
	for walk in 40:
		var off := dice.randf_range(0.2, 1.4)
		var between := dice.randf_range(0.6, 2.4)
		await _store({FIRST: _holder("sacks", START + Vector2(0.0, -off)), FIRST + 1: _holder("sacks", START + Vector2(between, off))}) if walk == 0 \
				else _fill({FIRST: _holder("sacks", START + Vector2(0.0, -off)), FIRST + 1: _holder("sacks", START + Vector2(between, off))})
		var marked := 0
		var changes := 0
		for step in 160:
			field._position = START + Vector2(-2.0 + step * 0.04, 0.0) + Vector2(dice.randf_range(-0.04, 0.04), dice.randf_range(-0.04, 0.04))
			drive.frame(0.0)
			var now := _hud().marked()
			if now == marked:
				continue
			if now != 0 and marked != 0:
				changes += 1
				var gain := field._distance(field.holders[marked].at) - field._distance(field.holders[now].at)
				# Places are told in whole units.
				if gain < PickupHud.CLEARLY - 2.0 / UNIT and field._distance(field.holders[marked].at) < 3.0:
					return "walk %d went over for %.3f tiles" % [walk, gain]
			marked = now
		if changes > 1:
			return "walk %d past two %.2f apart changed the mark %d times" % [walk, between, changes]
		turns += changes
	print("40 walks past two, %d of them changed the mark, each once" % turns)
	return "" if turns >= 20 else "too few walks changed the mark: %d" % turns


## One never looked into is offered, empty or not. Once its window has shown nothing in it, G goes on
## to the next; and it is offered again once its window has shown something.
func _an_empty_one_is_passed_over_once_seen() -> String:
	for list: String in LISTS:
		await _store({FIRST: _holder(list, START + Vector2(0.0, -1.3)), FIRST + 1: _holder("sacks", START + Vector2(0.0, 2.2))})
		field.loot[FIRST] = []
		drive.frame(0.0)
		if _hud().marked() != FIRST:
			return "%s that nobody looked into is told to be empty" % list
		var told: Array[String] = []
		_hud().feedback.connect(func(message: String) -> void: told.append(message))
		drive.tap(KEY_G)
		if not _until(func() -> bool: return not told.is_empty()) or not told[0].ends_with("は空っぽだ。"):
			return "%s: %s" % [list, told]
		drive.frame()
		if _hud().marked() != FIRST + 1:
			return "%s: after an empty one G means %d" % [list, _hud().marked()]
		field.loot[FIRST] = _goods(FIRST)
		drive.frame()
		if _hud().marked() != FIRST + 1:
			return "%s: what is in it now was told without a look" % list
		drive.view._search(FIRST)
		drive.view.loot.close()
		drive.frame()
		if _hud().marked() != FIRST:
			return "%s: with goods seen in it G means %d" % [list, _hud().marked()]
	return ""


func _nothing_under_a_window_or_a_pause() -> String:
	await _store({FIRST: _holder("chests", START + Vector2(0.0, -2.0)), FIRST + 1: _holder("sacks", START + Vector2(0.5, 0.0))})
	drive.tap(KEY_TAB)
	drive.frame(0.0)
	var failure := _silent("the open bag", true)
	drive.tap(KEY_TAB)
	drive.frame(0.0)
	drive.view.loot.open_for(FIRST + 1)
	drive.frame(0.0)
	if failure == "":
		failure = _silent("a window", true)
	drive.view.loot.close()
	drive.view.port.set_paused(true)
	drive.frame(0.0)
	if failure == "":
		failure = _silent("a pause", false)
	drive.view.port.set_paused(false)
	# As for a thing out of the hand's reach: it is marked, and a key that steers keeps the walk.
	drive.hold(KEY_LEFT, true)
	drive.frame()
	if failure == "":
		failure = _silent("a key that steers", false)
	drive.hold(KEY_LEFT, false)
	drive.frame()
	field.hp = 0
	drive.frame()
	if failure == "":
		failure = _silent("a fall", true)
	return failure


func _silent(what: String, unmarked: bool) -> String:
	if _rings().is_empty() != unmarked:
		return "under %s the rings are %s" % [what, _rings()]
	field.log.clear()
	var open: bool = drive.view.loot.visible
	drive.tap(KEY_G)
	return "" if field.log.is_empty() and drive.view.loot.visible == open and not drive.view.orders.active() \
			else "under %s G sent %s" % [what, field.log]
