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
const SEEDS: Array[int] = [7, 1, 2]
## Walkable cell height difference limit (crates/map/src/tile.rs SLOPE_LIMIT_STEPS = 1).
const SLOPE_LIMIT := 1
## Six cardinal voxel neighbors.
const SIDES: Array[Vector3i] = [
	Vector3i.LEFT, Vector3i.RIGHT, Vector3i.FORWARD, Vector3i.BACK, Vector3i.UP, Vector3i.DOWN
]

var _drive: Driver
var _interactive_cell := Vector2i(-1, -1)
var _saves := DirAccess.create_temp("cave_mouth_test")
var _tested_mouths := 0
var _tested_sloped := 0
var _tested_turns := 0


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
	for variant in 4:
		for slope in slopes:
			var err := _check_rock(CaveMouth.voxels(variant, slope, STEP))
			if err != "":
				return "variant %d on %s: %s" % [variant, slope, err]

	var grounds := ["grass", "dirt", "stone", "rock", "road"]
	for variant in 4:
		for ground: String in grounds:
			var flat := Kit.feature_mesh(
					{"feature": "cave_mouth", "corners": Vector4i(2, 2, 2, 2), "ground": ground},
					variant, STEP)
			var err := _check_mesh_invariants(flat, Vector4i(2, 2, 2, 2), variant, ground)
			if err != "":
				return err
			var form := Form.of(flat, 2 * STEP)
			if form.foot.get_surface_count() == 0:
				return "variant %d on %s lost its foot on see-through split" % [variant, ground]
		for slope in slopes:
			var c := slope + Vector4i(2, 2, 2, 2)
			var mesh := Kit.feature_mesh(
					{"feature": "cave_mouth", "corners": c, "ground": "grass"}, variant, STEP)
			var err := _check_mesh_invariants(mesh, c, variant, "grass")
			if err != "":
				return err
	return ""


static func _check_rock(rock: Dictionary) -> String:
	if rock.is_empty():
		return "no rock"
	var queue: Array[Vector3i] = []
	for at: Vector3i in rock:
		if at.x < 0 or at.x > 15 or at.z < 0 or at.z > 15:
			return "block %s lies outside the cell" % at
		if at.x >= 4 and at.x <= 11 and at.z >= 7 and at.y >= 0:
			return "block %s lies across the way in" % at
		if at.y <= 0:
			queue.append(at)
	var reached := {}
	while not queue.is_empty():
		var at: Vector3i = queue.pop_back()
		if reached.has(at) or not rock.has(at):
			continue
		reached[at] = true
		for side in SIDES:
			queue.append(at + side)
	return "" if reached.size() == rock.size() else "%d blocks float" % (rock.size() - reached.size())


## Seen from behind, the outcrop is broken into layers, not one upright plane like the back of a box:
## what one meets first lies at three depths at least, and no depth has most of it. Beside and over
## the pit no gap between its stones shows the dark, up to where its corners step down.
func _the_back_is_layered() -> String:
	for variant in 4:
		var rock := CaveMouth.voxels(variant)
		var met := {}
		var all := 0
		for x in 16:
			for y in 8:
				for z in 5:
					if rock.has(Vector3i(x, y, z)):
						met[z] = met.get(z, 0) + 1
						all += 1
						break
					if z == 4 and x >= 2 and x <= 13 and y < 3:
						return "variant %d has a gap from behind at %s" % [variant, Vector2i(x, y)]
		if met.size() < 3 or met.values().max() * 2 > all:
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
	var closed := _ground_left(corners, variant)
	for i in idxs:
		closed.append(verts[i])
	for v: Vector3 in closed:
		if v.x < -0.0001 or v.x > 1.0001 or v.z < -0.0001 or v.z > 1.0001:
			return "variant %d %s vertex %s exceeds [0, 1] cell bounds" % [variant, corners, v]
	# Every raised cell edge must be sealed up to its corner height.
	var up := [corners.x, corners.y, corners.w, corners.z]
	var edge_top := [-INF, -INF, -INF, -INF]
	for v: Vector3 in closed:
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
	# Upward faces along the south-to-centre way in must sit at the descent treads, with no rock above.
	var origin := Vector3(0.5, base + 0.012, 0.5)
	for z: float in [0.52, 0.62, 0.72, 0.82]:
		var max_y := -INF
		for t in range(0, idxs.size(), 3):
			var a := verts[idxs[t]]
			var b := verts[idxs[t + 1]]
			var c := verts[idxs[t + 2]]
			var n := (c - a).cross(b - a)
			if n.y <= 0.0:
				continue
			var hit := _point_in_tri_xz(Vector2(0.5, z), a, b, c)
			if is_finite(hit):
				max_y = maxf(max_y, hit)
		var expected := StairView.stand_height("down", origin, Vector3(0.5, 0.0, z))
		if not is_finite(max_y):
			return "variant %d %s missing tread surface at z=%.2f" % [variant, corners, z]
		if max_y > expected + 0.08:
			return "variant %d %s obstacle at z=%.2f: drawn %.3f over tread %.3f" % [
				variant, corners, z, max_y, expected]
	# Outside the opening, x 3 to 13 of 16 blocks, nothing above the ground is dark as the pit.
	for t in range(0, idxs.size(), 3):
		var mid := (verts[idxs[t]] + verts[idxs[t + 1]] + verts[idxs[t + 2]]) / 3.0
		if absf(mid.x - 0.5) > 5.0 / 16.0 + 0.001 and cols[idxs[t]].v < 0.16 \
				and mid.y > Kit.ground_height({"corners": corners}, STEP, mid.x, mid.z) + 0.02:
			return "variant %d slope %s is black beside the opening at %s" % [variant, corners, mid]
	var sunk := _sunk_beside_the_opening(closed, corners, variant)
	if sunk != "":
		return "variant %d on %s slope %s: %s" % [variant, ground, corners, sunk]
	# Lit rock triangles above local sloped ground (excluding tufts, moss, dark pit, and earth) stay neutral grey.
	var rock_tris := 0
	for t in range(0, idxs.size(), 3):
		var a := verts[idxs[t]]
		var b := verts[idxs[t + 1]]
		var c := verts[idxs[t + 2]]
		var mid := (a + b + c) / 3.0
		var gy := Kit.ground_height({"corners": corners}, STEP, clampf(mid.x, 0.0, 1.0), clampf(mid.z, 0.0, 1.0))
		if mid.y < gy + 0.08:
			continue
		if is_zero_approx(mid.x) or is_equal_approx(mid.x, 1.0) or is_zero_approx(mid.z) or is_equal_approx(mid.z, 1.0):
			continue
		var col := cols[idxs[t]]
		if col.a < 0.5 or col.v < 0.12 or (col.g > col.r + 0.04 and col.g > col.b + 0.08):
			continue
		rock_tris += 1
		if col.s > 0.12:
			return "variant %d rock face at %s is not grey: color=%s (s=%.3f)" % [variant, mid, col, col.s]
	if rock_tris < 200:
		return "variant %d had only %d lit rock triangles" % [variant, rock_tris]
	return ""


## The ground the terrain draws around the mouth, in triangles.
static func _ground_left(corners: Vector4i, variant: int) -> PackedVector3Array:
	var data := {"origin": Vector2i.ZERO, "size": Vector2i.ONE, "heights": PackedByteArray([corners.x, corners.y, corners.z, corners.w]),
			"ground": PackedByteArray([0]), "natural": PackedByteArray([0]),
			"ground_names": PackedStringArray(["grass"]), "natural_names": PackedStringArray([""])}
	var chunk := Kit.chunk(data, Rect2i(0, 0, 1, 1), STEP, {Vector2i.ZERO: CaveMouth.turf(variant)})
	var left: PackedVector3Array = (chunk.get_node("Ground") as MeshInstance3D).mesh.get_faces()
	chunk.free()
	return left


## Beside the opening the ground closes up to the rock: from straight above one meets turf, rock or
## earth there, nowhere lower than the ground of the slope. Looked at every half block.
static func _sunk_beside_the_opening(faces: PackedVector3Array, corners: Vector4i, variant: int) -> String:
	const FINE := 32
	var top := PackedFloat32Array()
	top.resize(FINE * FINE)
	top.fill(-INF)
	for t in range(0, faces.size(), 3):
		var a := faces[t]
		var b := faces[t + 1]
		var c := faces[t + 2]
		if (c - a).cross(b - a).y <= 0.0:
			continue
		var from := (Vector2(minf(a.x, minf(b.x, c.x)), minf(a.z, minf(b.z, c.z))) * FINE - Vector2(0.5, 0.5)).ceil()
		var to := (Vector2(maxf(a.x, maxf(b.x, c.x)), maxf(a.z, maxf(b.z, c.z))) * FINE - Vector2(0.5, 0.5)).floor()
		for z in range(maxi(int(from.y), 0), mini(int(to.y), FINE - 1) + 1):
			for x in range(maxi(int(from.x), 0), mini(int(to.x), FINE - 1) + 1):
				var y := _point_in_tri_xz((Vector2(x, z) + Vector2(0.5, 0.5)) / FINE, a, b, c)
				if is_finite(y):
					top[z * FINE + x] = maxf(top[z * FINE + x], y)
	var brink := PackedVector2Array()
	for at in CaveMouth.EDGE:
		brink.append(Vector2(32.0 - at.x if variant & 1 else at.x, at.y))
	for z in FINE:
		for x in FINE:
			var at := (Vector2(x, z) + Vector2(0.5, 0.5)) / FINE
			if Geometry2D.is_point_in_polygon(at * 32.0, brink):
				continue
			var ground := Kit.ground_height({"corners": corners}, STEP, at.x, at.y)
			if top[z * FINE + x] < ground - 0.04:
				return "%.2f m deep beside the opening at %s" % [ground - top[z * FINE + x], at]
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
	if w.move_to(Vector2i(roundi(goal.x * UNIT), roundi(goal.y * UNIT))) != "":
		return false
	for _k in steps:
		w.advance(250000)
		if w.snapshot().player.destination == null:
			break
	var here := Vector2(w.snapshot().player.position) / UNIT
	return here.distance_to(goal) < 1.0


## Walks every reachable eligible sector of `w` via public terrain and observation, testing each
## newly discovered cave mouth's walking & blocking agreement on the spot while right beside it.
static func _sweep_and_check_walkers(w: GocchaExplore, seed_id: int) -> Dictionary:
	var sz := w.area_size()
	var start := Vector2(w.snapshot().player.position) / UNIT
	var edge := APART / 2
	var walkable := PackedByteArray()
	walkable.resize(sz.x * sz.y)
	for ty in range(0, sz.y, 128):
		for tx in range(0, sz.x, 128):
			var size := Vector2i(mini(128, sz.x - tx), mini(128, sz.y - ty))
			var t := w.terrain(Vector2i(tx, ty), size)
			var gnames: PackedStringArray = t.ground_names
			var nnames: PackedStringArray = t.natural_names
			var g_grass := gnames.find("grass")
			var g_dirt := gnames.find("dirt")
			var n_none := nnames.find("")
			var heights: PackedByteArray = t.heights
			var ground: PackedByteArray = t.ground
			var natural: PackedByteArray = t.natural
			var row_h := size.x + 1
			for ly in size.y:
				for lx in size.x:
					var idx := ly * size.x + lx
					if (ground[idx] != g_grass and ground[idx] != g_dirt) or natural[idx] != n_none:
						continue
					var nw := heights[ly * row_h + lx]
					var ne := heights[ly * row_h + lx + 1]
					var sw := heights[(ly + 1) * row_h + lx]
					var se := heights[(ly + 1) * row_h + lx + 1]
					if absi(nw - ne) <= SLOPE_LIMIT and absi(sw - se) <= SLOPE_LIMIT \
							and absi(nw - sw) <= SLOPE_LIMIT and absi(ne - se) <= SLOPE_LIMIT:
						walkable[(ty + ly) * sz.x + (tx + lx)] = 1

	var mouths := {}
	var rev := 0
	var step := 12
	var row_idx := 0
	for y in range(edge, sz.y - edge, step):
		var xs := range(edge, sz.x - edge, step)
		if row_idx % 2 == 1:
			xs.reverse()
		row_idx += 1
		for x in xs:
			var p := Vector2(x + 0.5, y + 0.5)
			if p.distance_to(start) < 136.0:
				continue
			var target := Vector2i(-1, -1)
			for dy in [0, -3, 3, -5, 5]:
				for dx in [0, -3, 3, -5, 5]:
					var cx := clampi(x + dx, edge, sz.x - edge - 1)
					var cy := clampi(y + dy, edge, sz.y - edge - 1)
					if walkable[cy * sz.x + cx] == 1:
						target = Vector2i(cx, cy)
						break
				if target.x >= 0:
					break
			if target.x < 0 or w.has_seen(target):
				continue
			_sim_walk(w, Vector2(target.x + 0.5, target.y + 0.5), 60)
			var snap := w.snapshot()
			if snap.land_revision == rev:
				continue
			var delta := w.land(rev)
			rev = snap.land_revision
			for cell: Vector2i in delta:
				if delta[cell].feature != "cave_mouth" or mouths.has(cell) or delta[cell].get("afar", false):
					continue
				mouths[cell] = delta[cell]
				# Verify walking rules right now while standing next to this mouth.
				var err := _check_mouth_walking(w, cell, seed_id)
				if err != "":
					return {"error": err}
	return {"mouths": mouths}


## Checks walking into `cell` from the south, stair availability, all 8 walkable neighbors, and
## nearby cells that stop a walker (rock/water/tree/cliff).
static func _check_mouth_walking(w: GocchaExplore, cell: Vector2i, seed_id: int) -> String:
	if not _sim_walk(w, Vector2(cell.x + 0.5, cell.y + 1.4), 40):
		return "seed %d mouth %s: could not walk to south approach" % [seed_id, cell]
	if not _sim_walk(w, Vector2(cell.x + 0.5, cell.y + 0.5), 20):
		return "seed %d mouth %s: blocked walking in from south" % [seed_id, cell]
	var here := Vector2(w.snapshot().player.position) / UNIT
	if Vector2i(here.floor()) != cell:
		return "seed %d mouth %s: walker stopped at %s instead of inside mouth" % [seed_id, cell, here]
	if not w.stairs_snapshot().available:
		return "seed %d mouth %s: stairs not available inside mouth" % [seed_id, cell]
	# All 8 neighbors must be walkable (no drawn rock extends into them, walker not stopped).
	for dy in [-1, 0, 1]:
		for dx in [-1, 0, 1]:
			if dx == 0 and dy == 0:
				continue
			var nc := cell + Vector2i(dx, dy)
			if w.move_to(Vector2i(roundi((nc.x + 0.5) * UNIT), roundi((nc.y + 0.5) * UNIT))) != "":
				return "seed %d mouth %s: neighbor %s refused move_to" % [seed_id, cell, nc]
	# Nearby blocking cells (rock, water, tree, cliff) must stop a walker outside them and never
	# overlap the mouth or its 8 free neighbors.
	var sz := w.area_size()
	var origin := Vector2i(maxi(0, cell.x - 10), maxi(0, cell.y - 10))
	var size := Vector2i(mini(sz.x - origin.x, 21), mini(sz.y - origin.y, 21))
	var t := w.terrain(origin, size)
	var gnames: PackedStringArray = t.ground_names
	var nnames: PackedStringArray = t.natural_names
	var heights: PackedByteArray = t.heights
	var ground: PackedByteArray = t.ground
	var natural: PackedByteArray = t.natural
	var row_h := size.x + 1
	var stoppers_checked := 0
	for ly in size.y:
		for lx in size.x:
			var other := origin + Vector2i(lx, ly)
			if other == cell:
				continue
			var idx := ly * size.x + lx
			var gname := gnames[ground[idx]]
			var nname := nnames[natural[idx]]
			var nw := heights[ly * row_h + lx]
			var ne := heights[ly * row_h + lx + 1]
			var sw := heights[(ly + 1) * row_h + lx]
			var se := heights[(ly + 1) * row_h + lx + 1]
			var cliff := absi(nw - ne) > SLOPE_LIMIT or absi(sw - se) > SLOPE_LIMIT \
					or absi(nw - sw) > SLOPE_LIMIT or absi(ne - se) > SLOPE_LIMIT
			if not (cliff or gname in ["rock", "water"] or nname == "tree"):
				continue
			if other.distance_to(cell) <= 1.5:
				return "seed %d mouth %s: blocking cell %s (%s/%s cliff=%s) sits beside mouth" % [
					seed_id, cell, other, gname, nname, cliff]
			if stoppers_checked < 2:
				if w.move_to(Vector2i(roundi((other.x + 0.5) * UNIT), roundi((other.y + 0.5) * UNIT))) == "":
					for _k in 24:
						w.advance(250000)
						if w.snapshot().player.destination == null:
							break
					var stopped := Vector2(w.snapshot().player.position) / UNIT
					if Vector2i(stopped.floor()) == other:
						return "seed %d mouth %s: walker entered blocking cell %s" % [seed_id, cell, other]
				stoppers_checked += 1
	# Return back beside the mouth so the next sweep step stays near open ground.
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
		var swept := _sweep_and_check_walkers(w, seed_id)
		if swept.has("error"):
			return swept.error
		var mouths: Dictionary = swept.mouths
		if mouths.size() < 3:
			return "seed %d: discovered only %d cave mouths" % [seed_id, mouths.size()]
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
			for off: Vector3 in [Vector3.ZERO, Vector3(-1, 0, 0), Vector3(1, 0, 0), Vector3(0, 0, -1), Vector3(0, 0, 1)]:
				drive.view.terrain.show_around(center3 + off, center3 + off)
			if not DrawnGround.open(drive.view, cell):
				err = "seed %d mouth %s left terrain ground drawn over the pit" % [seed_id, cell]
				break
			for side: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				if DrawnGround.triangles(drive.view.terrain, cell + side).is_empty():
					err = "seed %d mouth %s opened neighbor ground %s" % [seed_id, cell, cell + side]
					break
			if err != "":
				break
			var node := drive.view.land.get_node_or_null("Cell_%d_%d" % [cell.x, cell.y]) as MeshInstance3D
			if node == null or node.mesh == null:
				err = "seed %d mouth %s has no drawn mesh" % [seed_id, cell]
				break
			var inv_err := _check_mesh_invariants(node.mesh, c4, variant, entry.get("ground", "grass"))
			if inv_err != "":
				err = "seed %d mouth %s: %s" % [seed_id, cell, inv_err]
				break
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
	if seen_variants.size() < 4:
		return "only saw %d of 4 variants across generated lands" % seen_variants.size()
	if _tested_sloped == 0:
		return "no sloped cave mouth was tested across generated lands"
	return ""


## Opens a fresh generated land (seed 7) and walks out until the first cave mouth enters sight,
## returning it while the walker is standing right beside it (<= 8 m away).
func _open_interactive_mouth() -> String:
	if _drive != null and is_instance_valid(_drive.view):
		await _drive.dispose()
		_drive = null
	var made: Variant = _make_world(7)
	if made is String:
		return made
	var w: GocchaExplore = made
	var sz := w.area_size()
	var start := Vector2(w.snapshot().player.position) / UNIT
	var mouth := Vector2i(-1, -1)
	var rev := 0
	var r := 142.0
	while r <= float(RADIUS) - 22.0 and mouth.x < 0:
		var n := maxi(24, ceili(TAU * r / 14.0))
		for i in n:
			var a := TAU * i / n
			var wp := start + Vector2(cos(a), sin(a)) * r
			var c := Vector2i(wp.floor())
			if c.x < 22 or c.y < 22 or c.x >= sz.x - 22 or c.y >= sz.y - 22:
				continue
			if w.move_to(Vector2i(roundi(wp.x * UNIT), roundi(wp.y * UNIT))) != "":
				continue
			for _k in 60:
				w.advance(250000)
				if w.snapshot().player.destination == null:
					break
			var snap := w.snapshot()
			if snap.land_revision != rev:
				var delta := w.land(rev)
				rev = snap.land_revision
				for cell: Vector2i in delta:
					if delta[cell].feature == "cave_mouth" and not delta[cell].get("afar", false):
						mouth = cell
						break
			if mouth.x >= 0:
				break
		r += 12.0
	if mouth.x < 0:
		return "no cave mouth found on seed 7"
	_interactive_cell = mouth
	_drive = Driver.new(self, w)
	_drive.view.get_node("JourneySave").path = _saves.get_current_dir().path_join("interactive")
	_drive.frame(0.0)
	var walk_err := _walk_world(_drive, Vector2(mouth.x + 0.5, mouth.y + 1.25), 25.0)
	if walk_err != "":
		return "walk to interactive mouth %s failed: %s" % [mouth, walk_err]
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
	var rock_pts: Array[Vector3] = []
	for i in range(0, faces.size(), 3):
		var mid := (faces[i] + faces[i + 1] + faces[i + 2]) / 3.0
		if mid.y > max_rock_y:
			max_rock_y = mid.y
		if mid.y > base + 0.22:
			rock_pts.append(mid)
	if rock_pts.is_empty():
		return "no rock triangles above ground at %s" % cell
	var cam: Camera3D = _drive.view.camera
	var pointer: WorldPointer = _drive.view.pointer
	var viewport_rect := root.get_visible_rect()
	for turn in 8:
		# Stand 1.25 m to the side of the camera ray (inside the 3x3 free ring around `cell`),
		# so the player's own figure never stands between the camera and the mouth.
		var angle := deg_to_rad(turn * 45.0 + 90.0)
		var stand := Vector2(cell.x + 0.5, cell.y + 0.5) + Vector2(sin(angle), cos(angle)) * 1.25
		var stand_err := _walk_world(_drive, stand, 15.0)
		if stand_err != "":
			return "turn %d stand %s failed: %s" % [turn, stand, stand_err]
		cam.yaw = turn * 45.0
		cam.pitch = 42.0
		cam.distance = 10.0
		_drive.frame(0.0)
		# Find a visible drawn rock pixel from this camera turn.
		var rock_px := Vector2.INF
		for pt in rock_pts:
			if cam.is_position_behind(pt):
				continue
			var px := cam.unproject_position(pt)
			if not viewport_rect.grow(-8.0).has_point(px):
				continue
			var from := cam.project_position(px, cam.near)
			var along := cam.project_ray_normal(px)
			var hit := DrawnHit.first_face(faces, from, along)
			if is_finite(hit.x) and hit.y > base + 0.15:
				var ground_hit := DrawnHit.under(_drive.view.terrain, cam, px)
				if ground_hit.is_empty() or from.distance_to(hit) < ground_hit.along:
					rock_px = px
					break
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
			if not is_finite(DrawnHit.first_face(faces, over_from, over_along).x):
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


## Walking into the mouth makes `>` descend into a rock_cave, and `<` returns to the exact same
## mouth on the surface with its pit still open and mesh still drawn.
func _stair_descends_to_rock_cave_and_returns() -> String:
	var cell := _interactive_cell
	var err := _walk_world(_drive, Vector2(cell.x + 0.5, cell.y + 0.5), 15.0)
	if err != "":
		return "walk into mouth %s failed: %s" % [cell, err]
	_drive.frame(0.0)
	if not _drive.view.port.stairs.available or _drive.view.port.way_at_hand() != "cave_mouth":
		return "stairs not offered as cave_mouth on %s: %s" % [cell, _drive.view.port.stairs]
	_stairs_key(62)
	_drive.frame(0.1)
	if not _drive.view.port.is_below():
		return "did not descend into cave at %s: %s" % [cell, _drive.view.port.last_refusal]
	if _drive.view.port.stairs.place != "rock_cave":
		return "descended into %s instead of rock_cave" % _drive.view.port.stairs.place
	if _drive.view.port.stairs.return_at == null:
		return "missing return_at inside rock_cave"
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
	return ""


## Unseen cave mouths never appear on the map; seen ones appear as "岩穴" ("rock_cave"). Leaving
## sight keeps the mouth drawn under memory.gdshader at memory == 1.0 with its pit open and
## pointer still identifying "cave_mouth".
func _map_and_memory_grey() -> String:
	# 1. Fresh world before seeing any mouth: Chart must show zero rock_cave marks.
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
	# 3. Walk out of sight (behind cover or beyond the 73 m size-based reach of a cave mouth).
	var left_sight := false
	for dist: float in [14.0, 28.0, 50.0, 80.0]:
		for i in 8:
			var angle := i * PI / 4.0
			var far := Vector2(cell.x + 0.5, cell.y + 0.5) + Vector2(cos(angle), sin(angle)) * dist
			if _walk_world(_drive, far, maxf(20.0, dist * 0.6)) == "" and not _drive.view.port.land_at(cell).get("visible", true):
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
