extends RefCounted
## Layers on top of the pose a clip seek produced: the crossfade from the
## previous pose, the push-off lean when a run starts, the floor lift during a
## crossfade, model-space rotations (turn lean, look) and the planted-foot
## stabiliser. Ported from v1 src/view/voxel_rig_pose.gd @ ba6af630 without
## the wardrobe layer, which the staged files do not carry.

## Sockets that carry weight; only those the metadata declares are used.
const GROUND_SUPPORT_SOCKETS: Array[String] = ["foot_l", "foot_r"]
## Upper bound of the crossfade floor lift [m]. Deeper sinking is a clip fault.
const GROUND_LIFT_MAX := 0.05

var ground_lift := 0.0

var _rig: Node3D
var _skeleton: Skeleton3D
var _bone_index: Dictionary
## Local pose of each bone before a procedural layer touched it this frame.
var _pre_layer: Dictionary = {}
## {bone, point} of each weight-bearing socket.
var _support: Array[Dictionary] = []


func _init(rig: Node3D, skeleton: Skeleton3D, bone_index: Dictionary, meta: RefCounted) -> void:
	_rig = rig
	_skeleton = skeleton
	_bone_index = bone_index
	for socket_name: String in GROUND_SUPPORT_SOCKETS:
		var sock: Dictionary = meta.vfx_socket(socket_name)
		if bone_index.has(str(sock.get("bone", ""))):
			_support.append({
				"bone": int(bone_index[str(sock.bone)]),
				"point": meta.socket_transform(sock).origin,
			})


## Local pose of every bone before procedural layers (the crossfade origin).
func capture_base_pose() -> Dictionary:
	return _capture(true)


func capture_displayed_pose() -> Dictionary:
	return _capture(false)


func _capture(before_layers: bool) -> Dictionary:
	var count := _skeleton.get_bone_count()
	var positions := PackedVector3Array()
	var rotations: Array[Quaternion] = []
	var scales := PackedVector3Array()
	positions.resize(count)
	scales.resize(count)
	for i in count:
		var local: Array = _pre_layer.get(i, []) if before_layers else []
		if local.is_empty():
			positions[i] = _skeleton.get_bone_pose_position(i)
			rotations.append(_skeleton.get_bone_pose_rotation(i))
			scales[i] = _skeleton.get_bone_pose_scale(i)
		else:
			positions[i] = local[0]
			rotations.append(local[1])
			scales[i] = local[2]
	return {"pos": positions, "rot": rotations, "scale": scales}


func snapshot() -> Dictionary:
	return {"shown": _capture(false), "pre_layer": _pre_layer.duplicate(true)}


func restore(saved: Dictionary) -> void:
	var shown: Dictionary = saved.shown
	var positions: PackedVector3Array = shown.pos
	var rotations: Array[Quaternion] = shown.rot
	var scales: PackedVector3Array = shown.scale
	for i in _skeleton.get_bone_count():
		_skeleton.set_bone_pose_position(i, positions[i])
		_skeleton.set_bone_pose_rotation(i, rotations[i])
		_skeleton.set_bone_pose_scale(i, scales[i])
	_pre_layer = saved.pre_layer


## Crossfades from from_pose by blend_alpha and adds the push-off lean. A
## from_pose with per-bone spin keeps turning for `coasted` seconds first.
## Both poses move meanwhile and may pass half a turn from each other. A bone that is a key of
## from_pose.toward then keeps to the way round that was the shorter one in the first frame shown;
## what it was blended into there is written to that key.
func blend_from(
	from_pose: Dictionary,
	blend_alpha: float,
	drive_bone: String = "",
	pushoff_progress: float = 0.0,
	pitch_deg: float = 11.0,
	grounded: bool = true,
	coasted: float = 0.0
) -> void:
	ground_lift = 0.0
	var clamped := clampf(blend_alpha, 0.0, 1.0)
	var blending := false
	if not from_pose.is_empty() and clamped < 0.999:
		var from_pos: PackedVector3Array = from_pose.get("pos", PackedVector3Array())
		var from_rot: Array = from_pose.get("rot", [])
		var from_scl: PackedVector3Array = from_pose.get("scale", PackedVector3Array())
		var count := _skeleton.get_bone_count()
		if from_pos.size() == count and from_rot.size() == count and from_scl.size() == count:
			blending = true
			var live: Array = from_pose.get("live_bones", [])
			var spins: PackedVector3Array = from_pose.get("spin", PackedVector3Array())
			var turning := coasted > 0.0 and spins.size() == count
			var toward: Dictionary = from_pose.get("toward", {})
			for i in count:
				if not live.is_empty() and live.has(str(_skeleton.get_bone_name(i))):
					continue
				var to_pos := _skeleton.get_bone_pose_position(i)
				var to_rot := _skeleton.get_bone_pose_rotation(i)
				var to_scl := _skeleton.get_bone_pose_scale(i)
				_skeleton.set_bone_pose_position(i, from_pos[i].lerp(to_pos, clamped))
				var start_rotation: Quaternion = from_rot[i]
				if turning:
					start_rotation = turned(spins[i], coasted) * start_rotation
				if toward.has(i):
					# A quaternion and its negative are one rotation, and the way to each is the other way round.
					if (start_rotation if toward[i] == null else toward[i]).dot(to_rot) < 0.0:
						to_rot = -to_rot
					if toward[i] == null:
						toward[i] = to_rot
				_skeleton.set_bone_pose_rotation(i, start_rotation.slerpni(to_rot, clamped) if toward.has(i) and start_rotation.dot(to_rot) < 0.0
					else start_rotation.slerp(to_rot, clamped))
				_skeleton.set_bone_pose_scale(i, from_scl[i].lerp(to_scl, clamped))
	var p := clampf(pushoff_progress, 0.0, 1.0)
	if drive_bone != "" and _bone_index.has(drive_bone) and p > 0.001 and p < 0.999:
		# A fast lean in the first half that settles into the run in the second.
		var pulse := sin(PI * pow(p, 0.65))
		var idx := int(_bone_index[drive_bone])
		var cur_rot := _skeleton.get_bone_pose_rotation(idx)
		var lean := Quaternion(Vector3.RIGHT, deg_to_rad(pitch_deg * pulse))
		_skeleton.set_bone_pose_rotation(idx, (cur_rot * lean).normalized())
	if blending and grounded:
		ground_lift = _lift_onto_floor()


## Seconds the previous pose has advanced after `elapsed` of a crossfade whose
## speed falls from 1 to 0 quadratically over `duration`.
static func coast(elapsed: float, duration: float) -> float:
	if duration <= 0.0:
		return 0.0
	var rest := 1.0 - clampf(elapsed / duration, 0.0, 1.0)
	return duration / 3.0 * (1.0 - rest * rest * rest)


## Angular velocity (axis * angle / s, applied on the left) from `from` to `to`.
static func spin(from: Quaternion, to: Quaternion, dt: float) -> Vector3:
	var turn := (to * from.inverse()).normalized()
	if turn.w < 0.0:
		turn = -turn
	var angle := turn.get_angle()
	return turn.get_axis() * angle / dt if angle > 0.00001 and dt > 0.0 else Vector3.ZERO


static func turned(rate: Vector3, seconds: float) -> Quaternion:
	var turn := rate * seconds
	var angle := turn.length()
	if angle <= 0.00001:
		return Quaternion.IDENTITY
	return Quaternion(turn / angle, angle)


## Cache key identifying the meshes currently bound to `skeleton`.
static func mesh_key(skeleton: Skeleton3D) -> Array:
	var out := []
	for node: MeshInstance3D in skeleton.find_children("*", "MeshInstance3D", false, false):
		out.append(node.mesh.get_instance_id() if node.mesh != null else 0)
	return out


## Height of the lowest weight-bearing socket in rig space (INF without any).
func lowest_support_height() -> float:
	var lowest := INF
	var skel_xf := transform_under(_skeleton, _rig)
	for entry: Dictionary in _support:
		var bone_xf := _skeleton.get_bone_global_pose(int(entry.bone))
		var point: Vector3 = entry.point
		lowest = minf(lowest, (skel_xf * (bone_xf * point)).y)
	return lowest


func _lift_onto_floor() -> float:
	var lowest := lowest_support_height()
	if lowest >= 0.0:
		return 0.0
	var lift := clampf(-lowest, 0.0, GROUND_LIFT_MAX)
	var up_in_skel := transform_under(_skeleton, _rig).basis.inverse() * (Vector3.UP * lift)
	for idx in _skeleton.get_parentless_bones():
		_skeleton.set_bone_pose_position(idx, _skeleton.get_bone_pose_position(idx) + up_in_skel)
	return lift


## Adds rig-space rotations to bones. preserve_bones keep their global pose.
func rotate_model_space(rotations: Dictionary, preserve_bones: PackedStringArray) -> void:
	if rotations.is_empty():
		return
	var skel_basis := transform_under(_skeleton, _rig).basis.orthonormalized()
	var to_skel := skel_basis.inverse()
	var saved: Dictionary = {}
	for bone_name: String in preserve_bones:
		if _bone_index.has(bone_name):
			var keep_idx := int(_bone_index[bone_name])
			saved[keep_idx] = _skeleton.get_bone_global_pose(keep_idx)
			remember_pre_layer(keep_idx)
	for bone_name: String in rotations:
		if not _bone_index.has(bone_name):
			continue
		var idx := int(_bone_index[bone_name])
		remember_pre_layer(idx)
		var rotation: Quaternion = rotations[bone_name]
		var q_skel := Quaternion(to_skel * Basis(rotation) * skel_basis)
		var parent := _skeleton.get_bone_parent(idx)
		var pq := Quaternion.IDENTITY
		if parent >= 0:
			pq = _skeleton.get_bone_global_pose(parent).basis.get_rotation_quaternion()
		var local_q := pq.inverse() * q_skel * pq
		_skeleton.set_bone_pose_rotation(idx, (local_q * _skeleton.get_bone_pose_rotation(idx)).normalized())
	for keep_idx: int in saved:
		var parent := _skeleton.get_bone_parent(keep_idx)
		var parent_global := _skeleton.get_bone_global_pose(parent) if parent >= 0 else Transform3D.IDENTITY
		var global_pose: Transform3D = saved[keep_idx]
		var local := parent_global.affine_inverse() * global_pose
		_skeleton.set_bone_pose_position(keep_idx, local.origin)
		_skeleton.set_bone_pose_rotation(keep_idx, local.basis.get_rotation_quaternion())
		_skeleton.set_bone_pose_scale(keep_idx, local.basis.get_scale())


## While a sole is on the floor, keeps the pelvis sway out of the foot: turns
## the whole leg at the hip and counter-turns the ankle.
func stabilize_support() -> void:
	for entry: Dictionary in _support:
		var foot: int = entry.bone
		var side := str(_skeleton.get_bone_name(foot)).trim_prefix("foot_")
		if side not in ["l", "r"] or not _bone_index.has("leg_" + side):
			continue
		var thigh: int = _bone_index["leg_" + side]
		var ankle := _skeleton.get_bone_global_pose(foot)
		var rest := _skeleton.get_bone_global_rest(foot)
		var offset: Vector3 = entry.point
		var sole := ankle * offset
		var weight := 1.0 - smoothstep(0.006, 0.021, sole.y)
		if weight <= 0.0:
			continue
		var hip := _skeleton.get_bone_global_pose(thigh)
		var span := Vector2(ankle.origin.x - hip.origin.x, hip.origin.y - ankle.origin.y)
		if span.length_squared() < 1e-8:
			continue
		var flat := ankle.basis * rest.basis.inverse()
		var yaw := atan2(flat.z.x, flat.z.z)
		ankle.basis = Basis(Vector3.UP, -yaw * weight) * ankle.basis
		var roll := atan2(flat.x.y, flat.y.y)
		ankle.basis = Basis(Vector3.BACK, -roll * weight * 0.38) * ankle.basis
		var lane := (rest * offset).x - (ankle.basis * offset).x
		var angle := asin(clampf((lane - hip.origin.x) / span.length(), -1.0, 1.0))
		var turn := Basis(Vector3.BACK, weight * (angle - atan2(span.x, span.y)))
		hip.basis = turn * hip.basis
		_skeleton.set_bone_global_pose(thigh, hip)
		ankle.origin = hip.origin + turn * (ankle.origin - hip.origin)
		_skeleton.set_bone_global_pose(foot, ankle)


## Back to rest before each seek; bones without a track in the clip must not
## keep the previous clip's or layer's pose.
func reset() -> void:
	_skeleton.reset_bone_poses()
	_pre_layer.clear()


func remember_pre_layer(idx: int) -> void:
	if not _pre_layer.has(idx):
		_pre_layer[idx] = [
			_skeleton.get_bone_pose_position(idx),
			_skeleton.get_bone_pose_rotation(idx),
			_skeleton.get_bone_pose_scale(idx),
		]


## Takes the pose shown for one without layers: what comes after it blends from it as it is.
func take_as_shown() -> void:
	_pre_layer.clear()


## Rotation before this frame's layers, so re-layering a frozen frame does not
## accumulate.
func base_rotation(idx: int) -> Quaternion:
	var saved: Array = _pre_layer.get(idx, [])
	return saved[1] if not saved.is_empty() else _skeleton.get_bone_pose_rotation(idx)


## Transform of node relative to ancestor (the product of the nodes between). One that is top
## level is where its own transform says, whatever it hangs from.
static func transform_under(node: Node, ancestor: Node) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node = node
	while cur != null and cur != ancestor:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
			if (cur as Node3D).top_level:
				break
		cur = cur.get_parent()
	return xf
