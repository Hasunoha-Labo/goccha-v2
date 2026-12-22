extends SceneTree
## What is left of a piece that broke (broken_shape.gd), of every kind of gear there is: part of the
## whole, about its own grip, closed all round, and the same piece on the floor and on the body.

const BrokenShape := preload("res://explore/broken_shape.gd")
const CombatGear := preload("res://actor/combat_gear.gd")
const ItemLook := preload("res://explore/item_look.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
const WornBody := preload("res://actor/worn_body.gd")
const ARMOUR: Array[String] = ["vest", "scale_armor"]


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await Runner.run(self, [_part_of_the_whole, _a_weapon_keeps_its_grip_and_loses_its_end, _closed, _the_body_keeps_all_else],
			func() -> void: pass, func(count: int) -> String: return "broken shape: %d cases" % count)


static func _gear() -> Array:
	return CombatGear.WEAPONS.keys() + ARMOUR


## The model read as cells is the model, and breaking takes a good share of them and adds none.
func _part_of_the_whole() -> String:
	for key: String in _gear():
		var model := ItemLook._load(ItemLook.MODELS[key])
		var whole := BrokenShape.cells(model)
		var filled := _bounds(whole)
		if not filled.position.is_equal_approx(model.get_aabb().position) or not filled.size.is_equal_approx(model.get_aabb().size):
			return "%s fills %s, its cells %s" % [key, model.get_aabb(), filled]
		var left := BrokenShape.left(model)
		if not whole.has_all(left.keys()):
			return "%s grows where it breaks" % key
		var share := float(left.size()) / whole.size()
		if share < 0.25 or share > 0.75:
			return "%.2f of %s is left" % [share, key]
		if ItemLook.mesh(key, "iron", true).get_aabb().size[1] >= ItemLook.mesh(key, "iron").get_aabb().size[1]:
			return "%s stands as high as before" % key
	return ""


func _a_weapon_keeps_its_grip_and_loses_its_end() -> String:
	for key: String in CombatGear.WEAPONS:
		var model := ItemLook._load(ItemLook.MODELS[key])
		var grip: float = CombatGear.WEAPONS[key].grip.y
		var hand := func(cells: Dictionary) -> Array:
			var held := cells.keys().filter(func(cell: Vector3i) -> bool: return cell.y * BrokenShape.CELL <= grip + 0.03)
			held.sort()
			return held
		var whole := BrokenShape.cells(model)
		var left := BrokenShape.left(model)
		if hand.call(left) != hand.call(whole):
			return "%s breaks at the grip" % key
		var ends := {}
		for cell: Vector3i in left:
			var column := Vector2i(cell.x, cell.z)
			ends[column] = maxi(ends.get(column, 0), cell.y)
		var tops := {}
		for column: Vector2i in ends:
			if ends[column] * BrokenShape.CELL > grip + 0.06:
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
	var names: Array = WornBody.data().materials
	var bare := WornBody.cells("")
	for key: String in ARMOUR:
		var whole := WornBody.cells(key)
		var left := WornBody.broken_cells(key)
		var gone := 0
		var shoulders := [0, 0]
		for cell: Vector3i in whole:
			var armour := str(names[whole[cell][0]]).begins_with(key + "/")
			if left.get(cell) == whole[cell]:
				if armour and cell.z >= 11 and (cell.x < -4 or cell.x >= 4):
					shoulders[int(cell.x > 0)] += 1
				continue
			gone += 1
			if not armour or left.get(cell) != bare.get(cell):
				return "%s: %s at %s became %s" % [key, names[whole[cell][0]], cell, left.get(cell)]
		if gone == 0 or left.size() > whole.size():
			return "%s loses %d cells" % [key, gone]
		var floor_shoulders := [0, 0]
		var cells := BrokenShape.left(ItemLook._load(ItemLook.MODELS[key]))
		var top := _bounds(BrokenShape.cells(ItemLook._load(ItemLook.MODELS[key]))).end.y / BrokenShape.CELL
		for cell: Vector3i in cells:
			if cell.y >= top - 4 and (cell.x < -8 or cell.x >= 8):
				floor_shoulders[int(cell.x > 0)] += 1
		for shown: Array in [shoulders, floor_shoulders]:
			if shown[0] != 0 or shown[1] == 0:
				return "%s keeps %s cells of its shoulders on the body, %s on the floor" % [key, shoulders, floor_shoulders]
	return ""


## What `cells` fill, in metres.
static func _bounds(cells: Dictionary) -> AABB:
	var box := AABB(Vector3(cells.keys()[0]), Vector3.ONE)
	for cell: Vector3i in cells:
		box = box.merge(AABB(Vector3(cell), Vector3.ONE))
	return AABB(box.position * BrokenShape.CELL, box.size * BrokenShape.CELL)
