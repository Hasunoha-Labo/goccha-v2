extends RefCounted
## v2's own: the mouth of a small cave. The ground gave way beside a buried rock: the hole goes
## down under its ledge, with fallen blocks to its sides, earth trodden in from the open side, and
## moss where nobody steps. Nothing is cut or stacked. Lengths in voxels, 32 to the cell.

## Its rocks are made of the blocks of the walls below and lie in the same beds (crates/rock Laid),
## brought into a neutral stone grey for daylight above ground (#291).

const CaveLook := preload("res://explore/cave/cave_look.gd")
const Blocks := preload("res://explore/v1_look/blocks.gd")
const StairView := preload("res://explore/stair_view.gd")
## The broken edge and the way down lie this far over the lowest corner, as the frame of an
## entrance does.
const LIFT := 0.4
## Surface rock grey for sides and tops, tinted over the bedrock grain from CaveLook.LAID.
const SIDE := Color("6f6e6b")
const TOP := Color("747370")
const MOSS := Color("6f7f45")
const EARTH := Color("62574b")
## What the ground around it looks like as a whole, by its name; bare earth where it is none of these.
const GROUND := {
	"grass": Color("516247"),
	"dirt": Color("6a533f"),
	"stone": Color("635a4f"),
	"rock": Color("605a50"),
	"road": Color("5e5347"),
}
## The soil below the turf, seen where a bank is steep.
const SOIL := Color("93704c")
const DARK := Color("0d0b0c")
## Corners of a block about its middle, half as wide as it is.
const SPLIT: Array[Array] = [
	[Vector2(-1, -0.4), Vector2(-0.5, -1), Vector2(0.6, -0.9), Vector2(1, -0.2), Vector2(0.7, 0.8), Vector2(-0.2, 1), Vector2(-0.9, 0.6)],
	[Vector2(-0.9, -0.8), Vector2(0.2, -1), Vector2(1, -0.5), Vector2(0.9, 0.5), Vector2(0.3, 1), Vector2(-0.6, 0.8), Vector2(-1, 0.1)],
]
## The rocks as [middle, half size, bottom, top, lean]. A lean is how far a rock rises from its
## middle to a corner. The first two are one outcrop: what stands in the ground behind the hole,
## and the ledge it holds out over it, higher on one side. They keep their feet off the way down.
const ROCKS: Array[Array] = [
	[Vector2(16, 3.6), Vector2(15.6, 3.5), -1.0, 9.0, Vector2(-3.2, 1.4)],
	[Vector2(15, 6.6), Vector2(14.4, 6.4), 8.4, 14.0, Vector2(-3.6, 1.8)],
	[Vector2(28, 11), Vector2(3.9, 9.5), -20.0, 5.6, Vector2(-1.4, -2.6)],
	[Vector2(3.0, 13), Vector2(2.9, 8), -20.0, 7.6, Vector2(-0.6, -3.6)],
	[Vector2(28.9, 25.4), Vector2(2.9, 3.6), -3.0, 3.4, Vector2(0.9, -0.8)],
	[Vector2(3.0, 26.4), Vector2(2.0, 2.4), -3.0, 1.7, Vector2(0.3, 0.2)],
]
## Of the rocks, the ones with moss on them, and where on each.
const MOSSY := {1: Vector2(-4, -2), 2: Vector2(0.4, -3)}
## The edge the ground broke off along, from the north-west round, and tufts that hang over it.
const EDGE: Array[Vector2] = [Vector2(4, 2), Vector2(15, 1.5), Vector2(28, 2.2), Vector2(28.6, 12), Vector2(26.8, 21),
	Vector2(27.4, 26.4), Vector2(21, 29.2), Vector2(13.6, 28.2), Vector2(7.4, 29.6), Vector2(3.8, 26), Vector2(5.2, 18), Vector2(3.4, 10)]
const TUFTS: Array[Vector2] = [Vector2(26.6, 28.4), Vector2(10.6, 29.4), Vector2(4.4, 21.6)]
const TREADS := 5
## Below this a rock is out of the light, and under the ledge everything is.
const SUNK := -2.5
## A block's length, the rock's share of a pair of beds that is hard, and how high a pair is [blocks].
const BLOCK := 2.0
const PAIR := 5.35
const HARD := 0.7
## How far the beds are pushed up, so that a soft one is worn out under the ledge [blocks].
const LIFTED := -0.1
const DEEP := 2.0
const SIDES: Array[Vector3i] = [Vector3i.LEFT, Vector3i.RIGHT, Vector3i.FORWARD, Vector3i.BACK, Vector3i.UP, Vector3i.DOWN]

static var _pictures := {}


static func build(b: Blocks, variant: int, turf: Color, corners := Vector4i.ZERO, step := 0.3) -> void:
	_way_down(b)
	_edge(b, variant, turf, corners, step)
	var x0 := 6.0
	var x1 := 24.5
	if variant & 1:
		x0 = 32.0 - 24.5
		x1 = 32.0 - 6.0
	# Keep the dark backdrop strictly inside the stone horseshoe, rising under the ledge on slopes.
	var ledge_lift := mini(_lift_blocks(4, 2, corners, step), _lift_blocks(11, 2, corners, step))
	b.voxel(Vector3(x0, -20.5, 4.5), Vector3(x1, 7.2 + ledge_lift * BLOCK, 8.2), DARK)
	_rocks(b, variant, corners, step)


## Height of the terrain surface at `at` [voxels in 0..32] above the lowest corner [voxels].
## Matches Kit.ground_height()'s NW-SE diagonal split so every outer border meets the ground.
static func _ground_y(at: Vector2, corners: Vector4i, step: float) -> float:
	var low := mini(mini(corners.x, corners.y), mini(corners.z, corners.w))
	var nw := corners.x - low
	var ne := corners.y - low
	var sw := corners.z - low
	var se := corners.w - low
	if nw == 0 and ne == 0 and sw == 0 and se == 0:
		return 0.0
	var u := clampf(at.x / 32.0, 0.0, 1.0)
	var v := clampf(at.y / 32.0, 0.0, 1.0)
	var h := (nw + (ne - nw) * u + (se - ne) * v) if u >= v else (nw + (se - sw) * u + (sw - nw) * v)
	return h * step * 32.0


static func _lift_blocks(x: int, z: int, corners: Vector4i, step: float) -> int:
	return floori(_ground_y((Vector2(x, z) + Vector2(0.5, 0.5)) * BLOCK, corners, step) / BLOCK)


## Every other mouth is the other way round.
static func _turned(at: Vector2, variant: int, width := 32.0) -> Vector2:
	return Vector2(width - at.x, at.y) if variant & 1 else at


static func _top_tread_y() -> float:
	return StairView.surface("down", Vector2(0, 27.68 / 32.0 - 0.575)) * 32.0 + LIFT


## Earth trodden down to where the feet go: as deep at each place as the flight below any other
## entrance, so that one walks down all of them alike.
static func _way_down(b: Blocks) -> void:
	b.voxel(Vector3(4, -21, 3), Vector3(28, -20.5, 28), DARK)
	for i in TREADS:
		var z := 27.68 - 4.61 * i
		var top := StairView.surface("down", Vector2(0, z / 32.0 - 0.575)) * 32.0 + LIFT
		var tone := EARTH.lerp(DARK, 0.24 * i)
		b.voxel(Vector3(4.8, -20.5, z - 4.61), Vector3(27.2, top, z), tone)
		# Stones trodden into the edge break its line.
		var x := 7.0 + (i * 7) % 15
		var stone := _stone("side", Vector2(x, z), 1.0).lerp(DARK, 0.24 * i)
		b.voxel(Vector3(x - 2, top - 2, z - 5), Vector3(x + 2, top + 0.4, z - 3), stone)


## Where the earth bank from a corner of the broken edge ends on the top tread. At the last corners
## of the front it ends right under them, where the pit walls begin, so that no slot stays open.
static func _inward(idx: int, pt: Vector2) -> Vector2:
	if idx >= 5 and idx <= 9:
		return Vector2(clampf(pt.x, 6.4, 25.6), minf(pt.y, 26.0))
	return pt


## What is left of the ground around the hole up to where it broke off, in triangles of places in the
## cell. The terrain draws it (LandView), so that it is the ground beside the cell in every light.
static func turf(variant: int) -> PackedVector2Array:
	var left := PackedVector2Array()
	for i in EDGE.size():
		var a := _turned(EDGE[i], variant)
		var c := _turned(EDGE[(i + 1) % EDGE.size()], variant)
		if variant & 1:
			var swap := a
			a = c
			c = swap
		if _corner(a) != _corner(c):
			left.append_array([_corner(a) / 32.0, _corner(c) / 32.0, a / 32.0])
		left.append_array([a / 32.0, _corner(c) / 32.0, c / 32.0])
	return left


## Below where the ground broke off, following the slope of the cell: trodden earth meeting the top
## tread along the way in, and pit walls under the rocks.
## The tufts carry alpha 0 so memory.gdshader leaves them un-dimmed, as the ground is.
static func _edge(b: Blocks, variant: int, turf: Color, corners: Vector4i, step: float) -> void:
	var top_0 := _top_tread_y()
	for i in EDGE.size():
		var next_i := (i + 1) % EDGE.size()
		var a := _turned(EDGE[i], variant)
		var c := _turned(EDGE[next_i], variant)
		var in_a := _inward(i, a)
		var in_c := _inward(next_i, c)
		var ga := _ground_y(a, corners, step)
		var gc := _ground_y(c, corners, step)
		var is_south := i >= 5 and i <= 8
		var is_side_ramp := i == 4 or i == 9
		if variant & 1:
			var swap := a
			a = c
			c = swap
			var swap_in := in_a
			in_a = in_c
			in_c = swap_in
			var swap_g := ga
			ga = gc
			gc = swap_g
		if is_south:
			# Where the ground stands high in front, the bank is a steep wall that never sees the sun:
			# the paler soil below the turf keeps it from reading as a black gap (#291).
			var steep := clampf((minf(ga, gc) - top_0) / 8.0, 0.0, 1.0)
			var ramp := EARTH.lerp(SOIL, steep).darkened(0.04 * (i % 3))
			b.tri(_at(a, ga), _at(c, gc), _at(in_a, top_0), ramp)
			b.tri(_at(c, gc), _at(in_c, top_0), _at(in_a, top_0), ramp)
			# Solid backing down into the pit below the landing so no hairline opens from any turn.
			b.tri(_at(in_a, top_0), _at(in_c, top_0), _at(in_a, -20.5), EARTH.lerp(DARK, 0.4))
			b.tri(_at(in_a, -20.5), _at(in_c, top_0), _at(in_c, -20.5), EARTH.lerp(DARK, 0.4))
		elif is_side_ramp:
			var bank := EARTH.darkened(0.05 * (i % 3))
			b.tri(_at(a, ga), _at(c, gc), _at(in_a, top_0), bank)
			b.tri(_at(c, gc), _at(in_c, top_0), _at(in_a, top_0), bank)
			var deep_bands: Array[float] = [top_0, -4.0, -10.0, -20.5]
			for band in deep_bands.size() - 1:
				var tone := EARTH.lerp(DARK, 0.35 * (band + 1)).darkened(0.05 * (i % 3))
				b.tri(_at(in_a, deep_bands[band]), _at(in_c, deep_bands[band]), _at(in_a, deep_bands[band + 1]), tone)
				b.tri(_at(in_a, deep_bands[band + 1]), _at(in_c, deep_bands[band]), _at(in_c, deep_bands[band + 1]), tone)
		else:
			var y_lows: Array[float] = [-3.0, -9.0, -20.5]
			var hi_a := ga
			var hi_c := gc
			for band in y_lows.size():
				var lo := y_lows[band]
				var tone := EARTH.lerp(DARK, 0.4 * band).darkened(0.06 * (i % 3))
				b.tri(_at(a, hi_a), _at(c, hi_c), _at(a, lo), tone)
				b.tri(_at(a, lo), _at(c, hi_c), _at(c, lo), tone)
				hi_a = lo
				hi_c = lo
	var tuft_tone := Color(turf.darkened(0.08).r, turf.darkened(0.08).g, turf.darkened(0.08).b, 0.0)
	for at in TUFTS:
		_tuft(b, _turned(at, variant), Vector2(3.0, 1.9), -0.6, LIFT + 0.7, tuft_tone, corners, step)


## The nearest corner of the cell. The ground beside the cell has no other points on the border: one
## between them would open hairlines to the void.
static func _corner(at: Vector2) -> Vector2:
	return Vector2(0.0 if at.x < 16 else 32.0, 0.0 if at.y < 16 else 32.0)


static func _at(at: Vector2, y: float) -> Vector3:
	return Vector3(at.x, y, at.y) / 32.0


## `low` and `high` are over the ground, which it lies along.
static func _tuft(b: Blocks, middle: Vector2, half: Vector2, low: float, high: float, tone: Color, corners: Vector4i, step: float) -> void:
	var foot: Array[Vector3] = []
	var top: Array[Vector3] = []
	for corner: Vector2 in SPLIT[0]:
		var at := middle + corner * half
		foot.append(_at(at, _ground_y(at, corners, step) + low))
		at = middle + corner * half * 0.8
		top.append(_at(at, _ground_y(at, corners, step) + high))
	for i in top.size():
		var j := (i + 1) % top.size()
		var side := tone.darkened(0.05 * (i % 3))
		b.tri(foot[i], foot[j], top[i], side)
		b.tri(top[i], foot[j], top[j], side)
		if i > 0 and j != 0:
			b.tri(top[0], top[i], top[j], tone.lightened(0.07))
			b.tri(foot[0], foot[j], foot[i], tone.darkened(0.3))


## What the pointer meets: the hole, and the rocks about it but for the lean of their tops.
static func boxes(variant: int) -> Array[AABB]:
	var all: Array[AABB] = [AABB(Vector3(2, 0, 2), Vector3(28, 1, 28))]
	for row in ROCKS.slice(0, 4):
		var half: Vector2 = row[1] * 0.75
		var low := _turned(row[0], variant) - half
		var bottom := maxf(row[2], 0.0)
		all.append(AABB(Vector3(low.x, bottom, low.y), Vector3(half.x * 2, row[3] - bottom, half.y * 2)))
	return all


## The grounded blocks of the rocks, as {Vector3i block: tone}. Every block connects to the ground.
static func voxels(variant: int, corners := Vector4i.ZERO, step := 0.3) -> Dictionary:
	var there := {}
	for i in ROCKS.size():
		_fill(there, variant, i)
	_seal_back(there, variant)
	_sculpt_back(there, variant)
	_fit_slope(there, variant, corners, step)
	_keep_grounded(there)
	return there


## The rocks as blocks. A block is there where the shape of a rock is, less what its bed stands back.
static func _rocks(b: Blocks, variant: int, corners: Vector4i, step: float) -> void:
	var there := voxels(variant, corners, step)
	# How far the ledge that shades what is under it was raised.
	var ledge_lift := mini(_lift_blocks(4, 2, corners, step), _lift_blocks(11, 2, corners, step))
	for at: Vector3i in there:
		var from := Vector3(at) * BLOCK / 32.0
		var dark := 0.85 if at.y * BLOCK < SUNK else 0.0
		var lift := _lift_blocks(at.x, at.z, corners, step)
		for out in SIDES:
			if there.has(at + out):
				continue
			# Under the ledge there is no light, up to where the rocks in front of it reach.
			var under := out.z > 0 and at.y < 4 + mini(ledge_lift, _lift_blocks(at.x, 6, corners, step)) and at.z < 5 and at.x > 2 and at.x < 13
			var on := Vector2(at.x, at.z) if out.y != 0 else Vector2(at.x + at.z, -at.y)
			var tone := _stone("top" if out.y > 0 else "side", on * BLOCK, there[at]).lerp(DARK, 0.9 if under else dark)
			if out.y > 0 and _mossy(Vector3i(at.x, at.y - lift, at.z), variant):
				tone = MOSS.darkened(0.12 * fposmod(at.x * 0.37 + at.z * 0.61, 1.0))
			_face(b, from, out, tone)


static func _fill(there: Dictionary, variant: int, i: int) -> void:
	var row := ROCKS[i]
	var middle := _turned(row[0], variant)
	var half: Vector2 = row[1]
	var lean := _turned(row[4], variant, 0.0)
	var outline := PackedVector2Array(SPLIT[(i + variant) % 2])
	# The beds of the outcrop lean as its ledge does; a fallen block took its own along.
	var beds := lean / half if i > 3 else _turned(ROCKS[1][4] / ROCKS[1][1], variant, 0.0)
	var centre := middle if i > 3 else _turned(ROCKS[1][0], variant)
	var pad := BLOCK if i < 2 else 0.0
	var x0 := maxi(-1, floori((middle.x - half.x - pad) / BLOCK))
	var x1 := mini(16, ceili((middle.x + half.x + pad) / BLOCK))
	var z0 := maxi(-1, floori((middle.y - half.y - pad) / BLOCK))
	var z1 := mini(16, ceili((middle.y + half.y + pad) / BLOCK))
	var reach := absf(lean.x) + absf(lean.y)
	var y0 := maxi(-11, floori((row[2] - (reach if row[2] > 0.0 else 0.0)) / BLOCK))
	var y1 := mini(9, ceili((row[3] + reach) / BLOCK))
	for x in range(x0, x1 + 1):
		for z in range(z0, z1 + 1):
			var place := (Vector2(x, z) + Vector2(0.5, 0.5)) * BLOCK
			# The faces of the outcrop run on in pieces of two blocks, as those of the walls do.
			var off := (((place / BLOCK / 2.0).floor() + Vector2(0.5, 0.5)) * BLOCK * 2.0 if i < 2 else place) - middle
			if absf(off.x) > half.x or absf(off.y) > half.y:
				continue
			var shift := (off / half).dot(lean)
			for y in range(y0, y1 + 1):
				var up := (y + 0.5) * BLOCK
				var level := up - shift
				if (level if row[2] > 0 else up) < row[2] or level >= row[3]:
					continue
				var high := (up - (place - centre).dot(beds)) / BLOCK / PAIR + LIFTED
				var number := floori(high)
				var soft := high - number > HARD
				var rough := hash(Vector3i(floori((x + number * 3) / 5.0), number * 2 + int(soft), floori((z + number * 2) / 5.0))) % 100 / 100.0
				var back := (DEEP if soft and minf(half.x, half.y) > 5 else 0.5 if soft and i < 4 else 0.0) + (1.0 if rough > 0.6 and minf(half.x, half.y) > 3.4 else 0.0)
				var share := lerpf(1.0, 0.86, clampf((level - row[2]) / (row[3] - row[2]), 0.0, 1.0))
				var within := half * share - Vector2.ONE * back * BLOCK * 0.5
				if within.x < 1.0 or within.y < 1.0 or not Geometry2D.is_point_in_polygon(off / within, outline):
					continue
				var by := hash(number * 7 + int(soft)) % 100 / 100.0
				there[Vector3i(x, y, z)] = 0.58 + 0.08 * by if soft else 0.9 + 0.18 * by


## Strata tone at block `(x, y, z)` along the outcrop's leaning beds.
static func _bed_info(x: int, y: int, z: int, variant: int) -> Array:
	var place := (Vector2(x, z) + Vector2(0.5, 0.5)) * BLOCK
	var beds := _turned(ROCKS[1][4] / ROCKS[1][1], variant, 0.0)
	var centre := _turned(ROCKS[1][0], variant)
	var high := ((y + 0.5) * BLOCK - (place - centre).dot(beds)) / BLOCK / PAIR + LIFTED
	var number := floori(high)
	var soft := high - number > HARD
	var by := hash(number * 7 + int(soft)) % 100 / 100.0
	var tone := 0.58 + 0.08 * by if soft else 0.9 + 0.18 * by
	return [tone, soft, number]


## Seals the inner stone wall behind the dark opening and joins both back corners cleanly into the
## side pillars so no gap reveals the dark pit from behind, without altering the front silhouette.
static func _seal_back(there: Dictionary, variant: int) -> void:
	for mx in range(1, 15):
		var x := 15 - mx if variant & 1 else mx
		# Highest rock already standing at this x behind the opening, so we never raise the silhouette.
		var cap := -1
		for z in range(0, 5):
			for y in range(0, 8):
				if there.has(Vector3i(x, y, z)):
					cap = maxi(cap, y)
		# Inner backing core at z=1..2 behind the dark backdrop (z=4.5..8.2 voxels).
		if mx >= 2 and mx <= 13:
			var core_top := mini(maxi(cap, 3), 4)
			for y in range(-2, core_top + 1):
				for z in [1, 2]:
					var at := Vector3i(x, y, z)
					if not there.has(at) and (y <= 3 or there.has(Vector3i(x, y + 1, z)) or there.has(Vector3i(x, y, z + 1))):
						there[at] = _bed_info(x, y, z, variant)[0]
		# Corner shoulders joining the outcrop to the left (mx=1..3) and right (mx=12..14) pillars.
		var corner_top := 3 if mx <= 3 else (2 if mx >= 12 else -99)
		if corner_top >= 0:
			corner_top = mini(corner_top, maxi(cap, 2))
			for y in range(-2, corner_top + 1):
				for z in [1, 2, 3]:
					var at := Vector3i(x, y, z)
					if not there.has(at):
						there[at] = _bed_info(x, y, z, variant)[0]


## Breaks up the north back face (z=0..1) into stepped horizontal strata matching the front's beds
## instead of one flat vertical wall, while leaving z>=2 and the front silhouette untouched.
static func _sculpt_back(there: Dictionary, variant: int) -> void:
	for mx in range(0, 16):
		var x := 15 - mx if variant & 1 else mx
		for y in range(0, 8):
			var info := _bed_info(x, y, 0, variant)
			var soft: bool = info[1]
			var number: int = info[2]
			var rough := hash(Vector3i(floori((x + number * 3) / 3.0), number * 2 + int(soft), 9)) % 100 / 100.0
			# Step the back inward with height: broad broken foot (y<=1), stepped strata (y=2..3),
			# recessed upper shoulder (y>=4).
			var at0 := Vector3i(x, y, 0)
			if y >= 4:
				there.erase(at0)
				# Carve soft or rough ledges at z=1 only where z=2 seals solidly behind.
				var at1 := Vector3i(x, y, 1)
				if there.has(at1) and there.has(Vector3i(x, y, 2)) and (soft or rough > 0.55):
					there.erase(at1)
			elif y >= 2:
				if mx < 3 or mx > 11 or soft or rough > 0.52:
					there.erase(at0)
				elif not there.has(at0):
					there[at0] = info[0]
			else:
				# Foot courses (y=0..1): stepped broken outline on grass, never a ruler-straight bar.
				var foot_out := mx >= 2 and mx <= 12 and not ((mx == 2 or mx == 12) and (y == 1 or soft))
				if foot_out and (y == 0 or not soft or rough < 0.45):
					there[at0] = info[0]
				else:
					there.erase(at0)
		# Keep underground root under any visible z=0 foot stone, and clear orphaned roots where
		# the foot stone was carved away so no buried rock top pokes flush with the turf border.
		if there.has(Vector3i(x, 0, 0)):
			there[Vector3i(x, -1, 0)] = _bed_info(x, -1, 0, variant)[0]
		else:
			there.erase(Vector3i(x, -1, 0))
			there.erase(Vector3i(x, -2, 0))


## Lifts each rock column onto the sloped terrain and extends solid layered roots down into the
## ground so rocks neither bury into nor float above any walkable slope.
static func _fit_slope(there: Dictionary, variant: int, corners: Vector4i, step: float) -> void:
	var low := mini(mini(corners.x, corners.y), mini(corners.z, corners.w))
	if corners.x == low and corners.y == low and corners.z == low and corners.w == low:
		return
	var cols := {}
	for at: Vector3i in there:
		cols.get_or_add(Vector2i(at.x, at.z), []).append([at.y, there[at]])
	there.clear()
	for col: Vector2i in cols:
		var lift := _lift_blocks(col.x, col.y, corners, step)
		var rows: Array = cols[col]
		var min_y := 999
		var max_y := -999
		for row: Array in rows:
			var y: int = row[0]
			min_y = mini(min_y, y)
			max_y = maxi(max_y, y)
			there[Vector3i(col.x, y + lift, col.y)] = row[1]
		if lift > 0 and min_y <= 0:
			var root_bot := mini(min_y, -2)
			for y in range(root_bot, min_y + lift):
				var key := Vector3i(col.x, y, col.y)
				if not there.has(key):
					there[key] = _bed_info(col.x, y, col.y, variant)[0]
		# A top block that the ground beside it all but buries would show as a thin wedge.
		var highest := -INF
		for corner: Vector2i in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]:
			highest = maxf(highest, _ground_y(Vector2(col + corner) * BLOCK, corners, step))
		if (max_y + lift + 1) * BLOCK < highest + LIFT:
			there.erase(Vector3i(col.x, max_y + lift, col.y))


## Drops any block that a soft bed's carve-out left detached from the grounded rock.
static func _keep_grounded(there: Dictionary) -> void:
	var kept := {}
	var queue: Array[Vector3i] = []
	for at: Vector3i in there:
		if at.y <= 0:
			kept[at] = true
			queue.append(at)
	var head := 0
	while head < queue.size():
		var cur := queue[head]
		head += 1
		for side in SIDES:
			var next := cur + side
			if there.has(next) and not kept.has(next):
				kept[next] = true
				queue.append(next)
	for at: Vector3i in there.keys():
		if not kept.has(at):
			there.erase(at)


static func _mossy(at: Vector3i, variant: int) -> bool:
	if at.y < 1:
		return false
	for i: int in MOSSY:
		var row := ROCKS[i]
		var off: Vector2 = (Vector2(at.x + 0.5, at.z + 0.5) * BLOCK - _turned(row[0], variant) - _turned(MOSSY[i], variant, 0.0)) / (row[1] * 0.5)
		if off.length() < 0.75 + 0.35 * (hash(Vector2i(at.x, at.z)) % 100 / 100.0):
			return true
	return false


## The rock's grain from the laid walls below at a place on their picture [voxels], tinted to the
## surface grey and lit by `tone`.
static func _stone(part: String, on: Vector2, tone: float) -> Color:
	if _pictures.is_empty():
		var look := CaveLook.walls_of(CaveLook.LAID)
		for each: String in ["side", "top"]:
			var image: Image = look[each + "_picture"].get_image()
			if image.is_compressed():
				image.decompress()
			var metres: Vector2 = look[each + "_metres"]
			image.resize(roundi(metres.x * 16), roundi(metres.y * 16), Image.INTERPOLATE_TRILINEAR)
			var wide := image.get_width()
			var high := image.get_height()
			var lumas := PackedFloat32Array()
			lumas.resize(wide * high)
			var total := 0.0
			for y in high:
				for x in wide:
					var px := image.get_pixel(x, y).srgb_to_linear()
					var luma := 0.2126 * px.r + 0.7152 * px.g + 0.0722 * px.b
					lumas[y * wide + x] = luma
					total += luma
			var mean := maxf(total / lumas.size(), 0.001)
			for k in lumas.size():
				lumas[k] /= mean
			var tint := (TOP if each == "top" else SIDE).srgb_to_linear()
			_pictures[each] = [lumas, wide, high, tint]
	var entry: Array = _pictures[part]
	var point := Vector2i((on / BLOCK).floor())
	var grain: float = entry[0][posmod(point.y, entry[2]) * entry[1] + posmod(point.x, entry[1])]
	var tint: Color = entry[3]
	var scale := grain * tone
	return Color(tint.r * scale, tint.g * scale, tint.b * scale).linear_to_srgb()


static func _face(b: Blocks, from: Vector3, out: Vector3i, tone: Color) -> void:
	var size := BLOCK / 32.0
	var middle := from + Vector3.ONE * size * 0.5 + Vector3(out) * size * 0.5
	var u := (Vector3.RIGHT if out.y != 0 else Vector3.UP) * size * 0.5
	var v := Vector3(out).cross(u)
	b.tri(middle - u - v, middle + u + v, middle + u - v, tone)
	b.tri(middle - u - v, middle - u + v, middle + u + v, tone)
