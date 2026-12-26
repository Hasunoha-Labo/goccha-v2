extends RefCounted
## v2's own: the mouth of a small cave. A tilted layered-rock outcrop rises behind and arches over
## a walk-in opening, with fallen blocks to its sides, earth trodden in from the open side, and
## moss where nobody steps. Nothing is cut or stacked. Lengths in voxels, 32 to the cell.
##
## Its opening height is derived from the tallest passage body (WornBody + CharacterParts + stride
## rise) lowered by the tread descent where the body meets the overhang lip, plus a visible gap.
## Its rocks are made of the blocks of the walls below and lie in the same beds (crates/rock Laid),
## brought into a neutral stone grey for daylight above ground (#291).

const CaveLook := preload("res://explore/cave/cave_look.gd")
const Blocks := preload("res://explore/v1_look/blocks.gd")
const StairView := preload("res://explore/stair_view.gd")
const WornBody := preload("res://actor/worn_body.gd")
const CharacterParts := preload("res://actor/character_parts.gd")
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
## Surrounding solid rock cells covered by the hillside outcrop around the mouth cell (0, 0).
## Matches crates/sim/src/explore/surface/mouths.rs OUTCROP.
const OUTCROP_CELLS: Array[Vector2i] = [
	Vector2i(-1, -2), Vector2i(0, -2), Vector2i(1, -2),
	Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1),
	Vector2i(-1, 0), Vector2i(1, 0),
]
## Overhang lip [voxels from north edge], forward reach of head/hat ahead of feet [voxels],
## stride rise on steps over rest height [voxels], and minimum visible headroom gap [voxels].
const OVERHANG_LIP_VOX := 11.0
const HEAD_REACH_VOX := 11.0
const STRIDE_RISE_VOX := 2.5
const HEADROOM_GAP_VOX := 3.0
## The edge the ground broke off along, from the north-west round, and tufts that hang over it.
const EDGE: Array[Vector2] = [Vector2(4, 2), Vector2(15, 1.5), Vector2(28, 2.2), Vector2(28.6, 12), Vector2(26.8, 21),
	Vector2(27.4, 26.4), Vector2(21, 29.2), Vector2(13.6, 28.2), Vector2(7.4, 29.6), Vector2(3.8, 26), Vector2(5.2, 18), Vector2(3.4, 10)]
const TUFTS: Array[Vector2] = [Vector2(26.6, 28.4), Vector2(10.6, 29.4), Vector2(4.4, 21.6)]
const TREADS := 5
## Deep cavern throat rear block (`z = THROAT_BACK`) and flared portal width (`x in [x, y)`).
const THROAT_BACK := -7
const PORTAL_X := Vector2i(-5, 21)
## Below this a rock is out of the light, and inside the arch everything darkens into the hole.
const SUNK := -2.5
## A block's length, the rock's share of a pair of beds that is hard, and how high a pair is [blocks].
const BLOCK := 2.0
const PAIR := 5.35
const HARD := 0.7
## How far the beds are pushed up, so that a soft one is worn out under the overhang [blocks].
const LIFTED := -0.1
const DEEP := 2.0
const SIDES: Array[Vector3i] = [Vector3i.LEFT, Vector3i.RIGHT, Vector3i.FORWARD, Vector3i.BACK, Vector3i.UP, Vector3i.DOWN]

static var _tallest_body_cache := -1.0
static var _pictures := {}
static var _brinks := {}
static var _outcrop_base := {}
static var _voxels_cache := {}
## Packed 3D grid dimensions covering x in [-16..31], y in [-12..35], z in [-32..15].
const _GX := 16
const _GY := 12
const _GZ := 32
const _GS := 48
const _GS2 := _GS * _GS


## Tallest passage body height in motion [voxels], read directly from WornBody and CharacterParts
## (every non-held look/headgear/horns/hair part) plus stride rise on steps. Every pursuing
## surface/cave creature (iron_beetle, cave_bat, lizard_lancer, shadow_hound, slime) is shorter.
static func tallest_body_vox() -> float:
	if _tallest_body_cache > 0.0:
		return _tallest_body_cache
	var doc := WornBody.data()
	var vox := float(doc.voxel_size)
	var top_z := 0
	for look: Dictionary in (doc.looks as Dictionary).values():
		var flat: Array = look.cells
		for i in range(2, flat.size(), 5):
			top_z = maxi(top_z, int(flat[i]))
	var cat := CharacterParts.catalog()
	for group: String in cat.parts:
		for row: Dictionary in cat.parts[group]:
			if row.has("held"):
				continue
			var part := CharacterParts.part(row.id)
			for cell: Vector3i in (part.cells as Dictionary):
				top_z = maxi(top_z, cell.z)
	var rest_vox := float(top_z + 1) * (vox * 32.0)
	_tallest_body_cache = rest_vox + STRIDE_RISE_VOX
	return _tallest_body_cache


## Tread height [voxels relative to lowest corner] where feet stand as the front of the head/hat
## reaches the overhang lip (`OVERHANG_LIP_VOX`).
static func _lip_step_y_vox() -> float:
	var z_foot := OVERHANG_LIP_VOX + HEAD_REACH_VOX
	return StairView.surface("down", Vector2(0.0, z_foot / 32.0 - 0.575)) * 32.0 + LIFT


## Minimum clear opening height under the rock arch [voxels], derived from tallest_body_vox(),
## the step drop at the overhang lip, and a visible headroom gap. On south-up slopes (where the
## walker approaches from higher southern ground), adds the south-to-arch slope rise so tall
## headgear and forward-carried weapons stay clear on all 19 walkable slopes.
static func opening_clear_vox(corners := Vector4i.ZERO, step := 0.3) -> float:
	var raw := tallest_body_vox() + _lip_step_y_vox() + HEADROOM_GAP_VOX
	var base_clear := ceilf(raw / BLOCK) * BLOCK
	var south_rise := float((corners.z + corners.w) - (corners.x + corners.y)) * 0.5 * step * 32.0
	if south_rise > 0.0:
		base_clear += ceilf((south_rise * 0.45) / BLOCK) * BLOCK
	return base_clear


static func build(b: Blocks, variant: int, turf: Color, corners := Vector4i.ZERO, step := 0.3) -> void:
	_way_down(b)
	_edge(b, variant, turf, corners, step)
	var there := voxels(variant, corners, step)
	_dark_backdrop(b, there, corners, step)
	_emit_rocks(b, there, variant, turf, corners, step)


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


## Exact tread dimensions shared with CaveStair inside the cave.
const TREAD_START := 27.68 / 32.0
const TREAD_DEPTH := 4.61 / 32.0
const TREAD_RISER := 0.115
const TREAD_HALF_W := 11.2 / 32.0
const CORRIDOR_HALF_W := 0.40


static func _top_tread_y() -> float:
	return StairView.surface("down", Vector2(0, 27.68 / 32.0 - 0.575)) * 32.0 + LIFT


## Exact drawn walkable surface under world point `foot` in a cave_mouth cell (turf on the outer
## border, earth ramp along the south bank on slopes, and the 5 trodden treads going down).
## Returns {y, stair, tread_z, grade} where grade = dy/dz (+0.799: descends toward -Z).
static func foot_info(cell: Vector2i, foot: Vector3, variant: int, corners: Vector4i, step: float) -> Dictionary:
	var low := mini(mini(corners.x, corners.y), mini(corners.z, corners.w))
	var base := low * step
	var u := clampf(foot.x - cell.x, 0.0, 1.0)
	var v := clampf(foot.z - cell.y, 0.0, 1.0)
	var ground_y := base + _ground_y(Vector2(u * 32.0, v * 32.0), corners, step) / 32.0
	var flip := variant & 1
	if not _brinks.has(flip):
		var poly := PackedVector2Array()
		for at in EDGE:
			poly.append(_turned(at, flip))
		_brinks[flip] = poly
	var brink: PackedVector2Array = _brinks[flip]
	if not Geometry2D.is_point_in_polygon(Vector2(u * 32.0, v * 32.0), brink):
		return {"y": ground_y, "stair": false, "tread_z": NAN, "grade": 0.0}
	var top_y := base + _top_tread_y() / 32.0
	# South earth bank sloping down from the broken turf edge (~28.8 vox) onto the top tread (~26.0 vox).
	if v > 26.0 / 32.0:
		var edge_v := 28.8 / 32.0
		var share := clampf((v - 26.0 / 32.0) / (edge_v - 26.0 / 32.0), 0.0, 1.0)
		var bank_y := lerpf(top_y, ground_y, share)
		var bank_grade := (ground_y - top_y) / (edge_v - 26.0 / 32.0)
		return {
			"y": bank_y,
			"stair": share < 0.85,
			"tread_z": cell.y + TREAD_START - 0.5 * TREAD_DEPTH,
			"grade": maxf(bank_grade, TREAD_RISER / TREAD_DEPTH * 0.5),
		}
	var bottom_v := TREAD_START - TREAD_DEPTH * TREADS
	if absf(u - 0.5) <= CORRIDOR_HALF_W and v >= bottom_v - 0.08:
		var idx := clampi(floori((TREAD_START - v) / TREAD_DEPTH), 0, TREADS - 1)
		var z_vox := 27.68 - 4.61 * idx
		var tread_y := base + (StairView.surface("down", Vector2(0, z_vox / 32.0 - 0.575)) * 32.0 + LIFT) / 32.0
		var tread_z := cell.y + TREAD_START - (idx + 0.5) * TREAD_DEPTH
		return {
			"y": tread_y,
			"stair": true,
			"tread_z": tread_z,
			"grade": TREAD_RISER / TREAD_DEPTH,
		}
	return {"y": base + StairView.surface("down", Vector2(u - 0.5, v - 0.5)) + LIFT / 32.0, "stair": false, "tread_z": NAN, "grade": 0.0}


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
			var steep := clampf((minf(ga, gc) - top_0) / 8.0, 0.0, 1.0)
			var ramp := EARTH.lerp(SOIL, steep).darkened(0.04 * (i % 3))
			b.tri(_at(a, ga), _at(c, gc), _at(in_a, top_0), ramp)
			b.tri(_at(c, gc), _at(in_c, top_0), _at(in_a, top_0), ramp)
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


## What the pointer meets: the hole, and tight boxes around the hillside rock outcrop.
static func boxes(variant: int) -> Array[AABB]:
	var all: Array[AABB] = [AABB(Vector3(2, 0, 2), Vector3(28, 1, 28))]
	var there := voxels(variant)
	var back_min := Vector3(INF, INF, INF)
	var back_max := Vector3(-INF, -INF, -INF)
	var west_min := Vector3(INF, INF, INF)
	var west_max := Vector3(-INF, -INF, -INF)
	var east_min := Vector3(INF, INF, INF)
	var east_max := Vector3(-INF, -INF, -INF)
	for at: Vector3i in there:
		if at.y < 0:
			continue
		var lo := Vector3(at.x, at.y, at.z) * BLOCK
		var hi := lo + Vector3.ONE * BLOCK
		if at.z <= 5:
			back_min = back_min.min(lo)
			back_max = back_max.max(hi)
		elif at.x <= -1:
			west_min = west_min.min(lo)
			west_max = west_max.max(hi)
		elif at.x >= 16:
			east_min = east_min.min(lo)
			east_max = east_max.max(hi)
	for pair: Array in [[back_min, back_max], [west_min, west_max], [east_min, east_max]]:
		if is_finite((pair[0] as Vector3).x):
			all.append(AABB(pair[0], (pair[1] as Vector3) - (pair[0] as Vector3)))
	return all


## The grounded blocks of the hillside rock outcrop (~3 cells wide x 2.3 cells deep:
## x in [-15..30], z in [-22..13]), as {Vector3i block: tone}. Every block connects to the ground.
static func voxels(variant: int, corners := Vector4i.ZERO, step := 0.3) -> Dictionary:
	var low := mini(mini(corners.x, corners.y), mini(corners.z, corners.w))
	var rel := corners - Vector4i(low, low, low, low)
	var vkey := "%d:%d,%d,%d,%d:%.4f" % [variant & 1, rel.x, rel.y, rel.z, rel.w, step]
	if _voxels_cache.has(vkey):
		return _voxels_cache[vkey]
	var clear := opening_clear_vox(rel, step)
	var clear_blocks := int(roundf(clear / BLOCK))
	var flip_key := (variant & 1) + clear_blocks * 2
	if not _outcrop_base.has(flip_key):
		_outcrop_base[flip_key] = _build_outcrop_base(variant & 1, clear_blocks)
	var there: Dictionary = _outcrop_base[flip_key]
	if rel != Vector4i.ZERO:
		there = there.duplicate()
		_fit_slope(there, variant, rel, step)
	_voxels_cache[vkey] = there
	return there


static func _build_outcrop_base(variant: int, clear_blocks: int) -> Dictionary:
	var there := {}
	var flip := (variant & 1) != 0
	# Peak ~1.31 m over the west-central throat, tapering asymmetrically into tilted ledges.
	var peak_y := float(clear_blocks + 6)
	# 1. Build 6 bold overlapping tilted rock strata slabs/shelves (real layered outcrop mass,
	#    never a smooth symmetrical dome or a boxy lintel pasted onto a mound).
	#    Each row: [center (mx, z), half (hx, hz), top_y, dip (dx, dz), poly_idx]
	var slabs: Array[Array] = [
		# Broad low bedrock skirt merging into the grass all around (-15..30, -22..12)
		[Vector2(7.5, -5.0), Vector2(22.5, 16.5), 4.2, Vector2(-1.4, 0.8), 0],
		# Second lower bench extending back-north and wrapping both flanks
		[Vector2(7.5, -4.5), Vector2(19.5, 14.5), 8.4, Vector2(-1.8, 1.2), 1],
		# Mid-height stratified ridge forming thick solid west & east cave shoulders
		[Vector2(7.2, -3.0), Vector2(16.5, 12.0), 13.4, Vector2(-2.2, 1.8), 0],
		# Upper hillside shoulder bed dipping gently toward the back-north and east
		[Vector2(7.0, -2.0), Vector2(14.0, 10.2), float(clear_blocks + 2.5), Vector2(-2.4, 2.0), 1],
		# Main overhanging cap rock bed arching over the portal and dipping back into the rise
		[Vector2(6.6, -0.2), Vector2(11.8, 8.2), float(clear_blocks + 4.8), Vector2(-2.6, 2.4), 0],
		# Asymmetric fractured crest slab on the west-central crown
		[Vector2(4.4, -1.2), Vector2(7.8, 5.8), peak_y, Vector2(-2.0, 1.4), 1],
	]
	var col_top := {}
	var col_rim := {}
	for s_idx in slabs.size():
		var sl: Array = slabs[s_idx]
		var mid: Vector2 = sl[0]
		var half: Vector2 = sl[1]
		var top_y: float = sl[2]
		var dip: Vector2 = sl[3]
		var poly := PackedVector2Array(SPLIT[(s_idx + variant) % 2])
		var mx0 := maxi(-15, floori(mid.x - half.x))
		var mx1 := mini(30, ceili(mid.x + half.x))
		var z0 := maxi(-22, floori(mid.y - half.y))
		var z1 := mini(13, ceili(mid.y + half.y))
		for mx in range(mx0, mx1 + 1):
			var x := (15 - mx) if flip else mx
			for z in range(z0, z1 + 1):
				# Keep south meadow approach corridor in front of the mouth open.
				if mx >= 0 and mx <= 15 and z >= 8:
					continue
				# Taper forward flanking wings cleanly beside the pit approach.
				if z > 6 and mx >= -3 and mx <= 18 and s_idx >= 3:
					continue
				var off := Vector2(float(mx) + 0.5, float(z) + 0.5) - mid
				# Quantize contour onto coarse 2-block fracture steps so edges read as cleaved
				# rock slabs instead of noisy 1-voxel staircase dithering.
				var coarse := (off / 2.0).floor() * 2.0 + Vector2(1.0, 1.0)
				if absf(coarse.x) > half.x or absf(coarse.y) > half.y:
					continue
				var norm := Vector2(coarse.x / half.x, coarse.y / half.y)
				if not Geometry2D.is_point_in_polygon(norm, poly):
					continue
				# Gentle natural bevel toward the slab rim + bedding dip across the outcrop.
				var nlen := norm.length()
				var rim := clampf(1.0 - nlen * 0.22, 0.72, 1.0)
				var shift := (off / half).dot(dip)
				var h_top := int(floorf(top_y * rim + shift))
				if z > 4 and (mx < 0 or mx > 15):
					var side_d := float(-1 - mx) if mx < 0 else float(mx - 16)
					var wing_cap := int(roundf(float(clear_blocks + 2) * clampf(1.0 - float(z - 4) / 9.5, 0.0, 1.0) * clampf(1.0 - side_d / 14.0, 0.20, 1.0)))
					h_top = mini(h_top, maxi(wing_cap, 1))
				if h_top < 0:
					continue
				var key := Vector2i(x, z)
				if not col_top.has(key) or h_top > int(col_top[key]):
					col_top[key] = h_top
					col_rim[key] = nlen > 0.78
	for key: Vector2i in col_top:
		var x := key.x
		var z := key.y
		var mx := (15 - x) if flip else x
		var h_top: int = col_top[key]
		var on_rim: bool = col_rim[key]
		var y_lo := -2 if (mx >= -3 and mx <= 18 and z >= -5 and z <= 13) else -1
		for y in range(y_lo, h_top + 1):
			var info := _bed_info(x, y, z, variant)
			if y >= 2 and y == h_top and info[1] and on_rim:
				continue
			there[Vector3i(x, y, z)] = info[0]
	# 2. Scatter grounded talus blocks & low buried stones framing the approach and outer flanks,
	#    clear of the flared approach corridor for wide two-handed polearms (#414).
	var boulders: Array[Array] = [
		[Vector2i(-10, 9), Vector2i(2, 2), 3],
		[Vector2i(-9, 12), Vector2i(1, 2), 2],
		[Vector2i(24, 8), Vector2i(2, 2), 3],
		[Vector2i(23, 12), Vector2i(1, 2), 2],
		[Vector2i(-12, -2), Vector2i(2, 2), 2],
		[Vector2i(25, -4), Vector2i(2, 2), 2],
		[Vector2i(6, -20), Vector2i(3, 2), 2],
	]
	for bld: Array in boulders:
		var bc: Vector2i = bld[0]
		var bh: Vector2i = bld[1]
		var bt: int = bld[2]
		for dz in range(-bh.y, bh.y + 1):
			for dx in range(-bh.x, bh.x + 1):
				if absf(float(dx)) / float(bh.x + 1) + absf(float(dz)) / float(bh.y + 1) > 1.25:
					continue
				var mx := bc.x + dx
				var x := (15 - mx) if flip else mx
				var z := bc.y + dz
				var top := maxi(0, bt - int(absf(float(dx)) * 0.5 + absf(float(dz)) * 0.5))
				for y in range(-1, top + 1):
					var at := Vector3i(x, y, z)
					if not there.has(at):
						there[at] = _bed_info(x, y, z, variant)[0]
	# 3. Guarantee solid rock shoulders supporting both sides of the flared arch (`mx = -9..-6`
	#    west, `mx = 21..24` east) and an irregular cleaved overhanging brow over the portal
	#    (stepping back naturally toward the east shoulder so it never reads as a concrete slab).
	for side_pair: Array in [[-9, -6, 1], [21, 24, -1]]:
		var m0: int = side_pair[0]
		var m1: int = side_pair[1]
		var is_west: bool = int(side_pair[2]) > 0
		for mx in range(m0, m1 + 1):
			var x := (15 - mx) if flip else mx
			var dist := (m1 - mx) if is_west else (mx - m0)
			for z in range(-8, 6):
				var z_drop := maxi(0, z - 2) * (1 if is_west else 2)
				var top := clear_blocks + (2 if is_west else 1) - dist - z_drop
				if z == 5 and dist >= 2:
					continue
				for y in range(-2, maxi(1, top) + 1):
					var at := Vector3i(x, y, z)
					if not there.has(at):
						there[at] = _bed_info(x, y, z, variant)[0]
	for mx in range(-6, 22):
		var x := (15 - mx) if flip else mx
		var tilt := roundi((6.0 - float(mx)) / 11.0 * 1.8)
		var y_base := maxi(clear_blocks, clear_blocks + tilt)
		var front_z := 7 if (mx >= 0 and mx <= 8) else (6 if (mx >= -4 and mx <= 15) else 5)
		for z in range(-8, front_z + 1):
			var y_lo := y_base + (2 if z >= 7 else (1 if z == 6 else 0))
			var rough_h := 1 if (hash(Vector2i(floori(float(mx) / 2.0), floori(float(z) / 2.0))) % 3 == 0) else 0
			var thick := (2 if z >= 6 else 3) + (rough_h if (z <= 5 and mx >= 0 and mx <= 12) else 0)
			for y in range(y_lo, y_lo + thick):
				var at := Vector3i(x, y, z)
				if not there.has(at):
					there[at] = _bed_info(x, y, z, variant)[0]
	# 4. Carve the deep, flared arched cavern opening (`z = -7..15`):
	#    - Deep throat (`z = -7..-2`, `x = -2..17`) clears forward-carried weapons upright and crouched.
	#    - Flared front portal (`z = -1..7`, `x = -5..20` torso/weapon flare, `x = -6..21` low
	#      approach apron) clears wide two-handed weapons upright and crouched across all 19
	#      walkable slopes while curving into an asymmetric arch overhead.
	for z in range(THROAT_BACK, 16):
		var ceil_y := clear_blocks + (2 if z >= 7 else (1 if z == 6 else 0))
		for x in range(-6, 22):
			var col_ceil := ceil_y
			if x == -6 or x == 21:
				if z < -2:
					continue
				col_ceil = 6 if z <= 7 else clear_blocks + 12
			elif x == -5 or x == 20:
				if z < -2:
					continue
				col_ceil = ceil_y if z >= -1 else 6
			elif x == -4 or x == 19:
				if z < -2:
					continue
				col_ceil = ceil_y if z >= -1 else 6
			elif x == -3 or x == 18:
				if z < -3:
					continue
				col_ceil = ceil_y if z >= -2 else 6
			elif x == -2 or x == 17:
				if z < -5:
					continue
				col_ceil = ceil_y if z >= -3 else 6
			elif x == -1 or x == 16:
				col_ceil = (ceil_y - 2) if z <= 5 else ceil_y + 12
			elif x == 0 or x == 15:
				col_ceil = mini(ceil_y, clear_blocks - 1) if z <= 5 else ceil_y + 12
			elif x == 1 or x == 14:
				col_ceil = mini(ceil_y, clear_blocks - 1) if z <= 4 else ceil_y
			for y in range(-12, col_ceil):
				there.erase(Vector3i(x, y, z))
	# Clear sky over south approach corridor (`z >= 8, x = -4..19`).
	for z in range(8, 16):
		for x in range(-4, 20):
			for y in range(-12, clear_blocks + 26):
				there.erase(Vector3i(x, y, z))
	# Solid rock seals behind the deep cavern throat (`z = -10..-8`) so zero dark/light ever leaks,
	# matching each column's arch ceiling so no seal block protrudes above the sloping back.
	for x in range(-2, 18):
		var arch_top := clear_blocks
		if x == -2 or x == 17:
			arch_top = 6
		elif x == -1 or x == 16:
			arch_top = clear_blocks - 2
		elif x == 0 or x == 15:
			arch_top = clear_blocks - 1
		elif x == 1 or x == 14:
			arch_top = clear_blocks - 1
		for z in [-10, -9, -8]:
			var seal_top := arch_top + (0 if z >= -9 else -2)
			for y in range(-2, maxi(seal_top, 0) + 1):
				var at := Vector3i(x, y, z)
				if not there.has(at):
					there[at] = _bed_info(x, y, z, variant)[0]
	_keep_grounded(there)
	return there


## Deep dark cavern interior & cave-throat floor:
## - Emits the recessed dark backdrop inside the solid rock envelope (`x = -1..16`, `z = -7` blocks),
##   clipped cleanly under the ceiling so it never pokes through the rear slope.
## - Covers the recessed cavern floor (`z = -7..+2` blocks) and inner pit-rim grass margins with
##   upward-facing dark trodden cave earth so zero bright meadow lawn shows inside the cave mouth.
static func _dark_backdrop(b: Blocks, there: Dictionary, corners: Vector4i, step: float) -> void:
	var z := float(THROAT_BACK) * BLOCK / 32.0 + 0.02
	var y_pit := -20.5 / 32.0
	for x in range(-1, 17):
		var lift := _lift_blocks(clampi(x, 0, 15), 0, corners, step)
		var y_mid := (float(lift) * BLOCK + 0.4) / 32.0
		var y_roof := 999
		for tz in [-7, -6, -4, 0]:
			for y in range(lift + 4, lift + 40):
				if there.has(Vector3i(x, y, tz)):
					y_roof = mini(y_roof, y)
					break
		if y_roof == 999:
			continue
		var x0 := float(x) * BLOCK / 32.0
		var x1 := float(x + 1) * BLOCK / 32.0
		var y1 := (float(y_roof) * BLOCK + 0.04) / 32.0
		b.tri(Vector3(x0, y_pit, z), Vector3(x1, y_mid, z), Vector3(x1, y_pit, z), DARK)
		b.tri(Vector3(x0, y_pit, z), Vector3(x0, y_mid, z), Vector3(x1, y_mid, z), DARK)
		b.tri(Vector3(x0, y_mid, z), Vector3(x1, y1, z), Vector3(x1, y_mid, z), DARK)
		b.tri(Vector3(x0, y_mid, z), Vector3(x0, y1, z), Vector3(x1, y1, z), DARK)
	# Upward-facing (+Y normal in Godot CW winding: NW -> NE -> SE, NW -> SE -> SW) dark cave-throat
	# floor apron covering all bright meadow grass inside the recessed cavern & around inner steps.
	var g0 := _ground_y(Vector2(16.0, 2.0), corners, step) / 32.0
	var floor_y := g0 + 0.016
	var fl_dark := DARK
	var fl_mid := EARTH.lerp(DARK, 0.78)
	var x_w := -2.0 * BLOCK / 32.0
	var x_e := 18.0 * BLOCK / 32.0
	var z_back := float(THROAT_BACK) * BLOCK / 32.0
	var z_lip := 2.6 / 32.0
	b.tri(Vector3(x_w, floor_y, z_back), Vector3(x_e, floor_y, z_back), Vector3(x_e, floor_y, z_lip), fl_dark)
	b.tri(Vector3(x_w, floor_y, z_back), Vector3(x_e, floor_y, z_lip), Vector3(x_w, floor_y, z_lip), fl_dark)
	# South-facing vertical skirt dropping from the throat floor lip down into the pit's north wall.
	b.tri(Vector3(x_w, y_pit, z_lip), Vector3(x_e, floor_y, z_lip), Vector3(x_e, y_pit, z_lip), DARK)
	b.tri(Vector3(x_w, y_pit, z_lip), Vector3(x_w, floor_y, z_lip), Vector3(x_e, floor_y, z_lip), DARK)
	# Cover the narrow west & east grass strips inside the arch beside the inner steps (`z = 2.6..16` vox).
	for side_pair: Array in [[x_w, 5.2 / 32.0], [26.8 / 32.0, x_e]]:
		var sx0: float = side_pair[0]
		var sx1: float = side_pair[1]
		var z_front := 16.0 / 32.0
		b.tri(Vector3(sx0, floor_y, z_lip), Vector3(sx1, floor_y, z_lip), Vector3(sx1, floor_y, z_front), fl_mid)
		b.tri(Vector3(sx0, floor_y, z_lip), Vector3(sx1, floor_y, z_front), Vector3(sx0, floor_y, z_front), fl_mid)


## Emits outcrop blocks with deep cavern shading strictly inside the roofed, back-sealed throat
## (never darkening exterior back or side slopes), plus cohesive meadow turf and moss creeping
## up the rear hillside while bare grey rock ledges break cleanly through.
static func _emit_rocks(b: Blocks, there: Dictionary, variant: int, turf: Color, corners: Vector4i, step: float) -> void:
	var clear_blocks := int(roundf(opening_clear_vox(corners, step) / BLOCK))
	var flip := (variant & 1) != 0
	var lifts := PackedInt32Array()
	lifts.resize(256)
	for cz in 16:
		for cx in 16:
			lifts[cz * 16 + cx] = _lift_blocks(cx, cz, corners, step)
	var present := PackedByteArray()
	present.resize(_GS * _GS2)
	var all_in := true
	for at: Vector3i in there:
		var ix := at.x + _GX
		var iy := at.y + _GY
		var iz := at.z + _GZ
		if ix >= 0 and ix < _GS and iy >= 0 and iy < _GS and iz >= 0 and iz < _GS:
			present[iy * _GS2 + iz * _GS + ix] = 1
		else:
			all_in = false
	var st: SurfaceTool = b._tool(false)
	var b_off := Vector3.UP * b.base
	var f_size := BLOCK / 32.0
	var f_half := f_size * 0.5
	var f_c0: Array[Vector3] = []
	var f_c1: Array[Vector3] = []
	var f_c2: Array[Vector3] = []
	var f_c3: Array[Vector3] = []
	var f_norm: Array[Vector3] = []
	for out in SIDES:
		var n := Vector3(out)
		var m := Vector3.ONE * f_half + n * f_half
		var u := (Vector3.RIGHT if out.y != 0 else Vector3.UP) * f_half
		var v := n.cross(u)
		f_c0.append(m - u - v)
		f_c1.append(m + u + v)
		f_c2.append(m + u - v)
		f_c3.append(m - u + v)
		f_norm.append(n)
	for at: Vector3i in there:
		var from := Vector3(at) * f_size + b_off
		var lift := lifts[clampi(at.z, 0, 15) * 16 + clampi(at.x, 0, 15)]
		var local_y := at.y - lift
		var mx := (15 - at.x) if flip else at.x
		var dark := 0.85 if at.y * BLOCK < SUNK else 0.0
		var ax := at.x + _GX
		var ay := at.y + _GY
		var az := at.z + _GZ
		var bed_tone: float = there[at]
		for si in 6:
			var out: Vector3i = SIDES[si]
			var nx := ax + out.x
			var ny := ay + out.y
			var nz := az + out.z
			if all_in:
				if nx >= 0 and nx < _GS and ny >= 0 and ny < _GS and nz >= 0 and nz < _GS \
						and present[ny * _GS2 + nz * _GS + nx] != 0:
					continue
			elif there.has(at + out):
				continue
			# Cavern depth shadow only on faces opening into the carved, roofed, back-sealed
			# tunnel cavity (`out.z >= 0`, `nxt.z in -7..7`, `nxt.x in -4..19`); north-facing and
			# exterior back/side slopes stay in full daylight stone colour from every direction.
			var shade_dark := dark
			var nxt := at + out
			var in_cavity := out.z >= 0 and nxt.x >= -4 and nxt.x <= 19 and nxt.z >= -7 and nxt.z <= 7 \
					and (nxt.y - lift) < clear_blocks + 2
			if in_cavity:
				var roof_over := false
				var sealed_behind := false
				if all_in:
					var r0 := lift + clear_blocks + _GY
					var c_xz := nz * _GS + nx
					for ry in [r0, r0 + 1, r0 + 2]:
						if ry >= 0 and ry < _GS and present[ry * _GS2 + c_xz] != 0:
							roof_over = true
							break
					if ny >= 0 and ny < _GS:
						var y_base := ny * _GS2 + nx
						sealed_behind = present[y_base + (-8 + _GZ) * _GS] != 0 or present[y_base + (-9 + _GZ) * _GS] != 0
				else:
					roof_over = there.has(Vector3i(nxt.x, lift + clear_blocks, nxt.z)) \
							or there.has(Vector3i(nxt.x, lift + clear_blocks + 1, nxt.z)) \
							or there.has(Vector3i(nxt.x, lift + clear_blocks + 2, nxt.z))
					sealed_behind = there.has(Vector3i(nxt.x, nxt.y, -8)) or there.has(Vector3i(nxt.x, nxt.y, -9))
				if out.y <= 0 and roof_over and sealed_behind and nxt.z <= 1 and (nxt.y - lift) < clear_blocks:
					shade_dark = 0.92
				elif out.y < 0 and nxt.z <= 4 and local_y >= clear_blocks - 2 and sealed_behind:
					shade_dark = 0.74
				elif out.y < 0 and nxt.z <= 7 and local_y >= clear_blocks - 1:
					shade_dark = 0.54
				elif ((out.x > 0 and at.x <= 1) or (out.x < 0 and at.x >= 14)) and nxt.z <= 5 \
						and (nxt.y - lift) < clear_blocks and roof_over and sealed_behind:
					shade_dark = lerpf(0.78, 0.36, clampf(float(nxt.z) / 5.0, 0.0, 1.0))
			var on := Vector2(at.x, at.z) if out.y != 0 else Vector2(at.x + at.z, -at.y)
			var tone := _stone("top" if out.y > 0 else "side", on * BLOCK, bed_tone).lerp(DARK, shade_dark)
			# Cohesive turf & moss creeping organically up the back hillside & lower shoulders
			# (using smooth low-frequency patches so it reads as real grass-grown earth over rock,
			# never noisy single-voxel green speckles).
			if out.y > 0 and local_y >= 0:
				var patch := 0.5 + 0.5 * sin(float(at.x) * 0.31 + float(at.z) * 0.27 + float(variant)) * cos(float(at.x) * 0.19 - float(at.z) * 0.37)
				# Continuous turf blanket creeping up from the back-north and far sides.
				var rear_reach := -5.0 + 3.5 * patch + float(maxi(0, 10 - local_y)) * 0.35
				var on_back_turf := float(at.z) <= rear_reach and local_y <= 15
				var on_side_turf := (mx <= -7 or mx >= 22) and at.z <= 5 and local_y <= 6 and patch > 0.35
				# Rich moss cushions on sunlit upper flat shelves and crown hollows.
				var on_crown_moss := local_y >= clear_blocks and at.z >= -9 and at.z <= 4 and mx >= -3 and mx <= 16 and patch > 0.54
				var on_ledge_moss := (at.z <= -2 or mx <= -2 or mx >= 17) and local_y >= 3 and local_y <= clear_blocks and patch > 0.62
				if on_back_turf or on_side_turf:
					var m := clampf((float(local_y) - 6.0) / 10.0, 0.0, 0.45)
					tone = turf.lerp(MOSS, m).darkened(0.06 * fposmod(at.x * 0.29 + at.z * 0.43, 1.0))
				elif on_crown_moss or on_ledge_moss:
					tone = MOSS.darkened(0.10 * fposmod(at.x * 0.37 + at.z * 0.61, 1.0))
			var p0 := from + f_c0[si]
			var p1 := from + f_c1[si]
			st.set_normal(f_norm[si])
			st.set_color(tone)
			st.add_vertex(p0)
			st.add_vertex(p1)
			st.add_vertex(from + f_c2[si])
			st.add_vertex(p0)
			st.add_vertex(from + f_c3[si])
			st.add_vertex(p1)


## Strata tone at block `(x, y, z)` along the outcrop's leaning beds.
static func _bed_info(x: int, y: int, z: int, variant: int) -> Array:
	var place := (Vector2(x, z) + Vector2(0.5, 0.5)) * BLOCK
	var roof_half := Vector2(15.0, 7.6)
	var roof_mid := Vector2(15.0, 7.6)
	var beds := _turned(Vector2(-3.0, 2.2) / roof_half, variant, 0.0)
	var centre := _turned(roof_mid, variant)
	var high := ((y + 0.5) * BLOCK - (place - centre).dot(beds)) / BLOCK / PAIR + LIFTED
	var number := floori(high)
	var soft := high - number > HARD
	var by := hash(number * 7 + int(soft)) % 100 / 100.0
	var tone := 0.58 + 0.08 * by if soft else 0.9 + 0.18 * by
	return [tone, soft, number]


## Lifts each rock column onto the sloped terrain and extends solid layered roots down into the
## ground so rocks neither bury into nor float above any walkable slope.
static func _fit_slope(there: Dictionary, variant: int, corners: Vector4i, step: float) -> void:
	var low := mini(mini(corners.x, corners.y), mini(corners.z, corners.w))
	if corners.x == low and corners.y == low and corners.z == low and corners.w == low:
		return
	var lifts := PackedInt32Array()
	lifts.resize(256)
	var highests := PackedFloat32Array()
	highests.resize(256)
	for cz in 16:
		for cx in 16:
			var ci := cz * 16 + cx
			lifts[ci] = _lift_blocks(cx, cz, corners, step)
			var hi := -INF
			for corner: Vector2i in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]:
				hi = maxf(hi, _ground_y(Vector2(cx + corner.x, cz + corner.y) * BLOCK, corners, step))
			highests[ci] = hi
	var col_min := PackedInt32Array()
	col_min.resize(_GS2)
	col_min.fill(999)
	var col_max := PackedInt32Array()
	col_max.resize(_GS2)
	col_max.fill(-999)
	var shifted := {}
	for at: Vector3i in there:
		var ci := clampi(at.z, 0, 15) * 16 + clampi(at.x, 0, 15)
		var lift := lifts[ci]
		shifted[Vector3i(at.x, at.y + lift, at.z)] = there[at]
		var ix := at.x + _GX
		var iz := at.z + _GZ
		if ix >= 0 and ix < _GS and iz >= 0 and iz < _GS:
			var col_i := iz * _GS + ix
			if at.y < col_min[col_i]:
				col_min[col_i] = at.y
			if at.y > col_max[col_i]:
				col_max[col_i] = at.y
	for iz in _GS:
		var z := iz - _GZ
		var cz := clampi(z, 0, 15) * 16
		for ix in _GS:
			var col_i := iz * _GS + ix
			var min_y := col_min[col_i]
			if min_y == 999:
				continue
			var x := ix - _GX
			var ci := cz + clampi(x, 0, 15)
			var lift := lifts[ci]
			if lift > 0 and min_y <= 0:
				var root_bot := mini(min_y, -2)
				for y in range(root_bot, min_y + lift):
					var key := Vector3i(x, y, z)
					if not shifted.has(key):
						shifted[key] = _bed_info(x, y, z, variant)[0]
			var max_y := col_max[col_i]
			if (max_y + lift + 1) * BLOCK < highests[ci] + LIFT:
				shifted.erase(Vector3i(x, max_y + lift, z))
	there.clear()
	there.merge(shifted)
	_keep_grounded(there)


## Drops any block that a soft bed's carve-out left detached from the grounded rock.
static func _keep_grounded(there: Dictionary) -> void:
	var state := PackedByteArray()
	state.resize(_GS * _GS2)
	var all_in := true
	var queue := PackedInt32Array()
	for at: Vector3i in there:
		var ix := at.x + _GX
		var iy := at.y + _GY
		var iz := at.z + _GZ
		if ix < 0 or ix >= _GS or iy < 0 or iy >= _GS or iz < 0 or iz >= _GS:
			all_in = false
			break
		var idx := iy * _GS2 + iz * _GS + ix
		if at.y <= 0:
			state[idx] = 2
			queue.append(idx)
		else:
			state[idx] = 1
	if not all_in:
		var kept := {}
		var dq: Array[Vector3i] = []
		for at: Vector3i in there:
			if at.y <= 0:
				kept[at] = true
				dq.append(at)
		var dhead := 0
		while dhead < dq.size():
			var cur := dq[dhead]
			dhead += 1
			for side in SIDES:
				var next := cur + side
				if there.has(next) and not kept.has(next):
					kept[next] = true
					dq.append(next)
		for at: Vector3i in there.keys():
			if not kept.has(at):
				there.erase(at)
		return
	var head := 0
	while head < queue.size():
		var cur := queue[head]
		head += 1
		var ix := cur % _GS
		var rem := cur / _GS
		var iz := rem % _GS
		var iy := rem / _GS
		if ix > 0 and state[cur - 1] == 1:
			state[cur - 1] = 2
			queue.append(cur - 1)
		if ix + 1 < _GS and state[cur + 1] == 1:
			state[cur + 1] = 2
			queue.append(cur + 1)
		if iz > 0 and state[cur - _GS] == 1:
			state[cur - _GS] = 2
			queue.append(cur - _GS)
		if iz + 1 < _GS and state[cur + _GS] == 1:
			state[cur + _GS] = 2
			queue.append(cur + _GS)
		if iy > 0 and state[cur - _GS2] == 1:
			state[cur - _GS2] = 2
			queue.append(cur - _GS2)
		if iy + 1 < _GS and state[cur + _GS2] == 1:
			state[cur + _GS2] = 2
			queue.append(cur + _GS2)
	var drop: Array[Vector3i] = []
	for at: Vector3i in there:
		var idx := (at.y + _GY) * _GS2 + (at.z + _GZ) * _GS + (at.x + _GX)
		if state[idx] != 2:
			drop.append(at)
	for at in drop:
		there.erase(at)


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
