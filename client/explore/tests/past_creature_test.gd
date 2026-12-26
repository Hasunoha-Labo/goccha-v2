extends SceneTree
## The way from the start of a normal new game past the living beetle beside the road.
## Holding on straight at it is stopped by its body and struck; stepping aside gets past it.
## A click on the ground past it ends against its body, and the next clicks, aside and back, are
## obeyed at once: no order is left over and nothing attacks by itself.
## The stairs journeys walk the same road with past_creature.gd.

const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const PastCreature := preload("res://explore/tests/past_creature.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
## Two body radii, in metres. Both may move in the tick they meet, by less than a step.
const BODIES := 0.64
const STEP := 0.04

var drive: Driver
var saves := DirAccess.create_temp("past_creature")
## On the line from the start through where the beetle waits, and how far past it, in metres.
var _beyond := Vector2.INF
const BEYOND := 2.0
var _last := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# The window the game opens in: a headless run's own is narrow, and the clicks past the
	# beetle aim beyond its edge.
	root.size = Driver.game_window()
	var view: Node3D = load(Driver.SCENE).instantiate()
	view.get_node("JourneySave").path = saves.get_current_dir().path_join("journey")
	root.add_child(view)
	current_scene = view
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	await CaseRunner.run(self, [_straight_on_is_stopped_and_struck, _stepping_aside_still_gets_past,
			_a_click_past_it_ends_and_the_next_clicks_are_obeyed], _finish,
			func(ran: int) -> String: return "past creature: %d cases" % ran)


func _finish() -> void:
	await drive.dispose()


## As last seen: a gatepost hides it for a moment on the way to it.
func _beetle() -> Dictionary:
	for row: Dictionary in drive.view.port.objects.combatants:
		if row.observed_id != 0 and Bodies.has(row.kind):
			_last = row
			break
	return _last


func _straight_on_is_stopped_and_struck() -> String:
	var port: RefCounted = drive.view.port
	var start := drive.here()
	var hp: int = port.objects.combatants[0].hp
	if _beetle().is_empty():
		return "expected one living creature in view"
	var line := (Vector2(_beetle().position) / UNIT - start).normalized()
	_beyond = Vector2(_beetle().position) / UNIT + line * BEYOND
	var nearest := [INF]
	var failed := drive.walk_to(_beyond, func() -> String:
		nearest[0] = minf(nearest[0], drive.here().distance_to(Vector2(_beetle().position) / UNIT))
		return "")
	if not failed.begins_with("stuck"):
		return "walked straight on past a living creature, ended at %s: %s" % [drive.here(), failed]
	var foe := Vector2(_beetle().position) / UNIT
	var along := func(at: Vector2) -> float: return (at - start).dot(line)
	if not (0.0 < along.call(drive.here()) and along.call(drive.here()) < along.call(foe) \
			and along.call(foe) < along.call(_beyond)):
		return "not stopped in front of the creature: at %s, it at %s" % [drive.here(), foe]
	if nearest[0] < BODIES - STEP or nearest[0] > BODIES + STEP:
		return "stopped %.3f m from the creature" % nearest[0]
	if port.snapshot.player.velocity != Vector2.ZERO or port.objects.combatants[0].hp >= hp:
		return "expected to stand before it and be struck, HP %d" % port.objects.combatants[0].hp
	print("straight on: stopped %.3f m before it, HP %d -> %d" % [nearest[0], hp, port.objects.combatants[0].hp])
	return ""


## From right before its body, where the case above was stopped.
func _stepping_aside_still_gets_past() -> String:
	var hp: int = drive.view.port.objects.combatants[0].hp
	var failed := PastCreature.pass_by(drive, _beetle(), _beyond)
	if failed != "" or drive.here().distance_to(_beyond) > Driver.ARRIVE:
		return "could not get past the creature: at %s %s" % [drive.here(), failed]
	var now: int = drive.view.port.objects.combatants[0].hp
	if now < hp:
		return "struck while stepping aside, HP %d -> %d" % [hp, now]
	return ""


## On a fresh game: one click on the ground beyond the creature, then at once one aside and one
## back towards the start.
func _a_click_past_it_ends_and_the_next_clicks_are_obeyed() -> String:
	await drive.dispose()
	_last = {}
	var view: Node3D = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame()
	var port: RefCounted = view.port
	var start := drive.here()
	var since: int = port.snapshot.tick
	var foe := Vector2(_beetle().position) / UNIT
	var line := (foe - start).normalized()
	for i in 3:
		drive.wheel(MOUSE_BUTTON_WHEEL_DOWN)
	drive.frame(0.0)
	var failed := _order(foe + line * BEYOND, "unreachable")
	if failed != "":
		return "past it: " + failed
	foe = Vector2(_beetle().position) / UNIT
	var apart := drive.here().distance_to(foe)
	if (foe - drive.here()).dot(line) <= 0.0 or apart < BODIES - STEP or apart > BODIES + STEP:
		return "the click past it ended at %s, %.3f m from it at %s" % [drive.here(), apart, foe]
	var stopped := drive.here()
	# Back along the way it came, short of the supplies at the start: a click on those is an
	# order to pick them up, not to walk.
	var back := start + (stopped - start).normalized() * 1.5
	for to: Vector2 in [stopped + line.orthogonal() * 1.5, back]:
		failed = _order(to, "reached")
		if failed != "":
			return "after stopping before it, to %s: %s" % [to, failed]
	for event: Dictionary in port.events:
		if event.tick > since and event.get("kind") == "combat" and event.observed_id == 0 \
				and event.cue in ["windup", "swing"]:
			return "the walker attacked by itself: %s" % [event]
	print("click past: ended %.3f m before it, then aside and back, HP %d" % [apart, port.objects.combatants[0].hp])
	return ""


## Clicks the ground at `to`, then plays until the order ends; it must end once, as `end`,
## with nothing left of it.
func _order(to: Vector2, end: String) -> String:
	var view := drive.view
	var port: RefCounted = view.port
	var at: Vector2 = view.camera.unproject_position(Vector3(to.x, port.player_point().y, to.y))
	if not root.get_visible_rect().has_point(at):
		return "%s is off the screen" % to
	var from: int = port.snapshot.tick
	drive.click(MOUSE_BUTTON_LEFT, at)
	drive.frame()
	if port.snapshot.player.destination == null:
		return "the click gave no order"
	for i in 300:
		if port.snapshot.player.destination == null:
			break
		drive.frame()
	drive.frame()
	var ends: Array = port.events.filter(func(e: Dictionary) -> bool:
		return e.tick > from and e.get("type") in ["unreachable", "reached"])
	if ends.size() != 1 or ends[0].type != end:
		return "expected one %s, told %s" % [end, ends]
	if port.snapshot.player.destination != null or port.snapshot.player.velocity != Vector2.ZERO:
		return "the order is left over: %s" % [port.snapshot.player]
	if end == "reached" and drive.here().distance_to(to) > 0.5:
		return "reached at %s" % drive.here()
	return ""
