extends SceneTree
## A horn drives the protagonist away from where it landed (#136, #140): the drawn body, hair,
## cloak, armour, arms and weapon are posed as the GPU draws them, from SIDES sides, in every
## look and weapon, clean and softened by armour, through the whole sway. Each look is a test
## of its own (hurt_recoil_*_test.gd), so that a busy machine measures it within the runner's
## limit; a test extends this and names its look and the controls that wear it.
##
## Limits, declared before measuring, against the same figure standing:
##   yield   at its furthest the head moves at least YIELD voxels with the push and little
##           across it; it stands as the blow lands and ends standing (recoil_track.gd);
##   toward  no part reaches more than TOWARD voxels further towards the striker;
##   overlap no more cells interpenetrate (posed_body.gd OVERLAP) between an arm, the weapon or
##           the cloak and another part, the hair aside;
##   ground  no cell centre or weapon point goes under the floor; the soles stay put;
##   grip    the weapon stays where the hand holds it;
##   press   as a blow from behind lands, the cloak gives way from the striker by PRESS voxels
##           or more, scaled as the sway is, while the body still stands.
## The wide head also meets the shoulders and the cloak's collar when it whips. The pose before
## this one did too, whichever way the blow came, so those two are held to that pose's count
## and printed as BASELINE CLIPPING for someone to look at.
## Controls that must fail: a lean already full as the blow lands, none at all, one the wrong
## way; a cloak left hanging as it lands; the old pose, always thrown back, hit from the sides and rear; and
## the cloak and arms left riding on the leaning chest.

const Figure := preload("res://actor/protagonist_figure.gd")
const RecoilTrack := preload("res://actor/tests/recoil_track.gd")
const PosedBody := preload("res://actor/tests/posed_body.gd")
const SkinContract := preload("res://actor/skin_contract.gd")
const StruckSway := preload("res://actor/struck_sway.gd")
const Blow := preload("res://actor/fall_blow.gd")
const DT := 1.0 / 60.0
const VOXEL := PosedBody.VOXEL
const YIELD := 4.0
const PRESS := 0.25
const TOWARD := 1.0
const WEAPONS: Array[String] = ["", "sword", "spear"]
## Seconds since the blow, with the furthest lean (PEAK) among them.
const STEPS: Array[float] = [0.0, 0.03, 0.06, 0.09, 0.12, 0.16, 0.2, 0.26, 0.34, 0.45, 0.65]
const PEAK := 0.09
## The beetle's horn is tossed up as it lands (fall_blow.gd measure).
const HORN := Vector2(0.22, 0.975)
const HORN_FORCE := 0.8
const SIDES := 16
const PARTIAL := 0.55
## v1 wardrobe: rows from here up join the arm to the trunk (tools/art/wear.py).
const BRIDGE := 10
const PARTS := {
	SkinContract.REGION_HEAD: "head", SkinContract.REGION_CAPE: "cape",
	SkinContract.REGION_LEG_L: "legs", SkinContract.REGION_LEG_R: "legs",
	SkinContract.REGION_ARM_L: "arm_l", SkinContract.REGION_ARM_R: "arm_r",
	SkinContract.REGION_TORSO: "torso", SkinContract.REGION_ROBE_L: "torso",
	SkinContract.REGION_ROBE_R: "torso",
}
## Pairs that may not overlap more than they do standing, then the head's own.
const CLEAR: Array[String] = [
	"arm_l torso", "arm_l legs", "arm_l cape", "arm_l head", "arm_l arm_r",
	"arm_r torso", "arm_r legs", "arm_r cape", "arm_r head",
	"cape torso", "cape legs",
	"weapon torso", "weapon legs", "weapon cape", "weapon head", "weapon arm_l",
]
const HEAD: Array[String] = ["head torso", "cape head"]

var bodies := PosedBody.new()
var failures: Array[String] = []
var sampled := 0
var worst := {}
var _soles := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# The feet of every look are held to where the bare figure's stand.
	var bare := _figure("", "")
	_hurt(bare, 0.0, 0.0, 1.0, Vector3.ZERO)
	_soles = _feet(bare.skeleton())
	bare.free()
	for weapon in WEAPONS:
		_every_side(_look(), weapon)
	for control in _controls():
		control.call()
	for key: String in worst:
		print("%s: %s" % [key, worst[key]])
	print("recoil poses measured: %d" % sampled)
	if sampled == 0:
		failures.append("nothing was measured")
	if not failures.is_empty():
		push_error("%d recoil failures:\n%s" % [failures.size(), "\n".join(failures.slice(0, 40))])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _look() -> String:
	return ""


func _controls() -> Array[Callable]:
	return []


func _every_side(look: String, weapon: String) -> void:
	var figure := _figure(look, weapon)
	var still := _standing(figure)
	_old_pose(figure, 1.0)
	var old := _measure(figure)
	for side in SIDES:
		# The side as the body sees it, 0 driving it ahead; the figure is turned as well, so
		# the world push has to be brought into its frame.
		var local := Vector3.BACK.rotated(Vector3.UP, side * TAU / SIDES)
		var heading := side * 0.7
		var push := local.rotated(Vector3.UP, heading)
		for scale: float in [1.0, PARTIAL]:
			var track := []
			for step in STEPS:
				_hurt(figure, heading, step, scale, push)
				var now := _measure(figure)
				var label := "%s, %s, pushed %d deg, scale %.2f, %.2f s" % [look, weapon, roundi(side * 360.0 / SIDES), scale, step]
				_record(now, still, old, local)
				for problem in _problems(now, still, old, local, scale if step == PEAK else 0.0):
					failures.append("%s: %s" % [label, problem])
				track.append(_moved(now, still, "head"))
				if step == 0.0 and side == 0:
					var given := _given(now, still, local)
					print("%s: the cloak gives way %.2f voxels as the blow lands" % [label, given])
					if given < PRESS * scale:
						failures.append("%s: the cloak gives way only %.2f voxels as the blow from behind lands" % [label, given])
			var problem := RecoilTrack.problem(track, local, YIELD * scale)
			if problem != "" or track[-1].length() > 0.01:
				failures.append("%s, %s, pushed %d deg, scale %.2f: %s, ends %s" % [look, weapon, roundi(side * 360.0 / SIDES), scale, problem, track[-1]])
	figure.free()


## What is wrong with a pose against the standing one; `yielding` is the scale the head must
## have given way by, zero for none asked.
func _problems(now: Dictionary, still: Dictionary, old: Dictionary, push: Vector3, yielding: float) -> Array[String]:
	var out: Array[String] = []
	if yielding > 0.0:
		var moved := _moved(now, still, "head")
		var along := moved.dot(push)
		if along < YIELD * yielding or (moved - push * along).length() > along * 0.35:
			out.append("the head moves %s for a push to %s" % [moved, push])
	for part: String in now.points:
		var reach := _reach(now.points[part], -push) - _reach(still.points[part], -push)
		if reach > TOWARD:
			out.append("%s reaches %.2f voxels towards the striker" % [part, reach])
	for pair in CLEAR:
		if now.hits[pair] > still.hits[pair]:
			out.append("%s overlap %d, standing %d" % [pair, now.hits[pair], still.hits[pair]])
	for pair in HEAD:
		if now.hits[pair] > maxi(old.hits[pair], still.hits[pair]):
			out.append("%s overlap %d, old pose %d" % [pair, now.hits[pair], old.hits[pair]])
	if now.low < 0.0:
		out.append("the lowest point is %.2f voxels under the floor" % -now.low)
	if now.sole > 0.01:
		out.append("the feet move %.3f m" % now.sole)
	if now.grip.origin.distance_to(still.grip.origin) > 0.001 or not now.grip.basis.is_equal_approx(still.grip.basis):
		out.append("the weapon leaves the hand")
	return out


## The worst this pose reaches, for the log; the controls' poses are left out of it.
func _record(now: Dictionary, still: Dictionary, old: Dictionary, push: Vector3) -> void:
	for part: String in now.points:
		_note("reach towards the striker, " + part, _reach(now.points[part], -push) - _reach(still.points[part], -push))
	for pair in HEAD:
		_note("BASELINE CLIPPING %s (old pose %d)" % [pair, old.hits[pair]], now.hits[pair])
	_note("depth under the floor", -now.low)


## How far the cloak has drawn back from a striker that drove the body along `push` [voxels].
func _given(now: Dictionary, still: Dictionary, push: Vector3) -> float:
	return _reach(still.points.cape, -push) - _reach(now.points.cape, -push)


## A cloak left hanging as the blow from behind lands is caught by the press limit.
func _unpressed_cloak_is_caught() -> void:
	var figure := _figure("scale_armor", "sword")
	var still := _standing(figure)
	var given := _given(_measure(figure), still, Vector3.BACK)
	print("control, cloak left hanging: gives way %.2f voxels" % given)
	if given >= PRESS:
		failures.append("control: a cloak left hanging gives way %.2f voxels" % given)
	figure.free()


func _wrong_timing_is_caught() -> void:
	var figure := _figure("scale_armor", "sword")
	var still := _standing(figure)
	var share := func(seconds: float) -> float: return StruckSway.swing(seconds, Figure.STRUCK.omega, Figure.STRUCK.zeta)
	var shapes := {
		"shipped": [Vector3.BACK, share],
		"full at once": [Vector3.BACK, func(seconds: float) -> float: return 1.0 - smoothstep(0.0, 0.3, seconds)],
		"no reaction": [Vector3.BACK, func(_seconds: float) -> float: return 0.0],
		"toward the striker": [Vector3.FORWARD, share],
		"across the blow": [Vector3.RIGHT, share],
	}
	for shape: String in shapes:
		var track := []
		for step in STEPS:
			_standing(figure)
			_turn(figure, shapes[shape][0], shapes[shape][1].call(step))
			track.append(_moved(_measure(figure), still, "head"))
		var problem := RecoilTrack.problem(track, Vector3.BACK, YIELD)
		print("control, %s: %s" % [shape, problem if problem != "" else "passes"])
		if (problem == "") != (shape == "shipped"):
			failures.append("control: %s judged '%s'" % [shape, problem])
	figure.free()


func _old_pose_is_caught() -> void:
	var figure := _figure("scale_armor", "sword")
	var still := _standing(figure)
	_old_pose(figure, 1.0)
	var old := _measure(figure)
	for side: Array in [["rear", Vector3.BACK], ["left", Vector3.LEFT], ["right", Vector3.RIGHT]]:
		var found := _problems(old, still, old, side[1], 1.0)
		print("control, old pose hit from the %s: %s" % [side[0], "; ".join(found)])
		if not found.any(func(line: String) -> bool: return line.begins_with("the head moves")):
			failures.append("control: the old pose hit from the %s was not caught" % side[0])
	figure.free()


func _rigid_cloak_and_arms_are_caught() -> void:
	var figure := _figure("vest", "spear")
	var still := _standing(figure)
	_old_pose(figure, 1.0)
	var old := _measure(figure)
	var caught := {}
	for push: Vector3 in [Vector3.FORWARD, Vector3.BACK, Vector3.RIGHT]:
		_standing(figure)
		_turn(figure, push, 1.0)
		for line in _problems(_measure(figure), still, old, push, 0.0):
			caught[line.get_slice(" ", 0)] = true
	print("control, cloak and arms riding on the chest: caught %s" % [caught.keys()])
	if not caught.has("cape") or not caught.has("weapon"):
		failures.append("control: a rigid cloak or weapon arm was not caught, only %s" % [caught.keys()])
	figure.free()


func _figure(look: String, weapon: String) -> Node3D:
	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	figure.teleport(Vector3.ZERO, 0.0)
	figure.wear({"hand": weapon, "body": look})
	figure.advance(DT)
	if figure.worn() != {"hand": weapon, "body": look}:
		failures.append("wanted %s and %s, shows %s" % [look, weapon, figure.worn()])
	return figure


## Struck `seconds` ago by a horn that drove it along `push`, or by nothing.
func _hurt(figure: Node3D, heading: float, seconds: float, scale: float, push: Vector3) -> void:
	figure.struck = null
	if push != Vector3.ZERO:
		var blow := Blow.new()
		blow.toward = push
		blow.motion = push * HORN.x + Vector3.UP * HORN.y
		blow.at = Vector3.UP * 0.85 - push * 0.15
		blow.force = HORN_FORCE
		figure.struck = StruckSway.new()
		figure.struck.take(0, blow, scale)
		figure.struck.look({"phase": "hurt", "phase_start_tick": 0}, seconds, 1.0)
	figure.present_combat({"observed_id": 0, "heading": heading, "phase": "hurt"}, 0.0, true)


func _standing(figure: Node3D) -> Dictionary:
	_hurt(figure, 0.0, 0.0, 1.0, Vector3.ZERO)
	return _measure(figure)


## The pose before this one: chest and head thrown back, all they carry with them.
func _old_pose(figure: Node3D, kick: float) -> void:
	_standing(figure)
	_turn(figure, Vector3.FORWARD, kick)


func _turn(figure: Node3D, push: Vector3, kick: float) -> void:
	var axis := Vector3.UP.cross(push)
	figure.body().pose.rotate_model_space({"chest": Quaternion(axis, 0.62 * kick), "head": Quaternion(axis, 0.26 * kick)}, PackedStringArray())
	figure.body().sync_attachments()


## Parts in voxels in the body's own frame, their overlaps, lowest point, grip and soles.
func _measure(figure: Node3D) -> Dictionary:
	sampled += 1
	var points := {}
	var grids := {}
	var skeleton: Skeleton3D = figure.skeleton()
	var own: Transform3D = figure.body().global_transform.affine_inverse() * skeleton.global_transform
	var cells := bodies.cells(figure)
	if cells.is_empty() and not "body at rest" in failures:
		failures.append("body at rest")
	var held := bodies.weapon(figure)
	for cell: Array in cells:
		if not PARTS.has(cell[0]):
			continue
		var part: String = PARTS[cell[0]]
		if part.begins_with("arm") and cell[1] >= BRIDGE:
			continue
		(points.get_or_add(part, []) as Array).append(own * (cell[2] as Vector3))
	if not held.is_empty():
		points.weapon = held.map(func(at: Vector3) -> Vector3: return own * at)
	var low := INF
	for part: String in points:
		grids[part] = {}
		for at: Vector3 in points[part]:
			PosedBody.bucket(grids[part], at)
			low = minf(low, at.y / VOXEL)
	var hits := {}
	for pair in CLEAR + HEAD:
		var ends := pair.split(" ")
		hits[pair] = 0
		if points.has(ends[0]) and points.has(ends[1]):
			for at: Vector3 in points[ends[0]]:
				hits[pair] += 1 if PosedBody.near(grids[ends[1]], at) > 0 else 0
	var hand := skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone("hand_r"))
	var sole := 0.0
	var feet := _feet(skeleton)
	for foot: String in feet:
		sole = maxf(sole, feet[foot].distance_to(_soles[foot]))
	return {"points": points, "hits": hits, "low": low, "sole": sole,
		"grip": hand.affine_inverse() * figure.weapon().global_transform if figure.weapon() != null else Transform3D.IDENTITY}


func _feet(skeleton: Skeleton3D) -> Dictionary:
	var out := {}
	for foot: String in ["foot_l", "foot_r"]:
		out[foot] = skeleton.get_bone_global_pose(skeleton.find_bone(foot)).origin
	return out


func _moved(now: Dictionary, still: Dictionary, part: String) -> Vector3:
	var out := Vector3.ZERO
	for i: int in now.points[part].size():
		out += now.points[part][i] - still.points[part][i]
	out.y = 0.0
	return out / now.points[part].size() / VOXEL


static func _reach(points: Array, toward: Vector3) -> float:
	return points.reduce(func(best: float, at: Vector3) -> float: return maxf(best, at.dot(toward)), -INF) / VOXEL


func _note(key: String, value: float) -> void:
	worst[key] = snappedf(maxf(worst.get(key, -INF), value), 0.01)
