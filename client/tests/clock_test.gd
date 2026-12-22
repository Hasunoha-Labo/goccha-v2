extends SceneTree
## Reads the world calendar from GocchaExplore.snapshot().clock the way the
## HUD does, without knowing how long a game minute lasts: running, paused
## and slowed time move it only through the simulation's tick.

const SEED := 7
const CLOCK_KEYS := ["day", "hour", "minute", "month", "year"]
const DAWN_OF_TIME := {"year": 1, "month": 1, "day": 1, "hour": 0, "minute": 0}
const JourneyStart := preload("res://explore/tests/journey_start.gd")
const FIRST_MINUTE := {"year": 1, "month": 1, "day": 1, "hour": 0, "minute": 1}
## Far more single ticks than any plausible game minute.
const SEARCH_LIMIT := 100_000
## A small generated region, enough to show it starts on the same calendar.
const REGION_RADIUS_M := 64


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var failed := 0
	for check in [_shape, _first_minute, _paused, _slowed, _begun]:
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


func _shape() -> String:
	var region := GocchaExplore.seeded(SEED, REGION_RADIUS_M)
	if region == null:
		return "the small seeded region was refused"
	for world: GocchaExplore in [GocchaExplore.frontier(SEED), region]:
		var view := world.snapshot()
		var clock: Dictionary = view.clock
		var keys := clock.keys()
		keys.sort()
		if keys != CLOCK_KEYS:
			return "unexpected clock keys %s" % [keys]
		for key: String in CLOCK_KEYS:
			if typeof(clock[key]) != TYPE_INT:
				return "%s should be an int, got %s" % [key, type_string(typeof(clock[key]))]
		if view.tick != 0 or clock != DAWN_OF_TIME:
			return "a new world should start at year 1 month 1 day 1 00:00, got %s" % [clock]
		clock.minute = 59
		if world.snapshot().clock != DAWN_OF_TIME:
			return "editing a snapshot changed the clock"
	return ""


## Single ticks until the minute turns; returns that tick, or -1.
func _ticks_to_first_minute(world: GocchaExplore, real_usec: int) -> int:
	var before := world.snapshot()
	for i in SEARCH_LIMIT:
		world.advance(real_usec)
		var view := world.snapshot()
		if view.clock != before.clock:
			if before.clock != DAWN_OF_TIME or view.clock != FIRST_MINUTE or view.tick != before.tick + 1:
				return -1
			return view.tick
		before = view
	return -1


func _first_minute() -> String:
	var world := GocchaExplore.frontier(SEED)
	var tick := _ticks_to_first_minute(world, GocchaExplore.TICK_USEC)
	if tick <= 0:
		return "the clock should step from 00:00 to 00:01 on one tick, got %s" % [world.snapshot()]
	if tick * GocchaExplore.TICK_USEC % 1_000_000 != 0:
		return "a game minute should be whole simulated seconds, turned at tick %d" % tick
	return ""


func _paused() -> String:
	var world := GocchaExplore.frontier(SEED)
	var minute := _ticks_to_first_minute(GocchaExplore.frontier(SEED), GocchaExplore.TICK_USEC)
	if minute <= 0:
		return "the first minute never turned"
	while world.snapshot().tick < minute - 1:
		var left: int = minute - 1 - world.snapshot().tick
		world.advance(GocchaExplore.TICK_USEC * mini(left, GocchaExplore.MAX_TICKS_PER_ADVANCE))
	if world.set_paused(true) != "":
		return "pause was refused"
	var frozen := world.snapshot()
	for i in 600:
		world.advance(1_000_000)
	if world.snapshot().clock != frozen.clock or frozen.clock != DAWN_OF_TIME:
		return "the clock moved while paused: %s" % [world.snapshot().clock]
	world.set_paused(false)
	world.advance(GocchaExplore.TICK_USEC)
	if world.snapshot().clock != FIRST_MINUTE:
		return "resuming should turn the minute on the next tick, got %s" % [world.snapshot()]
	return ""


func _slowed() -> String:
	var minute := _ticks_to_first_minute(GocchaExplore.frontier(SEED), GocchaExplore.TICK_USEC)
	if minute <= 0:
		return "the first minute never turned"
	var world := GocchaExplore.frontier(SEED)
	if world.set_time_scale(1, 4) != "":
		return "rejected a quarter-speed time scale"
	var calls := 0
	var before := world.snapshot()
	while world.snapshot().clock == before.clock and calls < 4 * minute + 1:
		world.advance(GocchaExplore.TICK_USEC)
		calls += 1
	if calls != 4 * minute or world.snapshot().clock != FIRST_MINUTE:
		return "at 1/4 a game minute should take 4x the real time: %d calls for %d ticks" % [calls, minute]
	return ""


## A given start moves the date alone: the minute still turns on the tick it does without one.
func _begun() -> String:
	var minute := _ticks_to_first_minute(GocchaExplore.frontier(SEED), GocchaExplore.TICK_USEC)
	var world := GocchaExplore.frontier(SEED)
	for text: String in ["", JourneyStart.text(24, 0)]:
		if world.begin_at(text) in ["", "begun"] or world.snapshot().clock != DAWN_OF_TIME:
			return "%s was not refused" % text
	if world.begin_at(JourneyStart.text(23, 59)) != "" or world.begin_at(JourneyStart.text(8, 0)) != "begun":
		return "a start was refused, or a second one taken"
	var expected := {"year": 1, "month": 1, "day": 1, "hour": 23, "minute": 59}
	for i in minute:
		if world.snapshot().clock != expected:
			return "tick %d shows %s" % [i, world.snapshot().clock]
		world.advance(GocchaExplore.TICK_USEC)
	if world.snapshot().clock != {"year": 1, "month": 1, "day": 2, "hour": 0, "minute": 0}:
		return "the first minute led to %s" % [world.snapshot().clock]
	return ""
