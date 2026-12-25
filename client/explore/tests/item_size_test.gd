extends SceneTree
## The size the rules give every item, from which its cells in the bag follow (#120), is the size of
## its model beside a person, whole and broken, as the bag lays it.

const HumanScale := preload("res://explore/human_scale.gd")
const ItemLook := preload("res://explore/item_look.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
const Tray := preload("res://explore/inventory/bag_tray_3d.gd")
const WorldPort := preload("res://explore/world_port.gd")
const SIDES: Array[String] = ["width_units", "height_units", "thickness_units"]
## Halves are rounded either way.
const TOLERANCE := 0.51
## Half a pixel, in cells.
const SLACK := 0.01

var items: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(WorldPort.content_root.path_join("content/items/items.json")))


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await Runner.run(self, [_sizes, _cell, _edges], func() -> void: pass,
			func(count: int) -> String: return "item size: %d cases, %d items" % [count, items.records.size()])


func _sizes() -> String:
	var wrong := PackedStringArray()
	for item: Dictionary in items.records:
		var whole := ItemLook.mesh(item.id, "")
		if whole == null or not HumanScale.has(item.id):
			return "%s has no model of a known size" % item.id
		_compare(item.id, whole, item.size, wrong)
		var kind: Dictionary = item.kind.values()[0]
		if kind.has("broken_size"):
			_compare(item.id + " broken", ItemLook.mesh(item.id, "", true), kind.broken_size, wrong)
	return "\n".join(wrong)


func _compare(what: String, mesh: Mesh, size: Dictionary, wrong: PackedStringArray) -> void:
	var key := what.get_slice(" ", 0)
	var lies := Tray._oriented(mesh, 0).size
	lies *= HumanScale.physical(key) / HumanScale.target(key) * GocchaExplore.UNITS_PER_TILE
	for axis in 3:
		if absf(lies[axis] - size[SIDES[axis]]) > TOLERANCE:
			wrong.append("%s is %s as modelled, %s by the rules" % [what, lies, SIDES.map(func(side: String) -> int: return size[side])])
			return


## The bag draws an item as large as the cells it takes.
func _cell() -> String:
	var side: float = items.bag_cell.side_units / GocchaExplore.UNITS_PER_TILE
	return "" if is_equal_approx(Tray.CELLS_PER_UNIT * side, 1.0) else "a cell of %s is drawn as %s" % [side, 1.0 / Tray.CELLS_PER_UNIT]


## Wherever a piece lies in a bag or in the window of a body, a chest, a sack or the ground, it is
## seen inside the frame of its own cells, in the middle of them and always as large.
func _edges() -> String:
	var tray := Tray.new()
	tray.setup(ItemLook.mesh, false)
	root.add_child(tray)
	var wrong := ""
	for columns in range(1, 9):
		for lines in range(1, 9):
			for item: Dictionary in items.records:
				for broken: bool in [false, true]:
					var kind: Dictionary = item.kind.values()[0]
					if not broken or kind.has("broken_size"):
						var cells := _cells(kind.broken_size if broken else item.size)
						for size: Vector2i in [cells, Vector2i(cells.y, cells.x)]:
							var last := Vector2i(columns, lines) - size
							var drawn := {}
							for pos: Vector2i in [Vector2i.ZERO, last / 2, last] if last == last.max(Vector2i.ZERO) else []:
								tray.sync_entries(columns, lines, [{"primary_id": 1, "appearance": item.id, "material": "", "broken": broken,
										"pos": pos, "size": size, "shape": Tray.rect_shape(size), "dimmed": false, "selected": false}] as Array[Dictionary])
								drawn["%.3f" % tray._mesh_nodes[0].transform.basis.get_scale().x] = pos
								var seen := _seen(tray)
								var off := seen.get_center() - (Vector2(pos) + Vector2(size) * 0.5)
								var room := Rect2(pos, size).grow(SLACK - Tray.INSET)
								if not room.encloses(seen) or maxf(absf(off.x), absf(off.y)) > SLACK:
									wrong = "%s%s in %s of %s by %s is seen in %s, %s off the middle" % [
											item.id, " broken" if broken else "", room, columns, lines, seen, off]
							if drawn.size() > 1:
								wrong = "%s changes its size with its place: %s" % [item.id, drawn]
	tray.queue_free()
	return wrong


func _cells(size: Dictionary) -> Vector2i:
	var side := func(units: float) -> int:
		return maxi(1, ceili((units - items.bag_cell.overhang_units) / items.bag_cell.side_units))
	return Vector2i(side.call(size.width_units), side.call(size.height_units))


## The cells of the tray that the model covers, as drawn.
func _seen(tray: Tray) -> Rect2:
	var node: MeshInstance3D = tray._mesh_nodes[0]
	var place: Transform3D = node.get_parent().transform * node.transform
	var camera: Vector3 = tray._camera.position
	var low := Vector2.INF
	var high := -Vector2.INF
	for surface in node.mesh.get_surface_count():
		for vertex: Vector3 in node.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]:
			var at := place * vertex
			# Where the line from the eye through it meets the floor of the tray.
			var flat := camera + (at - camera) * camera.z / (camera.z - at.z)
			low = low.min(Vector2(flat.x, -flat.y))
			high = high.max(Vector2(flat.x, -flat.y))
	return Rect2(low, high - low)
