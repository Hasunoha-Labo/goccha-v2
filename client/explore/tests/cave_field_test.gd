extends SceneTree
## How walls go and how sight dims below ground, over time and turn of the view, read from the
## texture everything is drawn from. The numbers of sight are v1's (goccha 97d5acbc
## zone_fog_mask.gd), those of the walls about a body what the owner approved (#118), written
## out here so that a change of the tuning shows.

const Field := preload("res://explore/cave/cave_field.gd")
const Look := preload("res://explore/cave/cave_look.gd")
const Walls := preload("res://explore/cave/cave_walls.gd")
const Cracks := preload("res://explore/cave/cave_cracks.gd")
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
			_every_place_has_its_walls, _cracks_run_on_over_what_was_seen, _no_crack_goes_on_past_a_gap, _cracks_are_few_and_unlike,
			_a_crack_once_drawn_stays, _walls_meet_without_a_gap, _masonry_tops_have_no_needless_sliver],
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


## The simulation and stone_walls.json name the same kinds of place; every place resolves its
## look, generated places work from definitions alone, and missing places or fields are refused.
func _every_place_has_its_walls() -> String:
	var told: Array[String] = []
	for row: String in FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://") + LAYOUTS).split("\n"):
		if row.begins_with("style\t"):
			told.append(row.get_slice("\t", 1))
	told.sort()
	for named: Array in [Look.places().keys(), Look.pictures().keys()]:
		named.sort()
		if named != Array(told):
			return "walls for %s, places %s" % [named, told]
	for place in told:
		var look := Look.walls(place)
		if look.is_empty() or look.side_picture == null or look.top_picture == null:
			return "a picture of %s is missing" % place
	for absent: String in ["", "cellar"]:
		if not Look.look_for(absent).is_empty():
			return "undefined place '%s' was not refused" % absent
	var sample_face := {"folder": "v1", "picture": "tile_bedrock", "wide_metres": 12, "high_metres": 12}
	var generated := []
	for kind: String in ["built", "cut", "laid"]:
		for grey: bool in [false, true]:
			generated.append({
				"id": "gen_%s_%s" % [kind, "g" if grey else "c"],
				"stone": kind, "side_tint": "#a1b2c3", "top_tint": "#d4e5f6", "grey": grey,
				"face": sample_face, "cap": sample_face,
			})
	var parsed := Look.read_places({"places": generated})
	if parsed.has("error") or parsed.places.size() != generated.size():
		return "generated places failed: %s" % parsed
	for row: Dictionary in generated:
		var look := Look.look_for(row.id, parsed.places)
		if look.is_empty() or look.stone != Look.STONE_KINDS[row.stone] or look.grey != row.grey \
				or look.side_tint != Color(row.side_tint) or look.top_tint != Color(row.top_tint) \
				or look.side_picture == null or look.top_picture == null:
			return "generated place %s gave %s" % [row.id, look]
	for drop: String in ["stone", "side_tint", "top_tint", "grey", "face", "cap"]:
		var broken: Dictionary = generated[0].duplicate(true)
		broken.erase(drop)
		var refused := Look.read_places({"places": [broken]})
		if not refused.has("error") or not String(refused.error).contains(broken.id):
			return "dropping %s was not refused: %s" % [drop, refused]
	for bad: Array in [
		["stone", "carved"], ["side_tint", "a1b2c3"], ["top_tint", "#A1B2C3"], ["grey", 1],
	]:
		var broken: Dictionary = generated[0].duplicate(true)
		broken[bad[0]] = bad[1]
		var refused := Look.read_places({"places": [broken]})
		if not refused.has("error") or not String(refused.error).contains(broken.id):
			return "bad %s=%s was not refused: %s" % [bad[0], bad[1], refused]
	return ""


## Cracks start in a wall seen to be about to give way, run on over the walls beside it, and lie on
## none that was not seen. What stands where nobody saw changes nothing that is drawn.
func _cracks_run_on_over_what_was_seen() -> String:
	var weak := Vector2i(8, 5)
	var land := _land([Rect2i(1, 6, 14, 3)])
	if not _cracked(Walls.new(_field(land), Look.walls("crypt"))).is_empty():
		return "sound walls are cracked"
	land[weak].cracked = true
	var field := _field(land)
	var walls := Walls.new(field, Look.walls("crypt"))
	var over := _cracked(walls)
	if not over.has(weak) or over.size() < 3 or over.any(func(cell: Vector2i) -> bool: return cell.y != weak.y):
		return "cracks from %s are over %s" % [weak, over]
	var gone := field.learn({weak: {"ground": "stone", "visible": true}})
	gone.merge(walls.cracks.learn(gone))
	if not _cracked(walls).is_empty() or not over.all(func(cell: Vector2i) -> bool: return gone.has(cell)):
		return "a wall that is gone is still cracked, told to build only %s again" % [gone.keys()]
	# The same wall, with all from the next cell to the right on not seen, whatever it is.
	var drawn: Array[Array] = []
	for hidden: String in ["rock", "stone"]:
		var seen := {}
		for cell: Vector2i in land:
			if cell.x <= weak.x:
				seen[cell] = land[cell]
			elif hidden == "stone":
				land[cell] = {"ground": "stone", "visible": false}
		drawn.append(_cracked(Walls.new(_field(seen), Look.walls("crypt"))))
		if not drawn[-1].has(weak) or drawn[-1].any(func(cell: Vector2i) -> bool: return cell.x > weak.x):
			return "cracks at the end of what was seen are over %s" % [drawn[-1]]
	return "" if drawn[0] == drawn[1] else "what was not seen tells: %s" % [drawn]


## A wall seen past a cell that was not keeps no far end of a crack once that cell turns out open.
func _no_crack_goes_on_past_a_gap() -> String:
	for weak in range(4, 12):
		for way: int in [-1, 1]:
			var land := _land([Rect2i(1, 6, 14, 3)])
			var gap := Vector2i(weak + way, 5)
			land[Vector2i(weak, 5)].cracked = true
			land.erase(gap)
			var field := _field(land)
			var walls := Walls.new(field, Look.walls("crypt"))
			walls.cracks.learn(field.learn({gap: {"ground": "stone", "visible": true}}))
			var past := _cracked(walls).filter(func(cell: Vector2i) -> bool: return (cell.x - gap.x) * way > 0)
			if not past.is_empty():
				return "the crack from %d goes on past the gap at %s over %s" % [weak, gap, past]
	return ""


## About rooms of weak walls, seen at once: each stretch has a crack, they start further apart than
## one reaches, each stays on the straight wall it starts in, and no two near each other are alike.
func _cracks_are_few_and_unlike() -> String:
	var count := 0
	for shift in 12:
		var land := _land([Rect2i(2 + shift % 3, 3 + shift / 3, 9, 6), Rect2i(6, 12, 2, 2)])
		for cell: Vector2i in land:
			land[cell].cracked = land[cell].ground == "rock"
		var field := _field(land)
		var cracks := Cracks.new(field)
		var starts := cracks._starts
		count += starts.size()
		for at: Vector3i in cracks._drawn:
			var first := at
			while cracks._drawn.has(Cracks._beside(first, -1)):
				first = Cracks._beside(first, -1)
			if not range(16).any(func(off: int) -> bool: return starts.has(Cracks._beside(first, off))):
				return "no crack starts along the wall of %s" % at
		for at: Vector3i in starts:
			var crack := starts[at]
			for off in range(-crack.left, crack.right + 1):
				if not cracks._drawn.has(Cracks._beside(at, off)):
					return "the crack from %s runs past the end of its wall" % at
			for off in range(1, Look.CRACK_REACH + 1):
				if starts.has(Cracks._beside(at, off)):
					return "cracks start at %s and %d cells on" % [at, off]
			for other: Vector3i in starts:
				var its := starts[other]
				if at != other and crack.row == its.row and crack.mirrored == its.mirrored and crack.column == its.column \
						and Vector2(at.x - other.x, at.y - other.y).length() < 4.0:
					return "the cracks from %s and %s are alike" % [at, other]
	return "" if count > 60 else "only %d cracks" % count


## Along weak walls that come into sight cell by cell, from either end and round a corner, nothing
## moves on a side that was drawn, and cracks still run over several cells of every stretch.
func _a_crack_once_drawn_stays() -> String:
	var land := _land([Rect2i(1, 2, 13, 2), Rect2i(12, 2, 2, 13)])
	for cell: Vector2i in land:
		land[cell].cracked = land[cell].ground == "rock"
	for end: Vector2i in [Vector2i(1, 2), Vector2i(13, 14)]:
		var way := land.keys()
		way.sort_custom(func(one: Vector2i, other: Vector2i) -> bool:
			return (one - end).length_squared() < (other - end).length_squared())
		var field := Field.new(SIZE)
		var cracks := Cracks.new(field)
		var laid: Dictionary[Vector3i, Array] = {}
		for cell: Vector2i in way:
			var bared := cracks.learn(field.learn({cell: land[cell]}))
			if not bared.is_empty():
				return "seeing %s takes cracks off %s" % [cell, bared.keys()]
			for at: Vector3i in cracks._drawn:
				var over := Array(cracks.over(Vector2i(at.x, at.y))).filter(func(code: float) -> bool:
					return code > 0.0 and (int(code) - 1) >> 8 & 3 == at.z)
				if laid.get_or_add(at, over) != over:
					return "seeing %s changes the cracks of %s from %s to %s" % [cell, at, laid[at], over]
		var bare := laid.values().filter(func(over: Array) -> bool: return over.is_empty()).size()
		var longest: int = cracks._starts.values().map(func(crack: Dictionary) -> int: return crack.left + crack.right).max()
		if bare * 2 > laid.size() or longest < 2 or cracks._starts.size() * 3 > laid.size():
			return "%d cracks up to %d long leave %d of %d sides bare" % [cracks._starts.size(), longest, bare, laid.size()]
	return ""


## The cells of the walls whose mesh says that a crack lies over them.
func _cracked(walls: Walls) -> Array[Vector2i]:
	var chunk := Node3D.new()
	walls.build(chunk, Rect2i(Vector2i.ZERO, SIZE), func(_cell: Vector2i) -> float: return 0.0)
	var arrays: Array = (chunk.get_child(0) as MeshInstance3D).mesh.surface_get_arrays(0)
	chunk.free()
	var found: Dictionary[Vector2i, bool] = {}
	for i: int in arrays[Mesh.ARRAY_TEX_UV].size():
		if arrays[Mesh.ARRAY_CUSTOM0][i * 4] > 0.0:
			found[Vector2i(arrays[Mesh.ARRAY_TEX_UV][i])] = true
	return found.keys()


## Two walls of masonry beside each other end in the same points where they meet, at every height and
## whatever is known around them: from one that lacks a point the other strays, and what is
## behind shows through the gap. crates/rock holds the same for rock.
func _walls_meet_without_a_gap() -> String:
	var walls := Walls.new(_field(_land([])), Look.walls("crypt"))
	# The ten cells about two walls, the second to the right of the first.
	for code in range(0, 59049, 7):
		var about := {Vector2i(0, 0): Field.ROCK, Vector2i(1, 0): Field.ROCK}
		var rest := code
		for y in range(-1, 2):
			for x in range(-1, 3):
				if not about.has(Vector2i(x, y)):
					about[Vector2i(x, y)] = rest % 3
					rest /= 3
		for i in Look.INSET.size():
			var joints: Array[Dictionary] = []
			for cell: Vector2i in [Vector2i(0, 0), Vector2i(1, 0)]:
				var beside := PackedInt32Array()
				for side in Field.AROUND:
					beside.append(about[cell + side])
				var joint := {}
				for point: Array in walls._ring(beside, Look.INSET[i], 0.0):
					# A corner past an open side's edge, there beside what is not seen, meets nothing.
					if absf(point[0].x + cell.x - 0.5) < 0.0001:
						joint[roundi(point[0].z * 1000.0)] = true
				joints.append(joint)
			var end := roundi(500.0 - Look.INSET[i] * 1000.0)
			for z: int in joints[0].merged(joints[1]):
				if absi(z) <= end and not (joints[0].has(z) and joints[1].has(z)):
					return "%s meets %s at height %d of %s" % [joints[0].keys(), joints[1].keys(), i, about]
	return ""


## Whatever stands around it, the top of a wall of masonry is filled whole, and no corner of it lies
## within the circle through a triangle's three. Their corners stray, so any other cut breaks the
## light along other lines.
func _masonry_tops_have_no_needless_sliver() -> String:
	var walls := Walls.new(_field(_land([])), Look.walls("crypt"))
	for code in 6561:
		var about := PackedInt32Array()
		var rest := code
		for i in 8:
			about.append(rest % 3)
			rest /= 3
		var shape := walls._made(about)
		var ring := PackedVector2Array()
		for i in shape.points.size():
			if shape.normals[i] == Vector3.UP:
				ring.append(Vector2(shape.points[i].x, shape.points[i].z))
		var first := shape.points.size() - ring.size()
		var filled := 0.0
		for t in range(0, shape.order.size(), 3):
			if shape.order[t] < first:
				continue
			var a := ring[shape.order[t] - first]
			var b := ring[shape.order[t + 1] - first] - a
			var c := ring[shape.order[t + 2] - first] - a
			filled += absf(b.cross(c)) * 0.5
			var middle := (c * b.length_squared() - b * c.length_squared()).orthogonal() / (b.cross(c) * 2.0)
			for point in ring:
				if point.distance_to(a + middle) < middle.length() - 0.0005:
					return "within the circle through %s lies the corner %s of the top of %s" % [[a, a + b, a + c], point, about]
		var whole := 0.0
		for i in ring.size():
			whole += ring[i].cross(ring[(i + 1) % ring.size()]) * 0.5
		if absf(filled - absf(whole)) > 0.0005:
			return "%.4f m2 of the top of %s are filled, of %.4f" % [filled, about, absf(whole)]
	return ""
