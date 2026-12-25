extends RefCounted
## Bone weights for voxel cells drawn on the protagonist's skeleton: the motion meta's
## wearable_skin_contract evaluated per vertex, the rules the bake used for the drawn body.
## Ported from v1 src/view/voxel_skin_contract.gd @ ba6af630 without the cell classifier
## (worn_looks.json carries each cell's region) and without the greedy-merge bucket keys.

const REGION_HEAD := 0
const REGION_CAPE := 1
const REGION_LEG_L := 2
const REGION_LEG_R := 3
const REGION_ARM_L := 4
const REGION_ARM_R := 5
const REGION_TORSO := 6
const REGION_ROBE_L := 7
const REGION_ROBE_R := 8
const REGION_PACK := 9
const REGION_CAP_L := 10
const REGION_CAP_R := 11
## Not one of v1's: a part the hips alone carry (the tail slot of tools/art/parts).
const REGION_TAIL := 12
const WEIGHT_EPSILON := 0.0001
const WEIGHT_TIE_EPS := 0.000001
## The elbow of the rest lattice: the depth and the height of the forearm's joint, and how far
## behind it the bare arm's back lies (WANDERER_BONE_CELLS in tools/art/motion/humanoid_life.py).
const ELBOW := Vector2(0.3, 8.0)
const ELBOW_BACK := 1.7
## The shoulder's joint, where the upper arm ends.
const SHOULDER_Z := 11.2
## The bend the sleeve makes room for [degrees]: that of every clip, and of picking up what lies
## flat. The hand goes for the middle of a thing, so armour on the ground takes 133 and a thing on
## a step up to 141. Room for those would bow the arm again; elbow_test.gd says what they cost.
const DEEPEST_BEND := 100.0

var leg_extension_cells := 0.0
var arm_extension_cells := 0.0
var head_bone := "head"
var torso_blend := Vector2(6.2, 9.2)
var torso_bones: Array[String] = ["pelvis", "chest"]
var arm_fist_z_max := 6
var arm_elbow_blend := Vector2(7.0, 12.0)
var linear_elbow := false
## 0 bends the elbow as the baked body does, evenly from the cuff to the shoulder.
var deepest_bend := DEEPEST_BEND
var arm_l_fist_bone := "hand_l"
var arm_r_fist_bone := "hand_r"
var arm_l_bones: Array[String] = ["arm_l_lo", "arm_l_up"]
var arm_r_bones: Array[String] = ["arm_r_lo", "arm_r_up"]
var leg_blend := Vector2(3.5, 5.2)
var leg_robe_pelvis_blend := Vector2(4.0, 6.0)
var leg_pelvis_max := 0.15
var leg_ankle_blend := Vector2(0.0, 4.0)
var leg_knee_blend := Vector2(0.0, 6.0)
var leg_midline_blend := Vector2(-1.0, 1.0)
var leg_toe_y_blend := Vector2(-2.0, 0.0)
var leg_toe_z_fade := Vector2(2.0, 3.0)
var leg_toe_z_shift := 1.6
var calf_profile := false
var leg_l_chain: Array[String] = ["foot_l", "shin_l", "leg_l", "pelvis"]
var leg_r_chain: Array[String] = ["foot_r", "shin_r", "leg_r", "pelvis"]
var cape_blend := Vector2(4.5, 8.5)
var cape_bones: Array[String] = ["cape_1", "cape_0"]


## The contract a motion meta declares (actor_player_wanderer_motion_meta.json).
static func from_meta(meta: Dictionary) -> RefCounted:
	var section: Dictionary = meta.get("wearable_skin_contract", {})
	assert(not section.is_empty(), "motion meta has no wearable_skin_contract")
	var contract := new()
	contract.leg_extension_cells = float(section.get("leg_extension_cells", 0.0))
	contract.arm_extension_cells = float(section.get("arm_extension_cells", 0.0))
	contract.linear_elbow = bool(section.get("linear_elbow", false))
	contract.calf_profile = bool(section.get("calf_profile", false))
	var rules: Dictionary = section.rules
	contract.head_bone = str(rules.head.bone)
	contract.torso_blend = _pair(rules.torso.blend_z)
	contract.torso_bones = _names(rules.torso.bones)
	var arm_l: Dictionary = rules.arm_l
	contract.arm_fist_z_max = int(arm_l.fist_z_max)
	contract.arm_l_fist_bone = str(arm_l.fist_bone)
	contract.arm_elbow_blend = _pair(arm_l.elbow_blend_z)
	contract.arm_l_bones = _names(arm_l.bones)
	contract.arm_r_fist_bone = str(rules.arm_r.fist_bone)
	contract.arm_r_bones = _names(rules.arm_r.bones)
	var leg_l: Dictionary = rules.leg_l
	contract.leg_blend = _pair(leg_l.blend_z)
	contract.leg_robe_pelvis_blend = _pair(leg_l.robe_pelvis_blend_z)
	contract.leg_pelvis_max = float(leg_l.pelvis_max)
	contract.leg_ankle_blend = _pair(leg_l.ankle_blend_z)
	contract.leg_knee_blend = _pair(leg_l.knee_blend_z)
	contract.leg_midline_blend = _pair(leg_l.midline_blend_x)
	contract.leg_toe_y_blend = _pair(leg_l.toe_y_blend)
	contract.leg_toe_z_fade = _pair(leg_l.toe_z_fade)
	contract.leg_toe_z_shift = float(leg_l.toe_z_shift)
	contract.leg_l_chain = _names(leg_l.chain)
	contract.leg_r_chain = _names(rules.leg_r.chain)
	contract.cape_blend = _pair(rules.cape.blend_z)
	contract.cape_bones = _names(rules.cape.bones)
	return contract


## Whether the face between two touching cells is hidden. Faces across a region border (neck,
## shoulder, waist, cape root) or the rigid wrist stay as caps, so bent joints show no gap.
func same_skin_segment(cell: Vector3i, region: int, neighbour: Vector3i, other: int) -> bool:
	return segment(cell, region) == segment(neighbour, other)


func segment(cell: Vector3i, region: int) -> int:
	if region == REGION_ROBE_R:
		return REGION_ROBE_L
	if region in [REGION_ARM_L, REGION_ARM_R] and cell.z <= arm_fist_z_max:
		return -region
	return region


## The normalised four-bone set of one vertex at its rest lattice point: [bones, weights].
func vertex_skin(lattice: Vector3, cell_z: int, region: int, bone_index: Dictionary) -> Array:
	if region in [REGION_LEG_L, REGION_LEG_R, REGION_ROBE_L, REGION_ROBE_R]:
		return _leg_skin(lattice, region, bone_index)
	var first := torso_bones[1]
	var second := ""
	var t := 0.0
	match region:
		REGION_HEAD:
			first = head_bone
		REGION_CAP_L:
			first = arm_l_bones[1]
		REGION_CAP_R:
			first = arm_r_bones[1]
		REGION_TORSO:
			t = _smoothstep(torso_blend.x, torso_blend.y, lattice.z)
			first = torso_bones[0]
			second = torso_bones[1]
		REGION_ARM_L, REGION_ARM_R:
			var left := region == REGION_ARM_L
			if cell_z <= arm_fist_z_max:
				first = arm_l_fist_bone if left else arm_r_fist_bone
			else:
				var arm := arm_l_bones if left else arm_r_bones
				t = elbow_weight(lattice.y, lattice.z)
				first = arm[0]
				second = arm[1]
		REGION_TAIL:
			first = torso_bones[0]
		REGION_CAPE:
			t = _smoothstep(cape_blend.x, cape_blend.y, lattice.z)
			first = cape_bones[0]
			second = cape_bones[1]
	return _pack(bone_index, PackedStringArray([first, second]), PackedFloat32Array([1.0 - t, t]))


## Feet, shins and thighs blend over the ankle and knee; the pelvis takes a little at the top.
func _leg_skin(lattice: Vector3, region: int, bone_index: Dictionary) -> Array:
	var robe := region in [REGION_ROBE_L, REGION_ROBE_R]
	var toe := (
		(1.0 - _smoothstep(leg_toe_y_blend.x, leg_toe_y_blend.y, lattice.y))
		* (1.0 - _smoothstep(leg_toe_z_fade.x, leg_toe_z_fade.y, lattice.z))
	)
	var a := _smoothstep(leg_ankle_blend.x, leg_ankle_blend.y, lattice.z - leg_toe_z_shift * toe)
	var k := _smoothstep(leg_knee_blend.x, leg_knee_blend.y, lattice.z)
	if calf_profile:
		# A thick boot's back hands its weight over early so it does not fold inside the knee.
		var back := _smoothstep(0.5, 3.0, lattice.y)
		var u := clampf(lattice.z / 5.0, 0.0, 1.0)
		a = lerpf(a, _smoothstep(0.0, 3.0, lattice.z), back)
		k = lerpf(k, 0.7 * u * (1.25 - 0.25 * u), back)
	var p := (
		_smoothstep(leg_robe_pelvis_blend.x, leg_robe_pelvis_blend.y, lattice.z)
		if robe
		else leg_pelvis_max * _smoothstep(leg_blend.x, leg_blend.y, lattice.z)
	)
	var rest := 1.0 - p
	var right := (
		_smoothstep(leg_midline_blend.x, leg_midline_blend.y, lattice.x)
		if robe
		else (1.0 if region == REGION_LEG_R else 0.0)
	)
	var left := 1.0 - right
	var foot := rest * (1.0 - a)
	var shin := rest * a * (1.0 - k)
	var thigh := rest * a * k
	return _pack(
		bone_index,
		PackedStringArray([
			leg_l_chain[0], leg_l_chain[1], leg_l_chain[2],
			leg_r_chain[0], leg_r_chain[1], leg_r_chain[2], leg_l_chain[3],
		]),
		PackedFloat32Array([
			left * foot, left * shin, left * thigh, right * foot, right * shin, right * thigh, p,
		])
	)


## The upper arm's share of a sleeve point. Bent by an angle a, the straight halves of an arm run
## into each other on the inside for d tan(a / 2) either side of the joint, d being the depth
## before it. The share begins there, or at the cuff, which stays with the fist: the inside gives
## way. Behind the joint it begins at the joint: the corner stays whole and moves with the
## forearm, whose bone is the point of an elbow. It ends at one height at every depth, as far up
## as the arm's back would need, or at the shoulder: a sleeve that narrowed its blend towards the
## joint would shear between one cell and the next. What is worn over the arm bends as the arm.
func elbow_weight(y: float, z: float) -> float:
	if deepest_bend <= 0.0:
		return _even_elbow_weight(z)
	var joint := fitted_height(ELBOW.y, REGION_ARM_L)
	var cuff := fitted_height(arm_fist_z_max + 1.0, REGION_ARM_L)
	var spread := tan(deg_to_rad(deepest_bend) / 2.0)
	var from := maxf(cuff, joint - maxf(0.0, ELBOW.x - y) * spread)
	var to := minf(fitted_height(SHOULDER_Z, REGION_ARM_L), joint + ELBOW_BACK * spread)
	return clampf(inverse_lerp(from, to, fitted_height(z, REGION_ARM_L)), 0.0, 1.0)


## The baked body's elbow: v1's blend, bowed from cuff to shoulder.
func _even_elbow_weight(z: float) -> float:
	if not linear_elbow or arm_elbow_blend.y <= arm_elbow_blend.x:
		return _smoothstep(arm_elbow_blend.x, arm_elbow_blend.y, z)
	return clampf(inverse_lerp(arm_elbow_blend.x, arm_elbow_blend.y, z), 0.0, 1.0)


## The bake's rest-lattice stretch: the shoulders rise with the torso, the elbow and wrist share
## the longer arm, the hands and boots keep their size.
func fitted_height(z: float, region: int = REGION_TORSO) -> float:
	var height := z + leg_extension_cells * clampf(inverse_lerp(2.0, 4.0, z), 0.0, 1.0)
	if arm_extension_cells > 0.0 and region in [REGION_ARM_L, REGION_ARM_R]:
		var upper := clampf((11.2 - z) / 3.2, 0.0, 1.0)
		var lower := clampf(8.0 - z, 0.0, 1.0)
		height -= arm_extension_cells * 0.5 * (upper + lower)
	return height


static func _smoothstep(edge0: float, edge1: float, value: float) -> float:
	if edge1 <= edge0:
		return 1.0 if value >= edge1 else 0.0
	var t := clampf((value - edge0) / (edge1 - edge0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


## Merges repeated bones, keeps the four heaviest (ties by name) and normalises them.
static func _pack(bone_index: Dictionary, names: PackedStringArray, given: PackedFloat32Array) -> Array:
	var found: Array[Array] = []  # [weight, name, index]
	for i in names.size():
		if names[i] == "" or given[i] <= WEIGHT_EPSILON:
			continue
		var index: int = bone_index.get(names[i], 0)
		var merged := false
		for entry: Array in found:
			if entry[2] == index:
				entry[0] += given[i]
				if names[i] < entry[1]:
					entry[1] = names[i]
				merged = true
		if not merged:
			found.append([given[i], names[i], index])
	found.sort_custom(func(a: Array, b: Array) -> bool:
		if absf(a[0] - b[0]) > WEIGHT_TIE_EPS:
			return a[0] > b[0]
		return a[1] < b[1])
	var count := mini(4, found.size())
	var total := 0.0
	for i in count:
		total += found[i][0]
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	for i in 4:
		var used := i < count and total > 0.0
		bones.append(found[i][2] if used else 0)
		weights.append(found[i][0] / total if used else (1.0 if i == 0 and count == 0 else 0.0))
	return [bones, weights]


static func _pair(value: Variant) -> Vector2:
	var pair: Array = value
	return Vector2(float(pair[0]), float(pair[1]))


static func _names(value: Variant) -> Array[String]:
	var names: Array[String] = []
	for item: Variant in value:
		names.append(str(item))
	return names
