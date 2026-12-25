extends RefCounted
## Eligibility checks for the headless renderer. Occlusion and final shading still need
## the offscreen captures of the seeded region (just capture, region_tour.gd). Check all
## material slots, including per-instance overrides.

const DrawnGround := preload("res://explore/tests/drawn_ground.gd")
const PersonView := preload("res://explore/person_view.gd")
const GROUND := preload("res://explore/v1_look/ground.gdshader")
const SHORE := preload("res://explore/water/shore.gdshader")
const MODEL := preload("res://assets/v1/actors/actor_player_wanderer_anim.glb")
const CompassClock := preload("res://explore/ui/compass_clock.gd")
## One of two areas of v1's HUD that reach into the play area: the status panel's corner and
## width, and the top of the bag, which keeps BAG_GAP below the panel. In the HUD's logical units.
const STATUS_AT := Vector2(12, 12)
const STATUS_WIDTH := 286.0
const BAG_TOP := 148.0
const BAG_GAP := 8.0
const LAYOUT_TOLERANCE := 0.5


static func renders(node: Node, camera: Camera3D) -> bool:
	if not node is MeshInstance3D or not node.is_visible_in_tree():
		return false
	var geometry := node as MeshInstance3D
	if geometry.layers & camera.cull_mask == 0 or geometry.transparency >= 1.0:
		return false
	if geometry.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
		return false
	var mesh := geometry.mesh
	if mesh == null or mesh.get_surface_count() == 0 or is_zero_approx(geometry.global_basis.determinant()):
		return false
	var distance := camera.global_position.distance_to(geometry.global_position)
	if distance < geometry.visibility_range_begin or (geometry.visibility_range_end > 0 and distance > geometry.visibility_range_end):
		return false
	for surface in mesh.get_surface_count():
		var active := geometry.get_active_material(surface)
		# The terrain's ground is drawn opaque by the look kit's own shader, beside water by its own.
		if active is ShaderMaterial and active.shader in [GROUND, SHORE] and geometry.get_parent().has_meta("bounds"):
			if mesh.surface_get_array_len(surface) < 3:
				return false
			continue
		if active is ShaderMaterial:
			# Only the discovery pass may temporarily replace an opaque cell surface.
			if not geometry.has_meta("cell") or active.shader != preload("res://explore/reveal.gdshader"):
				return false
			if active.get_shader_parameter("retiring") != false:
				return false
			var coverage: Variant = active.get_shader_parameter("coverage")
			if not coverage is float or not (coverage > 0 and coverage <= 1):
				return false
			active = mesh.surface_get_material(surface)
		var material := active as BaseMaterial3D
		if material == null or material.cull_mode == BaseMaterial3D.CULL_FRONT:
			return false
		if material.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED and material.albedo_color.a <= 0.0:
			return false
		if mesh.surface_get_array_len(surface) < 3:
			return false
	return true


## A distant chunk can be off screen. Require the ground beneath the player and around it
## in the active camera, drawn by a chunk that can render, not just a valid layer.
static func framing(view: Node3D) -> String:
	var camera: Camera3D = view.get_viewport().get_camera_3d()
	if camera == null or camera != view.camera or view.get_viewport().disable_3d:
		return "exploration camera is not rendering this viewport"
	var feet: Vector3 = view.player.global_position
	if not camera.is_position_in_frustum(feet):
		return "player ground outside frustum: %s near %.2f far %.2f" % [camera.to_local(feet), camera.near, camera.far]
	var count := 0
	for x in range(-2, 3):
		for z in range(-2, 3):
			var at := Vector3(floorf(feet.x) + x + 0.5, 0.0, floorf(feet.z) + z + 0.5)
			var chunk := DrawnGround.chunk_over(view.terrain, Vector2i(floori(at.x), floori(at.z)))
			at.y = DrawnGround.height(view.terrain, at)
			if at.is_finite() and camera.is_position_in_frustum(at) and renders(chunk.get_node("Ground"), camera):
				count += 1
	if count < 4:
		return "only %d nearby ground samples inside frustum" % count
	return ""


## Compare the actual skinned surfaces to the imported protagonist: its face overlay and the
## worn body drawn in place of its hidden baked body. A sword, facial details or a second copy
## parented under the same figure cannot stand in for them. The bodies of the creatures the
## combat view lists, which drawn_combatants.gd accounts for, and of the people in sight, which
## drawn_objects.gd does, are no protagonist; a copy of the protagonist hung on one of them still is.
static func body(view: Node3D) -> String:
	var model := MODEL.instantiate()
	var expected := [view.player.body_mesh().mesh]
	var hidden := []
	for part: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if part.skin != null:
			(hidden if part.mesh.get_aabb().size.y > 0.5 else expected).append(part.mesh)
	model.free()
	var creatures: Array = view.combat.creatures.values().map(func(creature: Node3D) -> Skeleton3D: return creature.skeleton)
	var people: Array = view.objects.get_children().filter(
		func(marker: Node) -> bool: return marker is PersonView and marker.figure != null).map(
		func(person: PersonView) -> Skeleton3D: return person.figure.skeleton())
	var skeletons := view.find_children("*", "Skeleton3D", true, false).filter(
		func(found: Skeleton3D) -> bool: return found not in creatures and found not in people)
	if hidden.size() != 1 or skeletons.size() != 1 or skeletons[0] != view.player.skeleton():
		return "expected one protagonist skeleton, found %d" % skeletons.size()
	var feet: Vector3 = view.player.global_position
	var camera: Camera3D = view.camera
	var found := []
	for node: MeshInstance3D in view.find_children("*", "MeshInstance3D", true, false):
		if node.mesh in hidden and not node.visible and skeletons[0].is_ancestor_of(node):
			continue
		# Their rig is the protagonist's, with its hidden body and its face, in clothes of their own.
		if node.get_parent() in people and node.mesh != expected[0]:
			continue
		if node.mesh not in expected and (node.skin == null or node.get_parent() in creatures):
			continue
		if node.mesh not in expected or node.mesh in found or not skeletons[0].is_ancestor_of(node):
			return "extra body mesh at %s" % node.get_path()
		found.append(node.mesh)
		if node.skin == null or not renders(node, camera):
			return "body mesh cannot render: %s" % node.get_path()
		if node.get_node_or_null(node.skeleton) != skeletons[0]:
			return "body mesh is drawn at rest, without its skeleton: %s" % node.get_path()
		var box := node.global_transform * node.get_aabb()
		if box.position.y < feet.y - 0.01 or not camera.is_position_in_frustum(box.get_center()) \
				or not camera.is_position_in_frustum(box.get_center() + Vector3.UP * box.size.y * 0.5):
			return "body mesh below ground or outside frustum: %s at %s" % [node.get_path(), box]
		# Select the full body by its imported size, before any scene scale
		# can shrink it out of this check. The face overlay is much shorter.
		if node.mesh.get_aabb().size.y > 0.5:
			if absf(box.position.y - feet.y) > 0.01:
				return "body floats above its ground: %s" % box
			var top := camera.unproject_position(box.get_center() + Vector3.UP * box.size.y * 0.5)
			if top.distance_to(camera.unproject_position(feet)) < 12.0:
				return "body projects to less than 12 pixels"
	if found.size() != expected.size():
		return "only %d of %d body meshes present" % [found.size(), expected.size()]
	return ""


static func lighting(view: Node3D) -> String:
	var sun := view.get_node_or_null("Sun") as DirectionalLight3D
	if sun == null or not sun.is_visible_in_tree() or sun.light_negative or sun.global_basis.z.y <= 0 \
			or sun.light_color.get_luminance() * sun.light_energy < 0.1:
		return "no daylight reaches the ground"
	for node: MeshInstance3D in view.find_children("*", "MeshInstance3D", true, false):
		# What stands see-through draws its whole on no layer; renders() asks for the parts.
		if node.layers != 0 and sun.light_cull_mask & node.layers == 0:
			return "sun excludes %s" % node.get_path()
	return ""


## Nothing on the HUD reaches into the middle of the screen, except the scene's own status
## panel and what it holds, which status_area() keeps to their place.
static func hud(view: Node3D) -> String:
	var panel: Control = view.status_panel
	var misplaced := status_area(panel)
	if misplaced != "":
		return misplaced
	var screen := view.get_viewport().get_visible_rect()
	# The other, in the corner across: no larger than the clock, the compass and the line below them.
	var compass: Control = view.compass
	var corner := Rect2(screen.end.x - CompassClock.MARGIN - CompassClock.LINE.end.x, CompassClock.MARGIN,
			CompassClock.LINE.end.x, CompassClock.LINE.end.y)
	if compass.visible and not corner.grow(LAYOUT_TOLERANCE).encloses(_drawn(compass)):
		return "compass and clock out of their place: %s" % _drawn(compass)
	var play := screen.grow_individual(-120, -100, -120, -110)
	for item: CanvasItem in view.find_children("*", "CanvasItem", true, false):
		if not item.is_visible_in_tree() or item.modulate.a * item.self_modulate.a == 0:
			continue
		if item == panel or panel.is_ancestor_of(item) or item == compass:
			continue
		if compass.is_ancestor_of(item) and corner.grow(LAYOUT_TOLERANCE).encloses(_drawn(item)):
			continue
		var bounds: Rect2
		if item is Control:
			if item.get_class() == "Control" or (item is ColorRect and item.color.a == 0):
				continue
			bounds = Rect2(Vector2.ZERO, item.size)
		elif item is Sprite2D:
			bounds = item.get_rect()
		else:
			return "unchecked canvas drawing at %s" % item.get_path()
		var overlap := play.intersection(item.get_global_transform_with_canvas() * bounds)
		if overlap.get_area() > 32 * 32:
			return "HUD covers play area at %s: %s" % [item.get_path(), overlap]
	return ""


## The panel as drawn, every scale above it included, lies at its corner with its width and
## ends above the bag's gap, and everything visible in it stays inside it.
static func status_area(panel: Control) -> String:
	if not panel.is_visible_in_tree():
		return ""
	var box := _drawn(panel)
	if box.position.distance_to(STATUS_AT) > LAYOUT_TOLERANCE or absf(box.size.x - STATUS_WIDTH) > LAYOUT_TOLERANCE \
			or box.end.y + BAG_GAP > BAG_TOP:
		return "status panel out of its place: %s" % box
	for item: CanvasItem in panel.find_children("*", "CanvasItem", true, false):
		if not item.is_visible_in_tree():
			continue
		if not item is Control:
			return "unchecked canvas drawing at %s" % item.get_path()
		if not box.grow(LAYOUT_TOLERANCE).encloses(_drawn(item)):
			return "status panel content outside it at %s: %s" % [item.get_path(), _drawn(item)]
	return ""


static func _drawn(item: Control) -> Rect2:
	return item.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, item.size)
