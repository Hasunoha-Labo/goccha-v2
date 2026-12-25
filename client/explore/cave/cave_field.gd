extends RefCounted
## What the character knows of a floor below ground, as what is drawn from it needs it: which
## cells are rock, how lit each is, and how far each wall's upper part is gone. It is fed the
## perceived land alone, so nothing unseen can change what is drawn. It draws nothing.
##
## Walls are low by two rules. Those with known floor right behind them as the camera sees it go
## all the way down wherever anyone stands (v1 zone_terrain_chunk_3d.gd is_wall_cut). Those on the
## camera's side of a body go down as far as the body is near, and all of them up to the eye where
## that is as near as in a talk. So walking changes only walls near a body, by as much as it walked;
## turning the view changes the others.

const Look := preload("res://explore/cave/cave_look.gd")
const SeeThrough := preload("res://explore/see_through/see_through.gd")
## What stands in a cell. ENCLOSED is rock nobody saw: see _is_enclosed().
enum { UNSEEN, OPEN, ROCK, ENCLOSED }
const BESIDE: Array[Vector2i] = [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]
const AROUND: Array[Vector2i] = [Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1), Vector2i(-1, 0),
	Vector2i(1, 0), Vector2i(-1, 1), Vector2i(0, 1), Vector2i(1, 1)]

var size: Vector2i
## One texel a cell. Red: how lit. Green: how far the wall's upper part is gone. Blue: a wall
## stands here. Alpha: something is known, or told, of the cell.
var texture: ImageTexture
## Texture uploads, and changes of a wall's goal, so far. For checks.
var uploads := 0
var turns := 0

## Walls of which something else stands in the place: cave.gd furnish().
var furnished: Dictionary[Vector2i, bool] = {}

var _water: Dictionary[Vector2i, bool] = {}
var _image: Image
var _pixels := PackedByteArray()
var _kinds := PackedByteArray()
## Walls that were seen to be about to give way.
var _cracked: Dictionary[Vector2i, bool] = {}
var _sight := PackedByteArray()
var _lit := PackedFloat32Array()
## Cells on their way to another light: [from, to, seconds so far].
var _fading: Dictionary[Vector2i, Array] = {}
## How far each wall's upper part is gone, is to go, and how fast it goes [1/s].
var _gone := PackedFloat32Array()
var _goal := PackedFloat64Array()
var _speed := PackedFloat32Array()
## Walls that floor right behind them asks to be all the way down.
var _hiding := PackedByteArray()
## Walls not at their goal yet.
var _easing: Dictionary[Vector2i, bool] = {}
## Cells told rather than seen.
var _enclosed: Dictionary[Vector2i, bool] = {}
## The camera's side of a cell on each axis, 0 where it looks along the axis, and the side
## bodies are cleared on, never 0.
var _toward := Vector2i.ZERO
var _near_side := Vector2i.ONE
var _bodies: Array[Vector2] = []
## Look.NEAR_AHEAD, or as far as the eye where that is near: then no wall between it and a body stands.
var _ahead := Look.NEAR_AHEAD
## How far bodies want the wall in a cell gone, where at all.
var _near: Dictionary[Vector2i, float] = {}
var _settled := false
var _stale := false
var _stale_light := false


func _init(area: Vector2i) -> void:
	size = area
	var count := area.x * area.y
	_kinds.resize(count)
	_sight.resize(count)
	_lit.resize(count)
	_gone.resize(count)
	_goal.resize(count)
	_speed.resize(count)
	_hiding.resize(count)
	_pixels.resize(count * 4)
	_image = Image.create_from_data(area.x, area.y, false, Image.FORMAT_RGBA8, _pixels)
	texture = ImageTexture.create_from_image(_image)


func kind(cell: Vector2i) -> int:
	return _kinds[cell.y * size.x + cell.x] if _has(cell) else UNSEEN


func is_wall(cell: Vector2i) -> bool:
	return kind(cell) >= ROCK


## How lit the cell is now, 0 to 1.
func lit(cell: Vector2i) -> float:
	return _lit[cell.y * size.x + cell.x] if _has(cell) else 0.0


## Whether any of the dark can lie near the middle of `cell`: the blur reaches two cells.
func dark_about(cell: Vector2i) -> bool:
	for y in range(cell.y - 2, cell.y + 3):
		for x in range(cell.x - 2, cell.x + 3):
			if lit(Vector2i(x, y)) < 1.0:
				return true
	return false


## How far the wall in `cell` is gone, from 0 to 1.
func gone(cell: Vector2i) -> float:
	return _gone[cell.y * size.x + cell.x] if is_wall(cell) else 0.0


## Whether the wall in `cell` was seen to be about to give way.
func is_cracked(cell: Vector2i) -> bool:
	return _cracked.has(cell)


func _has(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < size.x and cell.y < size.y


## Takes perceived land, {cell: {ground, feature, visible, cracked}}, the last where it is so.
## Returns the cells where something else stands than before.
func learn(changed: Dictionary) -> Dictionary[Vector2i, bool]:
	var other: Dictionary[Vector2i, bool] = {}
	var told: Array[Vector2i] = []
	for cell: Vector2i in changed:
		if not _has(cell):
			continue
		var i := cell.y * size.x + cell.x
		# A pillar fills its cell as rock does.
		var solid: bool = changed[cell].ground == "rock" or changed[cell].get("feature", "") == "pillar"
		var now := ROCK if solid else OPEN
		var seen: bool = changed[cell].visible
		var cracked: bool = changed[cell].get("cracked", false)
		if _kinds[i] != now or is_cracked(cell) != cracked:
			_kinds[i] = now
			_water.erase(cell)
			if changed[cell].ground == "water":
				_water[cell] = true
			_cracked.erase(cell)
			if cracked:
				_cracked[cell] = true
			_enclosed.erase(cell)
			other[cell] = true
		elif bool(_sight[i]) == seen:
			continue
		_light(cell, seen)
		if other.has(cell):
			for side in BESIDE:
				told.append(cell + side)
	while not told.is_empty():
		var cell: Vector2i = told.pop_back()
		if not _is_enclosed(cell):
			continue
		_kinds[cell.y * size.x + cell.x] = ENCLOSED
		_enclosed[cell] = true
		other[cell] = true
		_follow(cell)
		for side in BESIDE:
			told.append(cell + side)
	var judged: Dictionary[Vector2i, bool] = {}
	for cell in other:
		judged[cell] = true
		for side in AROUND:
			judged[cell + side] = true
	for cell in judged:
		_judge(cell)
	return other


## Whether an unseen cell has walls, seen or told, on three sides, and no floor was seen about
## it: rock beside seen floor is seen. Sight never reaches such rock, and a black slot would stand
## among lit walls, so it is drawn as rock. That is told from what was seen alone; what the cell
## holds is never asked. The simulation's floors have no such cell that is open
## (enclosed_rock_test.gd), but for a few in the crypts, which turn out open once seen; of those
## with rock on two sides that meet, many are.
func _is_enclosed(cell: Vector2i) -> bool:
	return _has(cell) and kind(cell) == UNSEEN \
			and BESIDE.filter(func(side: Vector2i) -> bool: return is_wall(cell + side)).size() >= 3 \
			and not AROUND.any(func(side: Vector2i) -> bool: return kind(cell + side) == OPEN)


## Enclosed rock is as light as the lightest rock seen about it.
func _follow(cell: Vector2i) -> void:
	var light := 0.0
	for side in AROUND:
		if kind(cell + side) == ROCK:
			light = maxf(light, lit(cell + side))
	_lit[cell.y * size.x + cell.x] = light
	_paint(cell)


func _light(cell: Vector2i, seen: bool) -> void:
	var i := cell.y * size.x + cell.x
	_sight[i] = int(seen)
	var goal := 1.0 if seen else Look.REMEMBERED
	if not _settled:
		_set_light(cell, goal)
	elif _lit[i] == goal:
		_fading.erase(cell)
	elif not _fading.has(cell) or _fading[cell][1] != goal:
		_fading[cell] = [_lit[i], goal, 0.0]


func _set_light(cell: Vector2i, light: float) -> void:
	_lit[cell.y * size.x + cell.x] = light
	_paint(cell)
	for side in AROUND:
		if _enclosed.has(cell + side):
			_follow(cell + side)


## `yaw` is the camera's [radians] and `bodies` where those stand who are to be read past the
## walls, exactly [cells]. The first call shows the end state at once.
func advance(yaw: float, bodies: Array[Vector2], delta: float) -> void:
	_face(yaw, bodies)
	for cell: Vector2i in _fading.keys():
		var fade := _fading[cell]
		fade[2] += maxf(delta, 0.0)
		var t: float = (fade[2] - Look.DIM_DELAY) / Look.DIM_SECONDS if fade[1] < fade[0] else fade[2] / Look.REVEAL_SECONDS
		_set_light(cell, fade[1] if t >= 1.0 else lerpf(fade[0], fade[1], smoothstep(0.0, 1.0, t)))
		if t >= 1.0:
			_fading.erase(cell)
	_ease(maxf(delta, 0.0))
	_settled = true
	if _stale:
		_stale = false
		uploads += 1
		_image.set_data(size.x, size.y, false, Image.FORMAT_RGBA8, _pixels)
		texture.update(_image)


## Moves every wall towards its goal.
func _ease(delta: float) -> void:
	for cell: Vector2i in _easing.keys():
		var i := cell.y * size.x + cell.x
		var next := SeeThrough.follow(_gone[i] - _goal[i], _speed[i], delta)
		_gone[i] = _goal[i] + next.x
		_speed[i] = next.y
		if not _settled or SeeThrough.arrived(next.x, next.y):
			_arrive(cell)
		_paint(cell)


func _arrive(cell: Vector2i) -> void:
	var i := cell.y * size.x + cell.x
	_gone[i] = _goal[i]
	_speed[i] = 0.0
	_easing.erase(cell)


## Whether how lit or how known any cell is has changed since this was last asked.
func take_light() -> bool:
	var was := _stale_light
	_stale_light = false
	return was


func _face(yaw: float, bodies: Array[Vector2]) -> void:
	var lean := Vector2(sin(yaw), cos(yaw))
	var toward := Vector2i(_side(lean.x, _toward.x), _side(lean.y, _toward.y))
	var near_side := Vector2i(_near_way(lean.x, _near_side.x), _near_way(lean.y, _near_side.y))
	var turned := toward != _toward
	_toward = toward
	var ahead := SeeThrough.NEAR.lerp(Look.NEAR_AHEAD, SeeThrough.rest / SeeThrough.REST)
	if near_side != _near_side or bodies != _bodies or ahead != _ahead:
		_near_side = near_side
		_ahead = ahead
		_bodies = bodies.duplicate()
		var was := _near
		_near = {}
		for body in bodies:
			_clear_about(body)
		for cell in was:
			if not _near.has(cell):
				_aim(cell, 0.0)
		for cell in _near:
			_aim(cell, _near[cell])
	if turned:
		for y in size.y:
			for x in size.x:
				_judge(Vector2i(x, y))


## Notes how far `body` wants the walls about it gone.
func _clear_about(body: Vector2) -> void:
	var own := Vector2i(body.floor())
	var from := (Vector2(own) + Vector2(0.5, 0.5) - body) * Vector2(_near_side)
	for y in range(-ceili(Look.NEAR_BEHIND.y), ceili(_ahead.y + 0.5)):
		var down := _nearness(from.y + y)
		if down == 0.0:
			continue
		for x in range(-ceili(Look.NEAR_BEHIND.y), ceili(_ahead.y + 0.5)):
			var share := down * _nearness(from.x + x)
			var cell := own + Vector2i(x, y) * _near_side
			if share >= SeeThrough.EASED and share > _near.get(cell, 0.0) and _has(cell):
				_near[cell] = share


## How far a wall is to go for a body `ahead` of which its middle lies on one axis, 0 to 1.
func _nearness(ahead: float) -> float:
	return 1.0 - smoothstep(_ahead.x, _ahead.y, ahead) if ahead > 0.0 \
			else 1.0 - smoothstep(Look.NEAR_BEHIND.x, Look.NEAR_BEHIND.y, -ahead)


static func _side(lean: float, now: int) -> int:
	if absf(lean) > Look.SIDE_TAKEN:
		return int(signf(lean))
	return 0 if absf(lean) < Look.SIDE_LEFT or int(signf(lean)) != now else now


static func _near_way(lean: float, now: int) -> int:
	return int(signf(lean)) if absf(lean) > Look.NEAR_SIDE_TAKEN else now


func _judge(cell: Vector2i) -> void:
	if not is_wall(cell):
		if _has(cell):
			_easing.erase(cell)
			_paint(cell)
		return
	var i := cell.y * size.x + cell.x
	var share: float = _near.get(cell, 0.0)
	_hiding[i] = int(_hides_floor(cell))
	if _pixels[i * 4 + 2] == 0:
		# A wall not drawn until now is as it will be from the start.
		_goal[i] = 1.0 if _hiding[i] else share
		_arrive(cell)
		_paint(cell)
	else:
		_aim(cell, share)


## Sends the wall drawn in `cell`, if there is one, where bodies want it by `share`, or down.
func _aim(cell: Vector2i, share: float) -> void:
	var i := cell.y * size.x + cell.x
	var goal := 1.0 if _hiding[i] else share
	if _goal[i] != goal and _pixels[i * 4 + 2] != 0:
		_goal[i] = goal
		_easing[cell] = true
		turns += 1


func _hides_floor(cell: Vector2i) -> bool:
	return (_toward.x != 0 and kind(cell - Vector2i(_toward.x, 0)) == OPEN) \
			or (_toward.y != 0 and kind(cell - Vector2i(0, _toward.y)) == OPEN) \
			or (_toward.x != 0 and _toward.y != 0 and kind(cell - _toward) == OPEN)


func _paint(cell: Vector2i) -> void:
	var i := cell.y * size.x + cell.x
	var wall := is_wall(cell)
	var light := roundi(_lit[i] * 255.0)
	var upper := roundi(_gone[i] * 255.0) if wall else 0
	var known := 0 if _kinds[i] == UNSEEN else 254 if _water.has(cell) else 255
	if _pixels[i * 4] != light or _pixels[i * 4 + 3] != known:
		_pixels[i * 4] = light
		_pixels[i * 4 + 3] = known
		_stale = true
		_stale_light = true
	if _pixels[i * 4 + 1] != upper or _pixels[i * 4 + 2] != int(wall) * 255:
		_pixels[i * 4 + 1] = upper
		_pixels[i * 4 + 2] = int(wall) * 255
		_stale = true
