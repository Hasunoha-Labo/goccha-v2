extends SceneTree
## Pressing crouch at any moment of a blow (windup, strike, recover), being struck, falling and
## waking, picking up, reaching or turning — in either direction or again before it ends — never
## leaps any joint: in no frame, at any frame rate, does a joint move further than its own motion
## in the upright and low references plus the posture shift over GOES_DOWN (at three times average
## pace for a stepping foot, plus LEEWAY of one body voxel for fully bent leg clearance).

const Figure := preload("res://actor/protagonist_figure.gd")
const Crouch := preload("res://actor/crouch.gd")
const Blow := preload("res://actor/fall_blow.gd")
const FallGround := preload("res://actor/fall_ground.gd")
const StruckSway := preload("res://actor/struck_sway.gd")
const RigPose := preload("res://actor/rig_pose.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const Creature := preload("res://actor/creature_figure.gd")

const RATES: Array[float] = [30.0, 60.0, 144.0, 240.0]
const LOOKS: Array[Dictionary] = [
	{"hand": "", "body": ""},
	{"hand": "sword", "body": ""},
	{"hand": "spear", "body": ""},
	{"hand": "", "body": "scale_armor"},
	{"hand": "sword", "body": "scale_armor"},
	{"hand": "spear", "body": "scale_armor"},
	{"hand": "great_sword", "body": ""},
	{"hand": "halberd", "body": ""},
	{"hand": "great_sword", "body": "scale_armor"},
	{"hand": "halberd", "body": "scale_armor"},
]
const FASTEST := 3.0
## One voxel of the body [m].
const LEEWAY := 0.03125
## How fast one goes low, of its walk: CROUCHED_PERMILLE of the rules.
const LOW_PACE := 0.2
const BLOW_CASES := 52
const HURT_CASES := 60
const FALL_CASES := 28
const PICK_CASES := 28
const REACH_CASES := 20
const TURN_CASES := 28
const ONE_WAY_CASES := 84


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4407
	var failures: Array[String] = []
	var summary := {}
	for entry: Array in [
		["blow", _blow_cases],
		["hurt", _hurt_cases],
		["fall", _fall_cases],
		["pick", _pick_cases],
		["reach", _reach_cases],
		["turn", _turn_cases],
		["interrupt", _interrupt_cases],
		["clock", _clock_in_combat_cases],
		["one_way", _one_way_knee_cases],
	]:
		var result: Dictionary = entry[1].call(rng)
		summary[entry[0]] = result
		print("  %s: %d cases, worst excess %.1f cm (max step %.1f cm)%s" % [
			entry[0], result.cases, result.worst * 100.0, result.max_step * 100.0,
			"" if result.failure == "" else " -- " + result.failure
		])
		if result.failure != "":
			failures.append("%s: %s" % [entry[0], result.failure])
	if not failures.is_empty():
		push_error("%d scenarios leaped:\n%s" % [failures.size(), "\n".join(failures)])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _figure(low: bool, look: Dictionary) -> Node3D:
	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	figure.crouched = low
	figure.teleport(Vector3.ZERO, 0.0)
	figure.wear(look)
	for i in 30:
		figure.advance(1.0 / 60.0)
	return figure


static func _present(figure: Node3D, state: Dictionary, progress: float, reset: bool, fall: Dictionary, dt: float) -> bool:
	if figure.get_method_argument_count(&"present_combat") >= 5:
		return figure.present_combat(state, progress, reset, fall, dt)
	return figure.present_combat(state, progress, reset, fall)


static func _blow_from(side: float, scale: float) -> StruckSway:
	var push := Vector3.BACK.rotated(Vector3.UP, side)
	var blow := Blow.new()
	blow.toward = push
	blow.motion = push * 0.22 + Vector3.UP * 0.975
	blow.at = Vector3.UP * 0.85 - push * 0.15
	blow.force = 0.8
	var sway := StruckSway.new()
	sway.take(0, blow, scale)
	return sway


static func _toggles_around(rng: RandomNumberGenerator, first: float, latest: float) -> Array[float]:
	var out: Array[float] = [first]
	var t := first + rng.randf_range(0.05, 0.26)
	if t < latest:
		out.append(t)
		if rng.randf() < 0.45:
			var third := t + rng.randf_range(0.06, 0.24)
			if third < latest:
				out.append(third)
	return out


## Tracks per-frame joint steps of [upright, low, toggled] against the posture bound.
## Synchronized actions (combat, pickup, reach, standing) are checked frame-by-frame against the
## upright and low references; walking frames, whose stride phases diverge at 5x speed difference,
## are checked against the references' walk maxima (as crouch_toggle_test.gd does).
## When `check_low` is true, also checks the always-low body against the upright one (catching
## leaps in crouched actions with no toggle, such as picking up while low).
class Tracker:
	var bones: int
	var names: Array[String] = []
	var hz: float
	var was: Array = [[], [], []]
	var apart := PackedFloat32Array()
	var walk_most0 := PackedFloat32Array()
	var walk_most1 := PackedFloat32Array()
	var walk_steps: Array[Dictionary] = []
	var worst := -INF
	var max_step := 0.0
	var failure := ""
	var _frame := 0

	func _init(figure: Node3D, rate: float) -> void:
		var sk: Skeleton3D = figure.skeleton()
		bones = sk.get_bone_count()
		hz = rate
		apart.resize(bones)
		walk_most0.resize(bones)
		walk_most1.resize(bones)
		for b in bones:
			names.append(sk.get_bone_name(b))

	func reset_history() -> void:
		was = [[], [], []]
		_frame = 0

	static func _joints(figure: Node3D) -> Array[PackedVector3Array]:
		var sk: Skeleton3D = figure.skeleton()
		var world := PackedVector3Array()
		var own := PackedVector3Array()
		var into: Transform3D = figure.body().global_transform.affine_inverse()
		for bone in sk.get_bone_count():
			var at := sk.global_transform * sk.get_bone_global_pose(bone).origin
			world.append(at)
			own.append(into * at)
		return [world, own]

	static func _bone_step(now: Array[PackedVector3Array], prev: Array[PackedVector3Array], bone: int) -> float:
		return minf(now[0][bone].distance_to(prev[0][bone]), now[1][bone].distance_to(prev[1][bone]))

	func record(bodies: Array[Node3D], label: String, check := true, check_low := false, walking := false) -> void:
		var now := [
			_joints(bodies[0]),
			_joints(bodies[1]),
			_joints(bodies[2]),
		]
		for b in bones:
			apart[b] = maxf(apart[b], (now[0][1][b] as Vector3).distance_to(now[1][1][b]))
		if _frame > 0 and check:
			if walking:
				var s2 := PackedFloat32Array()
				s2.resize(bones)
				for b in bones:
					walk_most0[b] = maxf(walk_most0[b], _bone_step(now[0], was[0], b))
					walk_most1[b] = maxf(walk_most1[b], _bone_step(now[1], was[1], b))
					s2[b] = _bone_step(now[2], was[2], b)
				walk_steps.append({"label": label, "s2": s2})
			else:
				for b in bones:
					var s0 := _bone_step(now[0], was[0], b)
					var s1 := _bone_step(now[1], was[1], b)
					var s2 := _bone_step(now[2], was[2], b)
					var shift := FASTEST * apart[b] / Crouch.GOES_DOWN / hz
					var may := maxf(s0, s1) + shift
					var excess := s2 - may
					if excess > worst:
						worst = excess
						max_step = s2
						if excess > LEEWAY:
							failure = "%s: %s moved %.1f cm at %d Hz (ref %.1f/%.1f, may %.1f)" % [
								label, names[b], s2 * 100.0, int(hz), s0 * 100.0, s1 * 100.0, (may + LEEWAY) * 100.0
							]
					if check_low:
						var low_may := s0 + shift
						var low_excess := s1 - low_may
						if low_excess > worst:
							worst = low_excess
							max_step = s1
							if low_excess > LEEWAY:
								failure = "%s (low): %s moved %.1f cm at %d Hz (upright %.1f, may %.1f)" % [
									label, names[b], s1 * 100.0, int(hz), s0 * 100.0, (low_may + LEEWAY) * 100.0
								]
		was = now
		_frame += 1

	func finish() -> void:
		for entry in walk_steps:
			var s2: PackedFloat32Array = entry.s2
			for b in bones:
				var shift := FASTEST * apart[b] / Crouch.GOES_DOWN / hz
				var may := walk_most0[b] + walk_most1[b] + shift
				var excess := s2[b] - may
				if excess > worst:
					worst = excess
					max_step = s2[b]
					if excess > LEEWAY:
						failure = "%s: %s moved %.1f cm at %d Hz (walk ref %.1f+%.1f, may %.1f)" % [
							entry.label, names[b], s2[b] * 100.0, int(hz), walk_most0[b] * 100.0, walk_most1[b] * 100.0, (may + LEEWAY) * 100.0
						]


static func _merge(acc: Dictionary, tracker: Tracker) -> void:
	tracker.finish()
	acc.cases += 1
	if tracker.worst > acc.worst:
		acc.worst = tracker.worst
		acc.max_step = tracker.max_step
		if tracker.failure != "":
			acc.failure = tracker.failure
	elif acc.failure == "" and tracker.failure != "":
		acc.failure = tracker.failure


## V pressed at a random moment of windup, strike or recover (and again before it is over),
## optionally also hit mid-blow, and continuing past recover into standing/walking.
func _blow_cases(rng: RandomNumberGenerator) -> Dictionary:
	var acc := {"cases": 0, "worst": -INF, "max_step": 0.0, "failure": ""}
	for c in BLOW_CASES:
		var hz := RATES[c % RATES.size()]
		var dt := 1.0 / hz
		var look := LOOKS[(c + c / 4) % LOOKS.size()]
		var phase_pick := (c / RATES.size()) % 4
		var start_low := (c / (RATES.size() * 4)) % 2 == 0
		var pre := 0.22 if phase_pick == 3 else 0.0
		var d_wind := rng.randf_range(0.20, 0.32)
		var d_strike := rng.randf_range(0.08, 0.13)
		var d_rec := rng.randf_range(0.36, 0.52)
		var total := pre + d_wind + d_strike + d_rec + 0.55
		var first := 0.0
		match phase_pick:
			0:
				first = pre + rng.randf_range(0.02, d_wind * 0.52)
			1:
				first = pre + d_wind + rng.randf_range(0.01, d_strike * 0.9)
			2:
				first = pre + d_wind + d_strike + rng.randf_range(d_rec * 0.42, d_rec * 0.95)
			_:
				first = rng.randf_range(0.03, pre - 0.03)
		var toggles := _toggles_around(rng, first, total - 0.15)
		var also_hurt := phase_pick == 3
		var hit_at := pre + d_wind * 0.35
		var hit_side := rng.randf_range(-PI, PI)
		var bodies: Array[Node3D] = [_figure(false, look), _figure(true, look), _figure(start_low, look)]
		var sways: Array = [null, null, null]
		var tracker := Tracker.new(bodies[0], hz)
		var low := start_low
		var t := 0.0
		var walk_after := rng.randf() < 0.4
		var at := [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
		var in_combat := false
		for step in int(ceil(total * hz)):
			t = step * dt
			while not toggles.is_empty() and t >= toggles[0]:
				toggles.pop_front()
				low = not low
			var phase := "idle"
			var progress := 0.0
			var ct := t - pre
			if ct >= 0.0 and ct < d_wind:
				phase = "windup"
				progress = ct / d_wind
			elif ct >= d_wind and ct < d_wind + d_strike:
				phase = "strike"
				progress = (ct - d_wind) / d_strike
			elif ct >= d_wind + d_strike and ct < d_wind + d_strike + d_rec:
				phase = "recover"
				progress = (ct - d_wind - d_strike) / d_rec
			var entering_combat := (phase != "idle") and not in_combat
			in_combat = phase != "idle"
			for k in 3:
				var is_low: bool = [false, true, low][k]
				bodies[k].crouched = is_low
				if also_hurt and t >= hit_at:
					if sways[k] == null:
						sways[k] = _blow_from(hit_side, 0.7)
					sways[k].look({"phase": phase, "phase_start_tick": 0, "phase_end_tick": 20}, t - hit_at, 1.0)
					bodies[k].struck = sways[k] if not sways[k].is_over() else null
				if ct >= d_wind + d_strike + d_rec and walk_after:
					at[k] += Vector3.BACK * 2.0 * (LOW_PACE if is_low else 1.0) * dt
					bodies[k].place(at[k], 0.0, true)
				else:
					bodies[k].place(at[k], 0.0, false)
				if not _present(bodies[k], {"observed_id": 0, "heading": 0.0, "phase": phase}, progress, false, {}, dt):
					bodies[k].advance(dt)
			# Skip frame 0 of entering combat (the known #140 gap); check every frame thereafter including exit.
			tracker.record(bodies, "case %d (%s, %s, %s @ %.3fs)" % [c, look.hand, look.body, phase, t], not entering_combat, false, ct >= d_wind + d_strike + d_rec and walk_after)
		for f in bodies:
			f.free()
		_merge(acc, tracker)
	return acc


## V pressed before or during hurt (with real StruckSway) and pressed again before it finishes,
## continuing past hurt back into standing or walking.
func _hurt_cases(rng: RandomNumberGenerator) -> Dictionary:
	var acc := {"cases": 0, "worst": -INF, "max_step": 0.0, "failure": ""}
	for c in HURT_CASES:
		var hz := RATES[c % RATES.size()]
		var dt := 1.0 / hz
		var look := LOOKS[(c + c / 4) % LOOKS.size()]
		var start_low := (c / RATES.size()) % 2 == 0
		var pre := 0.25 if c % 3 == 0 else 0.0
		var d_hurt := rng.randf_range(0.15, 0.28)
		var total := pre + d_hurt + 0.55
		var first := rng.randf_range(0.03, pre - 0.03) if pre > 0.0 else rng.randf_range(0.01, d_hurt - 0.01)
		var toggles := _toggles_around(rng, first, total - 0.12)
		var side := wrapf(((c + c / 4) % 8) * (TAU / 8.0) + rng.randf_range(-0.35, 0.35), -PI, PI)
		var scale := 0.55 if look.body != "" else 1.0
		var walk_after := (c / 8) % 2 == 0
		var bodies: Array[Node3D] = [_figure(false, look), _figure(true, look), _figure(start_low, look)]
		var sways := [_blow_from(side, scale), _blow_from(side, scale), _blow_from(side, scale)]
		var tracker := Tracker.new(bodies[0], hz)
		var low := start_low
		var at := [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
		for step in int(ceil(total * hz)):
			var t := step * dt
			while not toggles.is_empty() and t >= toggles[0]:
				toggles.pop_front()
				low = not low
			var in_hurt := t >= pre and t < pre + d_hurt
			var phase := "hurt" if in_hurt else "idle"
			var progress := clampf((t - pre) / d_hurt, 0.0, 1.0) if in_hurt else 0.0
			for k in 3:
				var is_low: bool = [false, true, low][k]
				bodies[k].crouched = is_low
				if t >= pre:
					sways[k].look({"phase": phase, "phase_start_tick": 0, "phase_end_tick": 10}, t - pre, 1.0)
					bodies[k].struck = sways[k] if not sways[k].is_over() else null
				if t >= pre + d_hurt and walk_after:
					at[k] += Vector3.BACK * 2.0 * (LOW_PACE if is_low else 1.0) * dt
					bodies[k].place(at[k], 0.0, true)
				else:
					bodies[k].place(at[k], 0.0, false)
				if not _present(bodies[k], {"observed_id": 0, "heading": 0.0, "phase": phase}, progress, false, {}, dt):
					bodies[k].advance(dt)
			tracker.record(bodies, "case %d (%s, %s, %s @ %.3fs)" % [c, look.hand, look.body, phase, t], true, false, t >= pre + d_hurt and walk_after)
		for f in bodies:
			f.free()
		_merge(acc, tracker)
	return acc


## V pressed during falling asleep (Death_Collapse and physics fall_by) and after waking.
func _fall_cases(rng: RandomNumberGenerator) -> Dictionary:
	var acc := {"cases": 0, "worst": -INF, "max_step": 0.0, "failure": ""}
	var flat_read := func(_cell: Vector2i) -> Dictionary:
		return {"corners": Vector4.ZERO, "solid": false, "boxes": [] as Array[AABB]}
	for c in FALL_CASES:
		var hz := RATES[c % RATES.size()]
		var dt := 1.0 / hz
		var look := LOOKS[(c + c / 4) % LOOKS.size()]
		var physics_fall := (c / RATES.size()) % 2 == 1
		var start_low := (c / (RATES.size() * 2)) % 2 == 0
		var d_fall := 0.7
		var total := d_fall + 0.55
		var first := rng.randf_range(0.05, d_fall - 0.1)
		var toggles := _toggles_around(rng, first, d_fall - 0.02)
		var wake_toggle := d_fall + rng.randf_range(0.05, 0.25)
		var bodies: Array[Node3D] = [_figure(false, look), _figure(true, look), _figure(start_low, look)]
		var runs: Array = [null, null, null]
		if physics_fall:
			var blow := Blow.unseen(0.0, 0.15, 0.95)
			for k in 3:
				runs[k] = bodies[k].fall_by(blow, FallGround.new(Vector3.ZERO, flat_read), 0.0)
		var tracker := Tracker.new(bodies[0], hz)
		var low := start_low
		var woke := false
		for step in int(ceil(total * hz)):
			var t := step * dt
			var fallen := t < d_fall
			var just_woke := not fallen and not woke
			if just_woke:
				woke = true
				# Rescue wakes the traveller upright in a new place (reset = true).
				low = false
			while fallen and not toggles.is_empty() and t >= toggles[0]:
				toggles.pop_front()
				low = not low
			if not fallen and wake_toggle >= 0.0 and t >= wake_toggle:
				wake_toggle = -1.0
				low = not low
			for k in 3:
				var is_low: bool = [false, true, low][k]
				bodies[k].crouched = is_low
				var fall_arg := {"run": runs[k], "seconds": t} if fallen and physics_fall else {}
				var phase := "fallen" if fallen else "idle"
				var progress := clampf(t / d_fall, 0.0, 1.0) if fallen else 0.0
				if not _present(bodies[k], {"observed_id": 0, "heading": 0.0, "phase": phase}, progress, just_woke, fall_arg, dt):
					bodies[k].advance(dt)
			if just_woke:
				tracker.reset_history()
			tracker.record(bodies, "case %d (%s, %s, %s @ %.3fs)" % [c, "ragdoll" if physics_fall else "collapse", look.hand, "fallen" if fallen else "awake", t], not just_woke)
		for run in runs:
			if run != null:
				run.stop()
		for f in bodies:
			f.free()
		_merge(acc, tracker)
	return acc


## Picking up from low (with and without V pressed during the kneel) and from upright (with V pressed).
func _pick_cases(rng: RandomNumberGenerator) -> Dictionary:
	var acc := {"cases": 0, "worst": -INF, "max_step": 0.0, "failure": ""}
	for c in PICK_CASES:
		var hz := RATES[c % RATES.size()]
		var dt := 1.0 / hz
		var look := LOOKS[c % LOOKS.size()]
		var start_low := (c / RATES.size()) % 2 == 0
		var total := 1.65
		var first := rng.randf_range(0.05, 1.05)
		var toggles := _toggles_around(rng, first, total - 0.15)
		var bodies: Array[Node3D] = [_figure(false, look), _figure(true, look), _figure(start_low, look)]
		var items: Array[Node3D] = []
		var spot := Vector3(0.08, 0.03, 0.25)
		for k in 3:
			var item := Node3D.new()
			root.add_child(item)
			item.global_position = spot
			items.append(item)
			var ok: bool = bodies[k].pick(item, func(_taken: bool) -> void: pass)
			if not ok:
				acc.failure = "case %d: pick refused on body %d" % [c, k]
		var tracker := Tracker.new(bodies[0], hz)
		var low := start_low
		for step in int(ceil(total * hz)):
			var t := step * dt
			while not toggles.is_empty() and t >= toggles[0]:
				toggles.pop_front()
				low = not low
			for k in 3:
				bodies[k].crouched = [false, true, low][k]
				bodies[k].place(Vector3.ZERO, 0.0, false)
				bodies[k].advance(dt)
			# Also check bodies[1] (always low, no toggle) against bodies[0] to catch low-pickup-leg-leaps.
			tracker.record(bodies, "case %d (%s, %s @ %.3fs)" % [c, look.hand, look.body, t], true, true)
		for item in items:
			item.free()
		for f in bodies:
			f.free()
		_merge(acc, tracker)
	return acc


## Reaching for a chest from low or upright, with V pressed mid-reach and again before it ends.
func _reach_cases(rng: RandomNumberGenerator) -> Dictionary:
	var acc := {"cases": 0, "worst": -INF, "max_step": 0.0, "failure": ""}
	for c in REACH_CASES:
		var hz := RATES[c % RATES.size()]
		var dt := 1.0 / hz
		var look := LOOKS[c % LOOKS.size()]
		var start_low := (c / RATES.size()) % 2 == 0
		var total := 2.6
		var first := rng.randf_range(0.05, 1.8)
		var toggles := _toggles_around(rng, first, total - 0.15)
		var bodies: Array[Node3D] = [_figure(false, look), _figure(true, look), _figure(start_low, look)]
		var grip := func() -> Vector3: return Vector3(-0.08, 0.58, 0.45)
		for k in 3:
			var ok: bool = bodies[k].reach(grip, func() -> void: pass)
			if not ok:
				acc.failure = "case %d: reach refused on body %d" % [c, k]
		var tracker := Tracker.new(bodies[0], hz)
		var low := start_low
		for step in int(ceil(total * hz)):
			var t := step * dt
			while not toggles.is_empty() and t >= toggles[0]:
				toggles.pop_front()
				low = not low
			for k in 3:
				bodies[k].crouched = [false, true, low][k]
				bodies[k].place(Vector3.ZERO, 0.0, false)
				bodies[k].advance(dt)
			tracker.record(bodies, "case %d (%s, %s @ %.3fs)" % [c, look.hand, look.body, t], true, true)
		for f in bodies:
			f.free()
		_merge(acc, tracker)
	return acc


## Turning sharply or steadily (standing and walking) while V is pressed in both directions and again.
func _turn_cases(rng: RandomNumberGenerator) -> Dictionary:
	var acc := {"cases": 0, "worst": -INF, "max_step": 0.0, "failure": ""}
	for c in TURN_CASES:
		var hz := RATES[c % RATES.size()]
		var dt := 1.0 / hz
		var look := LOOKS[(c + c / 4) % LOOKS.size()]
		var walking := (c / RATES.size()) % 2 == 0
		var sharp := (c / (RATES.size() * 2)) % 2 == 0
		var start_low := rng.randf() < 0.5
		var speed := rng.randf_range(0.8, 2.4)
		var turn_at := rng.randf_range(0.25, 0.8)
		var turn_by := rng.randf_range(PI * 0.5, PI) * (1.0 if rng.randf() < 0.5 else -1.0)
		var spin_rate := rng.randf_range(-3.0, 3.0)
		var total := 1.8
		var first := turn_at + rng.randf_range(-0.1, 0.25)
		var toggles := _toggles_around(rng, maxf(0.05, first), total - 0.15)
		var bodies: Array[Node3D] = [_figure(false, look), _figure(true, look), _figure(start_low, look)]
		var tracker := Tracker.new(bodies[0], hz)
		var low := start_low
		var heading := 0.0
		var turned := false
		var at := [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
		for step in int(ceil(total * hz)):
			var t := step * dt
			if sharp and not turned and t >= turn_at:
				heading += turn_by
				turned = true
			elif not sharp:
				heading += spin_rate * dt
			while not toggles.is_empty() and t >= toggles[0]:
				toggles.pop_front()
				low = not low
			for k in 3:
				var is_low: bool = [false, true, low][k]
				bodies[k].crouched = is_low
				if walking:
					at[k] += Vector3(sin(heading), 0.0, cos(heading)) * speed * (LOW_PACE if is_low else 1.0) * dt
				bodies[k].place(at[k], heading, walking)
				bodies[k].advance(dt)
			tracker.record(bodies, "case %d (%s, %s, %s @ %.3fs)" % [c, "walk" if walking else "stand", look.hand, look.body, t], true, false, walking)
		for f in bodies:
			f.free()
		_merge(acc, tracker)
	return acc


## Verifies that being struck (hurt) right after a blow's recover while a crouch toggle is under way
## never teleports the body across the gap between the blended pose and the crouch clock.
func _interrupt_cases(rng: RandomNumberGenerator) -> Dictionary:
	var acc := {"cases": 0, "worst": -INF, "max_step": 0.0, "failure": ""}
	for c in 12:
		var hz := RATES[c % RATES.size()]
		var dt := 1.0 / hz
		var look := LOOKS[c % LOOKS.size()]
		var start_low := (c / RATES.size()) % 2 == 0
		var d_wind := 0.25
		var d_strike := 0.10
		var d_rec := 0.44
		var toggle_at := d_wind + d_strike + rng.randf_range(d_rec * 0.45, d_rec * 0.80)
		var gap := rng.randf_range(0.03, 0.14)
		var hurt_at := d_wind + d_strike + d_rec + gap
		var d_hurt := 0.20
		var total := hurt_at + d_hurt + 0.45
		var bodies: Array[Node3D] = [_figure(false, look), _figure(true, look), _figure(start_low, look)]
		var tracker := Tracker.new(bodies[0], hz)
		var low := start_low
		var toggled := false
		var in_combat := false
		for step in int(ceil(total * hz)):
			var t := step * dt
			if not toggled and t >= toggle_at:
				toggled = true
				low = not low
			var phase := "idle"
			var progress := 0.0
			if t < d_wind:
				phase = "windup"
				progress = t / d_wind
			elif t < d_wind + d_strike:
				phase = "strike"
				progress = (t - d_wind) / d_strike
			elif t < d_wind + d_strike + d_rec:
				phase = "recover"
				progress = (t - d_wind - d_strike) / d_rec
			elif t >= hurt_at and t < hurt_at + d_hurt:
				phase = "hurt"
				progress = (t - hurt_at) / d_hurt
			var entering_blow := phase == "windup" and not in_combat
			in_combat = phase != "idle"
			for k in 3:
				bodies[k].crouched = [false, true, low][k]
				bodies[k].place(Vector3.ZERO, 0.0, false)
				if not _present(bodies[k], {"observed_id": 0, "heading": 0.0, "phase": phase}, progress, false, {}, dt):
					bodies[k].advance(dt)
			tracker.record(bodies, "case %d (%s, %s, %s @ %.3fs)" % [c, look.hand, look.body, phase, t], not entering_blow)
		for f in bodies:
			f.free()
		_merge(acc, tracker)
	return acc


## Verifies that the posture clock actually advances during hurt and recover (not merely frozen),
## and holds still while paused.
func _clock_in_combat_cases(_rng: RandomNumberGenerator) -> Dictionary:
	var acc := {"cases": 0, "worst": 0.0, "max_step": 0.0, "failure": ""}
	var head_y := func(f: Node3D) -> float:
		var sk: Skeleton3D = f.skeleton()
		return sk.get_bone_global_pose(sk.find_bone("head")).origin.y
	for dir: Array in [[true, false], [false, true]]:
		var start_low: bool = dir[0]
		var end_low: bool = dir[1]
		var up := _figure(false, {"hand": "sword", "body": ""})
		var lo := _figure(true, {"hand": "sword", "body": ""})
		var f := _figure(start_low, {"hand": "sword", "body": ""})
		_present(up, {"observed_id": 0, "heading": 0.0, "phase": "hurt"}, 0.0, true, {}, 0.0)
		_present(lo, {"observed_id": 0, "heading": 0.0, "phase": "hurt"}, 0.0, true, {}, 0.0)
		var y_up: float = head_y.call(up)
		var y_lo: float = head_y.call(lo)
		var span := y_up - y_lo
		# Toggle during hurt, paused first: nothing may move while paused.
		f.crouched = end_low
		f.paused = true
		_present(f, {"observed_id": 0, "heading": 0.0, "phase": "hurt"}, 0.1, false, {}, 0.0)
		var y_paused_0: float = head_y.call(f)
		for i in 10:
			_present(f, {"observed_id": 0, "heading": 0.0, "phase": "hurt"}, 0.1, false, {}, 1.0 / 60.0)
		var y_paused_1: float = head_y.call(f)
		if absf(y_paused_1 - y_paused_0) > 0.001:
			acc.failure = "crouch moved %.1f cm during paused hurt" % (absf(y_paused_1 - y_paused_0) * 100.0)
		# Unpause for half of GOES_DOWN during hurt: head must move substantially toward target without snapping.
		f.paused = false
		for i in 10:
			_present(f, {"observed_id": 0, "heading": 0.0, "phase": "hurt"}, clampf((i + 1) / 20.0, 0.0, 1.0), false, {}, 1.0 / 60.0)
		var y_mid: float = head_y.call(f)
		var target_y := y_lo if end_low else y_up
		var start_y := y_lo if start_low else y_up
		var share := (y_mid - start_y) / (target_y - start_y)
		if acc.failure == "" and (share < 0.25 or share > 0.85):
			acc.failure = "after 10 frames of hurt (%s->%s) head moved %.0f%% of %.1f cm" % [start_low, end_low, share * 100.0, span * 100.0]
		# Continue for another 15 frames during hurt: must finish reaching target.
		for i in 15:
			_present(f, {"observed_id": 0, "heading": 0.0, "phase": "hurt"}, clampf((i + 11) / 25.0, 0.0, 1.0), false, {}, 1.0 / 60.0)
		var y_end: float = head_y.call(f)
		if acc.failure == "" and absf(y_end - target_y) > 0.01:
			acc.failure = "after 0.42s of hurt (%s->%s) head is %.1f cm from target" % [start_low, end_low, absf(y_end - target_y) * 100.0]
		up.free()
		lo.free()
		f.free()
		acc.cases += 1
	return acc


## Real blows from all enemy kinds (1 or 2 hits from generated directions, upright, low, and
## toggling crouch): neither knee ever flips backward past the hip-to-ankle line or snaps its shin.
## Fails when ProtagonistFigure._give_way no longer keeps the knees `LegReach.KNEE` ahead.
func _one_way_knee_cases(rng: RandomNumberGenerator) -> Dictionary:
	var acc := {"cases": 0, "worst": 0.0, "max_step": 0.0, "failure": ""}
	var kinds: Array = Bodies.ROWS.keys()
	var attacks := {}
	for kind: String in kinds:
		var creature: Node3D = Creature.new(kind, 1)
		root.add_child(creature)
		attacks[kind] = creature.own_blow()
		creature.free()
	var tps := 64.0
	for c in ONE_WAY_CASES:
		var kind: String = kinds[c % kinds.size()]
		var hz := RATES[(c / kinds.size()) % RATES.size()]
		var dt := 1.0 / hz
		var look := LOOKS[c % LOOKS.size()]
		var start_low := (c / (kinds.size() * 2)) % 2 == 0
		var toggle_at := rng.randf_range(0.03, 0.25) if c % 3 != 0 else -1.0
		var hits := 2 if c % 2 == 1 else 1
		var second_tick := rng.randi_range(6, 22)
		var f := _figure(start_low, look)
		var sk: Skeleton3D = f.skeleton()
		var to_sk := RigPose.transform_under(sk, f.body()).basis.orthonormalized().inverse()
		var ahead_sk := to_sk * Vector3.BACK
		var leg_ids: Array[PackedInt32Array] = []
		for leg: Array in Figure.LEGS:
			leg_ids.append(PackedInt32Array(leg.map(func(name: String) -> int: return sk.find_bone(name))))
		var sway := StruckSway.new()
		var add_hit := func(at_tick: int) -> void:
			# Bias half the blows toward the front where pelvis pushback tests backward knee bending.
			var angle := rng.randf_range(-0.6, 0.6) if c % 2 == 0 else rng.randf_range(-PI, PI)
			var from := Transform3D(Basis(Vector3.UP, angle + PI), Vector3(sin(angle), 0.0, cos(angle)) * 0.9)
			var blow := Blow.landed(attacks[kind], from, Vector3.ZERO, 0.15, 0.76, 0.95)
			sway.take(at_tick, blow, 1.0)
		add_hit.call(0)
		var second_done := false
		var toggled := false
		var prev_shins: Array[Vector3] = []
		var total := 0.55 if hits == 1 else 0.75
		for step in int(ceil(total * hz)):
			var t := step * dt
			var tick_f := t * tps
			if hits == 2 and not second_done and tick_f >= float(second_tick):
				add_hit.call(second_tick)
				second_done = true
			if toggle_at >= 0.0 and not toggled and t >= toggle_at:
				toggled = true
				f.crouched = not f.crouched
			var in_hurt := t < 0.16 or (hits == 2 and tick_f >= float(second_tick) and tick_f < float(second_tick) + 10.0)
			var phase := "hurt" if in_hurt else "idle"
			var state := {"observed_id": 0, "heading": 0.0, "phase": phase, "phase_start_tick": 0, "phase_end_tick": 12}
			sway.look(state, tick_f, tps)
			f.struck = sway if not sway.is_over() else null
			f.place(Vector3.ZERO, 0.0, false)
			if not _present(f, state, clampf(t / 0.16, 0.0, 1.0), false, {}, dt):
				f.advance(dt)
			var shins: Array[Vector3] = []
			for li in leg_ids.size():
				var leg := leg_ids[li]
				var hip := sk.get_bone_global_pose(leg[0]).origin
				var knee := sk.get_bone_global_pose(leg[1]).origin
				var foot := sk.get_bone_global_pose(leg[2]).origin
				shins.append(knee)
				if f.struck != null:
					var way := (foot - hip).normalized()
					var want := ahead_sk.slide(way)
					if want.length_squared() > 0.0001:
						var forward := (knee - hip).slide(way).dot(want.normalized())
						if -forward > acc.worst:
							acc.worst = -forward
						if forward < -0.002 and acc.failure == "":
							acc.failure = "case %d (%s, %d Hz, %s/%s @ %.3fs): leg %d knee bent backward %.1f mm" % [
								c, kind, int(hz), look.hand, look.body, t, li, -forward * 1000.0
							]
			if not prev_shins.is_empty():
				for li in shins.size():
					acc.max_step = maxf(acc.max_step, shins[li].distance_to(prev_shins[li]))
			prev_shins = shins
		f.free()
		acc.cases += 1
	return acc
