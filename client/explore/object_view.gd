extends Node3D
## Public sightings only. A remembered position gets a faint trace on the ground instead of a
## body, larger for a person than for an item, and no words. These symbols have no collision and
## do not take part in travel picking.
##
## A person in view is drawn by person_view.gd. An item is drawn by its public appearance key and,
## where its observer knows it, its material and whether it is broken (ItemLook); without a key it
## is the anonymous tied parcel. Either rests on the slope under it, or on the top of the thing that
## is there.
## Nothing here carries words: the pickup target gets only a ring on the ground, as v1 marked only
## what the player was about to pick up. An item the player was seen to pick up rises to them and
## shrinks away; nothing else that leaves the sightings does.
##
## v1's pickup outline rims, while Alt (Option) is held, every shown item near the player that the
## pickup query refuses for nothing but distance: gold what the hand reaches now, pale what a click
## walks up to. For 1.5 s it rims gold an item whose drop the explore event consumer reports through
## flash_drop(), also beyond the hand's reach. Only what a sight line reaches is rimmed, never memories, hidden
## pile members, rising bodies or anything while the bag is open or the window is unfocused.

const ItemLook := preload("res://explore/item_look.gd")
const PressOrder := preload("res://explore/ui/press_order.gd")
const PickupOutline := preload("res://explore/pickup_outline.gd")
const HumanScale := preload("res://explore/human_scale.gd")
const PlacedView := preload("res://explore/placed_view.gd")
const LookWork := preload("res://actor/look_work.gd")
const PersonLook := preload("res://actor/person_look.gd")
const PersonView := preload("res://explore/person_view.gd")
const GOLD := Color("f7da94")
const MEMORY := Color("becbda", 0.5)
## Provisional voxel pitch in scene metres, scaled to the existing explorer.
const VOXEL := 0.055
## Half the ground span v1 sampled for a floor item's slope (floor_items.gd _floor()).
const SLOPE_PROBE := 0.2
## The steepest lean, so a step or cliff edge under an item does not stand it on end.
const MAX_LEAN := 0.45
## The selection ring's radius and width in tiles, as a flat disc just above the ground.
const RING_RADIUS := 0.3
const RING_WIDTH := 0.035
const RING_LIFT := 0.006
## Last-seen traces: radius in tiles for a person and an item, and how many dashes ring them.
const TRACE_RADIUS := {"resident": 0.28, "item": 0.16}
const TRACE_DASHES := 12.0
## The rise to the player: seconds, the hand height above their feet, the arc, the end scale.
const LIFT_SECONDS := 0.32
const LIFT_HEIGHT := 0.55
const LIFT_ARC := 0.18
const LIFT_SCALE := 0.36
## v1 pickup_outline.gd FLASH_SECONDS: how long a reported drop stays rimmed once it lies still.
const FLASH_SECONDS := 1.5

var _markers: Dictionary[int, Node3D] = {}
## Items rising to the player, each {node, from: Transform3D, age}.
var _lifts: Array[Dictionary] = []
var _port: RefCounted
## Whoever is there when the view opens is drawn from its first frame.
var _opened := false
## The newest command already accounted for, by identity, so each is read once.
var _last_command: Variant = null
var _commands_read := false
var _outline: Node
## Reported drops still rimmed, by id: seconds left.
var _flashes: Dictionary[int, float] = {}
## Reported drops not yet matched to a shown row; they meet the next refresh or are dropped.
var _pending: Dictionary[int, bool] = {}
var _focused := true
## The last sight-line test: what it was asked about and the bodies it found exposed.
var _sighted: Array = []
var _exposed: Array[Node3D] = []
static var _discs: Dictionary[String, Mesh] = {}


func _ready() -> void:
	# Reads the list of parts now, not when the first person comes into sight.
	PersonLook.of(0, "")
	_outline = PickupOutline.new()
	# Internal, so it is not counted among the sightings' markers.
	add_child(_outline, false, Node.INTERNAL_MODE_BACK)


func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT]:
		_focused = false
	elif what in [NOTIFICATION_APPLICATION_FOCUS_IN, NOTIFICATION_WM_WINDOW_FOCUS_IN]:
		_focused = true
	elif what == NOTIFICATION_PREDELETE:
		LookWork.settle()


## The receiver for a public loot_dropped event, called once per event by the single explore
## event consumer: rims the dropped item for FLASH_SECONDS if the next refresh shows it
## visible and the pickup query refuses it for nothing but distance; otherwise the cue is dropped.
## Discovery never calls this.
func flash_drop(observed_id: int) -> void:
	if observed_id > 0:
		_pending[observed_id] = true


func refresh(port: RefCounted, terrain: Node3D, target: int, delta: float) -> void:
	_port = port
	var picked := _read_commands(port)
	var present := {}
	for person: Dictionary in port.objects.residents:
		_show(port, terrain, person, true, false, delta)
		present[person.observed_id] = true
	# Show one body per pile, with the selected name in front.
	var piles := {}
	for item: Dictionary in port.objects.items:
		_show(port, terrain, item, false, item.observed_id == target, delta)
		var marker := _markers[item.observed_id]
		present[item.observed_id] = true
		var key := Vector3i(item.position.x, item.position.y, int(item.visible))
		marker.visible = not piles.has(key) or item.observed_id == target
		if marker.visible:
			if piles.has(key):
				piles[key].hide()
			piles[key] = marker
	for id: int in _markers.keys():
		if not present.has(id):
			var marker := _markers[id]
			_markers.erase(id)
			_flashes.erase(id)
			if picked.has(id) and marker.visible and marker.get_meta("kind") == "item":
				_lift(marker)
			else:
				marker.free()
	_rim(port)
	_opened = true


## What is drawn of sighting `id` where it stands or lies, or null: a memory's trace, a pile's
## hidden members and what rises to the player show no body there.
func shown(id: int) -> Node3D:
	var marker := _markers.get(id) as Node3D
	return marker if marker != null and marker.visible and marker.get_meta("kind") != "memory" else null


## What is drawn of every sighting that shown() answers for.
func standing() -> Array:
	return _markers.keys().map(shown).filter(func(marker: Node3D) -> bool: return marker != null)


## Bodies rising to the player, for checks.
func lifting() -> int:
	return _lifts.size()


func _process(delta: float) -> void:
	advance(delta)


## Ends every rise and drop cue: the world shown is another one, or an earlier moment of it.
func interrupt() -> void:
	_flashes.clear()
	_pending.clear()
	for lift: Dictionary in _lifts:
		lift.node.free()
	_lifts.clear()


## Moves rising items on and runs drops' rims down; both paused with the world.
func advance(delta: float) -> void:
	if _port != null and _port.paused:
		return
	for id: int in _flashes.keys():
		_flashes[id] -= delta
		if _flashes[id] <= 0.0:
			_flashes.erase(id)
	if _lifts.is_empty():
		return
	var hand: Vector3 = _port.player_point() + Vector3.UP * LIFT_HEIGHT
	for lift: Dictionary in _lifts.duplicate():
		if lift.get("held", false):
			continue
		lift.age += delta
		var t := clampf(lift.age / LIFT_SECONDS, 0.0, 1.0)
		var node: Node3D = lift.node
		if t >= 1.0:
			_lifts.erase(lift)
			node.free()
			continue
		var from: Transform3D = lift.from
		var blend := smoothstep(0.0, 1.0, t)
		var at := from.origin.lerp(hand, blend) + Vector3.UP * LIFT_ARC * sin(PI * t)
		var size := lerpf(1.0, LIFT_SCALE, blend * blend)
		node.transform = Transform3D(from.basis.scaled(Vector3.ONE * size), at)


## Pick-ups the world accepted since the last frame. A floor change ends every rise instead.
## The first read only marks where the log stood; after that, everything past the last entry
## seen is new, all of it when none was seen yet or the log has trimmed it away.
func _read_commands(port: RefCounted) -> Dictionary:
	var issued: Array = port.issued
	var start := 0 if _commands_read else issued.size()
	if _commands_read and _last_command != null:
		for i in range(issued.size() - 1, -1, -1):
			if is_same(issued[i], _last_command):
				start = i + 1
				break
	_commands_read = true
	_last_command = null if issued.is_empty() else issued.back()
	var picked := {}
	for i in range(start, issued.size()):
		var command: Array = issued[i]
		if command[2] != "":
			continue
		if command[0] == "pick_up":
			picked[command[1]] = true
		elif command[0] == "use_stairs":
			picked.clear()
			interrupt()
	return picked


## Whether the key that shows what can be taken is held for this window.
func showing_takeable() -> bool:
	return _focused and PressOrder.pressed("show_takeable")


## Items rimmed now, by id, or only those rimmed as too far for the hand, for checks.
func rimmed(only_far := false) -> Array[int]:
	var ids: Array[int] = []
	if _outline == null:
		return ids
	for body: Node3D in _outline.marked(only_far):
		ids.append(body.get_parent().get_meta("id"))
	ids.sort()
	return ids


## Chooses the rimmed bodies. Costs nothing while Alt is up and no drop is reported; then
## asks the pickup query only about shown items, and repeats the sight lines only when the
## camera, the candidates or the people in the way change.
func _rim(port: RefCounted) -> void:
	var held := showing_takeable()
	if not held and _flashes.is_empty() and _pending.is_empty():
		_outline.clear()
		return
	var scene := get_parent()
	var at_hand := {}
	# A weapon reaches further than a hand, so a drop is lit where it fell, as v1 lit its
	# scattered loot beyond the pickup's reach.
	var lit := {}
	for item: Dictionary in port.objects.items:
		var id: int = item.observed_id
		var marker := _markers[id]
		if marker.get_meta("kind") == "item" and marker.visible and port.is_near(item.position) \
				and (held or _flashes.has(id) or _pending.has(id)):
			var refusal: String = port.query_pick_up(id)
			at_hand[id] = refusal == ""
			lit[id] = refusal in ["", "out_of_reach"]
	for id: int in _pending:
		if lit.get(id, false):
			_flashes[id] = FLASH_SECONDS
	_pending.clear()
	for id: int in _flashes.keys():
		if not lit.get(id, false):
			_flashes.erase(id)
	var pickup: Object = scene.get("pickup") if scene else null
	var camera := get_viewport().get_camera_3d()
	if camera == null or (pickup != null and pickup.has_method("is_bag_open") and pickup.is_bag_open()):
		_outline.clear()
		return
	var candidates: Array[Node3D] = []
	var far: Array[Node3D] = []
	for id: int in lit:
		if (held and lit[id]) or _flashes.has(id):
			var body := _markers[id].get_node("Body") as Node3D
			candidates.append(body)
			if not at_hand[id] and not _flashes.has(id):
				far.append(body)
	if candidates.is_empty():
		_outline.clear()
		return
	var player: Node3D = scene.get("player") if scene else null
	var blockers := _blockers()
	var figures: Array[MeshInstance3D] = []
	if player != null:
		for part: Node in [player] + player.find_children("*", "MeshInstance3D", true, false):
			if part is MeshInstance3D and part.is_visible_in_tree() and part.mesh != null:
				figures.append(part)
	var placed := figures.map(func(figure: MeshInstance3D) -> Transform3D: return figure.global_transform)
	var asked := [camera.global_transform, candidates, blockers, placed]
	if asked != _sighted:
		_sighted = asked
		_exposed.clear()
		var land: Node = scene.get("land") if scene else null
		var level := player.global_position.y if player else 0.0
		for body: Node3D in candidates:
			if PickupOutline.exposed(body, camera.global_position, land, blockers, figures, level):
				_exposed.append(body)
	_outline.show_bodies(_exposed, far, camera)


## The residents' parts a sight line can meet; the player's figure is met by its faces.
func _blockers() -> Array[AABB]:
	var boxes: Array[AABB] = []
	for marker: Node3D in _markers.values():
		if marker is PersonView and marker.is_visible_in_tree():
			boxes.append_array(marker.boxes())
	return boxes


func _lift(marker: Node3D) -> void:
	var ring := marker.get_node_or_null("Body/Ring")
	if ring:
		ring.free()
	marker.set_meta("kind", "lift")
	move_child(marker, -1)
	var lift := {"node": marker, "from": marker.transform, "age": 0.0}
	_lifts.append(lift)
	# What the character's own hand took (G, an order) the figure kneels for and carries in
	# the hand when it is free to (#136); what a window took only rises. It stays a lift here
	# meanwhile, so whatever ends the lifts ends this one. Cut short, it rises from where the
	# hand left it.
	var view := get_parent()
	var port: Variant = view.get("port") if view else null
	var hero: Variant = view.get("player") if view else null
	if port == null or not port.by_hand.erase(marker.get_meta("id")):
		return
	if hero is Node3D and hero.has_method("pick"):
		lift.held = hero.pick(marker, func(taken: bool) -> void:
			lift.held = false
			lift.from = marker.transform
			if taken:
				_lifts.erase(lift)
				marker.free())


func _show(port: RefCounted, terrain: Node3D, entry: Dictionary, person: bool, selected: bool, delta: float) -> void:
	var id: int = entry.observed_id
	var marker := _markers.get(id) as Node3D
	var kind := "resident" if person else "item"
	var look := ""
	var material := ""
	var broken := false
	if not entry.visible:
		look = kind
		kind = "memory"
	elif not person:
		look = ItemLook.public_key(entry)
		material = ItemLook.public_material(entry)
		broken = ItemLook.public_broken(entry)
	if marker == null or marker.get_meta("kind") != kind or marker.get_meta("look") != look \
			or marker.get_meta("material") != material or marker.get_meta("broken") != broken:
		if marker != null:
			marker.free()
		marker = _make(kind, look, material, broken)
		marker.set_meta("id", id)
		_markers[id] = marker
		add_child(marker)
	# For memory, position is the last sighting supplied by this observer, even on load.
	var point: Vector3 = port.point(entry.position, 0)
	var top: PlacedView.Top = null if person else terrain.top(point)
	point.y = terrain.height(point) if top == null else top.height
	marker.position = point
	if kind == "memory":
		return
	if person:
		var velocity: Vector2 = entry.velocity
		if velocity != Vector2.ZERO:
			marker.rotation.y = atan2(velocity.x, velocity.y)
		elif entry.has("heading") and entry.heading != marker.get_meta("heading", NAN):
			marker.rotation.y = entry.heading
			marker.set_meta("heading", entry.heading)
		var scene := get_parent()
		(marker as PersonView).present(entry, port, scene.get("land") if scene else null, delta, not _opened)
	else:
		var body: Node3D = marker.get_node("Body")
		# On a thing it was laid down with care, along it.
		body.basis = _rest(terrain, point, entry.position) if top == null else top.turn
		body.get_node("Ring").visible = selected


## v1 floor_items.gd _floor(): turn about the vertical, then lean with the ground. The turn
## comes from the public position, so it is the same for every observer and every frame.
static func _rest(terrain: Node3D, point: Vector3, position: Vector2i) -> Basis:
	var yaw := fposmod(float(hash(position) % 100_003) * 2.4, TAU)
	return lean(terrain, point) * Basis(Vector3.UP, yaw)


## The tilt of the ground at `point`, for what rests on it.
static func lean(terrain: Node3D, point: Vector3) -> Basis:
	var dx: float = terrain.height(point + Vector3.RIGHT * SLOPE_PROBE) \
			- terrain.height(point + Vector3.LEFT * SLOPE_PROBE)
	var dz: float = terrain.height(point + Vector3.BACK * SLOPE_PROBE) \
			- terrain.height(point + Vector3.FORWARD * SLOPE_PROBE)
	var normal := Vector3(-dx, 2.0 * SLOPE_PROBE, -dz).normalized()
	var tilt := Quaternion(Vector3.UP, normal)
	var angle := tilt.get_angle()
	if angle > MAX_LEAN:
		tilt = Quaternion.IDENTITY.slerp(tilt, MAX_LEAN / angle)
	return Basis(tilt)


func _make(kind: String, look: String, material: String, broken: bool) -> Node3D:
	var marker: Node3D = PersonView.new() if kind == "resident" else Node3D.new()
	marker.set_meta("kind", kind)
	marker.set_meta("look", look)
	marker.set_meta("material", material)
	marker.set_meta("broken", broken)
	if kind == "memory":
		var trace := MeshInstance3D.new()
		trace.name = "Trace"
		trace.mesh = _disc(TRACE_RADIUS[look], 0.05, MEMORY, TRACE_DASHES)
		trace.position.y = RING_LIFT
		trace.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		marker.add_child(trace)
	elif kind == "item":
		var body := Node3D.new()
		body.name = "Body"
		marker.add_child(body)
		var model := ItemLook.mesh(look, material, broken)
		if model != null:
			var part := MeshInstance3D.new()
			part.name = "Model"
			part.mesh = model
			part.transform = ItemLook.resting(model)
			body.add_child(part)
		else:
			# The anonymous form: a tied parcel says only that something lies here, one size
			# whatever it hides, its longest edge (the cord) the human-relative "parcel" size
			# (#138). It rests on the cord wrapped under it.
			var pitch := _parcel_edge() / 5.2
			_box(body, Vector3(0, 2.1, 0), Vector3(5, 4, 5), "b56a33", pitch)
			_box(body, Vector3(0, 2.1, 0), Vector3(1, 4.2, 5.2), "ffe099", pitch)
			_box(body, Vector3(0, 2.1, 0), Vector3(5.2, 4.1, 1), "ffe099", pitch)
		body.add_child(_ring())
	return marker


static func _ring() -> MeshInstance3D:
	var ring := MeshInstance3D.new()
	ring.name = "Ring"
	ring.mesh = _disc(RING_RADIUS, RING_WIDTH, Color(GOLD, 0.75), 0.0)
	ring.position.y = RING_LIFT
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.visible = false
	return ring


## A flat ring of `width` outside `radius` in tiles, solid or in `dashes` dashes, shared by key.
static func _disc(radius: float, width: float, colour: Color, dashes: float) -> Mesh:
	var key := "%s/%s/%s/%s" % [radius, width, colour, dashes]
	if not _discs.has(key):
		var disc := PlaneMesh.new()
		disc.size = Vector2.ONE * 2.0 * (radius + width)
		var shader := Shader.new()
		shader.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;
uniform vec4 colour : source_color;
uniform float inner;
uniform float dashes;
void fragment() {
	vec2 at = UV - 0.5;
	float r = length(at) * 2.0;
	float band = smoothstep(inner - 0.06, inner, r) * (1.0 - smoothstep(0.94, 1.0, r));
	if (dashes > 0.0) {
		band *= step(0.5, fract(atan(at.y, at.x) / TAU * dashes));
	}
	ALBEDO = colour.rgb;
	ALPHA = colour.a * band;
}
"""
		var paint := ShaderMaterial.new()
		paint.shader = shader
		paint.set_shader_parameter("colour", colour)
		paint.set_shader_parameter("inner", radius / (radius + width))
		paint.set_shader_parameter("dashes", dashes)
		disc.material = paint
		_discs[key] = disc
	return _discs[key]


## The parcel's longest edge from the shared human-relative sizes. Without that row the
## parcel keeps the figures' voxel so it never vanishes, and the error says why.
static func _parcel_edge() -> float:
	if HumanScale.has("parcel"):
		return HumanScale.target("parcel")
	push_error("object_view: %s has no \"parcel\" size" % HumanScale.DATA)
	return 5.2 * VOXEL


func _box(parent: Node3D, centre: Vector3, size: Vector3, colour: String, pitch := VOXEL) -> void:
	var part := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size * pitch
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(colour)
	box.material = material
	part.mesh = box
	part.position = centre * pitch
	parent.add_child(part)
