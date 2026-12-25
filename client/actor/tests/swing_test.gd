extends SceneTree
## A level swing (creature_sweep.gd) over generated times, fans, reaches, sides, headings and stops, on
## every kind that has one: what it holds passes over the whole fan as evenly as the world turns it, low
## enough to meet a hero anywhere in it and never beyond its reach; the wind-up tells the side it comes
## from, and that it comes level; one that a stone stops stands still there at first, goes no further and
## comes home the way it came; the feet on the ground stay
## there; nothing jumps or sinks; and a head turns to a sound (creature_listen.gd) and nothing else does.

const Creature := preload("res://actor/creature_figure.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const Listen := preload("res://actor/creature_listen.gd")
const EnemyRecord := preload("res://actor/tests/enemy_record.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const TICK := 1.0 / 64.0
const TIMES := 14
const SEED := 257
## How far off its reach and its even turn the end of it may be [m] (TOUCH of creature_figure_test.gd).
const TOUCH := 0.1
## What the blade must meet: a body this high and with this half its girth [m] (combat_view.gd).
const HERO_HIGH := 27.0 / 32.0
const HERO_GIRTH := 0.15
## No one stands nearer than the two bodies' middles let them [m].
const NEAREST := 0.64
## Who stands at the very edge of the fan is met by the last of the way there, or the first of what it
## carries on [ticks].
const EDGE := 6
## What it holds is no steeper than this once it is drawn [rad]: raised, it would tell of a blow from above.
const LEVEL := 0.35
## What a stone stops stands there for so long [s], and stirs no more than this meanwhile [m].
const STANDS := 0.045
const STIRS := 0.06
## How far a foot that stands may slide, one that turns on its toes under a whole swing too [m]. The most
## in 238 swings of seventeen other seeds was 0.030.
const SKATE := 0.035
## A foot stands as long as some of its sole is no higher than this [m].
const DOWN := 0.006
const SUNK := 0.018
## Its lower foot is never further off the ground than this [m].
const HANGS := 0.012
## The most a part changes its pace by in a tick of the blow and around it [m a tick].
const JUMP := 0.075
## The furthest any part gets in a tick, however quick the blow [m]: one that is suddenly elsewhere does
## so in the eighth of a tick too.
const FURTHEST := 0.32
## The most its head turns in a tick [rad].
const TURNS := 0.25
## The most a part may turn in half a tick as a wind-up takes over from a walk [rad].
const TURNS_OVER := 0.35

var _rng := RandomNumberGenerator.new()
var _soles := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var ran := 0
	for kind: String in Bodies.ROWS:
		if not Bodies.ROWS[kind].has("attack_left"):
			continue
		for check: Callable in [_reaches_as_told, _passes_over_the_fan, _stops_at_a_stone, _moves_as_one, _goes_all_the_way, _takes_over_from_a_walk, _is_cut_short, _hears]:
			if not OS.get_cmdline_user_args().is_empty() and not check.get_method() in OS.get_cmdline_user_args():
				continue
			_rng.seed = SEED
			var failure: String = check.call(kind)
			if failure != "":
				push_error("%s, %s: %s" % [kind, check.get_method(), failure])
				quit(1)
				return
			ran += 1
	if ran == 0:
		push_error("no kind swings")
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _body(kind: String) -> Node3D:
	var body: Node3D = Creature.new(kind, 0)
	root.add_child(body)
	return body


## A swing as a record and the world may have it: {windup, strike, recover} in ticks, {heading, sweep}.
func _swing(kind: String, number: int, stops := false) -> Dictionary:
	var reaches: Vector2 = Bodies.row(kind).reaches
	var half := _rng.randf_range(deg_to_rad(35.0), deg_to_rad(60.0))
	var strike := _rng.randi_range(12, 34)
	var out := {"windup": _rng.randi_range(48, 120), "strike": strike, "recover": _rng.randi_range(56, 130),
		"heading": _rng.randf_range(-PI, PI),
		"sweep": {"reach": _rng.randf_range(reaches.x, reaches.y) * GocchaExplore.UNITS_PER_TILE, "half": half,
			"side": 1 if number % 2 == 0 else -1, "strike": strike}}
	if stops:
		out.strike = _rng.randi_range(1, strike - 1)
		out.sweep.stop = 2.0 * half * out.strike / strike
	return out


## The ticks of one swing with a walk or a stand before it and a stand after, as the world has them.
func _ticks(swing: Dictionary, before := "idle") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var at := Vector3.ZERO
	var ahead := Vector3(sin(swing.heading), 0.0, cos(swing.heading))
	for part: Array in [[before, 40], ["windup", swing.windup], ["strike", swing.strike], ["recover", swing.recover], ["idle", 40]]:
		var start := out.size()
		for i: int in part[1]:
			if part[0] == "move":
				at += ahead * 0.55 * TICK
			out.append({"phase": part[0], "at": at, "start": start, "ticks": part[1], "into": i})
	return out


func _show(body: Node3D, swing: Dictionary, row: Dictionary, tick: float) -> void:
	var timed: bool = not row.phase in ["idle", "move"]
	var told := {"phase": row.phase, "heading": swing.heading, "phase_start_tick": row.start, "phase_end_tick": row.start + row.ticks if timed else 0}
	if timed:
		told.sweep = swing.sweep
	body.present(row.at, told, (tick - row.start) / row.ticks if timed else 0.0, row.ticks * TICK if timed else 0.0, tick * TICK)


## The two ends of the blade, in the world: where the hand is and its point.
func _blade(body: Node3D) -> Array[Vector3]:
	var held: Transform3D = body._bone_place(body._gear.held().bone)
	return [body.global_transform * held.origin, body.global_transform * (held * body._gear.tip(body._row.tip))]


## How far round `at` is from the side a swing begins at [rad].
func _round(swing: Dictionary, at: Vector3) -> float:
	var left := wrapf(atan2(at.x, at.z) - float(swing.heading), -PI, PI)
	return swing.sweep.half + left * float(swing.sweep.side)


## Its record keeps to what it is drawn for.
func _reaches_as_told(kind: String) -> String:
	var record := EnemyRecord.of(kind)
	var reaches: Vector2 = Bodies.row(kind).reaches
	var reach := float(record.attack.reach_units) / GocchaExplore.UNITS_PER_TILE if not record.is_empty() else reaches.x
	return "" if reach >= reaches.x and reach <= reaches.y else "its record has it reach %.3f m and it is drawn for %s" % [reach, reaches]


func _passes_over_the_fan(kind: String) -> String:
	var off := 0.0
	var over := -INF
	var short := -INF
	var highest := 0.0
	var missed := 0.0
	var steep := 0.0
	var where := ""
	for number in TIMES:
		var swing := _swing(kind, number)
		var body := _body(kind)
		var reach: float = float(swing.sweep.reach) / GocchaExplore.UNITS_PER_TILE
		# Heroes at places all over the fan, from as near as they get to where the point still reaches.
		var stand: Array[Vector2] = []
		for i in 60:
			stand.append(Vector2(_rng.randf_range(0.0, 2.0 * swing.sweep.half), _rng.randf_range(NEAREST, reach)))
		var gaps := PackedFloat32Array()
		gaps.resize(stand.size())
		gaps.fill(INF)
		var ticks := _ticks(swing, "move" if number % 3 == 0 else "idle")
		var last: Array[Vector3] = []
		for tick in ticks.size():
			var row := ticks[tick]
			_show(body, swing, row, tick)
			var blade := _blade(body)
			for end in 2:
				blade[end] -= row.at
			if row.phase == "windup" and row.into == int(0.6 * row.ticks) and _round(swing, blade[1]) > swing.sweep.half - 0.3:
				return "six tenths into its wind-up its point is %.2f rad from the side it begins at" % _round(swing, blade[1])
			if row.phase == "windup" and row.into >= int(0.5 * row.ticks):
				steep = maxf(steep, asin(absf((blade[1] - blade[0]).normalized().y)))
			var after: bool = row.phase == "recover" and row.into == 0
			var arm := _arm(body, row.at) + blade
			if row.phase == "strike" or (row.phase == "windup" and row.into >= row.ticks - EDGE) or (row.phase == "recover" and row.into <= EDGE):
				if not last.is_empty():
					for i in stand.size():
						gaps[i] = minf(gaps[i], _gap(swing, stand[i], last, arm))
				last = arm
			if row.phase == "strike" or after:
				var turned: float = 2.0 * swing.sweep.half * (1.0 if after else float(row.into) / row.ticks)
				var out := Vector2(blade[1].x, blade[1].z).length()
				off = maxf(off, absf(_round(swing, blade[1]) - turned) * out)
				over = maxf(over, out - reach)
				short = maxf(short, reach - out)
				highest = maxf(highest, blade[1].y)
		body.free()
		for i in stand.size():
			if gaps[i] > missed:
				missed = gaps[i]
				where = "%.2f rad round and %.2f m off, %s" % [stand[i].x, stand[i].y, swing]
	print("%s: its point is %.3f m off its even turn at most, %.3f m beyond its reach and %.3f short of it, %.2f m up; it passes %.3f m clear of somebody in its fan at most" % [kind, off, over, short, highest, missed])
	print("%s: once drawn, it is %.2f rad off level at most" % [kind, steep])
	if steep > LEVEL:
		return "once drawn, it is %.2f rad off level" % steep
	if missed > TOUCH:
		return "it passes %.3f m clear of one %s" % [missed, where]
	return "" if maxf(maxf(off, over), short) < TOUCH else "its point is %.3f m off its turn, %.3f beyond its reach and %.3f short of it" % [off, over, short]


## Where the arm that holds it is, from the shoulder.
func _arm(body: Node3D, from: Vector3) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var bone: int = body.skeleton.get_bone_parent(body._gear.held().bone)
	for i in 2:
		out.push_front(body.global_transform * body._bone_place(bone).origin - from)
		bone = body.skeleton.get_bone_parent(bone)
	return out


## How far clear of who stands there the arm and the blade pass on their way from `was` to `now` [m].
func _gap(swing: Dictionary, stand: Vector2, was: Array[Vector3], now: Array[Vector3]) -> float:
	var out := INF
	var way: float = swing.heading + (stand.x - swing.sweep.half) * float(swing.sweep.side)
	var middle := Vector3(sin(way), 0.0, cos(way)) * stand.y
	for between in 5:
		for part in was.size() - 1:
			var near := Geometry3D.get_closest_points_between_segments(was[part].lerp(now[part], between / 4.0),
					was[part + 1].lerp(now[part + 1], between / 4.0), middle, middle + Vector3.UP * HERO_HIGH)
			out = minf(out, near[0].distance_to(near[1]))
	return maxf(out - HERO_GIRTH, 0.0)


func _stops_at_a_stone(kind: String) -> String:
	var past := 0.0
	var off := 0.0
	var stirs := 0.0
	for number in TIMES:
		var swing := _swing(kind, number, true)
		var body := _body(kind)
		var stop: float = swing.sweep.stop
		var ticks := _ticks(swing)
		for tick in ticks.size():
			var row := ticks[tick]
			_show(body, swing, row, tick)
			# After that it is on its way home, from wherever it was.
			if row.phase != "strike" and (row.phase != "recover" or row.into > 0.5 * row.ticks):
				continue
			var tip := _blade(body)[1]
			var out := Vector2(tip.x, tip.z).length()
			past = maxf(past, (_round(swing, tip) - stop) * out)
			if row.phase == "recover" and row.into * TICK <= STANDS:
				stirs = maxf(stirs, absf(_round(swing, tip) - stop) * out)
			if row.phase == "recover" and row.into == 0:
				off = maxf(off, absf(_round(swing, tip) - stop) * out)
		body.free()
	print("%s: stopped, its point goes %.3f m past the stone at most and is %.3f m from it as it catches; it stirs %.3f m there before it is thrown back" % [kind, past, off, stirs])
	if stirs > STIRS:
		return "stopped, its point stirs %.3f m" % stirs
	return "" if maxf(past, off) < TOUCH else "stopped, its point goes %.3f m past and is caught %.3f m off" % [past, off]


## Whatever came before it, and stopped or not: no part jumps, none sinks, and a foot on the ground stays.
func _moves_as_one(kind: String) -> String:
	var most := 0.0
	var where := ""
	var sunk := 0.0
	var slid := 0.0
	var slides := ""
	var hung := 0.0
	var hangs := ""
	for number in TIMES:
		var swing := _swing(kind, number, number % 4 > 1)
		var body := _body(kind)
		var ticks := _ticks(swing, "move" if number % 3 == 0 else "idle")
		var last := PackedVector3Array()
		var pace := PackedVector3Array()
		var foot := {}
		for tick in ticks.size():
			var row := ticks[tick]
			_show(body, swing, row, tick)
			var now := PackedVector3Array()
			for bone in body.skeleton.get_bone_count():
				now.append(body.global_transform * body._bone_place(bone).origin)
			now.append(_blade(body)[1])
			var gone := PackedVector3Array()
			for i in last.size():
				gone.append(now[i] - last[i])
			# A blow is as sudden as it is quick, and a stone does stop it at once.
			if tick > 41 and not (row.phase == "strike" or (row.phase == "windup" and row.into > 0.8 * row.ticks) or (row.phase == "recover" and row.into < 3)):
				for i in body.skeleton.get_bone_count():
					var jump := gone[i].distance_to(pace[i])
					if jump > most:
						most = jump
						where = "%s in %s at %d of %d, %s" % [body.skeleton.get_bone_name(i), row.phase, row.into, row.ticks, swing]
			# He is too heavy to leave the ground: one of his feet always bears him.
			var low := INF
			for name: String in ["foot_l", "foot_r"]:
				for corner in _sole(body, name):
					low = minf(low, corner.y)
			if tick >= 40 and low > hung:
				hung = low
				hangs = "in %s at %d of %d, %s" % [row.phase, row.into, row.ticks, swing]
			if row.phase in ["strike", "recover"] or (row.phase == "windup" and row.into > 6):
				for name: String in ["foot_l", "foot_r"]:
					# It turns on what it stands on, so the stillest corner of its sole that is down tells.
					var sole := _sole(body, name)
					var still := INF
					for i in sole.size():
						if foot.has(name) and maxf(sole[i].y, foot[name][0][i].y) < DOWN:
							still = minf(still, sole[i].distance_to(foot[name][0][i]))
					var gone_on: float = foot[name][1] + still if is_finite(still) else 0.0
					foot[name] = [sole, gone_on]
					if gone_on > slid:
						slid = gone_on
						slides = "%s in %s at %d of %d, %s" % [name, row.phase, row.into, row.ticks, swing]
			pace = gone
			last = now
			if tick % 4 == 0:
				sunk = maxf(sunk, -float(Probe.lowest(body.skeleton, 0.0, []).all))
		body.free()
	print("%s: a part changes pace by %.3f m a tick at most, %.3f m in the ground, a standing foot slides %.3f m, both are %.3f m up" % [kind, most, sunk, slid, hung])
	if most > JUMP:
		return "a part jumps by %.3f m: %s" % [most, where]
	if sunk > SUNK:
		return "it goes %.3f m into the ground" % sunk
	if hung > HANGS:
		return "both feet are %.3f m up %s" % [hung, hangs]
	return "" if slid < SKATE else "a standing foot slides %.3f m: %s" % [slid, slides]


## Between ticks as well, nothing is ever suddenly somewhere else.
func _goes_all_the_way(kind: String) -> String:
	const PARTS := 8
	var most := 0.0
	for number in 6:
		var swing := _swing(kind, number, number % 4 > 1)
		var body := _body(kind)
		var ticks := _ticks(swing, "move" if number % 3 == 0 else "idle")
		var last := PackedVector3Array()
		for step in range(39 * PARTS, (ticks.size() - 30) * PARTS):
			var row := ticks[step / PARTS]
			_show(body, swing, row, float(step) / PARTS)
			var now := PackedVector3Array()
			for bone: String in ["head", "hand_l", "hand_r", "arm_lo_r", "foot_l", "foot_r", "shin_l", "shin_r"]:
				now.append(body.global_transform * body._bone_place(body.skeleton.find_bone(bone)).origin)
			for i in last.size():
				var gone := now[i].distance_to(last[i])
				most = maxf(most, gone)
				if gone > FURTHEST / PARTS:
					return "part %d goes %.3f m in an eighth of a tick, in %s at %.1f of %d, %s" % [i, gone, row.phase, float(step) / PARTS - row.start, row.ticks, swing]
			last = now
		body.free()
	print("%s: no part goes further than %.4f m in an eighth of a tick" % [kind, most])
	return ""


## However far into its stride it begins to wind up, and on either side, no part turns over on the way.
func _takes_over_from_a_walk(kind: String) -> String:
	const CASES := 32
	var most := 0.0
	var where := ""
	for number in CASES:
		var body := _body(kind)
		var swing := _swing(kind, number)
		var walk := _rng.randi_range(20, 110)
		var ahead := Vector3(sin(swing.heading), 0.0, cos(swing.heading)) * 0.55 * TICK
		for tick in walk:
			_show(body, swing, {"phase": "move", "at": ahead * tick, "start": 0, "ticks": walk}, tick)
		var last: Array[Quaternion] = []
		for half in 32:
			_show(body, swing, {"phase": "windup", "at": ahead * walk, "start": walk, "ticks": swing.windup}, walk + half * 0.5)
			var now: Array[Quaternion] = []
			for bone in body.skeleton.get_bone_count():
				now.append(body._bone_place(bone).basis.orthonormalized().get_rotation_quaternion())
			for bone in last.size():
				var turn := last[bone].angle_to(now[bone])
				if turn > most:
					most = turn
					where = "%s, %.1f ticks into a wind-up on side %d after %d of a walk" % [body.skeleton.get_bone_name(bone), half * 0.5, swing.sweep.side, walk]
			last = now
		body.free()
	print("%s: taking over from a walk, a part turns %.3f rad in half a tick at most (%s)" % [kind, most, where])
	return "" if most < TURNS_OVER else "a part turns over by %.2f rad: %s" % [most, where]


## Whatever cuts short what it does after a walk, its feet go on from where they are, and so does a head
## that was turned to a sound.
func _is_cut_short(kind: String) -> String:
	const CASES := 96
	var most := 0.0
	var where := ""
	var turned := 0.0
	var hung := 0.0
	for number in CASES:
		var body := _body(kind)
		var swing := _swing(kind, number)
		var then: String = ["idle", "windup"][number % 2]
		var next: String = ["hurt", "move", "windup"][number / 2 % 3]
		var parts := [["idle", 20], ["move", _rng.randi_range(20, 90)], [then, _rng.randi_range(2, 44)], [next, 12 if next == "hurt" else 90]]
		if then == next or next == "windup":
			parts[2][0] = "idle"
		# Nothing but a strike follows a whole wind-up.
		if next != "windup":
			parts.append(["idle", 50])
		var at := Vector3.ZERO
		var ahead := Vector3(sin(swing.heading), 0.0, cos(swing.heading))
		body.heard = {"toward": swing.heading + _rng.randf_range(-1.2, 1.2), "at": 0.1}
		var tick := 0
		var last: Array[Vector3] = []
		var pace: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
		var looked := NAN
		for part: Array in parts:
			# The world tells how long a wind-up is to take, and only then is it cut short.
			var row := {"phase": part[0], "start": tick, "ticks": swing.windup if part[0] == "windup" else part[1]}
			for i: int in mini(part[1], row.ticks):
				if part[0] == "move":
					at += ahead * 0.55 * TICK
				row.at = at
				_show(body, swing, row, tick)
				var feet: Array[Vector3] = []
				var low := INF
				for name: String in ["foot_l", "foot_r"]:
					feet.append(body.global_transform * body._bone_place(body.skeleton.find_bone(name)).origin)
					for corner in _sole(body, name):
						low = minf(low, corner.y)
				if tick > 20:
					hung = maxf(hung, low)
				var look: Vector3 = (body.global_transform * body._bone_place(body.skeleton.find_bone("head"))).basis.z
				var way := atan2(look.x, look.z)
				if is_finite(looked) and tick > 20:
					turned = maxf(turned, absf(wrapf(way - looked, -PI, PI)))
				looked = way
				for foot in last.size():
					var gone := feet[foot] - last[foot]
					var jump := gone.distance_to(pace[foot])
					if tick > 21 and jump > most:
						most = jump
						where = "foot %d in %s %d of %s, %s" % [foot, part[0], i, parts, swing.windup]
					pace[foot] = gone
				last = feet
				tick += 1
		body.free()
	print("%s: cut short, a foot changes pace by %.3f m a tick at most (%s), its head turns %.3f rad in one and both feet are %.3f m up" % [kind, most, where, turned, hung])
	if most > JUMP:
		return "cut short, a foot jumps by %.3f m: %s" % [most, where]
	if turned > TURNS:
		return "cut short, its head turns %.2f rad in a tick" % turned
	return "" if hung < HANGS else "cut short, both feet are %.3f m up" % hung


## What a foot stands and turns on: the corners of its sole and the middle of its heel and toes. It stands level at rest.
func _sole(body: Node3D, name: String) -> Array[Vector3]:
	var bone: int = body.skeleton.find_bone(name)
	if not _soles.has(name):
		var drawn := Probe.posed(body.skeleton).filter(func(vertex: Dictionary) -> bool: return vertex.bone == name)
		var box := AABB(drawn[0].rest, Vector3.ZERO)
		for vertex: Dictionary in drawn:
			box = box.expand(vertex.rest)
		_soles[name] = [Vector3.ZERO, Vector3.RIGHT, Vector3.BACK, Vector3(1.0, 0.0, 1.0), Vector3(0.5, 0.0, 0.0), Vector3(0.5, 0.0, 1.0)].map(func(corner: Vector3) -> Vector3:
			return body.skeleton.get_bone_global_rest(bone).affine_inverse() * (box.position + box.size * corner))
	var out: Array[Vector3] = []
	for corner: Vector3 in _soles[name]:
		out.append(body.global_transform * (body._bone_place(bone) * corner))
	return out


## Whichever way it faces and wherever a sound came from, its head turns there as far as it goes, in its own
## time, back again when nothing follows, and what does not turn with the head stays as it was.
func _hears(kind: String) -> String:
	for number in TIMES:
		var body := _body(kind)
		var twin := _body(kind)
		var heading := _rng.randf_range(-PI, PI)
		var toward := heading + _rng.randf_range(-PI, PI)
		var at := 1.0 + _rng.randf()
		var asked := clampf(wrapf(toward - heading, -PI, PI), -Listen.FURTHEST, Listen.FURTHEST)
		var head: int = body.skeleton.find_bone("head")
		var listening := _turns_with(body.skeleton, Bodies.ROWS[kind].listens.keys())
		for step in 64 * 7:
			var clock := at - 0.5 + step * TICK
			if clock >= at:
				body.heard = {"toward": toward, "at": at}
			for one: Node3D in [body, twin]:
				one.present(Vector3.ZERO, {"phase": "idle", "heading": heading}, 0.0, 0.0, clock)
			var way: Vector3 = body._bone_place(head).basis * (twin._bone_place(head).basis.inverse() * Vector3.BACK)
			var turned := atan2(way.x, way.z)
			var since := clock - at
			if since < Listen.STARTS and absf(turned) > 0.001:
				return "its head turns before it can have heard"
			if since > Listen.FINDS and since < Listen.WAITS and absf(turned - asked) > 0.03:
				return "its head is turned %.2f rad to a sound %.2f round" % [turned, asked]
			if since > Listen.WAITS + Listen.GOES_BACK and absf(turned) > 0.001:
				return "its head stays turned"
			for bone in body.skeleton.get_bone_count():
				if not bone in listening and not body._bone_place(bone).is_equal_approx(twin._bone_place(bone)):
					return "%s moves as it hears" % body.skeleton.get_bone_name(bone)
		body.free()
		twin.free()
	return ""


## The bones of these names and all that hang from them.
func _turns_with(skeleton: Skeleton3D, names: Array) -> Array[int]:
	var out: Array[int] = []
	for bone in skeleton.get_bone_count():
		var up := bone
		while up >= 0 and not skeleton.get_bone_name(up) in names:
			up = skeleton.get_bone_parent(up)
		if up >= 0:
			out.append(bone)
	return out
