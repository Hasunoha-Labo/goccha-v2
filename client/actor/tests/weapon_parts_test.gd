extends SceneTree
## What strikes of each weapon (weapon_parts.gd) is told and not guessed, so it is held here against the
## model that is shown: an edge is at the rim and thin there, a point comes to an end where it is told, a
## face is broad, and a round head is as wide one way as the other. Each looks out of the weapon.

const BrokenShape := preload("res://explore/broken_shape.gd")
const CombatGear := preload("res://actor/combat_gear.gd")
const ItemLook := preload("res://explore/item_look.gd")
const Parts := preload("res://actor/weapon_parts.gd")
## An outline and the cells it is drawn in differ by up to so much [m].
const OFF := 2.0 / 128.0
## A point is no wider than this two cells before its end [m].
const POINTED := 6.0 / 128.0
## An edge is no thicker than this part of how wide the weapon is there, and a face no thinner than that part
## of its own length.
const THIN := 0.5
const BROAD := 0.25

var _failures: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var weapons := CombatGear.weapon_keys()
	for key: String in weapons:
		if not key in Parts.keys():
			_failures.append("%s does not tell what of it strikes: see the head of tools/art/weapons.py" % key)
			continue
		_agrees(key, ItemLook.mesh(key, ""), ItemLook.cell(key), Parts.of(key, ItemLook.mesh(key, "")))
		_grip_on_haft(key, ItemLook.mesh(key, ""), Parts.thing(key), Parts.of(key, ItemLook.mesh(key, "")))
		_keeps_what_is_left(key)
	for key: String in Parts.keys():
		if not key in weapons:
			var scene: Node = (load("res://assets/v2/props/%s.glb" % key) as PackedScene).instantiate()
			var mesh: Mesh = (scene.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D).mesh
			var wide := _cell_of(mesh)
			var raw := Parts.raw_parts(key)
			if not raw.is_empty():
				_agrees(key, mesh, wide, Parts.of(key, mesh))
			_grip_on_haft(key, mesh, Parts.thing(key), raw)
			scene.free()
	_finds_a_wrong_entry()
	if not _failures.is_empty():
		push_error("\n".join(_failures))
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _agrees(key: String, mesh: Mesh, wide: float, parts: Array[Parts.Part]) -> void:
	for wrong in _wrong(mesh, wide, parts):
		_failures.append("%s: %s" % [key, wrong])


func _grip_on_haft(key: String, mesh: Mesh, item: RefCounted, parts: Array[Parts.Part]) -> void:
	var box := mesh.get_aabb()
	var at: Vector3 = item.grip
	if at.y <= box.position.y or at.y >= box.end.y:
		_failures.append("%s: grip %s is outside %s" % [key, at, box])
	if item.is_two_handed():
		var other: Vector3 = item.other_grip
		if other.y <= box.position.y or other.y >= at.y:
			_failures.append("%s: other_grip %s is not below grip %s inside %s" % [key, other, at, box])
	for part in parts:
		if at.y >= minf(part.start.y, part.stop.y):
			_failures.append("%s: grip %.3f is past %s at %.3f" % [key, at.y, part.kind, minf(part.start.y, part.stop.y)])


## Fine v2 props are drawn at 1/128 m (Parts.CELL), coarse ones at 1/32 m (ItemLook.PITCH).
static func _cell_of(mesh: Mesh) -> float:
	for surface in mesh.get_surface_count():
		var points: PackedVector3Array = mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
		for p in points:
			for c: float in [p.x, p.y, p.z]:
				var rem := absf(c / ItemLook.PITCH - roundf(c / ItemLook.PITCH))
				if rem > 0.12 and rem < 0.88:
					return Parts.CELL
	return ItemLook.PITCH


## A broken weapon has only what was below its break, and always something to strike with.
func _keeps_what_is_left(key: String) -> void:
	var left := ItemLook.mesh(key, "", true)
	var top := left.get_aabb().end.y
	var parts := Parts.of(key, left)
	if parts.is_empty():
		_failures.append("broken %s has nothing to strike with" % key)
	for part in parts:
		if maxf(part.start.y, part.stop.y) > top + OFF:
			_failures.append("broken %s still strikes with what is gone: %s at %.2f, it ends at %.2f" % [key, part.kind, part.stop.y, top])


## The same check has to tell what is told wrong: looking the other way, of another kind, or elsewhere.
func _finds_a_wrong_entry() -> void:
	var mesh := ItemLook.mesh("hatchet", "")
	var wide := ItemLook.cell("hatchet")
	var own: Parts.Part = Parts.of("hatchet", mesh)[0]
	var wrong := {
		"an edge that looks inwards": Parts.made(own.kind, own.start, own.stop, -own.looks),
		"an edge told as a face": Parts.made("face", own.start, own.stop, own.looks),
		"an edge that is not there": Parts.made(own.kind, own.start - Vector3(0.0, 0.2, 0.0), own.stop - Vector3(0.0, 0.2, 0.0), own.looks),
		"an edge told as round": Parts.made("face", own.start, own.stop, Vector3.ZERO),
		"a point on its edge": Parts.made("point", own.middle(), own.middle(), own.looks),
	}
	for what: String in wrong:
		if _wrong(mesh, wide, [wrong[what]] as Array[Parts.Part]).is_empty():
			_failures.append("control: %s was not found" % what)


func _wrong(mesh: Mesh, wide: float, parts: Array[Parts.Part]) -> Array[String]:
	var cells: Array[Vector3] = []
	for cell: Vector3i in BrokenShape.cells(mesh, wide):
		cells.append((Vector3(cell) + Vector3.ONE * 0.5) * wide)
	var out: Array[String] = []
	for part in parts:
		var said := "%s at %s" % [part.kind, part.middle().snappedf(0.001)]
		if part.looks == Vector3.ZERO:
			var row := _between(cells, part.start.y, part.stop.y)
			var sizes := Vector2(_reach(row, Vector3.RIGHT) + _reach(row, Vector3.LEFT), _reach(row, Vector3.BACK) + _reach(row, Vector3.FORWARD))
			if absf(sizes.x - sizes.y) > OFF:
				out.append("%s is not round: %s" % [said, sizes])
			continue
		for end: Vector3 in [part.start, part.stop]:
			# Along the edge, or beside the point.
			var across := Vector3(part.looks.y, part.looks.x, 0.0).abs()
			var near: Array[Vector3] = []
			near.assign(cells.filter(func(at: Vector3) -> bool: return absf((at - end).dot(across)) < maxf(OFF, wide)))
			var ends := _reach(near, part.looks) + wide * 0.5 - end.dot(part.looks)
			if near.is_empty() or absf(ends) > maxf(OFF, wide):
				out.append("%s: the model ends %.3f m from there" % [said, ends])
		if part.kind == "point":
			var tip: Array[Vector3] = []
			var end := _reach(cells, part.looks)
			tip.assign(cells.filter(func(at: Vector3) -> bool: return at.dot(part.looks) > end - maxf(OFF, wide * 0.5)))
			var across := Vector3(part.looks.y, part.looks.x, 0.0).abs()
			var size := _reach(tip, across) + _reach(tip, -across) + wide
			if size > maxf(POINTED, 2.0 * wide) or absf(end + wide * 0.5 - part.stop.dot(part.looks)) > maxf(OFF, wide):
				out.append("%s is no point: %.3f m wide" % [said, size])
			continue
		var row := _between(cells, minf(part.start.y, part.stop.y), maxf(part.start.y, part.stop.y))
		var thick := 0.0
		var reaches := 0.0
		for height: float in _heights(row):
			var level: Array[Vector3] = []
			level.assign(row.filter(func(at: Vector3) -> bool: return is_equal_approx(at.y, height)))
			var rim := _reach(level, part.looks)
			var there: Array[Vector3] = []
			there.assign(level.filter(func(at: Vector3) -> bool: return at.dot(part.looks) > rim - wide * 0.5))
			thick = maxf(thick, _reach(there, Vector3.BACK) + _reach(there, Vector3.FORWARD) + wide)
			reaches = maxf(reaches, rim + _reach(level, -part.looks) + wide)
		if part.kind == "edge" and thick > reaches * THIN + 0.0001:
			out.append("%s is no edge: %.3f m thick on %.3f m" % [said, thick, reaches])
		if part.kind == "face" and thick < part.start.distance_to(part.stop) * BROAD:
			out.append("%s is no face: %.3f m thick" % [said, thick])
	return out


func _between(cells: Array[Vector3], low: float, high: float) -> Array[Vector3]:
	return cells.filter(func(at: Vector3) -> bool: return at.y > low and at.y < high)


func _heights(cells: Array[Vector3]) -> Array:
	var out := {}
	for at in cells:
		out[at.y] = true
	return out.keys()


func _reach(cells: Array[Vector3], way: Vector3) -> float:
	var out := -INF
	for at in cells:
		out = maxf(out, at.dot(way))
	return out
