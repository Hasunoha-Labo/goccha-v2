extends RefCounted
## Depth-driven translucent surroundings transition across a stepped passage (#291).
## Holds the outgoing floor's already-built 3D surroundings (plus a shadow-only mirror of the hero
## so their shadow on the old ground never drops out) in a temporary SubViewport aligned to the
## incoming steps, keeps the hero whole and opaque in both directions via a shared-World3D
## SubViewport, and composites below HUD (layer 0 vs HUD layer 1). Progress tracks hero depth along
## the steps with a minimum duration cap so normal walking speed (~2.4 m/s) never flashes through
## too quickly while standing still mid-step holds steadily.

const SHADER := preload("res://explore/cave/cave_crossfade.gdshader")
const HERO_LAYER := 2
## Distance along `towards` over which depth progress reaches 1.0 [m], and minimum blend time [s].
const STEP_SPAN := 0.72
const MIN_DURATION := 0.55

var active := false
var alpha := 0.0

var _host: Node3D
var _layer: CanvasLayer
var _old_vp: SubViewport
var _old_cam: Camera3D
var _hero_vp: SubViewport
var _hero_cam: Camera3D
var _mat: ShaderMaterial
var _offset := Vector3.ZERO
var _origin_xz := Vector2.ZERO
var _cell_center_xz := Vector2.ZERO
var _towards := Vector2(0.0, -1.0)
var _span := STEP_SPAN
var _progress := 0.0
var _player_meshes: Array[VisualInstance3D] = []
var _shadow_sk: Skeleton3D
var _shadow_weapon: MeshInstance3D


## Snapshots `daylight`'s current environment, sun and lamp before the floor changes.
static func capture_light(daylight: Node) -> Dictionary:
	return {
		"env": daylight.environment.duplicate(true),
		"sun": daylight.sun.duplicate(),
		"lamp": daylight.lamp.duplicate() if daylight.lamp.light_energy > 0.02 else null,
		"lamp_pos": daylight.lamp.global_position,
	}


## Begins a depth-driven blend owning `old_nodes`. Tracks blend state even headless (without GPU
## viewports) so pacing invariants are testable under headless smoke runs.
func begin(host: Node3D, old_nodes: Array, old_light: Dictionary, offset: Vector3, to_cell: Vector2i,
		towards: Vector2, start_pos: Vector3, start_alpha := 1.0, span := STEP_SPAN) -> void:
	end()
	_host = host
	_offset = offset
	_towards = towards.normalized() if towards.length_squared() > 0.0 else Vector2(0.0, -1.0)
	_origin_xz = Vector2(start_pos.x, start_pos.z)
	_cell_center_xz = Vector2(to_cell.x + 0.5, to_cell.y + 0.5)
	_span = maxf(span, 0.05)
	alpha = clampf(start_alpha, 0.05, 1.0)
	_progress = 1.0 - alpha
	active = true

	if DisplayServer.get_name() == "headless":
		for n: Node in old_nodes:
			if is_instance_valid(n):
				n.free()
		for k: String in ["sun", "lamp"]:
			if old_light.get(k) != null:
				(old_light[k] as Node).free()
		return

	var root_vp := host.get_viewport()
	var vp_size := _vp_size(root_vp)
	_layer = CanvasLayer.new()
	_layer.name = "CaveBlend"
	_layer.layer = 0
	host.add_child(_layer)

	_old_vp = _make_viewport(vp_size, root_vp, true, false)
	_old_vp.name = "OldFloorViewport"
	_layer.add_child(_old_vp)

	var env_node := WorldEnvironment.new()
	env_node.environment = old_light.env
	_old_vp.add_child(env_node)
	_old_vp.add_child(old_light.sun)
	if old_light.lamp != null:
		var lamp: OmniLight3D = old_light.lamp
		lamp.position = old_light.lamp_pos
		_old_vp.add_child(lamp)
	for n: Node in old_nodes:
		if is_instance_valid(n):
			if n.get_parent() != null:
				n.get_parent().remove_child(n)
			_old_vp.add_child(n)
	_attach_shadow_mirror()
	_old_cam = Camera3D.new()
	_old_cam.current = true
	_old_vp.add_child(_old_cam)

	_hero_vp = _make_viewport(vp_size, root_vp, false, true)
	_hero_vp.name = "HeroBlendViewport"
	_hero_vp.positional_shadow_atlas_size = 0
	_layer.add_child(_hero_vp)
	_hero_cam = Camera3D.new()
	_hero_cam.current = true
	_hero_cam.cull_mask = HERO_LAYER
	_hero_vp.add_child(_hero_cam)
	_tag_player(true)

	var rect := TextureRect.new()
	rect.name = "BlendOverlay"
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_SCALE
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	rect.texture = _old_vp.get_texture()
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	_mat.set_shader_parameter("hero_tex", _hero_vp.get_texture())
	_mat.set_shader_parameter("old_alpha", alpha)
	rect.material = _mat
	_layer.add_child(rect)


## Updates blend opacity from hero depth along `towards` (capped to take at least MIN_DURATION
## so normal walking speed never rushes through) and syncs viewports, cameras and old-ground shadow.
func update(hero_pos: Vector3, camera: Camera3D, delta := 0.0) -> void:
	if not active:
		return
	var pos_xz := Vector2(hero_pos.x, hero_pos.z)
	var along := (pos_xz - _origin_xz).dot(_towards)
	var perp := Vector2(-_towards.y, _towards.x)
	var across := absf((pos_xz - _cell_center_xz).dot(perp))
	var raw := along / _span
	var side := clampf((across - 0.75) / 0.75, 0.0, 1.0)
	var target := smoothstep(0.0, 1.0, clampf(maxf(raw, side), 0.0, 1.0))
	if delta > 0.0:
		_progress = move_toward(_progress, target, delta / MIN_DURATION)
	alpha = clampf(1.0 - _progress, 0.0, 1.0)
	if alpha <= 0.002:
		end()
		return
	if _layer == null or not is_instance_valid(_layer) or _host == null:
		return
	_tag_player(true)
	var root_vp := _host.get_viewport()
	var vp_size := _vp_size(root_vp)
	for vp: SubViewport in [_old_vp, _hero_vp]:
		if vp.size != vp_size:
			vp.size = vp_size
		vp.scaling_3d_scale = root_vp.scaling_3d_scale
		vp.msaa_3d = root_vp.msaa_3d
	_sync_cam(_old_cam, camera, _offset)
	_sync_cam(_hero_cam, camera, Vector3.ZERO)
	_sync_shadow_mirror()
	_mat.set_shader_parameter("old_alpha", alpha)


## Tears down both SubViewports immediately, freeing all old-floor visuals and restoring layers.
func end() -> void:
	if _host != null and is_instance_valid(_host):
		_tag_player(false)
	_player_meshes.clear()
	if _layer != null and is_instance_valid(_layer):
		if _layer.get_parent() != null:
			_layer.get_parent().remove_child(_layer)
		_layer.free()
	_layer = null
	_old_vp = null
	_old_cam = null
	_hero_vp = null
	_hero_cam = null
	_mat = null
	_shadow_sk = null
	_shadow_weapon = null
	_host = null
	active = false
	alpha = 0.0
	_progress = 1.0


func _attach_shadow_mirror() -> void:
	if _host == null:
		return
	var player: Node = _host.get("player")
	if player == null or not is_instance_valid(player):
		return
	if not player.has_method("skeleton") or not player.has_method("body_mesh"):
		return
	var src_sk: Skeleton3D = player.skeleton()
	var src_body: MeshInstance3D = player.body_mesh()
	if src_sk == null or src_body == null or src_body.mesh == null:
		return
	_shadow_sk = Skeleton3D.new()
	for i in src_sk.get_bone_count():
		_shadow_sk.add_bone(src_sk.get_bone_name(i))
	for i in src_sk.get_bone_count():
		var parent := src_sk.get_bone_parent(i)
		if parent >= 0:
			_shadow_sk.set_bone_parent(i, parent)
		_shadow_sk.set_bone_rest(i, src_sk.get_bone_rest(i))
	var body := MeshInstance3D.new()
	body.transform = src_body.transform
	body.mesh = src_body.mesh
	body.skin = src_body.skin
	body.skeleton = NodePath("..")
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	_shadow_sk.add_child(body)
	_old_vp.add_child(_shadow_sk)
	if player.has_method("weapon"):
		var src_w: MeshInstance3D = player.weapon()
		if src_w != null and src_w.visible and src_w.mesh != null:
			_shadow_weapon = MeshInstance3D.new()
			_shadow_weapon.mesh = src_w.mesh
			_shadow_weapon.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			_old_vp.add_child(_shadow_weapon)
	_sync_shadow_mirror()


func _sync_shadow_mirror() -> void:
	if _shadow_sk == null or not is_instance_valid(_shadow_sk) or _host == null:
		return
	var player: Node = _host.get("player")
	if player == null or not is_instance_valid(player) or not player.has_method("skeleton"):
		return
	var src_sk: Skeleton3D = player.skeleton()
	_shadow_sk.global_transform = src_sk.global_transform.translated(_offset)
	for i in src_sk.get_bone_count():
		_shadow_sk.set_bone_pose(i, src_sk.get_bone_pose(i))
	if _shadow_weapon != null and is_instance_valid(_shadow_weapon) and player.has_method("weapon"):
		var src_w: MeshInstance3D = player.weapon()
		if src_w != null and src_w.visible and src_w.mesh != null:
			_shadow_weapon.visible = true
			_shadow_weapon.global_transform = src_w.global_transform.translated(_offset)
		else:
			_shadow_weapon.visible = false


func _tag_player(isolate: bool) -> void:
	if isolate:
		var player: Node = _host.get("player")
		if player != null and is_instance_valid(player):
			for node in player.find_children("*", "VisualInstance3D", true, false):
				var vis := node as VisualInstance3D
				if vis.layers != HERO_LAYER:
					vis.layers = HERO_LAYER
					if not _player_meshes.has(vis):
						_player_meshes.append(vis)
	else:
		for vis in _player_meshes:
			if is_instance_valid(vis):
				vis.layers = 1


static func _make_viewport(vp_size: Vector2i, root_vp: Viewport, own_world: bool, transparent: bool) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = vp_size
	vp.own_world_3d = own_world
	vp.transparent_bg = transparent
	vp.scaling_3d_scale = root_vp.scaling_3d_scale
	vp.msaa_3d = root_vp.msaa_3d
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	return vp


static func _vp_size(root_vp: Viewport) -> Vector2i:
	var s := root_vp.get_visible_rect().size
	return Vector2i(maxi(roundi(s.x), 1), maxi(roundi(s.y), 1))


static func _sync_cam(dst: Camera3D, src: Camera3D, offset: Vector3) -> void:
	dst.fov = src.fov
	dst.near = src.near
	dst.far = src.far
	dst.global_transform = src.global_transform.translated(offset)
