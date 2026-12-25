extends RefCounted
## One fight in the game as it starts, against the opponent the world put there, led by the
## public rows alone: a charge drawn out, a blow taken standing, one stepped out of, one
## sidestepped, one walked round, then the kill and its loot. The fighter walks through the port and strikes
## with a key; nothing here places a body or decides a blow. Every step returns "" or what
## went wrong, and the steps that draw a blow end on the first frame that shows it struck.

const Driver := preload("res://explore/tests/driver.gd")
const EnemyRecord := preload("res://actor/tests/enemy_record.gd")
const UNIT := float(GocchaExplore.UNITS_PER_TILE)
## Out of its charge but inside its sight, so that it walks into the charge's range itself.
const BAIT := 3.0
## How far out a fighter walks round the opponent: within its reach, clear of its body.
const ROUND := 0.8
## How far a sidestep carries: past the horn's line, not out of reach.
const ASIDE := 0.42
## How far one steps aside to turn side-on, before the step back.
const TURN := 0.04
const WALK_MPS := 2.4
const FRAMES := 1200
## For how long something in between may hide the opponent, in seconds.
const HIDDEN := 1.0

var drive: Driver
var view: Node3D
var port: RefCounted
var foe_id := 0
var _last := {}
var _last_tick := 0
## What each step runs a frame for, in seconds, and what is called after it (and awaited).
var seconds := 1.0 / 60.0
var each := Callable()
## The step under way, for whoever watches.
var beat := ""


func _init(driver: Driver) -> void:
	drive = driver
	view = driver.view
	port = view.port


func row(id: int) -> Dictionary:
	for found: Dictionary in port.objects.combatants:
		if found.observed_id == id:
			return found
	return {}


func me() -> Dictionary:
	return row(0)


## As last seen: a gatepost hides it for a moment on the way to it.
func foe() -> Dictionary:
	var now := row(foe_id)
	if not now.is_empty() or port.snapshot.tick - _last_tick > HIDDEN * port.ticks_per_second():
		_last = now
		_last_tick = port.snapshot.tick
	return _last


## From the opponent to the fighter, in metres.
func apart() -> Vector2:
	return Vector2(me().position - foe().position) / UNIT


## How far off its committed heading the opponent has the fighter, in radians.
func bearing() -> float:
	var heading: float = foe().heading
	return absf(Vector2(sin(heading), cos(heading)).angle_to(apart()))


func reach() -> float:
	return EnemyRecord.of(foe().kind).attack.reach_units / UNIT


## What the world reported of `id` in the tick the opponent's last strike began.
func cues(id: int) -> Array:
	var tick: int = foe().phase_start_tick
	return port.events.filter(func(event: Dictionary) -> bool:
		return event.get("kind") == "combat" and event.tick == tick and event.observed_id == id
	).map(func(event: Dictionary) -> String: return event.cue)


## Picks the nearest opponent in sight.
func find() -> String:
	foe_id = 0
	_last = {}
	var nearest := INF
	for found: Dictionary in port.objects.combatants:
		var away := Vector2(found.position - me().position).length()
		if found.observed_id != 0 and found.phase != "fallen" and away < nearest:
			nearest = away
			foe_id = found.observed_id
	return "" if foe_id != 0 else "no opponent in sight"


func step() -> void:
	drive.frame(seconds)
	if each.is_valid():
		await each.call()


## Runs frames, walking where `way` says, until `done`.
func _walk_until(done: Callable, way := Callable()) -> String:
	for i in FRAMES:
		if foe().is_empty():
			return "%s: the opponent left sight" % beat
		if me().phase == "fallen":
			return "%s: the fighter fell" % beat
		if done.call():
			port.set_move(Vector2.ZERO)
			return ""
		port.set_move(way.call() if way.is_valid() else Vector2.ZERO)
		await step()
	return "%s: nothing came of it in %d frames, %.2f m apart, opponent %s" % [beat, FRAMES, apart().length(), foe().phase]


## How many ticks one who stands takes to go `metres`.
func _ticks_to_go(metres: float) -> int:
	var gains: float = port.acceleration()
	var rushed := WALK_MPS * WALK_MPS / (2.0 * gains)
	var takes := sqrt(2.0 * metres / gains) if metres < rushed else WALK_MPS / gains + (metres - rushed) / WALK_MPS
	return ceili(takes * port.ticks_per_second())


## Walks straight up to `metres` from the opponent and comes to a stand facing it.
func approach(metres: float) -> String:
	return await _walk_until(func() -> bool: return apart().length() <= metres + port.coast(),
			func() -> Vector2: return -apart().normalized())


func _in_windup(since: int) -> Callable:
	return func() -> bool: return foe().phase == "windup" and foe().phase_start_tick > since


func _struck(since: int) -> Callable:
	return func() -> bool: return foe().phase == "strike" and foe().phase_start_tick > since


## Stands in the middle distance until it charges, and takes the charge.
func charge() -> String:
	beat = "charge"
	var since: int = port.snapshot.tick
	var failure := await approach(BAIT)
	if failure == "":
		failure = await _walk_until(_in_windup(since))
	if failure != "":
		return failure
	if apart().length() <= 1.5:
		return "charge: it wound up %.2f m away instead of charging" % apart().length()
	return await _walk_until(_struck(since))


## Stands within its reach and takes the next blow.
func stand() -> String:
	beat = "stand"
	var since: int = port.snapshot.tick
	if apart().length() > reach():
		var failure := await approach(reach() - 0.05)
		if failure != "":
			return failure
	return await _walk_until(_struck(since))


## Stands as `stand` does, but steps aside and back in the warning: on its line and side-on.
func stand_side_on() -> String:
	var since: int = port.snapshot.tick
	var failure := ""
	beat = "stand_side_on"
	if apart().length() > reach():
		failure = await approach(reach() - 0.05)
	if failure == "":
		failure = await _walk_until(_in_windup(since))
	if failure != "":
		return failure
	var across := apart().normalized().orthogonal()
	var from := apart()
	failure = await _walk_until(func() -> bool: return (apart() - from).dot(across) >= TURN, func() -> Vector2: return across)
	if failure == "":
		failure = await _walk_until(func() -> bool: return port.coast() == 0.0)
	if failure == "":
		failure = await _walk_until(func() -> bool: return (apart() - from).dot(across) <= port.coast(), func() -> Vector2: return -across)
	return failure if failure != "" else await _walk_until(_struck(since))


## Waits out the warning and walks off at the last moment that still gets clear.
func step_out() -> String:
	beat = "step_out"
	var since: int = port.snapshot.tick
	var failure := await _walk_until(_in_windup(since))
	if failure != "":
		return failure
	failure = await _walk_until(func() -> bool:
		var left: int = foe().phase_end_tick - port.snapshot.tick
		return left <= _ticks_to_go(maxf(reach() - apart().length(), 0.0)) + 3)
	if failure != "":
		return failure
	var away := apart().normalized()
	return await _walk_until(_struck(since), func() -> Vector2: return away)


## Waits out the warning and steps across the horn's line at the end, still within reach.
func sidestep() -> String:
	beat = "sidestep"
	var since: int = port.snapshot.tick
	var failure := await approach(ROUND)
	if failure == "":
		failure = await _walk_until(_in_windup(since))
	if failure == "":
		var ticks := _ticks_to_go(ASIDE) + 1
		failure = await _walk_until(func() -> bool: return foe().phase_end_tick - port.snapshot.tick <= ticks)
	if failure != "":
		return failure
	var across := apart().normalized().orthogonal()
	return await _walk_until(_struck(since), func() -> Vector2: return across)


## Walks round it through the warning, inside its reach, to stand beside the blow.
func walk_round() -> String:
	beat = "walk_round"
	var since: int = port.snapshot.tick
	var failure := await approach(ROUND)
	if failure == "":
		failure = await _walk_until(_in_windup(since))
	if failure != "":
		return failure
	return await _walk_until(_struck(since), func() -> Vector2:
		if bearing() >= PI / 2.0:
			return Vector2.ZERO
		var out := apart()
		return (out.normalized().rotated(PI / 2.0) + out.normalized() * clampf((ROUND - out.length()) * 4.0, -1.0, 1.0)).normalized())


## Strikes whenever it can until the opponent falls.
func kill() -> String:
	beat = "kill"
	return await _walk_until(func() -> bool: return foe().phase == "fallen", func() -> Vector2:
		var answer: String = port.query_attack(foe_id)
		if answer == "":
			drive.tap(KEY_J)
		return -apart().normalized() if answer == "out_of_reach" else Vector2.ZERO)


## The carried piece that looks like `key`, picked up first if it lies at hand.
func carried(key: String) -> int:
	for again in 2:
		for found: Dictionary in port.objects.bag.items:
			if found.appearance == key:
				return found.observed_id
		for found: Dictionary in port.objects.items:
			if found.appearance == key and port.query_pick_up(found.observed_id) == "":
				port.pick_up(found.observed_id)
				await step()
				break
	return 0


func wear(id: int, action := BagContract.EQUIP) -> String:
	var result: String = port.bag_action(id, action)
	await step()
	return "" if result == BagContract.ACCEPTED else "%s %d: %s" % [action, id, result]


## Walks to a piece on the ground and takes it by its own handle.
func take(id: int) -> String:
	beat = "take"
	for found: Dictionary in port.objects.items:
		if found.observed_id == id and port.query_pick_up(id) == "out_of_reach":
			port.move_to(Vector3(found.position.x, 0, found.position.y) / UNIT)
	for i in FRAMES:
		if port.query_pick_up(id) != "out_of_reach":
			break
		await step()
	var result: String = port.pick_up(id)
	await step()
	return "" if result == "" else "could not take %d: %s" % [id, result]


## Down the stairs of the entrance the surface shows, with the camera set back to its default.
func descend() -> String:
	beat = "descend"
	var nothing := func() -> String: return ""
	var marker: Vector3 = port.landmark_point()
	if not marker.is_finite():
		return "no guide to the entrance"
	var failure := drive.walk_to(Vector2(drive.here().x, marker.z + 4.0), nothing)
	var gate := Driver.nearest_gate(port)
	if failure == "" and not gate.is_empty():
		failure = drive.walk_to(Vector2(gate.position) / UNIT, nothing)
	if failure != "" or not port.stairs.available:
		return "could not reach the entrance " + failure
	take_stairs_down()
	drive.tap(KEY_C)
	await step()
	return "" if port.stairs.return_at != null else "the stairs did not lead down"


func take_stairs_down() -> void:
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.physical_keycode = KEY_PERIOD
		key.shift_pressed = true
		key.pressed = pressed
		drive.tree.root.push_input(key)
