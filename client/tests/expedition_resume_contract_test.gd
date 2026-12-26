extends SceneTree
## An expedition stopped below ground and taken up again, as the bridge tells it. One port plays
## on, the other is saved and resumed in the fight, over the body, with the loot on, and back above
## ground. Given the same orders, both have to answer and show the same all the way. Nobody in the
## game drops anything to wear yet, so the creatures here wear an armour.

const CaseRunner := preload("res://explore/tests/case_runner.gd")
const CladBeetle := preload("res://explore/tests/clad_beetle.gd")
const Driver := preload("res://explore/tests/driver.gd")
const WorldPort := preload("res://explore/world_port.gd")
const CryptByStart := preload("res://explore/tests/crypt_by_start.gd")
const TICK := GocchaExplore.TICK_USEC / 1_000_000.0
const LIMIT := 4000
## Out of sight of the creature on the road, in world units.
const AWAY := 6 * GocchaExplore.UNITS_PER_TILE
const ARMOUR := "scale_armor"

var dir := DirAccess.create_temp("resume")
var whole: WorldPort
## The same port as `whole` until the first resume.
var cut: WorldPort
var foe := 0
var loot := 0
var resumed := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await CaseRunner.run(self, [_expedition], func() -> void: pass, func(_ran: int) -> String:
		return "an expedition of %d ticks, resumed %d times" % [whole.snapshot.tick, resumed])


func _expedition() -> String:
	var failure := CladBeetle.put(dir.get_current_dir(), CladBeetle.alone_in_the_crypt())
	if failure != "":
		return failure
	whole = WorldPort.new()
	cut = whole
	whole.observe()
	for stage: Callable in [_go_below, _raise_blows, _resume, _beat, _resume, _wear, _resume, _climb, _resume,
			_set_out_again]:
		failure = stage.call()
		if failure != "":
			return "%s: %s" % [stage.get_method(), failure]
	return ""


## Saves the one that is cut and goes on from the file. Its first look has to show all there is.
func _resume() -> String:
	var path := dir.get_current_dir().path_join("journey")
	var refused := cut.save_journey(path)
	if refused != "":
		return "not saved: " + refused
	var result := WorldPort.resume_journey(path)
	if not result.has("world"):
		return "not resumed: %s" % [result]
	cut = WorldPort.new(result.world)
	resumed += 1
	whole.take_events()  # Told before the record: a resumed world starts without them.
	return _same(whole.known_land(), cut.observe())


## What both tell now, the land that changed for them included.
func _same(land: Dictionary, cut_land: Dictionary) -> String:
	var told := [whole, cut].map(func(port: WorldPort) -> Dictionary:
		return {"snapshot": port.snapshot, "objects": port.objects, "stairs": port.stairs, "events": port.take_events(),
				"ground": port.query_ground(), "body": port.query_loot(foe), "place": port.area_size()})
	told[0].land = land
	told[1].land = cut_land
	for key: String in told[0]:
		if told[0][key] != told[1][key]:
			return "%s at tick %d:\n%s\nresumed:\n%s" % [key, whole.snapshot.tick, told[0][key], told[1][key]]
	return ""


## Gives both an order or a question, which has to be answered alike.
func _both(name: StringName, arguments := []) -> Variant:
	var answer: Variant = whole.callv(name, arguments)
	if cut != whole:
		var other: Variant = cut.callv(name, arguments)
		if other != answer:
			push_error("%s%s: %s, resumed %s" % [name, arguments, answer, other])
	return answer


## What the next frame reads. It is lost once read, so it is compared here and nowhere else.
func _look() -> String:
	var land := whole.observe()
	return "" if cut == whole else _same(land, cut.observe())


func _tick() -> String:
	_both("advance", [TICK])
	return _look()


## Ticks until `done`, doing `before` ahead of each.
func _until(done: Callable, before := func() -> void: pass) -> String:
	for i in LIMIT:
		if done.call():
			return ""
		before.call()
		var failure := _tick()
		if failure != "":
			return failure
	return "nothing came of it by tick %d: %s" % [whole.snapshot.tick, whole.objects.combatants]


func _row(id: int) -> Dictionary:
	for row: Dictionary in whole.objects.combatants:
		if row.observed_id == id:
			return row
	return {}


func _use_stairs(down: bool) -> String:
	if not _both("use_stairs"):
		return "the stairs refused"
	var failure := _look()
	return failure if failure != "" or (whole.stairs.return_at != null) == down else "the stairs did not lead there"


## With the sword from the departure, round the creature on the road, to the light that marks the
## way.
func _go_below() -> String:
	for item: Dictionary in whole.objects.items:
		if item.name == "鉄製の剣" and (whole.pick_up(item.observed_id) != "" or whole.bag_action(item.observed_id, "equip") != ""):
			return "no sword in hand"
	var round_it: Vector2i = whole.objects.combatants[1].position + Vector2i(AWAY, 0)
	whole.move_to(whole.point(round_it, 0))
	whole.observe()
	var failure := _until(func() -> bool: return not whole.destination_point().is_finite())
	if failure != "":
		return failure
	whole.move_to(whole.landmark_point())
	failure = _until(func() -> bool: return whole.stairs.available, func() -> void:
		var gate := Driver.nearest_gate(whole)
		if not gate.is_empty() and whole.destination_point() != whole.point(gate.position, 0):
			whole.move_to(whole.point(gate.position, 0)))
	if failure == "":
		failure = _use_stairs(true)
	if failure == "":
		failure = _follow(CryptByStart.DOWN[0])
	return failure if failure != "" else _use_stairs(true)


## Stops the first fight with both blows on their way.
func _raise_blows() -> String:
	var failure := _follow(CryptByStart.BATS)
	if failure != "":
		return failure
	foe = whole.objects.combatants[1].observed_id
	whole.set_move(Vector2(_row(foe).position - _row(0).position).normalized())
	failure = _until(func() -> bool: return _row(foe).phase == "windup")
	whole.set_move(Vector2.ZERO)
	if failure == "" and whole.attack(foe) != "":
		failure = "no blow to raise"
	if failure == "":
		failure = _tick()
	return failure if failure != "" or _row(0).phase == "windup" else "not both blows are raised: %s" % [whole.objects.combatants]


## Both walk a sequence of waypoints on the current floor.
func _follow(way: Array) -> String:
	for at: Vector2 in way:
		var failure := _to(at)
		if failure != "":
			return failure
	return ""


## Both walk to a place on the current floor.
func _to(at: Vector2) -> String:
	_both("move_to", [Vector3(at.x, 0.0, at.y)])
	var failure := _tick()
	return failure if failure != "" else _until(func() -> bool: return whole.snapshot.player.destination == null)


func _beat() -> String:
	return _until(func() -> bool: return _row(foe).phase == "fallen", func() -> void:
		if _both("query_attack", [foe]) == "":
			_both("attack", [foe]))


func _wear() -> String:
	var offer: Dictionary = whole.query_loot(foe)
	if offer.items.size() != 1:
		return "the body offers %s" % [offer]
	loot = offer.items[0].observed_id
	if _both("loot_action", [foe, loot, "take_equip"]) != "":
		return "could not put it on: %s" % [whole.issued.back()]
	var failure := _look()
	return failure if failure != "" else _worn()


## The loot is on, and nowhere else.
func _worn() -> String:
	var places: Array = (whole.objects.bag.items + whole.objects.items).filter(func(item: Dictionary) -> bool:
		return item.observed_id == loot)
	if places.size() != 1 or not places[0].equipped or not places[0].has("gear_stats") or _row(0).armor != ARMOUR:
		return "the loot is not worn: %s, %s" % [places, _row(0)]
	return ""


func _climb() -> String:
	for below: bool in [true, false]:
		var up: Vector3 = whole.point(whole.stairs.return_at, 0)
		var failure := _to(Vector2(up.x, up.z))
		if failure != "":
			return failure
		failure = _use_stairs(below)
		if failure != "":
			return failure
	return _worn()


## Down once more, where the body still lies, and off along the road.
func _set_out_again() -> String:
	var failure := _use_stairs(true)
	if failure == "":
		failure = _follow(CryptByStart.DOWN[0])
	if failure == "":
		failure = _use_stairs(true)
	if failure == "":
		failure = _follow(CryptByStart.BATS)
	if failure == "" and _row(foe).get("phase") != "fallen":
		failure = "the beaten one does not lie there: %s" % [whole.objects.combatants]
	if failure == "":
		failure = _climb()
	_both("set_move", [Vector2(0, 1)])
	for i in 120:
		if failure == "":
			failure = _tick()
	return failure if failure != "" else _worn()
