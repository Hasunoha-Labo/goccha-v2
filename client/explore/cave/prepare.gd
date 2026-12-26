extends SubViewport
## Exercise the underground shader passes once in an isolated viewport. No map,
## journey, actors or hidden observations are read. Natural-cave extras (daylight spot,
## CaveStair, CaveBlend, skinned/shadow probes across 4 light zones) run only when the
## start definition places caves (`WorldPort.has_caves()`), so journeys without caves pay
## only what ordinary underground floors need.
const Cave := preload("res://explore/cave/cave.gd")
const CaveBlend := preload("res://explore/cave/cave_blend.gd")
const CaveLook := preload("res://explore/cave/cave_look.gd")
const CaveStair := preload("res://explore/cave/cave_stair.gd")
const Daylight := preload("res://explore/daylight.gd")
const Stair := preload("res://explore/stair_view.gd")
const WorldPort := preload("res://explore/world_port.gd")

## Beyond lamp and daylight-spot reach, where the renderer selects a separate shader variant [m]
## (same split as res://explore/see_through/prepare.gd).
const APART := 40.0
const ALCOVE_MASK := CaveStair.WALL_WEST | CaveStair.WALL_EAST | CaveStair.WALL_SOUTH
## Four lighting zones along Z (used only when natural caves are enabled):
##   +2.3  : Sun + DaylightSpot only (first frames of a daytime cave entry before lamp fades in)
##   -1.5  : Sun + Lamp + DaylightSpot (top of steps as lamp joins or at evening/night)
##   -8.5  : Sun + Lamp only (ordinary cave/dungeon rooms away from the mouth)
##   -40.0 : Sun only (distant remembered chunks and creatures)
const ZONES: Array[float] = [2.3, -1.5, -8.5, -APART]
const SINGLE_ZONE: Array[float] = [1.5]

static var _prepared := false
static var _prepared_caves := false

var _caves := false


## Draws it once in this run of the game, for the title to do while its loading notice is up: on a
## real GPU the first descent otherwise stands still for about a second. Where nothing is drawn,
## as in a headless run, it does nothing, and it never waits for a drawing that may not come.
## When `caves` is null, reads whether the start definition places caves via WorldPort.has_caves().
static func once(parent: Node, caves: Variant = null) -> void:
	var with_caves: bool = WorldPort.has_caves() if caves == null else bool(caves)
	if with_caves:
		CaveLook.walls_of(CaveLook.LAID)
		CaveStair.mesh(ALCOVE_MASK)
	if not DisplayServer.window_can_draw() or not RenderingServer.render_loop_enabled:
		return
	if _prepared and (not with_caves or _prepared_caves):
		return
	_prepared = true
	if with_caves:
		_prepared_caves = true
	var preview := new(with_caves)
	preview.msaa_3d = parent.get_viewport().msaa_3d
	parent.add_child(preview)
	# A frame is drawn after its process_frame, so by the second one it is.
	var tree := parent.get_tree()
	await tree.process_frame
	await tree.process_frame
	preview.queue_free()


func _init(caves := false) -> void:
	_caves = caves
	size = Vector2i(32, 32)
	own_world_3d = true
	render_target_update_mode = UPDATE_ONCE


func _ready() -> void:
	var light := Daylight.new()
	add_child(light)
	add_child(light.sun)
	add_child(light.lamp)
	# When natural caves are enabled, Lamp (range 6.25 m) reaches z in [-11.75, +0.75] and
	# DaylightSpot (range 6.4 m at z = 2.98) reaches z in [-3.4, +9.4] across ZONES.
	light.lamp.position = Vector3(1.5, Daylight.LAMP_HEIGHT, -5.5) if _caves else light.lamp.position + Vector3(1, 0, 1)
	light.below = true
	light.environment.fog_enabled = true
	light.environment.fog_mode = Environment.FOG_MODE_DEPTH
	light._apply(Daylight.look(0, true))

	var cave := Cave.new(Vector2i(3, 3), "crypt")
	add_child(cave)
	cave.field.learn({Vector2i(1, 1): {"ground": "rock", "visible": true}})
	var base_chunk := Node3D.new()
	cave.walls.build(base_chunk, Rect2i(0, 0, 3, 3), func(_cell: Vector2i) -> float: return 0.0)
	if _caves:
		base_chunk.position.z = ZONES[0] - 1.5
	add_child(base_chunk)

	var zones: Array[float] = ZONES if _caves else SINGLE_ZONE
	for zi in zones.size():
		var z := zones[zi]
		if zi > 0:
			var copy := Node3D.new()
			copy.position.z = z - 1.5
			add_child(copy)
			for child in base_chunk.get_children():
				var src := child as MeshInstance3D
				if src == null:
					continue
				var dup := MeshInstance3D.new()
				dup.mesh = src.mesh
				dup.material_override = src.material_override
				dup.cast_shadow = src.cast_shadow
				copy.add_child(dup)
		var ground := MeshInstance3D.new()
		ground.mesh = PlaneMesh.new()
		ground.material_override = cave.ground
		ground.position = Vector3(1.5, 0.0, z)
		add_child(ground)

	# The paints of what stays on a floor, solid and see-through, without reading any furniture.
	for z: float in zones:
		var box_z := z if _caves else 1.8
		for see_through: bool in [false, true]:
			var own := StandardMaterial3D.new()
			if see_through:
				own.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			var batch := MultiMesh.new()
			batch.transform_format = MultiMesh.TRANSFORM_3D
			batch.use_colors = true
			batch.mesh = BoxMesh.new()
			batch.mesh.material = cave._paint(own)
			batch.instance_count = 1
			batch.set_instance_transform(0, Transform3D(Basis.from_scale(Vector3.ONE * 0.3),
					Vector3(1.2 if see_through else 1.8, 0.2, box_z)))
			batch.set_instance_color(0, Color.WHITE)
			var lying := MultiMeshInstance3D.new()
			lying.multimesh = batch
			add_child(lying)

	var stairs := Stair.create(Vector3(1.5, 0.0, 2.3))
	add_child(stairs)
	var shade_things: Array = [stairs]
	if _caves:
		var cave_stairs := CaveStair.create(Vector3(1.5, 0.0, ZONES[0]), ALCOVE_MASK)
		CaveStair.update_light(cave_stairs, Daylight.look(12 * 60, false), 1.0)
		add_child(cave_stairs)
		var cave_stairs_lit := MeshInstance3D.new()
		cave_stairs_lit.mesh = CaveStair.mesh(ALCOVE_MASK)
		cave_stairs_lit.position = Vector3(1.5, 0.0, ZONES[1])
		add_child(cave_stairs_lit)
		shade_things.append(cave_stairs)

	cave.advance(0.0, [Vector2(1.5, 1.0)], 0.0)
	cave.shade(shade_things, [])
	if _caves:
		_add_skinned_probes(cave._foe)
		_add_blend_probes()

	var camera := Camera3D.new()
	add_child(camera)
	camera.position = Vector3(1.5, 2.2, 6.0) if _caves else Vector3(1.5, 3.5, 4.0)
	camera.rotation_degrees.x = -12.0 if _caves else -45.0


## Exercises 4-bone skinned actor materials (plain opaque, glowing opaque, glowing translucent,
## body_dark overlay and shadow-only mirror) across all four cave lighting zones so neither the
## hero nor the first cave creature stalls when it enters sight.
func _add_skinned_probes(foe_dark: Material) -> void:
	var sk := Skeleton3D.new()
	sk.add_bone("root")
	sk.set_bone_rest(0, Transform3D.IDENTITY)
	add_child(sk)
	var skin := Skin.new()
	skin.add_bind(0, Transform3D.IDENTITY)
	var box := BoxMesh.new()
	box.size = Vector3.ONE * 0.35
	var src := box.get_mesh_arrays()
	var n: int = (src[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	var bones := PackedInt32Array()
	bones.resize(n * 4)
	var weights := PackedFloat32Array()
	weights.resize(n * 4)
	for i in n:
		weights[i * 4] = 1.0
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = src[Mesh.ARRAY_VERTEX]
	arrays[Mesh.ARRAY_NORMAL] = src[Mesh.ARRAY_NORMAL]
	arrays[Mesh.ARRAY_INDEX] = src[Mesh.ARRAY_INDEX]
	arrays[Mesh.ARRAY_BONES] = bones
	arrays[Mesh.ARRAY_WEIGHTS] = weights
	var skinned := ArrayMesh.new()
	skinned.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var plain := StandardMaterial3D.new()
	var glow := StandardMaterial3D.new()
	glow.emission_enabled = true
	var ghost := StandardMaterial3D.new()
	ghost.emission_enabled = true
	ghost.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var mats: Array[StandardMaterial3D] = [plain, glow, ghost]

	for zi in ZONES.size():
		var z := ZONES[zi]
		for i in mats.size():
			var probe := MeshInstance3D.new()
			probe.mesh = skinned
			probe.skin = skin
			probe.skeleton = NodePath("..")
			probe.material_override = mats[i]
			probe.material_overlay = foe_dark
			probe.position = Vector3(1.1 + i * 0.4, 0.35, z)
			if i == 0 and zi <= 1:
				probe.layers = 1 | CaveBlend.HERO_LAYER
			sk.add_child(probe)
		var bare := MeshInstance3D.new()
		bare.mesh = skinned
		bare.skin = skin
		bare.skeleton = NodePath("..")
		bare.material_override = plain
		bare.position = Vector3(1.5, 0.7, z)
		sk.add_child(bare)
	var shadow_only := MeshInstance3D.new()
	shadow_only.mesh = skinned
	shadow_only.skin = skin
	shadow_only.skeleton = NodePath("..")
	shadow_only.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	shadow_only.position = Vector3(1.5, 0.35, ZONES[0])
	sk.add_child(shadow_only)


## Exercises CaveBlend's HeroBlendViewport (transparent MSAA) and 2D crossfade overlay shader once
## during loading.
func _add_blend_probes() -> void:
	var hero_vp := SubViewport.new()
	hero_vp.size = Vector2i(16, 16)
	hero_vp.own_world_3d = false
	hero_vp.transparent_bg = true
	hero_vp.msaa_3d = msaa_3d
	hero_vp.positional_shadow_atlas_size = 0
	hero_vp.render_target_update_mode = UPDATE_ONCE
	add_child(hero_vp)
	var hero_cam := Camera3D.new()
	hero_cam.current = true
	hero_cam.cull_mask = CaveBlend.HERO_LAYER
	hero_cam.position = Vector3(1.5, 2.2, 6.0)
	hero_cam.rotation_degrees.x = -12.0
	hero_vp.add_child(hero_cam)

	var overlay := TextureRect.new()
	overlay.size = Vector2(16, 16)
	overlay.texture = hero_vp.get_texture()
	var mix_mat := ShaderMaterial.new()
	mix_mat.shader = CaveBlend.SHADER
	mix_mat.set_shader_parameter("hero_tex", hero_vp.get_texture())
	mix_mat.set_shader_parameter("old_alpha", 0.5)
	overlay.material = mix_mat
	add_child(overlay)
