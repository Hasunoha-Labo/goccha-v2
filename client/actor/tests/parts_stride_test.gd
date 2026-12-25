extends "res://actor/tests/parts_test.gd"
## Tails and back pieces beside the legs of a walking figure (#229). parts_test.gd asks how much
## of a part's own surface sinks into the body, in a few samples of a straight pace. It does not
## see a shoe that comes so close behind that it looks stuck in the part, nor an about-face,
## where the legs swing out behind the hips. This moves each tail and back piece on the body and
## measures, on points of the drawn faces of the legs carried into the part's own lattice:
##   gap:  walking, at the game's own pace and running, no point of a shoe has the part closer
##         than GAP_MIN cells straight behind it.
##   turn: when the figure sets off the other way, from standing and from a run at the game's
##         pace, no point of a leg is more than GRAZE inside it.
## A tail is measured as it sways, and once more as it is carried under a back piece (CARRIED_BY).
## Each cell is taken with the binds that carry a fair share of it: exact for a pack, which follows
## one bone, and wide by less than a cell where a tail bends. Skirts are not measured: they are
## cloth, and a tail or a pack lies on them at the waist.
## Controls: a curtain that hangs near the heels must fail both, one further off neither.

const STIFF: Array[String] = ["back", "tail"]
## A back piece every tail goes under.
const CARRIED_BY := "accessory_back_backpack"
## The least share of a cell a bind carries to be measured with it.
const SHARE := 0.3
const LEGS: Array[int] = [SkinContract.REGION_LEG_L, SkinContract.REGION_LEG_R]
## The rows of the boots, which keep their height on the body.
const SHOE_TOP := 2
## Set by eye: at 1.0 the toe vanished into the first horse tail and read as stuck in it, at the
## rabbit's 1.5 it stays whole and passes under the tail. The rabbit is right at the line.
const GAP_MIN := 1.5
const GAP_STEP := 0.25
## Further than this is not told apart.
const GAP_SEEN := 3.0
const GRAZE := 0.1
## Points along a side of a cell's face.
const GRID := 3
const GAME_PACE := 2.4
## [name, metres a second, frames walked before measuring, frames measured, every how many].
const STRIDES := [["walk", 0.6, 60, 48, 3], ["game", GAME_PACE, 48, 24, 2], ["run", 3.0, 48, 24, 2]]
const TURN_FRAMES := 14


func _run() -> void:
	bodies.contract = PartsContract.bound(bodies.contract)
	body_id = CharacterParts.catalog().body
	for control: Array in [["near", 2, true], ["far", 7, false]]:
		var id: String = "control_curtain_%s" % control[0]
		CharacterParts._parts[id] = {"slot": "tail", "swatches": {}, "cells": _curtain(control[1])}
		var found := _stride(id)
		if found.is_empty() == control[2] or (control[2] and found.size() != 2):
			failures.append("%s: %s" % [id, found])
	var only := _asked()
	var moved_here := 0
	for id: String in CharacterParts.rows():
		if CharacterParts.rows()[id].slot in STIFF and (only.is_empty() or id in only):
			moved_here += 1
			for line in _stride(id):
				failures.append("%s: %s" % [id, line])
			if [CARRIED_BY, id] in CharacterParts.catalog().carried:
				for line in _stride(id, CARRIED_BY):
					failures.append("%s under %s: %s" % [id, CARRIED_BY, line])
	if moved_here == 0 and only.is_empty():
		failures.append("the list has no tail and no back piece")
	print("strides: %d tails and back pieces walked, ran and turned" % moved_here)
	if not failures.is_empty():
		push_error("%d stride failures:\n%s" % [failures.size(), "\n".join(failures)])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


## Cloth of the hips' width down to the heels, two cells thick, `off` cells behind the back.
func _curtain(off: int) -> Dictionary:
	var out := {}
	for y in range(3, 3 + off):
		out[Vector3i(0, y, 6)] = ["hair", SkinContract.REGION_TAIL]
	for x in range(-4, 4):
		for z in range(0, 7):
			for y in [2 + off, 3 + off]:
				out[Vector3i(x, y, z)] = ["hair", SkinContract.REGION_TAIL]
	return out


func _stride(id: String, over := "") -> Array[String]:
	var out: Array[String] = []
	var ids := [body_id, id] if over == "" else [body_id, over, id]
	var figure := _figure(CharacterParts.look(ids))
	var legs := _leg_points(figure)
	var part := _by_bind(figure, ids, id)
	var least := GAP_SEEN
	var nearest := "nowhere"
	for pace: Array in STRIDES:
		figure.teleport(Vector3.ZERO, 0.0)
		for i: int in pace[2] + pace[3]:
			_step(figure, pace[1], 1.0)
			if i >= pace[2] and i % int(pace[4]) == 0:
				var gap := _gap(figure, legs, part)
				if gap < least:
					least = gap
					nearest = "%s %d" % [pace[0], i]
	var inside := 0
	for before: float in [0.0, GAME_PACE]:
		figure.teleport(Vector3.ZERO, 0.0)
		for i in 48:
			_step(figure, before, 1.0)
		for i in TURN_FRAMES:
			_step(figure, GAME_PACE, -1.0)
			inside = maxi(inside, _inside(figure, legs, part))
	figure.free()
	print("%s: at least %.2f cells clear behind a shoe (closer than %.0f: %s), %d leg points inside in an about-face" % [id if over == "" else "%s under %s" % [id, over], least, GAP_SEEN, nearest, inside])
	if least < GAP_MIN:
		out.append("gap: %.2f cells behind a shoe at %s, at least %.2f" % [least, nearest, GAP_MIN])
	if inside > 0:
		out.append("turn: %d points of the legs are inside it in an about-face" % inside)
	return out


func _step(figure: Node3D, pace: float, way: float) -> void:
	figure.place(figure.position + Vector3(0, 0, way * pace * DT), 0.0 if way > 0.0 else PI)
	_move(figure)


## Points over the drawn faces of the legs, as [is a shoe's, rest point and skin].
func _leg_points(figure: Node3D) -> Array:
	var base: Dictionary = CharacterParts.part(body_id).cells
	var binds := WornBody.binds(figure.body_mesh().skin, figure.skeleton())
	var out := []
	for cell: Vector3i in base:
		var region: int = base[cell][1]
		if not region in LEGS:
			continue
		for side in SIDES:
			if base.has(cell + side) and base[cell + side][1] == region:
				continue
			var normal := Vector3(side)
			for a in GRID:
				for b in GRID:
					var across := Vector3(side.y, side.z, side.x) * ((a + 0.5) / GRID - 0.5) + Vector3(side.z, side.x, side.y) * ((b + 0.5) / GRID - 0.5)
					var point := Vector3(cell) + Vector3.ONE * 0.5 + normal * 0.5 + across
					out.append([cell.z <= SHOE_TOP, _rest_at(point, cell.z, region, binds)])
	return out


## The drawn cells of the part `id` under each bind that carries SHARE of them: bind -> cells.
func _by_bind(figure: Node3D, ids: Array, id: String) -> Dictionary:
	var out := {}
	var owner := CharacterParts.compose(ids)
	var drawn := WornBody.cells(figure.body().drawn)
	var binds := WornBody.binds(figure.body_mesh().skin, figure.skeleton())
	for cell: Vector3i in drawn:
		if owner[cell][2] != id:
			continue
		var skin: Array = bodies.contract.vertex_skin(Vector3(cell) + Vector3.ONE * 0.5, cell.z, drawn[cell][1], binds)
		for k in 4:
			if skin[1][k] >= SHARE:
				(out.get_or_add(skin[0][k], {}) as Dictionary)[cell] = true
	return out


## The least way straight back from a shoe to the part (_by_bind()), at most GAP_SEEN.
func _gap(figure: Node3D, legs: Array, part: Dictionary) -> float:
	var posed := PosedBody._skinning(figure.body_mesh().skin, figure.skeleton())
	var hips: Basis = posed[WornBody.binds(figure.body_mesh().skin, figure.skeleton()).pelvis].basis
	var least := GAP_SEEN
	for bind: int in part:
		var home: Transform3D = posed[bind].affine_inverse()
		var back := home.basis * hips * Vector3.FORWARD
		back = Vector3(back.x, -back.z, back.y)
		var low := Vector3i.MAX
		var high := Vector3i.MIN
		for cell: Vector3i in part[bind]:
			low = low.min(cell)
			high = high.max(cell + Vector3i.ONE)
		for entry: Array in legs:
			if not entry[0]:
				continue
			var at := _lattice(home * _posed(entry[1], posed))
			if at.x < low.x - GAP_SEEN or at.x > high.x + GAP_SEEN or at.y > high.y or at.y < low.y - GAP_SEEN * 2.0:
				continue
			var reach := 0.0
			while reach < least:
				if part[bind].has(_cell(at + back * reach)):
					least = reach
				reach += GAP_STEP
	return least


func _inside(figure: Node3D, legs: Array, part: Dictionary) -> int:
	var posed := PosedBody._skinning(figure.body_mesh().skin, figure.skeleton())
	var out := 0
	for entry: Array in legs:
		var world := _posed(entry[1], posed)
		for bind: int in part:
			var at := _lattice(posed[bind].affine_inverse() * world)
			var deep: bool = part[bind].has(_cell(at))
			for side in SIDES if deep else []:
				deep = deep and part[bind].has(_cell(at + Vector3(side) * GRAZE))
			if deep:
				out += 1
				break
	return out


## A point of the skeleton's space at rest in lattice units, still on the fitted height.
func _lattice(at: Vector3) -> Vector3:
	var pivot: Array = WornBody.data().pivot
	return Vector3(at.x / PosedBody.VOXEL + float(pivot[0]), -at.z / PosedBody.VOXEL + float(pivot[1]), at.y / PosedBody.VOXEL)


## The cell at a point of _lattice(): the row whose fitted heights hold it.
func _cell(at: Vector3) -> Vector3i:
	var row := floori(at.z)
	while row > 0 and bodies.contract.fitted_height(row, SkinContract.REGION_TAIL) > at.z:
		row -= 1
	return Vector3i(floori(at.x), floori(at.y), row)
