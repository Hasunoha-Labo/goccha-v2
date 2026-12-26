extends RefCounted
## What of a standing thing goes see-through, made from its finished mesh alone: a level cut parts
## it into the `foot`, which stays solid, and the `rest`. So a tree, a house and whatever is made
## of parts are treated alike, and nothing has to be built twice. A hollow thing, which is only its
## outside, has no foot and goes as a whole: what stayed of its walls would be a line round nothing
## (the owner's choice, #240).

const SeeThrough := preload("res://explore/see_through/see_through.gd")
const OwnLook := preload("res://explore/see_through/own_look.gd")
const CLAIM := preload("res://explore/see_through/thing_claim.gdshader")
const FACES := preload("res://explore/see_through/thing_faces.gdshader")
const OPEN := preload("res://explore/see_through/thing_open.gdshader")
const KEEP := preload("res://explore/see_through/thing_keep.gdshader")
const DIM := preload("res://explore/see_through/thing_dim.gdshader")
## How high the foot is, leaves included [m above where the thing is planted]: what the plants of
## #264 are made for.
const FOOT := 0.3132
## How much of the sun's light a face that is turned to it gets on average.
const AWAY := 0.5
## Shorter than this no piece of a cut is worth an area [m].
const HAIR := 0.00001

## By the material of the whole: {claim, leaving, keep, staying, leaving_dim, staying_dim}, see _materials().
static var _painted: Dictionary[Material, Dictionary] = {}
## What the shaders are told of the light now shown.
static var _light := {}

var foot: ArrayMesh:
	get:
		_make()
		return foot
## Without a surface where the thing is no higher than its foot.
var rest: ArrayMesh:
	get:
		_make()
		return rest
## What the rest fills, square by square, each up to its own top: a long house is not as high
## everywhere, and one with a corner cut out hides nothing there.
var boxes: Array[AABB] = []
## Union of `boxes` for a fast outer reject before testing individual square columns.
var whole_box := AABB()
## Of each surface of the rest, as `_painted`.
var materials: Array[Dictionary]:
	get:
		_make()
		return materials
## What the meshes are made of, until they are.
var _parts: Parts
var _paints: Array[Material]


## The form of `mesh`, which stands on the height `planted` of its own space. The mesh keeps it, so
## it goes when the mesh does.
static func of(mesh: Mesh, planted := 0.0) -> RefCounted:
	if not mesh.has_meta("form"):
		var surfaces := []
		var paints: Array[Material] = []
		var sheets: Array[bool] = []
		for surface in mesh.get_surface_count():
			surfaces.append(mesh.surface_get_arrays(surface))
			paints.append(mesh.surface_get_material(surface))
			sheets.append(OwnLook.is_of_sheets(paints[-1]))
		mesh.set_meta("form", new(parted(surfaces, planted, false, sheets), paints))
	return mesh.get_meta("form")


## The arrays of a thing's surfaces parted at its foot. Nothing in here is the engine's to draw, so a
## thread may do it. `sheets` tells which surfaces are of sheets, none where it is left out.
static func parted(surfaces: Array, planted := 0.0, hollow := false, sheets: Array[bool] = []) -> Parts:
	var level := -INF if hollow else planted + FOOT
	var parts := Parts.new()
	var edge := Edge.new()
	var corner := Vector3(INF, INF, INF)
	for arrays: Array in surfaces:
		for point: Vector3 in arrays[Mesh.ARRAY_VERTEX]:
			corner = corner.min(point)
	for arrays: Array in surfaces:
		parts.lows.append(Piece.new())
		parts.highs.append(Piece.new())
		if hollow and arrays[Mesh.ARRAY_TEX_UV2] == null:
			parts.highs[-1].take_whole(arrays)
			_measure_indexed(parts.highs[-1].points, parts.highs[-1].indices, corner, parts.tops)
		else:
			_part(arrays, level, parts.lows[-1], parts.highs[-1], edge, not sheets.is_empty() and sheets[parts.lows.size() - 1])
			_measure(parts.highs[-1].points, corner, parts.tops)
	if not hollow:
		edge.close(level, sheets.has(true))
	return parts


## Takes the light now shown, one of daylight.gd's looks, for what is only remembered.
static func remember_in(look: Dictionary) -> void:
	# The picture holds its colours at about this power of the light.
	const HELD := 1.0 / 2.2
	var tint := Vector3.ZERO
	for light: Array in [[look.ambient, look.ambient_energy], [look.sun, look.sun_energy * AWAY]]:
		var linear: Color = light[0].srgb_to_linear() * light[1]
		tint += Vector3(pow(linear.r, HELD), pow(linear.g, HELD), pow(linear.b, HELD))
	_light = {"lift": pow(look.exposure, HELD), "tint": tint, "dusk": Vector3(look.memory.r, look.memory.g, look.memory.b)}
	for painted: Dictionary in _painted.values():
		for step: ShaderMaterial in [painted.leaving, painted.staying.next_pass, painted.leaving_dim, painted.staying_dim]:
			_show_light(step)


static func _show_light(step: ShaderMaterial) -> void:
	for key: String in _light:
		step.set_shader_parameter(key, _light[key])


## `paints` are the materials of the surfaces that `parts` was made from.
func _init(parts: Parts, paints: Array[Material]) -> void:
	_parts = parts
	_paints = paints
	boxes.assign(parts.tops.values())
	if not boxes.is_empty():
		whole_box = boxes[0]
		for i in range(1, boxes.size()):
			whole_box = whole_box.merge(boxes[i])


## Makes the meshes the first time one is asked for: most things never stand before anybody, and those
## of a house take some milliseconds. Those of the trees and rocks are asked for as the land loads (prepare.gd).
func _make() -> void:
	if _parts == null:
		return
	var parts := _parts
	_parts = null
	foot = ArrayMesh.new()
	rest = ArrayMesh.new()
	for surface in _paints.size():
		parts.lows[surface].add_to(foot, _paints[surface])
		if not parts.highs[surface].points.is_empty():
			parts.highs[surface].add_to(rest, _paints[surface])
			materials.append(_materials(_paints[surface]))


## Every triangle goes to the side of the level it is on, or in pieces to both. Of a material of sheets
## only what has a bark is solid (UV2.x, see plants.gd): a leaf has no inside to close.
static func _part(arrays: Array, level: float, low: Piece, high: Piece, edge: Edge, sheets: bool) -> void:
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	for t in range(0, indices.size() if not indices.is_empty() else points.size(), 3):
		var at: Array[int] = []
		var over := 0
		for k in 3:
			at.append(indices[t + k] if not indices.is_empty() else t + k)
			over += int(points[at[k]].y > level)
		if over == 0 or over == 3:
			var side := high if over == 3 else low
			for corner in at:
				side.take(arrays, corner)
			continue
		# The corner that is alone on its side, and where the two edges from it cross the level.
		var alone := 0
		while (points[at[alone]].y > level) != (over == 1):
			alone += 1
		var tip := at[alone]
		var one := at[(alone + 1) % 3]
		var two := at[(alone + 2) % 3]
		var to_one := (level - points[tip].y) / (points[one].y - points[tip].y)
		var to_two := (level - points[tip].y) / (points[two].y - points[tip].y)
		var narrow := high if over == 1 else low
		narrow.take(arrays, tip)
		narrow.take_between(arrays, tip, one, to_one, level)
		narrow.take_between(arrays, tip, two, to_two, level)
		var broad := low if over == 1 else high
		broad.take_between(arrays, tip, one, to_one, level)
		broad.take(arrays, one)
		broad.take(arrays, two)
		broad.take_between(arrays, tip, one, to_one, level)
		broad.take(arrays, two)
		broad.take_between(arrays, tip, two, to_two, level)
		if not sheets or arrays[Mesh.ARRAY_TEX_UV2][tip].x >= 0.0:
			var last := narrow.points.size() - 1
			edge.add(narrow.points[last - 1], narrow.points[last], narrow.wind(last - 1), narrow.wind(last), narrow.normals[last], narrow.colors[last], low)


## Grows the box of each square metre these triangles stand over.
static func _measure(points: PackedVector3Array, corner: Vector3, tops: Dictionary) -> void:
	for t in range(0, points.size(), 3):
		var span := AABB(points[t], Vector3.ZERO).expand(points[t + 1]).expand(points[t + 2])
		var from := span.position - corner
		var to := span.end - corner
		var first := Vector2i(_square(from.x, to.x), _square(from.z, to.z))
		for z in range(first.y, maxi(ceili(to.z - HAIR), first.y + 1)):
			for x in range(first.x, maxi(ceili(to.x - HAIR), first.x + 1)):
				var square := AABB(corner + Vector3(x, 0.0, z), Vector3(1.0, 0.0, 1.0))
				var low := span.position.clamp(square.position, square.end)
				var high := span.end.clamp(square.position, square.end)
				low.y = span.position.y
				high.y = span.end.y
				var box := AABB(low, high - low)
				var key := Vector2i(x, z)
				tops[key] = tops[key].merge(box) if tops.has(key) else box


## Indexed counterpart to `_measure`, pairing adjacent quad triangles `(a,b,c)+(a,c,d)` into one span.
static func _measure_indexed(points: PackedVector3Array, indices: PackedInt32Array, corner: Vector3, tops: Dictionary) -> void:
	if indices.is_empty():
		_measure(points, corner, tops)
		return
	var cx := corner.x
	var cz := corner.z
	var n := indices.size()
	var t := 0
	while t < n:
		var i0 := indices[t]
		var i2 := indices[t + 2]
		var span := AABB(points[i0], Vector3.ZERO).expand(points[indices[t + 1]]).expand(points[i2])
		if t + 5 < n and indices[t + 3] == i0 and indices[t + 4] == i2:
			span = span.expand(points[indices[t + 5]])
			t += 6
		else:
			t += 3
		var sx0 := span.position.x
		var sy0 := span.position.y
		var sz0 := span.position.z
		var sx1 := span.end.x
		var sy1 := span.end.y
		var sz1 := span.end.z
		var fx := sx0 - cx
		var tx := sx1 - cx
		var fz := sz0 - cz
		var tz := sz1 - cz
		var x0 := maxi(mini(floori(fx + HAIR), ceili(tx - HAIR) - 1), 0)
		var x1 := maxi(ceili(tx - HAIR), x0 + 1)
		var z0 := maxi(mini(floori(fz + HAIR), ceili(tz - HAIR) - 1), 0)
		var z1 := maxi(ceili(tz - HAIR), z0 + 1)
		var dy := sy1 - sy0
		for z in range(z0, z1):
			var qz0 := cz + z
			var qz1 := qz0 + 1.0
			var lz := clampf(sz0, qz0, qz1)
			var hz := clampf(sz1, qz0, qz1) - lz
			for x in range(x0, x1):
				var qx0 := cx + x
				var qx1 := qx0 + 1.0
				var lx := clampf(sx0, qx0, qx1)
				var hx := clampf(sx1, qx0, qx1) - lx
				var box := AABB(Vector3(lx, sy0, lz), Vector3(hx, dy, hz))
				var key := Vector2i(x, z)
				tops[key] = tops[key].merge(box) if tops.has(key) else box


## The first square a span is over. What stands on the line between two belongs to the one before.
static func _square(from: float, to: float) -> int:
	return maxi(mini(floori(from + HAIR), ceili(to - HAIR) - 1), 0)


## A thing parted, by surface.
class Parts:
	var lows: Array[Piece] = []
	var highs: Array[Piece] = []
	## The box of each square metre, by the square.
	var tops := {}


## What is drawn with one material.
class Piece:
	const NONE: PackedFloat32Array = [0.0, 0.0, 0.0, 0.0]
	const WINDS := Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT \
			| Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT \
			| Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT

	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	## Of a mesh that has them.
	var places := PackedVector2Array()
	var looks := PackedVector2Array()
	## How the wind moves a corner, four numbers each, see placed() in plant.gdshaderinc: what the look itself reads, for one
	## made by a cut that of the first end of the edge it was cut from; that edge and how far along it the corner is;
	## and what the look reads at its other end.
	var gives := PackedFloat32Array()
	var edges := PackedFloat32Array()
	var ends := PackedFloat32Array()

	func take_whole(arrays: Array) -> void:
		var idx: Variant = arrays[Mesh.ARRAY_INDEX]
		if idx != null and (idx as PackedInt32Array).is_empty():
			return
		points = arrays[Mesh.ARRAY_VERTEX]
		if points.is_empty():
			return
		normals = arrays[Mesh.ARRAY_NORMAL]
		if arrays[Mesh.ARRAY_COLOR] != null:
			colors = arrays[Mesh.ARRAY_COLOR]
		else:
			colors.resize(points.size())
			colors.fill(Color.WHITE)
		if idx != null:
			indices = idx

	func take(arrays: Array, corner: int) -> void:
		points.append(arrays[Mesh.ARRAY_VERTEX][corner])
		normals.append(arrays[Mesh.ARRAY_NORMAL][corner])
		colors.append(arrays[Mesh.ARRAY_COLOR][corner] if arrays[Mesh.ARRAY_COLOR] != null else Color.WHITE)
		if arrays[Mesh.ARRAY_TEX_UV] != null and arrays[Mesh.ARRAY_TEX_UV2] != null:
			places.append(arrays[Mesh.ARRAY_TEX_UV][corner])
			looks.append(arrays[Mesh.ARRAY_TEX_UV2][corner])
			gives.append_array(_give(arrays, corner))
			edges.append_array(NONE)
			ends.append_array(NONE)

	## What is `far` along the way from one corner to another, right on the level.
	func take_between(arrays: Array, from: int, to: int, far: float, level: float) -> void:
		take(arrays, from)
		var i := points.size() - 1
		points[i] = points[i].lerp(arrays[Mesh.ARRAY_VERTEX][to], far)
		points[i].y = level
		normals[i] = normals[i].lerp(arrays[Mesh.ARRAY_NORMAL][to], far)
		if arrays[Mesh.ARRAY_COLOR] != null:
			colors[i] = colors[i].lerp(arrays[Mesh.ARRAY_COLOR][to], far)
		if not looks.is_empty():
			places[i] = places[i].lerp(arrays[Mesh.ARRAY_TEX_UV][to], far)
			looks[i] = looks[i].lerp(arrays[Mesh.ARRAY_TEX_UV2][to], far)
			var along: Vector3 = arrays[Mesh.ARRAY_VERTEX][to] - arrays[Mesh.ARRAY_VERTEX][from]
			for k in 3:
				edges[i * 4 + k] = along[k]
			edges[i * 4 + 3] = far
			var end := _give(arrays, to)
			for k in 4:
				ends[i * 4 + k] = end[k]

	static func _give(arrays: Array, corner: int) -> PackedFloat32Array:
		return NONE if arrays[Mesh.ARRAY_CUSTOM0] == null else arrays[Mesh.ARRAY_CUSTOM0].slice(corner * 4, corner * 4 + 4)

	## How the wind moves a corner, in one: empty for a mesh without a look of its own.
	func wind(i: int) -> PackedFloat32Array:
		return gives.slice(i * 4, i * 4 + 4) + edges.slice(i * 4, i * 4 + 4) + ends.slice(i * 4, i * 4 + 4)

	## Closes the foot: a face of one colour that looks up. `corners` are [place, how the wind moves it].
	func add(corners: Array, color: Color) -> void:
		for corner: Array in corners:
			points.append(corner[0])
			normals.append(Vector3.UP)
			colors.append(color)
			if not looks.is_empty():
				places.append(Vector2.ZERO)
				looks.append(Vector2(-1.0, 0.0))
				gives.append_array(corner[1].slice(0, 4))
				edges.append_array(corner[1].slice(4, 8))
				ends.append_array(corner[1].slice(8, 12))

	func add_to(mesh: ArrayMesh, material: Material) -> void:
		if points.is_empty():
			return
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = points
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		if not indices.is_empty():
			arrays[Mesh.ARRAY_INDEX] = indices
		if not looks.is_empty():
			arrays[Mesh.ARRAY_TEX_UV] = places
			arrays[Mesh.ARRAY_TEX_UV2] = looks
			arrays[Mesh.ARRAY_CUSTOM0] = gives
			arrays[Mesh.ARRAY_CUSTOM1] = edges
			arrays[Mesh.ARRAY_CUSTOM2] = ends
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, 0 if looks.is_empty() else WINDS)
		mesh.surface_set_material(mesh.get_surface_count() - 1, material)


## The outline of all that a level cut goes through, which closes the foot from above. One for the
## whole mesh, as its walls may be of several surfaces.
class Edge:
	## [from, to, 1 where the solid begins towards +x and -1 where it ends, colour, piece, how the wind moves its
	## ends], from north to south.
	var _lines: Array[Array] = []
	## [z, x0, x1] for walls running east-west, used to keep solid cells apart from outside air where
	## surface.py culls one side of an internal box seam.
	var _across: Array[Array] = []
	var _stops := {}
	var _x_stops := {}

	func add(a: Vector3, b: Vector3, wind_a: PackedFloat32Array, wind_b: PackedFloat32Array, normal: Vector3, color: Color, onto: Piece) -> void:
		var from := Vector2(a.x, a.z)
		var to := Vector2(b.x, b.z)
		if absf(normal.z) >= HAIR and absf(from.x - to.x) >= HAIR:
			var x0 := minf(from.x, to.x)
			var x1 := maxf(from.x, to.x)
			var z := (from.y + to.y) * 0.5
			_x_stops[snappedf(x0, HAIR)] = true
			_x_stops[snappedf(x1, HAIR)] = true
			_stops[snappedf(z, HAIR)] = true
			_across.append([z, x0, x1])
		if absf(from.y - to.y) < HAIR or absf(normal.x) < HAIR:
			return
		_stops[snappedf(from.y, HAIR)] = true
		_stops[snappedf(to.y, HAIR)] = true
		_x_stops[snappedf(from.x, HAIR)] = true
		_x_stops[snappedf(to.x, HAIR)] = true
		_lines.append([from, to] if from.y < to.y else [to, from])
		_lines[-1].append_array([-int(signf(normal.x)), color, onto])
		_lines[-1].append_array([wind_a, wind_b] if from.y < to.y else [wind_b, wind_a])

	## Strip by strip between two corners of the outline: what is entered more often than left is
	## solid. A line that is never left closes nothing. For fine plants (`by_outline`), where one side
	## of an internal box seam may be culled, floods from the outside across all outer walls instead.
	func close(level: float, by_outline := false) -> void:
		if by_outline and not _lines.is_empty() and not _across.is_empty():
			_close_by_outline(level)
			return
		var stops := _stops.keys()
		stops.sort()
		_lines.sort_custom(func(a: Array, b: Array) -> bool: return a[0].y < b[0].y)
		var first := 0
		for i in range(1, stops.size()):
			var north: float = stops[i - 1]
			var south: float = stops[i]
			var middle := (north + south) * 0.5
			var crossed: Array[Array] = []
			while first < _lines.size() and _lines[first][1].y < middle and _lines[first][0].y < middle:
				first += 1
			for k in range(first, _lines.size()):
				var line := _lines[k]
				if line[0].y > middle:
					break
				if line[1].y > middle:
					crossed.append([_at(line, middle), line])
			crossed.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0] or (a[0] == b[0] and a[1][2] > b[1][2]))
			var depth := 0
			var opened: Array = []
			# The innermost box gives the colour, or the boards on a wall would show as stripes.
			var inside := Color.WHITE
			var inmost := false
			for at in crossed:
				var line: Array = at[1]
				depth += line[2]
				if depth == 1 and line[2] > 0:
					opened = line
					inmost = false
				if line[2] > 0:
					inside = inside if inmost else line[3]
					continue
				inmost = true
				if depth == 0 and not opened.is_empty():
					var corners := [_corner(opened, level, north), _corner(line, level, north),
							_corner(line, level, south), _corner(opened, level, south)]
					opened[4].add([corners[0], corners[1], corners[2]], inside)
					opened[4].add([corners[0], corners[2], corners[3]], inside)
					opened = []

	## Closes axis-aligned box cuts by flooding exterior air on the 2D grid of cut segments so
	## unpaired internal faces from one-sided box culling never leave open strips in a trunk foot.
	func _close_by_outline(level: float) -> void:
		var xs := _merged_stops(_x_stops)
		var zs := _merged_stops(_stops)
		var nx := xs.size() - 1
		var nz := zs.size() - 1
		if nx <= 0 or nz <= 0:
			return
		var cols := nx + 2
		var rows := nz + 2
		var outside := PackedByteArray()
		outside.resize(cols * rows)
		var queue: Array[Vector2i] = [Vector2i.ZERO]
		outside[0] = 1
		var head := 0
		while head < queue.size():
			var cell := queue[head]
			head += 1
			var ix := cell.x
			var iz := cell.y
			var zm := (zs[iz - 1] + zs[iz]) * 0.5 if iz >= 1 and iz <= nz else 0.0
			var xm := (xs[ix - 1] + xs[ix]) * 0.5 if ix >= 1 and ix <= nx else 0.0
			if ix + 1 < cols and outside[iz * cols + ix + 1] == 0:
				if iz < 1 or iz > nz or _line_at(xs[ix], zm, 0).is_empty():
					outside[iz * cols + ix + 1] = 1
					queue.append(Vector2i(ix + 1, iz))
			if ix > 0 and outside[iz * cols + ix - 1] == 0:
				if iz < 1 or iz > nz or _line_at(xs[ix - 1], zm, 0).is_empty():
					outside[iz * cols + ix - 1] = 1
					queue.append(Vector2i(ix - 1, iz))
			if iz + 1 < rows and outside[(iz + 1) * cols + ix] == 0:
				if ix < 1 or ix > nx or not _across_at(zs[iz], xm):
					outside[(iz + 1) * cols + ix] = 1
					queue.append(Vector2i(ix, iz + 1))
			if iz > 0 and outside[(iz - 1) * cols + ix] == 0:
				if ix < 1 or ix > nx or not _across_at(zs[iz - 1], xm):
					outside[(iz - 1) * cols + ix] = 1
					queue.append(Vector2i(ix, iz - 1))
		for iz in nz:
			var north := zs[iz]
			var south := zs[iz + 1]
			var zm := (north + south) * 0.5
			var ix := 0
			while ix < nx:
				if outside[(iz + 1) * cols + ix + 1] != 0:
					ix += 1
					continue
				var start := ix
				while ix < nx and outside[(iz + 1) * cols + ix + 1] == 0:
					ix += 1
				var opened := _line_at(xs[start], zm, 1)
				var closed := _line_at(xs[ix], zm, -1)
				if not opened.is_empty() and not closed.is_empty():
					var corners := [_corner(opened, level, north), _corner(closed, level, north),
							_corner(closed, level, south), _corner(opened, level, south)]
					opened[4].add([corners[0], corners[1], corners[2]], opened[3])
					opened[4].add([corners[0], corners[2], corners[3]], opened[3])

	static func _merged_stops(stops: Dictionary) -> Array[float]:
		var raw: Array = stops.keys()
		raw.sort()
		var out: Array[float] = []
		for v: float in raw:
			if out.is_empty() or v - out[-1] > HAIR * 2.0:
				out.append(v)
		return out

	func _line_at(x: float, zm: float, prefer: int) -> Array:
		var fallback: Array = []
		for line: Array in _lines:
			if line[0].y < zm and line[1].y > zm and absf(_at(line, zm) - x) <= HAIR * 2.0:
				if prefer == 0 or line[2] == prefer:
					return line
				fallback = line
		return fallback

	func _across_at(z: float, xm: float) -> bool:
		for seg: Array in _across:
			if absf(seg[0] - z) <= HAIR * 2.0 and seg[1] < xm and seg[2] > xm:
				return true
		return false

	static func _at(line: Array, z: float) -> float:
		return lerpf(line[0].x, line[1].x, (z - line[0].y) / (line[1].y - line[0].y))

	## A corner of what closes the foot, on the line at `z`: it goes with the cut below and above it.
	static func _corner(line: Array, level: float, z: float) -> Array:
		var wind: PackedFloat32Array = line[5].duplicate()
		for k in wind.size():
			wind[k] = lerpf(wind[k], line[6][k], (z - line[0].y) / (line[1].y - line[0].y))
		return [Vector3(_at(line, z), level, z), wind]


## A thing on its way is drawn twice, by `leaving` over `claim`, and by the passes of `staying`,
## which start with the nearest thing and end with it. `keep` holds back what lies behind it. What is
## only remembered of either is dimmed by its `dim`.
static func _materials(of_whole: Material) -> Dictionary:
	if not _painted.has(of_whole):
		var made := {}
		var fill := _fill.bind(of_whole)
		for part: Array in [["claim", CLAIM, SeeThrough.LEAVING_PRIORITY], ["leaving", FACES, SeeThrough.LEAVING_PRIORITY],
				["keep", KEEP, SeeThrough.KEEP_PRIORITY], ["leaving_dim", DIM, SeeThrough.LEAVING_PRIORITY],
				["staying_dim", DIM, SeeThrough.DIM_PRIORITY]]:
			var step := ShaderMaterial.new()
			step.shader = part[1]
			step.render_priority = part[2]
			fill.call(step)
			made[part[0]] = step
		for part: String in ["claim", "leaving", "leaving_dim"]:
			made[part].set_shader_parameter("leaving", true)
		made.staying = SeeThrough.passes(CLAIM, FACES, OPEN, fill)
		_painted[of_whole] = made
	return _painted[of_whole]


## Tells a pass how the whole thing looks.
static func _fill(step: ShaderMaterial, whole: Material) -> void:
	_show_light(step)
	OwnLook.dress(step, whole)
	var source := whole as StandardMaterial3D
	if step.shader != FACES or source == null:
		return
	step.set_shader_parameter("paint", source.albedo_color)
	step.set_shader_parameter("by_vertex", source.vertex_color_use_as_albedo)
	step.set_shader_parameter("roughness", source.roughness)
	step.set_shader_parameter("shine", 0.0 if source.specular_mode == BaseMaterial3D.SPECULAR_DISABLED else source.metallic_specular)
	step.set_shader_parameter("glow", source.emission if source.emission_enabled else Color.BLACK)
	step.set_shader_parameter("glow_strength", source.emission_energy_multiplier)
