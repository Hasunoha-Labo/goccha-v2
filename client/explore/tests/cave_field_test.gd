extends SceneTree
## How walls go and how sight dims below ground, over time and turn of the view, read from the
## texture everything is drawn from. The numbers of sight are v1's (goccha 97d5acbc
## zone_fog_mask.gd), those of the walls about a body what the owner approved (#118), written
## out here so that a change of the tuning shows.

const Field := preload("res://explore/cave/cave_field.gd")
const Look := preload("res://explore/cave/cave_look.gd")
const Walls := preload("res://explore/cave/cave_walls.gd")
const Cases := preload("res://explore/tests/case_runner.gd")
const LAYOUTS := "../content/dungeons/layouts.tsv"
const SIZE := Vector2i(16, 16)
const STEP := 0.01
const NOBODY: Array[Vector2] = []
## Turns of the view, and the camera's side of a body seen from each.
const QUARTERS: Array[Array] = [[-45.0, Vector2(-1, 1)], [45.0, Vector2(1, 1)], [135.0, Vector2(1, -1)], [-135.0, Vector2(-1, -1)]]
## Half the width of any body: motion.rs BODY_RADIUS_UNITS.
const GIRTH := 0.32
## The world's tick, how fast the figure walks and a beetle charges [m/s], and the most a wall
## may go or come back in one tick, whatever happens about it. v1's rule made it 0.11 at once.
const TICK := 1.0 / 64.0
const PACES: Array[float] = [2.4, 5.8]
const MOST_IN_A_TICK := 0.045


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await Cases.run(self, [_low_walls_by_the_view, _a_view_held_near_the_change_does_not_flicker,
			_walls_go_as_a_body_nears, _no_wall_jumps_on_the_way, _a_wall_moves_gently, _a_wall_first_seen_is_as_it_will_be,
			_a_body_at_rest_costs_nothing, _sight_dims, _enclosed_rock_is_told, _uploads_only_changes,
			_every_place_has_its_walls, _rock_shows_no_cells, _land_coming_into_view_moves_no_rock],
			func() -> void: pass, func(count: int) -> String: return "cave field: %d cases" % count)


## `rooms` of floor in rock, all of it known and in sight.
func _land(rooms: Array[Rect2i]) -> Dictionary:
	var land := {}
	for y in SIZE.y:
		for x in SIZE.x:
			var cell := Vector2i(x, y)
			land[cell] = {"ground": "stone" if rooms.any(func(room: Rect2i) -> bool: return room.has_point(cell)) else "rock",
				"visible": true}
	return land


func _field(land: Dictionary, yaw := -45.0, bodies := NOBODY) -> Field:
	var field := Field.new(SIZE)
	field.learn(land)
	field.advance(deg_to_rad(yaw), bodies, 0.0)
	return field


static func _texel(field: Field, cell: Vector2i) -> Color:
	return field._image.get_pixelv(cell)


## A wall is low when known floor lies right behind it as the camera sees it, on either axis or
## across the corner; an axis counts only while the view leans along it.
func _low_walls_by_the_view() -> String:
	var room := Rect2i(5, 5, 4, 4)
	var land := _land([room])
	# Clear of the band where v2 takes a side a little later than v1 and lets it go earlier.
	for yaw in range(-175, 180, 15):
		var field := _field(land, yaw)
		var lean := Vector2(sin(deg_to_rad(yaw)), cos(deg_to_rad(yaw)))
		var toward := Vector2i(int(signf(lean.x)) if absf(lean.x) > 0.25 else 0, int(signf(lean.y)) if absf(lean.y) > 0.25 else 0)
		for cell: Vector2i in land:
			var wanted: bool = land[cell].ground == "rock" and [Vector2i(toward.x, 0), Vector2i(0, toward.y), toward].any(
					func(way: Vector2i) -> bool: return way != Vector2i.ZERO and room.has_point(cell - way))
			if field.gone(cell) != float(wanted):
				return "from %d degrees the wall at %s is %s" % [yaw, cell, "whole" if wanted else "low"]
	return ""


func _a_view_held_near_the_change_does_not_flicker() -> String:
	var body: Array[Vector2] = [Vector2(6.5, 6.5)]
	var field := _field(_land([Rect2i(5, 5, 4, 4)]), -45.0, body)
	# Where v1's rule changes, sin = 0.25, and where the walls about a body do, sin = 0.
	for centre: float in [rad_to_deg(asin(0.25)), 0.0, 90.0]:
		field.advance(deg_to_rad(centre), body, 1.0)
		var before: int = field.turns
		for i in 60:
			field.advance(deg_to_rad(centre + (1.5 if i % 2 == 0 else -1.5)), body, STEP)
		if field.turns != before:
			return "shaking by 1.5 degrees about %.1f moved walls %d times" % [centre, field.turns - before]
	return ""


## About a body anywhere in a cell of its own: v1's three cells square on the camera's side are all
## the way down, the two beyond go less the further they lie, and those behind it on either axis,
## as all further off, stand.
func _walls_go_as_a_body_nears() -> String:
	var land := _land([Rect2i(7, 7, 1, 1)])
	for turn: Array in QUARTERS:
		var side: Vector2 = turn[1]
		var last := {}
		for along: float in [GIRTH, 0.5, 1.0 - GIRTH]:
			# Nearer to the camera with each.
			var stand := Vector2(7.5, 7.5) + side * (along - 0.5)
			var field := _field(land, turn[0], [stand] as Array[Vector2])
			var title := "from %d degrees, %.2f of the way through its cell," % [turn[0], along]
			for cell: Vector2i in land:
				if not field.is_wall(cell):
					continue
				var steps := (Vector2(cell) - Vector2(7, 7)) * side
				var ahead := (Vector2(cell) + Vector2(0.5, 0.5) - stand) * side
				var far := maxf(ahead.x, ahead.y)
				var gone := field.gone(cell)
				if minf(steps.x, steps.y) < 0.0 or far >= 4.5:
					if gone != 0.0:
						return "%s a body has %.3f of the wall at %s gone" % [title, gone, cell]
				elif maxf(steps.x, steps.y) < 3.0:
					if gone != 1.0:
						return "%s a body leaves %.3f of the wall at %s" % [title, 1.0 - gone, cell]
				elif gone >= 1.0 or (gone == 0.0 and far < 4.3):
					return "%s a body has %.3f of the wall at %s gone, %.2f ahead" % [title, gone, cell, far]
				elif gone < last.get(cell, 0.0) or (gone == last.get(cell) and gone > 0.0):
					return "%s a body has no more of the wall at %s gone than from further off" % [title, cell]
				last[cell] = gone
		# As close as a round body comes past a corner of rock behind it.
		var rock := Vector2i(7, 7)
		var past: Vector2 = Vector2(7.5, 7.5) + side * (0.5 + GIRTH * sqrt(0.5))
		var bend := _land([])
		for cell: Vector2i in bend:
			var steps := Vector2(cell - rock) * side
			bend[cell].ground = "rock" if maxf(steps.x, steps.y) <= 0.0 else "stone"
		if _field(bend, turn[0], [past] as Array[Vector2]).gone(rock) != 0.0:
			return "past the corner of a rock behind it a body lowers it"
	return ""


## Along passages and across them, seen from every side and straight along an axis, walking and
## charging, over many borders of cells: no wall moves by more than a set step in a tick, and
## what a wall is to do changes by little with each centimetre.
func _no_wall_jumps_on_the_way() -> String:
	var straight := _land([Rect2i(1, 7, 14, 1), Rect2i(7, 1, 1, 14)])
	var slanted := _land([])
	for i in range(1, 15):
		for beside in [0, 1]:
			slanted[Vector2i(i, mini(i + beside, 14))] = {"ground": "stone", "visible": true}
	var moved := 0
	for yaw: float in [-45.0, 45.0, 135.0, -135.0, 0.0, 90.0]:
		for way: Array in [[straight, Vector2(1.5, 7.5), Vector2(14.5, 7.5)], [straight, Vector2(7.5, 14.5), Vector2(7.5, 1.5)],
				[slanted, Vector2(1.5, 1.9), Vector2(14.1, 14.5)]]:
			for pace: float in PACES + [0.01 / TICK]:
				var body: Array[Vector2] = [way[1]]
				var field := _field(way[0], yaw, body)
				var walls: Array = way[0].keys().filter(field.is_wall)
				while body[0] != way[2]:
					var gone := field._gone.duplicate()
					var goal := field._goal.duplicate()
					body[0] = body[0].move_toward(way[2], pace * TICK)
					field.advance(deg_to_rad(yaw), body, TICK)
					for cell: Vector2i in walls:
						var i := cell.y * SIZE.x + cell.x
						var step := absf(field._gone[i] - gone[i])
						moved += int(step > 0.0)
						if step > MOST_IN_A_TICK:
							return "at %.1f m/s to %s, from %d degrees, the wall at %s moves by %.3f in a tick" % [pace, body[0], yaw, cell, step]
						if pace < 1.0 and absf(field._goal[i] - goal[i]) > 0.08:
							return "one centimetre to %s, from %d degrees, asks for %.2f of the wall at %s" % [body[0], yaw, field._goal[i] - goal[i], cell]
	return "" if moved > 10000 else "walls moved only %d times" % moved


## The upper part sets off and arrives gently, however long the frames are, never goes past where
## it is to be, and turns back without a jerk. On arrival it is as it will be.
func _a_wall_moves_gently() -> String:
	var wall := Vector2i(6, 9)
	var other := Vector2i(6, 4)
	var land := _land([Rect2i(5, 5, 4, 4)])
	var field := _field(land, 180.0)
	if field.gone(wall) != 0.0 or field.gone(other) != 1.0:
		return "on arrival the walls are still on their way"
	var steps: Array[float] = []
	for i in 192:
		var was := field.gone(wall)
		field.advance(0.0, NOBODY, TICK)
		steps.append(field.gone(wall) - was)
		if field.gone(wall) > 1.0 or steps[-1] < 0.0 or absf(field.gone(wall) + field.gone(other) - 1.0) > 0.001:
			return "after %d ticks %.3f of a wall is gone and %.3f of one coming back" % [i, field.gone(wall), field.gone(other)]
		if absf(_texel(field, wall).g - field.gone(wall)) > 0.003:
			return "the texture does not hold it"
	var most: float = steps.max()
	if most > MOST_IN_A_TICK or steps[0] > most / 4.0 or steps.find(most) < 5:
		return "it sets off by %.3f a tick and goes by %.3f at most" % [steps[0], most]
	if field.gone(wall) != 1.0 or _texel(field, wall).g != 1.0 or not field._easing.is_empty():
		return "it never ends"
	for frames: int in [1, 13]:
		var one := _field(land, 180.0)
		for i in frames:
			one.advance(0.0, NOBODY, 0.26 / frames)
		if absf(one.gone(wall) - 0.594) > 0.001:
			return "0.26 s in %d frames take %.3f of it" % [frames, one.gone(wall)]
	var back := _field(land, 180.0)
	for i in 16:
		back.advance(0.0, NOBODY, TICK)
	var speed := back.gone(wall)
	back.advance(0.0, NOBODY, TICK)
	speed = back.gone(wall) - speed
	for i in 64:
		var was := back.gone(wall)
		back.advance(PI, NOBODY, TICK)
		if absf(back.gone(wall) - was - speed) > MOST_IN_A_TICK / 3.0:
			return "turned back, it jerks from %.3f a tick to %.3f" % [speed, back.gone(wall) - was]
		speed = back.gone(wall) - was
	return ""


## Wherever about a body it lies.
func _a_wall_first_seen_is_as_it_will_be() -> String:
	var land := _land([Rect2i(7, 7, 1, 1)])
	var body: Array[Vector2] = [Vector2(7.4, 7.7)]
	var between := 0
	for cell: Vector2i in land:
		if land[cell].ground != "rock":
			continue
		var known := land.duplicate()
		known.erase(cell)
		var field := _field(known, 45.0, body)
		field.learn({cell: land[cell]})
		var first := field.gone(cell)
		field.advance(deg_to_rad(45.0), body, 1.0)
		if field.gone(cell) != first or first != _field(land, 45.0, body).gone(cell):
			return "first drawn with %.3f gone, the wall at %s goes on to %.3f" % [first, cell, field.gone(cell)]
		between += int(first > 0.0 and first < 1.0)
	return "" if between > 5 else "only %d walls were part of the way down" % between


## Walls part of the way down about bodies that stand still are at rest.
func _a_body_at_rest_costs_nothing() -> String:
	var bodies: Array[Vector2] = [Vector2(7.4, 7.7), Vector2(9.1, 7.2)]
	var field := _field(_land([Rect2i(7, 7, 3, 1)]), 45.0, bodies)
	var turns := field.turns
	var uploads := field.uploads
	for i in 100:
		field.advance(deg_to_rad(45.0), bodies.duplicate(), TICK)
	if field.turns != turns or field.uploads != uploads or not field._easing.is_empty():
		return "%d walls changed goal, %d uploads, %d on their way" % [field.turns - turns, field.uploads - uploads, field._easing.size()]
	return ""


## Unseen 0, remembered a half, in sight 1: 0.40 s to come into view; to dim, 0.08 s of nothing
## and then 0.46 s. Turning back starts from where it was.
func _sight_dims() -> String:
	var land := _land([Rect2i(5, 5, 4, 4)])
	var field := _field(land)
	var cell := Vector2i(6, 6)
	var seen := {cell: land[cell]}
	var left := {cell: {"ground": "stone", "visible": false}}
	field.learn(left)
	field.advance(0.0, NOBODY, 0.08)
	if field.lit(cell) != 1.0:
		return "it dims before 0.08 s"
	field.advance(0.0, NOBODY, 0.23)
	if absf(field.lit(cell) - 0.75) > 0.01:
		return "half way down it is %.3f lit" % field.lit(cell)
	field.advance(0.0, NOBODY, 0.23)
	if absf(field.lit(cell) - 0.5) > 0.01 or absf(_texel(field, cell).r - 0.5) > 0.01:
		return "remembered it is %.3f lit" % field.lit(cell)
	field.learn(seen)
	field.advance(0.0, NOBODY, 0.2)
	if absf(field.lit(cell) - 0.75) > 0.01:
		return "half way up it is %.3f lit" % field.lit(cell)
	field.learn(left)
	field.advance(0.0, NOBODY, 0.0)
	if absf(field.lit(cell) - 0.75) > 0.01:
		return "it jumps when it leaves sight again"
	# Land never seen starts in the dark.
	var other := Field.new(SIZE)
	other.advance(0.0, NOBODY, 0.0)
	other.learn(seen)
	other.advance(0.0, NOBODY, 0.0)
	if other.lit(cell) != 0.0:
		return "new land is lit at once"
	other.advance(0.0, NOBODY, 0.4)
	return "" if other.lit(cell) == 1.0 else "new land takes longer than 0.4 s"


## An unseen cell with walls on three sides is drawn as rock as light as the lightest rock seen
## about it, and so is one with such a cell for its third. Rock on two sides, or floor anywhere
## about, tells nothing.
func _enclosed_rock_is_told() -> String:
	var rock := {"ground": "rock", "visible": false}
	var pit := Vector2i(4, 4)
	var about := {Vector2i(3, 4): rock, Vector2i(5, 4): rock, Vector2i(4, 5): {"ground": "rock", "visible": true}}
	var field := _field(about)
	if field.kind(pit) != Field.ENCLOSED or field.lit(pit) != 1.0 or _texel(field, pit) != Color(1.0, 0.0, 1.0, 1.0):
		return "walls on three sides tell of kind %d, texel %s" % [field.kind(pit), _texel(field, pit)]
	for cell in Field.AROUND:
		if not about.has(pit + cell) and field.kind(pit + cell) != Field.UNSEEN:
			return "%s is told of too" % (pit + cell)
	for missing: Vector2i in about:
		var two := about.duplicate()
		two.erase(missing)
		two[Vector2i(3, 5)] = rock
		two[Vector2i(5, 5)] = rock
		if _field(two).kind(pit) != Field.UNSEEN:
			return "without %s it is told all the same" % missing
	for side in Field.AROUND:
		var beside := about.duplicate()
		beside[pit + side] = {"ground": "stone", "visible": true}
		if _field(beside).kind(pit) != Field.UNSEEN:
			return "with floor at %s it is told all the same" % (pit + side)
	var deep := about.duplicate()
	deep.merge({Vector2i(3, 3): rock, Vector2i(5, 3): rock})
	return "" if _field(deep).kind(Vector2i(4, 3)) == Field.ENCLOSED else "a told cell does not count as a wall"


## The texture is handed over only when something in it changed.
func _uploads_only_changes() -> String:
	var land := _land([Rect2i(5, 5, 6, 4)])
	var field := _field(land)
	for i in 100:
		field.learn({Vector2i(6, 6): land[Vector2i(6, 6)]})
		field.advance(deg_to_rad(-45.0 + i * 0.1), NOBODY, STEP)
	if field.uploads != 1:
		return "%d uploads while nothing changed" % field.uploads
	field.take_light()
	var body: Array[Vector2] = [Vector2(5.5, 8.5)]
	field.advance(deg_to_rad(-45.0), body, 0.05)
	if field.take_light():
		return "a wall going counts as a change of light"
	return ""


## The simulation, the pictures and the shapes name the same kinds of place.
func _every_place_has_its_walls() -> String:
	var told: Array[String] = []
	for row: String in FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://") + LAYOUTS).split("\n"):
		if row.begins_with("style\t"):
			told.append(row.get_slice("\t", 1))
	told.sort()
	for named: Array in [Look.PLACES.keys(), Look.pictures().keys()]:
		named.sort()
		if named != Array(told):
			return "walls for %s, places %s" % [named, told]
	for place in told:
		var look := Look.walls(place)
		if look.side_picture == null or look.top_picture == null:
			return "a picture of %s is missing" % place
	return ""


## The top of rock in the first cells of each row, straight and with a corner of a room, has its
## points as far apart over a joint as within a cell: no point is a hub, none stands beside another.
func _rock_shows_no_cells() -> String:
	var field := _field(_land([Rect2i(2, 4, 9, 3), Rect2i(11, 6, 3, 6)]))
	var walls := Walls.new(field, Look.walls("abandoned_mine"))
	var corners: Dictionary[Vector2i, bool] = {}
	var cells := 0
	for y in range(1, SIZE.y - 1):
		for x in range(1, SIZE.x - 1):
			var cell := Vector2i(x, y)
			if not field.is_wall(cell):
				continue
			cells += 1
			var shape := walls._shape(cell)
			for t in range(0, shape.order.size(), 3):
				if shape.normals[shape.order[t]] != Vector3.UP:
					continue
				for i in 3:
					var a := _flat(shape.points[shape.order[t + i]])
					var length := a.distance_to(_flat(shape.points[shape.order[t + (i + 1) % 3]]))
					if length < 0.3 or length > 0.5:
						return "an edge of %.2f m on the top of %s" % [length, cell]
					corners[Vector2i(((a + Vector2(cell) + Vector2(0.5, 0.5)) * 3.0).round())] = true
	if cells < 100 or corners.size() < cells * 3:
		return "only %d points on %d cells" % [corners.size(), cells]
	return ""


## Of a wall in sight, what comes into view beside it moves nothing where it is another wall,
## and only the third of a cell beside it where it is open. Room corners are cut as they are seen.
func _land_coming_into_view_moves_no_rock() -> String:
	var walls := Walls.new(_field(_land([])), Look.walls("abandoned_mine"))
	for side: Array in [[1, Vector2(0, -1), 0, 2], [3, Vector2(-1, 0), 0, 5], [4, Vector2(1, 0), 2, 7], [6, Vector2(0, 1), 5, 7]]:
		# Every fifth of the ways the other seven cells can be.
		for code in range(0, 2187, 5):
			var about := PackedInt32Array()
			var rest: int = code
			for i in 8:
				about.append(Field.UNSEEN if i == side[0] else rest % 3)
				rest = rest if i == side[0] else rest / 3
			var was := _tops(walls, about, side[1], 0.0)
			var kept := _tops(walls, about, side[1], 1.0 / 3.0)
			about[side[0]] = Field.ROCK
			if about[side[2]] != Field.OPEN and about[side[3]] != Field.OPEN and _tops(walls, about, side[1], 0.0) != was:
				return "a wall seen to the %s moves the top of %s" % [side[1], about]
			about[side[0]] = Field.OPEN
			if _tops(walls, about, side[1], 1.0 / 3.0) != kept:
				return "open land seen to the %s moves the far top of %s" % [side[1], about]
	return ""


## Where the points of a wall's top lie that are at least `far` from its `side` [mm].
func _tops(walls: Walls, about: PackedInt32Array, side: Vector2, far: float) -> Dictionary[Vector2i, bool]:
	var found: Dictionary[Vector2i, bool] = {}
	var shape := walls._made(about, 1)
	for i in shape.points.size():
		var at := _flat(shape.points[i])
		if shape.normals[i] == Vector3.UP and 0.5 - at.dot(side) > far - 0.001:
			found[Vector2i((at * 1000.0).round())] = true
	return found


static func _flat(at: Vector3) -> Vector2:
	return Vector2(at.x, at.z)
