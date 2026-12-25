extends SceneTree
## No part of a body on many legs goes through another, whatever it is at, but for a leg that brushes what is
## beside it for a frame as the body starts or turns. Parts that hang from each other, and those that touch as the
## body stands, are not looked at. The drawn parts are rigid, so each is measured once, in its own frame.

const Body := preload("res://actor/tests/many_legs_body.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const Shares := preload("res://actor/tests/shares.gd")
## How finely a part's inside is told, and the points on its surface lie [m].
const CELL := 1.0 / 128.0
const APART := 0.02
## How far a part may go into another before it shows, and how near its hip a leg is not looked at, where those
## beside each other leave the body [m, of the leg].
const DEEP := 0.012
const ROOT := 0.25
## In what share of the frames anything may brush, and for how many of those looked at on end: no longer than a leg
## takes to swing by.
const BRUSHES := 0.02
const ON_END := 4
## Over how many walks a body is looked at, each at a pace, a way and a turn of its own, from a stand into another
## and into a blow, a hit or notice, and the last of them into its fall.
const WALKS := 20
const EVERY := 2
## Over how many turns by the world at each of these rates [rad/s, rad/s²], and the same two limits for them: the
## feet of one side stand 18 to 30 degrees apart about the body, and at the quicker ones it turns by more than what
## a leg's width leaves of that while a foot is up, so legs beside each other brush in passing.
const TURNS := 12
const RATES: Array[Vector2] = [Vector2(1.6, 5.0), Vector2(3.5, 14.0), Vector2(6.0, 36.0), Vector2(10.0, 100.0)]
const QUICK := 5.0
const TURNED := Vector2(0.04, 4)
const TURNED_QUICKLY := Vector2(0.08, 10)

## By bone: its surface in points and its inside in cells, both in its own frame, and what holds them. The points
## lie in lumps of this size with the bounds of each, so that those far from another part are passed over at once [m].
const LUMP := 0.08
var _points := {}
var _cells := {}
var _bounds := {}
## How far it goes from the middle of its bounds at most [m].
var _wide := {}


func _initialize() -> void:
	_run.call_deferred()


## The beetle steps by creature_steps.gd as yet.
static func bodies() -> Array:
	return Body.kinds().filter(func(kind: String) -> bool: return kind != "iron_beetle")


func _run() -> void:
	Shares.run(self, _trial)


func _trial(kind: String) -> String:
	var body := Body.new(root, kind)
	body.show(body.ticks([["idle", 1]])[0], 0)
	_measure(body)
	var pairs := _apart(body)
	var top: float = body.figure._row.move_stride_m * body.figure._row.max_cadence_hz
	var walks := _scripts(top).map(func(script: Array) -> Array[Dictionary]: return body.ticks(script))
	body.free_it()
	var failed := not _is_clear(kind, "walking", walks, pairs, Vector2(BRUSHES, ON_END))
	for rate in RATES:
		failed = not _is_clear(kind, "turned at %.1f rad/s" % rate.x, _turns(rate), pairs,
				TURNED if rate.x < QUICK else TURNED_QUICKLY) or failed
	return "it goes through itself" if failed else ""


## Whether parts of it go through one another as it is shown so in no larger a share of the frames than the first of
## `most`, and for no more of them on end than the second.
func _is_clear(kind: String, told: String, shown: Array, pairs: Array[PackedStringArray], most: Vector2) -> bool:
	var worst := {}
	var frames := 0
	var brushed := 0
	var longest := 0
	for rows: Array[Dictionary] in shown:
		var body := Body.new(root, kind)
		var on_end := {}
		for tick in rows.size():
			body.show(rows[tick], tick)
			if tick % EVERY == 0:
				frames += 1
				var touching := _look(body, pairs, "%s tick %d" % [rows[tick].phase, tick - rows[tick].start], worst)
				brushed += int(not touching.is_empty())
				for pair in touching:
					on_end[pair] = int(on_end.get(pair, 0)) + 1
					longest = maxi(longest, on_end[pair])
				for pair: String in on_end:
					on_end[pair] = on_end[pair] if pair in touching else 0
		body.free_it()
	print("%s %s: %d parts, %d pairs over %d frames, in %d of them one brushes another by %.0f mm or more, for %d on end" % [
		kind, told, _points.size(), pairs.size(), frames, brushed, DEEP * 1000.0, longest])
	if brushed <= frames * most.x and longest <= most.y:
		return true
	for pair: String in worst:
		print("  %s: %d points in %d frames, first %s" % [pair, worst[pair][0], worst[pair][1], worst[pair][2]])
	return false


## A stand long enough for all that its clip does in it, and the walks, no faster than the body runs.
func _scripts(top: float) -> Array:
	var out := [[["idle", 560]]]
	var chance := RandomNumberGenerator.new()
	chance.seed = 423
	for i in WALKS:
		var walks: Array = [["idle", chance.randi_range(5, 90)]]
		for part in 2:
			var pace := chance.randf_range(0.2, minf(2.4, top))
			# Aside and back it goes no faster than it walks.
			var way := chance.randf_range(-PI, PI) if pace < 0.9 else chance.randf_range(-0.35, 0.35)
			walks.append(["move", chance.randi_range(20, 60), pace, chance.randf_range(-2.0, 2.0), way])
		walks.append_array([
			[["windup", chance.randi_range(24, 48)], ["strike", 6], ["recover", chance.randi_range(20, 44)], ["idle", 20]],
			[["hurt", 10, 0.0, 0.0, 0.0, 4], ["idle", 30]], [["notice", 110]]][i % 3])
		if i > WALKS - 4:
			walks.append(["fallen", 90])
		out.append(walks)
	return out


## The world turning it so fast by any angle.
func _turns(rate: Vector2) -> Array:
	var out := []
	var chance := RandomNumberGenerator.new()
	chance.seed = 136
	for i in TURNS:
		out.append(Body.turned(["idle", "move", "windup"][i % 3], chance.randf_range(PI / 12.0, PI) * [1.0, -1.0][i / 3 % 2], rate))
	return out


func _measure(body: Body) -> void:
	var bones: Skeleton3D = body.figure.skeleton
	_points.clear()
	_cells.clear()
	_bounds.clear()
	_wide.clear()
	for i in bones.get_bone_count():
		var bone := bones.get_bone_name(i)
		var at := (bones.global_transform * bones.get_bone_global_pose(i))
		# A part drawn small enough not to show is none.
		if at.basis.get_scale().y < 0.01:
			continue
		var drawn := Probe.triangles(bones, func(of: String) -> bool: return of == bone)
		if drawn.is_empty():
			continue
		var into := at.affine_inverse()
		var corners := PackedVector3Array()
		for corner in drawn:
			corners.append(into * corner)
		var points := {}
		var root: float = ROOT * body.figure._legs.lengths()[0] if body.figure._row.planted.has(bone) else 0.0
		for k in range(0, corners.size(), 3):
			var steps := ceili(maxf(corners[k].distance_to(corners[k + 1]), corners[k].distance_to(corners[k + 2])) / APART)
			for a in steps + 1:
				for b in steps + 1 - a:
					var point := corners[k] + (corners[k + 1] - corners[k]) * a / steps + (corners[k + 2] - corners[k]) * b / steps
					if point.length() >= root:
						points[point.snappedf(0.001)] = true
		var lumps := {}
		for point: Vector3 in points:
			(lumps.get_or_add((point / LUMP).floor(), []) as Array).append(point)
		_points[bone] = lumps.values().map(func(lump: Array) -> Array:
			var holds := AABB(lump[0], Vector3.ZERO)
			for point: Vector3 in lump:
				holds = holds.expand(point)
			return [holds, PackedVector3Array(lump)])
		_cells[bone] = _filled(corners)
		var box := AABB(corners[0], Vector3.ZERO)
		for corner in corners:
			box = box.expand(corner)
		_bounds[bone] = box
		_wide[bone] = 0.5 * box.size.length()


## The cells whose middle is inside what these triangles close.
static func _filled(corners: PackedVector3Array) -> Dictionary:
	var crossed := {}
	# A little off the middle, so that no ray runs along an edge.
	var off := Vector2(0.4871, 0.5137) * CELL
	for k in range(0, corners.size(), 3):
		var low := corners[k].min(corners[k + 1]).min(corners[k + 2])
		var high := corners[k].max(corners[k + 1]).max(corners[k + 2])
		for x in range(floori(low.x / CELL) - 1, ceili(high.x / CELL) + 1):
			for y in range(floori(low.y / CELL) - 1, ceili(high.y / CELL) + 1):
				var from := Vector3(x * CELL + off.x, y * CELL + off.y, low.z - 1.0)
				var hit: Variant = Geometry3D.ray_intersects_triangle(from, Vector3.BACK, corners[k], corners[k + 1], corners[k + 2])
				if hit != null:
					(crossed.get_or_add(Vector2i(x, y), []) as Array).append((hit as Vector3).z)
	var out := {}
	for column: Vector2i in crossed:
		var depths: Array = crossed[column]
		depths.sort()
		for k in range(0, depths.size() - 1, 2):
			for z in range(ceili(float(depths[k]) / CELL - 0.5), ceili(float(depths[k + 1]) / CELL - 0.5)):
				out[Vector3i(column.x, column.y, z)] = true
	return out


## The pairs of parts, the first told by its points, that neither hang together nor touch as the body stands.
func _apart(body: Body) -> Array[PackedStringArray]:
	var bones: Skeleton3D = body.figure.skeleton
	var out: Array[PackedStringArray] = []
	for one: String in _points:
		for other: String in _points:
			var a := bones.find_bone(one)
			var b := bones.find_bone(other)
			if a == b or bones.get_bone_parent(a) == b or bones.get_bone_parent(b) == a:
				continue
			if _inside(body.place(other).affine_inverse() * body.place(one), one, other, 0.0) == 0:
				out.append(PackedStringArray([one, other]))
	return out


## How many points of `one` are so deep in `other`, whose frame it stands in as `at` has it.
func _inside(at: Transform3D, one: String, other: String, deep: float) -> int:
	if not (at * (_bounds[one] as AABB)).intersects(_bounds[other]):
		return 0
	var box: AABB = _bounds[other]
	var cells: Dictionary = _cells[other]
	var count := 0
	for lump: Array in _points[one]:
		if not (at * (lump[0] as AABB)).intersects(box):
			continue
		for here: Vector3 in at * (lump[1] as PackedVector3Array):
			if not cells.has(Vector3i((here / CELL).floor())):
				continue
			var in_it := true
			for way: Vector3 in [Vector3.UP, Vector3.DOWN, Vector3.LEFT, Vector3.RIGHT, Vector3.FORWARD, Vector3.BACK]:
				in_it = in_it and (deep <= 0.0 or cells.has(Vector3i(((here + way * deep) / CELL).floor())))
			count += int(in_it)
	return count


## The pairs of which one is in the other now.
func _look(body: Body, pairs: Array[PackedStringArray], when: String, worst: Dictionary) -> PackedStringArray:
	var places := {}
	var middles := {}
	var out := PackedStringArray()
	for bone: String in _points:
		places[bone] = body.place(bone)
		middles[bone] = places[bone] * (_bounds[bone] as AABB).get_center()
	for pair in pairs:
		var one: Transform3D = places[pair[0]]
		var other: Transform3D = places[pair[1]]
		# Most are too far from each other to look at closely.
		if (middles[pair[0]] as Vector3).distance_to(middles[pair[1]]) > _wide[pair[0]] + _wide[pair[1]]:
			continue
		if other.basis.get_scale().y < 0.01 or one.basis.get_scale().y < 0.01:
			continue
		var count := _inside(other.affine_inverse() * one, pair[0], pair[1], DEEP)
		if count > 0:
			out.append("%s in %s" % [pair[0], pair[1]])
			var row: Array = worst.get_or_add(out[-1], [0, 0, when])
			row[0] = maxi(row[0], count)
			row[1] += 1
	return out
