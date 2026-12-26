extends SceneTree
## A body that gets down or up at any moment, standing, setting off, walking, turning, stopping or not
## yet done with the last time, does so without a leap: in no picture, at any frame rate, does a joint
## go further than its own motion takes it.
##
## That is as far as it goes in one picture at most in a body that stays up and in one that stays low
## and goes the same way, and on top of both what getting from the one posture to the other takes: as
## far as the two bodies ever have the joint apart, in GOES_DOWN. A foot has half of that time and
## starts and ends at rest, which is three times as fast as an even pace at its fastest. LEEWAY is for
## a leg folded as far as it goes, whose heel and knee give way at once, and is less than can be seen.

const Figure := preload("res://actor/protagonist_figure.gd")
const Crouch := preload("res://actor/crouch.gd")
const WAYS := 100
const HANDS: Array[String] = ["", "sword", "great_sword", "halberd"]
const RATES: Array[float] = [30.0, 60.0, 144.0, 240.0]
const FASTEST := 3.0
## One cell of the body [m].
const LEEWAY := 0.03125
## How fast one goes low, of its walk: CROUCHED_PERMILLE of the rules.
const LOW := 0.2
const SETS_OFF := 0.4
const LASTS := 3.4


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4406
	for way in WAYS:
		var failure := _goes_without_a_leap(rng, way)
		if failure != "":
			push_error("way %d: %s" % [way, failure])
			quit(1)
			return
	print("GOCCHA_TEST_OK")
	quit()


func _figure(low: bool, hand: String) -> Node3D:
	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	figure.crouched = low
	figure.teleport(Vector3.ZERO, 0.0)
	figure.wear({"hand": hand, "body": ""})
	return figure


## Where each joint is in the world, and where against the body.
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


func _goes_without_a_leap(rng: RandomNumberGenerator, way: int) -> String:
	var hz := RATES[way % RATES.size()]
	var speed := rng.randf_range(0.6, 2.6)
	var bends := rng.randf_range(-2.0, 2.0) if way % 3 == 1 else 0.0
	var turns_at := rng.randf_range(0.5, 2.0) if way % 3 == 2 else INF
	var turns_by := rng.randf_range(-PI, PI)
	var halts_at := rng.randf_range(1.5, 2.5)
	var means_to := rng.randf() < 0.5
	var low := rng.randf() < 0.5
	var hand := HANDS[rng.randi_range(0, HANDS.size() - 1)]
	var toggles: Array[float] = []
	var next := rng.randf_range(0.1, 0.6)
	while next < LASTS - 0.4:
		toggles.append(next)
		next += rng.randf_range(0.05, 1.0)
	# One that stays up, one that stays low, and the one that gets down and up.
	var bodies: Array[Node3D] = [_figure(false, hand), _figure(true, hand), _figure(low, hand)]
	var at := [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
	var was := [[], [], []]
	var bones: int = bodies[0].skeleton().get_bone_count()
	var most := [PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array()]
	var apart := PackedFloat32Array()
	apart.resize(bones)
	var when := PackedFloat32Array()
	when.resize(bones)
	for each: PackedFloat32Array in most:
		each.resize(bones)
	var heading := 0.0
	for i in int(LASTS * hz):
		var now := i / hz
		var walks := now > SETS_OFF and now < halts_at
		if now >= turns_at:
			heading += turns_by
			turns_at = INF
		if walks:
			heading += bends / hz
		while not toggles.is_empty() and now >= toggles[0]:
			toggles.pop_front()
			low = not low
		for k in bodies.size():
			var is_low: bool = [false, true, low][k]
			bodies[k].crouched = is_low
			if walks:
				at[k] += Vector3(sin(heading), 0.0, cos(heading)) * speed * (LOW if is_low else 1.0) / hz
			bodies[k].place(at[k], heading, walks or (means_to and now >= halts_at))
			bodies[k].advance(1.0 / hz)
			var joints := _joints(bodies[k])
			if i > 0:
				for bone in bones:
					# In a turn it goes far in the world and little against the body, in a walk the other way round.
					var by := minf(joints[0][bone].distance_to(was[k][0][bone]), joints[1][bone].distance_to(was[k][1][bone]))
					if by > most[k][bone]:
						most[k][bone] = by
						if k == 2:
							when[bone] = now
			was[k] = joints
		for bone in bones:
			apart[bone] = maxf(apart[bone], (was[0][1][bone] as Vector3).distance_to(was[1][1][bone]))
	var worst := -INF
	var told := ""
	for bone in bones:
		var may: float = most[0][bone] + most[1][bone] + FASTEST * apart[bone] / Crouch.GOES_DOWN / hz
		if most[2][bone] - may > worst:
			worst = most[2][bone] - may
			told = "%s goes %.1f cm in one picture of %d a second, %.3f s on its way at %.2f m/s, and may go %.1f" % [
					bodies[0].skeleton().get_bone_name(bone), most[2][bone] * 100.0, hz, when[bone], speed, may * 100.0]
	for figure in bodies:
		figure.free()
	return told if worst > LEEWAY else ""
