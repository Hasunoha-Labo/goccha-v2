extends SceneTree
## From how far off a thing is noticed follows from its longest side alone (#265), so the side the
## rules take each to have is held to what is drawn. The items' own sizes are item_size_test.gd's.

const Cases := preload("res://explore/tests/case_runner.gd")
const Kit := preload("res://explore/v1_look/kit.gd")
const ChestView := preload("res://explore/chest_view.gd")
const SackView := preload("res://explore/sack_view.gd")
const CartView := preload("res://explore/cart_view.gd")
const SiteMarker := preload("res://explore/site_marker.gd")
const Creature := preload("res://actor/creature_figure.gd")
const Wildlife := preload("res://wildlife/wildlife.gd")
const RigPose := preload("res://actor/rig_pose.gd")
const Exterior := preload("res://exterior/exterior.gd")
const CONTENT := "../content/%s/%s.json"
## The most a side may differ from the drawn one, as a share of it: a metre in twenty.
const TOLERANCE := 0.05

var _sizes: Dictionary = GocchaExplore.noticed_sizes()
var _checked := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await Cases.run(self, [_what_stands_on_the_land, _the_houses_of_the_towns, _what_stands_about, _who_goes_about, _nothing_is_left_out],
			func() -> void: pass, func(count: int) -> String: return "noticed sizes: %d cases, %d sizes" % [count, _checked.size()])


func _agree(title: String, units: float, drawn: AABB) -> String:
	_checked[title] = true
	var longest := drawn.get_longest_axis_size()
	var told := units / GocchaExplore.UNITS_PER_TILE
	if absf(told - longest) > longest * TOLERANCE:
		return "%s is noticed as %.3f m long and drawn %.3f m long" % [title, told, longest]
	return ""


## The bounds of all that is drawn under `node`, in its own frame.
static func _bounds(node: Node3D) -> AABB:
	var found := AABB()
	for part: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		if part.mesh != null:
			var box := RigPose.transform_under(part, node) * part.get_aabb()
			found = box if found.size == Vector3.ZERO else found.merge(box)
	return found


## The longest of its forms: which of them stands in a cell tells nothing.
func _what_stands_on_the_land() -> String:
	for feature: String in ["house", "fence", "stones", "landmark", "entrance", "shaft", "cave_mouth"]:
		var longest := AABB()
		for variant in 4:
			var entry := {"feature": feature, "corners": Vector4i.ZERO, "visible": true, "ground": "grass"}
			var box: AABB = Kit.feature_mesh(entry, variant, 0.3).get_aabb()
			# Nothing of a pit shows from afar.
			box = box.intersection(AABB(Vector3(-50.0, 0.0, -50.0), Vector3.ONE * 100.0))
			if box.get_longest_axis_size() > longest.get_longest_axis_size():
				longest = box
		var wrong := _agree(feature, _sizes[feature], longest)
		if wrong != "":
			return wrong
	return ""


## The houses of the towns as drawn from outside, held against the rules' building size formula.
func _the_houses_of_the_towns() -> String:
	var rows: Array = JSON.parse_string(FileAccess.get_file_as_string("res://explore/tests/houses.json"))
	for i in rows.size():
		var house: Dictionary = rows[i]
		var outside := Exterior.outside(house)
		var box := AABB()
		for body: MeshInstance3D in outside.bodies:
			var part := body.get_aabb()
			box = part if box.size == Vector3.ZERO else box.merge(part)
		outside.free()
		box = box.intersection(AABB(Vector3(-50.0, 0.0, -50.0), Vector3.ONE * 100.0))
		var ground: Array = house.storeys[0].rows
		var wide: int = (ground[0] as String).length()
		var deep: int = ground.size()
		var out := _door_out(ground)
		var has_porch: bool = house.look.get("porch") != null
		var told := GocchaExplore.noticed_building(wide, deep, house.storeys.size(), out, has_porch)
		var wrong := _agree("building_%d_%s" % [i, house.kind], told, box)
		if wrong != "":
			return wrong
	return ""


static func _door_out(ground: Array) -> Vector2i:
	var deep := ground.size()
	var wide := (ground[0] as String).length()
	for y in deep:
		var x := (ground[y] as String).find("d")
		if x < 0:
			continue
		for side: Vector2i in [Vector2i.UP, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN]:
			var next := Vector2i(x, y) + side
			if next.x < 0 or next.y < 0 or next.x >= wide or next.y >= deep or ground[next.y][next.x] == "_":
				return side
	return Vector2i.ZERO


func _what_stands_about() -> String:
	for role: String in SiteMarker.ROLES:
		var marker := SiteMarker.new({"id": 1, "site_role": role, "cell": Vector2i.ZERO}, Vector3.ZERO)
		var wrong := _agree(role, _sizes.get(role, 0), marker.mesh.get_aabb())
		marker.free()
		if wrong != "":
			return wrong
	var views := {"chest": ChestView.new(), "sack": SackView.new(), "cart": CartView.new()}
	var failure := ""
	for title: String in views:
		var view: Node3D = views[title]
		root.add_child(view)
		var box := _bounds(view._make(1))
		# Drawn larger than its model.
		var wrong := _agree(title, _sizes[title], AABB(box.position, box.size * (CartView.SIZE if title == "cart" else 1.0)))
		if wrong != "":
			failure = wrong
		view.free()
	return failure


## A person is drawn as the hero is, whose height the table of human sizes holds to the rig.
func _who_goes_about() -> String:
	var scale: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/human_scale.json"))
	var person := AABB(Vector3.ZERO, Vector3.ONE * scale.reference.standing_height)
	for told: Array in [["person", _sizes.person]] + _bodies("people").map(func(row: Dictionary) -> Array:
			return [row.id, row.body.longest_units]):
		var wrong := _agree(told[0], told[1], person)
		if wrong != "":
			return wrong
	for row in _bodies("enemies"):
		var creature := Creature.new(row.id, 1)
		root.add_child(creature)
		var box := _bounds(creature)
		creature.free()
		var wrong := _agree(row.id, row.body.longest_units, box)
		if wrong != "":
			return wrong
	for row in _bodies("animals"):
		var animal := Wildlife.body(row.id)
		if animal == null:
			return "no wildlife body for %s" % row.id
		root.add_child(animal)
		var box := _bounds(animal)
		animal.free()
		var wrong := _agree(row.id, row.body.longest_units, box)
		if wrong != "":
			return wrong
	return ""


static func _bodies(kind: String) -> Array:
	var path := ProjectSettings.globalize_path("res://").path_join(CONTENT % [kind, kind])
	return JSON.parse_string(FileAccess.get_file_as_string(path)).records


func _nothing_is_left_out() -> String:
	for title: String in _sizes:
		if not _checked.has(title):
			return "nothing drawn was compared for %s" % title
	return "" if _checked.size() > _sizes.size() + 2 else "only %s were compared" % [_checked.keys()]
