extends SceneTree
## A body that keeps low, in everything that can be worn and held: it is seen to be low and leaning,
## nothing of it goes into the ground or hangs on it, nothing below its neck shows through its head, no
## joint bends further than it can, and a foot leaves the ground only once the other bears.

const Figure := preload("res://actor/protagonist_figure.gd")
const CombatGear := preload("res://actor/combat_gear.gd")
const Footfall := preload("res://actor/tests/footfall_test.gd")
const PosedBody := preload("res://actor/tests/posed_body.gd")
const HeadOverlap := preload("res://actor/tests/head_overlap.gd")
const Shares := preload("res://actor/tests/shares.gd")
const SkinContract := preload("res://actor/skin_contract.gd")
const WornPiece := preload("res://actor/worn_piece.gd")
const LEGS: Array[int] = [SkinContract.REGION_LEG_L, SkinContract.REGION_LEG_R]
const HZ := 60.0
## As fast as anybody goes low [m/s].
const FASTEST := Footfall.WALK * Footfall.LOW
## Its head comes at least this far down, and its back leans at least so far ahead [m, degrees].
const LOWER := 0.09
const LEANS := 35.0
## What is worn hangs at least so high over the ground, and a weapon is held so high [m]. From the
## middle of a cell to its corner it is up to CORNER.
const HANGS := 0.01
const CORNER := 0.023
## What is worn or drawn below the neck shows at most this far up through the head [m] (head_overlap.gd),
## and in a blow or a hurt at most as much more than upright in the same moment.
const SHOWS := 0.012
## The neck of a posture that is held turns the head at most this far from the chest [degrees] (#393).
const NECK := 30.0
## An elbow of the drawn body bends at most this far, and a knee at all [degrees] (#393).
const ELBOW := 100.0
const KNEE := 154.5
## How far its toes come up against the shin as it walks [degrees], as people have it and as much
## more as such measures differ (#415).
const ANKLE := 49.2
## A sole this near to the ground bears [m].
const BEARS := 0.002

var posed := PosedBody.new()


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	Shares.run(self, _trial)


## What it may have in its hand (shares.gd).
static func bodies() -> Array:
	return [""] + Array(CombatGear.weapon_keys())


## What does not depend on what it holds is tried once, with nothing.
func _trial(hand: String) -> String:
	var failures := PackedStringArray()
	for check: Callable in [_low_in_every_look, _up_into_a_blow_and_down_again]:
		failures.append(check.call(hand))
	if hand == "":
		for check: Callable in [_a_foot_leaves_once_the_other_bears, _feet_stay_put_in_turns, _in_earnest]:
			failures.append(check.call())
	return "\n".join(Array(failures).filter(func(failure: String) -> bool: return failure != ""))


static func _looks(hand: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for body: String in [""] + WornPiece.keys():
		out.append({"hand": hand, "body": body})
	return out


func _figure(look: Dictionary, low: bool) -> Node3D:
	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	figure.crouched = low
	figure.teleport(Vector3.ZERO, 0.0)
	figure.wear(look)
	for i in 30:
		figure.advance(1.0 / HZ)
	return figure


## {neck [m], leans, bent, elbow, knee [degrees], hem, weapon [m]} of the pose shown; `bent` is how far
## the neck turns the head from the chest.
func _measure(figure: Node3D) -> Dictionary:
	var sk: Skeleton3D = figure.skeleton()
	var at := func(bone: String) -> Vector3: return sk.get_bone_global_pose(sk.find_bone(bone)).origin
	var chest := _turned(sk, "chest")
	var out := {"neck": at.call("head").y, "leans": rad_to_deg((chest * Vector3.UP).angle_to(Vector3.UP)),
			"bent": rad_to_deg(chest.angle_to(_turned(sk, "head"))), "elbow": 0.0, "knee": 0.0, "hem": INF, "weapon": INF}
	for side: String in ["l", "r"]:
		for joint: Array in [["elbow", "arm_%s_up", "arm_%s_lo", "hand_%s"], ["knee", "leg_%s", "shin_%s", "foot_%s"]]:
			var a: Vector3 = at.call(joint[1] % side)
			var b: Vector3 = at.call(joint[2] % side)
			var c: Vector3 = at.call(joint[3] % side)
			out[joint[0]] = maxf(out[joint[0]], rad_to_deg((b - a).angle_to(c - b)))
	for cell: Array in posed.cells(figure):
		if not cell[0] in LEGS:
			out.hem = minf(out.hem, cell[2].y - CORNER)
	for point: Vector3 in posed.weapon(figure):
		out.weapon = minf(out.weapon, point.y)
	return out


## How a bone is turned from how it is at rest.
static func _turned(sk: Skeleton3D, bone: String) -> Quaternion:
	var i := sk.find_bone(bone)
	return (sk.get_bone_global_pose(i).basis.orthonormalized() * sk.get_bone_global_rest(i).basis.orthonormalized().inverse()).get_rotation_quaternion()


func _walk(figure: Node3D, speed: float, turns: float, pictures: int, every: int, told: Callable) -> void:
	var heading: float = figure.observe().heading
	for i in pictures:
		heading += turns / HZ
		figure.place(figure.position + Vector3(sin(heading), 0.0, cos(heading)) * speed / HZ, heading)
		figure.advance(1.0 / HZ)
		if i % every == every - 1:
			told.call()


## The worst of everything over a stand, and walks with turns and halts.
func _over_motions(look: Dictionary, low: bool) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = 406
	var figure := _figure(look, low)
	var head := HeadOverlap.new(figure)
	var worst := {"neck": -INF, "leans": INF, "bent": 0.0, "elbow": 0.0, "knee": 0.0, "hem": INF, "weapon": INF, "shows": 0.0}
	var see := func() -> void:
		var now := _measure(figure)
		now.shows = head.shown(figure).values().reduce(maxf, 0.0) if low else 0.0
		for key: String in worst:
			worst[key] = minf(worst[key], now[key]) if key in ["leans", "hem", "weapon"] else maxf(worst[key], now[key])
	_walk(figure, 0.0, 0.0, 440, 20, see)
	for way in 4:
		var speed := rng.randf_range(0.25, 1.0) * FASTEST
		var turns := rng.randf_range(-3.0, 3.0)
		_walk(figure, speed, turns, 130, 5, see)
		_walk(figure, 0.0, 0.0, 25, 3, see)
	figure.free()
	return worst


func _low_in_every_look(hand: String) -> String:
	for look in _looks(hand):
		var stood := _over_motions(look, false)
		var worst := _over_motions(look, true)
		print("  %s: %s" % [look, worst])
		if worst.neck > stood.neck - LOWER or worst.leans < LEANS:
			return "%s does not look low: %s, upright %s" % [look, worst, stood]
		if worst.hem < HANGS or worst.weapon < HANGS:
			return "%s: something hangs on the ground: %s" % [look, worst]
		if worst.shows > SHOWS:
			return "%s: its shoulders, collar or cape show through its head: %s" % [look, worst]
		if worst.bent > NECK or worst.elbow > ELBOW or worst.knee > KNEE:
			return "%s: a joint is bent too far: %s" % [look, worst]
	return ""


func _a_foot_leaves_once_the_other_bears() -> String:
	for percent in range(20, 101, 10):
		var speed := FASTEST * percent / 100.0
		var figure := _figure({"hand": "", "body": ""}, true)
		_walk(figure, speed, 0.0, 180, 180, func() -> void: pass)
		var both := [0]
		var none := [0]
		var ankle := [0.0]
		_walk(figure, speed, 0.0, 240, 1, func() -> void:
			var up := Footfall.soles(figure).filter(func(high: float) -> bool: return high > BEARS).size()
			both[0] += int(up == 0)
			none[0] += int(up == 2)
			ankle[0] = maxf(ankle[0], maxf(_toes_up(figure, "l"), _toes_up(figure, "r"))))
		figure.free()
		print("  %.2f m/s: both feet bear in %d of 240 pictures, toes up %.0f degrees" % [speed, both[0], ankle[0]])
		if ankle[0] > ANKLE:
			return "at %.2f m/s the toes come up %.1f degrees" % [speed, ankle[0]]
		if none[0] > 0 or both[0] < 36:
			return "at %.2f m/s neither foot bears in %d pictures of 240 and both in %d" % [speed, none[0], both[0]]
	return ""


## Setting off or already going, it turns any way under the world's turning rule (#408): a foot that is
## down stays where it is, but for turning over its heel or its toes and for what the legs do not reach,
## which draws it along for a few pictures. And never are both up.
func _feet_stay_put_in_turns() -> String:
	const HELD := 0.017
	const DOWN := 0.001
	const MAX_TURN := 14.0
	const TURN_ACCEL := 140.0
	const RAMP_ACCEL := 6.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 415
	var most := 0.0
	for way in 60:
		var figure := _figure({"hand": "", "body": ""}, true)
		var speed := rng.randf_range(0.25, 1.0) * FASTEST
		var at := Vector3.ZERO
		var vel := Vector3.ZERO
		var bound := 0.0
		var heading := 0.0
		var spin := 0.0
		var turns_at := 0 if way % 2 == 0 else rng.randi_range(20, 140)
		var turn := rng.randf_range(-PI, PI)
		var was := {}
		for i in range(-1, 240):
			if i == turns_at:
				bound += turn
			if i >= 0:
				var dt := 1.0 / HZ
				var off := angle_difference(heading, bound)
				var twist := TURN_ACCEL * dt * dt
				var max_spin := MAX_TURN * dt
				var wanted := minf(sqrt(twist * twist + 2.0 * twist * absf(off)) - twist, max_spin) * signf(off) if absf(off) > 0.0001 else 0.0
				spin = move_toward(spin, wanted, twist)
				if absf(off) <= absf(spin) and absf(wanted) <= twist:
					heading = bound
					spin = 0.0
				else:
					heading = wrapf(heading + spin, -PI, PI)
				var share := (1.0 + cos(angle_difference(heading, bound))) * 0.5
				vel = vel.move_toward(Vector3(sin(bound), 0.0, cos(bound)) * speed * share, RAMP_ACCEL * dt)
				at += vel * dt
			figure.off = angle_difference(heading, bound)
			figure.place(at, heading, i >= 0, (i + 1) / HZ)
			figure.advance(1.0 / HZ)
			if Footfall.soles(figure).min() > Footfall.LIFTED:
				return "%.2f m/s, %.1f round: both feet are up in picture %d" % [speed, turn, i]
			for foot in Footfall.FEET:
				var corners := Footfall.corners(figure, foot)
				var slides := INF
				for end in 2:
					var edge := (corners[end * 2] + corners[end * 2 + 1]) * 0.5
					var key := [foot, end]
					if edge.y > DOWN:
						was.erase(key)
						continue
					if was.has(key):
						slides = minf(slides, edge.distance_to(was[key]))
					was[key] = edge
				if slides < INF:
					most = maxf(most, slides)
					if slides > HELD:
						return "%.2f m/s, %.1f round: %s slides %.1f mm in picture %d" % [speed, turn, foot, slides * 1000.0, i]
		figure.free()
	print("  turning, a foot that is down slides %.1f mm in a picture at most" % (most * 1000.0))
	return ""


static func _toes_up(figure: Node3D, side: String) -> float:
	var sk: Skeleton3D = figure.skeleton()
	var turn := _turned(sk, "shin_" + side).inverse() * _turned(sk, "foot_" + side)
	return -rad_to_deg(turn.get_axis().x * wrapf(turn.get_angle(), -PI, PI))


## Struck out from low down, it stands up into the blow and is down again after it, without a leap from
## one picture to the next and with a foot on the ground all the while.
func _up_into_a_blow_and_down_again(hand: String) -> String:
	const LEAPS := 0.05
	for look in _looks(hand):
		var low := _figure(look, true)
		var upright := _figure(look, false)
		var head := HeadOverlap.new(low)
		var was := Vector3.INF
		var shows := {}
		for phase: String in ["hurt", "windup", "strike", "recover"]:
			for i in 25:
				var progress := i / 24.0
				for figure: Node3D in [low, upright]:
					figure.present_combat({"observed_id": 0, "heading": 0.0, "phase": phase}, progress, phase == "hurt")
				var more: float = head.shown(low).values().reduce(maxf, 0.0) - head.shown(upright).values().reduce(maxf, 0.0)
				shows[phase] = maxf(shows.get(phase, 0.0), more)
				if phase == "hurt":
					continue
				var at := _head(low)
				var feet := Footfall.soles(low)
				if phase == "recover" or (phase == "windup" and progress < 0.7):
					if was != Vector3.INF and at.distance_to(was) > LEAPS:
						return "%s, %s at %.2f: the head leaps %.3f m" % [look, phase, progress, at.distance_to(was)]
					# The clip of a blow has both a few millimetres up as it draws its foot back.
					if absf(feet.min()) > 0.008:
						return "%s, %s at %.2f: soles at %s" % [look, phase, progress, feet]
				if phase == "strike" and at.distance_to(_head(upright)) > 0.001:
					return "%s strikes out of another pose than upright" % look
				was = at
		print("  %s shows more than upright in a blow and a hurt: %s" % [look, shows])
		if shows.values().max() > SHOWS:
			return "%s: more shows through its head than upright: %s" % [look, shows]
		if _head(low).y > _head(upright).y - LOWER:
			return "%s stays up after its blow" % look
		low.free()
		upright.free()
	return ""


## Low its brows are down over open eyes, and up again its face is as it was.
func _in_earnest() -> String:
	var figure := _figure({"hand": "", "body": ""}, false)
	for low: bool in [false, true, false]:
		figure.crouched = low
		_walk(figure, 0.0, 0.0, 60, 60, func() -> void: pass)
		var sk: Skeleton3D = figure.skeleton()
		var shut := sk.get_bone_pose_scale(sk.find_bone("eyelids")).z
		if figure.body().face_details.visible != low or sk.get_bone_pose_scale(sk.find_bone("brow_angry")).y > 0.5 or (shut > 0.5 and figure.observe().blink < 0.1):
			return "%s it has the wrong face" % ("low" if low else "upright")
	figure.free()
	return ""


static func _head(figure: Node3D) -> Vector3:
	var sk: Skeleton3D = figure.skeleton()
	return sk.get_bone_global_pose(sk.find_bone("head")).origin
