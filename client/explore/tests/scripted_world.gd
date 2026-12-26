extends RefCounted
## A stand-in that answers like GocchaExplore, for view tests that need a world they can
## change: a hand-made truth, a round sight, and the contract's memory (known land keeps the
## entry last seen and is never forgotten). Tests edit `truth` and `refuse` to probe the view.

const SIGHT := 4.0
## Metres per second of a full move. The stand-in's own value, not the game's.
const SPEED := 2.0

## Vector2i cell -> {ground, feature, corners: Vector4i in steps}. Cells agree on the corners
## they share, as the world's do: its terrain is one surface.
var truth := {}
## Answer for the next command; "" accepts it.
var refuse := ""
## World time per real time, as the bridge reports it.
var time_scale := Vector2i.ONE
## Ticks a move takes to reach full speed from rest; 0 starts at full speed.
var ramp_ticks := 0
## The calendar time the snapshot publishes, or null to publish none. Starts where the world's
## does, at year 1, month 1, day 1, 00:00; tests set it rather than derive it from ticks.
var clock: Variant = {"year": 1, "month": 1, "day": 1, "hour": 0, "minute": 0}

var _known := {}
var _changed_at := {}
var _revision := 0
var _tick := 0
var _carry := 0
var _paused := false
var _crouched := false
var _move := Vector2.ZERO
## Where an order leads, in units, or null. The stand-in keeps the order but does not walk it.
var _destination: Variant = null
var _moving_ticks := 0
var _position := Vector2.ZERO
var _velocity := Vector2.ZERO
var _facing := 0.0
## The houses told of, by the corner of their rows.
var standing := {}
## From how far a house is in sight [m].
var house_sight := SIGHT
## Within what everything is noticed [m].
var near := 1000.0
## Each as it was told of last, and the revision that came with.
var _told := {}
var _told_at := {}


## Every house of a kind in houses.json (written by crates/sim/tests/houses.rs), in its order.
static func houses(kind: String) -> Array:
	var all: Array = JSON.parse_string(FileAccess.get_file_as_string("res://explore/tests/houses.json"))
	return all.filter(func(house: Dictionary) -> bool: return house.kind == kind)


## Builds a house with its north-west corner at `at`, told of as a world with towns tells of it. The
## stand-in walks through it.
func build(house: Dictionary, at: Vector2i) -> void:
	standing[at] = {"at": at, "height": 1, "storeys": house.storeys, "look": house.look, "fires": house.fires}
	look()


func buildings(since_revision: int) -> Array:
	return standing.keys().filter(func(at: Vector2i) -> bool: return _told_at[at] > since_revision).map(
			func(at: Vector2i) -> Dictionary: return _told[at])


static func meadow(size: Vector2i) -> Dictionary:
	var cells := {}
	for x in size.x:
		for y in size.y:
			cells[Vector2i(x, y)] = {"ground": "grass", "feature": "", "corners": Vector4i(1, 1, 1, 1)}
	return cells


## Sets the height of the corner point `corner` in every cell that shares it, so the truth
## stays one surface. Corner (x, y) is the north-west corner of cell (x, y).
static func set_corner(cells: Dictionary, corner: Vector2i, steps: int) -> void:
	# Corner order in a cell: north-west, north-east, south-west, south-east.
	for i in 4:
		var cell := corner - Vector2i(i % 2, i / 2)
		if cells.has(cell):
			var corners: Vector4i = cells[cell].corners
			corners[i] = steps
			cells[cell].corners = corners


## Every shape a cell can have that one can walk on, by its corners over the lowest: along no side
## more than one step (crates/map/src/tile.rs SLOPE_LIMIT_STEPS).
static func walkable_slopes() -> Array[Vector4i]:
	var all: Array[Vector4i] = []
	for i in 81:
		var c := Vector4i(i / 27, i / 9 % 3, i / 3 % 3, i % 3)
		if maxi(maxi(absi(c.x - c.y), absi(c.z - c.w)), maxi(absi(c.x - c.z), absi(c.y - c.w))) <= 1 \
				and mini(mini(c.x, c.y), mini(c.z, c.w)) == 0:
			all.append(c)
	return all


## Lifts the four corners of `cell` by `steps`.
static func mound(cells: Dictionary, cell: Vector2i, steps: int) -> void:
	var corners: Vector4i = cells[cell].corners
	for i in 4:
		set_corner(cells, cell + Vector2i(i % 2, i / 2), corners[i] + steps)


func _init(cells: Dictionary, start: Vector2) -> void:
	truth = cells
	_position = start
	look()


## Moves the player at once, as a world-side warp would.
func warp(to: Vector2) -> void:
	_position = to
	look()


## Nobody trades.
func query_trade(_partner_id: Variant) -> Dictionary:
	return {"reason": "unavailable", "money": 0, "shop_money": 0, "shop": [], "bag": []}


## Nothing holds goods.
func query_sources() -> Array[Dictionary]:
	return []


## Nothing lies about.
func query_ground() -> Dictionary:
	return {"reason": "", "items": [], "take_all_blocked": ""}


## Whoever falls here never comes to lie, so no result is told.
func query_rescue() -> Dictionary:
	return {"reason": "", "at_rest": false}


func set_move(direction: Vector2) -> String:
	var answer := _answer()
	if answer == "":
		_move = direction.limit_length(1.0)
		if _move != Vector2.ZERO:
			_destination = null
	return answer


## Takes an order as the world does: it drops the held move. A refusal changes nothing.
func move_to(position: Vector2i) -> String:
	var answer := _answer()
	if answer == "":
		_move = Vector2.ZERO
		_destination = position
	return answer


## Drops the destination and the held move, as the world does; always accepted.
func stop() -> String:
	_move = Vector2.ZERO
	_destination = null
	return ""


func set_crouched(low: bool) -> String:
	var answer := _answer()
	if answer == "":
		_crouched = low
	return answer


func own_reach() -> Dictionary:
	return {}


func set_paused(paused: bool) -> String:
	var answer := _answer()
	if answer == "":
		_paused = paused
	return answer


func advance(usec: int) -> Array[Dictionary]:
	if _paused:
		return []
	_carry += usec * time_scale.x / time_scale.y
	var ticks := mini(_carry / GocchaExplore.TICK_USEC, GocchaExplore.MAX_TICKS_PER_ADVANCE)
	_carry -= ticks * GocchaExplore.TICK_USEC
	for i in ticks:
		_tick += 1
		_velocity = Vector2.ZERO
		_moving_ticks = _moving_ticks + 1 if _move != Vector2.ZERO else 0
		if _move != Vector2.ZERO:
			var speed := SPEED if ramp_ticks == 0 else SPEED * minf(float(_moving_ticks) / ramp_ticks, 1.0)
			var next := _position + _move * speed * GocchaExplore.TICK_USEC / 1_000_000.0
			var cell := Vector2i(floori(next.x), floori(next.y))
			if truth.has(cell) and truth[cell].ground != "rock":
				_position = next
				_velocity = _move * speed
			_facing = atan2(_move.x, _move.y)
	look()
	return []


func object_snapshot() -> Dictionary:
	return {"items": [], "residents": [], "bag": {
		"items": [], "used_slots": 0, "max_slots": 0, "weight_g": 0, "max_weight_g": 0,
	}}


func snapshot() -> Dictionary:
	var cell := Vector2i(floori(_position.x), floori(_position.y))
	var c: Vector4i = truth[cell].corners
	var u := _position.x - cell.x
	var v := _position.y - cell.y
	var steps := c.x + (c.y - c.x) * u + (c.w - c.y) * v if u >= v else c.x + (c.w - c.z) * u + (c.z - c.x) * v
	return {
		"tick": _tick,
		"paused": _paused,
		"clock": clock,
		"time_scale": time_scale,
		"land_revision": _revision,
		"near_units": roundi(near * GocchaExplore.UNITS_PER_TILE),
		"player": {
			"position": Vector2i((_position * GocchaExplore.UNITS_PER_TILE).round()),
			"velocity": _velocity,
			"momentum": _velocity,
			"cell": cell,
			"elevation": roundi(steps * GocchaExplore.ELEVATION_UNITS_PER_STEP),
			"facing": _facing,
			"bound": _facing,
			"move": _move,
			"destination": _destination,
			"crouched": _crouched,
			"step_permille": 0 if _velocity.is_zero_approx() else 1000,
		},
		"entities": [],
	}


## Width and depth of the truth, from the origin.
func area_size() -> Vector2i:
	var size := Vector2i.ZERO
	for cell: Vector2i in truth:
		size = size.max(cell + Vector2i.ONE)
	return size


## The truth as the bridge's terrain v0, clipped to the truth's area. A corner takes its
## height from the cell south-east of it, or from another cell around it at the far edges;
## the truth's cells agree on shared corners.
func terrain(origin: Vector2i, size: Vector2i) -> Dictionary:
	var rect := Rect2i(origin, size).intersection(Rect2i(Vector2i.ZERO, area_size()))
	if not rect.has_area():
		return {}
	var names := PackedStringArray(["grass", "road", "dirt", "stone", "water", "rock"])
	var data := {
		"origin": rect.position, "size": rect.size,
		"heights": PackedByteArray(), "ground": PackedByteArray(), "natural": PackedByteArray(),
		"natural_names": PackedStringArray(["", "tree"]),
	}
	for y in range(rect.position.y, rect.end.y + 1):
		for x in range(rect.position.x, rect.end.x + 1):
			var corner := Vector2i(x, y)
			for look: Array in [[Vector2i.ZERO, 0], [Vector2i.LEFT, 1], [Vector2i.UP, 2], [-Vector2i.ONE, 3]]:
				if truth.has(corner + look[0]):
					data.heights.append(truth[corner + look[0]].corners[look[1]])
					break
			if x == rect.end.x or y == rect.end.y:
				continue
			var cell: Dictionary = truth[corner]
			if not names.has(cell.ground):
				names.append(cell.ground)
			data.ground.append(names.find(cell.ground))
			data.natural.append(1 if cell.feature == "tree" else 0)
	data.ground_names = names
	return data


func land_at(cell: Vector2i) -> Dictionary:
	return _known.get(cell, {}).duplicate()


func land(since_revision: int) -> Dictionary:
	var out := {}
	for cell: Vector2i in _known:
		if _changed_at[cell] > since_revision:
			out[cell] = _known[cell].duplicate()
	return out


## Updates what is in sight from the truth; what left sight keeps its last-seen entry.
func look() -> void:
	var changed: Array[Vector2i] = []
	for cell: Vector2i in truth:
		var seen := (Vector2(cell) + Vector2(0.5, 0.5)).distance_to(_position) <= SIGHT
		var entry: Dictionary
		if seen:
			entry = truth[cell].duplicate()
			entry.visible = true
		elif _known.has(cell) and _known[cell].visible:
			entry = _known[cell].duplicate()
			entry.visible = false
		else:
			continue
		if _known.get(cell) != entry:
			_known[cell] = entry
			changed.append(cell)
	var next := _revision + 1
	for cell in changed:
		_changed_at[cell] = next
	var anew := not changed.is_empty()
	for at: Vector2i in standing:
		var row: Dictionary = standing[at].duplicate()
		var rows: Array = row.storeys[0].rows
		var from := Vector2(at)
		row.visible = _position.distance_to(_position.clamp(from, from + Vector2(rows[0].length(), rows.size()))) < house_sight
		if _told.get(at) != row:
			_told[at] = row
			_told_at[at] = next
			anew = true
	_revision += int(anew)


func _answer() -> String:
	var answer := refuse
	refuse = ""
	return answer
