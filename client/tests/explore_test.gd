extends SceneTree
## Drives GocchaExplore through its whole surface the way a realtime client
## does: analog held movement, frame deltas, pause, slowed time, events,
## per-frame snapshots and land deltas merged on the client.

const SEED := 7
const SNAPSHOT_KEYS := ["clock", "entities", "land_revision", "near_units", "paused", "player", "tick", "time_scale", "vitals"]
const TICKS_PER_SECOND := 64
## By how much a tick changes the traveller's speed [m/s].
const GAIN := 2.4 / 0.4 / TICKS_PER_SECOND
## The ticks in which the traveller comes round to any way, straight behind them included: 14 rad/s at
## most, taken up and given back by 140 rad/s2. Those in which they then are at full speed at the latest.
const COMES_ROUND := 22
const AT_FULL_SPEED := COMES_ROUND + 26
const PLAYER_KEYS := ["bound", "cell", "crouched", "destination", "elevation", "facing", "momentum", "move", "position", "requested_destination", "step_permille", "velocity"]
const LAND_KEYS := ["corners", "feature", "ground", "visible"]
const AFAR_LAND_KEYS := ["afar", "corners", "feature", "ground", "visible"]
const ENTITY_KEYS := ["cell", "id", "kind", "last_seen_tick", "position", "visible"]
const FIXTURE_GROUNDS := ["grass", "road", "dirt", "water", "rock", "stone"]
## A generated town is paved. The hand-made lands have no town.
const GROUNDS := FIXTURE_GROUNDS + ["cartway", "footway"]
const FEATURES := ["", "tree", "house", "fence", "stones", "landmark", "entrance"]
const KINDS := ["landmark", "dungeon_entrance"]
const FIXTURE_SIZE := Vector2i(48, 40)
const START := Vector2i(4, 34)
## The dungeon entrance's tile, which the character has not seen at the start.
const ENTRANCE := Vector2i(8, 5)
## Corner cells of the shortest walkable route from the start to the
## entrance, found by the sim tests' breadth-first search over the fixture.
const ROUTE: Array[Vector2i] = [
	Vector2i(43, 34), Vector2i(43, 18), Vector2i(16, 18), Vector2i(16, 6),
	Vector2i(11, 6), Vector2i(11, 5), Vector2i(8, 5),
]
## Steering: a waypoint is reached within ARRIVE units; closer than SLOW
## units the move shortens so a frame of several ticks cannot overshoot.
const ARRIVE := 4.0
const SLOW := 96.0


## Converts float frame deltas to integer microseconds, rounding the running
## total so no fraction is lost between frames. Clients should do the same.
class FrameClock:
	var elapsed := 0.0
	var sent := 0

	func usec(delta: float) -> int:
		elapsed += delta
		var total := int(round(elapsed * 1_000_000.0))
		var step := total - sent
		sent = total
		return step


## What a client keeps between frames: the merged land and its revision.
class LandCache:
	var cells := {}
	var revision := 0

	## Asks for land only when the snapshot says it changed.
	func update(world: GocchaExplore, view: Dictionary) -> int:
		if view.land_revision == revision:
			return 0
		var delta := world.land(revision)
		cells.merge(delta, true)
		revision = view.land_revision
		return delta.size()


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var checks := [
		_start, _seeded_region, _snapshot_isolation, _object_snapshot, _commands, _pause, _slowed_time,
		_advance_bound, _walk_and_replay, _frame_rate, _travel, _travel_orders, _replacement,
		_hostile_inputs, _velocity, _fence_pacing, _seeded_terrain,
	]
	var failed := 0
	for check in checks:
		var failure: String = check.call()
		if failure != "":
			push_error("%s: %s" % [check.get_method(), failure])
			failed += 1
	# Cases report failures by returning them; this is the only verdict.
	# Should a case quit by itself, that takes effect within these frames,
	# before the verdict could overwrite its exit code.
	await process_frame
	await process_frame
	if failed > 0:
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _start() -> String:
	var world := GocchaExplore.frontier(SEED)
	var view := world.snapshot()
	if _keys(view) != SNAPSHOT_KEYS or _keys(view.player) != PLAYER_KEYS:
		return "unexpected snapshot shape %s" % [view]
	if view.vitals != null:
		return "a world without vitals laws reported a body %s" % [view.vitals]
	if view.player.velocity != Vector2.ZERO:
		return "new world inherited velocity"
	if view.tick != 0 or view.paused or view.time_scale != Vector2i(1, 1):
		return "unexpected initial time %s" % [view]
	if view.player.cell != START or view.player.cell != view.player.position / GocchaExplore.UNITS_PER_TILE:
		return "player cell does not match position units %s" % [view.player]
	if view.player.move != Vector2.ZERO or view.player.facing != PI or view.player.destination != null:
		return "the player should stand still facing north %s" % [view.player]
	var land := world.land(0)
	if land.is_empty() or land.size() >= FIXTURE_SIZE.x * FIXTURE_SIZE.y / 4:
		return "the start should reveal some land, not most of it: %d" % land.size()
	for cell in land:
		var entry: Dictionary = land[cell]
		var expected := AFAR_LAND_KEYS if entry.get("afar", false) else LAND_KEYS
		if _keys(entry) != expected or not entry.ground in FIXTURE_GROUNDS or not entry.feature in FEATURES:
			return "unexpected land entry %s %s" % [cell, entry]
		var c: Vector4i = entry.corners
		if mini(mini(c.x, c.y), mini(c.z, c.w)) < 0 \
				or maxi(maxi(c.x, c.y), maxi(c.z, c.w)) > GocchaExplore.MAX_HEIGHT_STEPS:
			return "corner heights out of range %s %s" % [cell, entry]
	if not land.has(START) or not land[START].visible:
		return "the player's own cell is not visible"
	if view.player.elevation != _ground(land[START].corners, START, view.player.position):
		return "player elevation does not lie on the known ground"
	var landmark := _entity(view, "landmark")
	if landmark.is_empty() or _keys(landmark) != ENTITY_KEYS or not landmark.visible:
		return "the landmark is not noticed from the start"
	if not land.has(landmark.cell) or land[landmark.cell].feature != "landmark" or not land[landmark.cell].get("afar", false):
		return "the landmark's cell is not known afar land"
	for entity in view.entities:
		if not entity.kind in KINDS:
			return "unexpected entity kind %s" % [entity]
	if not _entity(view, "dungeon_entrance").is_empty():
		return "the entrance leaked before it was perceived"
	for cell in land:
		if land[cell].feature == "entrance":
			return "land at the entrance leaked before it was perceived"
	return ""


func _snapshot_isolation() -> String:
	var world := GocchaExplore.frontier(SEED)
	var view := world.snapshot()
	var land := world.land(0)
	var original := view.duplicate(true)
	var original_land := land.duplicate(true)
	view.entities.clear()
	view.player.position = Vector2i(-1, -1)
	view.entities.append({"id": 99, "kind": "dungeon_entrance"})
	view.paused = true
	land.clear()
	if world.snapshot() != original or world.land(0) != original_land:
		return "editing a snapshot or land changed the world"
	# Twin: a command does change what the next snapshot shows.
	world.set_paused(true)
	if world.snapshot() == original:
		return "snapshots do not reflect commands"
	return ""


func _object_snapshot() -> String:
	var world := GocchaExplore.frontier(SEED)
	var view := world.object_snapshot()
	if _keys(view) != ["bag", "carts", "chests", "combatants", "items", "residents", "sacks"] or _keys(view.bag) != [
			"items", "max_slots", "max_weight_g", "used_slots", "weight_g"]:
		return "unexpected object snapshot shape %s" % [view]
	if view.items != [] or view.residents != [] or view.bag.items != [] \
			or view.bag.used_slots != 0 or view.bag.weight_g != 0:
		return "unexpected objects in the empty fixture"
	var before := world.snapshot()
	var land := world.land(0)
	var original := view.duplicate(true)
	view.items.append({"observed_id": 1})
	view.residents.append({"observed_id": 2})
	view.bag.items.append({"observed_id": 3})
	view.bag.weight_g = 12
	if world.object_snapshot() != original:
		return "editing the returned objects changed the world"
	for guess in [-1, 0, 1, 2, 3, (1 << 32) - 1, 1 << 32]:
		if world.query_pick_up(guess) != "unavailable":
			return "query disclosed an unknown target"
		if world.object_snapshot() != original or world.snapshot() != before or world.land(0) != land:
			return "query mutated the world"
		if world.pick_up(guess, -1, -1) != "unavailable":
			return "command disagreed with query"
		if world.object_snapshot() != original or world.snapshot() != before or world.land(0) != land:
			return "rejected pick up mutated the world"
	return ""


func _commands() -> String:
	var world := GocchaExplore.frontier(SEED)
	if world.set_move(Vector2(0.6, -0.8)) != "" or world.set_time_scale(1, 2) != "":
		return "valid commands were refused"
	var clock := FrameClock.new()
	for i in 20:
		world.advance(clock.usec(1.0 / 60.0))
	if world.set_paused(true) != "":
		return "pausing was refused"
	var before := world.snapshot()
	var before_land := world.land(0)
	for scale in [[0, 1], [2, 1], [1, 0], [1, 1_000_001], [-1, 2], [1, -2], [1 << 40, 1 << 41]]:
		if world.set_time_scale(scale[0], scale[1]) != "time_scale_out_of_range":
			return "accepted the time scale %s" % [scale]
		if world.snapshot() != before or world.land(0) != before_land:
			return "a refused command changed the world"
	# Twin: the time that was running before still runs, at half speed.
	world.set_paused(false)
	world.advance(GocchaExplore.TICK_USEC * 2)
	if world.snapshot().tick != before.tick + 1:
		return "the refused commands changed the running time scale"
	if world.set_time_scale(1, 4) != "" or world.snapshot().time_scale != Vector2i(1, 4):
		return "a valid time scale did not take effect"
	return ""


func _pause() -> String:
	var world := GocchaExplore.frontier(SEED)
	var start := world.snapshot()
	var clock := FrameClock.new()
	world.set_move(Vector2(0.6, -0.8))
	for i in 30:
		world.advance(clock.usec(1.0 / 60.0))
	var going: Vector2 = world.snapshot().player.velocity
	world.set_paused(true)
	var frozen := world.snapshot()
	if frozen.player.velocity != Vector2.ZERO:
		return "moving during pause"
	if not frozen.paused or frozen.tick == 0 or frozen.player.position == start.player.position:
		return "pause did not register after moving %s" % [frozen]
	for i in 600:
		if not world.advance(clock.usec(1.0 / 144.0)).is_empty():
			return "events while paused"
		if world.snapshot() != frozen:
			return "the world changed while paused"
	# A move given while paused is held and waits for time to resume.
	world.set_move(Vector2(1, 0))
	world.advance(1_000_000)
	var held := world.snapshot()
	if held.tick != frozen.tick or held.player.position != frozen.player.position or held.player.move != Vector2(1, 0):
		return "a move given while paused was not held without moving %s" % [held.player]
	world.set_paused(false)
	world.advance(GocchaExplore.TICK_USEC)
	var resumed := world.snapshot()
	# It goes on from the speed it had: a tick changes that by no more than it may, and towards the new way.
	var change: Vector2 = resumed.player.velocity - going
	if change == Vector2.ZERO or change.length() > GAIN + 0.0001 or absf(resumed.player.velocity.y) >= absf(going.y):
		return "wrong velocity after resume: %s from %s" % [resumed.player.velocity, going]
	if resumed.tick != frozen.tick + 1 or resumed.player.position.x <= frozen.player.position.x:
		return "resuming did not run the move given while paused"
	for i in AT_FULL_SPEED:
		world.advance(GocchaExplore.TICK_USEC)
	if world.snapshot().player.velocity != Vector2(2.4, 0):
		return "not at full speed %d ticks later: %s" % [AT_FULL_SPEED, world.snapshot().player]
	return ""


func _slowed_time() -> String:
	var world := GocchaExplore.frontier(SEED)
	if world.set_time_scale(1, 4) != "":
		return "rejected a quarter-speed time scale"
	var clock := FrameClock.new()
	for i in 60:
		world.advance(clock.usec(1.0 / 60.0))
	var view := world.snapshot()
	if view.time_scale != Vector2i(1, 4) or view.tick * GocchaExplore.TICK_USEC != 250_000:
		return "a real second at 1/4 should simulate 0.25 s, got %s" % [view]
	return ""


func _advance_bound() -> String:
	var world := GocchaExplore.frontier(SEED)
	var limit := GocchaExplore.MAX_TICKS_PER_ADVANCE
	world.advance(GocchaExplore.TICK_USEC * limit)
	if world.snapshot().tick != limit:
		return "time within the bound was not run in full"
	world.advance(60_000_000)
	if world.snapshot().tick != 2 * limit:
		return "a long stall ran %d ticks" % (world.snapshot().tick - limit)
	world.advance(GocchaExplore.TICK_USEC)
	if world.snapshot().tick != 2 * limit + 1:
		return "time beyond the bound was kept instead of dropped"
	return ""


## Steers toward the centre of `target` at any angle using only the snapshot.
func _steer(view: Dictionary, target: Vector2i) -> Vector2:
	var unit := GocchaExplore.UNITS_PER_TILE
	var goal := target * unit + Vector2i(unit, unit) / 2
	var d := Vector2(goal - view.player.position)
	if d.length() <= ARRIVE:
		return Vector2.ZERO
	return d / maxf(d.length(), SLOW)


func _check_terrain(t: Dictionary, origin: Vector2i, size: Vector2i, land: Dictionary, fixture: bool) -> String:
	if _keys(t) != ["ground", "ground_names", "heights", "natural", "natural_names", "origin", "size"]:
		return "unexpected terrain keys %s" % [_keys(t)]
	if not t.origin is Vector2i or not t["size"] is Vector2i or t.origin != origin or t["size"] != size:
		return "wrong terrain bounds %s %s" % [t.origin, t["size"]]
	if not t.ground_names is PackedStringArray or t.ground_names != PackedStringArray(GROUNDS + ["unknown"]) \
			or not t.natural_names is PackedStringArray or t.natural_names != PackedStringArray(["", "tree"]):
		return "wrong terrain names"
	var stride := size.x + 1
	if not t.heights is PackedByteArray or t.heights.size() != stride * (size.y + 1) \
			or not t.ground is PackedByteArray or t.ground.size() != size.x * size.y \
			or not t.natural is PackedByteArray or t.natural.size() != size.x * size.y:
		return "wrong terrain buffer type or length"
	var kinds := {}
	var trees := 0
	var checked := 0
	for cell: Vector2i in land:
		var offset := cell - origin
		if not Rect2i(origin, size).has_point(cell):
			continue
		var i := offset.y * size.x + offset.x
		var j := offset.y * stride + offset.x
		var corners := Vector4i(t.heights[j], t.heights[j + 1], t.heights[j + stride], t.heights[j + stride + 1])
		var entry: Dictionary = land[cell]
		var tree: bool = entry.feature == "tree"
		if t.ground[i] != GROUNDS.find(entry.ground) or t.natural[i] != int(tree) or corners != entry.corners:
			return "terrain differs from land at %s" % cell
		kinds[entry.ground] = true
		trees += int(tree)
		checked += 1
	if checked == 0 or (fixture and (not kinds.has_all(FIXTURE_GROUNDS) or trees == 0)):
		return "missing terrain comparisons: %s trees=%d" % [kinds, trees]
	print("terrain seed=%d cells=%d grounds=%d trees=%d" % [SEED, checked, kinds.size(), trees])
	return ""


func _seeded_terrain() -> String:
	var radius := GocchaExplore.DEFAULT_RADIUS_M
	var world := GocchaExplore.seeded(SEED, radius)
	if world == null or world.area_size() != Vector2i.ONE * (2 * radius):
		return "wrong seeded area dimensions"
	var origin: Vector2i = world.snapshot().player.cell
	var size := Vector2i(9, 7)
	for invalid in [Vector2i(0, 1), Vector2i(129, 2), Vector2i(1, -1)]:
		if not world.terrain(origin, invalid).is_empty():
			return "accepted invalid terrain size %s" % invalid
	if not world.terrain(Vector2i(2147483647, -2147483648), size).is_empty():
		return "accepted outside terrain"
	return _check_terrain(world.terrain(origin, size), origin, size, world.land(0), false)


func _walk_and_replay() -> String:
	var world := GocchaExplore.frontier(SEED)
	if world.area_size() != FIXTURE_SIZE:
		return "wrong frontier dimensions"
	var terrain := world.terrain(Vector2i(-2, -3), Vector2i(128, 128))
	var clock := FrameClock.new()
	var cache := LandCache.new()
	var view := world.snapshot()
	cache.update(world, view)
	var first_land: Dictionary = cache.cells.duplicate(true)
	var inputs: Array = []
	var views: Array[Dictionary] = [view]
	var arrivals: Array[Dictionary] = []
	var route := ROUTE.duplicate()
	var deltas := 0
	for frame in 8000:
		if route.is_empty():
			break
		var move := _steer(view, route[0])
		if move == Vector2.ZERO:
			route.pop_front()
			continue
		world.set_move(move)
		inputs.append(["move", move])
		var usec := clock.usec(1.0 / 60.0)
		arrivals.append_array(world.advance(usec))
		inputs.append(["advance", usec])
		view = world.snapshot()
		views.append(view)
		if cache.update(world, view) > 0:
			deltas += 1
		var here: Dictionary = cache.cells.get(view.player.cell, {})
		if here.is_empty() or not here.visible:
			return "the player's cell is not visible land at %s" % [view.player]
		if view.player.elevation != _ground(here.corners, view.player.cell, view.player.position):
			return "player elevation does not lie on the known ground at %s" % [view.player]
	if not route.is_empty():
		return "the route was not completed; stuck at %s" % [view.player]
	if deltas == 0 or cache.cells != world.land(0):
		return "merged land deltas differ from the full land"
	var failure := _check_terrain(terrain, Vector2i.ZERO, FIXTURE_SIZE, cache.cells, true)
	if failure != "":
		return failure

	var entrance := _entity(view, "dungeon_entrance")
	if entrance.is_empty() or not entrance.visible or view.player.cell != entrance.cell:
		return "did not end on a perceived entrance"
	if cache.cells[entrance.cell].feature != "entrance":
		return "the entrance cell is not known as an entrance"
	if arrivals.size() != 1 or arrivals[0] != {"type": "arrived", "entity": entrance.id, "tick": arrivals[0].tick}:
		return "expected one arrival at the entrance, got %s" % [arrivals]

	# Standing still reveals nothing new, so the land revision holds.
	world.set_move(Vector2.ZERO)
	for i in 30:
		world.advance(clock.usec(1.0 / 60.0))
	var still := world.snapshot()
	if still.land_revision != view.land_revision or not world.land(still.land_revision).is_empty():
		return "land changed while standing still"

	# Remembered entities keep what was perceived and never claim a sighting
	# newer than the snapshot. Several ticks can run in one frame, so the last
	# sighting may fall between two snapshots.
	var seen := {}
	for v in views:
		for entry in v.entities:
			if entry.visible:
				if entry.last_seen_tick != v.tick:
					return "a visible entity reports an old sighting: %s" % [entry]
				seen[entry.id] = entry
			elif entry.last_seen_tick >= v.tick or (seen.has(entry.id) and seen[entry.id].position != entry.position):
				return "remembered %s does not match its last sighting" % [entry]

	# The start is out of sight now and still known as it was first seen.
	var start_entry: Dictionary = cache.cells[START]
	if start_entry.visible or start_entry != _with(first_land[START], "visible", false):
		return "the start is not remembered as seen: %s" % [start_entry]

	# The same seed and the same inputs give the same snapshots.
	var replayed := GocchaExplore.frontier(SEED)
	var again: Array[Dictionary] = [replayed.snapshot()]
	for input in inputs:
		if input[0] == "move":
			replayed.set_move(input[1])
		else:
			replayed.advance(input[1])
			again.append(replayed.snapshot())
	if again != views:
		return "replaying the recorded inputs diverged"

	# Walking back out of sight leaves the entrance remembered where it was.
	var back := ROUTE.duplicate()
	back.reverse()
	for frame in 4000:
		if back.is_empty() or not _entity(view, "dungeon_entrance").visible:
			break
		var move := _steer(view, back[0])
		if move == Vector2.ZERO:
			back.pop_front()
			continue
		world.set_move(move)
		world.advance(clock.usec(1.0 / 60.0))
		view = world.snapshot()
	var remembered := _entity(view, "dungeon_entrance")
	if remembered.is_empty() or remembered.visible:
		return "the entrance is not remembered after leaving it: %s" % [remembered]
	if remembered.position != entrance.position or remembered.last_seen_tick >= view.tick:
		return "the remembered entrance is not its last sighting: %s" % [remembered]
	return ""


func _frame_rate() -> String:
	var finals: Array = []
	for fps in [30.0, 60.0, 144.0]:
		var world := GocchaExplore.frontier(SEED)
		var clock := FrameClock.new()
		world.set_move(Vector2(0.6, -0.8))
		for frame in int(fps) * 3:
			world.advance(clock.usec(1.0 / fps))
		finals.append([world.snapshot(), world.land(0)])
	if finals[0] != finals[1] or finals[1] != finals[2]:
		return "the frame rate changed the world"
	return ""


## One click on a spot never seen: the character finds its own way there,
## revealing land as it goes, and reports arriving.
func _travel() -> String:
	var world := GocchaExplore.frontier(SEED)
	var unit := GocchaExplore.UNITS_PER_TILE
	var goal := ENTRANCE * unit + Vector2i(unit, unit) / 2
	var cache := LandCache.new()
	var view := world.snapshot()
	cache.update(world, view)
	if cache.cells.has(ENTRANCE):
		return "the entrance should be unknown at the start"
	if world.move_to(goal) != "":
		return "travel into unknown land was refused"
	var clock := FrameClock.new()
	var events: Array[Dictionary] = []
	for frame in 64 * 300:
		if events.any(func(e): return e.type in ["reached", "unreachable"]):
			break
		events.append_array(world.advance(clock.usec(1.0 / 60.0)))
		view = world.snapshot()
		cache.update(world, view)
		var here: Dictionary = cache.cells.get(view.player.cell, {})
		if here.is_empty() or view.player.elevation != _ground(here.corners, view.player.cell, view.player.position):
			return "player elevation does not lie on the known ground at %s" % [view.player]
		if view.player.destination != null and view.player.destination != goal:
			return "the destination marker moved to %s" % [view.player.destination]
	var types := events.map(func(e): return e.type)
	if types != ["arrived", "reached"]:
		return "expected arriving at the entrance then reaching the spot, got %s" % [events]
	if events[1].position != goal or view.player.position != goal or view.player.destination != null:
		return "did not stop on the clicked spot: %s" % [view.player]
	if events[0].entity != _entity(view, "dungeon_entrance").id:
		return "the arrival is not the entrance"
	return ""


func _replacement() -> String:
	var unit := GocchaExplore.UNITS_PER_TILE
	var half := Vector2i(unit, unit) / 2
	# The house is visible at the start. The distant tree is first
	# approached from the west. Click just inside its western edge.
	for known in [true, false]:
		var world := GocchaExplore.frontier(SEED)
		var cell := Vector2i(4, 32) if known else Vector2i(19, 36)
		var click := cell * unit + (half if known else Vector2i(1, half.y))
		var goal := (cell + (Vector2i.DOWN if known else Vector2i.LEFT)) * unit + half
		if world.land(0).has(cell) != known or world.move_to(click) != "":
			return "wrong initial knowledge or refused click at %s" % [cell]
		var cache := LandCache.new()
		var reached := false
		for step in 1024:
			var view := world.snapshot()
			cache.update(world, view)
			var replaced := cache.cells.has(cell)
			if view.player.requested_destination != click or view.player.destination != (goal if replaced else click):
				return "wrong stop for %s at tick %d: %s" % [cell, view.tick, view.player]
			if replaced and cache.cells[cell].feature != ("house" if known else "tree"):
				return "missing obstacle at %s" % [cell]
			var events := world.advance(GocchaExplore.TICK_USEC)
			if events.is_empty():
				continue
			var end := world.snapshot()
			if events != [{"type": "reached", "position": goal, "tick": end.tick}]:
				return "unexpected events for %s: %s" % [cell, events]
			if end.player.velocity == Vector2.ZERO or end.player.velocity.length() > GAIN:
				return "wrong final step to replacement %s" % [end.player]
			if end.player.position != goal or end.player.destination != null \
					or end.player.requested_destination != null or not replaced:
				return "wrong arrival at %s" % [end.player]
			if not world.advance(GocchaExplore.TICK_USEC).is_empty():
				return "duplicate arrival"
			if world.snapshot().player.velocity != Vector2.ZERO:
				return "still travelling after arrival"
			reached = true
			break
		if not reached:
			return "travel to %s never ended" % [cell]
	print("destination replacements checked: 2")
	return ""


func _travel_orders() -> String:
	var world := GocchaExplore.frontier(SEED)
	var unit := GocchaExplore.UNITS_PER_TILE
	var start := world.snapshot()
	var east: Vector2i = start.player.position + Vector2i(2 * unit, 0)
	if world.move_to(east) != "" or world.snapshot().player.destination != east:
		return "an open spot two tiles away was refused"
	# A refused command leaves the order under way intact.
	var before := world.snapshot()
	var land := world.land(0)
	if world.set_time_scale(0, 1) != "time_scale_out_of_range" or world.snapshot() != before or world.land(0) != land:
		return "a refused scale changed the trip"
	# Releasing the keys sends a zero move, which keeps the destination;
	# pressing one takes over.
	world.set_move(Vector2.ZERO)
	world.advance(GocchaExplore.TICK_USEC * 8)
	var going := world.snapshot()
	if going.player.velocity != Vector2(8 * GAIN, 0) or going.player.move != Vector2.ZERO:
		return "travel velocity depends on held input"
	if going.player.destination != east or going.player.position.x <= start.player.position.x:
		return "a zero move stopped the travel"
	world.set_move(Vector2(0, 1))
	if world.snapshot().player.destination != null:
		return "a held move did not take over"
	# Stop drops everything and the body comes to rest: from a third of its speed in 9 ticks.
	world.move_to(east)
	world.stop()
	var running := world.snapshot()
	world.advance(GocchaExplore.TICK_USEC * 9)
	var stopped := world.snapshot()
	world.advance(GocchaExplore.TICK_USEC * 8)
	if running.player.destination != null or running.player.move != Vector2.ZERO or running.player.velocity == Vector2.ZERO \
			or Vector2(stopped.player.position - running.player.position).length() > 0.06 * unit \
			or world.snapshot().player.position != stopped.player.position:
		return "stop did not stop"
	# An order given while paused waits for time to resume.
	world.set_paused(true)
	world.move_to(east)
	world.advance(1_000_000)
	var paused := world.snapshot()
	if paused.player.requested_destination != east or paused.player.velocity != Vector2.ZERO:
		return "wrong paused order %s" % [paused.player]
	if paused.player.position != stopped.player.position or paused.player.destination != east:
		return "travel ran while paused"
	world.set_paused(false)
	world.advance(GocchaExplore.TICK_USEC)
	if world.snapshot().player.position == stopped.player.position:
		return "travel did not start after resuming"
	return ""


## Ground height at `position` in elevation units, from the four corner
## heights of its cell: two triangles split along the NW-SE diagonal.
func _ground(corners: Vector4i, cell: Vector2i, position: Vector2i) -> int:
	var unit := GocchaExplore.UNITS_PER_TILE
	var u := position.x - cell.x * unit
	var v := position.y - cell.y * unit
	var nw := corners.x
	var ne := corners.y
	var sw := corners.z
	var se := corners.w
	var scaled: int
	if u >= v:
		scaled = nw * unit + (ne - nw) * u + (se - ne) * v
	else:
		scaled = nw * unit + (se - sw) * u + (sw - nw) * v
	return scaled * GocchaExplore.ELEVATION_UNITS_PER_STEP / unit


func _with(entry: Dictionary, key: String, value: Variant) -> Dictionary:
	var copy := entry.duplicate()
	copy[key] = value
	return copy


func _entity(view: Dictionary, kind: String) -> Dictionary:
	for entity in view.entities:
		if entity.kind == kind:
			return entity
	return {}


func _keys(dict: Dictionary) -> Array:
	var keys := dict.keys()
	keys.sort()
	return keys


## Every value a script can pass is either taken by a stated rule or
## refused with a reason; none may crash the world or bend a direction.
func _hostile_inputs() -> String:
	var world := GocchaExplore.frontier(SEED)
	var moves := [
		[Vector2(-1e20, -1e20), Vector2(-0.707, -0.707)],
		[Vector2(1e20, 1e19), Vector2(0.995, 0.0995)],
		[Vector2(3.0, 4.0), Vector2(0.6, 0.8)],
		[Vector2(0.0001, 0.0), Vector2(0.001, 0.0)],
		[Vector2(0.0, -0.00001), Vector2(0.0, -0.001)],
	]
	for pair in moves:
		if world.set_move(pair[0]) != "":
			return "refused the finite move %s" % [pair[0]]
		var got: Vector2 = world.snapshot().player.move
		if got.distance_to(pair[1]) > 0.002:
			return "set_move(%s) held %s, expected %s" % [pair[0], got, pair[1]]
	# A non-zero move, however small, is a move: it drops a destination.
	world.stop()
	var goal := Vector2i(START.x + 2, START.y) * GocchaExplore.UNITS_PER_TILE + Vector2i(512, 512)
	if world.move_to(goal) != "":
		return "travel two tiles east was refused"
	world.set_move(Vector2(0.0001, 0.0))
	if world.snapshot().player.destination != null:
		return "a tiny move left the destination in place"
	world.stop()
	var before := world.snapshot()
	for bad in [Vector2(INF, 0.0), Vector2(0.0, -INF), Vector2(NAN, 0.5)]:
		if world.set_move(bad) != "not_finite":
			return "set_move(%s) was not refused" % [bad]
	if world.snapshot() != before:
		return "a refused move changed the world"
	var extremes := [
		Vector2i(-1, 512), Vector2i(512, -1),
		Vector2i(2147483647, 512), Vector2i(-2147483648, -2147483648), Vector2i(512, 2147483647),
	]
	for at in extremes:
		if world.move_to(at) != "":
			return "outside click %s was refused" % [at]
		if world.snapshot().player.requested_destination != at:
			return "lost outside click %s" % [at]
		var outside_goal: Vector2i = world.snapshot().player.destination
		if not world.land(0).has(outside_goal / GocchaExplore.UNITS_PER_TILE):
			return "outside click %s led to unknown land" % [at]
	world.stop()
	if world.snapshot() != before:
		return "outside orders moved the body or changed time"
	for scale in [[0, 1], [1, 0], [-1, 2], [9223372036854775807, 9223372036854775807], [2, 1]]:
		if world.set_time_scale(scale[0], scale[1]) != "time_scale_out_of_range":
			return "set_time_scale(%s) was accepted" % [scale]
	if world.snapshot() != before:
		return "refused orders changed the world"
	world.advance(9223372036854775807)
	if world.snapshot().tick != before.tick + GocchaExplore.MAX_TICKS_PER_ADVANCE:
		return "the largest advance did not run the bounded number of ticks"
	var revision: int = world.snapshot().land_revision
	if not world.land(9223372036854775807).is_empty() or world.land(-9223372036854775808) != world.land(0):
		return "land revisions beyond either end were not clamped"
	if world.snapshot().land_revision != revision:
		return "asking for land changed it"
	return ""


func _velocity() -> String:
	var tick := GocchaExplore.TICK_USEC
	var cases := 0
	for direction in [Vector2(0.005, 0), Vector2(0.005, 0.005), Vector2(-0.005, -0.005)]:
		var world := GocchaExplore.frontier(SEED)
		world.set_move(direction)
		var expected := Vector2(0.012 * signf(direction.x), 0.012 * signf(direction.y))
		for scale in [Vector2i(1, 2), Vector2i(3, 4)]:
			if world.set_time_scale(scale.x, scale.y) != "":
				return "refused scale %s" % [scale]
			var start: int = world.snapshot().tick
			var unchanged := 0
			for frame in 128:
				var before := world.snapshot()
				world.advance(tick)
				var after := world.snapshot()
				if after.tick == before.tick:
					if after.player.velocity != before.player.velocity:
						return "velocity changed between ticks"
					continue
				# Until they have come round to the way asked for they crawl more slowly.
				var velocity: Vector2 = after.player.velocity
				if velocity != expected and (after.tick > COMES_ROUND or velocity.length() > expected.length()):
					return "crawl at %s tick %d: %s" % [scale, after.tick, after.player]
				if after.player.position == before.player.position:
					unchanged += 1
				cases += 1
			if world.snapshot().tick - start != 128 * scale.x / scale.y or unchanged == 0:
				return "missing sub-unit ticks at %s" % [scale]
	if cases != 480:
		return "checked %d crawl ticks" % cases
	var slide := GocchaExplore.frontier(SEED)
	slide.set_move(Vector2(0.02, 1))
	var sliding := 0
	for step in 160:
		slide.advance(tick)
		# The bridge quantises this direction to (19, 999) thousandths.
		if step < 130:
			continue
		sliding += 1
		if slide.snapshot().player.velocity != Vector2(0.0456, 0):
			return "wrong fence tangent at %d: %s" % [step, slide.snapshot().player]
	if sliding != 30:
		return "checked %d sliding ticks" % sliding
	print("velocity crawl ticks=%d slide ticks=%d" % [cases, sliding])
	return ""


## How fast one who stands with their back to the fence and sets out for it goes in each tick, a tick at a
## time [m/s], or [] if they are not at full speed in time or do not stand at the fence in the end.
func _paces_to_the_fence() -> Array[Vector2]:
	var world := GocchaExplore.frontier(SEED)
	var out: Array[Vector2] = [Vector2.ZERO]
	world.set_move(Vector2.DOWN)
	for i in 192:
		world.advance(GocchaExplore.TICK_USEC)
		out.append(world.snapshot().player.velocity)
	var full := out.find(Vector2(0, 2.4))
	return out if full >= 0 and full <= AT_FULL_SPEED and out[-1] == Vector2.ZERO else ([] as Array[Vector2])


func _fence_pacing() -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = 2112
	var cases := 0
	var samples := 0
	var paces := _paces_to_the_fence()
	if paces.is_empty():
		return "not at full speed within %d ticks, or not stopped by the fence" % AT_FULL_SPEED
	for hz in [30, 35, 38, 67, 99, 0]:
		var world := GocchaExplore.frontier(SEED)
		var clock := FrameClock.new()
		var idle := 4 if hz in [30, 0] else 0
		var start := 0
		for frame in 360:
			if frame == idle:
				start = clock.sent / GocchaExplore.TICK_USEC
				world.set_move(Vector2.DOWN)
			var delta: float = 1.0 / hz if hz else rng.randf_range(0.005, 0.05)
			world.advance(clock.usec(delta))
			var view := world.snapshot()
			if view.tick != clock.sent / GocchaExplore.TICK_USEC:
				return "unexpected tick at %d Hz frame %d" % [hz, frame]
			var ticks: int = view.tick - start
			var expected := paces[ticks if frame >= idle else 0]
			if not view.player.velocity.is_equal_approx(expected):
				return "%d Hz seed 2112 frame %d tick %d: %s" % [hz, frame, ticks, view.player]
			samples += 1
			if ticks >= 128:
				if view.player.move != Vector2.DOWN:
					return "lost held move at fence"
				cases += 1
				break
	if cases != 6:
		return "fence pacing ran %d cases" % cases
	print("velocity fence schedules=%d samples=%d" % [cases, samples])
	return ""


func _seeded_region() -> String:
	const ALDER := 1729 # v1 seamless trial, #7
	const COMPACT_RADIUS := 64 # G0 compact region
	for radius in [GocchaExplore.DEFAULT_RADIUS_M, COMPACT_RADIUS]:
		var world := GocchaExplore.seeded(ALDER, radius)
		if world == null:
			return "failed to create radius %s" % radius
		var view := world.snapshot()
		if world.land(0)[view.player.cell].ground != "cartway":
			return "outskirts missing"
		var building := false
		var landmark := false
		for entity in view.entities:
			if entity.kind == "landmark":
				if _keys(entity) != ENTITY_KEYS:
					return "private details on silhouette"
				landmark = true
			if entity.visible and entity.get("site_role") == "building" and entity.has("building_role"):
				building = true
		if not building or not landmark:
			return "missing town or landmark in radius %s" % radius
		print("seeded bridge radius=%s seed=%s" % [radius, ALDER])
	return ""
