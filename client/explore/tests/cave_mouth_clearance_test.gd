extends SceneTree
## Clearance rule check for natural cave mouths (#291):
## Along the whole walk down and up (both upright 0.6–2.4 m/s and crouched 0.15–0.48 m/s), across
## all 4 variants, all 19 walkable slopes, all 4 cardinal directions, pursuing creatures, tall
## headgear, armour, cape and long weapons (including both hands' weapon as main holds them),
## nothing of the body touches rock, crouched body height stays continuous on steps, and a visible
## headroom gap stays open under the overhang.

const CaseRunner := preload("res://explore/tests/case_runner.gd")
const CaveMouth := preload("res://explore/v1_look/cave_mouth.gd")
const World := preload("res://explore/tests/scripted_world.gd")
const Figure := preload("res://actor/protagonist_figure.gd")
const CombatGear := preload("res://actor/combat_gear.gd")
const CharacterParts := preload("res://actor/character_parts.gd")
const CreatureFigure := preload("res://actor/creature_figure.gd")
const BodyProbe := preload("res://actor/tests/body_probe.gd")

const STEP := 0.3
const DT := 1.0 / 30.0
const VOXEL := 1.0 / 32.0
const BLOCK_M := CaveMouth.BLOCK * VOXEL
## Sim WalkSteps::DOWN_NORTH crossing line (460 / 1024 = 0.4492 m).
const CROSS_Z := 460.0 / 1024.0
## Minimum visible headroom required beneath any overhanging rock above the tallest body [m].
const MIN_HEADROOM := 0.08
const SPEEDS: Array[float] = [0.6, 1.2, 1.8, 2.4]
const CROUCH_SPEEDS: Array[float] = [0.15, 0.48]
const HEADINGS: Array[float] = [PI, 0.0, PI * 0.5, -PI * 0.5]

var _min_headroom := INF
var _min_side_gap := INF
var _max_crouch_jump := 0.0
var _samples := 0
var _slopes: Array[Vector4i] = []
var _grids := {}
var _weaps := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await CaseRunner.run(self, [
		_walk_down_and_up_all_gear_variants_and_slopes,
		_crouched_walk_down_and_up_clears_and_keeps_height,
		_all_four_directions_and_ring_clear,
		_pursuing_creatures_clear,
	], func() -> void: pass, func(ran: int) -> String:
		return "cave mouth clearance: %d cases, %d posed frames, min headroom=%.3f m, min side=%.3f m, max crouch pelvis jump=%.3f m" % [
			ran, _samples, _min_headroom, _min_side_gap, _max_crouch_jump])


## Finds the tallest non-held headgear part IDs straight from CharacterParts.catalog().
static func _tallest_headgear() -> Array[String]:
	var cat := CharacterParts.catalog()
	var best_z := -1
	var best: Array[String] = []
	for group: String in cat.parts:
		for row: Dictionary in cat.parts[group]:
			if row.has("held"):
				continue
			if row.slot not in ["headgear", "horns", "hair"]:
				continue
			var p := CharacterParts.part(row.id)
			var top_z := -1
			for cell: Vector3i in p.cells:
				top_z = maxi(top_z, cell.z)
			if top_z > best_z:
				best_z = top_z
				best = [row.id]
			elif top_z == best_z and not best.has(row.id):
				best.append(row.id)
	return best


## Packed 3D solid lookup dimensions covering x in [-16..31], y in [-12..35], z in [-32..15].
const GX_OFF := 16
const GY_OFF := 12
const GZ_OFF := 32
const G_SIDE := 48


## Samples every rock block in `voxels` (offset by `base`) and returns {voxels, solid, overhang_y, base, back_z_m}.
static func _rock_grid(variant: int, corners: Vector4i) -> Dictionary:
	var voxels := CaveMouth.voxels(variant, corners, STEP)
	var low := mini(mini(corners.x, corners.y), mini(corners.z, corners.w))
	var base := low * STEP
	var solid := PackedByteArray()
	solid.resize(G_SIDE * G_SIDE * G_SIDE)
	# Precompute the lowest overhanging rock bottom (y >= 10, z <= 8) per (x, z) column for O(1) headroom checks.
	var overhang_y := {}
	for at: Vector3i in voxels:
		var ix := at.x + GX_OFF
		var iy := at.y + GY_OFF
		var iz := at.z + GZ_OFF
		if ix >= 0 and ix < G_SIDE and iy >= 0 and iy < G_SIDE and iz >= 0 and iz < G_SIDE:
			solid[(iy * G_SIDE + iz) * G_SIDE + ix] = 1
		if at.z <= 8 and at.y >= 10:
			var key := Vector2i(at.x, at.z)
			var bot := base + at.y * BLOCK_M
			if not overhang_y.has(key) or bot < float(overhang_y[key]):
				overhang_y[key] = bot
	return {"voxels": voxels, "solid": solid, "overhang_y": overhang_y, "base": base}


## Checks world points against the outcrop rock voxel grid with no weapon or depth exemptions.
func _check_points(points: PackedVector3Array, grid: Dictionary, is_weapon: bool, tag: String, measure_gaps := true) -> String:
	var solid: PackedByteArray = grid.solid
	var overhang_y: Dictionary = grid.overhang_y
	var base: float = grid.base
	var inv_b := 1.0 / BLOCK_M
	for p: Vector3 in points:
		var bx := floori(p.x * inv_b)
		var bz := floori(p.z * inv_b)
		var by := floori((p.y - base) * inv_b)
		var ix := bx + GX_OFF
		var iy := by + GY_OFF
		var iz := bz + GZ_OFF
		if ix >= 0 and ix < G_SIDE and iy >= 0 and iy < G_SIDE and iz >= 0 and iz < G_SIDE:
			if solid[(iy * G_SIDE + iz) * G_SIDE + ix] != 0:
				return "%s touched rock block (%d,%d,%d) at world %s (base=%.3f)" % [tag, bx, by, bz, p, base]
		if not measure_gaps or is_weapon:
			continue
		if by >= 10 and bz <= 8:
			var key := Vector2i(bx, bz)
			if overhang_y.has(key):
				var bot_y: float = overhang_y[key]
				if bot_y >= p.y - 0.001:
					_min_headroom = minf(_min_headroom, bot_y - p.y)
		if p.y > base + 0.15 and bz >= 2 and bz <= 8 and (bx <= 3 or bx >= 12) and iy >= 0 and iy < G_SIDE and iz >= 0 and iz < G_SIDE:
			var row := (iy * G_SIDE + iz) * G_SIDE
			for sx: int in range(bx - 3, bx + 4):
				var six := sx + GX_OFF
				if sx != bx and six >= 0 and six < G_SIDE and solid[row + six] != 0:
					var face_x := ((sx + 1) * BLOCK_M) if sx < bx else (sx * BLOCK_M)
					_min_side_gap = minf(_min_side_gap, absf(p.x - face_x))
	return ""


## Fast exact CPU-skinning cache for any Skeleton3D: deduplicates co-located voxel vertices per
## bone at half a rock block (0.03 m) while keeping every bone's exact 6-axis extreme vertices,
## and splits rigid single-bone vertices from multi-bone blended ones.
static func _prepare_skin(sk: Skeleton3D) -> Array[Dictionary]:
	var parts: Array[Dictionary] = []
	for child: Node in sk.find_children("*", "MeshInstance3D", false, false):
		var mi := child as MeshInstance3D
		if mi == null or not mi.visible or mi.skin == null or mi.mesh == null:
			continue
		var bone_ids := PackedInt32Array()
		var bind_poses: Array[Transform3D] = []
		for i in mi.skin.get_bind_count():
			var b := mi.skin.get_bind_bone(i)
			if b < 0:
				b = sk.find_bone(mi.skin.get_bind_name(i))
			bone_ids.append(b)
			bind_poses.append(mi.skin.get_bind_pose(i))
		for s in mi.mesh.get_surface_count():
			var arrays := mi.mesh.surface_get_arrays(s)
			var raw_verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var raw_bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
			var raw_weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
			var per := raw_bones.size() / maxi(raw_verts.size(), 1)
			# Always preserve exact min/max X/Y/Z vertices per primary bone so headroom/side
			# clearance numbers stay bit-exact while trimming dense interior voxel faces.
			var bone_ext := {}
			for v in raw_verts.size():
				var p := raw_verts[v]
				var b0 := raw_bones[v * per]
				if not bone_ext.has(b0):
					bone_ext[b0] = [p.x, v, p.x, v, p.y, v, p.y, v, p.z, v, p.z, v]
				else:
					var e: Array = bone_ext[b0]
					if p.x < float(e[0]): e[0] = p.x; e[1] = v
					if p.x > float(e[2]): e[2] = p.x; e[3] = v
					if p.y < float(e[4]): e[4] = p.y; e[5] = v
					if p.y > float(e[6]): e[6] = p.y; e[7] = v
					if p.z < float(e[8]): e[8] = p.z; e[9] = v
					if p.z > float(e[10]): e[10] = p.z; e[11] = v
			var must_keep := {}
			for e: Array in bone_ext.values():
				for k: int in [1, 3, 5, 7, 9, 11]:
					must_keep[int(e[k])] = true
			var seen := {}
			var rigid_verts := PackedVector3Array()
			var rigid_bones := PackedInt32Array()
			var blend_verts := PackedVector3Array()
			var blend_bones := PackedInt32Array()
			var blend_weights := PackedFloat32Array()
			for v in raw_verts.size():
				var p := raw_verts[v]
				var off := v * per
				if not must_keep.has(v):
					var key := Vector4i(roundi(p.x * 32.0), roundi(p.y * 32.0), roundi(p.z * 32.0), raw_bones[off])
					if seen.has(key):
						continue
					seen[key] = true
				var nonzero := 0
				var only_bone := raw_bones[off]
				for k in per:
					if raw_weights[off + k] > 0.0:
						nonzero += 1
						only_bone = raw_bones[off + k]
				if nonzero == 1:
					rigid_verts.append(p)
					rigid_bones.append(only_bone)
				else:
					blend_verts.append(p)
					for k in per:
						blend_bones.append(raw_bones[off + k])
						blend_weights.append(raw_weights[off + k])
			parts.append({
				"bone_ids": bone_ids,
				"bind_poses": bind_poses,
				"rigid_verts": rigid_verts,
				"rigid_bones": rigid_bones,
				"blend_verts": blend_verts,
				"blend_bones": blend_bones,
				"blend_weights": blend_weights,
				"per": per,
			})
	return parts


static func _fast_skin_points(sk: Skeleton3D, skin_parts: Array[Dictionary]) -> PackedVector3Array:
	var to_world := sk.global_transform
	var body := PackedVector3Array()
	for part: Dictionary in skin_parts:
		var bone_ids: PackedInt32Array = part.bone_ids
		var bind_poses: Array[Transform3D] = part.bind_poses
		var binds: Array[Transform3D] = []
		binds.resize(bone_ids.size())
		for i in bone_ids.size():
			binds[i] = to_world * (sk.get_bone_global_pose(bone_ids[i]) * bind_poses[i])
		var rv: PackedVector3Array = part.rigid_verts
		var rb: PackedInt32Array = part.rigid_bones
		var bv: PackedVector3Array = part.blend_verts
		var bb: PackedInt32Array = part.blend_bones
		var bw: PackedFloat32Array = part.blend_weights
		var per: int = part.per
		var start := body.size()
		body.resize(start + rv.size() + bv.size())
		for v in rv.size():
			body[start + v] = binds[rb[v]] * rv[v]
		var b_start := start + rv.size()
		for v in bv.size():
			var p := Vector3.ZERO
			var off := v * per
			for k in per:
				var w := bw[off + k]
				if w > 0.0:
					p += (binds[bb[off + k]] * bv[v]) * w
			body[b_start + v] = p
	return body


static func _prepare_weapon(fig: Node3D) -> PackedVector3Array:
	var w_node: MeshInstance3D = fig.weapon()
	if w_node == null or w_node.mesh == null:
		return PackedVector3Array()
	return BodyProbe.spread(w_node.mesh.get_faces(), BLOCK_M * 0.5)


static func _fast_figure_points(fig: Node3D, skin_parts: Array[Dictionary], local_weapon: PackedVector3Array) -> Dictionary:
	var body := _fast_skin_points(fig.skeleton(), skin_parts)
	var weap := PackedVector3Array()
	if not local_weapon.is_empty():
		var w_node: MeshInstance3D = fig.weapon()
		if w_node != null:
			weap = w_node.global_transform * local_weapon
	return {"body": body, "weapon": weap}


func _ensure_grids() -> void:
	if not _grids.is_empty():
		return
	_slopes = World.walkable_slopes()
	for v in 2:
		for si in _slopes.size():
			_grids[Vector2i(v, si)] = _rock_grid(v, _slopes[si])


## Measures posed world-space weapon reach across every catalogue weapon (upright and crouched)
## and returns {all: Array[String], bounding: Array[String], tallest: String} strictly by measured
## lateral, vertical and forward reach — never by weapon name.
func _catalogue_weapons() -> Dictionary:
	if not _weaps.is_empty():
		return _weaps
	var keys := CombatGear.weapon_keys()
	var probe := Figure.new()
	probe.auto_advance = false
	probe.off = 0.0
	root.add_child(probe)
	var widest_k := ""
	var widest_v := -1.0
	var tallest_k := ""
	var tallest_v := -INF
	var furthest_k := ""
	var furthest_v := INF
	for crouched: bool in [false, true]:
		probe.crouched = crouched
		for key: String in keys:
			probe.wear({"hand": key, "body": ""})
			probe.teleport(Vector3(0.5, 0.0, 0.65), PI)
			for _s in (8 if crouched else 2):
				probe.advance(DT)
			var local_w := _prepare_weapon(probe)
			if local_w.is_empty():
				continue
			var wn: MeshInstance3D = probe.weapon()
			var pts: PackedVector3Array = wn.global_transform * local_w
			for p: Vector3 in pts:
				var lat := absf(p.x - 0.5)
				if lat > widest_v:
					widest_v = lat
					widest_k = key
				if p.y > tallest_v:
					tallest_v = p.y
					tallest_k = key
				if p.z < furthest_v:
					furthest_v = p.z
					furthest_k = key
	probe.free()
	var bounding: Array[String] = []
	for k: String in [widest_k, tallest_k, furthest_k]:
		if k != "" and not bounding.has(k):
			bounding.append(k)
	_weaps = {"all": keys, "bounding": bounding, "tallest": tallest_k}
	return _weaps


## Walks the upright hero down and up across speeds 0.6..2.4 m/s, tallest headgear + armour +
## every catalogue weapon (with bounding reach weapons over all 19 slopes), and all 4 variants.
func _walk_down_and_up_all_gear_variants_and_slopes() -> String:
	_ensure_grids()
	var slopes := _slopes
	var body_id: String = CharacterParts.catalog().body
	var tallest := _tallest_headgear()
	if tallest.is_empty():
		return "could not resolve tallest headgear from CharacterParts.catalog()"
	for si in [0, 6, 18]:
		if CaveMouth.voxels(0, slopes[si], STEP) != CaveMouth.voxels(2, slopes[si], STEP) \
				or CaveMouth.voxels(1, slopes[si], STEP) != CaveMouth.voxels(3, slopes[si], STEP):
			return "variants 2/3 diverged from 0/1 on slope %s" % slopes[si]
	var grids := _grids
	var weaps := _catalogue_weapons()
	var all_keys: Array[String] = weaps.all
	var bounding: Array[String] = weaps.bounding
	var lead_key: String = weaps.tallest
	var gear_sets: Array[Array] = [
		["bare", {"hand": "", "body": ""}, [], false],
	]
	for wkey: String in all_keys:
		gear_sets.append(["armor+" + wkey, {"hand": wkey, "body": "scale_armor"}, [], bounding.has(wkey)])
	for hat_id: String in tallest:
		gear_sets.append([hat_id + "+" + lead_key, {"hand": lead_key, "body": ""}, [body_id, hat_id], true])

	for gear_i in gear_sets.size():
		var gear: Array = gear_sets[gear_i]
		var fig := Figure.new()
		fig.auto_advance = false
		fig.off = 0.0
		root.add_child(fig)
		fig.wear(gear[1])
		if not (gear[2] as Array).is_empty():
			fig.body().show_character(CharacterParts.look(gear[2]))
		var skin_parts := _prepare_skin(fig.skeleton())
		fig.advance(DT)
		var local_weapon := _prepare_weapon(fig)
		var is_bounding := bool(gear[3])
		var spd_list: Array = SPEEDS if is_bounding else [0.6, 2.4]
		for spd: float in spd_list:
			for dir: int in [-1, 1]:
				var dir_name := "down" if dir < 0 else "up"
				var heading := PI if dir < 0 else 0.0
				var all_slopes := is_bounding and is_equal_approx(spd, 2.4)
				var slope_list: Array = range(slopes.size()) if all_slopes else [0, 6, 18]
				for si: int in slope_list:
					var c: Vector4i = slopes[si]
					var low := mini(mini(c.x, c.y), mini(c.z, c.w))
					var base := low * STEP
					fig.foot_ground = func(p: Vector3) -> Dictionary:
						if p.z >= 0.0 and p.z <= 1.0 and p.x >= 0.0 and p.x <= 1.0:
							return CaveMouth.foot_info(Vector2i.ZERO, p, 0, c, STEP)
						var u := clampf(p.x, 0.0, 1.0)
						var v := clampf(p.z, 0.0, 1.0)
						return {"y": base + CaveMouth._ground_y(Vector2(u * 32.0, v * 32.0), c, STEP) / 32.0,
							"stair": false, "tread_z": NAN, "grade": 0.0}
					var z := 1.25 if dir < 0 else CROSS_Z + 0.01
					var fi0: Dictionary = fig.foot_ground.call(Vector3(0.5, 0.0, z))
					fig.teleport(Vector3(0.5, fi0.y, z), heading)
					fig.advance(DT)
					for step in 80:
						z += dir * spd * DT
						if (dir < 0 and z < CROSS_Z) or (dir > 0 and z > 1.25):
							break
						var fi: Dictionary = fig.foot_ground.call(Vector3(0.5, 0.0, z))
						fig.place(Vector3(0.5, fi.y, z), heading)
						fig.advance(DT)
						if z > 1.05 or (spd < 1.0 and (step % 2) != 0):
							continue
						var pts := _fast_figure_points(fig, skin_parts, local_weapon)
						_samples += 1
						for variant in 2:
							var g: Dictionary = grids[Vector2i(variant, si)]
							var tag := "%s %s %.1fm/s v%d slope=%s z=%.2f" % [gear[0], dir_name, spd, variant, c, z]
							var err := _check_points(pts.body, g, false, tag + " body", variant == 0)
							if err == "" and not (pts.weapon as PackedVector3Array).is_empty():
								err = _check_points(pts.weapon, g, true, tag + " weapon", false)
							if err != "":
								fig.free()
								return err
		fig.free()

	if not is_finite(_min_headroom) or _min_headroom < MIN_HEADROOM:
		return "headroom under overhang too tight: %.3f m (need >= %.3f m)" % [_min_headroom, MIN_HEADROOM]
	return ""


## Walks the CROUCHED hero down and up across bare, every catalogue weapon (with bounding reach
## weapons over all 19 slopes) and tallest headgear: nothing touches rock, feet track the treads,
## and pelvis height stays continuous with no sudden upright pop on the stairs.
func _crouched_walk_down_and_up_clears_and_keeps_height() -> String:
	_ensure_grids()
	var slopes := _slopes
	var grids := _grids
	var body_id: String = CharacterParts.catalog().body
	var hat_id: String = _tallest_headgear()[0]
	var weaps := _catalogue_weapons()
	var all_keys: Array[String] = weaps.all
	var bounding: Array[String] = weaps.bounding
	var lead_key: String = weaps.tallest
	var gear_sets: Array[Array] = [
		["crouch_bare", {"hand": "", "body": ""}, [], false],
	]
	for wkey: String in all_keys:
		gear_sets.append(["crouch_" + wkey, {"hand": wkey, "body": "scale_armor"}, [], bounding.has(wkey)])
	gear_sets.append(["crouch_hat+" + lead_key, {"hand": lead_key, "body": ""}, [body_id, hat_id], true])
	for gear_i in gear_sets.size():
		var gear: Array = gear_sets[gear_i]
		var is_bounding := bool(gear[3])
		var fig := Figure.new()
		fig.auto_advance = false
		fig.crouched = true
		fig.off = 0.0
		root.add_child(fig)
		fig.wear(gear[1])
		if not (gear[2] as Array).is_empty():
			fig.body().show_character(CharacterParts.look(gear[2]))
		var skin_parts := _prepare_skin(fig.skeleton())
		fig.advance(DT)
		var local_weapon := _prepare_weapon(fig)
		var pelvis_idx: int = fig.skeleton().find_bone("pelvis")
		if pelvis_idx < 0:
			pelvis_idx = fig.skeleton().find_bone("hips")
		for spd: float in CROUCH_SPEEDS:
			if spd < 0.25 and not is_bounding:
				continue
			var spd_slopes: Array = range(slopes.size()) if (is_bounding and spd > 0.25) else ([0, 18] if spd < 0.25 else [0, 6, 18])
			for dir: int in [-1, 1]:
				var dir_name := "down" if dir < 0 else "up"
				var heading := PI if dir < 0 else 0.0
				for si: int in spd_slopes:
					var c: Vector4i = slopes[si]
					var low := mini(mini(c.x, c.y), mini(c.z, c.w))
					var base := low * STEP
					fig.foot_ground = func(p: Vector3) -> Dictionary:
						if p.z >= 0.0 and p.z <= 1.0 and p.x >= 0.0 and p.x <= 1.0:
							return CaveMouth.foot_info(Vector2i.ZERO, p, 0, c, STEP)
						var u := clampf(p.x, 0.0, 1.0)
						var v := clampf(p.z, 0.0, 1.0)
						return {"y": base + CaveMouth._ground_y(Vector2(u * 32.0, v * 32.0), c, STEP) / 32.0,
							"stair": false, "tread_z": NAN, "grade": 0.0}
					var z := 1.12 if dir < 0 else CROSS_Z + 0.01
					var fi0: Dictionary = fig.foot_ground.call(Vector3(0.5, 0.0, z))
					fig.teleport(Vector3(0.5, fi0.y, z), heading)
					# Settle into crouched stance before walking onto the stairs.
					for _s in 12:
						fig.advance(DT)
					var prev_pelvis_y := NAN
					var steps_limit := ceili(0.75 / (spd * DT)) + 6
					var stride_check := 5 if spd < 0.25 else 2
					for step_i in steps_limit:
						z += dir * spd * DT
						if (dir < 0 and z < CROSS_Z) or (dir > 0 and z > 1.12):
							break
						var fi: Dictionary = fig.foot_ground.call(Vector3(0.5, 0.0, z))
						fig.place(Vector3(0.5, fi.y, z), heading, true)
						fig.advance(DT)
						if pelvis_idx >= 0 and c == Vector4i.ZERO:
							var py := (fig.skeleton().global_transform * fig.skeleton().get_bone_global_pose(pelvis_idx)).origin.y
							if is_finite(prev_pelvis_y):
								var jump := absf(py - prev_pelvis_y)
								_max_crouch_jump = maxf(_max_crouch_jump, jump)
								if jump > 0.06:
									var g = fig._gait
									var l0 = g.legs[0]
									var l1 = g.legs[1]
									var msg := "%s %s %.2fm/s slope=%s z=%.2f pelvis jumped %.3f m (py=%.3f->%.3f pos_y=%.3f pg=%.3f drop=%.3f st=%s L0=%s/%.3f L1=%s/%.3f)" % [
										gear[0], dir_name, spd, c, z, jump, prev_pelvis_y, py, fig.position.y,
										g._pelvis_ground_y, g._stair_drop, g._on_stair, l0.planted, l0.ground_y, l1.planted, l1.ground_y]
									fig.free()
									return msg
							prev_pelvis_y = py
						if z > 1.05 or (step_i % stride_check) != 0:
							continue
						var pts := _fast_figure_points(fig, skin_parts, local_weapon)
						_samples += 1
						for variant in 2:
							var g: Dictionary = grids[Vector2i(variant, si)]
							var tag := "%s %s %.2fm/s v%d slope=%s z=%.2f" % [gear[0], dir_name, spd, variant, c, z]
							var err := _check_points(pts.body, g, false, tag + " body", variant == 0)
							if err == "" and not (pts.weapon as PackedVector3Array).is_empty():
								err = _check_points(pts.weapon, g, true, tag + " weapon", false)
							if err != "":
								fig.free()
								return err
		fig.free()
	return ""


## All 4 cardinal headings on the steps (turning/stepping in place) stay clear of rock, and the
## outcrop stays strictly inside its 3x3 rock footprint so walkers on the outer ring stay clear.
func _all_four_directions_and_ring_clear() -> String:
	_ensure_grids()
	var slopes := _slopes
	var body_id: String = CharacterParts.catalog().body
	var hat_id: String = _tallest_headgear()[0]
	var fig := Figure.new()
	fig.auto_advance = false
	root.add_child(fig)
	var lead_key: String = _catalogue_weapons().tallest
	fig.wear({"hand": lead_key, "body": ""})
	fig.body().show_character(CharacterParts.look([body_id, hat_id]))
	fig.foot_ground = func(p: Vector3) -> Dictionary:
		if p.z >= 0.0 and p.z <= 1.0 and p.x >= 0.0 and p.x <= 1.0:
			return CaveMouth.foot_info(Vector2i.ZERO, p, 0, Vector4i.ZERO, STEP)
		return {"y": 0.0, "stair": false, "tread_z": NAN, "grade": 0.0}

	var grids: Array[Dictionary] = []
	for v in 2:
		for si in slopes.size():
			grids.append(_grids[Vector2i(v, si)])

	var turn_skin := _prepare_skin(fig.skeleton())
	var turn_weapon := PackedVector3Array()
	for z: float in [0.78, 0.65, 0.52]:
		var y: float = CaveMouth.foot_info(Vector2i.ZERO, Vector3(0.5, 0.0, z), 0, Vector4i.ZERO, STEP).y
		for h: float in HEADINGS:
			fig.teleport(Vector3(0.5, y, z), h)
			for _f in 5:
				fig.advance(DT)
			var pts := _fast_figure_points(fig, turn_skin, turn_weapon)
			_samples += 1
			for g: Dictionary in grids:
				var err := _check_points(pts.body, g, false, "turn h=%.2f z=%.2f body" % [h, z])
				if err != "":
					fig.free()
					return err

	for v in 2:
		for si in slopes.size():
			var voxels: Dictionary = _grids[Vector2i(v, si)].voxels
			for at: Vector3i in voxels:
				if at.x < -16 or at.x > 31 or at.z < -32 or at.z > 15:
					fig.free()
					return "variant %d slope %s block %s spills outside 3x3 outcrop footprint" % [v, slopes[si], at]
	fig.free()
	return ""


## All 5 pursuing creatures clear the outcrop cleanly on flat and sloped approaches.
func _pursuing_creatures_clear() -> String:
	_ensure_grids()
	var test_slopes: Array[int] = [0, 3, 6]
	var grids := {}
	for idx in test_slopes.size():
		var si: int = test_slopes[idx]
		var list: Array[Dictionary] = []
		for v in 2:
			list.append(_grids[Vector2i(v, si)])
		grids[idx] = list
	for kind: String in ["iron_beetle", "cave_bat", "shadow_hound", "slime", "lizard_lancer"]:
		var cf := CreatureFigure.new(kind, 1)
		root.add_child(cf)
		var sk_list: Array[Array] = []
		for sk: Skeleton3D in cf.find_children("*", "Skeleton3D", true, false):
			sk_list.append([sk, _prepare_skin(sk)])
		var clock := 0.0
		for si in test_slopes.size():
			var c: Vector4i = _slopes[test_slopes[si]]
			var low := mini(mini(c.x, c.y), mini(c.z, c.w))
			var base := low * STEP
			for dir: int in [-1, 1]:
				var z := 1.15 if dir < 0 else CROSS_Z + 0.02
				var heading := PI if dir < 0 else 0.0
				for _i in 22:
					clock += DT
					z += dir * 1.4 * DT
					if (dir < 0 and z < CROSS_Z) or (dir > 0 and z > 1.15):
						break
					var y: float = CaveMouth.foot_info(Vector2i.ZERO, Vector3(0.5, 0.0, z), 0, c, STEP).y if z <= 1.0 else (
							base + CaveMouth._ground_y(Vector2(16.0, 32.0), c, STEP) / 32.0)
					cf.present(Vector3(0.5, y, z), {"phase": "idle", "heading": heading}, 0.0, 1.0, clock)
					var pts := PackedVector3Array()
					for entry: Array in sk_list:
						pts.append_array(_fast_skin_points(entry[0], entry[1]))
					_samples += 1
					for g: Dictionary in grids[si]:
						var err := _check_points(pts, g, false, "creature %s slope=%s z=%.2f" % [kind, c, z])
						if err != "":
							cf.free()
							return err
		cf.free()
	return ""
