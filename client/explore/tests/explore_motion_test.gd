extends SceneTree
## How the view runs world time. Pause presses, and #21: what the view hands the figure every
## frame (a point, the world time it belongs to and whether the world is trying to move the
## player), checked through a recording stand-in against what the world reported. How a
## figure shows that is the figure's own test.

const DrawnGround := preload("res://explore/tests/drawn_ground.gd")
const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const HandedPoses := preload("res://explore/tests/handed_poses.gd")
const RecordingFigure := preload("res://explore/tests/recording_figure.gd")
const ScriptedWorld := preload("res://explore/tests/scripted_world.gd")
const RATES := {
	"30 Hz": [1.0 / 30.0], "60 Hz": [1.0 / 60.0], "64 Hz": [1.0 / 64.0], "144 Hz": [1.0 / 144.0],
	"irregular": [1.0 / 30.0, 1.0 / 144.0, 1.0 / 60.0, 1.0 / 45.0, 1.0 / 120.0, 1.0 / 24.0, 0.002],
}
## Open ground on the frontier fixture where every direction is walkable for a few metres.
const OPEN_GROUND := Vector2(28.5, 35.5)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var cases := [
		_cross_the_ridge, _turn_across_north,
		_paused_frames_leave_later_time_alone, _two_pause_presses_in_one_frame_cancel,
		_poses_follow_the_world_at_any_rate, _poses_follow_a_world_that_speeds_up_under_a_time_scale,
	]
	await CaseRunner.run(self, cases, func() -> void: pass, func(ran: int) -> String:
		return "explore motion: %d cases" % ran)


## Plays `steps` on a fresh scene and returns the world's tick and the player's position.
func _fresh_run(steps: Callable) -> Dictionary:
	var fresh := Driver.new(self)
	steps.call(fresh)
	var state: Dictionary = fresh.view.port.snapshot
	var result := {"tick": state.tick, "position": state.player.position}
	await fresh.dispose()
	return result


## The same 30 active frames give the same world whether or not a paused frame sits between
## them: paused real time is neither fed to the world nor allowed to shift later rounding.
func _paused_frames_leave_later_time_alone() -> String:
	var plain := await _fresh_run(func(d: Driver) -> void:
		d.hold(KEY_UP, true)
		for i in 30:
			d.frame()
		d.hold(KEY_UP, false))
	var interrupted := await _fresh_run(func(d: Driver) -> void:
		d.hold(KEY_UP, true)
		d.frame()
		d.tap(KEY_SPACE)
		d.frame()
		d.tap(KEY_SPACE)
		for i in 29:
			d.frame()
		d.hold(KEY_UP, false))
	if plain != interrupted:
		return "a paused frame changed later time: %s without it, %s with it" % [plain, interrupted]
	return ""


## Each press toggles the world's current state, even when both arrive before a frame.
func _two_pause_presses_in_one_frame_cancel() -> String:
	var fresh := Driver.new(self)
	fresh.tap(KEY_SPACE)
	fresh.tap(KEY_SPACE)
	fresh.frame()
	var port: RefCounted = fresh.view.port
	var sent: Array = port.issued.filter(func(c: Array) -> bool: return c[0] == "set_paused")
	var paused: bool = port.snapshot.paused
	await fresh.dispose()
	if sent != [["set_paused", true, ""], ["set_paused", false, ""]] or paused:
		return "two presses sent %s and left the world paused=%s" % [sent, paused]
	return ""


## At every frame rate the handed point is where the world had the player at the handed time,
## that time never runs ahead of the world and trails it by at most a tick, every frame moves
## the point while the world moves, a pause midway holds the pair still, and the intent is
## whether a move key is held.
func _poses_follow_the_world_at_any_rate() -> String:
	var figure := RecordingFigure.new()
	var drive := Driver.new(self, null, figure)
	var failure := drive.walk_to(OPEN_GROUND, func() -> String: return "")
	var east := true
	for rate: String in RATES:
		if failure != "":
			break
		drive.face(Vector2(1, 0) if east else Vector2(-1, 0))
		east = not east
		var walk := _Walk.new(drive, figure, RATES[rate])
		walk.run(0.2)
		walk.hold(true)
		walk.run(0.5)
		drive.tap(KEY_SPACE)
		walk.run(0.15)
		drive.tap(KEY_SPACE)
		walk.run(0.5)
		walk.hold(false)
		walk.run(0.4)
		var checked := walk.check(rate)
		failure = checked.failure
		if failure == "":
			print("  %s: world %.2f m/s, handed time at most %.2f ticks behind it" % [rate, checked.speed, checked.lag])
	await drive.dispose()
	return failure


## The pair stays consistent when the world speeds up from rest over many ticks and when its
## time scale changes midway; at half speed the handed time runs at half the real time.
func _poses_follow_a_world_that_speeds_up_under_a_time_scale() -> String:
	var world := ScriptedWorld.new(ScriptedWorld.meadow(Vector2i(40, 16)), Vector2(4.5, 8.5))
	world.ramp_ticks = 48
	var figure := RecordingFigure.new()
	var drive := Driver.new(self, world, figure)
	drive.face(Vector2(1, 0))
	var failure := ""
	for lengths: Array in [RATES["30 Hz"], RATES["irregular"]]:
		var walk := _Walk.new(drive, figure, lengths)
		walk.run(0.2)
		walk.hold(true)
		walk.run(0.6)
		world.time_scale = Vector2i(1, 2)
		var from: float = figure.handed[-1].sim_time
		var spent := walk.run(0.6)
		var handed_rate: float = (figure.handed[-1].sim_time - from) / spent
		world.time_scale = Vector2i.ONE
		walk.run(0.4)
		walk.hold(false)
		walk.run(0.4)
		failure = walk.check("speeding up").failure
		if failure == "" and absf(handed_rate - 0.5) > 0.05:
			failure = "at half time scale the handed time ran %.3f s per real second" % handed_rate
		if failure != "":
			break
	await drive.dispose()
	return failure


## Plays frames of the given lengths and keeps, for each, the world's tick, point and whether
## a move key was held, beside what the view handed the figure.
class _Walk:
	var drive: Driver
	var figure: Node3D
	var lengths: Array
	var seen: Array[Dictionary] = []
	var held := false

	func _init(on: Driver, recording: Node3D, frame_lengths: Array) -> void:
		drive = on
		figure = recording
		lengths = frame_lengths
		for i in 15:
			drive.frame()
		figure.handed.clear()

	func hold(pressed: bool) -> void:
		drive.hold(KEY_UP, pressed)
		held = pressed

	func run(seconds: float) -> float:
		var spent := 0.0
		while spent < seconds:
			var dt: float = lengths[seen.size() % lengths.size()]
			drive.frame(dt)
			spent += dt
			# Read fixed-point observations directly. One metre and one elevation
			# step each have 1024 subdivisions. A step is 300 mm.
			var state: Dictionary = drive.view.port.snapshot
			var raw: Vector2i = state.player.position
			var point := Vector3(raw.x, state.player.elevation * 0.3, raw.y) / 1024.0
			var ground := DrawnGround.height(drive.view.terrain, figure.position)
			seen.append({"tick": state.tick, "point": point, "held": held, "ground": ground})
		return spent

	func check(label: String) -> Dictionary:
		return HandedPoses.check(label, figure.handed, seen, 1.0 / 64.0)


## Replay the observed three-tick gap across x=15 at z=6.5. The display is just
## short of tick 4770 before the 30 Hz frame. The two slopes meet beside a cliff.
class RidgeWorld extends ScriptedWorld:
	func snapshot() -> Dictionary:
		var state := super.snapshot()
		state.tick += 4768
		return state


func _cross_the_ridge() -> String:
	var cells := ScriptedWorld.meadow(Vector2i(20, 10))
	# A ridge one step high runs north to south between cells 14 and 15 of row 6, which
	# then read (1, 2, 1, 2) and (2, 2, 2, 1); south of them rock climbs to a cliff.
	for corner: Vector2i in [Vector2i(15, 6), Vector2i(16, 6), Vector2i(15, 7)]:
		ScriptedWorld.set_corner(cells, corner, 2)
	for x in [14, 15]:
		cells[Vector2i(x, 7)].ground = "rock"
	for x in [14, 15, 16]:
		ScriptedWorld.set_corner(cells, Vector2i(x, 8), 8)
	var world := RidgeWorld.new(cells, Vector2(15 + 77.0 / 1024, 6.5))
	var figure := RecordingFigure.new()
	var drive := Driver.new(self, world, figure)
	var failure := _on_surface(drive, figure, "spawn")
	if figure.position.distance_to(Vector3(15.075195, 0.577441, 6.5)) > 0.0001:
		failure = "missed the first slope sample: %s" % figure.position
	# Accumulate a fractional world tick with the display pinned to the spawn sample.
	drive.frame(0.95 / 64)
	drive.frame(4.0836 / 64 - 1.0 / 30)
	var before: int = drive.view.port.snapshot.tick
	world.warp(Vector2(15 - 38.0 / 1024, 6.5))
	drive.frame(1.0 / 30)
	var clock: float = figure.handed.back().sim_time * 64
	if before != 4770 or drive.view.port.snapshot.tick != 4773 or not is_finite(clock) or absf(clock - 4772.084) > 0.0005:
		failure = "missed ridge phase: %d to %d at %.6f" % [before, drive.view.port.snapshot.tick, clock]
	if failure == "" and Vector2(figure.position.x, figure.position.z).distance_to(Vector2(14.9972, 6.5)) > 0.0001:
		failure = "skipped the ridge crossing: %s" % figure.position
	if failure == "":
		failure = _on_surface(drive, figure, "ridge at 4772.084")
	drive.face(Vector2.LEFT)
	drive.hold(KEY_UP, true)
	for i in 12:
		drive.frame()
		if failure == "":
			failure = _on_surface(drive, figure, "descent beside cliff %d" % i)
	drive.hold(KEY_UP, false)
	if failure == "" and (figure.position.x >= 14.4 or figure.position.y >= 0.42):
		failure = "never descended beside the cliff: %s" % figure.position
	await drive.dispose()
	return failure


func _on_surface(drive: Driver, figure: Node3D, label: String) -> String:
	var at: Vector3 = figure.handed.back().at
	var ground := DrawnGround.height(drive.view.terrain, at)
	if not at.is_finite() or not is_finite(ground) or absf(ground - at.y) > 0.0001:
		return "%s: handed %s, drawn ground %.6f" % [label, at, ground]
	return ""


## Two 179-degree headings meet at north, not at zero or at the newest sample.
func _turn_across_north() -> String:
	var world := ScriptedWorld.new(ScriptedWorld.meadow(Vector2i(12, 12)), Vector2(6.5, 6.5))
	var figure := RecordingFigure.new()
	var drive := Driver.new(self, world, figure)
	drive.face(Vector2.from_angle(deg_to_rad(-89)))
	drive.hold(KEY_UP, true)
	drive.frame(1.0 / 64)
	drive.frame(0.5 / 64)
	drive.face(Vector2.from_angle(deg_to_rad(-91)))
	drive.frame(0.5 / 64)
	var pose: Dictionary = figure.handed.back()
	drive.hold(KEY_UP, false)
	await drive.dispose()
	if absf(pose.sim_time * 64 - 1.5) > 1e-6 or absf(absf(rad_to_deg(pose.heading)) - 180) > 0.05:
		return "expected north halfway through the turn at tick 1.5, got %s" % [pose]
	return ""
