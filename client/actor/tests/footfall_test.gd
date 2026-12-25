extends SceneTree
## A footstep is told when, and only when, a foot of the drawn hero comes down on the ground: over
## ways drawn at random, upright and low, faster and slower, with halts and goings low on the way,
## at any frame rate. And how a low walk goes: slower steps are shorter and fewer, no foot slides
## and the body stays level; and whatever is worn, neither a blow nor a stair makes it stand up.

const Figure := preload("res://actor/protagonist_figure.gd")
const FEET: Array[StringName] = [&"foot_l", &"foot_r"]
const WALK := 2.4
## As fast as anybody goes low, of a walk: CROUCHED_PERMILLE of the rules, and the steps it is to be in
## [a minute].
const LOW := 0.2
const BEAT := 105.0
## A foot higher than this is off the ground, and one lower than that is on it [m].
const LIFTED := 0.005
const DOWN := 0.002
## How far a footstep may be from its foot [s]: one picture of thirty a second. A foot waits just over
## the ground while the walk gets faster.
const TOGETHER := 0.034
const WAYS := 60


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for check: Callable in [_every_foot_that_comes_down_is_heard, _low_steps_are_shorter_and_fewer, _low_feet_hold_and_the_body_stays_level,
			_low_it_stays_through_blows_and_warps]:
		var failure: String = check.call()
		if failure != "":
			push_error("%s: %s" % [check.get_method(), failure])
			quit(1)
			return
	print("GOCCHA_TEST_OK")
	quit()


## How high the lowest corner of each sole is in the world.
static func soles(figure: Node3D) -> Array[float]:
	var out: Array[float] = []
	for foot in FEET:
		out.append(corners(figure, foot).map(func(at: Vector3) -> float: return at.y).min())
	return out


## The corners of a sole in the world, those under its heel before those under its toes. It is an
## ankle's height under the joint, and goes 2.5 of them ahead of it and 1.5 behind, 2 to its own side
## and 1 to the other.
static func corners(figure: Node3D, foot: StringName) -> Array[Vector3]:
	var sk: Skeleton3D = figure.skeleton()
	var i := sk.find_bone(foot)
	var rest := sk.get_bone_global_rest(i)
	var pose := sk.global_transform * sk.get_bone_global_pose(i)
	var turn := pose.basis.orthonormalized() * rest.basis.orthonormalized().inverse()
	var side := signf(rest.origin.x)
	var out: Array[Vector3] = []
	for z: float in [-1.5, 2.5]:
		for x: float in [-1.0, 2.0]:
			out.append(pose.origin + turn * (Vector3(x * side, -1.0, z) * rest.origin.y))
	return out


func _figure(low: bool) -> Node3D:
	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	figure.crouched = low
	figure.teleport(Vector3.ZERO, 0.0)
	for i in 30:
		figure.advance(1.0 / 60.0)
	return figure


func _every_foot_that_comes_down_is_heard() -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = 120
	var heard := 0
	var apart := []
	for way in WAYS:
		var rate: float = [30.0, 60.0, 120.0, 240.0][way % 4]
		var figure := _figure(rng.randf() < 0.5)
		var told: Array[Dictionary] = []
		var now := [0.0]
		figure.footstep.connect(func(foot: StringName) -> void: told.append({"foot": foot, "at": now[0]}))
		var down: Array[Dictionary] = []
		var off := [false, false]
		var at := Vector3.ZERO
		var heading := rng.randf_range(-PI, PI)
		var speed := 0.0
		var wanted := 0.0
		var left := 0.0
		var said := []
		for i in int(12.0 * rate):
			now[0] = i / rate
			left -= 1.0 / rate
			if left <= 0.0:
				# The last leg is a halt, so that every foot has come down at the end.
				left = rng.randf_range(0.5, 2.5) if now[0] < 9.0 else 9.0
				wanted = 0.0 if now[0] >= 9.0 or rng.randf() < 0.25 else rng.randf_range(0.25, 1.1) * WALK
				if rng.randf() < 0.3:
					figure.crouched = not figure.crouched
				said.append("%.2f s: %.2f m/s%s" % [now[0], wanted, " low" if figure.crouched else ""])
			speed = move_toward(speed, wanted * (LOW if figure.crouched else 1.0), 6.0 / rate)
			at += Vector3(sin(heading), 0.0, cos(heading)) * speed / rate
			figure.place(at, heading)
			figure.advance(1.0 / rate)
			var high := soles(figure)
			for foot in 2:
				if high[foot] > LIFTED:
					off[foot] = true
				elif off[foot] and high[foot] <= DOWN:
					off[foot] = false
					down.append({"foot": FEET[foot], "at": now[0]})
		figure.free()
		for step in told:
			var its := down.filter(func(d: Dictionary) -> bool: return d.foot == step.foot and absf(d.at - step.at) <= TOGETHER)
			if its.size() != 1:
				return "way %d at %d Hz: %s is told at %.3f s, and comes down %s. %s" % [way, rate, step.foot, step.at,
						down.filter(func(d: Dictionary) -> bool: return absf(d.at - step.at) < 0.3), said]
			apart.append(step.at - its[0].at)
			down.erase(its[0])
			heard += 1
		if not down.is_empty():
			return "way %d at %d Hz: not told: %s of %d. %s" % [way, rate, down, told.size(), said]
	print("  %d footsteps, from %.0f ms before the foot to %.0f ms after it, %d of them within 10 ms" % [heard,
			-1000.0 * apart.min(), 1000.0 * apart.max(), apart.filter(func(by: float) -> bool: return absf(by) <= 0.01).size()])
	return "" if heard > WAYS * 15 else "only %d footsteps" % heard


## {step [m], rate [1/s], slide [m], level [m]} of a walk at `speed`: how far a foot that bears gets
## over the ground, and how far the hips go up and down.
func _walk(low: bool, speed: float) -> Dictionary:
	const RATE := 120.0
	const SECONDS := 12.0
	var figure := _figure(low)
	var steps := [0]
	figure.footstep.connect(func(_foot: StringName) -> void: steps[0] += 1)
	var sk: Skeleton3D = figure.skeleton()
	var hips := []
	var slide := 0.0
	# A foot rolls: each edge of its sole has to hold for as long as it is down.
	var from := {}
	for i in int((2.0 + SECONDS) * RATE):
		figure.place(Vector3(0.0, 0.0, i / RATE * speed), 0.0)
		if i == int(2.0 * RATE):
			steps[0] = 0
		figure.advance(1.0 / RATE)
		if i < int(2.0 * RATE):
			continue
		hips.append(sk.get_bone_global_pose(sk.find_bone("pelvis")).origin.y)
		for foot in FEET:
			var edges := corners(figure, foot)
			for edge in edges.size():
				var at := edges[edge]
				var key := [foot, edge]
				if at.y > 0.0015:
					from.erase(key)
				else:
					var held: Vector3 = from.get_or_add(key, at)
					slide = maxf(slide, Vector2(at.x - held.x, at.z - held.z).length())
	var out := {"step": figure.observe().step_length, "rate": steps[0] / SECONDS, "slide": slide, "level": hips.max() - hips.min()}
	figure.free()
	return out


func _low_steps_are_shorter_and_fewer() -> String:
	var upright := _walk(false, WALK)
	print("  upright %.2f m/s: %s" % [WALK, upright])
	var slower := {}
	for percent: int in [25, 50, 75, 100]:
		var low := _walk(true, WALK * LOW * percent / 100.0)
		print("  low, %d %% of its pace: %s" % [percent, low])
		if low.rate >= upright.rate or low.step >= upright.step:
			return "%d %% goes in more or longer steps than upright" % percent
		if not slower.is_empty() and (low.rate <= slower.rate or low.step < slower.step):
			return "%d %% does not go in more and longer steps than what is slower" % percent
		slower = low
	return "" if absf(slower.rate * 60.0 - BEAT) < 4.0 else "%.0f steps a minute" % (slower.rate * 60.0)


func _low_feet_hold_and_the_body_stays_level() -> String:
	var failure := ""
	for percent in range(20, 101, 10):
		var low := _walk(true, WALK * LOW * percent / 100.0)
		if low.slide > 0.002 or low.level > 0.010:
			failure += "at %d %% %s\n" % [percent, low]
	return failure


## Whatever it wears and wherever in a step it is: hurt it stays down, and by a stair it arrives down,
## from the first picture on. A third of a second later both feet stand.
func _low_it_stays_through_blows_and_warps() -> String:
	const DEEPER := 0.02
	const LOOKS: Array[Dictionary] = [{"hand": "", "body": ""}, {"hand": "sword", "body": "vest"},
			{"hand": "sword", "body": "scale_armor"}, {"hand": "spear", "body": "scale_armor"}]
	var rng := RandomNumberGenerator.new()
	rng.seed = 121
	for look in LOOKS:
		var upright := _figure(false)
		upright.wear(look)
		upright.advance(1.0 / 60.0)
		var most := _hips(upright) - DEEPER
		upright.free()
		for case in 20:
			var figure := _figure(true)
			figure.wear(look)
			var at := Vector3.ZERO
			for i in rng.randi_range(1, 90):
				at.z += rng.randf_range(0.5, 1.0) * WALK * LOW / 60.0
				figure.place(at, 0.0)
				figure.advance(1.0 / 60.0)
			var warps := rng.randf() < 0.5
			var heading := rng.randf_range(-PI, PI)
			if warps:
				at = Vector3(rng.randf_range(-9.0, 9.0), rng.randf_range(-3.0, 3.0), rng.randf_range(-9.0, 9.0))
				figure.teleport(at, heading)
			for i in 40:
				if not warps:
					var phase := "hurt" if i < 20 else "idle"
					figure.present_combat({"observed_id": 0, "heading": heading, "phase": phase}, minf(i / 20.0, 1.0), i == 0)
				figure.advance(1.0 / 60.0)
				var high := soles(figure).map(func(y: float) -> float: return y - at.y)
				if _hips(figure) > most or (i >= 20 and (high.min() < -LIFTED or high.max() > LIFTED)):
					return "%s, %s, picture %d: hips at %.3f m of at most %.3f, soles at %s" % [look,
							"by a stair" if warps else "hurt", i, _hips(figure), most, high]
			figure.free()
	return ""


static func _hips(figure: Node3D) -> float:
	var sk: Skeleton3D = figure.skeleton()
	return sk.get_bone_global_pose(sk.find_bone("pelvis")).origin.y
