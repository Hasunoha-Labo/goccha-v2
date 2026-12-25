extends Node3D
## The things that stay which the character has found on this floor: furniture, bones, shelves in a
## wall. Each is a piece of res://furniture, drawn from the first moment any of its cells was seen and
## for good. Alike ones near each other are drawn together. What stands in place of a wall is handed
## to the cave's walls, which draw it as they draw themselves.

## Its list is read when the first thing is found and not before.
const FURNITURE := "res://furniture/furniture.gd"
const Cave := preload("res://explore/cave/cave.gd")
## Cells along the side of what is drawn together.
const PATCH := 8


## A level place on a thing where something can lie.
class Top:
	extends RefCounted
	var height: float
	## The turn of the thing under it.
	var turn: Basis
	## Its outline on the ground.
	var outline: Rect2


var cave: Cave
var step_metres := 0.3
var _last := 0
## [piece, transform] by patch.
var _patches: Dictionary[Vector2i, Array] = {}
## The tops over each cell.
var _tops: Dictionary[Vector2i, Array] = {}
## Those that open and stand in place of a wall, as [piece, turn, how it is drawn], by the wall.
var _opening: Dictionary[Vector2i, Array] = {}


## Takes what was found since it was last asked. Call it before the land seen with it is drawn: the
## walls have to know what stands in place of one. Returns the cells of those walls.
func find(port: RefCounted) -> Dictionary[Vector2i, bool]:
	var walls: Dictionary[Vector2i, bool] = {}
	var stale: Dictionary[Vector2i, bool] = {}
	for thing: Dictionary in port.things_after(_last):
		_last = maxi(_last, thing.observed_id)
		var turn := Basis(Vector3.UP, atan2(thing.facing.x, thing.facing.y))
		var row: Dictionary = load(FURNITURE).row(thing.piece)
		var mount: String = row.mount
		if mount == "recess" and cave != null:
			var behind: Vector2i = thing.cell - thing.facing
			cave.furnish(behind, thing.piece, turn)
			if row.lid != null:
				_opening[behind] = [thing.piece, turn, thing.piece]
			walls[behind] = true
			continue
		var at := Vector3(thing.cell.x + 0.5, 0.0, thing.cell.y + 0.5)
		if mount in ["wall", "recess"]:
			at -= turn * Vector3(0.0, 0.0, 0.5)
		at.y = _height(port, thing.cell)
		# What stands on another is found after it, for it is put down after it.
		var under: Top = top(at) if mount == "top" else null
		if under != null:
			at.y = under.height
		_lay_tops(row.tops, Transform3D(turn, at))
		var key := Vector2i((Vector2(thing.cell) / PATCH).floor())
		_patches.get_or_add(key, []).append([thing.piece, Transform3D(turn, at)])
		stale[key] = true
	for key in stale:
		_build(key)
	return walls


## The piece in place of the wall `behind` whose lid came loose, or "" where none that opens is
## known. It is drawn from now on without that lid, or with it still hanging there.
func loosen(behind: Vector2i, opened: bool) -> String:
	if not _opening.has(behind):
		return ""
	var own := _opening[behind]
	var piece: String = own[0]
	own[2] = load(FURNITURE).row(piece).lid.open if opened else piece + Cave.SetIn.AJAR
	cave.furnish(behind, own[2], own[1])
	return piece


## How that piece is drawn now, or "".
func drawn_in(behind: Vector2i) -> String:
	return _opening[behind][2] if _opening.has(behind) else ""


## The highest top found over `point`, or null where only the ground is under it.
func top(point: Vector3) -> Top:
	var flat := Vector2(point.x, point.z)
	var highest: Top = null
	for one: Top in _tops.get(Vector2i(flat.floor()), []):
		if one.outline.has_point(flat) and (highest == null or one.height > highest.height):
			highest = one
	return highest


func _lay_tops(rows: Array, place: Transform3D) -> void:
	for row: Dictionary in rows:
		var one := Top.new()
		one.height = place.origin.y + row.height
		one.turn = place.basis
		var a := place * Vector3(row.rect[0], 0.0, row.rect[1])
		var b := place * Vector3(row.rect[2], 0.0, row.rect[3])
		one.outline = Rect2(a.x, a.z, b.x - a.x, b.z - a.z).abs()
		var last := Vector2i(one.outline.end.floor())
		for x in range(floori(one.outline.position.x), last.x + 1):
			for y in range(floori(one.outline.position.y), last.y + 1):
				_tops.get_or_add(Vector2i(x, y), []).append(one)


## The ground in the middle of the thing's own cell, which is seen or lies beside what is.
func _height(port: RefCounted, cell: Vector2i) -> float:
	var land: Dictionary = port.land_at(cell)
	if land.is_empty():
		return 0.0
	return (land.corners.x + land.corners.w) * 0.5 * step_metres


func _build(key: Vector2i) -> void:
	var furniture: GDScript = load(FURNITURE)
	var title := "Patch_%d_%d" % [key.x, key.y]
	if has_node(title):
		get_node(title).free()
	var patch := Node3D.new()
	patch.name = title
	# By piece, where each lies and how dark it is.
	var lying: Dictionary[String, Array] = {}
	for thing: Array in _patches[key]:
		lying.get_or_add(thing[0], []).append([thing[1], 1.0])
		for one: RefCounted in furniture.loose(thing[0]):
			lying.get_or_add(one.id, []).append([thing[1] * one.place, one.shade])
		var lamp: OmniLight3D = furniture.light(thing[0])
		if lamp != null:
			lamp.position = thing[1] * lamp.position
			patch.add_child(lamp)
	for piece in lying:
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.use_colors = true
		batch.mesh = furniture.mesh(piece) if cave == null else cave.placed(piece)
		batch.instance_count = lying[piece].size()
		for i: int in lying[piece].size():
			batch.set_instance_transform(i, lying[piece][i][0])
			var shade: float = lying[piece][i][1]
			batch.set_instance_color(i, Color(shade, shade, shade))
		var node := MultiMeshInstance3D.new()
		node.name = piece
		node.multimesh = batch
		patch.add_child(node)
	add_child(patch)
