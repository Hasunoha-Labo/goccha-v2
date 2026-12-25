extends SceneTree
## Whoever wears something that hangs (parts_hang.gd) is felled and comes to rest on the ground
## with it, not with it in the ground (#229).
##
## The rule is of the shape that falls (fall_shape.gd): all that a bone carries counts, on whichever
## bind it was put, as it is at rest and not as it swings when it is measured. That is read off the
## shape of every figure here: every tail and every pair of ears, without a back piece and with one.
##
## A fall is dear to work out, so those are a seeded sample. Every figure is struck from the front, as
## the people of the towns always are (person_view.gd), on level ground and the slopes in turn; each
## other direction is taken once. All of it was measured once, for #410.

const Figure := preload("res://actor/protagonist_figure.gd")
const CharacterParts := preload("res://actor/character_parts.gd")
const FallShape := preload("res://actor/fall_shape.gd")
const Blow := preload("res://actor/fall_blow.gd")
const Ground := preload("res://actor/fall_ground.gd")
const Fall := preload("res://actor/fall_body.gd")
const Probe := preload("res://actor/tests/body_probe.gd")

## No drawn point lies deeper [m]. A body without a tail lies up to 0.0112 deep, and what hangs is
## held to the same.
const SUNK := 0.012
## A point may be this far out of its box, for rounding [m].
const LOOSE := 0.0001
const GIRTH := 0.15
const CHEST := 0.95
const SIDES := 8
## Metres the ground rises in one, east and south: none, or a step of the land.
const RISES: Array[Vector2] = [Vector2.ZERO, Vector2(0.3, 0.0), Vector2(0.0, 0.3), Vector2(-0.3, 0.0), Vector2(0.0, -0.3)]
## The sway is exact at any step (parts_sway_test.gd), so a few long ones reach its rest.
const STEP := 0.1
const SECONDS := 4.0
## Further than parts_sway.gd takes for a move, so that one fall leaves nothing to the next.
const APART := 5.0

var failures: Array[String] = []
var _dice := RandomNumberGenerator.new()
var _figure: Node3D
var _deepest := 0.0
var _falls := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_dice.seed = 229
	_figure = Figure.new()
	_figure.auto_advance = false
	root.add_child(_figure)
	_figure.body().sway.auto_advance = false
	var figures := _figures()
	# The bare body, first of them, goes down on its face, where a body lies deepest.
	var sides := range(1, SIDES).filter(func(side: int) -> bool: return side != SIDES / 2)
	_shuffle(sides)
	sides.append(SIDES / 2)
	for n in figures.size():
		_figure.body().show_character(CharacterParts.look(figures[n]))
		_shape_holds(figures[n])
		_falls_onto(figures[n], 0, RISES[n % RISES.size()])
		if n % 4 == 0:
			_falls_onto(figures[n], sides.pop_back(), RISES[_dice.randi() % RISES.size()] if n > 0 else Vector2.ZERO)
	if not sides.is_empty():
		failures.append("never struck from sides %s" % [sides])
	_figure.free()
	print("fallen: %d figures, %d falls; at most %.4f m in the ground" % [figures.size(), _falls, -_deepest])
	if not failures.is_empty():
		push_error("%d failures:\n%s" % [failures.size(), "\n".join(failures.slice(0, 20))])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _figures() -> Array:
	var body: String = CharacterParts.catalog().body
	var of := {"tail": [], "ears": [], "back": [], "hair": []}
	for id: String in CharacterParts.rows():
		var row: Dictionary = CharacterParts.rows()[id]
		if of.has(row.slot) and not row.has("held"):
			of[row.slot].append(id)
		elif CharacterParts.part(id).has("hang"):
			failures.append("%s hangs and is not felled here" % id)
	for slot: String in ["ears", "back", "hair"]:
		_shuffle(of[slot])
	var out := [[body]]
	for n in maxi(of.tail.size(), of.ears.size()):
		out.append([body, of.tail[n % of.tail.size()], of.ears[n % of.ears.size()]])
	for n in of.tail.size():
		var ids := [body, of.tail[n], of.back[n % of.back.size()], of.ears[(n + 3) % of.ears.size()], of.hair[n % of.hair.size()]]
		if CharacterParts.refused(ids) != "":
			ids.pop_back()
		if CharacterParts.refused(ids) != "":
			failures.append("%s: %s" % [ids.slice(1), CharacterParts.refused(ids)])
		else:
			out.append(ids)
	return out


func _shuffle(all: Array) -> void:
	for i in range(all.size() - 1, 0, -1):
		var other := _dice.randi_range(0, i)
		var kept: Variant = all[i]
		all[i] = all[other]
		all[other] = kept


## The box of a bone holds every point that any of its binds moves, and is the same in mid-swing.
func _shape_holds(ids: Array) -> void:
	var sway: Node = _figure.body().sway
	# Just dressed and limp, it hangs as it is drawn.
	sway.limp = true
	sway.advance(STEP)
	sway.limp = false
	var bones: Skeleton3D = _figure.skeleton()
	var carrying := FallShape.carrying_bones(bones)
	var hulls := _hulls()
	var out := {}
	for drawn: MeshInstance3D in FallShape._skinned_meshes(bones):
		var of := PackedInt32Array()
		for bind in drawn.skin.get_bind_count():
			var bone := drawn.skin.get_bind_bone(bind)
			of.append(bone if bone >= 0 else bones.find_bone(drawn.skin.get_bind_name(bind)))
		for surface in drawn.mesh.get_surface_count():
			var arrays := drawn.mesh.surface_get_arrays(surface)
			var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var binds: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
			var per := binds.size() / points.size()
			for i in binds.size():
				if weights[i] > 0.0 and of[binds[i]] in carrying and not _holds(hulls[of[binds[i]]], drawn.skin.get_bind_pose(binds[i]) * points[i / per]):
					out[bones.get_bone_name(of[binds[i]])] = out.get(bones.get_bone_name(of[binds[i]]), 0) + 1
	if not out.is_empty():
		failures.append("%s: points outside the boxes of their bones: %s" % [ids.slice(1), out])
	for i in 3:
		_figure.body().position += Vector3(0.2, 0.1, 0.3)
		sway.advance(STEP)
	_figure.body().position = Vector3.ZERO
	if _hulls() != hulls:
		failures.append("%s: falls as another shape in mid-swing" % [ids.slice(1)])


static func _holds(hull: PackedVector3Array, at: Vector3) -> bool:
	if hull.is_empty():
		return false
	for corner in [1, 2, 4]:
		var edge := hull[corner] - hull[0]
		var along := (at - hull[0]).dot(edge.normalized())
		if along < -LOOSE or along > edge.length() + LOOSE:
			return false
	return true


func _hulls() -> Dictionary:
	FallShape._cache.clear()
	var out := {}
	for part in FallShape.measure(_figure.skeleton()).parts:
		out[part.bone] = part.hull
	return out


func _stand_at(spot: Vector3) -> void:
	_figure.present_combat({"phase": "idle", "heading": 0.0}, 0.0, true)
	_figure.teleport(spot, 0.0)
	_figure.advance(STEP)
	_figure.body().sway.advance(STEP)


func _falls_onto(ids: Array, side: int, rise: Vector2) -> void:
	var height := func(x: float, z: float) -> float: return x * rise.x + z * rise.y
	var at := Vector2(0.5 + APART * (_falls + 1), 0.5)
	_stand_at(Vector3(at.x, height.call(at.x, at.y), at.y))
	var land := func(cell: Vector2i) -> Dictionary:
		return {"corners": Vector4(height.call(cell.x, cell.y), height.call(cell.x + 1, cell.y), height.call(cell.x, cell.y + 1), height.call(cell.x + 1, cell.y + 1)),
			"solid": false, "boxes": [] as Array[AABB]}
	var run: RefCounted = _figure.fall_by(Blow.unseen(0.0, GIRTH, CHEST).turned(side * TAU / SIDES), Ground.new(_figure.position, land), 0.0)
	for i in roundi(SECONDS / STEP):
		_figure.present_combat({"phase": "fallen", "heading": 0.0}, 1.0, false, {"run": run, "seconds": minf(i * STEP, Fall.END)})
		_figure.body().sway.advance(STEP)
	run.stop()
	var deep := INF
	for point in Probe.points(_figure.skeleton()):
		deep = minf(deep, point.y - height.call(point.x, point.z))
	_falls += 1
	_deepest = minf(_deepest, deep)
	if deep < -SUNK:
		failures.append("%s struck from side %d, on a rise of %s: %.4f m" % [ids.slice(1), side, rise, -deep])
