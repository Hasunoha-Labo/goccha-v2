extends SceneTree
## The mouth of a small cave keeps every rule of an entrance on the surface: grounded, bounded grey
## layered rock with a clear way in; drawn rock agreeing with walkable and blocking cells across
## generated lands and all mouths they hold; picking, clicking and context menu across all camera
## turns; descending into a rock_cave and returning; map visibility; and memory's grey once out of
## sight.

const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const DrawnGround := preload("res://explore/tests/drawn_ground.gd")
const DrawnHit := preload("res://explore/tests/drawn_hit.gd")
const JourneyStart := preload("res://explore/tests/journey_start.gd")
const Port := preload("res://explore/world_port.gd")
const CaveMouth := preload("res://explore/v1_look/cave_mouth.gd")
const World := preload("res://explore/tests/scripted_world.gd")
const Kit := preload("res://explore/v1_look/kit.gd")
const Picking := preload("res://explore/v1_look/picking.gd")
const LandView := preload("res://explore/land_view.gd")
const StairView := preload("res://explore/stair_view.gd")
const Form := preload("res://explore/see_through/form.gd")
const WorldPointer := preload("res://explore/world_pointer.gd")
const WorldMenu := preload("res://explore/world_menu.gd")
const ChartLand := preload("res://explore/chart/chart_land.gd")
const ChartMarks := preload("res://explore/chart/chart_marks.gd")

const UNIT := GocchaExplore.UNITS_PER_TILE
const STEP := 0.3
const RADIUS := 180
const APART := 40
const SEEDS: Array[int] = [7, 1, 2, 4]
## Six cardinal voxel neighbors.
const SIDES: Array[Vector3i] = [
	Vector3i.LEFT, Vector3i.RIGHT, Vector3i.FORWARD, Vector3i.BACK, Vector3i.UP, Vector3i.DOWN
]

var _drive: Driver
var _interactive_world: GocchaExplore
var _interactive_cell := Vector2i(-1, -1)
var _saves := DirAccess.create_temp("cave_mouth_test")
var _tested_mouths := 0
var _tested_sloped := 0
var _tested_turns := 0
var _checked_shapes := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Driver.game_window()
	await CaseRunner.run(self, [
		_geometry_grounded_bounded_clear_and_grey,
		_the_back_is_layered,
		_generated_lands_agree_with_walkers_and_slopes,
		_all_camera_turns_pick_click_menu_and_clear_above,
		_stair_descends_to_rock_cave_and_returns,
		_map_and_memory_grey,
	], _finish, func(ran: int) -> String:
		return "cave mouth: %d cases, %d generated mouths (%d sloped), %d camera turns" % [
			ran, _tested_mouths, _tested_sloped, _tested_turns])


func _finish() -> void:
	if _drive != null and is_instance_valid(_drive.view):
		await _drive.dispose()
		_drive = null


## Across all 4 variants, all 5 grounds and all 19 walkable slope shapes: every rock block is
## 6-connected to the ground, stays strictly inside the cell, leaves the way in clear over the
## treads, seals raised edges on slopes, stays neutral grey on lit rock faces, and splits cleanly
## for see-through.
func _geometry_grounded_bounded_clear_and_grey() -> String:
	var slopes := World.walkable_slopes()
	if slopes.size() != 19:
		return "expected 19 walkable slope shapes, got %d" % slopes.size()
	for variant in 2:
		for slope in slopes:
			var clear_blocks := int(roundf(CaveMouth.opening_clear_vox(slope, STEP) / CaveMouth.BLOCK))
			var err := _check_rock(CaveMouth.voxels(variant, slope, STEP), clear_blocks)
			if err != "":
				return "variant %d on %s: %s" % [variant, slope, err]
	for si: int in [0, 6, 18]:
		if CaveMouth.voxels(2, slopes[si], STEP) != CaveMouth.voxels(0, slopes[si], STEP) \
				or CaveMouth.voxels(3, slopes[si], STEP) != CaveMouth.voxels(1, slopes[si], STEP):
			return "variants 2/3 diverged from 0/1 on slope %s" % slopes[si]

	var grounds := ["grass", "dirt", "stone", "rock", "road"]
	for gi in grounds.size():
		var variant := gi % 4
		var ground: String = grounds[gi]
		var flat := Kit.feature_mesh(
				{"feature": "cave_mouth", "corners": Vector4i(2, 2, 2, 2), "ground": ground},
				variant, STEP)
		var err := _check_mesh_invariants(flat, Vector4i(2, 2, 2, 2), variant, ground)
		if err != "":
			return err
		_checked_shapes[_shape_key(Vector4i(2, 2, 2, 2), variant, ground)] = true
		var form := Form.of(flat, 2 * STEP)
		if form.foot.get_surface_count() == 0:
			return "variant %d on %s lost its foot on see-through split" % [variant, ground]
	var slope_idxs: Array[int] = [1, 3, 6, 18]
	for k in slope_idxs.size():
		var idx := slope_idxs[k]
		var variant := k % 4
		var c := slopes[idx] + Vector4i(2, 2, 2, 2)
		var mesh := Kit.feature_mesh(
				{"feature": "cave_mouth", "corners": c, "ground": "grass"}, variant, STEP)
		var err := _check_mesh_invariants(mesh, c, variant, "grass")
		if err != "":
			return err
		_checked_shapes[_shape_key(c, variant, "grass")] = true
	return ""


static func _shape_key(corners: Vector4i, variant: int, ground: String) -> String:
	var low := mini(mini(corners.x, corners.y), mini(corners.z, corners.w))
	var r := corners - Vector4i(low, low, low, low)
	return "%d:%d,%d,%d,%d:%s" % [variant, r.x, r.y, r.z, r.w, ground]


static func _check_rock(rock: Dictionary, clear_blocks: int) -> String:
	if rock.is_empty():
		return "no rock"
	const GS := 48
	const GS2 := GS * GS
	var state := PackedByteArray()
	state.resize(GS * GS2)
	var queue := PackedInt32Array()
	for at: Vector3i in rock:
		if at.x < -16 or at.x > 31 or at.z < -32 or at.z > 15:
			return "block %s lies outside the 3x3 outcrop footprint" % at
		if at.x >= 4 and at.x <= 11 and at.y >= 0 and (at.z >= 8 or (at.z == 7 and at.y < clear_blocks)):
			return "block %s lies across the way in" % at
		var iy := at.y + 12
		if iy < 0 or iy >= GS:
			return "block %s y out of range" % at
		var idx := iy * GS2 + (at.z + 32) * GS + (at.x + 16)
		if at.y <= 0:
			state[idx] = 2
			queue.append(idx)
		else:
			state[idx] = 1
	var head := 0
	while head < queue.size():
		var cur := queue[head]
		head += 1
		var ix := cur % GS
		var rem := cur / GS
		var iz := rem % GS
		var iy := rem / GS
		if ix > 0 and state[cur - 1] == 1:
			state[cur - 1] = 2
			queue.append(cur - 1)
		if ix + 1 < GS and state[cur + 1] == 1:
			state[cur + 1] = 2
			queue.append(cur + 1)
		if iz > 0 and state[cur - GS] == 1:
			state[cur - GS] = 2
			queue.append(cur - GS)
		if iz + 1 < GS and state[cur + GS] == 1:
			state[cur + GS] = 2
			queue.append(cur + GS)
		if iy > 0 and state[cur - GS2] == 1:
			state[cur - GS2] = 2
			queue.append(cur - GS2)
		if iy + 1 < GS and state[cur + GS2] == 1:
			state[cur + GS2] = 2
			queue.append(cur + GS2)
	return "" if queue.size() == rock.size() else "%d blocks float" % (rock.size() - queue.size())


## Seen from behind, the outcrop is broken into layers across many depths, not one upright plane
## like the back of a box; and behind the opening no gap shows the dark.
func _the_back_is_layered() -> String:
	for variant in 4:
		var rock := CaveMouth.voxels(variant)
		var max_y := 0
		for at: Vector3i in rock:
			max_y = maxi(max_y, at.y)
		var met := {}
		var all := 0
		for x in range(-15, 31):
			for y in max_y + 1:
				for z in range(-22, 5):
					if rock.has(Vector3i(x, y, z)):
						met[z] = met.get(z, 0) + 1
						all += 1
						break
					if z == 4 and x >= 0 and x <= 15 and y < 14:
						return "variant %d has a gap from behind at %s" % [variant, Vector2i(x, y)]
		if met.size() < 4 or met.values().max() * 2 > all:
			return "variant %d is a flat board from behind: blocks met by depth %s" % [variant, met]
	return ""


static func _check_mesh_invariants(mesh: ArrayMesh, corners: Vector4i, variant: int, ground: String) -> String:
	var base := mini(mini(corners.x, corners.y), mini(corners.z, corners.w)) * STEP
	var arrays := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var cols: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var idxs: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	if verts.is_empty():
		return "empty mesh for variant %d %s %s" % [variant, ground, corners]
	var ground_faces := _ground_left(corners, variant)
	# Every vertex stays inside the 3x3 outcrop footprint, and every raised mouth-cell edge is
	# sealed up to its corner height.
	var up := [corners.x, corners.y, corners.w, corners.z]
	var edge_top := [-INF, -INF, -INF, -INF]
	for arr: PackedVector3Array in [ground_faces, verts]:
		for v: Vector3 in arr:
			if v.x < -1.0001 or v.x > 2.0001 or v.z < -2.0001 or v.z > 1.0001:
				return "variant %d %s vertex %s exceeds 3x3 outcrop bounds" % [variant, corners, v]
			if v.x >= -0.001 and v.x <= 1.001 and v.z >= -0.001 and v.z <= 1.001:
				if is_zero_approx(v.z):
					edge_top[0] = maxf(edge_top[0], v.y)
				if is_equal_approx(v.x, 1.0):
					edge_top[1] = maxf(edge_top[1], v.y)
				if is_equal_approx(v.z, 1.0):
					edge_top[2] = maxf(edge_top[2], v.y)
				if is_zero_approx(v.x):
					edge_top[3] = maxf(edge_top[3], v.y)
	for i in 4:
		var want: float = maxf(up[i], up[(i + 1) % 4]) * STEP
		if want > base + 0.001 and edge_top[i] < want - 0.002:
			return "variant %d slope %s edge %d only reaches %.3f, ground is %.3f" % [
				variant, corners, i, edge_top[i], want]
	# Single pass over triangles: check descent treads, dark exterior ban, neutral rock grey,
	# and rasterize upward faces inside [0..1]x[0..1] for the beside-opening closure check.
	const FINE := 32
	var top := PackedFloat32Array()
	top.resize(FINE * FINE)
	top.fill(-INF)
	_rasterize_upward(ground_faces, top, FINE)
	var tread_zs := [0.52, 0.62, 0.72, 0.82]
	var tread_max := [-INF, -INF, -INF, -INF]
	var block_m := CaveMouth.BLOCK / 32.0
	var rock_tris := 0
	var hx := float(corners.x)
	var hy := float(corners.y)
	var hz := float(corners.z)
	var hw := float(corners.w)
	for t in range(0, idxs.size(), 3):
		var a := verts[idxs[t]]
		var b := verts[idxs[t + 1]]
		var c := verts[idxs[t + 2]]
		var raw_n := (c - a).cross(b - a)
		var min_x := minf(a.x, minf(b.x, c.x))
		var max_x := maxf(a.x, maxf(b.x, c.x))
		var min_z := minf(a.z, minf(b.z, c.z))
		var max_z := maxf(a.z, maxf(b.z, c.z))
		if raw_n.y > 0.0 and max_x >= 0.0 and min_x <= 1.0 and max_z >= 0.0 and min_z <= 1.0:
			if min_x <= 0.501 and max_x >= 0.499 and max_z >= 0.51 and min_z <= 0.83:
				for zi in 4:
					var z: float = tread_zs[zi]
					if z >= min_z - 0.001 and z <= max_z + 0.001:
						var hit := _point_in_tri_xz(Vector2(0.5, z), a, b, c)
						if is_finite(hit):
							tread_max[zi] = maxf(tread_max[zi], hit)
			var gx0 := maxi(ceili(min_x * FINE - 0.5), 0)
			var gx1 := mini(floori(max_x * FINE - 0.5), FINE - 1)
			var gz0 := maxi(ceili(min_z * FINE - 0.5), 0)
			var gz1 := mini(floori(max_z * FINE - 0.5), FINE - 1)
			for gz in range(gz0, gz1 + 1):
				var pz := (gz + 0.5) / FINE
				for gx in range(gx0, gx1 + 1):
					var y := _point_in_tri_xz(Vector2((gx + 0.5) / FINE, pz), a, b, c)
					if is_finite(y):
						top[gz * FINE + gx] = maxf(top[gz * FINE + gx], y)
		var mid := (a + b + c) / 3.0
		var u := clampf(mid.x, 0.0, 1.0)
		var v := clampf(mid.z, 0.0, 1.0)
		var gy := (hx + (hy - hx) * u + (hw - hy) * v if u >= v else hx + (hw - hz) * u + (hz - hx) * v) * STEP
		if mid.y <= gy + 0.04:
			continue
		var col := cols[idxs[t]]
		var n := raw_n.normalized()
		if col.v < 0.16:
			var back_or_side := mid.z < float(CaveMouth.THROAT_BACK) * block_m - 0.01 \
					or mid.x < float(CaveMouth.PORTAL_X.x) * block_m - 0.01 \
					or mid.x > float(CaveMouth.PORTAL_X.y) * block_m + 0.01
			var top_exterior := n.y > 0.5 and (back_or_side or mid.y > base + 0.55)
			if back_or_side or n.z < -0.5 or top_exterior:
				return "variant %d slope %s has dark exterior face at %s normal=%s col=%s" % [
					variant, corners, mid, n, col]
		if mid.y < gy + 0.08:
			continue
		if col.a < 0.5 or col.v < 0.12 or (col.g > col.r + 0.04 and col.g > col.b + 0.06):
			continue
		if n.y > 0.5:
			continue
		rock_tris += 1
		if col.s > 0.14:
			return "variant %d rock face at %s is not grey: color=%s (s=%.3f)" % [variant, mid, col, col.s]
	var origin := Vector3(0.5, base + 0.012, 0.5)
	for zi in 4:
		var z: float = tread_zs[zi]
		var max_y: float = tread_max[zi]
		var expected := StairView.stand_height("down", origin, Vector3(0.5, 0.0, z))
		if not is_finite(max_y):
			return "variant %d %s missing tread surface at z=%.2f" % [variant, corners, z]
		if max_y > expected + 0.08:
			return "variant %d %s obstacle at z=%.2f: drawn %.3f over tread %.3f" % [
				variant, corners, z, max_y, expected]
	if rock_tris < 200:
		return "variant %d had only %d lit rock triangles" % [variant, rock_tris]
	var sunk := _sunk_from_grid(top, FINE, corners, variant)
	if sunk != "":
		return "variant %d on %s slope %s: %s" % [variant, ground, corners, sunk]
	return ""


static func _rasterize_upward(faces: PackedVector3Array, top: PackedFloat32Array, fine: int) -> void:
	for t in range(0, faces.size(), 3):
		var a := faces[t]
		var b := faces[t + 1]
		var c := faces[t + 2]
		if (c - a).cross(b - a).y <= 0.0:
			continue
		var gx0 := maxi(ceili(minf(a.x, minf(b.x, c.x)) * fine - 0.5), 0)
		var gx1 := mini(floori(maxf(a.x, maxf(b.x, c.x)) * fine - 0.5), fine - 1)
		var gz0 := maxi(ceili(minf(a.z, minf(b.z, c.z)) * fine - 0.5), 0)
		var gz1 := mini(floori(maxf(a.z, maxf(b.z, c.z)) * fine - 0.5), fine - 1)
		for gz in range(gz0, gz1 + 1):
			var pz := (gz + 0.5) / fine
			for gx in range(gx0, gx1 + 1):
				var y := _point_in_tri_xz(Vector2((gx + 0.5) / fine, pz), a, b, c)
				if is_finite(y):
					top[gz * fine + gx] = maxf(top[gz * fine + gx], y)


static var _ground_left_cache := {}


## The ground the terrain draws around the mouth, in triangles.
static func _ground_left(corners: Vector4i, variant: int) -> PackedVector3Array:
	var key := "%d:%d,%d,%d,%d" % [variant & 1, corners.x, corners.y, corners.z, corners.w]
	if _ground_left_cache.has(key):
		return _ground_left_cache[key]
	var data := {"origin": Vector2i.ZERO, "size": Vector2i.ONE, "heights": PackedByteArray([corners.x, corners.y, corners.z, corners.w]),
			"ground": PackedByteArray([0]), "natural": PackedByteArray([0]),
			"ground_names": PackedStringArray(["grass"]), "natural_names": PackedStringArray([""])}
	var chunk := Kit.chunk(data, Rect2i(0, 0, 1, 1), STEP, {Vector2i.ZERO: CaveMouth.turf(variant)})
	var left: PackedVector3Array = (chunk.get_node("Ground") as MeshInstance3D).mesh.get_faces()
	chunk.free()
	_ground_left_cache[key] = left
	return left


## Beside the opening the ground closes up to the rock: from straight above one meets turf, rock or
## earth there, nowhere lower than the ground of the slope. Looked at every half block.
static func _sunk_from_grid(top: PackedFloat32Array, fine: int, corners: Vector4i, variant: int) -> String:
	var brink := PackedVector2Array()
	for at in CaveMouth.EDGE:
		brink.append(Vector2(32.0 - at.x if variant & 1 else at.x, at.y))
	var hx := float(corners.x)
	var hy := float(corners.y)
	var hz := float(corners.z)
	var hw := float(corners.w)
	for z in fine:
		var v := (z + 0.5) / fine
		for x in fine:
			var u := (x + 0.5) / fine
			var at := Vector2(u, v)
			if Geometry2D.is_point_in_polygon(at * 32.0, brink):
				continue
			var ground := (hx + (hy - hx) * u + (hw - hy) * v if u >= v else hx + (hw - hz) * u + (hz - hx) * v) * STEP
			if top[z * fine + x] < ground - 0.04:
				return "%.2f m deep beside the opening at %s" % [ground - top[z * fine + x], at]
	return ""


static func _point_in_tri_xz(p: Vector2, a: Vector3, b: Vector3, c: Vector3) -> float:
	var v0 := Vector2(c.x - a.x, c.z - a.z)
	var v1 := Vector2(b.x - a.x, b.z - a.z)
	var v2 := p - Vector2(a.x, a.z)
	var d00 := v0.dot(v0)
	var d01 := v0.dot(v1)
	var d02 := v0.dot(v2)
	var d11 := v1.dot(v1)
	var d12 := v1.dot(v2)
	var denom := d00 * d11 - d01 * d01
	if absf(denom) < 1e-9:
		return INF
	var u := (d11 * d02 - d01 * d12) / denom
	var v := (d00 * d12 - d01 * d02) / denom
	if u >= -0.001 and v >= -0.001 and u + v <= 1.001:
		return a.y + u * (c.y - a.y) + v * (b.y - a.y)
	return INF


## Builds a generated land of `seed_id` with small caves spaced `APART` m apart.
static func _make_world(seed_id: int) -> Variant:
	var given := Port.definitions()
	var begun := GocchaExplore.set_out(seed_id, RADIUS, false, given[0],
			PackedStringArray(given.slice(1)), JourneyStart.text(12, 0, 0, APART))
	if begun.has("error"):
		return begun.error
	var arrived: Dictionary = begun.under_way.arrive()
	if arrived.has("error"):
		return arrived.error
	return arrived.world


static func _sim_walk(w: GocchaExplore, goal: Vector2, steps := 60) -> bool:
	for _hop in 6:
		var here := Vector2(w.snapshot().player.position) / UNIT
		var direct := here.distance_to(goal) <= 45.0
		var waypoint := goal if direct else here.move_toward(goal, 40.0)
		if w.move_to(Vector2i(roundi(waypoint.x * UNIT), roundi(waypoint.y * UNIT))) != "":
			if direct:
				return false
			var nudged := false
			for off: Vector2 in [Vector2(2, 0), Vector2(-2, 0), Vector2(0, 2), Vector2(0, -2)]:
				var alt := waypoint + off
				if w.move_to(Vector2i(roundi(alt.x * UNIT), roundi(alt.y * UNIT))) == "":
					nudged = true
					break
			if not nudged:
				return false
		for _k in steps:
			w.advance(250000)
			if (_k & 3) == 3 and w.snapshot().player.destination == null:
				break
		var after := Vector2(w.snapshot().player.position) / UNIT
		if direct:
			return after.distance_to(goal) < 1.0
		if after.distance_to(here) <= 2.0:
			return false
	return Vector2(w.snapshot().player.position).distance_to(goal * UNIT) < UNIT


static func _walkable_near(w: GocchaExplore, pt: Vector2, edge: int, sz: Vector2i) -> Vector2:
	var c := Vector2i(clampi(int(pt.x), edge + 4, sz.x - edge - 5), clampi(int(pt.y), edge + 4, sz.y - edge - 5))
	var t := w.terrain(c - Vector2i(4, 4), Vector2i(9, 9))
	var gnames: PackedStringArray = t.ground_names
	var nnames: PackedStringArray = t.natural_names
	var ground: PackedByteArray = t.ground
	var natural: PackedByteArray = t.natural
	var g_grass := gnames.find("grass")
	var g_dirt := gnames.find("dirt")
	var n_none := nnames.find("")
	for r in 5:
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r:
					continue
				var idx := (dy + 4) * 9 + (dx + 4)
				if (ground[idx] == g_grass or ground[idx] == g_dirt) and natural[idx] == n_none:
					return Vector2(c.x + dx + 0.5, c.y + dy + 0.5)
	return Vector2(c.x + 0.5, c.y + 0.5)


static func _scan_delta(w: GocchaExplore, seed_id: int, rev: int, mouths: Dictionary, spotted: Dictionary, max_mouths: int) -> Dictionary:
	var snap := w.snapshot()
	if snap.land_revision == rev:
		return {"rev": rev}
	var delta := w.land(rev)
	rev = snap.land_revision
	for cell: Vector2i in delta:
		if delta[cell].feature != "cave_mouth" or mouths.has(cell):
			continue
		if delta[cell].get("afar", false):
			for ent: Dictionary in snap.entities:
				if ent.cell == cell and (ent.has("site_role") or ent.has("entrance_kind") or ent.has("walk")):
					return {"error": "seed %d afar cave mouth %s leaked kind/walk: %s" % [seed_id, cell, ent]}
			for place: ChartMarks.Place in ChartMarks.places(snap, w.object_snapshot(), null):
				if place.kind == "rock_cave" and place.at.distance_to(Vector2(cell) + Vector2(0.5, 0.5)) < 0.01:
					return {"error": "seed %d afar cave mouth %s leaked rock_cave mark onto map" % [seed_id, cell]}
			spotted[cell] = true
			continue
		spotted.erase(cell)
		if mouths.size() < max_mouths:
			mouths[cell] = delta[cell]
			var err := _check_mouth_walking(w, cell, seed_id)
			if err != "":
				return {"error": err}
	return {"rev": rev}


## Walks toward rocky hillside outcrop formations read from public terrain, checking #386 afar
## no-leak while approaching (> 8 m) and walking up to `max_mouths` discovered mouths to verify
## walking, solid outcrop rock and the 16-cell walkable ring on the spot.
static func _sweep_and_check_walkers(w: GocchaExplore, seed_id: int, max_mouths := 3, want_sloped := false, seen_variants := {}) -> Dictionary:
	var sz := w.area_size()
	var start := Vector2(w.snapshot().player.position) / UNIT
	var edge := APART / 2
	var rock_map := PackedByteArray()
	rock_map.resize(sz.x * sz.y)
	var open_map := PackedByteArray()
	open_map.resize(sz.x * sz.y)
	var sloped_map := PackedByteArray()
	sloped_map.resize(sz.x * sz.y)
	for ty in range(0, sz.y, 128):
		for tx in range(0, sz.x, 128):
			var size := Vector2i(mini(128, sz.x - tx), mini(128, sz.y - ty))
			var t := w.terrain(Vector2i(tx, ty), size)
			var gnames: PackedStringArray = t.ground_names
			var nnames: PackedStringArray = t.natural_names
			var g_rock := gnames.find("rock")
			var g_grass := gnames.find("grass")
			var g_dirt := gnames.find("dirt")
			var n_none := nnames.find("")
			var ground: PackedByteArray = t.ground
			var natural: PackedByteArray = t.natural
			var heights: PackedByteArray = t.heights
			var stride := size.x + 1
			for ly in size.y:
				var row_g := (ty + ly) * sz.x + tx
				var row_l := ly * size.x
				var row_h := ly * stride
				for lx in size.x:
					var gv := ground[row_l + lx]
					if gv == g_rock:
						rock_map[row_g + lx] = 1
					elif (gv == g_grass or gv == g_dirt) and natural[row_l + lx] == n_none:
						open_map[row_g + lx] = 1
						var hi := row_h + lx
						var h0 := heights[hi]
						if h0 != heights[hi + 1] or h0 != heights[hi + stride] or h0 != heights[hi + stride + 1]:
							sloped_map[row_g + lx] = 1
	var candidates: Array[Vector2i] = []
	for y in range(edge, sz.y - edge):
		var row := y * sz.x
		for x in range(edge, sz.x - edge):
			if open_map[row + x] == 0:
				continue
			if Vector2(x + 0.5, y + 0.5).distance_squared_to(start) < 140.0 * 140.0:
				continue
			var ok := true
			for off: Vector2i in CaveMouth.OUTCROP_CELLS:
				if rock_map[(y + off.y) * sz.x + (x + off.x)] == 0:
					ok = false
					break
			if ok:
				for dy in range(-3, 2):
					for dx in range(-2, 3):
						if absi(dx) <= 1 and dy >= -2 and dy <= 0:
							continue
						if rock_map[(y + dy) * sz.x + (x + dx)] != 0:
							ok = false
							break
					if not ok:
						break
			if ok:
				candidates.append(Vector2i(x, y))
	var mouths := {}
	var spotted := {}
	var rev := 0
	var found_sloped := not want_sloped
	var local_variants := seen_variants.duplicate()
	var remaining := candidates.duplicate()
	while not remaining.is_empty() and mouths.size() < max_mouths:
		var cur := Vector2(w.snapshot().player.position) / UNIT
		var best_i := 0
		var best_pri := 9
		var best_d := INF
		for i in remaining.size():
			var c: Vector2i = remaining[i]
			var pri := 2
			if not found_sloped and sloped_map[c.y * sz.x + c.x] != 0:
				pri = 0
			elif local_variants.size() < 4 and not local_variants.has(LandView.variant(c)):
				pri = 1
			var d := cur.distance_squared_to(Vector2(c.x + 0.5, c.y + 1.4))
			if pri < best_pri or (pri == best_pri and d < best_d):
				best_pri = pri
				best_d = d
				best_i = i
		var cand: Vector2i = remaining[best_i]
		remaining.remove_at(best_i)
		if mouths.has(cand):
			continue
		# Walk toward south of `cand` in <= 42 m hops, checking #386 afar no-leak along the way.
		var approach := Vector2(cand.x + 0.5, cand.y + 1.4)
		for _hop in 10:
			var here := Vector2(w.snapshot().player.position) / UNIT
			var dist := here.distance_to(approach)
			var wp := approach if dist <= 45.0 else _walkable_near(w, here.move_toward(approach, 42.0), edge, sz)
			if w.move_to(Vector2i(roundi(wp.x * UNIT), roundi(wp.y * UNIT))) != "":
				break
			for _k in 76:
				w.advance(250000)
				if (_k & 3) == 3 and w.snapshot().player.destination == null:
					break
			var scanned := _scan_delta(w, seed_id, rev, mouths, spotted, max_mouths)
			if scanned.has("error"):
				return scanned
			rev = scanned.rev
			var after := Vector2(w.snapshot().player.position) / UNIT
			if after.distance_to(approach) < 1.2 or after.distance_to(here) <= 1.5:
				break
		var entry: Dictionary = w.land_at(cand)
		if entry.get("feature", "") == "cave_mouth" and not entry.get("afar", false) and not mouths.has(cand):
			mouths[cand] = entry
			var err := _check_mouth_walking(w, cand, seed_id)
			if err != "":
				return {"error": err}
		for m: Vector2i in mouths:
			local_variants[LandView.variant(m)] = true
			if sloped_map[m.y * sz.x + m.x] != 0:
				found_sloped = true
	return {"mouths": mouths}


## Checks walking into `cell` from the south, stair availability, solid rock on the 8
## surrounding outcrop cells, all 16 walkable ring cells around the 3x3 outcrop, and nearby
## blocking cells stopping a walker outside them.
static func _check_mouth_walking(w: GocchaExplore, cell: Vector2i, seed_id: int) -> String:
	if not _sim_walk(w, Vector2(cell.x + 0.5, cell.y + 1.4), 80):
		return "seed %d mouth %s: could not walk to south approach" % [seed_id, cell]
	if not _sim_walk(w, Vector2(cell.x + 0.5, cell.y + 0.5), 20):
		return "seed %d mouth %s: blocked walking in from south" % [seed_id, cell]
	var here := Vector2(w.snapshot().player.position) / UNIT
	if Vector2i(here.floor()) != cell:
		return "seed %d mouth %s: walker stopped at %s instead of inside mouth" % [seed_id, cell, here]
	if not w.stairs_snapshot().available:
		return "seed %d mouth %s: stairs not available inside mouth" % [seed_id, cell]
	# Step back off the mouth onto the south approach before testing the 8 solid outcrop rock
	# cells and the 16 walkable ring cells around the 3x3 outcrop.
	_sim_walk(w, Vector2(cell.x + 0.5, cell.y + 1.4), 24)
	if w.stairs_snapshot().return_at != null:
		return "seed %d mouth %s: standing on mouth center descended unexpectedly" % [seed_id, cell]
	var t_out := w.terrain(cell + Vector2i(-2, -3), Vector2i(5, 5))
	var gnames_o: PackedStringArray = t_out.ground_names
	var ground_o: PackedByteArray = t_out.ground
	for dy in range(-3, 2):
		for dx in range(-2, 3):
			var nc := cell + Vector2i(dx, dy)
			var is_rock := CaveMouth.OUTCROP_CELLS.has(Vector2i(dx, dy))
			var gname := gnames_o[ground_o[(dy + 3) * 5 + (dx + 2)]]
			if is_rock:
				if gname != "rock":
					return "seed %d mouth %s: outcrop cell %s is %s instead of rock" % [seed_id, cell, nc, gname]
			elif dx != 0 or dy != 0:
				if w.move_to(Vector2i(roundi((nc.x + 0.5) * UNIT), roundi((nc.y + 0.5) * UNIT))) != "":
					return "seed %d mouth %s: walkable ring cell %s refused move_to" % [seed_id, cell, nc]
	# Verify walking toward one of the solid outcrop rock cells stops outside it.
	var rock_check := cell + Vector2i(1, 0)
	if w.move_to(Vector2i(roundi((rock_check.x + 0.5) * UNIT), roundi((rock_check.y + 0.5) * UNIT))) == "":
		for _k in 20:
			w.advance(250000)
			if w.snapshot().player.destination == null:
				break
		var stopped := Vector2(w.snapshot().player.position) / UNIT
		if Vector2i(stopped.floor()) == rock_check:
			return "seed %d mouth %s: walker entered solid outcrop rock %s" % [seed_id, cell, rock_check]
	# Return back beside the mouth on the walkable ring so the next sweep step stays on open ground.
	_sim_walk(w, Vector2(cell.x + 0.5, cell.y + 1.4), 24)
	return ""


## Across multiple generated lands and every mouth discovered on them: drawn rock stays strictly
## in the mouth cell, agrees with walkable vs blocking cells around it, sits on the real terrain
## slope without floating or lying across the way in, opens only the mouth cell's ground, and
## carries the walker's feet on the drawn trodden treads.
func _generated_lands_agree_with_walkers_and_slopes() -> String:
	var seen_variants := {}
	for seed_id in SEEDS:
		var made: Variant = _make_world(seed_id)
		if made is String:
			return "seed %d: %s" % [seed_id, made]
		var w: GocchaExplore = made
		var want_mouths := 2 if (seen_variants.size() >= 3 and _tested_sloped > 0) else 3
		var swept := _sweep_and_check_walkers(w, seed_id, want_mouths, _tested_sloped == 0, seen_variants)
		if swept.has("error"):
			return swept.error
		var mouths: Dictionary = swept.mouths
		if mouths.is_empty():
			return "seed %d: discovered no cave mouths" % seed_id
		# Attach the real exploration scene to verify drawn meshes, open pit, and treads at every mouth.
		var drive := Driver.new(self, w)
		drive.view.get_node("JourneySave").path = _saves.get_current_dir().path_join("seed_%d" % seed_id)
		drive.frame(0.0)
		var err := ""
		for cell: Vector2i in mouths:
			var entry: Dictionary = w.land_at(cell)
			if entry.get("feature", "") != "cave_mouth":
				err = "seed %d mouth %s disappeared from land_at" % [seed_id, cell]
				break
			var c4: Vector4i = entry.corners
			var variant := LandView.variant(cell)
			seen_variants[variant] = true
			if c4.x != c4.y or c4.x != c4.z or c4.x != c4.w:
				_tested_sloped += 1
			var center3 := Vector3(cell.x + 0.5, 0.0, cell.y + 0.5)
			drive.view.terrain.show_around(center3, center3)
			if not DrawnGround.open(drive.view, cell):
				err = "seed %d mouth %s left terrain ground drawn over the pit" % [seed_id, cell]
				break
			for side: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				if DrawnGround.triangles(drive.view.terrain, cell + side).is_empty():
					err = "seed %d mouth %s opened neighbor ground %s" % [seed_id, cell, cell + side]
					break
			# Known mouth suppresses generic terrain ridges on all 8 outcrop cells and exposes
			# see-through Standing from every outcrop cell.
			for off: Vector2i in CaveMouth.OUTCROP_CELLS:
				var rc := cell + off
				if not drive.view.terrain._placed(rc).is_empty():
					err = "seed %d mouth %s left generic rock ridge on outcrop cell %s" % [seed_id, cell, rc]
					break
				var st: Variant = drive.view.land.standing(rc)
				if st == null or st.cell != cell:
					err = "seed %d mouth %s outcrop cell %s missing see-through standing" % [seed_id, cell, rc]
					break
			if err != "":
				break
			var node := drive.view.land.get_node_or_null("Cell_%d_%d" % [cell.x, cell.y]) as MeshInstance3D
			if node == null or node.mesh == null:
				err = "seed %d mouth %s has no drawn mesh" % [seed_id, cell]
				break
			var gname_cell: String = entry.get("ground", "grass")
			var skey := _shape_key(c4, variant, gname_cell)
			if not _checked_shapes.has(skey):
				var inv_err := _check_mesh_invariants(node.mesh, c4, variant, gname_cell)
				if inv_err != "":
					err = "seed %d mouth %s: %s" % [seed_id, cell, inv_err]
					break
				_checked_shapes[skey] = true
			var feet: Vector3 = drive.view.land.on_ground(center3, Vector3.INF)
			var drawn_y := _carried(DrawnGround.upward_faces(node), feet)
			var min_h := mini(mini(c4.x, c4.y), mini(c4.z, c4.w)) * STEP
			if not is_finite(drawn_y) or absf(drawn_y - feet.y) > 0.005 or feet.y > min_h - 0.1:
				err = "seed %d mouth %s feet=%.3f drawn=%.3f min_h=%.3f" % [seed_id, cell, feet.y, drawn_y, min_h]
				break
			_tested_mouths += 1
		await drive.dispose()
		if err != "":
			return err
		if seed_id == SEEDS[0] and _interactive_world == null and not mouths.is_empty():
			var here := Vector2(w.snapshot().player.position) / UNIT
			var nearest: Vector2i = mouths.keys()[0]
			var best_d := here.distance_squared_to(Vector2(nearest) + Vector2(0.5, 0.5))
			for m: Vector2i in mouths:
				var d := here.distance_squared_to(Vector2(m) + Vector2(0.5, 0.5))
				if d < best_d:
					best_d = d
					nearest = m
			_interactive_world = w
			_interactive_cell = nearest
	if _tested_mouths < 6:
		return "only tested %d generated cave mouths across %s" % [_tested_mouths, SEEDS]
	if seen_variants.size() < 4:
		return "only saw %d of 4 variants across generated lands" % seen_variants.size()
	if _tested_sloped == 0:
		return "no sloped cave mouth was tested across generated lands"
	return ""


## Attaches the exploration scene to the already-discovered mouth on seed 7 (or discovers one
## if called standalone), positioned right beside it (<= 8 m away).
func _open_interactive_mouth() -> String:
	if _drive != null and is_instance_valid(_drive.view):
		await _drive.dispose()
		_drive = null
	var w := _interactive_world
	var mouth := _interactive_cell
	if w == null or mouth.x < 0:
		var made: Variant = _make_world(7)
		if made is String:
			return made
		w = made
		var swept := _sweep_and_check_walkers(w, 7, 1)
		if swept.has("error"):
			return swept.error
		var mouths: Dictionary = swept.mouths
		if mouths.is_empty():
			return "no cave mouth found on seed 7"
		mouth = mouths.keys()[0]
		_interactive_world = w
		_interactive_cell = mouth
	if not _sim_walk(w, Vector2(mouth.x + 0.5, mouth.y + 1.25), 240):
		return "sim walk to interactive mouth %s failed" % mouth
	_drive = Driver.new(self, w)
	_drive.view.get_node("JourneySave").path = _saves.get_current_dir().path_join("interactive")
	_drive.frame(0.0)
	for _i in 6:
		_drive.frame(0.1)
	return ""


static func _carried(faces: PackedVector3Array, feet: Vector3) -> float:
	var near := INF
	for dz: float in [-StairView.STRIDE, 0.0, StairView.STRIDE]:
		for h: float in DrawnGround.heights_under(faces, Vector2(feet.x, feet.z + dz)):
			if absf(h - feet.y) < absf(near - feet.y):
				near = h
	return near


static func _walk_world(drive: Driver, goal: Vector2, limit_s: float) -> String:
	var view := drive.view
	var target := Vector3(goal.x, 0.0, goal.y)
	if not view.port.move_to(view.land.on_ground(target, target)):
		return "move_to refused for %s: %s" % [goal, view.port.last_refusal]
	var elapsed := 0.0
	drive.frame(0.25)
	while view.port.snapshot.player.destination != null and elapsed < limit_s:
		drive.frame(0.25)
		elapsed += 0.25
	return "" if drive.here().distance_to(goal) < 1.0 else "stopped at %s on way to %s" % [drive.here(), goal]


## Across all 8 turns of the camera (0..315 deg): clicking the drawn rock or the pit identifies
## STAIRS with way "cave_mouth", left-click orders move_to onto the mouth, right-click opens
## WorldMenu with "岩穴" / "岩穴へ下りる", and a ray clear above the low rock hits ground behind.
func _all_camera_turns_pick_click_menu_and_clear_above() -> String:
	var open_err := await _open_interactive_mouth()
	if open_err != "":
		return open_err
	var cell := _interactive_cell
	var entry: Dictionary = _drive.view.port.land_at(cell)
	var c4: Vector4i = entry.corners
	var base := mini(mini(c4.x, c4.y), mini(c4.z, c4.w)) * STEP
	var node := _drive.view.land.get_node_or_null("Cell_%d_%d" % [cell.x, cell.y]) as MeshInstance3D
	if node == null or node.mesh == null:
		return "no drawn mesh at %s" % cell
	var faces: PackedVector3Array = node.global_transform * node.mesh.get_faces()
	var max_rock_y := -INF
	var cell_peaks: Dictionary[Vector2i, Vector3] = {}
	for i in range(0, faces.size(), 3):
		var mid := (faces[i] + faces[i + 1] + faces[i + 2]) / 3.0
		if mid.y > max_rock_y:
			max_rock_y = mid.y
		if mid.y > base + 0.16:
			var fc := Vector2i(floori(mid.x), floori(mid.z))
			if not cell_peaks.has(fc) or mid.y > (cell_peaks[fc] as Vector3).y:
				cell_peaks[fc] = mid
	if cell_peaks.is_empty():
		return "no rock triangles above ground at %s" % cell
	var probe_pts: Array[Vector3] = []
	for fc: Vector2i in cell_peaks:
		probe_pts.append(cell_peaks[fc])
	var cam: Camera3D = _drive.view.camera
	var pointer: WorldPointer = _drive.view.pointer
	var pick := Picking.new()
	var viewport_rect := root.get_visible_rect()
	var ring_stands: Array[Vector2] = [
		Vector2(cell.x + 0.5, cell.y + 1.45),
		Vector2(cell.x + 2.45, cell.y + 0.5),
		Vector2(cell.x + 2.45, cell.y - 1.5),
		Vector2(cell.x + 0.5, cell.y - 2.45),
		Vector2(cell.x - 1.45, cell.y - 1.5),
		Vector2(cell.x - 1.45, cell.y + 0.5),
	]
	var outcrop_mid := Vector2(cell.x + 0.5, cell.y - 0.5)
	var picked_outcrop_cells := {}
	for turn in 8:
		# Stand on the walkable 1-cell ring around the 3x3 outcrop, to the side of the camera ray,
		# so the player's own figure never stands between the camera and the outcrop.
		var side_dir := Vector2(sin(deg_to_rad(turn * 45.0 + 90.0)), cos(deg_to_rad(turn * 45.0 + 90.0)))
		var stand := ring_stands[0]
		var best_dot := -INF
		for cand: Vector2 in ring_stands:
			var d := (cand - outcrop_mid).normalized().dot(side_dir)
			if d > best_dot:
				best_dot = d
				stand = cand
		cam.yaw = turn * 45.0
		cam.pitch = 42.0
		cam.distance = 10.0
		var stand_err := _walk_world(_drive, stand, 15.0)
		if stand_err != "":
			return "turn %d stand %s failed: %s" % [turn, stand, stand_err]
		# Let any see-through fade from walking past the outcrop settle before picking.
		for _f in 6:
			_drive.frame(0.1)
		# Find visible drawn rock pixels across the outcrop (and verify every outcrop cell picks
		# STAIRS / cave_mouth when pointed at).
		var rock_px := Vector2.INF
		for pt in probe_pts:
			var pt_cell := Vector2i(floori(pt.x), floori(pt.z))
			if is_finite(rock_px.x) and (pt_cell == cell or picked_outcrop_cells.has(pt_cell)):
				continue
			if cam.is_position_behind(pt):
				continue
			var px := cam.unproject_position(pt)
			if not viewport_rect.grow(-8.0).has_point(px):
				continue
			var from := cam.project_position(px, cam.near)
			var along := cam.project_ray_normal(px)
			var dist := pick.distance(node.mesh, node.global_transform, from, along)
			if is_finite(dist):
				var hit := from + along * dist
				if hit.y > base + 0.15:
					var ground_hit := DrawnHit.under(_drive.view.terrain, cam, px)
					if ground_hit.is_empty() or dist < ground_hit.along:
						var hit_cell := Vector2i(floori(hit.x), floori(hit.z))
						if not is_finite(rock_px.x):
							rock_px = px
						if hit_cell != cell and not picked_outcrop_cells.has(hit_cell):
							var at_side := pointer.at(px)
							if at_side.get("kind") != WorldPointer.STAIRS or at_side.get("way") != "cave_mouth":
								return "turn %d: outcrop cell %s click gave %s instead of cave_mouth" % [turn, hit_cell, at_side]
							picked_outcrop_cells[hit_cell] = true
		if not is_finite(rock_px.x):
			return "turn %d: could not find visible rock pixel of mouth %s" % [turn, cell]
		# 1. WorldPointer.at() on drawn rock identifies STAIRS / cave_mouth.
		var at_rock := pointer.at(rock_px)
		if at_rock.get("kind") != WorldPointer.STAIRS or at_rock.get("way") != "cave_mouth":
			return "turn %d: rock click gave %s instead of cave_mouth stairs" % [turn, at_rock]
		# 2. WorldPointer.at() on the dark pit centre identifies STAIRS / cave_mouth.
		var pit_pt := Vector3(cell.x + 0.5, base, cell.y + 0.55)
		var pit_px := cam.unproject_position(pit_pt)
		if viewport_rect.has_point(pit_px):
			var at_pit := pointer.at(pit_px)
			if at_pit.get("kind") != WorldPointer.STAIRS or at_pit.get("way") != "cave_mouth":
				return "turn %d: pit click gave %s instead of cave_mouth stairs" % [turn, at_pit]
		# 3. Clear ray 0.30 m above the highest rock vertex must miss the mouth and hit ground behind.
		var over_pt := Vector3(cell.x + 0.5, max_rock_y + 0.30, cell.y + 0.25)
		var over_px := cam.unproject_position(over_pt)
		if viewport_rect.has_point(over_px):
			var over_from := cam.project_position(over_px, cam.near)
			var over_along := cam.project_ray_normal(over_px)
			if not is_finite(pick.distance(node.mesh, node.global_transform, over_from, over_along)):
				var at_over := pointer.at(over_px)
				if at_over.get("kind") == WorldPointer.STAIRS and at_over.get("way") == "cave_mouth":
					return "turn %d: ray clear above low rock still hit cave_mouth (%s)" % [turn, at_over]
		# 4. Right-click opens WorldMenu with "岩穴" / "岩穴へ下りる".
		_drive.click(MOUSE_BUTTON_RIGHT, rock_px)
		if not _drive.view.menu.is_open():
			return "turn %d: right-click on rock did not open WorldMenu" % turn
		var target_way: String = _drive.view.menu.target.get("way", "")
		if target_way != "cave_mouth":
			return "turn %d: WorldMenu target was %s, expected cave_mouth" % [turn, _drive.view.menu.target]
		if WorldMenu.WAYS["cave_mouth"][0] != "岩穴" or WorldMenu.WAYS["cave_mouth"][1] != "岩穴へ下りる":
			return "WorldMenu cave_mouth wording changed: %s" % [WorldMenu.WAYS["cave_mouth"]]
		_drive.tap(KEY_ESCAPE)
		_drive.frame(0.0)
		# 5. Left-click on drawn rock orders move_to inside the mouth cell.
		var issued: Array = _drive.view.port.issued
		var before_count := issued.size()
		_drive.click(MOUSE_BUTTON_LEFT, rock_px)
		if issued.size() == before_count or issued.back()[0] != "move_to":
			return "turn %d: left-click on rock issued no move_to" % turn
		var asked := Vector2(issued.back()[1]) / UNIT
		if Vector2i(asked.floor()) != cell:
			return "turn %d: left-click on rock aimed at %s instead of mouth %s" % [turn, asked, cell]
		_tested_turns += 1
	if picked_outcrop_cells.size() < CaveMouth.OUTCROP_CELLS.size():
		return "only picked %d of %d outcrop cells across 8 turns: %s" % [
			picked_outcrop_cells.size(), CaveMouth.OUTCROP_CELLS.size(), picked_outcrop_cells.keys()]
	# Undiscovered cave mouth's surrounding rock cells still draw generic terrain ridges and
	# never appear on the map (zero leak).
	var fresh_made: Variant = _make_world(7)
	if fresh_made is String:
		return fresh_made
	var fresh_port := Port.new(fresh_made)
	var fresh_land := ChartLand.new()
	fresh_land.begin(fresh_port.area_size())
	fresh_land.learn(fresh_port.observe())
	fresh_land.make(fresh_port)
	for place: ChartMarks.Place in ChartMarks.places(fresh_port.snapshot, fresh_port.objects, fresh_land):
		if place.kind == "rock_cave":
			return "unseen cave mouth leaked onto the map at %s" % place.at
	var fresh_drive := Driver.new(self, fresh_made)
	fresh_drive.view.get_node("JourneySave").path = _saves.get_current_dir().path_join("unseen_ridge")
	fresh_drive.frame(0.0)
	var unseen_mid := Vector3(cell.x + 0.5, 0.0, cell.y - 0.5)
	fresh_drive.view.terrain.show_around(unseen_mid, unseen_mid)
	for off: Vector2i in CaveMouth.OUTCROP_CELLS:
		if fresh_drive.view.terrain._placed(cell + off).is_empty():
			await fresh_drive.dispose()
			return "undiscovered mouth outcrop cell %s missing generic rock ridge" % (cell + off)
	await fresh_drive.dispose()
	return ""


func _stairs_key(unicode: int) -> void:
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.physical_keycode = KEY_COMMA if unicode == 60 else KEY_PERIOD
		key.shift_pressed = true
		key.unicode = unicode
		key.pressed = pressed
		root.push_input(key)
	_drive.frame(0.0)


## Standing on the mouth offers walked steps without a key hint, `>` / `<` still work, and
## left-clicking either end walks across the steps and ends on the other floor without any key.
func _stair_descends_to_rock_cave_and_returns() -> String:
	var cell := _interactive_cell
	var err := _walk_world(_drive, Vector2(cell.x + 0.5, cell.y + 0.5), 15.0)
	if err != "":
		return "walk into mouth %s failed: %s" % [cell, err]
	_drive.frame(0.0)
	if not _drive.view.port.stairs.available or _drive.view.port.way_at_hand() != "cave_mouth":
		return "stairs not offered as cave_mouth on %s: %s" % [cell, _drive.view.port.stairs]
	if not _drive.view.port.stairs.get("walk_in", false):
		return "cave_mouth stairs missing walk_in flag: %s" % _drive.view.port.stairs
	if _drive.view._status.text.contains("岩穴へ下りる") or _drive.view._status.text.contains(">"):
		return "unexpected key hint shown on walked cave mouth: %s" % _drive.view._status.text
	_stairs_key(62)
	_drive.frame(0.1)
	if not _drive.view.port.is_below():
		return "did not descend into cave at %s: %s" % [cell, _drive.view.port.last_refusal]
	if _drive.view.port.stairs.place != "rock_cave":
		return "descended into %s instead of rock_cave" % _drive.view.port.stairs.place
	if _drive.view.port.stairs.return_at == null:
		return "missing return_at inside rock_cave"
	if not _drive.view.port.stairs.get("walk_in", false):
		return "inside rock_cave steps missing walk_in flag: %s" % _drive.view.port.stairs
	if _drive.view._status.text.contains("地上へ戻る") or _drive.view._status.text.contains("<"):
		return "unexpected key hint shown on walked inside steps: %s" % _drive.view._status.text
	_stairs_key(60)
	_drive.frame(0.1)
	if _drive.view.port.is_below():
		return "did not return from rock_cave: %s" % _drive.view.port.last_refusal
	if Vector2i(_drive.here().floor()) != cell:
		return "returned to %s instead of mouth %s" % [_drive.here(), cell]
	var node := _drive.view.land.get_node_or_null("Cell_%d_%d" % [cell.x, cell.y]) as MeshInstance3D
	if node == null or node.mesh == null:
		return "mouth mesh missing after returning from rock_cave"
	if not DrawnGround.open(_drive.view, cell):
		return "mouth pit ground closed after returning from rock_cave"
	# Left-clicking the cave mouth from south walks down and ends inside without any key.
	err = _walk_world(_drive, Vector2(cell.x + 0.5, cell.y + 1.35), 15.0)
	if err != "":
		return "step back south failed: %s" % err
	var cam: Camera3D = _drive.view.camera
	cam.reset()
	_drive.frame(0.0)
	var c4: Vector4i = _drive.view.port.land_at(cell).corners
	var base := mini(mini(c4.x, c4.y), mini(c4.z, c4.w)) * STEP
	var click_px := cam.unproject_position(Vector3(cell.x + 0.5, base, cell.y + 0.55))
	_drive.click(MOUSE_BUTTON_LEFT, click_px)
	for _i in 60:
		_drive.frame(0.1)
		if _drive.view.port.is_below() and _drive.view.port.snapshot.player.destination == null:
			break
	if not _drive.view.port.is_below() or _drive.view.port.stairs.place != "rock_cave":
		return "left-click on cave mouth did not end inside rock_cave (here=%s)" % _drive.here()
	# Left-clicking the inside steps from north walks up and ends outside on the same mouth.
	var landing := Vector2(_drive.view.port.stairs.return_at) / UNIT
	err = _walk_world(_drive, landing + Vector2(0.0, -1.1), 15.0)
	if err != "":
		return "walk north inside cave failed: %s" % err
	cam.reset()
	_drive.frame(0.0)
	var step_px := cam.unproject_position(Vector3(landing.x, 0.25, landing.y))
	_drive.click(MOUSE_BUTTON_LEFT, step_px)
	for _i in 60:
		_drive.frame(0.1)
		if not _drive.view.port.is_below() and _drive.view.port.snapshot.player.destination == null:
			break
	if _drive.view.port.is_below() or Vector2i(_drive.here().floor()) != cell:
		return "left-click on inside cave steps did not return to mouth %s (here=%s below=%s)" % [
			cell, _drive.here(), _drive.view.port.is_below()]
	return ""


## Unseen cave mouths never appear on the map; seen ones appear as "岩穴" ("rock_cave"). Leaving
## sight keeps the mouth drawn under memory.gdshader at memory == 1.0 with its pit open and
## pointer still identifying "cave_mouth".
func _map_and_memory_grey() -> String:
	# 1. Behind an unseen cave mouth (surrounding Ground::Rock cells visible, mouth hidden):
	#    all 8 rock cells stay plain terrain ridges (unsuppressed, not mapped to a mouth).
	var hill_cells := World.meadow(Vector2i(16, 16))
	var hill_mouth := Vector2i(8, 8)
	for off: Vector2i in CaveMouth.OUTCROP_CELLS:
		hill_cells[hill_mouth + off].ground = "rock"
	var hill_drive := Driver.new(self, World.new(hill_cells, Vector2(8.5, 4.5)))
	hill_drive.frame(0.0)
	for off: Vector2i in CaveMouth.OUTCROP_CELLS:
		var rc := hill_mouth + off
		if hill_drive.view.terrain._suppressed_rock.has(rc):
			await hill_drive.dispose()
			return "unseen cave mouth suppressed plain rock ridge at %s" % rc
		if hill_drive.view.land._mouth_cells.has(rc):
			await hill_drive.dispose()
			return "unseen cave mouth mapped rock cell %s before mouth was noticed" % rc
	await hill_drive.dispose()
	# 2. On our explored world, the seen mouth appears on Chart as "rock_cave" ("岩穴").
	var cell := _interactive_cell
	var chart_land: ChartLand = _drive.view.chart.land
	chart_land.learn(_drive.view.port.known_land())
	chart_land.make(_drive.view.port)
	if not chart_land.seen(cell):
		return "seen mouth %s is not marked seen on ChartLand" % cell
	if chart_land._known[cell.y * chart_land.size.x + cell.x] != ChartLand.FEATURES["cave_mouth"]:
		return "ChartLand did not record cave_mouth feature at %s" % cell
	var found_mark := false
	for place: ChartMarks.Place in ChartMarks.places(_drive.view.port.snapshot, _drive.view.port.objects, chart_land):
		if place.kind == "rock_cave" and place.at.distance_to(Vector2(cell) + Vector2(0.5, 0.5)) < 0.01:
			found_mark = true
			break
	if not found_mark or ChartMarks.KINDS.get("rock_cave", "") != "岩穴":
		return "ChartMarks missing rock_cave (岩穴) mark for seen mouth %s" % cell
	# 3. Walk out of sight immediately behind the solid 3x3 rock outcrop on the walkable ring.
	var left_sight := false
	for behind: Vector2 in [
		Vector2(cell.x + 0.5, cell.y - 2.45),
		Vector2(cell.x - 1.45, cell.y - 2.45),
		Vector2(cell.x + 2.45, cell.y - 2.45),
	]:
		if _walk_world(_drive, behind, 15.0) == "" and not _drive.view.port.land_at(cell).get("visible", true):
			left_sight = true
			break
	if not left_sight:
		for dist: float in [6.0, 14.0, 28.0]:
			for i in 8:
				var angle := i * PI / 4.0
				var far := Vector2(cell.x + 0.5, cell.y + 0.5) + Vector2(cos(angle), sin(angle)) * dist
				if _walk_world(_drive, far, maxf(15.0, dist * 0.6)) == "" and not _drive.view.port.land_at(cell).get("visible", true):
					left_sight = true
					break
			if left_sight:
				break
	if not left_sight:
		return "could not walk out of sight of mouth %s" % cell
	# Advance past GRACE + DIM so memory filter settles to 1.0.
	for _i in 20:
		_drive.frame(0.25)
	var node := _drive.view.land.get_node_or_null("Cell_%d_%d" % [cell.x, cell.y]) as MeshInstance3D
	if node == null or node.mesh == null:
		return "remembered mouth %s vanished out of sight" % cell
	if node.get_meta("visible"):
		return "remembered mouth %s still has visible meta true" % cell
	var overlay := node.material_overlay as ShaderMaterial
	if overlay == null or overlay.shader != LandView.MEMORY:
		return "remembered mouth %s does not use LandView.MEMORY overlay" % cell
	var mem: float = overlay.get_shader_parameter("memory")
	if absf(mem - 1.0) > 0.01:
		return "remembered mouth %s memory=%.3f, expected 1.0" % [cell, mem]
	if not DrawnGround.open(_drive.view, cell):
		return "remembered mouth %s closed its ground pit out of sight" % cell
	# Pan the free camera back to the remembered mouth and verify pointer & menu still name cave_mouth.
	var c4: Vector4i = _drive.view.port.land_at(cell).corners
	var base := mini(mini(c4.x, c4.y), mini(c4.z, c4.w)) * STEP
	var cam: Camera3D = _drive.view.camera
	var aim := Vector3(cell.x + 0.5, base + 0.35, cell.y + 0.22)
	cam.attached = false
	cam.look = Vector3(cell.x + 0.5, base, cell.y + 0.5)
	cam.yaw = 0.0
	cam.pitch = 42.0
	cam.distance = 12.0
	_drive.frame(0.0)
	var px := cam.unproject_position(aim)
	if cam.is_position_behind(aim) or not root.get_visible_rect().grow(-8.0).has_point(px):
		return "could not frame remembered mouth %s to verify pointer (px=%s)" % [cell, px]
	var at_mem: Dictionary = _drive.view.pointer.at(px)
	if at_mem.get("kind") != WorldPointer.STAIRS or at_mem.get("way") != "cave_mouth":
		return "remembered mouth %s pointer gave %s instead of cave_mouth" % [cell, at_mem]
	_drive.click(MOUSE_BUTTON_RIGHT, px)
	if not _drive.view.menu.is_open() or _drive.view.menu.target.get("way", "") != "cave_mouth":
		return "remembered mouth %s right-click menu gave %s" % [cell, _drive.view.menu.target]
	_drive.tap(KEY_ESCAPE)
	_drive.frame(0.0)
	return ""
