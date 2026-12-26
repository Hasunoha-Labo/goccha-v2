extends RefCounted
## Exact 3D OBB volume-overlap measurement for predator/prey bites and carries (#265).
##
## Builds tight bone-local boxes directly from each GLB's live mesh vertices (skin bind poses),
## excluding only the open space between a predator's upper and lower teeth, then computes exact
## 15-axis SAT penetration depth [m] against either synthetic prey OBBs or posed prey skeletons,
## plus ground-plane penetration.

const Mouth := preload("res://actor/mouth.gd")


## Extracts bone-local boxes [{bone, name, center, half}] from `node`'s skinned mesh.
## When `mouth` is provided, splits the head box around the mouth cavity so only solid tissue
## outside the space between the jaws (back skull/cheeks behind back_z, upper snout above upper_y,
## lower jaw below lower_y, and every other bone) is tested for forbidden overlap.
static func bone_boxes(node: Node3D, bones: Skeleton3D, mouth: Mouth = null) -> Array[Dictionary]:
	var pts_by_bone := {}
	var mesh: MeshInstance3D = node.find_children("*", "MeshInstance3D", true, false)[0]
	for surface in mesh.mesh.get_surface_count():
		var arrays := mesh.mesh.surface_get_arrays(surface)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var b_arr: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var w_arr: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		for i in points.size():
			var best_k := -1
			var best_w := 0.0
			for k in 4:
				var w := w_arr[4 * i + k]
				if w > best_w:
					best_w = w
					best_k = k
			if best_k < 0 or best_w <= 0.0:
				continue
			var bind := b_arr[4 * i + best_k]
			var bone := mesh.skin.get_bind_bone(bind)
			if bone < 0:
				bone = bones.find_bone(mesh.skin.get_bind_name(bind))
			if bone < 0:
				continue
			var local_pt := mesh.skin.get_bind_pose(bind) * points[i]
			if not pts_by_bone.has(bone):
				pts_by_bone[bone] = [local_pt]
			else:
				(pts_by_bone[bone] as Array).append(local_pt)

	# Rest bounds of mouth.parent (head) so internal Sculpt.tuck plug vertices buried inside the
	# skull on its parent (neck) do not inflate the exterior neck OBB into the mouth cavity.
	var neck_idx := bones.get_bone_parent(mouth.parent_idx) if (mouth != null and mouth.valid()) else -1
	var head_rest_lo := Vector3(INF, INF, INF)
	var head_rest_hi := Vector3(-INF, -INF, -INF)
	var neck_to_head := Transform3D.IDENTITY
	if neck_idx >= 0 and pts_by_bone.has(mouth.parent_idx):
		for p: Vector3 in (pts_by_bone[mouth.parent_idx] as Array):
			head_rest_lo = head_rest_lo.min(p)
			head_rest_hi = head_rest_hi.max(p)
		neck_to_head = bones.get_bone_rest(mouth.parent_idx).affine_inverse()

	var out: Array[Dictionary] = []
	for bone_idx: int in pts_by_bone:
		var pts: Array = pts_by_bone[bone_idx]
		if bone_idx == neck_idx and is_finite(head_rest_lo.x):
			# Split exterior neck into lower throat (below head pivot) and rear nape (behind head
			# pivot, excluding hidden Sculpt.tuck vertices inside the skull) so an L-shaped neck
			# does not span phantom volume across the jaw hinge inside the head.
			var head_y := bones.get_bone_rest(mouth.parent_idx).origin.y
			var lo_th := Vector3(INF, INF, INF)
			var hi_th := Vector3(-INF, -INF, -INF)
			var lo_np := Vector3(INF, INF, INF)
			var hi_np := Vector3(-INF, -INF, -INF)
			for p: Vector3 in pts:
				var ph := neck_to_head * p
				var inside_head := ph.x >= head_rest_lo.x - 1e-4 and ph.x <= head_rest_hi.x + 1e-4 \
					and ph.y >= head_rest_lo.y + 1e-4 and ph.y <= head_rest_hi.y + 1e-4 \
					and ph.z >= head_rest_lo.z - 1e-4 and ph.z <= head_rest_hi.z + 1e-4
				if inside_head:
					continue
				if p.y <= head_y + 1e-4:
					lo_th = lo_th.min(p)
					hi_th = hi_th.max(p)
				if p.y > head_y + 1e-4:
					lo_np = lo_np.min(p)
					hi_np = hi_np.max(p)
			if is_finite(lo_th.x) and (hi_th - lo_th).length_squared() > 1e-8:
				out.append(_box_entry(bone_idx, "%s_throat" % bones.get_bone_name(bone_idx), lo_th, hi_th))
			if is_finite(lo_np.x) and (hi_np - lo_np).length_squared() > 1e-8:
				out.append(_box_entry(bone_idx, "%s_nape" % bones.get_bone_name(bone_idx), lo_np, hi_np))
			continue
		if pts.is_empty():
			continue
		var lo: Vector3 = pts[0]
		var hi: Vector3 = pts[0]
		for p: Vector3 in pts:
			lo = lo.min(p)
			hi = hi.max(p)
		if (hi - lo).length_squared() < 1e-8:
			continue
		var bname := bones.get_bone_name(bone_idx)
		if mouth != null and mouth.valid() and bone_idx == mouth.parent_idx:
			var split_z := mouth.hinge.z + mouth.back_z()
			var split_y := mouth.hinge.y + mouth.upper.y
			# Solid skull/cheeks strictly behind the mouth opening (tight bounds of back vertices).
			var b_lo := Vector3(INF, INF, INF)
			var b_hi := Vector3(-INF, -INF, -INF)
			var t_lo := Vector3(INF, INF, INF)
			var t_hi := Vector3(-INF, -INF, -INF)
			for p: Vector3 in pts:
				if p.z <= split_z + 1e-4:
					b_lo = b_lo.min(p)
					b_hi = b_hi.max(p)
				if p.z >= split_z - 1e-4 and p.y >= split_y - 1e-4:
					t_lo = t_lo.min(p)
					t_hi = t_hi.max(p)
			if is_finite(b_lo.x) and (b_hi - b_lo).length_squared() > 1e-8:
				b_hi.z = minf(b_hi.z, split_z)
				if b_hi.z > b_lo.z + 1e-4:
					out.append(_box_entry(bone_idx, "%s_back" % bname, b_lo, b_hi))
			if is_finite(t_lo.x) and (t_hi - t_lo).length_squared() > 1e-8:
				t_lo.y = maxf(t_lo.y, split_y)
				t_lo.z = maxf(t_lo.z, split_z)
				if t_hi.y > t_lo.y + 1e-4 and t_hi.z > t_lo.z + 1e-4:
					# Split upper mouth zone at its midpoint so tapered snouts and bills keep
					# their true narrow width instead of inflating to the wider brow/cheeks.
					var mid_z := (t_lo.z + t_hi.z) * 0.5
					var br_lo := Vector3(INF, INF, INF)
					var br_hi := Vector3(-INF, -INF, -INF)
					var sn_lo := Vector3(INF, INF, INF)
					var sn_hi := Vector3(-INF, -INF, -INF)
					for p: Vector3 in pts:
						if p.y >= split_y - 1e-4 and p.z >= split_z - 1e-4:
							if p.z <= mid_z + 1e-4:
								br_lo = br_lo.min(p)
								br_hi = br_hi.max(p)
							if p.z >= mid_z - 1e-4:
								sn_lo = sn_lo.min(p)
								sn_hi = sn_hi.max(p)
					if is_finite(br_lo.x):
						br_lo.y = maxf(br_lo.y, split_y)
						br_lo.z = maxf(br_lo.z, split_z)
						br_hi.z = minf(br_hi.z, mid_z)
						if br_hi.y > br_lo.y + 1e-4 and br_hi.z > br_lo.z + 1e-4:
							out.append(_box_entry(bone_idx, "%s_brow" % bname, br_lo, br_hi))
					if is_finite(sn_lo.x):
						sn_lo.y = maxf(sn_lo.y, split_y)
						sn_lo.z = br_hi.z if is_finite(br_hi.z) else mid_z
						if sn_hi.y > sn_lo.y + 1e-4 and sn_hi.z > sn_lo.z + 1e-4:
							out.append(_box_entry(bone_idx, "%s_snout" % bname, sn_lo, sn_hi))
		elif mouth != null and mouth.valid() and bone_idx == mouth.joint_idx:
			var j_hi := Vector3(hi.x, minf(hi.y, mouth.lower.y), hi.z)
			if j_hi.y > lo.y + 1e-4:
				out.append(_box_entry(bone_idx, bname, lo, j_hi))
		else:
			out.append(_box_entry(bone_idx, bname, lo, hi))
	return out


static func _box_entry(bone_idx: int, label: String, lo: Vector3, hi: Vector3) -> Dictionary:
	return {
		"bone": bone_idx,
		"name": label,
		"center": (lo + hi) * 0.5,
		"half": (hi - lo) * 0.5,
	}


## Evaluates live world OBBs [{name, xform, half}] for every local box on `bones`.
static func world_obbs(bones: Skeleton3D, local_boxes: Array[Dictionary]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for box: Dictionary in local_boxes:
		var gp := bones.global_transform * bones.get_bone_global_pose(int(box.bone))
		var basis := gp.basis.orthonormalized()
		var origin := gp * (box.center as Vector3)
		out.append({
			"name": box.name,
			"xform": Transform3D(basis, origin),
			"half": box.half,
		})
	return out


## Builds a single-box OBB array for a synthetic prey volume.
static func synthetic_obb(center: Vector3, axis: Vector3, length_m: float, width_m: float, thickness_m: float, label := "prey") -> Array[Dictionary]:
	var z_ax := axis.normalized()
	var up := Vector3.UP
	if absf(z_ax.dot(up)) > 0.99:
		up = Vector3.RIGHT
	var x_ax := up.cross(z_ax).normalized()
	var y_ax := z_ax.cross(x_ax).normalized()
	return [{
		"name": label,
		"xform": Transform3D(Basis(x_ax, y_ax, z_ax), center),
		"half": Vector3(width_m * 0.5, thickness_m * 0.5, length_m * 0.5),
	}]


## Builds a beveled octagonal-prism prey volume (two crossed boxes matching voxel animal cross-sections).
static func synthetic_beveled_obbs(center: Vector3, axis: Vector3, length_m: float, width_m: float, thickness_m: float, label := "prey") -> Array[Dictionary]:
	var z_ax := axis.normalized()
	var up := Vector3.UP
	if absf(z_ax.dot(up)) > 0.99:
		up = Vector3.RIGHT
	var x_ax := up.cross(z_ax).normalized()
	var y_ax := z_ax.cross(x_ax).normalized()
	var xf := Transform3D(Basis(x_ax, y_ax, z_ax), center)
	return [
		{"name": "%s_wide" % label, "xform": xf, "half": Vector3(width_m * 0.5, thickness_m * 0.34, length_m * 0.5)},
		{"name": "%s_tall" % label, "xform": xf, "half": Vector3(width_m * 0.28, thickness_m * 0.5, length_m * 0.5)},
	]


## Filters predator boxes to strictly outside the jaws (excludes upper snout/brow and lower jaw blade).
static func outside_jaws(pred_obbs: Array[Dictionary]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for obb: Dictionary in pred_obbs:
		var nm: String = str(obb.name)
		if nm != "head_top" and nm != "head_brow" and nm != "head_snout" and nm != "jaw":
			out.append(obb)
	return out


## Filters predator boxes to head/neck/trunk strictly outside the jaws (excludes upper snout/brow,
## lower jaw blade, and running paws that swing underneath during mid-stride approach).
static func head_neck_body_outside_jaws(pred_obbs: Array[Dictionary]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for obb: Dictionary in pred_obbs:
		var nm: String = str(obb.name)
		if nm == "head_top" or nm == "head_brow" or nm == "head_snout" or nm == "jaw":
			continue
		if nm.begins_with("foot_") or nm.begins_with("shin_") or nm.begins_with("thigh_"):
			continue
		out.append(obb)
	return out


## Exact 15-axis SAT minimum penetration depth [m] between two OBBs (0.0 when disjoint).
static func obb_penetration(a: Transform3D, ah: Vector3, b: Transform3D, bh: Vector3) -> float:
	var a_axes := [a.basis.x, a.basis.y, a.basis.z]
	var b_axes := [b.basis.x, b.basis.y, b.basis.z]
	var d := b.origin - a.origin
	var min_pen := INF

	for i in 3:
		var ax: Vector3 = a_axes[i]
		var pen := _axis_overlap(ax, d, a_axes, ah, b_axes, bh)
		if pen <= 0.0:
			return 0.0
		min_pen = minf(min_pen, pen)
	for j in 3:
		var ax: Vector3 = b_axes[j]
		var pen := _axis_overlap(ax, d, a_axes, ah, b_axes, bh)
		if pen <= 0.0:
			return 0.0
		min_pen = minf(min_pen, pen)
	for i in 3:
		for j in 3:
			var cr: Vector3 = (a_axes[i] as Vector3).cross(b_axes[j] as Vector3)
			var len_sq := cr.length_squared()
			if len_sq < 1e-8:
				continue
			var ax := cr / sqrt(len_sq)
			var pen := _axis_overlap(ax, d, a_axes, ah, b_axes, bh)
			if pen <= 0.0:
				return 0.0
			min_pen = minf(min_pen, pen)
	return min_pen if is_finite(min_pen) else 0.0


static func _axis_overlap(axis: Vector3, d: Vector3, a_axes: Array, ah: Vector3, b_axes: Array, bh: Vector3) -> float:
	var ra := absf((a_axes[0] as Vector3).dot(axis)) * ah.x \
		+ absf((a_axes[1] as Vector3).dot(axis)) * ah.y \
		+ absf((a_axes[2] as Vector3).dot(axis)) * ah.z
	var rb := absf((b_axes[0] as Vector3).dot(axis)) * bh.x \
		+ absf((b_axes[1] as Vector3).dot(axis)) * bh.y \
		+ absf((b_axes[2] as Vector3).dot(axis)) * bh.z
	return (ra + rb) - absf(d.dot(axis))


## Worst penetration depth [m] across all (predator_outside_mouth, prey) box pairs.
static func max_overlap(pred_obbs: Array[Dictionary], prey_obbs: Array[Dictionary]) -> Dictionary:
	var best := {"depth": 0.0, "pred": "", "prey": ""}
	for po: Dictionary in pred_obbs:
		for qo: Dictionary in prey_obbs:
			var pen := obb_penetration(po.xform, po.half, qo.xform, qo.half)
			if pen > float(best.depth):
				best = {"depth": pen, "pred": po.name, "prey": qo.name}
	return best


## Worst ground penetration [m] across all 8 corners of every OBB in `obbs` (0.0 when clear).
static func ground_penetration(obbs: Array[Dictionary], ground_y_fn: Callable) -> Dictionary:
	var best := {"depth": 0.0, "prey": ""}
	for obb: Dictionary in obbs:
		var xf: Transform3D = obb.xform
		var h: Vector3 = obb.half
		for sx in [-1.0, 1.0]:
			for sy in [-1.0, 1.0]:
				for sz in [-1.0, 1.0]:
					var corner := xf * Vector3(sx * h.x, sy * h.y, sz * h.z)
					var gy: float = float(ground_y_fn.call(corner))
					var pen := gy - corner.y
					if pen > float(best.depth):
						best = {"depth": pen, "prey": obb.name}
	return best
