extends SceneTree
## Rules made for treads (#291) act on treads alone. On all ground that reports none (flat, every slope
## one can walk, level or up and down, and one-cell stairs) the traveller goes and stands over the plane
## under the body, whatever it does: it stands, starts, stops and starts again at once, turns, gets down and
## up at any moment, strikes with any weapon and is struck, at 30, 60 and 144 Hz.
## 1. One who is told of the ground under each foot is drawn exactly as one who is not, picture for
##    picture, with the same footsteps, and the camera goes by the height of the body.
## 2. Off stairs, neither hips nor head nor a standing sole moves further in one picture than LIMITS.
## 3. A foot that bears is no higher over the plane than the limit there.
## The first holds back the rules that ask for the ground, the others also those that forget to.

const Figure := preload("res://actor/protagonist_figure.gd")
const Footfall := preload("res://actor/tests/footfall_test.gd")
const Rule := preload("res://actor/tests/crouch_turn_blow_test.gd")
const Toggle := preload("res://actor/tests/crouch_action_toggle_test.gd")
const Gear := preload("res://actor/combat_gear.gd")
const Crouch := preload("res://actor/crouch.gd")
const Kit := preload("res://explore/v1_look/kit.gd")
const StairView := preload("res://explore/stair_view.gd")
const TPS := Rule.TPS
const RATES: Array[float] = [30.0, 60.0, 144.0]
const ARMORS: Array[String] = ["", "vest", "scale_armor"]
const WAYS := 8
## How often the crouch key goes, spread evenly over a change of posture or a pair of steps.
const PHASES := 12
const CASES := 144
## A sole that goes less far than this over the ground in one picture stands on it [m].
const STANDS := 0.002
## The furthest that main went in one picture over the plane under the body, in 5760 such cases on slopes and
## flat ground, and a tenth more [mm].
const LIMITS := {
	"get down and up": {"hips": 17.0, "head": 30.0, "sole": 4.0, "bears": 1.0},
	"get down and up going": {"hips": 31.0, "head": 36.0, "sole": 18.0, "bears": 2.0},
	"stop and go": {"hips": 22.0, "head": 25.0, "sole": 50.0, "bears": 29.0},
	"turn": {"hips": 61.0, "head": 61.0, "sole": 66.0, "bears": 21.0},
	"strike": {"hips": 84.0, "head": 99.0, "sole": 37.0, "bears": 17.0},
	"be struck": {"hips": 98.0, "head": 109.0, "sole": 67.0, "bears": 27.0},
}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 291466
	var grounds := _grounds()
	var weapons: Array[String] = Gear.weapon_keys()
	var most := {}
	var failure := ""
	var steps := 0
	var pictures := 0
	var actions := ACTIONS.keys()
	for c in CASES:
		var action: String = actions[c % actions.size()]
		var turn := c / actions.size()
		var low := turn % 2 == 1
		var phase := (turn / 2) % PHASES
		var case := {
			"name": "%d %s" % [c, action], "ground": grounds[(c * 7 + turn) % grounds.size()], "low": low,
			"hz": RATES[(phase + turn) % RATES.size()], "way": TAU * ((turn * 3 + c) % WAYS) / WAYS + rng.randf_range(-0.3, 0.3),
			"look": {"hand": weapons[turn % weapons.size()], "body": ARMORS[turn % ARMORS.size()]},
			"from": Vector3(rng.randf(), 0.0, rng.randf()), "does": ACTIONS[action].call(rng, float(phase) / PHASES, low),
			"pushed": rng.randf_range(-PI, PI),
		}
		var seen := _play(case)
		steps += seen.steps
		pictures += seen.pictures
		# On a stair the body itself is put a tread or a wall higher at once, and its pose with it.
		for part: String in seen.most if not case.ground[0].begins_with("stair") else {}:
			var key := "%s %s" % [action, part]
			if seen.most[part] > most.get(key, [0.0])[0]:
				most[key] = [seen.most[part], case.name, case.ground[0], "low" if low else "upright", case.hz]
		if failure == "":
			failure = seen.failure
	for action: String in ACTIONS:
		var said := []
		for part: String in LIMITS[action]:
			var got: Array = most.get("%s %s" % [action, part], [0.0])
			said.append("%s %.1f of %.0f" % [part, got[0] * 1000.0, LIMITS[action][part]])
			if failure == "" and got[0] * 1000.0 > LIMITS[action][part]:
				failure = "%s: %s went %.1f mm in one picture, at most %.0f %s" % [action, part, got[0] * 1000.0, LIMITS[action][part], got.slice(1)]
		print("  %s [mm]: %s" % [action, ", ".join(said)])
	print("  %d cases on %d grounds, %d pictures, %d footsteps" % [CASES, grounds.size(), pictures, steps])
	if failure == "" and steps < CASES * 3:
		failure = "only %d footsteps" % steps
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


## [name, height at a point, whether a stair is there] of every ground.
func _grounds() -> Array:
	var out := []
	for a in 3: for b in 3: for c in 3: for d in 3:
		if [a, b, c, d].min() > 0 or maxi(maxi(absi(a - b), absi(c - d)), maxi(absi(a - c), absi(b - d))) > 1:
			continue
		var at: Array[int] = [a, b, c, d]
		# Each cell next to it is its mirror image, so that one goes on from it on to it.
		out.append(["slope %s up and down" % [at], func(p: Vector3) -> float:
			var x := floori(p.x)
			var z := floori(p.z)
			var high := func(i: int, j: int) -> int: return at[posmod(x + i, 2) + 2 * posmod(z + j, 2)]
			return Kit.ground_height({"corners": Vector4i(high.call(0, 0), high.call(1, 0), high.call(0, 1), high.call(1, 1))}, 0.3, p.x - x, p.z - z),
			func(_p: Vector3) -> bool: return false])
		if a - b == c - d and at.max() > 0:
			out.append(["slope %s on and on" % [at], func(p: Vector3) -> float: return 0.3 * (p.x * (b - a) + p.z * (c - a)),
				func(_p: Vector3) -> bool: return false])
	for kind: String in ["down", "up"]:
		var heights := {}
		var on := func(p: Vector3) -> bool: return posmod(floori(p.x), 2) == 0 and posmod(floori(p.z), 2) == 0
		for twice in 2:
			out.append(["stair " + kind, func(p: Vector3) -> float:
				if not on.call(p):
					return 0.0
				var at := Vector2i((Vector2(p.x, p.z) - Vector2(p.x, p.z).floor()) * 32.0)
				if not heights.has(at):
					heights[at] = StairView.stand_height(kind, Vector3(0.5, 0.0, 0.5), Vector3(at.x + 0.5, 0.0, at.y + 0.5) / 32.0)
				return heights[at],
				on])
	return out


## What each does: {legs: [until, goes, turned to], keys: when the crouch key goes, blows: [at, windup,
## strike, recover], hurt: [from, to]} in seconds, `phase` being how far the key is along in what it meets.
const NOTHING := {"keys": [], "blows": [], "hurt": []}
static var ACTIONS := {
	"get down and up": func(rng: RandomNumberGenerator, phase: float, _low: bool) -> Dictionary:
		# Down, up again at `phase` of that, and once more from wherever it is.
		var first := rng.randf_range(0.1, 0.2)
		var keys: Array[float] = [first, first + (0.03 + phase) * Crouch.GOES_DOWN * 1.4, first + 0.7]
		return NOTHING.merged({"legs": [[1.25, false, 0.0]], "keys": keys}, true),
	"get down and up going": func(rng: RandomNumberGenerator, phase: float, low: bool) -> Dictionary:
		# At `phase` of a pair of steps, and once more about when it stops.
		var pair := 1.1 if low else 0.42
		var first := 0.5 + phase * pair
		return NOTHING.merged({"legs": [[0.1, false, 0.0], [first + 0.5, true, 0.0], [first + 1.0, false, 0.0]],
			"keys": [first, first + rng.randf_range(0.35, 0.65)]}, true),
	"stop and go": func(rng: RandomNumberGenerator, phase: float, _low: bool) -> Dictionary:
		var legs := [[0.1, false, 0.0]]
		for i in 2:
			legs.append([legs[-1][0] + rng.randf_range(0.15, 0.6), true, 0.0])
			legs.append([legs[-1][0] + 0.03 + 0.37 * fposmod(phase + i * 0.5, 1.0), false, 0.0])
		legs.append([legs[-1][0] + 0.4, true, 0.0])
		legs.append([legs[-1][0] + 0.4, false, 0.0])
		return NOTHING.merged({"legs": legs}, true),
	"turn": func(rng: RandomNumberGenerator, phase: float, _low: bool) -> Dictionary:
		var to := rng.randf_range(0.6, PI) * (1.0 if rng.randf() < 0.5 else -1.0)
		return NOTHING.merged({"legs": [[0.1, false, 0.0], [0.5 + phase * 0.4, true, 0.0], [1.2, true, to], [1.4, false, to],
			[1.44, true, rng.randf_range(-PI, PI)], [2.0, false, 0.0]]}, true),
	"strike": func(rng: RandomNumberGenerator, phase: float, _low: bool) -> Dictionary:
		# Out of a walk or a stand, twice, and off again before or after it is over.
		var at := 0.3 + phase * 0.42
		var blows := []
		var legs := [[0.05, false, 0.0], [at, rng.randf() < 0.6, 0.0]]
		for i in 2:
			blows.append([at, rng.randf_range(0.2, 0.3), rng.randf_range(0.08, 0.13), rng.randf_range(0.1, 0.45)])
			at += blows[-1][1] + blows[-1][2] + blows[-1][3]
		legs.append_array([[at, false, 0.0], [at + 0.35, rng.randf() < 0.7, 0.0], [at + 0.7, false, 0.0]])
		return NOTHING.merged({"legs": legs, "blows": blows}, true),
	"be struck": func(rng: RandomNumberGenerator, phase: float, _low: bool) -> Dictionary:
		var at := 0.3 + phase * 0.42
		var to := at + rng.randf_range(0.15, 0.3)
		return NOTHING.merged({"legs": [[0.05, false, 0.0], [at, rng.randf() < 0.6, 0.0], [to, false, 0.0],
			[to + 0.4, rng.randf() < 0.6, 0.0], [to + 0.8, false, 0.0]], "hurt": [at, to]}, true),
}


## Plays a case with one who is told of the ground under its feet and one who is not.
func _play(case: Dictionary) -> Dictionary:
	var does: Dictionary = case.does
	var height: Callable = case.ground[1]
	var is_stair: Callable = case.ground[2]
	var hz: float = case.hz
	var seconds: float = does.legs[-1][0]
	var out := {"failure": "", "steps": 0, "pictures": int(seconds * hz), "most": {"hips": 0.0, "head": 0.0, "sole": 0.0, "bears": 0.0}}
	var track := _track(case, seconds)
	var bodies: Array[Node3D] = []
	var heard: Array = [[], []]
	for told in 2:
		var figure: Node3D = Figure.new()
		figure.auto_advance = false
		if told == 1:
			figure.foot_ground = func(p: Vector3) -> Dictionary:
				return {"y": height.call(p), "stair": is_stair.call(p), "tread_z": NAN, "grade": 0.0}
		root.add_child(figure)
		figure.crouched = case.low
		figure.wear(case.look)
		var at: Vector3 = case.from
		at.y = height.call(at)
		figure.teleport(at, case.way)
		figure.off = 0.0
		for i in 12:
			figure.place(at, case.way, false, i * 0.04 - 1.0)
			figure.advance(0.04)
		figure.footstep.connect(func(foot: StringName) -> void: heard[told].append(foot))
		bodies.append(figure)
	var sk: Skeleton3D = bodies[1].skeleton()
	var hips := sk.find_bone("pelvis")
	var head := sk.find_bone("head")
	var keys: Array = does.keys.duplicate()
	var low: bool = case.low
	var sway: RefCounted = null
	var was := {}
	for i in range(1, out.pictures + 1):
		var t := i / hz
		while not keys.is_empty() and t >= keys[0]:
			keys.pop_front()
			low = not low
		var now: Dictionary = track.at(t)
		var at: Vector3 = case.from + now.pos
		at.y = height.call(at)
		var state := _combat(does, t)
		state.heading = now.yaw
		if not does.hurt.is_empty() and t >= does.hurt[0]:
			if sway == null:
				sway = Toggle._blow_from(case.pushed, 0.55 if case.look.body != "" else 1.0)
			sway.look({"phase": state.phase, "phase_start_tick": 0, "phase_end_tick": int((does.hurt[1] - does.hurt[0]) * TPS)}, (t - does.hurt[0]) * TPS, TPS)
		for figure in bodies:
			figure.crouched = low
			figure.struck = sway if sway != null and not sway.is_over() else null
			figure.off = angle_difference(now.yaw, now.bound)
			figure.place(at, now.yaw, now.moving, t)
			if not figure.present_combat(state, state.progress, false, {}, 1.0 / hz):
				figure.advance(1.0 / hz)
		var where := "case %s (%s, %s, %s, %d Hz) at %.3f s" % [case.name, case.ground[0], "low" if case.low else "upright", case.look, hz, t]
		if out.failure == "":
			out.failure = _apart(bodies, heard, where)
		var own := Transform3D(Basis.IDENTITY, at).affine_inverse() * sk.global_transform
		var is_now := {"hips": (own * sk.get_bone_global_pose(hips)).origin.y, "head": (own * sk.get_bone_global_pose(head)).origin.y}
		for part: String in is_now:
			if was.has(part):
				out.most[part] = maxf(out.most[part], absf(is_now[part] - was[part]))
		var gait: RefCounted = bodies[1]._gait
		for leg in 2:
			var sole := Footfall.corners(bodies[1], Footfall.FEET[leg])
			var lowest: float = sole.map(func(p: Vector3) -> float: return p.y).min() - at.y
			var middle := (sole[0] + sole[3]) * 0.5
			if was.has(leg):
				# It stands if it goes over the ground no faster than it could slip.
				var went: Vector3 = middle - was[leg][1]
				if Vector2(went.x, went.z).length() < STANDS:
					out.most.sole = maxf(out.most.sole, absf(lowest - was[leg][0]))
				if gait.active and gait.legs[leg].planted and was[leg][2]:
					out.most.bears = maxf(out.most.bears, lowest)
			is_now[leg] = [lowest, middle, gait.active and gait.legs[leg].planted]
		was = is_now
	out.steps = heard[1].size()
	for figure in bodies:
		figure.free()
	return out


## How the two are not alike, or "".
static func _apart(bodies: Array[Node3D], heard: Array, where: String) -> String:
	var a: Skeleton3D = bodies[0].skeleton()
	var b: Skeleton3D = bodies[1].skeleton()
	for bone in a.get_bone_count():
		var by := a.get_bone_global_pose(bone).origin.distance_to(b.get_bone_global_pose(bone).origin)
		if a.get_bone_pose(bone) != b.get_bone_pose(bone):
			return "%s: told of the ground under its feet, its %s is %.1f mm off" % [where, a.get_bone_name(bone), by * 1000.0]
	if heard[0] != heard[1]:
		return "%s: told of the ground under its feet, it is heard to step %s and not %s" % [where, heard[1], heard[0]]
	if bodies[1].smooth_ground_y() != bodies[1].position.y:
		return "%s: the camera goes %.1f mm off the body" % [where, (bodies[1].smooth_ground_y() - bodies[1].position.y) * 1000.0]
	return ""


## The world's own way of going and turning, with the posture as the keys have it.
static func _track(case: Dictionary, seconds: float) -> Rule.RuleTrack:
	var track := Rule.RuleTrack.new(case.low)
	track.yaw = case.way
	track.bound = case.way
	track.samples[0].merge({"yaw": case.way, "bound": case.way}, true)
	var leg := 0
	var keys: Array = case.does.keys.duplicate()
	for tick in range(1, int(seconds * TPS) + 3):
		while leg < case.does.legs.size() - 1 and tick / TPS >= case.does.legs[leg][0]:
			leg += 1
		if not keys.is_empty() and tick / TPS >= keys[0]:
			keys.pop_front()
			track.low = not track.low
		track.step_tick(case.does.legs[leg][1], case.way + case.does.legs[leg][2])
	return track


static func _combat(does: Dictionary, t: float) -> Dictionary:
	var out := {"observed_id": 0, "phase": "idle", "progress": 0.0, "phase_start_tick": 0, "phase_end_tick": 1}
	var spans := []
	for blow: Array in does.blows:
		var from: float = blow[0]
		for i in 3:
			spans.append([["windup", "strike", "recover"][i], from, from + blow[i + 1]])
			from += blow[i + 1]
	if not does.hurt.is_empty():
		spans.append(["hurt", does.hurt[0], does.hurt[1]])
	for span: Array in spans:
		if t >= span[1] and t < span[2]:
			out.merge({"phase": span[0], "progress": (t - span[1]) / (span[2] - span[1]),
				"phase_start_tick": int(span[1] * TPS), "phase_end_tick": int(span[2] * TPS)}, true)
	return out
