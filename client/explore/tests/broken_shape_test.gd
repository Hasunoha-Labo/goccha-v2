extends SceneTree
## What is left of a piece that broke (broken_shape.gd), of every kind of gear there is: part of the
## whole, about its own grip, closed all round, and the same piece on the floor and on the body.

const BrokenShape := preload("res://explore/broken_shape.gd")
const CombatGear := preload("res://actor/combat_gear.gd")
const ItemLook := preload("res://explore/item_look.gd")
const Parts := preload("res://actor/weapon_parts.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
const WornBody := preload("res://actor/worn_body.gd")
const WornPiece := preload("res://actor/worn_piece.gd")
const SEAM := 0.0004
const ARMOUR: Array[String] = ["vest", "scale_armor"]


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await Runner.run(self, [_part_of_the_whole, _a_weapon_keeps_its_grip_and_loses_its_end, _closed, _the_body_keeps_all_else],
			func() -> void: pass, func(count: int) -> String: return "broken shape: %d cases" % count)


static func _gear() -> Array:
	return Array(CombatGear.weapon_keys()) + ARMOUR


## The model read as cells is the model, and breaking takes a good share of them and adds none.
func _part_of_the_whole() -> String:
	for key: String in _gear():
		var model := ItemLook._load(ItemLook.MODELS[key])
		var wide := ItemLook.cell(key)
		var whole := BrokenShape.cells(model, wide)
		var filled := _bounds(whole, wide)
		var box := model.get_aabb()
		# The faces of a model reach a third of a millimetre over each other's edges.
		var over := (filled.position - box.position).abs().max((filled.end - box.end).abs())
		if over[over.max_axis_index()] > SEAM:
			return "%s fills %s, its cells %s" % [key, model.get_aabb(), filled]
		var left := BrokenShape.left(model, wide)
		if not whole.has_all(left.keys()):
			return "%s grows where it breaks" % key
		var share := float(left.size()) / whole.size()
		# The head of a battle axe is most of it, and goes whole: 0.18 is left.
		if share < 0.15 or share > 0.75:
			return "%.2f of %s is left" % [share, key]
		if ItemLook.mesh(key, "iron", true).get_aabb().size[1] >= ItemLook.mesh(key, "iron").get_aabb().size[1]:
			return "%s stands as high as before" % key
	return ""


func _a_weapon_keeps_its_grip_and_loses_its_end() -> String:
	for key: String in CombatGear.weapon_keys():
		var model := ItemLook._load(ItemLook.MODELS[key])
		var wide := ItemLook.cell(key)
		var grip: float = Parts.grip(key).y
		var hand := func(cells: Dictionary) -> Array:
			var held := cells.keys().filter(func(cell: Vector3i) -> bool: return cell.y * wide <= grip + 0.03)
			held.sort()
			return held
		var whole := BrokenShape.cells(model, wide)
		var left := BrokenShape.left(model, wide)
		if hand.call(left) != hand.call(whole):
			return "%s breaks at the grip" % key
		var ends := {}
		for cell: Vector3i in left:
			var column := Vector2i(cell.x, cell.z)
			ends[column] = maxi(ends.get(column, 0), cell.y)
		var tops := {}
		for column: Vector2i in ends:
			if ends[column] * wide > grip + 0.06:
				tops[ends[column]] = true
		if tops.size() < 2:
			return "%s is cut straight" % key
	return ""


## Every face has one across from it: the areas add up to nothing.
func _closed() -> String:
	for key: String in _gear():
		var left := ItemLook.mesh(key, "iron", true)
		var sum := Vector3.ZERO
		var faces := left.get_faces()
		for i in range(0, faces.size(), 3):
			sum += (faces[i + 1] - faces[i]).cross(faces[i + 2] - faces[i])
		if faces.is_empty() or not sum.is_zero_approx():
			return "%s is open by %s" % [key, sum]
	return ""


## Only armour goes from the body, the clothes come back where it stood in their place, and the same
## shoulder is bare as on the floor.
func _the_body_keeps_all_else() -> String:
	var bare := WornBody.cells("")
	for key: String in ARMOUR:
		var piece := WornPiece.of(key)
		var whole := WornBody.under("", [[key, false]])
		var left := WornBody.under("", [[key, true]])
		var shoulders := [0, 0]
		for cell in piece.broken.fills:
			if not piece.whole.fills.has(cell):
				return "%s grows at %s where it breaks" % [key, cell]
			if cell.z >= 11 and (cell.x < -4 or cell.x >= 4):
				shoulders[int(cell.x > 0)] += 1
		if piece.broken.fills.size() == piece.whole.fills.size():
			return "%s loses nothing" % key
		for cell: Vector3i in whole:
			if left.get(cell) != whole[cell]:
				return "%s: %s at %s became %s" % [key, whole[cell], cell, left.get(cell)]
		for cell: Vector3i in left:
			if not whole.has(cell) and (left[cell] != bare.get(cell) or not piece.whole.fills.has(cell)):
				return "%s: %s stands at %s where it broke" % [key, left[cell], cell]
		var floor_shoulders := [0, 0]
		var wide := ItemLook.cell(key)
		var cells := BrokenShape.left(ItemLook._load(ItemLook.MODELS[key]), wide)
		var top := _bounds(BrokenShape.cells(ItemLook._load(ItemLook.MODELS[key]), wide), wide).end.y / wide
		for cell: Vector3i in cells:
			if cell.y >= top - 4 and (cell.x < -8 or cell.x >= 8):
				floor_shoulders[int(cell.x > 0)] += 1
		for shown: Array in [shoulders, floor_shoulders]:
			if shown[0] != 0 or shown[1] == 0:
				return "%s keeps %s cells of its shoulders on the body, %s on the floor" % [key, shoulders, floor_shoulders]
	return ""


## What `cells` fill, in metres.
static func _bounds(cells: Dictionary, wide: float) -> AABB:
	var box := AABB(Vector3(cells.keys()[0]), Vector3.ONE)
	for cell: Vector3i in cells:
		box = box.merge(AABB(Vector3(cell), Vector3.ONE))
	return AABB(box.position * wide, box.size * wide)
