extends SceneTree
## Checks every legged body in creature_bodies.gd across generated headings, speeds and frame rates:
## whenever a foot bears weight (idle, notice, move in stance, settled recover), its lowest downward
## face lies flat against the floor over its whole area, not propped on one edge or corner (#423).
##
## Both limits are shares of each body's own foot voxel edge `v` (measured directly from its foot
## meshes in rest space), using the same rule for every body:
## - STAND_SHARE  (0.25 * v): when a foot stands flat (idle, notice, settled recover, or mid-stance),
##   a gap below a quarter of its voxel edge disappears into the stepped outline and contact shadow.
## - STANCE_SHARE (0.50 * v): while a many-legged body's leg sweeps through its whole stance without
##   heel-toe roll, keeping the tip within half its voxel edge avoids visibly perching on one corner.
##
## Known pre-existing faults in main are listed in KNOWN_MAIN_FAULTS (same shrinking-list guard as
## creature_rest_test.gd): each must fail, and repairing a body forces removing its entry here.

const Creature := preload("res://actor/creature_figure.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const EnemyRecord := preload("res://actor/tests/enemy_record.gd")

const TPS := 64.0
const TICK := 1.0 / TPS
const SEED := 42321
## A foot whose lowest vertex is within this of the floor is bearing weight (not lifted in swing/tap) [m].
const BEARING := 0.0025
const WALK_CONTACT := 0.004
## Allowed height of the highest corner of a bearing foot's lowest downward face, as shares of the
## body's own foot voxel edge.
const STAND_SHARE := 0.25
const STANCE_SHARE := 0.50
## A face counts as downward-facing if its world normal points at least this far below horizontal (~70 deg).
const DOWN_DOT := -0.35
## Vertices within this of a foot's lowest vertex belong to the touching edge/face [m].
const LOW_BAND := 0.003

const KNOWN_MAIN_FAULTS := {
	"reef_crab:move_stance": true,
}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var seen_known := {}
	var failures: Array[String] = []
	var bodies_checked := 0
	for kind: String in Bodies.ROWS:
		var row := Bodies.row(kind)
		var probe: Node3D = Creature.new(kind, 1)
		root.add_child(probe)
		var fbones := _foot_bones(probe)
		if fbones.is_empty():
			probe.free()
			continue
		bodies_checked += 1
		var scale_f := float(row.get("size", 1.0))
		var voxel := _foot_voxel(probe.skeleton, fbones, scale_f)
		var cache := {}
		for bi in fbones:
			cache[bi] = _bone_mesh_faces(probe.skeleton, bi)
		probe.free()
		if voxel <= 0.005 or voxel >= 0.2:
			failures.append("%s: implausible foot voxel edge %.4f m" % [kind, voxel])
			continue
		var stand_lim := STAND_SHARE * voxel
		var stance_lim := STANCE_SHARE * voxel
		var stats := _measure_body(kind, row, cache, rng)
		var checks := [
			["idle", stats.idle, stand_lim, stats.idle_n, stats.idle_feet.size(), fbones.size()],
			["recover", stats.rec, stand_lim, stats.rec_n, fbones.size(), fbones.size()],
			["move_mid", stats.w_mid, stand_lim, stats.w_mid_n, stats.w_mid_feet.size(), fbones.size()],
		]
		if row.has("notice"):
			checks.append(["notice", stats.notice, stand_lim, stats.notice_n, fbones.size(), fbones.size()])
		if row.get("gait", false):
			checks.append(["move_stance", stats.w_st, stance_lim, stats.w_st_n, fbones.size(), fbones.size()])
		var parts: Array[String] = []
		for item: Array in checks:
			var tag: String = item[0]
			var worst: Array = item[1]
			var limit: float = item[2]
			var samples: int = item[3]
			var seen_f: int = item[4]
			var need_f: int = item[5]
			var case_id := "%s:%s" % [kind, tag]
			var ok: bool = samples > 0 and seen_f == need_f and float(worst[0]) <= limit
			var mark := ""
			if KNOWN_MAIN_FAULTS.has(case_id):
				seen_known[case_id] = true
				mark = "(known)"
				if ok:
					failures.append("known main fault %s now passes (%.1f mm <= %.1f mm): remove from KNOWN_MAIN_FAULTS" % [
						case_id, float(worst[0]) * 1000.0, limit * 1000.0])
			elif samples == 0:
				failures.append("%s: zero bearing samples measured" % case_id)
				mark = "(NO SAMPLES)"
			elif seen_f < need_f:
				failures.append("%s: only %d/%d feet ever touched the floor" % [case_id, seen_f, need_f])
				mark = "(FLOATING)"
			elif not ok:
				failures.append("%s: bearing foot lowest face rose to %.1f mm (%.1f deg) > %.1f mm (%.2f*%.1fmm; %s)" % [
					case_id, float(worst[0]) * 1000.0, float(worst[1]), limit * 1000.0,
					limit / voxel, voxel * 1000.0, str(worst[2])])
				mark = "(FAIL)"
			parts.append("%s=%.1fmm(%.1f°)%s" % [tag, float(worst[0]) * 1000.0, float(worst[1]), mark])
		print("%-15s [v=%.1fmm] %s" % [kind, voxel * 1000.0, " | ".join(parts)])
	for case_id: String in KNOWN_MAIN_FAULTS:
		if not seen_known.has(case_id):
			failures.append("stale entry in KNOWN_MAIN_FAULTS: %s" % case_id)
	var neg := _check_tilted_foot_is_caught()
	if neg != "":
		failures.append("negative check: %s" % neg)
	if not failures.is_empty():
		for msg in failures:
			push_error(msg)
		quit(1)
		return
	print("creature_feet_flat: %d legged bodies checked (%d known main), negative check passed" % [
		bodies_checked, seen_known.size()])
	print("GOCCHA_TEST_OK")
	quit()


func _measure_body(kind: String, row: Dictionary, cache: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var idle := [0.0, 0.0, ""]
	var notice := [0.0, 0.0, ""]
	var rec := [0.0, 0.0, ""]
	var w_mid := [0.0, 0.0, ""]
	var w_st := [0.0, 0.0, ""]
	var idle_n := 0
	var idle_feet := {}
	var notice_n := 0
	var rec_n := 0
	var w_mid_n := 0
	var w_mid_feet := {}
	var w_st_n := 0
	var is_gait: bool = row.get("gait", false)
	var rates := [21.0, 30.0, 60.0, 144.0]
	var speeds := [0.3, 0.6, 0.9, 1.2]
	for trial in 8:
		var h := rng.randf_range(-PI, PI)
		var fps: float = rates[trial % rates.size()]
		var dt := TPS / fps
		var spd: float = speeds[trial % speeds.size()]
		# Standing phases: (still -> open ->) idle -> notice -> windup -> strike -> recover
		var b: Node3D = Creature.new(kind, 1)
		root.add_child(b)
		var clock := 0.0
		if row.has("open"):
			var ot := roundi(b._window(row.open).y * TPS)
			while clock < 8.0:
				_present(b, "still", 0, 8, clock, Vector3.ZERO, h)
				clock += dt
			var t_o := roundi(clock)
			while clock < t_o + ot:
				_present(b, "open", t_o, ot, clock, Vector3.ZERO, h)
				clock += dt
		var t_i := roundi(clock)
		while clock < t_i + 128.0:
			_present(b, "idle", t_i, 0, clock, Vector3.ZERO, h)
			if clock >= t_i + 20.0:
				var res := _measure_feet(b, cache)
				for i in res.size():
					var r: Dictionary = res[i]
					var bearing: bool = (b._gait._through[i] >= 1.0 and r.low <= BEARING) if is_gait else (r.low <= BEARING)
					if bearing:
						idle_n += 1
						idle_feet[r.bone] = true
						if r.fmax > idle[0]:
							idle = [r.fmax, r.tilt, "%s h=%.0f @%.0fHz" % [r.bone, rad_to_deg(h), fps]]
			clock += dt
		if row.has("notice"):
			var t_n := roundi(clock)
			var nt := roundi(b._window(row.notice).y * TPS)
			while clock < t_n + nt:
				_present(b, "notice", t_n, nt, clock, Vector3.ZERO, h)
				var res := _measure_feet(b, cache)
				for i in res.size():
					var r: Dictionary = res[i]
					var bearing: bool = (b._gait._through[i] >= 1.0 and r.low <= BEARING) if is_gait else (r.low <= BEARING)
					if bearing:
						notice_n += 1
						if r.fmax > notice[0]:
							notice = [r.fmax, r.tilt, "%s h=%.0f @%.0fHz" % [r.bone, rad_to_deg(h), fps]]
				clock += dt
		var t_w := roundi(clock)
		while clock < t_w + 48.0:
			_present(b, "windup", t_w, 48, clock, Vector3.ZERO, h)
			clock += dt
		var t_s := roundi(clock)
		var st_len := 10 if row.attack == "Sweep_From_Right" else 6
		while clock < t_s + st_len:
			_present(b, "strike", t_s, st_len, clock, Vector3.ZERO, h)
			clock += dt
		var t_r := roundi(clock)
		while clock <= t_r + 44.0:
			_present(b, "recover", t_r, 44, clock, Vector3.ZERO, h)
			if clock >= t_r + 40.0:
				var res := _measure_feet(b, cache)
				for i in res.size():
					var r: Dictionary = res[i]
					var bearing: bool = (b._gait._through[i] >= 1.0 and r.low <= BEARING) if is_gait else (r.low <= BEARING)
					if bearing:
						rec_n += 1
						if r.fmax > rec[0]:
							rec = [r.fmax, r.tilt, "%s h=%.0f @%.0fHz" % [r.bone, rad_to_deg(h), fps]]
			clock += dt
		b.free()
		# Walking stance across generated headings, speeds and frame rates
		var bw: Node3D = Creature.new(kind, 1)
		root.add_child(bw)
		clock = 0.0
		var at := Vector3.ZERO
		while clock < 16.0:
			_present(bw, "idle", 0, 0, clock, at, h)
			clock += dt
		var t_m := roundi(clock)
		var st_min_f := {}
		var st_min_t := {}
		var st_n := {}
		var st_edge := {}
		while clock < t_m + 220.0:
			at += Vector3(sin(h), 0.0, cos(h)) * spd * dt * TICK
			_present(bw, "move", t_m, 0, clock, at, h)
			if clock >= t_m + 32.0:
				var res := _measure_feet(bw, cache)
				for i in res.size():
					var r: Dictionary = res[i]
					var bn: String = r.bone
					var in_st: bool = bw._gait._through[i] >= 1.0 if is_gait else (r.low <= WALK_CONTACT)
					if in_st:
						if is_gait:
							w_st_n += 1
							if r.fmax > w_st[0]:
								w_st = [r.fmax, r.tilt, "%s %.1fm/s h=%.0f @%.0fHz" % [bn, spd, rad_to_deg(h), fps]]
						if not st_n.has(bn):
							st_edge[bn] = (clock < t_m + 32.0 + dt * 1.5)
							st_n[bn] = 0
							st_min_f[bn] = INF
							st_min_t[bn] = INF
						st_n[bn] += 1
						if r.fmax < st_min_f[bn]:
							st_min_f[bn] = r.fmax
							st_min_t[bn] = r.tilt
					elif st_n.has(bn):
						if not st_edge[bn] and st_n[bn] >= 2:
							w_mid_n += 1
							w_mid_feet[bn] = true
							if st_min_f[bn] > w_mid[0]:
								w_mid = [st_min_f[bn], st_min_t[bn], "%s %.1fm/s h=%.0f @%.0fHz" % [bn, spd, rad_to_deg(h), fps]]
						st_n.erase(bn)
						st_min_f.erase(bn)
						st_min_t.erase(bn)
						st_edge.erase(bn)
			clock += dt
		bw.free()
	return {
		"idle": idle, "idle_n": idle_n, "idle_feet": idle_feet,
		"notice": notice, "notice_n": notice_n,
		"rec": rec, "rec_n": rec_n,
		"w_mid": w_mid, "w_mid_n": w_mid_n, "w_mid_feet": w_mid_feet,
		"w_st": w_st, "w_st_n": w_st_n,
	}


## Tilts a passing foot bone by 22 deg and re-grounds its lowest corner at y=0 (matching the defect
## where lowest-vertex depth checks see 0 mm while the sole tilts up) and verifies our check catches it.
func _check_tilted_foot_is_caught() -> String:
	var b: Node3D = Creature.new("iron_beetle", 1)
	root.add_child(b)
	for i in 20:
		_present(b, "idle", 0, 0, float(i), Vector3.ZERO, 0.0)
	var fbones := _foot_bones(b)
	var bi := fbones[0]
	var skel: Skeleton3D = b.skeleton
	var limit := STAND_SHARE * _foot_voxel(skel, fbones, float(b._row.get("size", 1.0)))
	var cache := {bi: _bone_mesh_faces(skel, bi)}
	var before: Dictionary = _measure_feet(b, cache)[0]
	if before.fmax > limit:
		b.free()
		return "baseline foot already exceeded STAND_SHARE limit: %.1f mm > %.1f mm" % [before.fmax * 1000.0, limit * 1000.0]
	var gp := skel.get_bone_global_pose(bi)
	gp.basis = Basis(Vector3.RIGHT, deg_to_rad(22.0)) * gp.basis
	skel.set_bone_global_pose(bi, gp)
	var tilted: Dictionary = _measure_feet(b, cache)[0]
	# Shift the foot bone vertically so its lowest corner still sits right at y = 0.0
	var sxf := skel.global_transform
	var shift_local := sxf.basis.inverse() * Vector3(0.0, -tilted.low, 0.0)
	gp.origin += shift_local
	skel.set_bone_global_pose(bi, gp)
	var grounded_tilt: Dictionary = _measure_feet(b, cache)[0]
	b.free()
	if absf(grounded_tilt.low) > 0.001:
		return "failed to re-ground perturbed foot: low=%.4f" % grounded_tilt.low
	if grounded_tilt.fmax <= limit:
		return "22 deg tilted foot with corner at y=0 was not caught: fmax=%.1f mm <= %.1f mm" % [
			grounded_tilt.fmax * 1000.0, limit * 1000.0]
	return ""


## Shortest axis-aligned edge among a body's foot bones in rest space, scaled to world metres:
## the body's own foot voxel edge.
static func _foot_voxel(skel: Skeleton3D, fbones: Array[int], scale_f: float) -> float:
	var best := INF
	for node: MeshInstance3D in skel.find_children("*", "MeshInstance3D", false, false):
		if node.skin == null or node.mesh == null:
			continue
		for bind in node.skin.get_bind_count():
			var b := node.skin.get_bind_bone(bind)
			if b < 0:
				b = skel.find_bone(node.skin.get_bind_name(bind))
			if not (b in fbones):
				continue
			var inv := node.skin.get_bind_pose(bind)
			for s in node.mesh.get_surface_count():
				var arr := node.mesh.surface_get_arrays(s)
				var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var bs: PackedInt32Array = arr[Mesh.ARRAY_BONES]
				var ws: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
				var idx: Variant = arr[Mesh.ARRAY_INDEX]
				var per := bs.size() / vs.size()
				var owns := {}
				for vi in vs.size():
					for k in per:
						if bs[vi * per + k] == bind and ws[vi * per + k] > 0.5:
							owns[vi] = inv * vs[vi]
							break
				var ia := PackedInt32Array()
				if idx is PackedInt32Array and (idx as PackedInt32Array).size() > 0:
					ia = idx
				else:
					for vi in vs.size():
						ia.append(vi)
				for t in range(0, ia.size(), 3):
					if owns.has(ia[t]) and owns.has(ia[t + 1]) and owns.has(ia[t + 2]):
						var p0: Vector3 = owns[ia[t]]
						var p1: Vector3 = owns[ia[t + 1]]
						var p2: Vector3 = owns[ia[t + 2]]
						for d: Vector3 in [p1 - p0, p2 - p1, p0 - p2]:
							var ax := absf(d.x)
							var ay := absf(d.y)
							var az := absf(d.z)
							var nz := (1 if ax > 0.0005 else 0) + (1 if ay > 0.0005 else 0) + (1 if az > 0.0005 else 0)
							if nz == 1:
								var edge := maxf(ax, maxf(ay, az))
								if edge > 0.001:
									best = minf(best, edge)
	return best * scale_f


static func _foot_bones(b: Node3D) -> Array[int]:
	var out: Array[int] = []
	if b._legs != null:
		for leg: Dictionary in b._legs._legs:
			out.append(int(leg.get("foot", leg.tibia)))
	elif b._weight != null and not b._weight._legs.is_empty():
		for leg: PackedInt32Array in b._weight._legs:
			out.append(leg[2])
	return out


static func _bone_mesh_faces(skel: Skeleton3D, bone_idx: int) -> Dictionary:
	var local_verts := PackedVector3Array()
	var tris := []
	for node: MeshInstance3D in skel.find_children("*", "MeshInstance3D", false, false):
		if node.skin == null or node.mesh == null:
			continue
		for bind in node.skin.get_bind_count():
			var b := node.skin.get_bind_bone(bind)
			if b < 0:
				b = skel.find_bone(node.skin.get_bind_name(bind))
			if b != bone_idx:
				continue
			var inv := node.skin.get_bind_pose(bind)
			var nb := inv.basis.orthonormalized()
			for s in node.mesh.get_surface_count():
				var arr := node.mesh.surface_get_arrays(s)
				var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var ns: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
				var bs: PackedInt32Array = arr[Mesh.ARRAY_BONES]
				var ws: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
				var idx: Variant = arr[Mesh.ARRAY_INDEX]
				var per := bs.size() / vs.size()
				var owns := {}
				var own_n := {}
				for vi in vs.size():
					for k in per:
						if bs[vi * per + k] == bind and ws[vi * per + k] > 0.5:
							owns[vi] = inv * vs[vi]
							own_n[vi] = (nb * ns[vi]).normalized()
							local_verts.append(owns[vi])
							break
				var ia := PackedInt32Array()
				if idx is PackedInt32Array and (idx as PackedInt32Array).size() > 0:
					ia = idx
				else:
					for vi in vs.size():
						ia.append(vi)
				for t in range(0, ia.size(), 3):
					if owns.has(ia[t]) and owns.has(ia[t + 1]) and owns.has(ia[t + 2]):
						var fn: Vector3 = ((own_n[ia[t]] as Vector3) + (own_n[ia[t + 1]] as Vector3) + (own_n[ia[t + 2]] as Vector3)).normalized()
						tris.append([owns[ia[t]], owns[ia[t + 1]], owns[ia[t + 2]], fn])
	var faces := {}
	for tri: Array in tris:
		var a: Vector3 = tri[0]
		var c0: Vector3 = tri[1]
		var c1: Vector3 = tri[2]
		var n: Vector3 = tri[3]
		var area := (c0 - a).cross(c1 - a).length() * 0.5
		if area < 1e-7 or n.length() < 0.5:
			continue
		var key := "%d,%d,%d,%.4f" % [roundi(n.x * 100.0), roundi(n.y * 100.0), roundi(n.z * 100.0), snappedf(n.dot(a), 0.0005)]
		if not faces.has(key):
			faces[key] = {"n": n, "pts": {}, "area": 0.0}
		faces[key].area += area
		for p: Vector3 in [a, c0, c1]:
			faces[key].pts["%d,%d,%d" % [roundi(p.x * 2000.0), roundi(p.y * 2000.0), roundi(p.z * 2000.0)]] = p
	return {"verts": local_verts, "faces": faces.values()}


static func _measure_feet(b: Node3D, cache: Dictionary) -> Array:
	var skel: Skeleton3D = b.skeleton
	var sxf := skel.global_transform
	var out := []
	for bi: int in _foot_bones(b):
		if not cache.has(bi):
			continue
		var data: Dictionary = cache[bi]
		var xf := sxf * skel.get_bone_global_pose(bi)
		var low_y := INF
		for v: Vector3 in data.verts:
			low_y = minf(low_y, (xf * v).y)
		var best_max := INF
		var best_tilt := 90.0
		for face: Dictionary in data.faces:
			var wn := (xf.basis * (face.n as Vector3)).normalized()
			if wn.y > DOWN_DOT:
				continue
			var fmin := INF
			var fmax := -INF
			for p: Vector3 in (face.pts as Dictionary).values():
				var wy := (xf * p).y
				fmin = minf(fmin, wy)
				fmax = maxf(fmax, wy)
			if fmin <= low_y + LOW_BAND and fmax < best_max:
				best_max = fmax
				best_tilt = rad_to_deg(acos(clampf(-wn.y, -1.0, 1.0)))
		out.append({"bone": str(skel.get_bone_name(bi)), "low": low_y, "fmax": best_max, "tilt": best_tilt})
	return out


static func _present(b: Node3D, phase: String, st: int, sp_t: int, clock: float, at: Vector3, h: float) -> void:
	var timed := not phase in ["idle", "move", "still"]
	var span: float = float(b._window(b._row.notice).y) if phase == "notice" else (
		float(b._window(b._row.open).y) if phase == "open" else sp_t * TICK)
	var prog := clampf((clock - st) * TICK / maxf(span, TICK), 0.0, 1.0) if timed else 0.0
	var obs := {"phase": phase, "heading": h, "phase_start_tick": st, "phase_end_tick": st + sp_t if timed else 0}
	if b._swing != null and phase in ["windup", "strike", "recover"]:
		obs["sweep"] = {"reach": roundi(b._swing._reach * GocchaExplore.UNITS_PER_TILE), "half": 0.9, "side": 1, "strike": 10}
	obs = EnemyRecord.told(obs, b.kind, false)
	b.present(at, obs, prog, span if timed else 0.0, clock * TICK, {"push": Vector3(0.3, 0.0, -0.9).normalized()})
