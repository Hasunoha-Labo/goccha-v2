extends RefCounted
## One physical rule for every felled body on its final resting frame, read from its drawn
## geometry, skeleton hierarchy and definition alone — never from a creature's name:
##
## 0. Bodies whose definition declares a non-grounded death (elevation_mode != "ground") or
##    whose visible geometry has dissipated/burst are only held to the sinking limit.
## 1. No visible non-cosmetic vertex sinks deeper than SUNK (12 mm, creature_rows_test CONTACT).
## 2. The trunk (carrier / root and centerline spine hubs carrying bilateral multi-bone chains)
##    touches the ground within TRUNK_GROUND (25 mm), or rests directly on a flat grounded part
##    beneath its XZ footprint (gap <= SUPPORT_GAP, trunk_min <= CARRIED_MAX_Y = 60 mm).
## 3. The volume-weighted centre of mass lies inside the 2D convex hull of ground-touching
##    vertices (y <= CONTACT_BAND = 20 mm): com_margin >= 0.0 m.
## 4. Every chain from the trunk to a leaf ends on the ground (min_y <= CHAIN_GROUND = 30 mm),
##    lies along a part carried at both ends, rests on a supported part of the body
##    (gap <= REST_ON_GAP = 35 mm with support beneath),
##    or hangs downward from its supported pivot (extent <= SHORT_FREE = 105 mm, or CoM and tip
##    do not rise above the pivot and angle from straight down <= 45 deg when horizontal reach
##    exceeds HANG_HORIZ = 50 mm).
## 5. No limp part braces: one that stands on the ground with its joint held up at PROP_HIGH or more
##    hangs from that joint (up to PROP_FROM degrees off straight down), lies (PROP_TO degrees or
##    more) or leans on another part than its own parent (gap <= REST_ON_GAP). Rule 4 lets any part
##    through that touches the ground, also one that props its joint up like a strut. Joints lower than
##    PROP_HIGH are not looked at, nor is what holds up the joint of a part that hangs: the drawn-up
##    legs of a dead spider stand so.

const Probe := preload("res://actor/tests/body_probe.gd")
const FallShape := preload("res://actor/fall_shape.gd")

const SUNK := 0.012
const CONTACT_BAND := 0.020
const TRUNK_GROUND := 0.025
const SUPPORT_GAP := 0.015
const CARRIED_MAX_Y := 0.060
const COM_MIN_MARGIN := 0.0
const CHAIN_GROUND := 0.030
const REST_ON_GAP := 0.035
## A single claw of three cells: stiff, and too short to sag.
const SHORT_FREE := 0.105
const HANG_UP_TOL := 0.015
const TIP_UP_TOL := 0.030
const HANG_HORIZ := 0.050
## Twice what is too short to sag.
const PROP_HIGH := 0.210
const PROP_FROM := 35.0
const PROP_TO := 55.0
## Nearer to the joint than this share of the part, whatever holds the joint would count as leaned on.
const PROP_NEAR := 0.3


## Measures one posed creature over `ground_y` and returns:
##   {ok, grounded, min_y, trunk_min, carried_by, com_margin, faults, floating, trunk}
static func measure(body: Node3D, ground_y := 0.0) -> Dictionary:
	var skel: Skeleton3D = body.skeleton
	var to_world := skel.global_transform
	var grounded := true
	if body._row.fall == "clip" and not body._row.death.is_empty() and not body.meta.is_grounded(body._row.death):
		grounded = false
	var geometry := _collect_geometry(skel, ground_y)
	var tris_by_bone: Dictionary = geometry.tris
	var pts_by_bone: Dictionary = geometry.pts
	var stats := {}
	var all_pts := PackedVector3Array()
	var total_mass := 0.0
	var com := Vector3.ZERO
	for i in skel.get_bone_count():
		var bname := skel.get_bone_name(i)
		if FallShape._is_cosmetic(bname) or not tris_by_bone.has(bname):
			continue
		var gpose := to_world * skel.get_bone_global_pose(i)
		var sc := gpose.basis.get_scale()
		if minf(sc.x, minf(sc.y, sc.z)) < 0.01:
			continue
		var orig := gpose.origin - Vector3(0.0, ground_y, 0.0)
		var bstat := _bone_stats(i, orig, tris_by_bone[bname], pts_by_bone[bname])
		stats[bname] = bstat
		total_mass += bstat.mass
		com += (bstat.com as Vector3) * float(bstat.mass)
		all_pts.append_array(bstat.pts)
	if total_mass <= 0.0 or all_pts.is_empty():
		return {"ok": true, "grounded": grounded, "min_y": 0.0, "trunk_min": 0.0, "carried_by": "",
			"com_margin": 0.0, "faults": [] as Array[String], "floating": [] as Array[String], "trunk": [] as Array[String]}
	com /= total_mass
	var min_y := INF
	var touch := PackedVector2Array()
	for p in all_pts:
		min_y = minf(min_y, p.y)
		if p.y <= CONTACT_BAND:
			touch.append(Vector2(p.x, p.z))
	var faults: Array[String] = []
	if min_y < -SUNK:
		faults.append("sinks %.4f m (limit %.3f m)" % [-min_y, SUNK])
	if not grounded:
		return {"ok": faults.is_empty(), "grounded": false, "min_y": min_y, "trunk_min": min_y, "carried_by": "",
			"com_margin": 0.0, "faults": faults, "floating": [] as Array[String], "trunk": [] as Array[String]}
	var trunk := _trunk_bones(skel, body._row, stats)
	var trunk_min := INF
	var trunk_xz := PackedVector2Array()
	var trunk_pts := PackedVector3Array()
	for bname: String in trunk:
		trunk_min = minf(trunk_min, stats[bname].min_y)
		trunk_pts.append_array(stats[bname].pts)
		for p: Vector3 in stats[bname].pts:
			trunk_xz.append(Vector2(p.x, p.z))
	var carried_by := ""
	if trunk_min > TRUNK_GROUND:
		carried_by = _flat_carrier(stats, trunk, trunk_min, trunk_pts, _convex_hull_2d(trunk_xz))
		if carried_by == "":
			faults.append("trunk %.4f m off ground (limit %.3f m)" % [trunk_min, TRUNK_GROUND])
	var com_margin := _hull_margin(Vector2(com.x, com.z), _convex_hull_2d(touch))
	if com_margin < COM_MIN_MARGIN:
		faults.append("CoM %.4f m outside support hull" % -com_margin)
	var floating := _floating_chains(skel, stats, trunk)
	for msg in floating:
		faults.append(msg)
	faults.append_array(_braces(skel, stats, tris_by_bone, trunk))
	return {
		"ok": faults.is_empty(),
		"grounded": true,
		"min_y": min_y,
		"trunk_min": trunk_min,
		"carried_by": carried_by,
		"com_margin": com_margin,
		"faults": faults,
		"floating": floating,
		"trunk": trunk.keys(),
	}


static func _collect_geometry(skel: Skeleton3D, ground_y: float) -> Dictionary:
	var verts := Probe.posed(skel)
	var tris_by_bone := {}
	var pts_by_bone := {}
	var base := 0
	var shift := Vector3(0.0, ground_y, 0.0)
	for mesh_instance: MeshInstance3D in Probe._drawn(skel):
		for surface in mesh_instance.mesh.get_surface_count():
			var arrays := mesh_instance.mesh.surface_get_arrays(surface)
			var count := (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
			var order: PackedInt32Array = PackedInt32Array(range(count)) if arrays[Mesh.ARRAY_INDEX] == null else arrays[Mesh.ARRAY_INDEX]
			for i in range(0, order.size(), 3):
				var v0: Dictionary = verts[base + order[i]]
				var v1: Dictionary = verts[base + order[i + 1]]
				var v2: Dictionary = verts[base + order[i + 2]]
				var bname: String = v0.bone
				var p0: Vector3 = (v0.point as Vector3) - shift
				var p1: Vector3 = (v1.point as Vector3) - shift
				var p2: Vector3 = (v2.point as Vector3) - shift
				var arr: Array = tris_by_bone.get_or_add(bname, [])
				arr.append(p0); arr.append(p1); arr.append(p2)
				var pa: PackedVector3Array = pts_by_bone.get(bname, PackedVector3Array())
				pa.append(p0); pa.append(p1); pa.append(p2)
				pts_by_bone[bname] = pa
			base += count
	for attach: BoneAttachment3D in skel.find_children("*", "BoneAttachment3D", false, false):
		var bname := attach.bone_name
		for mesh_instance: MeshInstance3D in attach.find_children("*", "MeshInstance3D", true, false):
			if not mesh_instance.visible or mesh_instance.mesh == null:
				continue
			var xf := mesh_instance.global_transform
			for surface in mesh_instance.mesh.get_surface_count():
				var arrays := mesh_instance.mesh.surface_get_arrays(surface)
				var pos: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
				var order: PackedInt32Array = PackedInt32Array(range(pos.size())) if arrays[Mesh.ARRAY_INDEX] == null else arrays[Mesh.ARRAY_INDEX]
				var arr: Array = tris_by_bone.get_or_add(bname, [])
				var pa: PackedVector3Array = pts_by_bone.get(bname, PackedVector3Array())
				for i in range(0, order.size(), 3):
					var p0 := xf * pos[order[i]] - shift
					var p1 := xf * pos[order[i + 1]] - shift
					var p2 := xf * pos[order[i + 2]] - shift
					arr.append(p0); arr.append(p1); arr.append(p2)
					pa.append(p0); pa.append(p1); pa.append(p2)
				pts_by_bone[bname] = pa
	# Deduplicate vertex clouds per bone for fast proximity and hull queries.
	for bname: String in pts_by_bone:
		var seen := {}
		var uniq := PackedVector3Array()
		for p: Vector3 in pts_by_bone[bname]:
			var key := p.snappedf(0.0005)
			if not seen.has(key):
				seen[key] = true
				uniq.append(p)
		pts_by_bone[bname] = uniq
	return {"tris": tris_by_bone, "pts": pts_by_bone}


static func _bone_stats(idx: int, orig: Vector3, tris: Array, pts: PackedVector3Array) -> Dictionary:
	var vol := 0.0
	var csum := Vector3.ZERO
	var area_sum := 0.0
	var asum := Vector3.ZERO
	for k in range(0, tris.size(), 3):
		var a: Vector3 = tris[k]
		var b: Vector3 = tris[k + 1]
		var c: Vector3 = tris[k + 2]
		var da := a - orig
		var db := b - orig
		var dc := c - orig
		var v := da.dot(db.cross(dc)) / 6.0
		vol += v
		csum += (da + db + dc) * (0.25 * v)
		var ar := (b - a).cross(c - a).length() * 0.5
		area_sum += ar
		asum += (a + b + c) * (ar / 3.0)
	var mass := absf(vol)
	var bcom := orig + csum / vol if mass > 1e-8 else (asum / area_sum if area_sum > 1e-8 else orig)
	if mass <= 1e-8:
		mass = maxf(area_sum * 0.01, 1e-6)
	var min_y := INF
	var max_y := -INF
	var aabb := AABB(pts[0], Vector3.ZERO)
	var max_d := 0.0
	for p in pts:
		min_y = minf(min_y, p.y)
		max_y = maxf(max_y, p.y)
		aabb = aabb.expand(p)
		max_d = maxf(max_d, p.distance_to(orig))
	var distal := PackedVector3Array()
	var cut := max_d * 0.5
	for p in pts:
		if p.distance_to(orig) >= cut - 0.001:
			distal.append(p)
	return {"idx": idx, "orig": orig, "com": bcom, "mass": mass, "min_y": min_y, "max_y": max_y,
		"pts": pts, "distal": distal, "extent": max_d, "aabb": aabb}


static func _geo_depth(skel: Skeleton3D, idx: int, stats: Dictionary) -> int:
	var best := 0
	for c in skel.get_bone_children(idx):
		best = maxi(best, _geo_depth(skel, c, stats))
	return best + (1 if stats.has(skel.get_bone_name(idx)) else 0)


static func _trunk_bones(skel: Skeleton3D, row: Dictionary, stats: Dictionary) -> Dictionary:
	var trunk := {}
	var carrier_name: String = row.weight.get("carrier", "")
	var carrier_idx := skel.find_bone(carrier_name) if carrier_name != "" else -1
	if carrier_idx >= 0 and stats.has(skel.get_bone_name(carrier_idx)):
		trunk[skel.get_bone_name(carrier_idx)] = true
	else:
		for bname: String in stats:
			var p := skel.get_bone_parent(stats[bname].idx)
			var has_geo_par := false
			while p >= 0:
				if stats.has(skel.get_bone_name(p)):
					has_geo_par = true
					break
				p = skel.get_bone_parent(p)
			if not has_geo_par:
				trunk[bname] = true
	# Centerline bones (in skeleton rest space, pose-independent) carrying bilateral limb chains (depth >= 2).
	for bname: String in stats:
		var idx: int = stats[bname].idx
		var rx := skel.get_bone_global_rest(idx).origin.x
		if absf(rx) > 0.04:
			continue
		var has_pos := false
		var has_neg := false
		for c in skel.get_bone_children(idx):
			if _geo_depth(skel, c, stats) < 2:
				continue
			var cx := skel.get_bone_global_rest(c).origin.x
			if cx > 0.03:
				has_pos = true
			elif cx < -0.03:
				has_neg = true
		if has_pos and has_neg:
			var cur := idx
			while cur >= 0:
				var cn := skel.get_bone_name(cur)
				if stats.has(cn):
					trunk[cn] = true
				if cur == carrier_idx:
					break
				cur = skel.get_bone_parent(cur)
	return trunk


## Checks whether a flat grounded part directly beneath the trunk's XZ footprint supports it.
static func _flat_carrier(stats: Dictionary, trunk: Dictionary, trunk_min: float,
		trunk_pts: PackedVector3Array, trunk_hull: PackedVector2Array) -> String:
	if trunk_min > CARRIED_MAX_Y:
		return ""
	for bname: String in stats:
		if trunk.has(bname):
			continue
		var s: Dictionary = stats[bname]
		if s.min_y > CONTACT_BAND:
			continue
		var under_trunk := false
		for p: Vector3 in s.pts:
			if p.y <= CONTACT_BAND and _hull_margin(Vector2(p.x, p.z), trunk_hull) >= -0.015:
				under_trunk = true
				break
		if not under_trunk:
			continue
		if _surface_dist(s.pts, trunk_pts, SUPPORT_GAP) <= SUPPORT_GAP:
			return bname
	return ""


static func _geo_parent(skel: Skeleton3D, idx: int, stats: Dictionary) -> String:
	var p := skel.get_bone_parent(idx)
	while p >= 0:
		var pn := skel.get_bone_name(p)
		if stats.has(pn):
			return pn
		p = skel.get_bone_parent(p)
	return ""


static func _is_descendant(skel: Skeleton3D, candidate: int, ancestor: int) -> bool:
	var p := skel.get_bone_parent(candidate)
	while p >= 0:
		if p == ancestor:
			return true
		p = skel.get_bone_parent(p)
	return false


static func _floating_chains(skel: Skeleton3D, stats: Dictionary, trunk: Dictionary) -> Array[String]:
	var gpar := {}
	var gkids := {}
	for bname: String in stats:
		gkids[bname] = [] as Array[String]
	for bname: String in stats:
		var p := _geo_parent(skel, stats[bname].idx, stats)
		gpar[bname] = p
		if p != "":
			(gkids[p] as Array[String]).append(bname)
	# Fixed point of supported bones: trunk, grounded bones, bones whose distal half rests atop a supported
	# bone beneath it, and every bone between the trunk and such a bone, for it is carried at both ends.
	var supported := {}
	for bname: String in trunk:
		supported[bname] = true
	for bname: String in stats:
		if stats[bname].min_y <= CHAIN_GROUND:
			_support_up_to_trunk(bname, gpar, trunk, supported)
	var changed := true
	while changed:
		changed = false
		for bname: String in stats:
			if supported.has(bname):
				continue
			if _rests_on_supported(skel, bname, gpar[bname], stats, supported):
				_support_up_to_trunk(bname, gpar, trunk, supported)
				changed = true
	# Check every chain from trunk to a non-trunk leaf geometric bone.
	var reported := {}
	var faults: Array[String] = []
	for leaf: String in stats:
		if trunk.has(leaf) or not (gkids[leaf] as Array[String]).is_empty():
			continue
		var chain: Array[String] = []
		var cur := leaf
		while cur != "" and not trunk.has(cur):
			chain.append(cur)
			cur = gpar[cur]
		chain.reverse()
		var last_sup := -1
		for i in chain.size():
			if supported.has(chain[i]):
				last_sup = i
		if last_sup == chain.size() - 1:
			continue
		var free_start := last_sup + 1
		var key := chain[free_start] + ".." + leaf
		if reported.has(key):
			continue
		var pivot: Vector3 = stats[chain[free_start]].orig
		var mass := 0.0
		var c := Vector3.ZERO
		var far_d := 0.0
		var far_pt := pivot
		var max_y := -INF
		var min_y := INF
		for i in range(free_start, chain.size()):
			var s: Dictionary = stats[chain[i]]
			mass += s.mass
			c += (s.com as Vector3) * float(s.mass)
			min_y = minf(min_y, s.min_y)
			max_y = maxf(max_y, s.max_y)
			for p: Vector3 in s.pts:
				var d := p.distance_to(pivot)
				if d > far_d:
					far_d = d
					far_pt = p
		c /= mass
		if far_d <= SHORT_FREE:
			continue
		var horiz_c := Vector2(c.x - pivot.x, c.z - pivot.z).length()
		var drop_c := pivot.y - c.y
		var rises := c.y > pivot.y + HANG_UP_TOL or far_pt.y > pivot.y + TIP_UP_TOL
		var cantilevered := horiz_c > HANG_HORIZ and drop_c < horiz_c
		if rises or cantilevered:
			reported[key] = true
			var why := "rises above pivot (com_y=%.3f tip_y=%.3f pivot_y=%.3f)" % [c.y, far_pt.y, pivot.y] if rises \
				else "cantilevered (horiz=%.3f drop=%.3f)" % [horiz_c, drop_c]
			faults.append("chain %s afloat (min_y=%.3f max_y=%.3f): %s" % [key, min_y, max_y, why])
	return faults


static func _braces(skel: Skeleton3D, stats: Dictionary, tris: Dictionary, trunk: Dictionary) -> Array[String]:
	var faults: Array[String] = []
	for bname: String in stats:
		var s: Dictionary = stats[bname]
		var joint: Vector3 = s.orig
		if trunk.has(bname) or s.min_y > CHAIN_GROUND or joint.y < PROP_HIGH:
			continue
		var foot := joint
		for p: Vector3 in s.pts:
			if p.y <= CHAIN_GROUND and p.distance_squared_to(joint) > foot.distance_squared_to(joint):
				foot = p
		var off := rad_to_deg((foot - joint).angle_to(Vector3.DOWN))
		if off > PROP_FROM and off < PROP_TO and not _leans(skel, bname, stats, tris):
			faults.append("%s braces its joint %.3f m up, %.0f deg off straight down" % [bname, joint.y, off])
	return faults


## Whether a part has another beside it, away from its own joint. Measured to the faces: a wall is one large one.
static func _leans(skel: Skeleton3D, bname: String, stats: Dictionary, tris: Dictionary) -> bool:
	var s: Dictionary = stats[bname]
	var parent := _geo_parent(skel, s.idx, stats)
	var reach := (s.aabb as AABB).grow(REST_ON_GAP)
	for other: String in stats:
		if other == bname or other == parent or _is_descendant(skel, stats[other].idx, s.idx) or not reach.intersects(stats[other].aabb):
			continue
		var faces: Array = tris[other]
		for p: Vector3 in s.pts:
			if p.y <= CHAIN_GROUND or p.distance_to(s.orig) < float(s.extent) * PROP_NEAR:
				continue
			for k in range(0, faces.size(), 3):
				if _face_dist(p, faces[k], faces[k + 1], faces[k + 2]) <= REST_ON_GAP:
					return true
	return false


static func _face_dist(p: Vector3, a: Vector3, b: Vector3, c: Vector3) -> float:
	var normal := (b - a).cross(c - a).normalized()
	var q := p - normal * normal.dot(p - a)
	if (b - a).cross(q - a).dot(normal) >= 0.0 and (c - b).cross(q - b).dot(normal) >= 0.0 and (a - c).cross(q - c).dot(normal) >= 0.0:
		return p.distance_to(q)
	return minf(p.distance_to(Geometry3D.get_closest_point_to_segment(p, a, b)), minf(
		p.distance_to(Geometry3D.get_closest_point_to_segment(p, b, c)), p.distance_to(Geometry3D.get_closest_point_to_segment(p, c, a))))


static func _support_up_to_trunk(bname: String, gpar: Dictionary, trunk: Dictionary, supported: Dictionary) -> void:
	while bname != "" and not trunk.has(bname):
		supported[bname] = true
		bname = gpar[bname]


## Whether `bname`'s distal half (beyond half its extent from its joint, so joint contact alone never
## counts) rests on a supported bone `u` from above.
static func _rests_on_supported(skel: Skeleton3D, bname: String, _parent_name: String,
		stats: Dictionary, supported: Dictionary) -> bool:
	var bs: Dictionary = stats[bname]
	var bidx: int = bs.idx
	var distal: PackedVector3Array = bs.distal
	if distal.is_empty():
		return false
	var baabb: AABB = (bs.aabb as AABB).grow(REST_ON_GAP)
	var limit2 := REST_ON_GAP * REST_ON_GAP
	for uname: String in supported:
		var us: Dictionary = stats[uname]
		if _is_descendant(skel, us.idx, bidx):
			continue
		if not baabb.intersects(us.aabb):
			continue
		for p in distal:
			for q: Vector3 in us.pts:
				if q.y <= p.y + 0.015 and p.distance_squared_to(q) <= limit2:
					return true
	return false


static func _surface_dist(a: PackedVector3Array, b: PackedVector3Array, limit: float) -> float:
	var best2 := (limit + 0.001) * (limit + 0.001)
	for p in a:
		for q in b:
			var d2 := p.distance_squared_to(q)
			if d2 < best2:
				best2 = d2
				if best2 <= limit * limit:
					return sqrt(best2)
	return sqrt(best2)


static func _convex_hull_2d(pts: PackedVector2Array) -> PackedVector2Array:
	if pts.size() <= 2:
		return pts
	return Geometry2D.convex_hull(pts)


static func _hull_margin(pt: Vector2, hull: PackedVector2Array) -> float:
	if hull.is_empty():
		return -999.0
	if hull.size() == 1:
		return -pt.distance_to(hull[0])
	if hull.size() == 2:
		var seg := hull[1] - hull[0]
		var l2 := seg.length_squared()
		var t := 0.0 if l2 < 1e-12 else clampf((pt - hull[0]).dot(seg) / l2, 0.0, 1.0)
		return -pt.distance_to(hull[0] + seg * t)
	var n := hull.size()
	if n > 2 and hull[0].is_equal_approx(hull[n - 1]):
		n -= 1
	var area := 0.0
	for i in n:
		var a := hull[i]
		var b := hull[(i + 1) % n]
		area += a.x * b.y - b.x * a.y
	var sign_w := 1.0 if area >= 0.0 else -1.0
	var inside := true
	var min_in := INF
	var min_out := INF
	for i in n:
		var a := hull[i]
		var b := hull[(i + 1) % n]
		var e := b - a
		var el := e.length()
		if el < 1e-12:
			continue
		var sd := sign_w * (-e.y * (pt.x - a.x) + e.x * (pt.y - a.y)) / el
		if sd < 0.0:
			inside = false
		min_in = minf(min_in, sd)
		var t := clampf((pt - a).dot(e) / (el * el), 0.0, 1.0)
		min_out = minf(min_out, pt.distance_to(a + e * t))
	return min_in if inside else -min_out
