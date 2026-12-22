extends RefCounted
## Keeps the free arms clear of what is worn while walking and standing, solved in the chest's
## frame without changing joint lengths or the feet. Ported from v1
## src/view/voxel_wear_pose.gd @ ba6af630 without the pack lean (v2 has no worn packs). As in
## v1 the bare body's standing arms settle the same way, so putting armour on only moves them
## out; its swing is left alone.

const UNIT := 1.0 / 32.0
## v1 voxel_body_fit.gd STANDARD.x: the torso's half width in cells.
const HALF := 4
const MAX_SHOULDER := 12.0 * PI / 180.0
const MAX_ELBOW := 9.0 * PI / 180.0
## v1 voxel_anim_rig.gd fit_idle_arms(): the standing clips whose arms rest at the sides.
const RESTING_CLIPS: Array[String] = ["Idle_Ready", "Idle_Relaxed", "Idle_Heavy1H"]

## Bone pose rotations before the last apply(), restored by undo().
var prior: Dictionary[int, Quaternion] = {}
var _fit: Dictionary = {}
var _chest := -1
var _arms: Array[Vector3i] = []


## Fits the arms to `fit` (worn_looks.json "fit"); an empty fit leaves them alone.
func bind(bones: Dictionary, fit: Dictionary) -> void:
	_fit = fit
	_chest = bones.get("chest", -1)
	_arms.clear()
	for side: String in ["l", "r"]:
		_arms.append(Vector3i(
			bones.get("arm_" + side + "_up", -1),
			bones.get("arm_" + side + "_lo", -1),
			bones.get("hand_" + side, -1)
		))


func bound() -> bool:
	return not _fit.is_empty() and _chest >= 0


func undo(sk: Skeleton3D) -> void:
	for idx: int in prior:
		sk.set_bone_pose_rotation(idx, prior[idx])
	prior.clear()


## Settles a standing clip's own pose before the crossfade mixes it: elbows by the sides, the
## hands a little out. Breathing and the forward bend stay.
func relax(sk: Skeleton3D, clip: String, free_left: bool, free_right: bool) -> void:
	if bound() and clip in RESTING_CLIPS:
		_fit_arms(sk, free_left, free_right, true)


## Turns the free arms out where the swing would carry them into the armour's sides.
func apply(sk: Skeleton3D, remember: Callable, free_left: bool, free_right: bool) -> void:
	undo(sk)
	if bound() and _widened():
		_fit_arms(sk, free_left, free_right, false, remember)


## Something worn reaches past the standard body's side where the arms swing.
func _widened() -> bool:
	for i: int in 2:
		if _fit.elbow_edge[i] != 0 or _fit.wrist_edge[i] != 0 or _fit.elbow[i] != 1 or _fit.wrist[i] != 1:
			return true
	return false


func _fit_arms(
	sk: Skeleton3D, free_left: bool, free_right: bool, resting: bool, remember := Callable()
) -> void:
	var to_chest := sk.get_bone_global_rest(_chest) * sk.get_bone_global_pose(_chest).affine_inverse()
	var axis := to_chest.basis.inverse() * Vector3.BACK
	for i: int in 2:
		if not (free_left if i == 0 else free_right):
			continue
		var chain := _arms[i]
		if chain[chain.min_axis_index()] < 0:
			continue
		var side := -1.0 if i == 0 else 1.0
		var at_elbow := HALF + float(_fit.elbow_edge[i]) + float(_fit.elbow[i])
		var at_wrist := HALF + float(_fit.wrist_edge[i]) + float(_fit.wrist[i])
		var shoulder := (to_chest * sk.get_bone_global_pose(chain.x)).origin / UNIT
		var elbow := (to_chest * sk.get_bone_global_pose(chain.y)).origin / UNIT
		var wrist := (to_chest * sk.get_bone_global_pose(chain.z)).origin / UNIT
		if resting and (wrist.y >= elbow.y or elbow.y >= shoulder.y):
			continue
		var spread := _swing(shoulder, elbow, side, at_elbow, resting, true)
		if spread != 0.0:
			_turn(sk, remember, chain.x, axis, spread)
			elbow = shoulder + (elbow - shoulder).rotated(Vector3.BACK, spread)
			wrist = shoulder + (wrist - shoulder).rotated(Vector3.BACK, spread)
		var bend := _swing(elbow, wrist, side, at_wrist, resting, false)
		if bend != 0.0:
			_turn(sk, remember, chain.y, axis, bend)
		if resting:
			var hand := sk.get_bone_pose_rotation(chain.z)
			var neutral := sk.get_bone_rest(chain.z).basis.get_rotation_quaternion()
			sk.set_bone_pose_rotation(chain.z, hand.slerp(neutral, 0.85))


func _swing(root: Vector3, tip: Vector3, side: float, target: float, resting: bool, upper: bool) -> float:
	var limit := MAX_SHOULDER if upper else MAX_ELBOW
	if resting:
		# Elbows to the sides, hands a little out; not fully fixed, so asymmetry and breath stay.
		var gap := 0.1 if upper else 0.3
		var amount := _turn_to(root, tip, side, target + gap) * (0.9 if upper else 0.8)
		return side * clampf(amount, -PI / 6.0 if upper else -MAX_ELBOW, limit)
	return side * minf(limit, _angle(root, tip, side, target))


func _angle(root: Vector3, tip: Vector3, side: float, target: float) -> float:
	if tip.x * side >= target or tip.y >= root.y or tip.x * side <= 0.0:
		return 0.0
	var outside := maxf(tip.z - float(_fit.front), -tip.z - float(_fit.back))
	if outside >= 1.0:
		return 0.0
	return maxf(_turn_to(root, tip, side, target), 0.0) * (1.0 - smoothstep(0.0, 1.0, outside))


static func _turn_to(root: Vector3, tip: Vector3, side: float, target: float) -> float:
	var arm := Vector2(side * (tip.x - root.x), root.y - tip.y)
	var desired := (target - root.x * side) / maxf(arm.length(), 0.001)
	return asin(clampf(desired, -1.0, 1.0)) - atan2(arm.x, arm.y)


func _turn(sk: Skeleton3D, remember: Callable, idx: int, axis: Vector3, angle: float) -> void:
	if remember.is_valid():
		remember.call(idx)
		prior[idx] = sk.get_bone_pose_rotation(idx)
	var parent := sk.get_bone_parent(idx)
	var local := axis
	if parent >= 0:
		local = sk.get_bone_global_pose(parent).basis.inverse() * axis
	sk.set_bone_pose_rotation(idx, (Quaternion(local.normalized(), angle) * sk.get_bone_pose_rotation(idx)).normalized())
