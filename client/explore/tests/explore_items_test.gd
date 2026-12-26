extends SceneTree
## Ground items in the running exploration scene: the public appearance key alone picks a v1
## model, anything else stays the anonymous parcel, each rests on its slope, the pickup target
## alone has a ring, and only a pickup the world accepted lifts a body to the player.
## tools/offscreen/run.sh also runs these cases with --capture for visual inspection.
## just pixels:

const WorldPort := preload("res://explore/world_port.gd")
const Driver := preload("res://explore/tests/driver.gd")
const ScriptedWorld := preload("res://explore/tests/scripted_world.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const DrawnObjects := preload("res://explore/tests/drawn_objects.gd")
const ItemLook := preload("res://explore/item_look.gd")
const RecordingFigure := preload("res://explore/tests/recording_figure.gd")
const HumanScale := preload("res://explore/human_scale.gd")
const START := Vector2(8.5, 8.5)
const UNIT := GocchaExplore.UNITS_PER_TILE
const FOOT := Vector2i(START * UNIT)

## The camera's side of the start on the ground, measured by the first outline case.
var _toward := Vector2.DOWN


class Floor extends ScriptedWorld:
	var answers := {}
	var result := ""
	var attempts: Array[int] = []
	var observations := {"items": [], "residents": [], "bag": {
		"items": [], "used_slots": 0, "max_slots": 5, "weight_g": 0, "max_weight_g": 800}}
	## Events the next advance reports, once.
	var reports: Array[Dictionary] = []

	func drop(id: int) -> void:
		reports.append({"kind": "loot_dropped", "observed_id": id, "source_observed_id": null, "tick": _tick + 1})

	func advance(usec: int) -> Array[Dictionary]:
		var out := super(usec)
		out.append_array(reports)
		reports.clear()
		return out

	func object_snapshot() -> Dictionary:
		return observations.duplicate(true)

	func query_pick_up(id: int) -> String:
		return answers.get(id, "out_of_reach")

	func pick_up(id: int, _x := -1, _y := -1) -> String:
		attempts.append(id)
		if result == "":
			observations.items = observations.items.filter(func(row: Dictionary) -> bool:
				return row.observed_id != id)
		return result

	func use_stairs() -> String:
		observations.items.clear()
		return ""


## The live seeded region, its floor rows given appearance keys where the world sends none
## (standing in for #156's keys until they land), or stripped of every key. Rows, positions
## and answers are the world's.
class Keyed extends RefCounted:
	var live: Object
	var keys := {}
	var strip := false

	func _init(world: Object, by_name: Dictionary) -> void:
		live = world
		keys = by_name

	func object_snapshot() -> Dictionary:
		var objects: Dictionary = live.object_snapshot()
		for row: Dictionary in objects.items:
			if strip:
				row.erase("appearance")
			elif row.visible and keys.has(row.name) and row.get("appearance", "") == "":
				row.appearance = keys[row.name]
		return objects

	func snapshot() -> Dictionary: return live.snapshot()
	func stairs_snapshot() -> Dictionary: return live.stairs_snapshot()
	func area_size() -> Vector2i: return live.area_size()
	func terrain(origin: Vector2i, size: Vector2i) -> Dictionary: return live.terrain(origin, size)
	func land_at(cell: Vector2i) -> Dictionary: return live.land_at(cell)
	func land(since: int) -> Dictionary: return live.land(since)
	func advance(usec: int) -> Array[Dictionary]: return live.advance(usec)
	func set_move(direction: Vector2) -> String: return live.set_move(direction)
	func move_to(position: Vector2i) -> String: return live.move_to(position)
	func stop() -> String: return live.stop()
	func set_paused(paused: bool) -> String: return live.set_paused(paused)
	func use_stairs() -> String: return live.use_stairs()
	func query_pick_up(id: int) -> String: return live.query_pick_up(id)
	func query_carry(id: int) -> String: return live.query_carry(id)
	func query_sources() -> Array[Dictionary]: return live.query_sources()
	func pick_up(id: int, x := -1, y := -1) -> String: return live.pick_up(id, x, y)


func _initialize() -> void:
	Engine.max_fps = 60
	_run.call_deferred()


func _run() -> void:
	await CaseRunner.run(self, [_looks, _first_lift, _lifts, _outline, _outline_many, _outline_cover, _outline_hidden, _drops, _drop_endings, _live], func() -> void: pass,
			func(ran: int) -> String:
				if OS.get_cmdline_user_args().has("--capture"):
					print("GOCCHA_EXPLORE_ITEMS_TEST_OK")
				return "explore items: %d cases" % ran)


## A meadow with a ridge and a hollow next to the start, so some items lie on slopes.
static func _land() -> Dictionary:
	var cells := ScriptedWorld.meadow(Vector2i(18, 18))
	ScriptedWorld.set_corner(cells, Vector2i(10, 8), 3)
	ScriptedWorld.set_corner(cells, Vector2i(10, 9), 3)
	ScriptedWorld.set_corner(cells, Vector2i(7, 10), 0)
	return cells


static func _row(id: int, name: String, cell: Vector2, look: Variant) -> Dictionary:
	var row := {"observed_id": id, "name": name, "visible": true, "last_seen_tick": 0,
		"position": Vector2i(cell * UNIT)}
	if look != null:
		row.appearance = look
	return row


static func _sorted(size: Vector3) -> Vector3:
	var sides := [size.x, size.y, size.z]
	sides.sort()
	return Vector3(sides[0], sides[1], sides[2])


## The drawn extent of a node and everything under it, in world space. Only what has a surface
## counts: a light's box is its reach, and the player carries a lamp at night.
static func _extent(node: Node) -> AABB:
	var box := AABB()
	var found := false
	for part: Node in [node] + node.find_children("*", "GeometryInstance3D", true, false):
		if part is GeometryInstance3D and part.is_visible_in_tree():
			var placed: AABB = part.global_transform * part.get_aabb()
			box = placed if not found else box.merge(placed)
			found = true
	return box


## Items stand at their human-relative sizes (#138) beside the player at the normal camera:
## each shared mesh's longest side is its registered target, made once from the untouched
## source, hand-held things stay shorter than a sword, the ring than the salve, the spear
## longer than a sword and below one and a half bodies, and the readable ring is the same for
## every item. Prints the longest side over the player's height: v1's 0.42 footprint (removed),
## the raw model and now.
func _against_player(view: Node3D) -> String:
	var tall := _extent(view.player).size.y
	var reference: float = JSON.parse_string(FileAccess.get_file_as_string(HumanScale.DATA)).reference.standing_height
	if absf(tall / reference - 1.0) > 0.05:
		return "the player stands %.3f tall, not the %.3f the sizes were set against" % [tall, reference]
	var report: PackedStringArray = []
	var longest := {}
	for look: String in ItemLook.MODELS.keys() + ItemLook.FORMS:
		var source: Mesh = ItemLook._load(ItemLook.MODELS[look]) if ItemLook.MODELS.has(look) else ItemLook._whetstone()
		var raw := _longest(source.get_aabb().size)
		var shown := _longest(ItemLook.mesh(look, "").get_aabb().size)
		var by := HumanScale.factor(look, source.get_aabb().size)
		if not HumanScale.has(look) or not is_equal_approx(shown, raw * by) or HumanScale.factor(look, ItemLook.mesh(look, "").get_aabb().size) != 1.0:
			return "%s is not at its registered size once: raw %.3f, shown %.3f, factor %.3f" % [look, raw, shown, by]
		longest[look] = shown
		report.append("%s %.2f/%.2f->%.2f" % [look, raw * clampf(0.42 / raw, 0.45, 4.0) / tall, raw / tall, shown / tall])
	print("item longest side / player height %.3f, v1 footprint/raw->now: %s" % [tall, ", ".join(report)])
	var small: Array = [longest.salve, longest.scroll_identify, longest.silver_ring, longest.whetstone, longest.travel_ration]
	if small.max() >= longest.sword or longest.silver_ring >= longest.salve \
			or longest.spear <= longest.sword or longest.spear >= tall * 1.5:
		return "item sizes lost their proportions to each other or to the player"
	var rings := {}
	for marker: Node in view.objects._markers.values():
		var ring := marker.get_node_or_null("Body/Ring") as MeshInstance3D
		if ring != null:
			rings[ring.mesh] = true
	if rings.size() != 1:
		return "the pickup ring changes size with the item"
	return ""


## The body's parts as mesh class, size and placement, rounded, ignoring the ring.
static func _parts(marker: Node3D) -> Array:
	var parts := []
	for part: Node in marker.get_node("Body").get_children():
		if part.name != "Ring":
			var mesh: Mesh = (part as MeshInstance3D).mesh
			parts.append([mesh.get_class(), mesh.get_aabb().size.snappedf(0.0001),
				(part as Node3D).position.snappedf(0.0001), (mesh.surface_get_material(0) as BaseMaterial3D).albedo_color])
	return parts


static func _longest(size: Vector3) -> float:
	return maxf(size.x, maxf(size.y, size.z))


func _looks() -> String:
	var world := Floor.new(_land(), START)
	world.observations.items = [
		_row(101, "剣", Vector2(9.1, 8.6), "sword"),
		_row(102, "銀の指輪", Vector2(9.7, 8.3), "silver_ring"),
		_row(103, "石材", Vector2(8.0, 9.2), "stone_chunk"),
		_row(104, "槍", Vector2(9.6, 9.3), "spear"),
		_row(105, "鱗鎧", Vector2(7.4, 8.4), "scale_armor"),
		_row(106, "薬草軟膏", Vector2(8.6, 7.6), "salve"),
		_row(107, "鑑定の巻物", Vector2(7.6, 9.6), "scroll_identify"),
		_row(108, "竜の卵", Vector2(9.0, 10.0), "dragon_egg"),
		_row(109, "包み", Vector2(8.2, 10.1), null),
		_row(110, "未鑑定の剣", Vector2(7.2, 7.4), ""),
		# A chest guard drawn as v1's plate cuirass, a whetstone made in v1's style, and values
		# that are not a public String key.
		_row(112, "胸当て", Vector2(9.9, 9.9), "vest"),
		_row(113, "砥石", Vector2(7.0, 9.0), "whetstone"),
		_row(114, "包み", Vector2(10.2, 9.0), 7),
		_row(115, "包み", Vector2(6.8, 8.2), &"sword"),
		_row(116, "包み", Vector2(8.9, 6.9), {"key": "sword"}),
		# A hidden member of the sword's pile keeps its own body without being shown.
		_row(117, "槍", Vector2(9.1, 8.6), "spear"),
		{"observed_id": 111, "name": "剣", "visible": false, "last_seen_tick": 0,
			"position": Vector2i(Vector2(10.4, 7.4) * UNIT), "appearance": "sword"},
	]
	world.answers = {101: ""}
	var drive := Driver.new(self, world)
	drive.frame()
	var failure := await _looks_in(drive, world)
	await drive.dispose()
	return failure


func _looks_in(drive: Driver, world: Floor) -> String:
	var view := drive.view
	var failure := DrawnObjects.check(view)
	if failure != "":
		return failure
	var markers: Dictionary = view.objects._markers
	var meshes := {}
	for row: Dictionary in world.observations.items:
		var model := markers[row.observed_id].get_node_or_null("Body/Model") as MeshInstance3D
		var raw: Variant = row.get("appearance")
		var look: String = raw if raw is String and (ItemLook.MODELS.has(raw) or raw == "whetstone") else ""
		if not row.visible or look == "":
			if model != null:
				return "%s drew a model without a public key" % row.name
			continue
		if model == null or model.mesh != ItemLook.mesh(look, "") or (meshes.has(model.mesh) and row.observed_id != 117):
			return "%s is not drawn as its own model" % look
		meshes[model.mesh] = true
		# The model's own size, only turned: thinnest side up, no common footprint.
		var basis: Basis = model.transform.basis
		var raw_size: Vector3 = model.mesh.get_aabb().size
		var box: AABB = model.transform * model.mesh.get_aabb()
		if not basis.get_scale().is_equal_approx(Vector3.ONE) or not _sorted(box.size).is_equal_approx(_sorted(raw_size)) \
				or box.size.y > minf(box.size.x, box.size.z) + 0.002:
			return "%s is not laid flat at its own size: %s from %s" % [look, box.size, raw_size]
	if meshes.size() != 9 or markers[111].get_child_count() != 1 or markers[117].is_visible_in_tree():
		return "missing models, a remembered body or a shown pile member"
	# Missing, unknown and malformed keys all draw the one parcel, its parts alike.
	var anonymous := _parts(markers[109])
	for id: int in [108, 110, 114, 115, 116]:
		if _parts(markers[id]) != anonymous:
			return "row %d draws a different anonymous form" % id
	var sizes := _against_player(view)
	if sizes != "":
		return sizes
	# Unknown keys stay anonymous; the chest guard reads apart from the scale armour.
	for key: String in ["dragon_egg", "", "stone", "Sword"]:
		if ItemLook.has_model(key) or ItemLook.mesh(key, "") != null:
			return "%s has a model" % key
	if ItemLook.mesh("vest", "").get_aabb().size.is_equal_approx(ItemLook.mesh("scale_armor", "").get_aabb().size):
		return "chest guard and scale armour share a silhouette"
	var leaning := 0
	for id: int in markers:
		var body := markers[id].get_node_or_null("Body") as Node3D
		leaning += int(body != null and body.basis.y.angle_to(Vector3.UP) > 0.05)
	if leaning < 2:
		return "no item leans on the slopes beside the start"
	if not await _still("items_default"):
		return "could not capture items"

	# A name says nothing about the look: renaming keeps every body as it was.
	var sword: Node3D = markers[101]
	var parcel: Node3D = markers[109]
	world.observations.items[0].name = "鉄の剣"
	world.observations.items[8].name = "銀の指輪"
	drive.frame()
	if not is_same(markers[101], sword) or not is_same(markers[109], parcel) \
			or markers[109].has_node("Body/Model"):
		return "a name changed an item's body"
	failure = DrawnObjects.check(view)
	if failure != "":
		return failure
	# The material does, once the row tells it.
	world.observations.items[0].material = "silver"
	drive.frame()
	failure = DrawnObjects.check(view)
	if failure != "" or ItemLook.mesh("sword", "silver") == ItemLook.mesh("sword", ""):
		return "a sword known to be silver: " + failure
	world.observations.items[0].erase("material")
	# The key does: a key learned and lost again swaps model and parcel.
	world.observations.items[8].appearance = "silver_ring"
	drive.frame()
	var ring := markers[109].get_node_or_null("Body/Model") as MeshInstance3D
	if ring == null or ring.mesh != ItemLook.mesh("silver_ring", ""):
		return "a public key did not choose the model"
	world.observations.items[8].appearance = ""
	drive.frame()
	if markers[109].has_node("Body/Model"):
		return "a withdrawn key left the model"
	# The same observed ID changing key changes its model in place of the old one.
	world.observations.items[0].appearance = "spear"
	drive.frame()
	if markers[101].get_node("Body/Model").mesh != ItemLook.mesh("spear", ""):
		return "a changed key kept the old model"
	# Out of sight it is a memory with no body, and back in sight it has its look again.
	world.observations.items[0].visible = false
	drive.frame()
	if markers[101].get_child_count() != 1 or markers[101].get_meta("kind") != "memory":
		return "a remembered item kept its body"
	world.observations.items[0].visible = true
	drive.frame()
	if markers[101].get_node("Body/Model").mesh != ItemLook.mesh("spear", ""):
		return "a seen-again item lost its look"
	return DrawnObjects.check(view)


## v1's pickup outline: Alt rims exactly the shown items refused for nothing but distance that a
## sight line reaches, pale those out of the hand's reach; a reported drop rims its item for 1.5 s of unpaused time; nothing else rims.
func _outline() -> String:
	var world := Floor.new(_land(), START)
	var drive := Driver.new(self, world)
	drive.view.objects.set_process(false)
	drive.frame()
	var failure := await _outline_in(drive, world)
	drive.hold(KEY_ALT, false)
	await drive.dispose()
	return failure


func _outline_in(drive: Driver, world: Floor) -> String:
	var view := drive.view
	var objects: Node3D = view.objects
	# Lay the items on the camera's side of the player, so the figure hides none but one of them.
	var eye: Vector3 = view.camera.global_position
	var toward := Vector2(eye.x - START.x, eye.z - START.y).normalized()
	_toward = toward
	var across := Vector2(-toward.y, toward.x)
	var at := func(ahead: float, side: float) -> Vector2: return START + toward * ahead + across * side
	world.observations.items = [
		_row(301, "剣", at.call(0.7, -0.5), "sword"),
		_row(302, "包み", at.call(0.7, 0.5), null),
		_row(303, "銀の指輪", at.call(1.1, 0.0), "silver_ring"),
		_row(304, "槍", at.call(0.4, 0.0), "spear"),
		# Hidden under the sword in its pile.
		_row(305, "薬草軟膏", at.call(0.7, -0.5), "salve"),
		{"observed_id": 306, "name": "剣", "visible": false, "last_seen_tick": 0,
			"position": Vector2i(at.call(1.4, 0.6) * UNIT), "appearance": "sword"},
		_row(307, "砥石", at.call(3.5, 0.0), "whetstone"),
		# Just behind the player as the camera sees them: the figure hides it.
		_row(308, "薬草軟膏", at.call(-0.3, 0.0), "salve"),
	]
	world.answers = {301: "", 302: "", 303: "", 304: "no_space", 305: "", 307: "out_of_reach", 308: ""}
	drive.frame()
	if objects.rimmed() != [] or objects._outline.showing():
		return "rimmed without Alt or a drop"
	if objects._outline._mask.render_target_update_mode != SubViewport.UPDATE_DISABLED:
		return "the outline mask renders while idle"
	if not await _still("outline_plain"):
		return "could not capture"
	drive.hold(KEY_ALT, true)
	drive.frame()
	if objects.rimmed() != [301, 302, 303, 307] or objects.rimmed(true) != [307] or not objects._outline.showing():
		return "Alt rimmed %s, %s of them pale" % [objects.rimmed(), objects.rimmed(true)]
	world.near = 2.0
	drive.frame()
	if objects.rimmed() != [301, 302, 303]:
		return "with what is near ending before the whetstone, Alt rimmed %s" % [objects.rimmed()]
	world.near = 1000.0
	drive.frame()
	# The mask copies each rimmed body's own parts, numbered per body, and never its ring;
	# the bodies themselves keep their single layer.
	var copied := {}
	for entry: Array in objects._outline.copies():
		var part: MeshInstance3D = entry[1]
		var id: int = part.get_parent().get_parent().get_meta("id")
		if part.name == "Ring" or entry[0].mesh != part.mesh or entry[0].get_parent() == part.get_parent():
			return "the mask copied %s of row %d wrongly" % [part.name, id]
		copied[id] = copied.get(id, []) + [entry[2]]
	if copied.keys().size() != 4 or not copied.keys().all(func(id: int) -> bool: return id in [301, 302, 303, 307]):
		return "the mask copied %s" % [copied]
	for id: int in objects._markers:
		for part: Node in objects._markers[id].find_children("*", "MeshInstance3D", true, false):
			if (part as MeshInstance3D).layers != 1:
				return "row %d part %s changed layers" % [id, part.name]
	if not await _still("outline_alt"):
		return "could not capture"
	# A person standing between the camera and the parcel hides its rim until they move on.
	var parcel: Vector3 = objects._markers[302].global_position
	var between := Vector2(parcel.x, parcel.z) + toward * 0.3
	world.observations.residents = [{"observed_id": 350, "name": "ミナ", "visible": true,
		"last_seen_tick": 0, "position": Vector2i(between * UNIT), "velocity": Vector2.ZERO}]
	drive.frame()
	if objects.rimmed() != [301, 303, 307]:
		return "a rim showed through a person: %s" % [objects.rimmed()]
	world.observations.residents.clear()
	drive.frame()
	if objects.rimmed() != [301, 302, 303, 307]:
		return "the rim did not return once the person moved on"
	# Not while the window is out of focus, nor while the bag is open.
	objects.notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
	drive.frame()
	if objects.rimmed() != [] or objects._outline.showing():
		return "rimmed out of focus"
	objects.notification(NOTIFICATION_APPLICATION_FOCUS_IN)
	drive.frame()
	if objects.rimmed() != [301, 302, 303, 307]:
		return "the rim did not return with focus"
	if view.pickup.has_method("is_bag_open"):
		drive.tap(KEY_TAB)
		drive.frame()
		if not view.pickup.is_bag_open() or objects.rimmed() != []:
			return "rimmed with the bag open"
		drive.tap(KEY_TAB)
		drive.frame()
	drive.hold(KEY_ALT, false)
	drive.frame()
	if objects.rimmed() != [] or objects._outline.showing():
		return "the rim stayed after Alt"
	# A reported drop rims for 1.5 s of unpaused time.
	objects.flash_drop(301)
	drive.frame()
	if objects.rimmed() != [301]:
		return "a reported drop was not rimmed"
	objects.advance(1.0)
	drive.tap(KEY_SPACE)
	drive.frame()
	objects.advance(5.0)
	drive.frame()
	if not view.port.paused or objects.rimmed() != [301]:
		return "the drop rim ran down while paused"
	drive.tap(KEY_SPACE)
	objects.advance(0.6)
	drive.frame()
	if objects.rimmed() != []:
		return "the drop rim outlived 1.5 s"
	# A cue meets only the next refresh: a row seen later, or space found later, is not lit.
	objects.flash_drop(399)
	objects.flash_drop(304)
	drive.frame()
	world.observations.items.append(_row(399, "砥石", at.call(1.0, -0.9), "whetstone"))
	world.answers[399] = ""
	world.answers[304] = ""
	drive.frame()
	if objects.rimmed() != [] or not objects._pending.is_empty() or not objects._flashes.is_empty():
		return "a stale cue lit %s" % [objects.rimmed()]
	# Picking up a lit item ends its rim; the rising body carries none.
	objects.flash_drop(301)
	drive.frame()
	view.pickup.target = 301
	drive.tap(KEY_G)
	drive.frame()
	if objects.lifting() != 1 or objects.rimmed() != [] or objects._flashes.has(301):
		return "a picked item kept its rim"
	if not objects._outline.copies().is_empty():
		return "the rising body is still in the mask"
	objects.advance(1.0)
	# A floor change ends every rim and cue.
	objects.flash_drop(303)
	drive.frame()
	objects.flash_drop(302)
	view.port.use_stairs()
	drive.frame()
	if objects.rimmed() != [] or not objects._flashes.is_empty() or not objects._pending.is_empty():
		return "a rim survived the floor change"
	return ""


## With many things rimmed, near and far mixed in the order they are drawn, each has a number of
## its own, its own colour and its own depth. Past the last number each still keeps its colour.
func _outline_many() -> String:
	var failure := await _many(40)
	return failure if failure != "" else await _many(230)


func _many(things: int) -> String:
	var world := Floor.new(_land(), START)
	var drive := Driver.new(self, world)
	var objects: Node3D = drive.view.objects
	objects.set_process(false)
	var across := Vector2(-_toward.y, _toward.x)
	var far: Array[int] = []
	for i: int in things:
		var id := 701 + i
		world.observations.items.append(_row(id, "銀の指輪",
			START + _toward * (0.7 + i / 24 * 0.3) + across * (i % 24 - 11.5) * 0.3, "silver_ring"))
		world.answers[id] = "" if i % 3 == 0 else "out_of_reach"
		if i % 3 != 0:
			far.append(id)
	drive.hold(KEY_ALT, true)
	drive.frame()
	var failure := ""
	var count: int = objects.rimmed().size()
	if count != things or objects.rimmed(true) != far:
		failure = "of %d things %d are rimmed, pale %s" % [things, count, objects.rimmed(true)]
	elif not await _still("outline_many_%d" % things):
		failure = "could not capture"
	else:
		failure = _numbered(objects._outline, far, drive.view.camera)
	drive.hold(KEY_ALT, false)
	await drive.dispose()
	return failure


## What the rim's shader is told of every copy, and in a captured run what the mask holds there.
func _numbered(outline: Node, far: Array[int], camera: Camera3D) -> String:
	var at_hand: PackedFloat32Array = outline._paint.get_shader_parameter("at_hand")
	var nearest: PackedFloat32Array = outline._paint.get_shader_parameter("nearest")
	var mask: Image = outline._mask.get_texture().get_image() if OS.get_cmdline_user_args().has("--capture") else null
	var owners := {}
	var depths := {}
	for entry: Array in outline.copies():
		var part: MeshInstance3D = entry[1]
		var id: int = part.get_parent().get_parent().get_meta("id")
		var number: int = entry[2]
		if owners.get(number, id) != id and number < outline.NUMBERS - 1:
			return "things %d and %d share number %d" % [owners[number], id, number]
		owners[number] = id
		if (at_hand[number] == 1.0) != (not id in far):
			return "thing %d (far: %s) has the other colour" % [id, id in far]
		var box: AABB = part.global_transform * part.get_aabb()
		for corner: int in 8:
			depths[number] = minf(depths.get(number, INF), -(camera.global_transform.affine_inverse() * box.get_endpoint(corner)).z)
	for number: int in owners:
		if not is_equal_approx(depths[number], nearest[number]):
			return "thing %d is taken to be %.3f m away, not %.3f" % [owners[number], nearest[number], depths[number]]
	if mask == null:
		return ""
	var drawn := {}
	for y in mask.get_height():
		for x in mask.get_width():
			var dot := mask.get_pixel(x, y)
			if dot.a >= 0.5:
				drawn[outline.number_in(dot)] = true
	print("mask: %d numbers drawn of %d" % [drawn.size(), owners.size()])
	return "" if drawn.keys().all(func(number: int) -> bool: return owners.has(number)) and drawn.size() == owners.size() \
		else "the mask holds %s" % [drawn.keys()]


## A sword half behind a tower, seen from the camera: rimmed, since a sight line reaches the
## end that sticks out, and in the capture the rim stops at the wall and the roof instead of
## showing through them.
func _outline_cover() -> String:
	var cells := _land()
	var across := Vector2(-_toward.y, _toward.x)
	var tower := Vector2i((START - _toward * 1.2).floor())
	var sword := START - _toward * 2.6 + across * 0.7
	cells[tower].feature = "landmark"
	var world := Floor.new(cells, START)
	world.observations.items = [_row(401, "剣", sword, "sword")]
	world.answers = {401: ""}
	var drive := Driver.new(self, world)
	drive.view.objects.set_process(false)
	drive.frame()
	var failure := ""
	if not await _still("outline_cover_plain"):
		failure = "could not capture"
	drive.hold(KEY_ALT, true)
	drive.frame()
	print("cover: tower %s sword %s rimmed %s" % [tower, sword, drive.view.objects.rimmed()])
	if failure == "" and drive.view.objects.rimmed() != [401]:
		failure = "the sword sticking out past the tower was not rimmed"
	if failure == "" and not await _still("outline_cover_alt"):
		failure = "could not capture"
	drive.hold(KEY_ALT, false)
	await drive.dispose()
	return failure


## Items wholly behind a tower, one low behind its wall and one further back behind its roof:
## neither Alt nor a reported drop rims them, and the picture does not change. The same items
## on the same ground without the tower are both rimmed.
func _outline_hidden() -> String:
	for built: bool in [true, false]:
		var failure := await _behind_tower(built)
		if failure != "":
			return failure
	return ""


func _behind_tower(built: bool) -> String:
	var cells := _land()
	var tower := Vector2i((START - _toward * 1.2).floor())
	if built:
		cells[tower].feature = "landmark"
	var middle := Vector2(tower) + Vector2.ONE * 0.5
	var world := Floor.new(cells, START)
	world.observations.items = [
		_row(411, "剣", middle - _toward * 0.9, "sword"),
		_row(412, "剣", middle - _toward * 2.6, "sword"),
	]
	world.answers = {411: "", 412: ""}
	var drive := Driver.new(self, world)
	var objects: Node3D = drive.view.objects
	objects.set_process(false)
	drive.frame()
	var label := "outline_hidden" if built else "outline_unhidden"
	var shot := await _still(label + "_plain")
	var plain := _picture()
	drive.hold(KEY_ALT, true)
	objects.flash_drop(411)
	objects.flash_drop(412)
	drive.frame(0.0)
	var lit: Array = objects.rimmed()
	shot = await _still(label + "_alt") and shot
	var changed := _changed(plain, _picture())
	drive.hold(KEY_ALT, false)
	await drive.dispose()
	print("behind a tower %s: rimmed %s, %d pixels changed" % [built, lit, changed])
	if not shot:
		return "could not capture"
	if lit != ([] if built else [411, 412]):
		return "items wholly behind a tower (built: %s) rimmed %s" % [built, lit]
	if plain != null and (changed == 0) != built:
		return "Alt changed %d pixels, tower built: %s" % [changed, built]
	return ""


## The last frame drawn, only in a captured run.
func _picture() -> Image:
	return root.get_texture().get_image() if OS.get_cmdline_user_args().has("--capture") else null


static func _changed(before: Image, after: Image) -> int:
	var count := 0
	if before != null:
		for y in before.get_height():
			for x in before.get_width():
				if before.get_pixel(x, y) != after.get_pixel(x, y):
					count += 1
	return count


## The world's own loot_dropped events, through the view's one event consumer.
func _drops() -> String:
	var world := Floor.new(_land(), START)
	var drive := Driver.new(self, world)
	drive.view.objects.set_process(false)
	var failure := _drops_in(drive, world)
	drive.hold(KEY_ALT, false)
	await drive.dispose()
	return failure


func _drops_in(drive: Driver, world: Floor) -> String:
	var view := drive.view
	var objects: Node3D = view.objects
	drive.frame()
	var eye: Vector3 = view.camera.global_position
	var toward := Vector2(eye.x - START.x, eye.z - START.y).normalized()
	var across := Vector2(-toward.y, toward.x)
	var near := START + toward * 0.7 - across * 0.5
	var far := START + toward * 1.6 - across * 0.6
	world.answers = {501: "", 502: "out_of_reach", 503: "", 504: "", 505: "no_space", 506: ""}
	world.observations.items = [
		_row(503, "剣", START + toward * 0.7 + across * 0.5, "sword"),
		_row(505, "槍", START + toward * 0.4, "spear"),
		_row(506, "砥石", START + toward * 1.0, "whetstone"),
	]
	world.observations.items[0].visible = false
	drive.frame()
	drive.frame()
	if objects.rimmed() != []:
		return "items merely seen lit %s" % [objects.rimmed()]
	# 501 and 502 appear with their events; 503 is remembered, 504 lies under 501, 505 has no
	# room in the bag and 599 was never shown. Nothing reports 506.
	world.observations.items.append_array([_row(501, "鱗鎧", near, "scale_armor"),
		_row(504, "薬草軟膏", near, "salve"), _row(502, "鱗鎧", far, "scale_armor")])
	for id: int in [501, 502, 503, 504, 505, 599]:
		world.drop(id)
	drive.frame()
	drive.frame()
	if objects.rimmed() != [501, 502] or not objects._pending.is_empty():
		return "the reported drops lit %s" % [objects.rimmed()]
	var problem := DrawnObjects.check(view)
	if problem != "":
		return problem
	# Out of the hand's reach the far drop is gold by its own event only, and pale to Alt after it.
	objects.advance(1.4)
	drive.frame()
	if objects.rimmed() != [501, 502] or objects.rimmed(true) != []:
		return "the drops went dark or pale early: %s, pale %s" % [objects.rimmed(), objects.rimmed(true)]
	objects.advance(0.2)
	drive.hold(KEY_ALT, true)
	drive.frame()
	if objects.rimmed() != [501, 502, 506] or objects.rimmed(true) != [502]:
		return "Alt after the drops rimmed %s, pale %s" % [objects.rimmed(), objects.rimmed(true)]
	drive.hold(KEY_ALT, false)
	for i in 3:
		drive.frame()
		if objects.rimmed() != [] or not objects._flashes.is_empty():
			return "a drop was lit again: %s" % [objects.rimmed()]
	# Pausing and resuming repeats nothing.
	drive.tap(KEY_SPACE)
	drive.frame()
	drive.tap(KEY_SPACE)
	drive.frame()
	drive.frame()
	if view.port.paused or objects.rimmed() != []:
		return "resuming lit %s" % [objects.rimmed()]
	# One drop already lit and one just reported: neither follows the player over the stairs,
	# even to a floor that shows the same handles.
	world.drop(501)
	drive.frame()
	drive.frame()
	if objects.rimmed() != [501]:
		return "a second report lit %s" % [objects.rimmed()]
	world.drop(502)
	drive.frame()
	var rows: Array = world.observations.items.duplicate(true)
	if not view.port.use_stairs():
		return "the stairs were refused"
	world.observations.items = rows
	for i in 2:
		drive.frame()
		if objects.rimmed() != [] or not objects._flashes.is_empty():
			return "a drop was lit again after the stairs: %s" % [objects.rimmed()]
	return ""


## A pause holds a lit drop's time. Whatever ends its cue ends it for good, even when the item
## shows again.
func _drop_endings() -> String:
	var world := Floor.new(_land(), START)
	var drive := Driver.new(self, world)
	drive.view.objects.set_process(false)
	var failure := _drop_endings_in(drive, world)
	await drive.dispose()
	return failure


func _drop_endings_in(drive: Driver, world: Floor) -> String:
	var view := drive.view
	var objects: Node3D = view.objects
	drive.frame()
	var eye: Vector3 = view.camera.global_position
	var toward := Vector2(eye.x - START.x, eye.z - START.y).normalized()
	var dropped := _row(601, "鱗鎧", START + toward * 0.7, "scale_armor")
	for ending: String in ["pause", "sight", "room", "pickup", "stairs", "rewind"]:
		world.answers = {601: ""}
		world.observations.items = [dropped.duplicate()]
		world.drop(601)
		drive.frame()
		drive.frame()
		if objects.rimmed() != [601] or objects._flashes != {601: objects.FLASH_SECONDS}:
			return "%s: the drop was not lit: %s" % [ending, objects._flashes]
		match ending:
			"pause":
				drive.tap(KEY_SPACE)
				for i in 30:
					drive.frame()
					objects.advance(Driver.DT)
				if not view.port.paused or objects._flashes != {601: objects.FLASH_SECONDS}:
					return "the pause did not hold the drop: %s" % [objects._flashes]
				drive.tap(KEY_SPACE)
				drive.frame()
				objects.advance(objects.FLASH_SECONDS + 0.1)
			"sight":
				world.observations.items[0].visible = false
			"room":
				world.answers[601] = "no_space"
			"pickup":
				drive.tap(KEY_G)
				if world.attempts != [601] or not world.observations.items.is_empty():
					return "the drop was not picked up once"
			"stairs":
				if not view.port.use_stairs():
					return "the stairs were refused"
			"rewind":
				world._tick -= 16
		drive.frame()
		if not objects._flashes.is_empty():
			return "%s did not end the cue" % ending
		if ending == "pickup" and objects.lifting() != 1:
			return "the drop taken did not rise to the player"
		world.answers = {601: ""}
		world.observations.items = [dropped.duplicate()]
		for i in 3:
			drive.frame()
			if objects.rimmed() != []:
				return "%s: lit again: %s" % [ending, objects.rimmed()]
		objects.advance(objects.LIFT_SECONDS)
	return ""


## The session's very first command, an accepted pickup, lifts too.
func _first_lift() -> String:
	var world := Floor.new(_land(), START)
	world.observations.items = [_row(201, "剣", Vector2(8.7, 8.6), "sword")]
	world.answers = {201: ""}
	var drive := Driver.new(self, world)
	drive.view.objects.set_process(false)
	drive.frame()
	drive.tap(KEY_G)
	drive.frame()
	var objects: Node3D = drive.view.objects
	var failure := "" if world.attempts == [201] and objects.lifting() == 1 and objects._markers.is_empty() \
		else "the first accepted pickup did not lift the item"
	await drive.dispose()
	return failure


func _lifts() -> String:
	var world := Floor.new(_land(), START)
	world.observations.items = [
		_row(201, "剣", Vector2(8.7, 8.6), "sword"),
		_row(202, "包み", Vector2(8.3, 8.7), null),
	]
	world.answers = {201: "", 202: ""}
	# A stand-in body, which does not kneel: this is the rise by itself, as every thing rises
	# that the figure is not free to kneel for. kneel_pickup_test.gd has the kneel.
	var drive := Driver.new(self, world, RecordingFigure.new())
	drive.view.objects.set_process(false)
	drive.frame()
	var failure := await _lifts_in(drive, world)
	await drive.dispose()
	return failure


func _lifts_in(drive: Driver, world: Floor) -> String:
	var view := drive.view
	var objects: Node3D = view.objects
	if view.pickup.target != 201:
		return "expected the sword as the pickup target"
	# A refusal moves nothing.
	world.result = "no_space"
	drive.tap(KEY_G)
	drive.frame()
	if world.attempts != [201] or objects.lifting() or not objects._markers.has(201):
		return "a refused pickup lifted the item"
	# Leaving sight, then the sightings, without a pickup is not a pickup.
	world.observations.items[1].visible = false
	drive.frame()
	world.observations.items.pop_back()
	drive.frame()
	if objects.lifting() or objects.get_child_count() != 1:
		return "an item that left the sightings was lifted"
	# An accepted pickup rises toward the player's hand and shrinks, paused with the world.
	world.result = ""
	var from: Transform3D = objects._markers[201].transform
	drive.tap(KEY_G)
	drive.frame()
	if objects.lifting() != 1 or objects._markers.has(201):
		return "an accepted pickup did not lift exactly the item"
	var lift: Node3D = objects.get_child(objects.get_child_count() - 1)
	if lift.get_meta("kind") != "lift" or not lift.find_children("*", "Label3D", true, false).is_empty() or lift.has_node("Body/Ring") \
			or lift.get_node("Body/Model").mesh != ItemLook.mesh("sword", ""):
		return "the rising body is not the bare item"
	var failure := DrawnObjects.check(view)
	if failure != "":
		return failure
	objects.advance(objects.LIFT_SECONDS * 0.5)
	var hand: Vector3 = view.port.player_point() + Vector3.UP * objects.LIFT_HEIGHT
	var half := lift.transform
	if half.origin.distance_to(hand) >= from.origin.distance_to(hand) or half.basis.get_scale().x >= 0.99:
		return "the item did not rise toward the player"
	drive.tap(KEY_SPACE)
	drive.frame()
	objects.advance(objects.LIFT_SECONDS)
	if not view.port.paused or objects.lifting() != 1 or lift.transform != half:
		return "the rise went on while paused"
	drive.tap(KEY_SPACE)
	drive.frame()
	objects.advance(objects.LIFT_SECONDS)
	if objects.lifting() or objects.get_child_count():
		return "the rise did not end"
	# A floor change ends every rise, and a pickup taken in the same frame does not start one.
	world.observations.items = [_row(203, "剣", Vector2(8.7, 8.6), "sword"),
		_row(204, "槍", Vector2(8.4, 8.6), "spear")]
	world.answers = {203: "", 204: ""}
	drive.frame()
	drive.tap(KEY_G)
	drive.frame()
	if objects.lifting() != 1:
		return "second pickup did not lift"
	drive.tap(KEY_G)
	if not view.port.use_stairs():
		return "stairs refused"
	drive.frame()
	if world.attempts != [201, 201, 203, 204] or objects.lifting() or objects.get_child_count():
		return "a floor change left or started a rise"
	return DrawnObjects.check(view)


func _live() -> String:
	var keyed := Keyed.new(GocchaExplore.seeded(WorldPort.SEED, GocchaExplore.DEFAULT_RADIUS_M),
			{"石材": "stone_chunk", "銀の指輪": "silver_ring"})
	var drive := Driver.new(self, keyed)
	drive.frame()
	var failure := await _live_in(drive, keyed)
	await drive.dispose()
	return failure


func _live_in(drive: Driver, keyed: Keyed) -> String:
	var view := drive.view
	var failure := DrawnObjects.check(view)
	if failure != "":
		return failure
	var stone := 0
	for row: Dictionary in view.port.objects.items:
		if row.get("appearance", "") == "stone_chunk":
			stone = row.observed_id
	var marker := view.objects._markers.get(stone) as Node3D
	var model := marker.get_node_or_null("Body/Model") as MeshInstance3D if marker else null
	if model == null or model.mesh != ItemLook.mesh("stone_chunk", ""):
		return "the start's stone is not drawn as its model"
	if not await _still("items_live"):
		return "could not capture the live start"
	# Without a key the same stone is the parcel.
	keyed.strip = true
	drive.frame()
	if view.objects._markers[stone].has_node("Body/Model"):
		return "the stone kept a model without a key"
	failure = DrawnObjects.check(view)
	if failure != "":
		return failure
	if not await _still("items_live_anonymous"):
		return "could not capture the anonymous start"
	return ""


func _still(label: String) -> bool:
	if not OS.get_cmdline_user_args().has("--capture"):
		return true
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image().save_png("/out/%s.png" % label) == OK
