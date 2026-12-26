extends RefCounted
## The entry rock steps inside a layered-rock cave, matching the surface cave mouth
## (v1_look/cave_mouth.gd): same direction (descending toward -Z), same width (0.70 m),
## same 5 trodden earth-and-stone treads, built in the cave's own layered bedrock material
## family so the steps climb straight into surrounding rock walls with daylight falling
## from above (#291).

const Blocks := preload("res://explore/v1_look/blocks.gd")
const CaveMouth := preload("res://explore/v1_look/cave_mouth.gd")
const CaveLook := preload("res://explore/cave/cave_look.gd")
const Kit := preload("res://explore/v1_look/kit.gd")
const SHAFT_SHADER := preload("res://explore/cave/daylight_shaft.gdshader")

## Exact tread count, width and depth matching CaveMouth._way_down().
## 5 risers of 0.072 m reach 0.360 m — flush with a cut cave wall foot (0.318 m) so Tread 0
## merges seamlessly into the cut south rock wall behind it (no freestanding bench drop) while
## keeping every boot and shin unobstructed on all 5 treads from both play and near cameras.
const TREADS := CaveMouth.TREADS
## Cell-centered Z of the front (south) edge of Tread 0, placed so all 5 treads span the
## physically walkable alcove floor [-0.48, +0.24] in front of a solid south rock wall
## (BODY_RADIUS = 0.32 m stops body centres at local_z = +0.18, dead-centre on Tread 0).
const TOP_FRONT_Z := 0.24
const TREAD_DEPTH := 4.61 / 32.0
const RISER := 0.072
const TREAD_HALF_W := 11.2 / 32.0
## Horizontal range within which feet stand on the treads rather than beside the cheek rocks.
const CORRIDOR_HALF_W := 0.40
## Approach box for picking/clicking: covers the 5 treads between the rock cheeks.
const TREADS_BOX := AABB(Vector3(-0.32, 0.0, -0.48), Vector3(0.64, 0.03, 0.74))
## South top lip of Tread 0.
const TOP_BACK_Z := 0.255
## Wall adjacency bitmask for bridging GocchaRock's 1-3 block wall recess ONLY into confirmed
## solid wall cells (never into any walkable floor cell).
const WALL_WEST := 1
const WALL_EAST := 2
const WALL_SOUTH := 4

static var _mesh_cache: Dictionary[int, ArrayMesh] = {}
static var _rock_mat: StandardMaterial3D = null
static var _bedrock_imgs: Dictionary[String, Array] = {}
static var _dirt_color := Color(-1.0, 0.0, 0.0)


## Exact height of a cut rock wall foot (GocchaRock.FOOT / GocchaRock.SLABS * CaveLook.HEIGHT).
static func cut_wall_foot() -> float:
	return float(GocchaRock.FOOT) / float(GocchaRock.SLABS) * CaveLook.HEIGHT


## Builds the inside cave stair node at cell centre `at`, including the layered-rock steps mesh,
## a soft feathered daylight SpotLight3D pouring outside daylight onto the top steps and flanking
## rock wall (never burning out the hero's head), and a subtle angled daylight shaft.
## `wall_mask` marks confirmed solid wall cells around this stair (WALL_WEST / WALL_EAST / WALL_SOUTH).
static func create(at: Vector3, wall_mask := 0) -> Node3D:
	var stair := Node3D.new()
	stair.name = "ReturnStair"
	stair.position = at

	var flight := MeshInstance3D.new()
	flight.name = "Flight"
	flight.mesh = mesh(wall_mask)
	stair.add_child(flight)

	# Focused daylight pool falling from high above the opening onto the top steps and the tall
	# flanking east rock cliff. Mounted high with linear attenuation (1.0) so climbing up the
	# treads never spikes irradiance on the hero's face or hair.
	var spot := SpotLight3D.new()
	spot.name = "DaylightSpot"
	spot.position = Vector3(-0.06, 3.35, 0.68)
	spot.basis = Basis.looking_at(Vector3(0.30, 0.34, 0.08) - spot.position, Vector3.UP)
	spot.spot_range = 6.4
	spot.spot_angle = 36.0
	spot.spot_angle_attenuation = 1.9
	spot.spot_attenuation = 1.0
	spot.shadow_enabled = true
	spot.shadow_bias = 0.03
	stair.add_child(spot)

	# Angled sunbeam slanting from above the rock cut onto Tread 0-1 and the east cliff wall.
	var shaft := MeshInstance3D.new()
	shaft.name = "DaylightShaft"
	shaft.mesh = _shaft_mesh()
	shaft.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ShaderMaterial.new()
	mat.shader = SHAFT_SHADER
	shaft.material_override = mat
	stair.add_child(shaft)

	return stair


## Updates the daylight falling into the cave steps from the outside look (`Daylight.look(minute, false)`).
## `visibility` scales the light smoothly when the stair goes out of sight into memory.
static func update_light(stair: Node3D, outside: Dictionary, visibility := 1.0) -> void:
	var spot := stair.get_node_or_null("DaylightSpot") as SpotLight3D
	if spot == null:
		return
	var sun_energy: float = outside.get("sun_energy", 0.75)
	var sun_color: Color = outside.get("sun", Color("ffead0"))
	var day := clampf((sun_energy - 0.30) / 0.50, 0.0, 1.0)
	var vis := clampf(visibility, 0.0, 1.0)
	spot.light_color = sun_color.lerp(Color("fff2dc"), 0.18)
	spot.light_energy = lerpf(0.14, 0.64, day) * vis
	spot.visible = spot.light_energy > 0.02

	var shaft := stair.get_node_or_null("DaylightShaft") as MeshInstance3D
	if shaft != null:
		var mat := shaft.material_override as ShaderMaterial
		if mat != null:
			var glow := lerpf(0.0, 0.175, day) * vis
			mat.set_shader_parameter("tint", sun_color.lerp(Color.WHITE, 0.22))
			mat.set_shader_parameter("strength", glow)
			shaft.visible = glow > 0.005


## Shared mesh of the 5 layered-rock entry steps inside a cave, centered on the cell (`[-0.5, 0.5]`),
## floor at y = 0, descending toward -Z. When `wall_mask` is non-zero, bridges the recessed wall
## seams ONLY into confirmed solid rock wall cells (capped at the cut wall foot on cuttable sides).
static func mesh(wall_mask := 0) -> ArrayMesh:
	var key := wall_mask & (WALL_WEST | WALL_EAST | WALL_SOUTH)
	if not _mesh_cache.has(key):
		_mesh_cache[key] = _build_mesh(key)
	return _mesh_cache[key]


static func _material() -> StandardMaterial3D:
	if _rock_mat == null:
		_rock_mat = StandardMaterial3D.new()
		_rock_mat.vertex_color_use_as_albedo = true
		_rock_mat.vertex_color_is_srgb = true
		_rock_mat.roughness = 0.95
		_rock_mat.metallic_specular = 0.25
	return _rock_mat


static func _build_mesh(wall_mask: int) -> ArrayMesh:
	var b := Blocks.new()
	var laid := CaveLook.walls_of(CaveLook.LAID)
	var side_tint: Color = laid.side_tint
	var top_tint: Color = laid.top_tint
	var cave_dirt := _cave_dirt_color()
	var has_west := (wall_mask & WALL_WEST) != 0
	var has_east := (wall_mask & WALL_EAST) != 0
	var has_south := (wall_mask & WALL_SOUTH) != 0
	var block := CaveMouth.BLOCK / 32.0

	# 1. Five worn rock-and-earth treads matching CaveMouth._way_down(), descending toward -Z
	#    from Tread 0 (y = 0.360 m at z = +0.24, flush with the cut south rock wall behind it)
	#    to Tread 4 (y = 0.072 m at z = -0.48). Natural irregular stone slabs in the cave's own
	#    bedrock material family transition smoothly from weathered grey daylight stone on top
	#    into the cave's warm brown rock and dirt at the bottom.
	for i in TREADS:
		var z_front := TOP_FRONT_Z - TREAD_DEPTH * i
		var z_back := z_front - TREAD_DEPTH
		var top := (TREADS - i) * RISER
		var depth := float(i) / float(TREADS - 1)
		var earth := CaveMouth.EARTH.lerp(cave_dirt, lerpf(0.28, 0.96, depth)).darkened(0.06 + 0.08 * depth)
		var mouth_share := lerpf(0.38, 0.04, depth)

		# Trodden earth core underneath the stone slabs (slightly darker toward bottom).
		var z_max := 0.26 if (i == 0 and has_south) else z_front
		b.box(Vector3(-TREAD_HALF_W, 0.0, z_back), Vector3(TREAD_HALF_W, top - 0.006, z_max), earth)

		# Crisp shadow riser under each step nose so all 5 steps read clearly at play distance.
		var riser_tone := earth.darkened(0.30)
		b.box(
			Vector3(-TREAD_HALF_W + 0.006, maxf(0.0, top - RISER), z_back - 0.005),
			Vector3(TREAD_HALF_W - 0.006, top - 0.018, z_back + 0.004),
			riser_tone
		)

		# Organic irregular weathered rock slabs set across each tread (varied widths & slight
		# depth jitter so treads read as carved natural rock steps, never uniform tiles).
		var cuts := PackedFloat32Array([-TREAD_HALF_W, -0.19, -0.02, 0.16, TREAD_HALF_W]) if (i % 2 == 0) \
				else PackedFloat32Array([-TREAD_HALF_W, -0.14, 0.06, 0.22, TREAD_HALF_W])
		for ci in range(cuts.size() - 1):
			var h_seed := hash(Vector2i(ci * 17 + i * 11, i * 23 + 5))
			# Leave worn earth patches on lower steps so earth and stone mingle like CaveMouth.
			if i >= 2 and ci == 1 + (i % 2) and (h_seed % 2 == 0):
				continue
			var x0 := cuts[ci] + 0.004
			var x1 := cuts[ci + 1] - 0.004
			var nose_off := 0.004 + float(h_seed % 3) * 0.006
			var back_off := 0.006 + float((h_seed >> 2) % 4) * 0.007
			var slab_y := top + (0.003 if (h_seed % 3 != 0) else 0.000)
			var slab_bot := maxf(0.0, top - 0.036)
			var shade := (0.86 + float(h_seed % 16) * 0.013) * lerpf(1.04, 0.88, depth)
			var on_vox := Vector2((x0 + 0.5) * 32.0, (z_back + 0.5) * 32.0)
			var stone := _rock_tone("top", on_vox, shade, mouth_share, side_tint, top_tint)
			b.box(
				Vector3(x0, slab_bot, z_back + nose_off),
				Vector3(x1, slab_y, z_max - back_off),
				stone
			)

	# 2. Stepped layered-rock flanks matching CaveWalls (BLOCK = 1/16 m = 0.0625 m).
	#    CRITICAL: On the camera-facing west side, every block's top surface `(iy + 1) * block`
	#    stays STRICTLY at or below the tread it belongs to (using min tread height over each
	#    block's Z span), so feet and shins are never hidden on any step in either direction.
	var cols := {}
	var cut_foot := cut_wall_foot()
	var foot_blocks := maxi(floori(cut_foot / block) - 1, 0) # 4 -> top at 5*block = 0.3125 <= 0.3176

	# Flanks alongside the 5 treads inside cell [-0.5, +0.5].
	for iz in range(0, 12):
		var z_lo := iz * block - 0.5
		var z_hi := (iz + 1) * block - 0.5
		var tread_y := minf(_tread_height_at(z_lo), _tread_height_at(z_hi))
		if tread_y <= 0.01:
			continue
		for ix: int in [0, 1, 2, 13, 14, 15]:
			var west := ix <= 2
			var inner := ix == 2 or ix == 13
			var outer := ix == 0 or ix == 15
			var cap_y := tread_y - 0.010
			if west:
				if has_west:
					cap_y = minf(tread_y - 0.012, cut_foot)
				else:
					cap_y = tread_y - 0.015 if inner else (tread_y * 0.65 if ix == 1 else tread_y * 0.36)
			else:
				if has_east:
					cap_y = tread_y - 0.008 if inner else tread_y
				else:
					cap_y = tread_y - 0.008 if inner else (tread_y * 0.72 if ix == 14 else tread_y * 0.40)
			if outer and west and has_west:
				cap_y = minf(cap_y, cut_foot)
			var y_top := floori(cap_y / block) - 1
			if y_top < 0:
				continue
			for iy in range(0, y_top + 1):
				cols[Vector3i(ix, iy, iz)] = _bed_shade(iy)

	# South rock threshold directly behind Tread 0 (iz = 12..15, z = +0.25..+0.50: collision
	# buffer in front of the real south wall). Because Tread 0 sits at 0.360 m and this shelf
	# sits at 0.3125 m (CUT_WALL_FOOT), Tread 0 blends smoothly into the cut south rock wall
	# with only a single subtle 4.7 cm rock step — no freestanding bench wall!
	for iz in range(12, 16):
		for ix in range(0, 16):
			var y_top := foot_blocks
			if not has_south:
				var taper := 3 - (iz - 12)
				y_top = mini(y_top, maxi(taper, 0))
			elif has_east and ix >= 14:
				# Smoothly step up on the far east edge into the tall 1.08 m east cliff.
				y_top = maxi(foot_blocks, 6 - (iz - 12))
			elif ix <= 2 and not has_west:
				y_top = mini(y_top, 2)
			for iy in range(0, y_top + 1):
				cols[Vector3i(ix, iy, iz)] = _bed_shade(iy)

	# 3. Seamless rock-seam bridging ONLY into confirmed adjacent solid wall cells (never into
	#    walkable cells). On cuttable sides (W & S) height stays strictly <= CUT_WALL_FOOT
	#    (0.3125 m) so it never pokes above the game's existing camera-side wall cutting.
	if has_south:
		for iz in range(16, 19):
			var x_lo := -2 if has_west else 0
			var x_hi := 18 if has_east else 16
			for ix in range(x_lo, x_hi):
				for iy in range(0, foot_blocks + 1):
					cols[Vector3i(ix, iy, iz)] = _bed_shade(iy)

	if has_west:
		for iz in range(1, 16):
			var z_lo := iz * block - 0.5
			var z_hi := (iz + 1) * block - 0.5
			var tread_y := minf(_tread_height_at(z_lo), _tread_height_at(z_hi)) if iz < 12 else cut_foot
			var y_top := mini(floori((tread_y - 0.012) / block) - 1, foot_blocks) if iz < 12 else foot_blocks
			if y_top < 0:
				continue
			for ix: int in [-3, -2, -1]:
				for iy in range(0, y_top + 1):
					cols[Vector3i(ix, iy, iz)] = _bed_shade(iy)

	if has_east:
		for iz in range(1, 16):
			var z_lo := iz * block - 0.5
			var z_hi := (iz + 1) * block - 0.5
			var tread_y := minf(_tread_height_at(z_lo), _tread_height_at(z_hi)) if iz < 12 else cut_foot
			var y_top_inner := floori(tread_y / block) - 1 if iz < 12 else foot_blocks
			var y_top_outer := mini(y_top_inner, foot_blocks)
			for ix: int in [16, 17, 18]:
				var y_top := y_top_inner if ix == 16 else y_top_outer
				if y_top < 0:
					continue
				for iy in range(0, y_top + 1):
					cols[Vector3i(ix, iy, iz)] = _bed_shade(iy)

	for at: Vector3i in cols:
		var from := Vector3(at.x * block - 0.5, at.y * block, at.z * block - 0.5)
		var depth := clampf(1.0 - (at.z * block) / 0.75, 0.0, 1.0)
		var inside_cell := at.x >= 0 and at.x <= 15 and at.z >= 0 and at.z <= 15
		# Rock flanking the top step carries a gentle trace of weathered surface grey;
		# outer & lower rock matches CaveLook.LAID walls seamlessly with zero colour seam.
		var mouth_share := lerpf(0.18, 0.0, depth) if inside_cell and at.z <= 12 and (at.x == 2 or at.x == 13) else 0.0
		var height_shade := lerpf(0.86, 1.0, clampf(at.y / 6.0, 0.0, 1.0))
		for out: Vector3i in CaveMouth.SIDES:
			if cols.has(at + out):
				continue
			if out == Vector3i.DOWN and at.y == 0:
				continue
			var on := Vector2(at.x, at.z) if out.y != 0 else Vector2(at.x + at.z, -at.y)
			var part := "top" if out.y > 0 else "side"
			var tone := _rock_tone(part, on * CaveMouth.BLOCK, float(cols[at]) * height_shade, mouth_share, side_tint, top_tint)
			CaveMouth._face(b, from, out, tone)

	var built := b.mesh()
	for s in built.get_surface_count():
		built.surface_set_material(s, _material())
	return built


static func _bed_shade(iy: int) -> float:
	var h_vox := (iy + 0.5) * CaveMouth.BLOCK
	var band := floori(h_vox / (CaveMouth.BLOCK * CaveMouth.PAIR))
	var soft := (h_vox / (CaveMouth.BLOCK * CaveMouth.PAIR) - band) > CaveMouth.HARD
	var by := hash(band * 7 + int(soft)) % 100 / 100.0
	return 0.60 + 0.08 * by if soft else 0.90 + 0.14 * by


## Samples the cave's own layered bedrock texture & tint (same material family as CaveWalls),
## smoothly blending `mouth_share` toward CaveMouth's weathered grey at the top steps.
static func _rock_tone(part: String, on: Vector2, shade: float, mouth_share: float, side_tint: Color, top_tint: Color) -> Color:
	var cave_px := _bedrock_sample(part, on)
	var wall_tint := (top_tint if part == "top" else side_tint).srgb_to_linear()
	var cave_lin := Color(
		cave_px.r * wall_tint.r * shade,
		cave_px.g * wall_tint.g * shade,
		cave_px.b * wall_tint.b * shade
	)
	var cave_srgb := cave_lin.linear_to_srgb()
	if mouth_share <= 0.001:
		return cave_srgb
	var mouth_srgb := CaveMouth._stone(part, on, shade)
	return cave_srgb.lerp(mouth_srgb, clampf(mouth_share, 0.0, 1.0))


## Linear RGB sample from CaveLook.LAID's actual bedrock wall texture at `on` [voxels].
static func _bedrock_sample(part: String, on: Vector2) -> Color:
	if _bedrock_imgs.is_empty():
		var look := CaveLook.walls_of(CaveLook.LAID)
		for each: String in ["side", "top"]:
			var img: Image = look[each + "_picture"].get_image()
			if img.is_compressed():
				img.decompress()
			var metres: Vector2 = look[each + "_metres"]
			img.resize(roundi(metres.x * 16), roundi(metres.y * 16), Image.INTERPOLATE_TRILINEAR)
			_bedrock_imgs[each] = [img, img.get_width(), img.get_height()]
	var entry: Array = _bedrock_imgs[part]
	var img: Image = entry[0]
	var wide: int = entry[1]
	var high: int = entry[2]
	var pt := Vector2i((on / CaveMouth.BLOCK).floor())
	return img.get_pixel(posmod(pt.x, wide), posmod(pt.y, high)).srgb_to_linear()


static func _cave_dirt_color() -> Color:
	if _dirt_color.r < 0.0:
		var img: Image = Kit.TILES["dirt"].get_image()
		if img.is_compressed():
			img.decompress()
		var r := 0.0
		var g := 0.0
		var bl := 0.0
		var n := 0
		var step_x := maxi(img.get_width() / 16, 1)
		var step_y := maxi(img.get_height() / 16, 1)
		for y in range(0, img.get_height(), step_y):
			for x in range(0, img.get_width(), step_x):
				var px := img.get_pixel(x, y).srgb_to_linear()
				r += px.r
				g += px.g
				bl += px.b
				n += 1
		var inv := 1.0 / maxf(float(n), 1.0)
		_dirt_color = Color(r * inv, g * inv, bl * inv).linear_to_srgb()
	return _dirt_color


## Exact step-top height of the tread at `local_z`, or 0.0 north of Tread 4.
static func _tread_height_at(local_z: float) -> float:
	var bottom_z := TOP_FRONT_Z - TREAD_DEPTH * TREADS
	if local_z < bottom_z:
		return 0.0
	var idx := clampi(floori((TOP_FRONT_Z - local_z) / TREAD_DEPTH), 0, TREADS - 1)
	return float(TREADS - idx) * RISER


## Tapered sunbeam slanting down from the ceiling opening above Tread 0 onto the top steps
## and tall flanking east rock cliff (offset slightly east/south of head line so it reads
## clearly as a falling daylight shaft without washing out the hero's face).
static func _shaft_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	const SEGS := 16
	var top_center := Vector3(0.24, 2.15, 0.42)
	var bot_center := Vector3(0.16, 0.14, -0.06)
	var top_r := Vector2(0.26, 0.22)
	var bot_r := Vector2(0.46, 0.36)
	for i in SEGS:
		var a0 := TAU * i / SEGS
		var a1 := TAU * (i + 1) / SEGS
		var d0 := Vector3(cos(a0), 0.0, sin(a0))
		var d1 := Vector3(cos(a1), 0.0, sin(a1))
		var p00 := bot_center + Vector3(d0.x * bot_r.x, 0.0, d0.z * bot_r.y)
		var p10 := bot_center + Vector3(d1.x * bot_r.x, 0.0, d1.z * bot_r.y)
		var p01 := top_center + Vector3(d0.x * top_r.x, 0.0, d0.z * top_r.y)
		var p11 := top_center + Vector3(d1.x * top_r.x, 0.0, d1.z * top_r.y)
		st.set_normal(d0)
		st.set_uv(Vector2(float(i) / SEGS, 0.0))
		st.add_vertex(p00)
		st.set_normal(d1)
		st.set_uv(Vector2(float(i + 1) / SEGS, 0.0))
		st.add_vertex(p10)
		st.set_normal(d1)
		st.set_uv(Vector2(float(i + 1) / SEGS, 1.0))
		st.add_vertex(p11)

		st.set_normal(d0)
		st.set_uv(Vector2(float(i) / SEGS, 0.0))
		st.add_vertex(p00)
		st.set_normal(d1)
		st.set_uv(Vector2(float(i + 1) / SEGS, 1.0))
		st.add_vertex(p11)
		st.set_normal(d0)
		st.set_uv(Vector2(float(i) / SEGS, 1.0))
		st.add_vertex(p01)
	return st.commit()


## Exact tread height under world point `foot`, for a stair whose floor centre is `centre`.
static func stand_height(centre: Vector3, foot: Vector3) -> float:
	var info := foot_info(centre, foot)
	return info.y


## Detailed per-foot surface info for `foot` on this cave stair:
## {y, stair, tread_z, grade} where grade = dy/dz (+0.50: higher toward +Z, lower toward -Z).
static func foot_info(centre: Vector3, foot: Vector3) -> Dictionary:
	var local_x := foot.x - centre.x
	var local_z := foot.z - centre.z
	var bottom_z := TOP_FRONT_Z - TREAD_DEPTH * TREADS
	if absf(local_x) > CORRIDOR_HALF_W or local_z < bottom_z or local_z > TOP_BACK_Z:
		return {"y": centre.y, "stair": false, "tread_z": NAN, "grade": 0.0}
	var idx := clampi(floori((TOP_FRONT_Z - local_z) / TREAD_DEPTH), 0, TREADS - 1)
	var tread_y := centre.y + float(TREADS - idx) * RISER
	var tread_z := centre.z + TOP_FRONT_Z - (idx + 0.5) * TREAD_DEPTH
	return {
		"y": tread_y,
		"stair": true,
		"tread_z": tread_z,
		"grade": RISER / TREAD_DEPTH,
	}
