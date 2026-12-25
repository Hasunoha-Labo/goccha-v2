extends RefCounted
## Account for individual visuals, including hidden members of a pile. The view's
## index is only the link from an observed ID to the node being tested.

const DrawnGround := preload("res://explore/tests/drawn_ground.gd")
const ItemLook := preload("res://explore/item_look.gd")
const HumanScale := preload("res://explore/human_scale.gd")


static func check(view: Node3D, checked: Dictionary = {}) -> String:
	var port: RefCounted = view.port
	var state: Dictionary = port.snapshot
	var previous: Dictionary = port.objects
	port.observe()
	var objects: Dictionary = port.objects
	if previous != objects or state != port.snapshot:
		return "drawn frame has stale public sightings"
	var markers: Dictionary = view.objects._markers
	var count: int = objects.residents.size() + objects.items.size()
	var rising := 0
	for child: Node in view.objects.get_children():
		rising += int(child.get_meta("kind", "") == "lift")
	if markers.size() != count or view.objects.get_child_count() != count + rising \
			or rising != view.objects.lifting():
		return "expected one marker per sighting (%d) besides %d rising" % [count, rising]

	# Current and remembered items at the same point form separate piles.
	var target: int = view.pickup.target
	# What G would fetch is marked as well.
	var marked: int = view.pickup.marked()
	var fronts := {}
	var choices := []
	for item: Dictionary in objects.items:
		if item.visible and port.query_pick_up(item.observed_id) != "out_of_reach":
			choices.append(item.observed_id)
		var pile := _pile(item)
		if not fronts.has(pile) or item.observed_id == marked:
			fronts[pile] = item.observed_id
	if (target == 0) != choices.is_empty() or (target != 0 and not choices.has(target)):
		return "pickup target %d disagrees with public choices %s" % [target, choices]

	var matched := {}
	for group: String in ["residents", "items"]:
		var person := group == "residents"
		for row: Dictionary in objects[group]:
			var id: int = row.observed_id
			var marker := markers.get(id) as Node3D
			if id <= 0 or not marker or marker.get_parent() != view.objects or matched.has(marker):
				return "missing or duplicate marker for observed ID %d" % id
			matched[marker] = true
			var shown: bool = person or fronts[_pile(row)] == id
			var kind := "resident" if person else "item"
			if not row.visible:
				kind = "memory"
			# Only the public key and material choose a model; anything else is the anonymous parcel.
			var raw: Variant = row.get("appearance")
			var look: String = raw if not person and row.visible and raw is String and ItemLook.has_model(raw) else ""
			var problem := _marker(view, marker, row.position, kind, shown, checked)
			if problem == "" and kind == "memory":
				problem = _trace(view, marker, person, shown, checked)
			if problem == "" and kind == "item":
				problem = _item(view, marker, look, row.get("material", ""), ItemLook.public_broken(row), shown, id == marked, checked)
			if problem != "":
				return "observed ID %d: %s" % [id, problem]
	return _outline(view, checked)


## The pickup outline draws only copies of shown item bodies, in a world of its own, and one
## screen pass while anything is rimmed; nothing of it stands in the world itself.
static func _outline(view: Node3D, checked: Dictionary) -> String:
	var outline: Node = view.objects._outline
	var bodies: Array[Node3D] = outline.marked()
	if outline.showing() == bodies.is_empty():
		return "the outline pass shows %s with %d rimmed bodies" % [outline.showing(), bodies.size()]
	for body: Node3D in bodies:
		var marker := body.get_parent() as Node3D
		if marker == null or marker.get_meta("kind", "") != "item" or not marker.is_visible_in_tree():
			return "the outline rims %s, not a shown item" % body.get_path()
	checked[outline._screen] = true
	for entry: Array in outline.copies():
		var copy: MeshInstance3D = entry[0]
		var part: MeshInstance3D = entry[1]
		if copy.get_viewport() != outline._mask or not outline._mask.own_world_3d \
				or copy.mesh != part.mesh or not bodies.has(part.get_parent()):
			return "outline copy %s is not a copy of a rimmed body in the mask's own world" % copy.get_path()
		checked[copy] = true
	return ""


static func _pile(item: Dictionary) -> Vector3i:
	return Vector3i(item.position.x, item.position.y, int(item.visible))


static func _marker(view: Node3D, marker: Node3D, position: Vector2i, kind: String,
		shown: bool, checked: Dictionary) -> String:
	if marker.get_meta("kind", "") != kind or marker.is_visible_in_tree() != shown:
		return "wrong kind or pile visibility for " + kind
	var point := Vector2(position) / GocchaExplore.UNITS_PER_TILE
	var at := marker.global_position
	if Vector2(at.x, at.z) != point or absf(at.y - DrawnGround.height(view.terrain, at)) > 0.001:
		return "marker at %s instead of on the ground at %s" % [at, point]
	# No words on any sighting, not even in a hidden node: names live in the HUD's prompt.
	if not marker.find_children("*", "Label3D", true, false).is_empty():
		return "unexpected text on " + kind
	if kind != "resident":
		return ""

	# One body on the hero's rig, dressed as the public look says, and nothing else to be seen.
	var body: MeshInstance3D = marker.figure.body_mesh()
	var look: String = marker.figure.body().drawn
	if marker.get_child_count() != 1 or marker.figure.skeleton() == null or not look.begins_with("character:"):
		return "a resident drawn as '%s'" % look
	for part: GeometryInstance3D in marker.find_children("*", "GeometryInstance3D", true, false):
		# The rig brings a body along that stays hidden under the one it is dressed in.
		checked[part] = true
		if not part.visible:
			continue
		if part.is_visible_in_tree() != shown or part.layers & view.camera.cull_mask == 0 \
				or (part is MeshInstance3D and part.get("mesh") == null):
			return "unrenderable part %s of a resident" % part.name
	var bones: Skeleton3D = marker.figure.skeleton()
	var stands := AABB(at - Vector3(0.5, 0.2, 0.5), Vector3(1, 1.6, 1))
	for bone in bones.get_bone_count():
		if not stands.has_point(bones.global_transform * bones.get_bone_global_pose(bone).origin):
			return "bone %s of a resident is displaced from its sighting" % bones.get_bone_name(bone)
	return "" if body.visible and checked.has(body) else "a resident without a body"


## A last sighting: one faint dashed trace flat on the ground, a person's larger than an
## item's, and no body.
static func _trace(view: Node3D, marker: Node3D, person: bool, shown: bool, checked: Dictionary) -> String:
	var trace := marker.get_node_or_null("Trace") as MeshInstance3D
	if trace == null or marker.get_child_count() != 1 or trace.get_child_count() != 0:
		return "memory with more than its trace"
	var disc := trace.mesh as PlaneMesh
	var paint := disc.material as ShaderMaterial if disc else null
	if paint == null or not trace.visible or trace.is_visible_in_tree() != shown \
			or trace.layers & view.camera.cull_mask == 0:
		return "memory trace cannot render"
	var colour: Color = paint.get_shader_parameter("colour")
	if colour.a <= 0 or colour.a > 0.6 or paint.get_shader_parameter("dashes") <= 0:
		return "memory trace is not faint and dashed"
	var other: float = view.objects.TRACE_RADIUS["item" if person else "resident"]
	var own: float = view.objects.TRACE_RADIUS["resident" if person else "item"]
	if disc.size.x <= own * 2.0 or disc.size.x >= own * 2.0 + 0.2 or (person != (own > other)):
		return "memory trace has the wrong size"
	if absf(trace.global_position.y - marker.global_position.y) > 0.02 \
			or not trace.global_basis.y.is_equal_approx(Vector3.UP):
		return "memory trace is not flat on the ground"
	checked[trace] = true
	return ""


## An item's body: the model its public key names, or else the parcel's box and two ties,
## resting on the ground over its sighting, with a ring only under the pickup target.
static func _item(view: Node3D, marker: Node3D, look: String, material: String, broken: bool, shown: bool, selected: bool,
		checked: Dictionary) -> String:
	var body := marker.get_node_or_null("Body") as Node3D
	if body == null or marker.get_child_count() != 1:
		return "item without exactly a body"
	var at := marker.global_position
	var ring := body.get_node_or_null("Ring") as MeshInstance3D
	if ring == null or ring.visible != selected or ring.is_visible_in_tree() != (selected and shown):
		return "selection ring on the wrong item"
	var disc := ring.mesh as PlaneMesh
	if disc == null or not disc.material is ShaderMaterial or ring.layers & view.camera.cull_mask == 0 \
			or ring.get_child_count() != 0 or not ring.global_basis.y.normalized().is_equal_approx(body.global_basis.y.normalized()):
		return "selection ring cannot render flat under the item"
	checked[ring] = true
	var lowest := INF
	var models := 0
	var boxes := 0
	var wrapped := AABB()
	for child: Node in body.get_children():
		if child == ring:
			continue
		var part := child as MeshInstance3D
		if not part or part.get_child_count() != 0:
			return "unexpected item part"
		if part.mesh is BoxMesh:
			if not _box_renders(part, view.camera, shown):
				return "unrenderable parcel part"
			boxes += 1
		elif part.mesh == ItemLook.mesh(look, material, broken) and look != "":
			if not _model_renders(part, view.camera, shown):
				return "unrenderable item model"
			models += 1
		else:
			return "item model not chosen by its public key"
		var box: AABB = part.global_transform * part.get_aabb()
		# Within the sighting's tile, leaning down a slope by up to the footprint's half.
		if not AABB(at - Vector3(0.5, 0.3, 0.5), Vector3(1, 1.5, 1)).encloses(box):
			return "item geometry displaced from its sighting"
		var local: AABB = body.global_transform.affine_inverse() * part.global_transform * part.get_aabb()
		lowest = minf(lowest, local.position.y)
		if part.mesh is BoxMesh:
			wrapped = local if boxes == 1 else wrapped.merge(local)
		checked[part] = true
	if [models, boxes] != ([1, 0] if look != "" else [0, 3]):
		return "expected %s, found %d models and %d boxes" % [look if look else "the parcel", models, boxes]
	# One parcel size whatever it hides: its longest edge is the shared human-relative size.
	var edge := maxf(wrapped.size.x, maxf(wrapped.size.y, wrapped.size.z))
	if look == "" and (not HumanScale.has("parcel") or absf(edge - HumanScale.target("parcel")) > 0.002):
		return "parcel's longest edge %.3f is not the shared parcel size" % edge
	# Resting, not floating or buried: the underside on the body's ground plane, which leans
	# with the land measured independently around the sighting.
	if absf(lowest) > 0.002:
		return "item floats or sinks %.3f m off its ground plane" % lowest
	var probe := 0.2
	var dx := DrawnGround.height(view.terrain, at + Vector3.RIGHT * probe) - DrawnGround.height(view.terrain, at + Vector3.LEFT * probe)
	var dz := DrawnGround.height(view.terrain, at + Vector3.BACK * probe) - DrawnGround.height(view.terrain, at + Vector3.FORWARD * probe)
	if is_finite(dx) and is_finite(dz):
		# The lean stops at the view's limit on a step or cliff edge.
		var normal := Vector3(-dx, 2.0 * probe, -dz).normalized()
		var limit: float = view.objects.MAX_LEAN
		var up := body.global_basis.y.normalized()
		if absf(up.angle_to(Vector3.UP) - minf(normal.angle_to(Vector3.UP), limit)) > 0.01 \
				or (normal != Vector3.UP and up.angle_to(normal) > maxf(0.0, normal.angle_to(Vector3.UP) - limit) + 0.01):
			return "item does not lean with the ground"
	return ""


static func _model_renders(part: MeshInstance3D, camera: Camera3D, shown: bool) -> bool:
	if not part.mesh is ArrayMesh or part.mesh.get_surface_count() == 0 or not part.visible:
		return false
	if part.is_visible_in_tree() != shown or part.layers & camera.cull_mask == 0 or part.transparency >= 1.0:
		return false
	for surface: int in part.mesh.get_surface_count():
		var paint := part.get_active_material(surface) as StandardMaterial3D
		if paint == null or paint.albedo_color.a <= 0:
			return false
	return part.get_aabb().has_volume() and not is_zero_approx(part.global_basis.determinant())


## Object symbols use primitive boxes. The ArrayMesh length check used for
## land and the figure does not apply to BoxMesh.
static func _box_renders(part: MeshInstance3D, camera: Camera3D, shown: bool) -> bool:
	if not part.mesh is BoxMesh or not part.visible or part.is_visible_in_tree() != shown:
		return false
	if part.layers & camera.cull_mask == 0 or part.transparency >= 1.0 \
			or part.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
		return false
	var material := part.get_active_material(0) as StandardMaterial3D
	return material != null and material.albedo_color.a > 0 and part.get_aabb().has_volume() \
			and not is_zero_approx(part.global_basis.determinant())
