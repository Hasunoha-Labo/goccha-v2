extends RefCounted
## Poses a body in its blow: works the stances of attack_beat.gd out for what is in its hand and sets
## the bones to what lies between them. The hands go where the weapon is and the feet where they stand,
## the arms and legs after them. What it shows depends on nothing but the blow it is in, the pose that
## one was found in, the phase and how far it is.

const Beat := preload("res://actor/attack_beat.gd")
const CombatGear := preload("res://actor/combat_gear.gd")
const HandHold := preload("res://actor/hand_hold.gd")
const Heft := preload("res://actor/weapon_heft.gd")
const LegReach := preload("res://actor/leg_reach.gd")
const Rig := preload("res://actor/rig.gd")
const Parts := preload("res://actor/weapon_parts.gd")
const RigPose := preload("res://actor/rig_pose.gd")

const ARMS := [["arm_l_up", "arm_l_lo", "hand_l"], ["arm_r_up", "arm_r_lo", "hand_r"]]
const LEGS := [["leg_l", "shin_l", "foot_l"], ["leg_r", "shin_r", "foot_r"]]
## The hips and the head turn by so much of the turn of the chest.
const HIPS_TURN := 0.4
const HEAD_TURN := 0.3
const HEAD_SIDEWAYS := 0.85
## A chest turned further than this against the hips, out of a run, takes them along [rad].
const BACK := 49.0 * PI / 180.0
## The body comes down by so much as it draws back, for the lightest and the heaviest, and as it strikes [m].
const SINK := Vector2(0.012, 0.017)
const LUNGE := 0.014
## By this part of the time before the strike the foot that steps out is under a body that rises.
const UNDER := 0.2
## By this part of the recovery a foot is back under a body that goes down to its low stand.
const BACK_BY := 0.8
## The step of the front foot, for the lightest and the heaviest, and how high a foot goes for a step
## of its own length, at the most [m].
const STEP := Vector2(0.045, 0.055)
const LIFT := 0.45
const LIFT_MOST := 0.05
## From the ankle to the toes [m].
const FOOT := 0.12
## A free arm folds no further than this [rad].
const FOLDS := 95.0 * PI / 180.0
## An arm stretches to so much of its length.
const STRETCH := 0.985
## The left fist goes no nearer to the end of the haft than this [m].
const FIST := 0.08594
## The left hand is as far from the right one as this part of how far out the weight lies, but no nearer
## than two fists are, nor further than the arms are comfortable with [m].
const SPREAD := 0.42
const APART := Vector2(9.0 / 128.0, 22.0 / 128.0)
## The weapon stays this far above the ground [m].
const CLEAR := 0.03
## How far a wrist bends round what it holds, over backwards and in, with some of its range left
## (tools/art/joints/plans.py) [rad].
const BENDS := Vector2(-60.0 * PI / 180.0, 70.0 * PI / 180.0)
## A haft lies up to so much aslant in a fist, for a forearm nearer in line with it than this [rad].
const ASLANT := 30.0 * PI / 180.0
## In both hands the left one has less choice of where it is, and lets it lie a little further.
const ASLANT_BOTH := 36.0 * PI / 180.0
const ASLANT_BACK := 12.0 * PI / 180.0
const ACROSS := 95.0 * PI / 180.0
const IN_LINE := 75.0 * PI / 180.0
## An elbow or a knee bent by less than the first shows no side that it bends to, and by the second it does [rad].
const BENT := Vector2(5.0 * PI / 180.0, 20.0 * PI / 180.0)
## How far a thigh turns about its length to have its knee bend ahead, and an upper arm in and out [rad].
const THIGH := Vector2(-PI / 4.0, PI / 4.0)
const UPPER_ARM := Vector2(-PI / 2.0, 70.0 * PI / 180.0)
## A forearm turns so far about its length before the upper arm turns with it: some degrees inside its range
## (tools/art/joints) [deg].
const FOREARM := Vector2(-92.0, 80.0)
## The joints come to where a blow has them in this part of the drawing back.
const SETS := 0.25
## The strike is looked over at so many moments before it lands and after, to see which way it goes.
## Slower than this part of its greatest speed it goes no way of its own.
const LOOKS := Vector2i(20, 28)
const STILL := 0.1
## An elbow goes out to its own side, down and back.
const ELBOW := Vector3(0.65, -0.55, -0.45)
const ELBOW_UP := Vector3(1.0, 0.25, 0.0)
## The free arm swings against the chest: where its hand is with the chest turned to it and away.
const FREE_BACK := Vector3(-0.23, -0.13, -0.03)
const FREE_AHEAD := Vector3(-0.13, -0.05, 0.17)
## Between two stances both hands go round the body so much further out than straight on [m].
const ROUND := 0.025
const PASSES := 32
## A weapon that is turned up takes the hands along, so that takes passes too.
const LIFTS := 3
const BOWS := 3
## How far the cloak flies out behind the body in a stance [degrees], and how that is shared out.
const CLOAK := {"raised": 6.0, "struck": 45.0, "through": 62.0}
const CLOAK_BONES := {"cape_0": 0.6, "cape_1": 0.4}

var move := ""
## How low the body keeps besides its blow, from upright to its low stand: it comes home to that.
var low := 0.0
var heft: Heft = Heft.none()

var _rig: Rig
var _gear: CombatGear
var _arm_bones: Array[PackedInt32Array] = []
var _leg_bones: Array[PackedInt32Array] = []
var _found: Beat.Stance
var _raised: Beat.Stance
var _struck: Beat.Stance
var _through: Beat.Stance
## Whether it was found low.
var _began_low := false
## Standing ready upright, and low.
var _home: Beat.Stance
var _home_low: Beat.Stance
var _shown: Beat.Stance
var _front := 0
## The legs as the body stands ready, from where they bend: a knee stays on the side that it is on.
var _stood := {}
## Which way the side of the weapon is turned through the strike: [when, 0 to 1 before it lands and on to
## 2 after, that way].
var _sides: Array[Array] = []
## Where the hand is as a thrust sets out, lands and ends.
var _line: Array[Vector3] = []
## How much of its length an arm stretches to now.
var _stretch := STRETCH
## What was found so for a weapon, a move and what is worn: [sides, stances' bends and turns].
static var _looked := {}


func _init(rig: Rig, gear: CombatGear) -> void:
	_rig = rig
	_gear = gear
	_arm_bones = [PackedInt32Array(ARMS[0].map(_bone)), PackedInt32Array(ARMS[1].map(_bone))]
	_leg_bones = [PackedInt32Array(LEGS[0].map(_bone)), PackedInt32Array(LEGS[1].map(_bone))]


## Takes up `next` with what is in the hand now, from `found`, or from standing ready without one.
## `stand` poses the body standing ready, so far down as it is told.
func begin(next: String, found: Beat.Stance, stand: Callable) -> void:
	move = next
	heft = _gear.heft()
	stand.call(1.0)
	_home_low = taken()
	stand.call(0.0)
	_home = taken()
	_remember_legs()
	_found = _at_home() if found == null else found
	_began_low = low > 0.0
	# How it hangs as the body stands ready is no flying.
	if found != null:
		_found.cloak -= lerpf(_home.cloak, _home_low.cloak, low)
	_home.cloak = 0.0
	_home_low.cloak = 0.0
	var said := row()
	_front = said.front
	_raised = _stance(said, "raised")
	_struck = _stance(said, "struck")
	_through = _stance(said, "through")
	_look_over()


func row() -> Dictionary:
	return (Beat.BOTH_HANDED if _gear.is_in_both_hands() else Beat.ONE_HANDED)[move]


## The foot that steps out with it, 0 left and 1 right.
func front() -> int:
	return _front


## How far that goes, in the body's own frame [m].
func lunge() -> Vector3:
	return Vector3(0.0, 0.0, lerpf(STEP.x, STEP.y, heft.heft()))


## How far the joints have left how they were found, at `progress` of the windup.
static func found_left(progress: float) -> float:
	return 1.0 - (1.0 - minf(progress / SETS, 1.0)) ** 2.0


## The part of the recovery by which that is halfway home.
func back() -> float:
	return (_goes_back() + 1.0) * 0.5


func _goes_back() -> float:
	return lerpf(Beat.HANGS.x, Beat.HANGS.y, heft.heft()) + 0.1


## The stance the body is in now, `turned` further round than the body will be.
func taken(turned := 0.0) -> Beat.Stance:
	var out := Beat.Stance.new()
	var sk := _rig.skeleton
	var into := Transform3D(Basis(Vector3.UP, turned), Vector3.ZERO) * _to_rig()
	var rest := _to_rig()
	var pose := func(bone: String) -> Transform3D: return into * sk.get_bone_global_pose(_bone(bone))
	var turn := func(bone: String) -> Quaternion:
		return ((pose.call(bone) as Transform3D).basis * (rest.basis * sk.get_bone_global_rest(_bone(bone)).basis).inverse()).get_rotation_quaternion()
	out.hips = (pose.call("pelvis") as Transform3D).origin - rest * sk.get_bone_global_rest(_bone("pelvis")).origin
	out.hips_turn = turn.call("pelvis")
	out.chest = turn.call("chest")
	out.head = turn.call("head")
	var hand: Transform3D = pose.call("hand_r")
	var middle := _between(into)
	var held := _gear.in_hand().basis
	var fist := held * Basis(_gear.lies.inverse())
	var weapon := (hand.basis * held).orthonormalized()
	out.points = weapon.y
	out.grip = hand * _gear.in_hand().origin - middle
	for side in 2:
		var from: Vector3 = (pose.call(ARMS[side][0]) as Transform3D).origin
		var elbow: Vector3 = (pose.call(ARMS[side][1]) as Transform3D).origin
		var wrist: Vector3 = (pose.call(ARMS[side][2]) as Transform3D).origin
		var out_by := (elbow - from).slide((wrist - from).normalized())
		out.elbows[side] = out_by.normalized() if out_by.length() > 0.01 else _elbow(side, out.chest)
		var fingers := ((pose.call(ARMS[side][2]) as Transform3D).basis * fist).x.slide(out.points).normalized()
		out.bends[side] = _fingers(wrist - elbow, out.points).signed_angle_to(fingers, out.points)
		out.turned[side] = fingers.signed_angle_to(weapon.x, out.points)
		out.feet[side] = pose.call(LEGS[side][2])
	var hangs: Quaternion = out.chest.inverse() * (turn.call("cape_0") as Quaternion)
	out.cloak = 2.0 * atan2(hangs.x, hangs.w) / CLOAK_BONES.cape_0
	out.loose = (pose.call("hand_l") as Transform3D).origin - middle
	out.loose_turn = sk.get_bone_pose_rotation(_bone("hand_l"))
	# The gear has let go of where the hand was.
	out.apart = (hand * _gear.in_hand().origin - (pose.call("hand_l") as Transform3D).origin).dot(out.points)
	return out


## Where it comes home to now.
func _at_home() -> Beat.Stance:
	return _home if low <= 0.0 else _home.toward(_home_low, low)


func _remember_legs() -> void:
	for leg: Array in LEGS:
		for bone: String in leg:
			_stood[_bone(bone)] = _rig.skeleton.get_bone_pose(_bone(bone))


## Shows the blow at `progress` of its windup, strike or recover, over the body standing ready.
func show(phase: String, progress: float) -> void:
	_remember_legs()
	_shown = _at(phase, progress)
	_put(_shown)


## Takes the pose shown off its own feet, which it had come down for: for one whose feet are elsewhere.
func rise() -> void:
	_put_hips(_shown, 0.0)


## Has the legs of the pose shown go to `feet` [left, right] instead, in the body's own frame.
func stand_on(feet: Array[Transform3D]) -> void:
	for bone: int in _stood:
		_rig.skeleton.set_bone_pose(bone, _stood[bone])
	var out := _to_rig().affine_inverse()
	_bend_legs(_shown, [out * feet[0], out * feet[1]], 1.0)


## Each knee by `much` on the side that a blow has it on, else on that of a body that stands ready.
func _bend_legs(now: Beat.Stance, feet: Array[Transform3D], much: float) -> void:
	var into := _to_rig()
	var ahead := into.basis.inverse() * (now.hips_turn * Vector3.BACK)
	for side in 2:
		var leg := PackedInt32Array(LEGS[side].map(_bone))
		_point_knee(leg, feet[side], ahead, much)
		LegReach.bend(_rig.pose, _rig.skeleton, leg, feet[side], ahead)
		_on_its_hinge(leg, 1.0, THIGH if side == 1 else Vector2(-THIGH.y, -THIGH.x), much, into)


func _at(phase: String, progress: float) -> Beat.Stance:
	var now := Beat.Stance.new()
	var much := heft.heft()
	var home := _at_home()
	var crosses := _crosses(_found, _raised)
	# The two stances a part goes between, how far, and the one it goes on to, and how far.
	var part := func(late: float) -> Array:
		# The hips have nothing in the way, and out ahead the feet would not be under them.
		var direct := late == Beat.HIPS
		if _gear.is_in_both_hands():
			late = Beat.HELD.get(late, late)
		match phase:
			"windup":
				# Over to the other side the arms go with the chest, or they would go through it.
				var back := Beat.drawn(progress, minf(late, Beat.CHEST) if crosses else late, much)
				return ([_found, _raised, back] if direct else _by_way(_found, _raised, back, _struck)) + [_struck, Beat.struck(progress, late, much)]
			"strike":
				return [_struck, _through, Beat.through(progress), _through, 0.0]
		var back := Beat.home(progress, late, much) * Beat.HOME
		if direct or not _crosses(_through, home):
			return [_struck, _through, through_by(progress, much), home, back]
		return [_struck, _through, through_by(progress, much), _struck, back * 2.0] if back < 0.5 else [_struck, _struck, 0.0, home, back * 2.0 - 1.0]
	var hips: Array = part.call(Beat.HIPS)
	now.hips = _place(hips, func(s: Beat.Stance) -> Vector3: return s.hips)
	if phase == "windup":
		# It sinks before it draws back, and comes up out of a low stand as it does.
		var down := lerpf(_found.hips.y, _raised.hips.y, smoothstep(0.0, lerpf(Beat.SINKS, Beat.RISES, low), progress))
		now.hips.y = lerpf(down, _struck.hips.y, hips[4])
	now.hips_turn = _turn(hips, func(s: Beat.Stance) -> Quaternion: return s.hips_turn)
	var chest: Array = part.call(Beat.CHEST)
	now.chest = _turn(chest, func(s: Beat.Stance) -> Quaternion: return s.chest)
	var against := (now.hips_turn.inverse() * now.chest) * Vector3.BACK
	var round := atan2(against.x, against.z)
	now.hips_turn = Quaternion(Vector3.UP, round - clampf(round, -BACK, BACK)) * now.hips_turn
	now.head = _turn(chest, func(s: Beat.Stance) -> Quaternion: return s.head)
	now.loose = _swung(chest, func(s: Beat.Stance) -> Vector3: return s.loose)
	now.loose_turn = _turn(chest, func(s: Beat.Stance) -> Quaternion: return s.loose_turn)
	var arm: Array = part.call(Beat.ARM)
	var last: Array = part.call(Beat.END)
	if _began_low and phase == "windup":
		# Lifted from down there its end comes along with the hands: left behind, it would bend the lower wrist too far.
		last = arm.slice(0, 3) + last.slice(3)
	var strikes := phase == "strike" or phase == "windup" and progress > 1.0 - Beat.strike_of(much)
	if strikes:
		now.grip = _grip_at(arm[4] if phase == "windup" else 1.0 + arm[2])
		now.points = _points_at(last[4] if phase == "windup" else 1.0 + last[2])
		now.side = _side_at(progress if phase == "windup" else 1.0 + progress).slide(now.points).normalized()
		if not _line.is_empty():
			now.held = _line[0].lerp(_line[1], arm[4]) if phase == "windup" else _line[1].lerp(_line[2], arm[2])
	elif phase == "recover":
		now.grip = _arc(_grip_at(1.0 + arm[2]), arm[3].grip, arm[4])
		now.points = _round_front(_points_at(1.0 + last[2]), last[3].points, last[4])
	else:
		now.grip = _arc(arm[0].grip, arm[1].grip, arm[2])
		now.points = _round_front(last[0].points, last[1].points, last[2])
	if not strikes and _gear.is_in_both_hands():
		var on: float = arm[4] if phase == "recover" else arm[2]
		now.grip += (now.grip * Vector3(1.0, 0.0, 1.0)).normalized() * ROUND * 4.0 * on * (1.0 - on)
	now.apart = lerpf(lerpf(arm[0].apart, arm[1].apart, arm[2]), arm[3].apart, arm[4])
	now.sets = 1.0
	now.turned = _raised.turned
	match phase:
		"windup":
			var on := Beat.drawn(progress, Beat.END, much)
			now.sets = lerpf(_found.sets, 1.0, found_left(progress))
			now.bends = _found.bends.lerp(_raised.bends, on)
			now.turned = _found.turned.lerp(_raised.turned, on)
		"recover":
			var on := Beat.home(progress, Beat.END, much)
			# What is turned over in the hands is all turned back; the rest ends short of home as the arms do.
			now.apart = lerpf(_through.apart, home.apart, Beat.home(progress, Beat.ARM, much))
			now.bends = _through.bends.lerp(home.bends, on * Beat.HOME)
			now.turned = _through.turned.lerp(home.turned, on)
	for side in 2:
		now.elbows[side] = _swung(arm, func(s: Beat.Stance) -> Vector3: return s.elbows[side]).normalized()
	now.cloak = lerpf(lerpf(last[0].cloak, last[1].cloak, last[2]), last[3].cloak, last[4])
	_step(now, home, phase, progress, much)
	return now


## Looks the strike over before it is shown: which way the part that strikes goes at each moment, so that it
## can look there, and how far the weapon has to be turned over in each hand beforehand for the wrists to
## bring that about.
func _look_over() -> void:
	_sides.clear()
	_line.clear()
	var ahead: bool = row().get("straight", false)
	if ahead:
		_line = _ends_of_the_line()
	var parts := Parts.leading(_gear.parts, ahead)
	if parts.is_empty():
		return
	var key := [_gear.weapon().mesh.get_instance_id() if _gear.weapon() != null else 0, row(), _rig.arm_room]
	if _looked.has(key):
		_sides = _looked[key][0].duplicate()
		_raised.bends = _looked[key][1]
		_through.bends = _looked[key][2]
		_raised.turned = _looked[key][3]
		_struck.turned = _raised.turned
		_through.turned = _raised.turned
		return
	var found := _found
	_found = _home
	var begins := 1.0 - Beat.strike_of(heft.heft())
	var looks: Array[Array] = []
	for i in LOOKS.x + LOOKS.y + 2:
		var before := i <= LOOKS.x
		var on := float(i) / LOOKS.x if before else float(i - LOOKS.x - 1) / LOOKS.y
		var now := _at("windup" if before else "strike", lerpf(begins, 1.0, on) if before else on)
		now.side = Vector3.ZERO
		_put(now)
		var hand := _to_rig() * _rig.skeleton.get_bone_global_pose(_bone("hand_r"))
		var points := (hand.basis * _gear.in_hand().basis).y.normalized()
		var out: Array = [lerpf(begins, 1.0, on) if before else 1.0 + on, hand * _gear.in_hand().origin, points]
		for side in 2:
			var fist := _to_rig() * _rig.skeleton.get_bone_global_pose(_bone(ARMS[side][2])).origin
			out.append(_fingers(fist - _to_rig() * _rig.skeleton.get_bone_global_pose(_bone(ARMS[side][1])).origin, points))
		looks.append(out)
	_found = found
	var least := INF
	for part in parts:
		var own := 1.0 if part.looks == Vector3.ZERO else signf(part.looks.x)
		var goes := _kept(looks) if ahead else _ways(looks, part.middle() - _gear.grip(), own)
		var turned := Vector2.ZERO
		var bends: Array[Vector2] = [Vector2.ZERO, Vector2.ZERO]
		var hands: Array = [1, 0] if _gear.is_in_both_hands() else [1]
		for side: int in hands:
			var least_bent := INF
			var most_bent := -INF
			var last := 0.0
			var ends := Vector2.ZERO
			for i in looks.size():
				var bent := (looks[i][3 + side] as Vector3).signed_angle_to(goes[i] * own, looks[i][2])
				bent = bent if i == 0 else last + angle_difference(last, bent)
				last = bent
				least_bent = minf(least_bent, bent)
				most_bent = maxf(most_bent, bent)
				ends = Vector2(bent, bent) if i == 0 else Vector2(ends.x, bent)
			var low := most_bent - BENDS.y
			var high := least_bent - BENDS.x
			turned[side] = clampf(0.0, low, high) if low <= high else (low + high) * 0.5
			bends[0][side] = ends.x - turned[side]
			bends[1][side] = ends.y - turned[side]
		if turned.length() < least:
			least = turned.length()
			_raised.turned = turned
			_struck.turned = turned
			_through.turned = turned
			_raised.bends = bends[0]
			_through.bends = bends[1]
			_sides.clear()
			for i in looks.size():
				_sides.append([looks[i][0], goes[i] * own])
	_looked[key] = [_sides.duplicate(), _raised.bends, _through.bends, _raised.turned]


## What strikes ahead turns no way: the fist has it as the arm draws it back.
func _kept(looks: Array[Array]) -> Array[Vector3]:
	var out: Array[Vector3] = []
	for look in looks:
		out.append((looks[0][4] as Vector3).slide(look[2]).normalized())
	return out


## A thrust goes straight, whatever hips and chest do under the arm meanwhile.
func _ends_of_the_line() -> Array[Vector3]:
	var out: Array[Vector3] = []
	for at: Array in [["windup", 1.0 - Beat.strike_of(heft.heft())], ["windup", 1.0], ["strike", 1.0]]:
		_put(_at(at[0], at[1]))
		out.append(_to_rig() * _rig.skeleton.get_bone_global_pose(_bone("hand_r")).origin)
	return out


## Which way the side of the weapon that is its `own` has to look at each of `looks` for a part `out` from
## the hand to look the way it goes. A part that lies off the haft goes sideways as the weapon turns over.
## Gone through from the end it is like a wheel on a caster: it comes round behind what drags it.
func _ways(looks: Array[Array], out: Vector3, own: float) -> Array[Vector3]:
	var places: Array[Vector3] = []
	for look in looks:
		places.append(look[1] + look[2] * out.y)
	var goes := _ways_of(looks, places)
	var far := maxf(out.x * own, 0.0001)
	for i in range(looks.size() - 2, -1, -1):
		var gone := (places[i + 1] - places[i]).slide(looks[i][2]).length()
		var before := goes[i + 1].slide(looks[i][2]).normalized()
		goes[i] = goes[i].rotated(looks[i][2], goes[i].signed_angle_to(before, looks[i][2]) * exp(-gone / far))
	return goes


func _ways_of(looks: Array[Array], places: Array[Vector3]) -> Array[Vector3]:
	var ways: Array[Vector3] = []
	var most := [0.0, 0.0]
	var phase := func(i: int) -> int: return 0 if i <= LOOKS.x else 1
	for i in looks.size():
		var sum := Vector3.ZERO
		for step: int in [-1, 1]:
			var on := i + step
			if on < 0 or on >= looks.size() or phase.call(on) != phase.call(i):
				continue
			sum += (places[on] - places[i]) * step
		ways.append(sum.slide(looks[i][2]))
		most[phase.call(i)] = maxf(most[phase.call(i)], sum.length())
	# The moment it lands is looked at from before and from after.
	var lands := (ways[LOOKS.x].normalized() + ways[LOOKS.x + 1].normalized()).normalized()
	ways[LOOKS.x] = lands * most[0]
	ways[LOOKS.x + 1] = lands * most[1]
	var moves := range(looks.size()).filter(func(i: int) -> bool: return ways[i].length() > STILL * most[phase.call(i)])
	var told: Array[Vector3] = []
	for i in looks.size():
		var near: int = clampi(i, moves[0], moves[-1])
		told.append(ways[near].slide(looks[i][2]).normalized())
	return told


func _side_at(when: float) -> Vector3:
	if _sides.is_empty():
		return Vector3.ZERO
	var i := 1
	while i < _sides.size() - 1 and _sides[i][0] < when:
		i += 1
	var from: Array = _sides[i - 1]
	var to: Array = _sides[i]
	return (from[1] as Vector3).slerp(to[1], clampf((when - from[0]) / maxf(to[0] - from[0], 0.0001), 0.0, 1.0))


## Where the hand is on its way from raised (0) past struck (1) to through (2): it lands without a turn.
func _grip_at(on: float) -> Vector3:
	var to := _struck.grip - _raised.grip
	var past := _through.grip - _struck.grip
	if row().get("straight", false):
		return _raised.grip + to * on if on < 1.0 else _struck.grip + past * (on - 1.0)
	var way := (to.normalized() + past.normalized()).normalized()
	if on <= 1.0:
		return _bow(_raised.grip, to, _struck.grip, way * to.length(), on)
	return _bow(_struck.grip, way * past.length(), _through.grip, past, on - 1.0)


## A curve from one place to another that leaves the first and comes to the second by these ways.
static func _bow(from: Vector3, leaves: Vector3, to: Vector3, comes: Vector3, on: float) -> Vector3:
	return from.bezier_interpolate(from + leaves / 3.0, to - comes / 3.0, to, on)


## Where the weapon points on that way: all in the plane of the blow.
func _points_at(on: float) -> Vector3:
	return Beat.points(row(), on, heft.heft())


## What both hands hold gets from one side of the body to the other only out ahead of it: by way of `ahead`.
func _by_way(from: Beat.Stance, to: Beat.Stance, on: float, ahead: Beat.Stance) -> Array:
	if not _crosses(from, to):
		return [from, to, on]
	return [from, ahead, on * 2.0] if on < 0.5 else [ahead, to, on * 2.0 - 1.0]


func _crosses(from: Beat.Stance, to: Beat.Stance) -> bool:
	return _gear.is_in_both_hands() and from.points.x * to.points.x < 0.0


## It goes on a little where the blow left it.
static func through_by(progress: float, much: float) -> float:
	var hangs := lerpf(Beat.HANGS.x, Beat.HANGS.y, much)
	return 1.0 + 0.5 * Beat.CREEPS * Beat.through(clampf(progress / hangs, 0.0, 1.0))


static func _place(at: Array, of: Callable) -> Vector3:
	return (of.call(at[0]) as Vector3).lerp(of.call(at[1]), at[2]).lerp(of.call(at[3]), at[4])


## A hand goes round the body and not through it.
static func _swung(at: Array, of: Callable) -> Vector3:
	var first := _arc(of.call(at[0]), of.call(at[1]), at[2])
	return _arc(first, of.call(at[3]), at[4])


static func _arc(from: Vector3, to: Vector3, on: float) -> Vector3:
	if from.cross(to).length() < 0.0001:
		return from.lerp(to, on)
	return from.slerp(to, on)


static func _turn(at: Array, of: Callable) -> Quaternion:
	var first := (of.call(at[0]) as Quaternion).slerp(of.call(at[1]), at[2])
	return first.slerp(of.call(at[3]), at[4])


## From one side to the other a weapon goes round ahead of the body and not through its back.
static func _round_front(from: Vector3, to: Vector3, on: float) -> Vector3:
	var half := from + to
	if from.x * to.x >= 0.0 or half.z >= 0.0:
		return _arc(from, to, on)
	half = Vector3(half.x, absf(half.y), -half.z).normalized()
	return _arc(from, half, on * 2.0) if on < 0.5 else _arc(half, to, on * 2.0 - 1.0)


func _step(now: Beat.Stance, home: Beat.Stance, phase: String, progress: float, much: float) -> void:
	for side in 2:
		var stands := _home.feet[side]
		var from := stands
		var to := stands
		var lifts := 0.0
		var lands := 1.0
		if side == _front:
			to.origin += lunge()
		match phase:
			"windup":
				var begins := 1.0 - Beat.strike_of(much)
				# Out of a low stand the foot that steps out comes under the body first: left behind, it would hold the
				# rising body down.
				var under := UNDER * begins if _began_low else 0.0
				from = _found.feet[side]
				lifts = under
				lands = 0.45 * begins
				if side == _front:
					if progress < under:
						to = stands
						lifts = 0.0
						lands = under
					else:
						from = stands if _began_low else from
						lifts = 0.5 * begins
						lands = begins + Beat.STANDS * (1.0 - begins)
			"strike":
				from = to
			"recover":
				from = to
				to = home.feet[side]
				lifts = _goes_back()
				# It is back before the body is all the way down on it.
				lands = lerpf(1.0, BACK_BY, low)
		var on := Beat.step(progress, lifts, lands)
		now.feet[side] = from.interpolate_with(to, on.x)
		var far := from.origin.distance_to(to.origin) + 0.5 * from.basis.get_rotation_quaternion().angle_to(to.basis.get_rotation_quaternion()) * 0.1
		var high := minf(far * LIFT, LIFT_MOST) * on.y
		now.feet[side].origin.y += high
		# The toes hang while it is up, or its ankle would have to fold for the knee.
		now.feet[side].basis = Basis(Vector3.RIGHT, minf(high / FOOT, 1.0)) * now.feet[side].basis


func _stance(row: Dictionary, moment: String) -> Beat.Stance:
	var out := Beat.Stance.new()
	var said: Array = row[moment]
	var much: float = heft.heft()
	var deep := Beat.deep(much) if moment == "raised" else 1.0
	var turn: Vector3 = said[Beat.CHEST_TURN] * (PI / 180.0) * deep
	out.hips = said[Beat.HIPS_AT] * deep
	out.hips.y = -(lerpf(SINK.x, SINK.y, much) if moment == "raised" else LUNGE)
	out.hips_turn = _bent(turn * Vector3(HIPS_TURN, 0.3, 0.3))
	out.chest = _bent(turn)
	out.head = _bent(turn * Vector3(HEAD_TURN, 0.4, HEAD_SIDEWAYS))
	out.grip = said[Beat.GRIP]
	out.points = Beat.points(row, ["raised", "struck", "through"].find(moment), much)
	out.sets = 1.0
	for side in 2:
		out.elbows[side] = _elbow(side, out.chest, (said[Beat.ELBOWS] as Vector2)[side])
	out.loose = FREE_BACK.lerp(FREE_AHEAD, clampf(0.5 + rad_to_deg(turn.x) / 90.0, 0.0, 1.0))
	out.loose_turn = _home.loose_turn
	# Off a back that leans back the cloak hangs down by itself.
	out.cloak = deg_to_rad(CLOAK[moment]) + maxf(-turn.y, 0.0)
	out.apart = clampf(heft.balance * SPREAD, APART.x, maxf(minf(APART.y, _lowest_apart()), APART.x))
	return out


## `turn` is round, forward and sideways towards +X.
static func _bent(turn: Vector3) -> Quaternion:
	return Quaternion(Vector3.BACK, -turn.z) * Quaternion(Vector3.RIGHT, turn.y) * Quaternion(Vector3.UP, turn.x)


static func _elbow(side: int, chest: Quaternion, up := 0.0) -> Vector3:
	return (chest * (ELBOW.lerp(ELBOW_UP, up) * Vector3(-1.0 if side == 0 else 1.0, 1.0, 1.0))).normalized()


func _bone(named: String) -> int:
	return _rig.bone_index[named]


func _to_rig() -> Transform3D:
	return RigPose.transform_under(_rig.skeleton, _rig)


func _between(into: Transform3D) -> Vector3:
	var sk := _rig.skeleton
	return into * ((sk.get_bone_global_pose(_arm_bones[0][0]).origin + sk.get_bone_global_pose(_arm_bones[1][0]).origin) * 0.5)


func _put(now: Beat.Stance) -> void:
	# One that stands ready may have an arm straighter.
	_stretch = lerpf(1.0, STRETCH, smoothstep(0.5, 1.0, now.sets))
	var sk := _rig.skeleton
	var into := _to_rig()
	var out := into.affine_inverse()
	var up := (out.basis * Vector3.UP).normalized()
	var turned := func(bone: String, turn: Quaternion) -> Basis:
		return out.basis * Basis(turn) * into.basis * sk.get_bone_global_rest(_bone(bone)).basis
	var feet: Array[Transform3D] = [out * now.feet[0], out * now.feet[1]]
	for bone: int in _stood:
		sk.set_bone_pose(bone, _stood[bone])
	_put_hips(now, 0.0)
	# The feet stand where they are, and the body comes down for them.
	var down := 0.0
	for attempt in BOWS:
		down += LegReach.stretch(sk, _leg_bones, feet.duplicate(), up)
		_put_hips(now, down)
	_bend_legs(now, feet, now.sets)
	for bone: Array in [["chest", now.chest], ["head", now.head]]:
		sk.set_bone_global_pose(_bone(bone[0]), Transform3D(turned.call(bone[0], bone[1]), sk.get_bone_global_pose(_bone(bone[0])).origin))
	var flies := {}
	for bone: String in CLOAK_BONES:
		flies[bone] = Quaternion(now.chest * Vector3.RIGHT, now.cloak * float(CLOAK_BONES[bone]))
	_rig.pose.rotate_model_space(flies, PackedStringArray())
	var middle := _between(into)
	var both := _gear.is_in_both_hands()
	var points := now.points
	var grip := _within_reach(now.held if now.held.is_finite() else middle + now.grip, points, now.apart if both else -1.0, into)
	for attempt in LIFTS:
		points = _off_the_ground(points, grip)
		grip = _within_reach(grip, points, now.apart if both else -1.0, into)
	_reach(1, out * grip, out.basis * now.elbows[1])
	_hold(1, points, now, into)
	if both:
		var apart := _along(grip, points, now.apart, into)
		_gear.apart = apart
		_reach(0, out * (grip - points * apart), out.basis * now.elbows[0])
		_hold(0, points, now, into)
	else:
		var from := _shoulder(0, into)
		var loose := middle + now.loose - from
		_reach(0, out * (from + loose.normalized() * maxf(loose.length(), _folded(0))), out.basis * now.elbows[0])
		_on_its_hinge(_arm_bones[0], -1.0, Vector2(-UPPER_ARM.y, -UPPER_ARM.x), now.sets, into)
		sk.set_bone_pose_rotation(_bone("hand_l"), now.loose_turn)


func _put_hips(now: Beat.Stance, down: float) -> void:
	var sk := _rig.skeleton
	var into := _to_rig()
	var out := into.affine_inverse()
	var rest := sk.get_bone_global_rest(_bone("pelvis"))
	var at := rest.origin + out.basis * now.hips - (out.basis * Vector3.UP).normalized() * down
	sk.set_bone_global_pose(_bone("pelvis"), Transform3D(out.basis * Basis(now.hips_turn) * into.basis * rest.basis, at))


## The way the fingers of a hand go round what `points` there with its wrist not bent.
static func _fingers(forearm: Vector3, points: Vector3) -> Vector3:
	return HandHold.fingers_for(forearm, points)


## Lets the upper arm and the forearm take over what a forearm would turn beyond FOREARM about its length.
## Shoulder, elbow, hand and weapon stay where they are.
static func share_twist(sk: Skeleton3D, limb: PackedInt32Array, side: int, much: float) -> void:
	if much <= 0.0:
		return
	var upper_b := limb[0]
	var lower_b := limb[1]
	var hand_b := limb[2]
	var t_lo := (sk.get_bone_global_pose(lower_b).basis * sk.get_bone_global_rest(lower_b).basis.inverse()).orthonormalized()
	var t_hand := (sk.get_bone_global_pose(hand_b).basis * sk.get_bone_global_rest(hand_b).basis.inverse()).orthonormalized()
	var against := t_lo.inverse() * t_hand
	var rest_along := (sk.get_bone_global_rest(hand_b).origin - sk.get_bone_global_rest(lower_b).origin).normalized()
	var q := against.get_rotation_quaternion()
	var raw := angle_difference(0.0, 2.0 * atan2(Vector3(q.x, q.y, q.z).dot(rest_along), q.w))
	var sign_side := 1.0 if side == 1 else -1.0
	var twist_deg := rad_to_deg(raw) * sign_side
	var clamped := clampf(twist_deg, FOREARM.x, FOREARM.y)
	if absf(twist_deg - clamped) < 0.01:
		return
	var excess := deg_to_rad(twist_deg - clamped) * sign_side * much
	var up_pose := sk.get_bone_global_pose(upper_b)
	var lo_pose := sk.get_bone_global_pose(lower_b)
	var hand_pose := sk.get_bone_global_pose(hand_b)
	var along := (lo_pose.origin - up_pose.origin).normalized()
	var on := (hand_pose.origin - lo_pose.origin).normalized()
	# The upper arm no further than its elbow still bends the right way; the forearm meets the hand.
	var up_roll := clampf(excess * 0.65, -deg_to_rad(65.0), deg_to_rad(65.0))
	up_pose.basis = (Basis(along, up_roll) * up_pose.basis).orthonormalized()
	lo_pose.basis = (Basis(on, excess) * lo_pose.basis).orthonormalized()
	sk.set_bone_global_pose(upper_b, up_pose)
	sk.set_bone_global_pose(lower_b, lo_pose)
	sk.set_bone_global_pose(hand_b, hand_pose)


## Turns a fist to what it holds, and what the right one holds to where its side goes.
func _hold(side: int, points: Vector3, now: Beat.Stance, into: Transform3D) -> void:
	var sk := _rig.skeleton
	var bones := _arm_bones[side]
	var hand := bones[2]
	var both := _gear.is_in_both_hands()
	_on_its_hinge(bones, -1.0, UPPER_ARM if side == 1 else Vector2(-UPPER_ARM.y, -UPPER_ARM.x), now.sets, into)
	var forearm := into.basis * (sk.get_bone_global_pose(hand).origin - sk.get_bone_global_pose(bones[1]).origin)
	var bend := now.bends[side]
	if now.side != Vector3.ZERO:
		var wanted := now.side.slide(points).normalized().rotated(points, -now.turned[side])
		bend = HandHold.fingers_for(forearm, points).signed_angle_to(wanted, points)
	var bent := forearm.angle_to(points)
	var max_slant := ASLANT_BOTH if both else ASLANT
	var aslant := (clampf(IN_LINE - bent, 0.0, max_slant) - clampf(bent - ACROSS, 0.0, ASLANT_BACK)) * now.sets
	var fist := HandHold.fist_basis(forearm, points, bend, aslant)
	var own := _gear.hand().frame()
	sk.set_bone_global_pose(hand, Transform3D((into.basis.inverse() * fist * own.inverse()).orthonormalized(), sk.get_bone_global_pose(hand).origin))
	if both:
		share_twist(sk, bones, side, now.sets)
	if _gear.weapon() == null:
		# A bare fist strikes with a straight wrist.
		var straight := sk.get_bone_global_pose(bones[1]).basis * sk.get_bone_rest(hand).basis
		sk.set_bone_global_pose(hand, Transform3D(sk.get_bone_global_pose(hand).basis.orthonormalized().slerp(straight.orthonormalized(), now.sets), sk.get_bone_global_pose(hand).origin))
	elif side == 1:
		var fingers := HandHold.fingers_for(forearm, points).rotated(points, bend)
		var weapon := Basis(fingers, points, fingers.cross(points)).rotated(points, now.turned[side])
		_gear.lies = (fist.inverse() * weapon).get_rotation_quaternion()


## Has a knee point between where the foot does and the way `ahead` of the hips, so that it bends over the foot.
func _point_knee(leg: PackedInt32Array, foot: Transform3D, ahead: Vector3, much: float) -> void:
	var sk := _rig.skeleton
	var hip := sk.get_bone_global_pose(leg[0]).origin
	var knee := sk.get_bone_global_pose(leg[1]).origin - hip
	var way := (foot.origin - hip).normalized()
	var toes := foot.basis * sk.get_bone_global_rest(leg[2]).basis.inverse() * _to_rig().basis.inverse() * Vector3.BACK
	var bends := (toes.normalized() + ahead.normalized()).slide(way).normalized() * LegReach.KNEE
	var side := knee.slide(way).lerp(bends, much)
	LegReach.turn(sk, leg[0], knee, way * sqrt(maxf(knee.length_squared() - side.length_squared(), 0.0)) + side)


## Turns the upper of the two bones of a limb about its length, within `most`, until the joint between
## them bends the way it is made to: a knee back (`folds` 1), an elbow ahead (-1).
func _on_its_hinge(limb: PackedInt32Array, folds: float, most: Vector2, much: float, into: Transform3D) -> void:
	var sk := _rig.skeleton
	var places := Array(limb).map(func(bone: int) -> Vector3: return into * sk.get_bone_global_pose(bone).origin)
	var along: Vector3 = (places[1] - places[0]).normalized()
	var on: Vector3 = (places[2] - places[1]).normalized()
	var weight := much * smoothstep(BENT.x, BENT.y, along.angle_to(on))
	if weight <= 0.0:
		return
	var turn := func(bone: int) -> Basis: return into.basis * sk.get_bone_global_pose(bone).basis * sk.get_bone_global_rest(bone).basis.inverse() * into.basis.inverse()
	var sideways := ((turn.call(limb[0]) as Basis) * Vector3.RIGHT).slide(along).normalized()
	var by := clampf(sideways.signed_angle_to(along.cross(on) * folds, along), most.x, most.y) * weight
	var end := sk.get_bone_global_pose(limb[2])
	var upper := Basis(along, by) * (turn.call(limb[0]) as Basis)
	var rest: Vector3 = into.basis * (sk.get_bone_global_rest(limb[2]).origin - sk.get_bone_global_rest(limb[1]).origin)
	var lower := Basis(Quaternion((upper * rest).normalized(), on)) * upper
	lower = Basis((turn.call(limb[1]) as Basis).get_rotation_quaternion().slerp(lower.get_rotation_quaternion(), weight))
	lower = Basis(Quaternion((lower * rest).normalized(), on)) * lower
	for i in 2:
		var bone := limb[i]
		sk.set_bone_global_pose(bone, Transform3D(into.basis.inverse() * [upper, lower][i] * into.basis * sk.get_bone_global_rest(bone).basis, sk.get_bone_global_pose(bone).origin))
	sk.set_bone_global_pose(limb[2], end)


func _shoulder(side: int, into: Transform3D) -> Vector3:
	return into * _rig.skeleton.get_bone_global_pose(_arm_bones[side][0]).origin


func _reaches(side: int) -> float:
	var sk := _rig.skeleton
	var arm := _arm_bones[side]
	var elbow := sk.get_bone_global_rest(arm[1]).origin
	return (elbow.distance_to(sk.get_bone_global_rest(arm[0]).origin)
			+ elbow.distance_to(sk.get_bone_global_rest(arm[2]).origin)) * _stretch


## How near to its shoulder a free hand comes: its elbow bends no further than FOLDS.
func _folded(side: int) -> float:
	var sk := _rig.skeleton
	var arm := _arm_bones[side]
	var elbow := sk.get_bone_global_rest(arm[1]).origin
	var upper := elbow.distance_to(sk.get_bone_global_rest(arm[0]).origin)
	var lower := elbow.distance_to(sk.get_bone_global_rest(arm[2]).origin)
	return sqrt(upper * upper + lower * lower + 2.0 * upper * lower * cos(FOLDS))


## The place nearest to `grip` that the hand gets to, and the other one `apart` further down if it holds too.
func _within_reach(grip: Vector3, along: Vector3, apart: float, into: Transform3D) -> Vector3:
	var right := _shoulder(1, into)
	var reach_r := _reaches(1)
	var left := _shoulder(0, into) if apart > 0.0 else Vector3.ZERO
	var reach_l := _reaches(0) if apart > 0.0 else 0.0
	var reach_l_sq := reach_l * reach_l
	var low := maxf(_lowest_apart(), APART.x) if apart > 0.0 else 0.0
	for attempt in PASSES:
		var before := grip
		if apart > 0.0:
			var from := left - grip
			var down := -from.dot(along)
			var off := (from + along * down).length()
			var room := sqrt(maxf(reach_l_sq - off * off, 0.0))
			var other := along * clampf(clampf(apart, down - room, down + room), APART.x, low)
			grip = left + (grip - other - left).limit_length(reach_l) + other
		grip = right + (grip - right).limit_length(reach_r)
		if grip.x == before.x and grip.y == before.y and grip.z == before.z:
			break
	return grip


## Where on the haft the left hand gets to, next to `apart` from the right one.
func _along(grip: Vector3, along: Vector3, apart: float, into: Transform3D) -> float:
	var from := _shoulder(0, into) - grip
	var down := -from.dot(along)
	var off := (from + along * down).length()
	var room := sqrt(maxf(_reaches(0) ** 2 - off * off, 0.0))
	return clampf(clampf(apart, down - room, down + room), APART.x, maxf(_lowest_apart(), APART.x))


## The left fist goes no further down than there is haft.
func _lowest_apart() -> float:
	return heft.below - FIST


## Lifts the end of a weapon that would go into the ground.
func _off_the_ground(points: Vector3, grip: Vector3) -> Vector3:
	var least := (CLEAR + heft.breadth * 0.5 * sqrt(1.0 - points.y * points.y) - grip.y) / maxf(heft.above, 0.01)
	var axis := points.cross(Vector3.UP)
	if points.y >= least or axis.length() < 0.001:
		return points
	return points.rotated(axis.normalized(), asin(clampf(least, -1.0, 1.0)) - asin(clampf(points.y, -1.0, 1.0)))


## Bends an arm to where its hand goes, in the space of the skeleton, with its elbow out to `side_way`.
func _reach(side: int, hand: Vector3, side_way: Vector3) -> void:
	var sk := _rig.skeleton
	var bones := _arm_bones[side]
	var from := sk.get_bone_global_pose(bones[0]).origin
	var elbow := sk.get_bone_global_pose(bones[1]).origin
	var upper := from.distance_to(elbow)
	var lower := elbow.distance_to(sk.get_bone_global_pose(bones[2]).origin)
	var way := hand - from
	var span := clampf(way.length(), absf(upper - lower) + 0.002, upper + lower - 0.0005)
	way = way.normalized()
	var on := (upper * upper + span * span - lower * lower) / (2.0 * span)
	var bent := way * on + side_way.slide(way).normalized() * sqrt(maxf(upper * upper - on * on, 0.0))
	LegReach.turn(sk, bones[0], elbow - from, bent)
	elbow = sk.get_bone_global_pose(bones[1]).origin
	LegReach.turn(sk, bones[1], sk.get_bone_global_pose(bones[2]).origin - elbow, from + way * span - elbow)
