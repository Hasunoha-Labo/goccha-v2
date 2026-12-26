extends SceneTree
## The trial of onward.gd (#265, #74) in numbers, as Godot has them, here on the fox and on each of the others in onward_<kind>_test.gd: at every speed the run fits and in every turn the rules may ask for, a
## foot that carries stands still on the ground; whatever the rules say next and whenever they say it, nothing jumps between two frames; and what they say is
## seen from the very next frame. The kinds of the list are judged by ``just wildlife check``, not here.

const Wildlife := preload("res://wildlife/wildlife.gd")
const Onward := preload("res://wildlife/onward.gd")
const Film := preload("res://wildlife/tests/onward_film.gd")
const BODIES := ["fox"]
## The limits of tools/art/wildlife/limits.py: a foot that stands [m], and what a change may add to the quickest a point goes by itself [m in 1/60 s].
const SLIP := 0.02
const POP := 0.06
## The same foot as the body is turned over it at the speed at which it runs: a cell [m].
const TURNED := 1.0 / 32.0
## Nobody turns quicker, and what is asked for beyond that breaks nothing [degrees a second].
const TURNS := [0.0, 60.0, 115.0, 160.0, 200.0]
const BEYOND := 720.0
## What may go under the ground, or a foot that carries stay over it: half a cell, as limits.py has it for a change [m].
const DEEP := 0.5 / 32.0
## How much longer than in its steady run it may be without a foot on the ground as its speed changes, where chance tells it what to do next, and how long out of a walk that is
## a hop [s]. A foot that is up already cannot come down at once, and neither do the legs whirl for it nor is the trunk pulled down to it.
const LONGER := 1.0 / 20.0
const HOPPED := 0.39
## How much the height of the trunk may bend: how much farther it goes in a tick at 60 a second than in the one before [m], in what is added to its motion, which a jump would
## bend by all of itself, and in the whole of it, which at the quickest run goes with the motion's own; and how far a hock may come over its hip:
## so that the leg, half a cell to either side of it, is not over the top of the tail.
const ADDS := 0.015
const BENDS := 0.0235
const HOCKS := {"fox": 1.3 / 32.0, "rabbit": 1.7 / 32.0, "deer": 1.3 / 32.0, "wolf": 1.3 / 32.0, "boar": 1.3 / 32.0, "bear": 1.3 / 32.0}
## How far the shoulders go over for every m/s² of the turn at the least, as long as that is less than STEEPEST; and how far the head may, which keeps its eyes level [degrees].
const LEANS := 1.0
const STEEPEST := 20.0
const LEVEL := 12.0
## How often a second a foot is looked at. It carries for a thirtieth of a second or, in the rabbit, a fiftieth: at 60 frames a second it is seen once or twice in that, and nothing can be said of how far it slides.
const OFTEN := 960

var _wrong: Array[String] = []
var _figures := false
var _soles_cache := {}
var _skin_cache := {}


func _initialize() -> void:
	_run.call_deferred()


func _bodies() -> Array:
	return BODIES


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	_figures = "--figures" in args
	var chosen: Array[String] = []
	for arg in args:
		if arg.begins_with("--only="):
			for one in arg.trim_prefix("--only=").split(",", false):
				chosen.append(one)
	var bodies: Array = chosen if not chosen.is_empty() else _bodies()
	for id: String in bodies:
		var t0 := Time.get_ticks_msec()
		var row := Wildlife.row(id)
		var fits: Array = row.motions.run.fits_mps
		# It is still running somewhat slower than its run fits, where its walk would be hurried.
		var slowest := Onward.KEEPS * minf(fits[0], Onward.HURRIED * float(row.motions.move.speed_mps))
		for part: float in [-1.0, 0.0, 0.25, 0.5, 0.7, 0.9, 1.0]:
			var speed := lerpf(fits[0], fits[1], part) if part >= 0.0 else lerpf(slowest, fits[0], 0.3)
			for turn: float in TURNS:
				var slip := _slip(id, row, speed, turn)
				if _figures:
					print("%s %.1f m/s, %d degrees/s: a foot slides %.4f m" % [id, speed, turn, slip])
				_expect(slip <= (SLIP if turn == 0.0 else TURNED), "%s: a foot that carries slides %.4f m at %.1f m/s, turned by %d degrees/s" % [id, slip, speed, turn])
			for turn: float in TURNS.slice(1):
				for side: float in [1.0, -1.0]:
					_leans(id, row, speed, side * turn)
		for rate: int in [30, 60]:
			_any(id, row, rate)
		_holds(id)
		_treads(id, row)
		_carried(id, row)
		if "bite" in row.motions:
			_bites(id, row)
		if _figures:
			print("%s done in %.2fs" % [id, (Time.get_ticks_msec() - t0) / 1000.0])
	for line in _wrong:
		push_error(line)
	if _wrong.is_empty():
		print("onward: %d bodies" % bodies.size())
		print("GOCCHA_TEST_OK")
	quit(0 if _wrong.is_empty() else 1)


func _expect(right: bool, what: String) -> void:
	if not right and what not in _wrong:
		_wrong.append(what)


## How far any corner of a sole gets from where it was as the foot came to carry, for as long as the list says that it does [m].
func _slip(id: String, row: Dictionary, speed: float, turn: float) -> float:
	const rate := OFTEN
	var node := Wildlife.body(id)
	root.add_child(node)
	var one := Onward.new(row, node, 7)
	var run: Dictionary = row.motions.run
	var soles := _soles_of(id, node, one.bones)
	var contacts := []
	for said: Dictionary in run.contacts:
		var bone := one.bones.find_bone(said.joint)
		contacts.append([said.joint, bone, float(said.start), float(said.share), soles[bone]])
	var trod := {}
	var out := 0.0
	var at := Vector3.ZERO
	var heading := 0.0
	var dturn := deg_to_rad(turn) / rate
	var step := speed / rate
	var dt := 1.0 / rate
	var warmup := rate / 4
	for i in roundi(4.0 * float(run.stride_m) * rate / speed) + warmup:
		heading += dturn
		at += Vector3(sin(heading), 0.0, cos(heading)) * step
		one.show(dt, speed, heading, "", i * dt)
		var xform := Transform3D(Basis(Vector3.UP, heading), at)
		node.transform = xform
		if i < warmup:
			continue
		var strides := one.strides()
		for c: Array in contacts:
			if fposmod(strides - c[2], 1.0) > c[3]:
				trod.erase(c[0])
				continue
			var world := xform * one.bones.get_bone_global_pose(c[1])
			var corners: Array = c[4]
			if c[0] not in trod:
				var first := []
				for corner: Vector3 in corners:
					first.append(world * corner)
				trod[c[0]] = first
			else:
				var kept: Array = trod[c[0]]
				for k in corners.size():
					var off: Vector3 = world * corners[k] - kept[k]
					out = maxf(out, Vector2(off.x, off.z).length())
	node.free()
	return out


## Nothing in its film asks more of its feet than they hold, however it sets off, turns and stops.
func _holds(id: String) -> void:
	var last := Vector3.ZERO
	var most := 0.0
	var fastest := 0.0
	for moment: Array in Film.moments(Film.COURSES[id], 0.0, Film.GRIP[id]):
		most = maxf(most, (moment[0] - last).length() * Film.FPS)
		fastest = maxf(fastest, moment[0].length())
		last = moment[0]
	if _figures:
		print("%s: its film changes its velocity by %.2f m/s² at the most, and it goes %.2f m/s" % [id, most, fastest])
	_expect(most <= Film.GRIP[id] + 0.01 and fastest > 5.0, "%s: its film asks for %.2f m/s², at %.2f m/s" % [id, most, fastest])


## Whatever it is told next, at any moment and as hard as its feet hold: a sole on the ground slides no further than in the steady run, and as it sets off, brakes and turns
## it is never longer without a foot on the ground than it is there.
func _treads(id: String, row: Dictionary) -> void:
	var fits: Array = row.motions.run.fits_mps
	var steady := 0.0
	for part: float in [0.0, 0.25, 0.5, 0.75, 1.0]:
		steady = maxf(steady, _trod(id, row, [[1.5, lerpf(fits[0], fits[1], part), 0.0]], 480, true)[2])
	# In a walk that is a hop it is in the air for as long as it hops.
	var hops: float = _trod(id, row, [[2.0, float(row.motions.move.speed_mps), 0.0]], 480, true)[2]
	var courses := _courses(id, row)
	for name: String in courses:
		var seen := _trod(id, row, courses[name], 480, false)
		if _figures:
			print("%s, %s: out of its walk without a foot on the ground for %.3f s, as it walks %.3f" % [id, name, seen[5], hops])
			print("%s, %s: a sole on the ground slides %.4f m straight on and %.4f in a turn, %s; without a foot on the ground for %.3f s as its speed changes, %s; in the steady run %.3f" % [id, name, seen[0], seen[1], seen[3], seen[2], seen[4], steady])
		_expect(seen[0] <= SLIP and seen[1] <= TURNED, "%s, %s: a sole on the ground slides %.4f m straight on and %.4f in a turn, %s" % [id, name, seen[0], seen[1], seen[3]])
		var more := 1.0 / 240.0 if name == "its film" else LONGER
		_expect(seen[2] <= steady + more, "%s, %s: without a foot on the ground for %.3f s, %s; at the most %.3f" % [id, name, seen[2], seen[4], steady + more])
		var most := steady + more if hops == 0.0 else hops + more if name == "its film" else HOPPED
		_expect(seen[5] <= most, "%s, %s: without a foot on the ground for %.3f s out of its walk; at the most %.3f" % [id, name, seen[5], most])


## Its film, and what chance has it told.
func _courses(id: String, row: Dictionary) -> Dictionary:
	var courses := {"its film": Film.COURSES[id]}
	for seed_ in 10:
		var chance := RandomNumberGenerator.new()
		chance.seed = seed_
		var orders := []
		for i in 16:
			var act: Array = _acts(row)[chance.randi_range(0, _acts(row).size() - 1)]
			orders.append([chance.randf_range(0.02, 0.8), act[0], chance.randf_range(-TURNS[-1], TURNS[-1]) if act[0] > 0.0 else 0.0, act[1]])
		courses["no. %d" % seed_] = orders
	return courses


## Its trunk goes as its motion has it go: what is added to it never jumps, whatever it is told and whenever, and also as it stands. Nor does it ever take
## more strides a second than at its quickest, or fold a leg so far that the hock comes out over the hip.
func _carried(id: String, row: Dictionary) -> void:
	const rate := 60
	var quickest: float = float(row.motions.run.fits_mps[1]) / float(row.motions.run.stride_m)
	var courses := _courses(id, row)
	for name: String in courses:
		var node := Wildlife.body(id)
		root.add_child(node)
		var one := Onward.new(row, node, 7)
		var goes := Vector3.ZERO
		var heading := 0.0
		var faces := 0.0
		var now := 0.0
		var stood := true
		var strides := one.strides()
		var added := []
		var highs := []
		# Each with when it was: how much bends what is added to the trunk, and its whole way, strides a second, a hock over its hip.
		var most := [[0.0, ""], [0.0, ""], [0.0, ""], [-INF, ""]]
		for order: Array in courses[name]:
			for i in maxi(1, roundi(order[0] * rate)):
				heading += deg_to_rad(order[2]) / rate
				now += 1.0 / rate
				goes = goes.move_toward(Vector3(sin(heading), 0.0, cos(heading)) * float(order[1]), Film.GRIP[id] / rate)
				var stands := goes.length() <= Onward.STANDS
				if not stands:
					faces = atan2(goes.x, goes.z)
				one.show(1.0 / rate, goes.length(), faces, order[3] if order.size() > 3 and (stands != (order[3] in ["stalk", "low"])) else "", now)
				var trunk := one.bones.get_bone_global_pose(0)
				highs = highs.slice(-2) + [trunk.origin.y]
				added = added.slice(-2) + [trunk.origin.y - one.asked_height()]
				var seen := [
					absf(added[-1] - 2.0 * added[1] + added[0]) if added.size() == 3 else 0.0,
					absf(highs[-1] - 2.0 * highs[1] + highs[0]) if highs.size() == 3 else 0.0,
					0.0 if stands or stood else (one.strides() - strides) * rate,
					_hock(one, trunk) if one.clip == "run" else -INF,
				]
				for k in most.size():
					if seen[k] > most[k][0]:
						most[k] = [seen[k], "%.2f s, %s, %.1f m/s" % [now, one.clip, goes.length()]]
				stood = stands
				strides = one.strides()
		node.free()
		var what := "%s, %s" % [id, name]
		if _figures:
			print("%s: what is added to its trunk bends by %.4f m, %s; its way bends by %.4f m, %s; %.2f strides a second, %s, at its quickest %.2f; a hock %.4f m over the hip, %s" % [what, most[0][0], most[0][1], most[1][0], most[1][1], most[2][0], most[2][1], quickest, most[3][0], most[3][1]])
		_expect(most[0][0] <= ADDS, "%s: what is added to its trunk bends by %.4f m, %s" % [what, most[0][0], most[0][1]])
		_expect(most[1][0] <= BENDS, "%s: the way of its trunk bends by %.4f m, %s" % [what, most[1][0], most[1][1]])
		_expect(most[2][0] <= quickest + 0.01, "%s: takes %.2f strides a second, %s; at its quickest %.2f" % [what, most[2][0], most[2][1], quickest])
		_expect(most[3][0] <= HOCKS[id], "%s: a hock is %.4f m over its hip, %s" % [what, most[3][0], most[3][1]])


## How far the higher hock is over its hip, seen from the trunk [m].
func _hock(one: Onward, trunk: Transform3D) -> float:
	var out := -INF
	for leg in ["b_l", "b_r"]:
		var hip := one.bones.get_bone_global_pose(one.bones.find_bone("thigh_" + leg)).origin
		var hock := one.bones.get_bone_global_pose(one.bones.find_bone("shin_" + leg)).origin
		out = maxf(out, (hock - hip).dot(trunk.basis.y.normalized()))
	return out


## [How far a sole on the ground slides straight on, and in a turn [m]; how long it is without one there while its speed changes, or with ``steady`` at all [s];
## when the one was, and the other; and how long without one where it was at its walk [s]].
func _trod(id: String, row: Dictionary, course: Array, rate: int, steady: bool) -> Array:
	# So near to the ground it is on it.
	const ON := 0.004
	var node := Wildlife.body(id)
	root.add_child(node)
	var one := Onward.new(row, node, 7)
	var soles := _soles_of(id, node, one.bones)
	var out := [0.0, 0.0, 0.0, "", "", 0.0]
	var walks := false
	var goes := Vector3.ZERO
	var at := Vector3.ZERO
	var heading := 0.0
	var faces := 0.0
	var now := 0.0
	var trod := {}
	var left := -1.0
	var speed := 0.0
	for order: Array in course:
		for i in maxi(1, roundi(order[0] * rate)):
			heading += deg_to_rad(order[2]) / rate
			now += 1.0 / rate
			var wants := Vector3(sin(heading), 0.0, cos(heading)) * float(order[1])
			goes = wants if steady else goes.move_toward(wants, Film.GRIP[id] / rate)
			var stands := goes.length() <= Onward.STANDS
			var turns := not stands and absf(angle_difference(faces, atan2(goes.x, goes.z))) > 1e-4
			if not stands:
				faces = atan2(goes.x, goes.z)
			at += goes / rate
			node.transform = Transform3D(Basis(Vector3.UP, faces), at)
			one.show(1.0 / rate, goes.length(), faces, order[3] if order.size() > 3 and (stands != (order[3] in ["stalk", "low"])) else "", now)
			if steady and now < 0.5:
				continue
			var when := "%.2f s, %s, %.1f m/s" % [now, one.clip, goes.length()]
			var on := false
			for bone: int in soles:
				var low := INF
				var middle := Vector3.ZERO
				for corner: Vector3 in soles[bone]:
					var spot: Vector3 = one.bones.global_transform * one.bones.get_bone_global_pose(bone) * corner
					low = minf(low, spot.y)
					middle += Vector3(spot.x, 0.0, spot.z) / soles[bone].size()
				if low >= ON:
					trod.erase(bone)
					continue
				on = true
				if bone not in trod:
					trod[bone] = [middle, false]
				trod[bone][1] = trod[bone][1] or turns
				var far: float = middle.distance_to(trod[bone][0])
				var side := 1 if trod[bone][1] else 0
				if far > out[side]:
					out[side] = far
					if far / [SLIP, TURNED][side] >= maxf(out[0] / SLIP, out[1] / TURNED):
						out[3] = "%s at %s" % [one.bones.get_bone_name(bone), when]
			if on:
				left = now
				speed = goes.length()
				walks = false
			elif left >= 0.0 and (steady or absf(goes.length() - speed) > 0.01):
				walks = walks or one.clip == "move"
				if walks and not steady:
					out[5] = maxf(out[5], now - left)
				elif now - left > out[2]:
					out[2] = now - left
					out[4] = when
	node.free()
	return out


## It takes a turn with its trunk, to the side to which it turns, and its feet stay on the ground.
func _leans(id: String, row: Dictionary, speed: float, turn: float) -> void:
	const rate := 120
	var node := Wildlife.body(id)
	root.add_child(node)
	var one := Onward.new(row, node, 7)
	var run: Dictionary = row.motions.run
	var soles := _soles_of(id, node, one.bones)
	var skin := _skin_of(id, node, one.bones)
	var rigid: Array = skin[0]
	var blend: Array = skin[1]
	var chest_bone := one.bones.find_bone("chest")
	var head_bone := one.bones.find_bone("head")
	var contacts := []
	for said: Dictionary in run.contacts:
		var bone := one.bones.find_bone(said.joint)
		contacts.append([bone, float(said.start), float(said.share), soles[bone]])
	var n_bones := one.bones.get_bone_count()
	var poses: Array[Transform3D] = []
	poses.resize(n_bones)
	var trunk := 0.0
	var head := 0.0
	var seen := 0
	var low := 0.0
	var high := 0.0
	for i in rate / 2 + ceili(float(run.stride_m) * rate / speed):
		one.show(1.0 / rate, speed, deg_to_rad(turn) * i / rate, "", i / float(rate))
		if i < rate / 2:
			continue
		for bone in n_bones:
			poses[bone] = one.bones.get_bone_global_pose(bone)
		trunk += rad_to_deg(asin(poses[chest_bone].basis.y.normalized().x))
		head = maxf(head, absf(rad_to_deg(asin(poses[head_bone].basis.y.normalized().x))))
		seen += 1
		for item: Array in rigid:
			var pose: Transform3D = poses[item[0]]
			for p: Vector3 in item[1]:
				var y := (pose * p).y
				if y < low:
					low = y
		for point: Array in blend:
			var y := 0.0
			for hold: Array in point:
				y += hold[2] * (poses[hold[0]] * hold[1]).y
			if y < low:
				low = y
		var strides := one.strides()
		for c: Array in contacts:
			if fposmod(strides - c[1], 1.0) <= c[2]:
				var pose: Transform3D = poses[c[0]]
				var lowest := INF
				for corner: Vector3 in c[3]:
					lowest = minf(lowest, (pose * corner).y)
				high = maxf(high, lowest)
	node.free()
	trunk /= seen
	var pull := speed * deg_to_rad(turn)
	var what := "%s at %.1f m/s, turned by %d degrees/s" % [id, speed, turn]
	if _figures:
		print("%s: its shoulders lean %.1f degrees to the left, its head %.1f at the most; %.4f m under the ground, a foot that carries %.4f over it" % [what, trunk, head, -low, high])
	_expect(trunk * signf(turn) >= minf(LEANS * absf(pull), STEEPEST), "%s: its shoulders lean %.1f degrees to the left" % [what, trunk])
	_expect(head <= LEVEL, "%s: its head leans %.1f degrees" % [what, head])
	_expect(-low <= DEEP, "%s: %.4f m of it are under the ground" % [what, -low])
	_expect(high <= DEEP, "%s: a foot that carries is %.4f m over the ground" % [what, high])


## What the rules may say, one thing after another and each for as long as chance has it, down to a single tick: as hard as its feet hold and as quickly as anybody
## turns, over many chances; and beyond all that, from its quickest run to a stand in one tick and round twice a second, where a longer leg throws its knee as much farther.
func _any(id: String, row: Dictionary, rate: int) -> void:
	# By motion, how far each point goes in a frame by itself at the most.
	var own := {}
	for act: Array in _acts(row):
		_quickest(id, row, [[4.0, act[0], 0.0, act[1]]], rate, own, false, true)
	for holds: bool in [true, false]:
		var turn: float = TURNS[-1] if holds else BEYOND
		var most := POP if holds else POP * _longer(id, row)
		for seed_ in (100 if holds else 12):
			var chance := RandomNumberGenerator.new()
			chance.seed = seed_
			var orders := []
			for i in 24:
				var act: Array = _acts(row)[chance.randi_range(0, _acts(row).size() - 1)]
				orders.append([1.0 / rate if i % 6 == 5 else chance.randf_range(0.03, 1.2), act[0], chance.randf_range(-turn, turn) if act[0] > 0.0 else 0.0, act[1]])
			var seen := _quickest(id, row, orders, rate, own, holds)
			if _figures:
				print("%s no. %d, %d a second%s: a change adds %.4f m in 1/60 s, %s" % [id, seed_, rate, "" if holds else ", beyond its grip", seen[0], seen[1]])
			_expect(seen[0] <= most, "%s: jumps by %.3f m in 1/60 s, no. %d%s, %s" % [id, seen[0], seed_, "" if holds else " beyond its grip", seen[1]])


## How much longer its legs are than those for which POP is, 1 for whoever has shorter ones.
func _longer(id: String, row: Dictionary) -> float:
	var node := Wildlife.body(id)
	var out := Onward.new(row, node, 7)._slow
	node.free()
	return out


func _acts(row: Dictionary) -> Array:
	var fits: Array = row.motions.run.fits_mps
	var out := [[0.0, ""], [float(row.motions.move.speed_mps), ""], [float(fits[0]), ""], [float(fits[1]), ""]]
	for act: String in ["feeding", "looking"]:
		out.append([0.0, act])
	if "stalk" in row.motions:
		out.append([float(row.motions.stalk.speed_mps), "stalk"])
	return out


## [How much farther any joint or sole goes in 1/60 s, against the body, than it does by itself in the quicker of the last two motions [m]; when that was]. With ``learn``
## it is written down how far each goes by itself. With ``holds`` its velocity changes no quicker than its feet hold.
func _quickest(id: String, row: Dictionary, orders: Array, rate: int, own: Dictionary, holds: bool, learn := false) -> Array:
	var node := Wildlife.body(id)
	root.add_child(node)
	var one := Onward.new(row, node, 7)
	var soles := _soles_of(id, node, one.bones)
	var before := []
	var out := [0.0, ""]
	var heading := 0.0
	var now := 0.0
	var last := ["", ""]
	var goes := Vector3.ZERO
	var faces := 0.0
	for order: Array in orders:
		if holds and goes.length() <= Onward.STANDS:
			heading = faces
		for i in maxi(1, roundi(order[0] * rate)):
			heading += deg_to_rad(order[2]) / rate
			now += 1.0 / rate
			var wants := Vector3(sin(heading), 0.0, cos(heading)) * float(order[1])
			goes = goes.move_toward(wants, Film.GRIP[id] / rate) if holds else wants
			var stands := goes.length() <= Onward.STANDS
			faces = heading if not holds else faces if stands else rotate_toward(faces, atan2(goes.x, goes.z), deg_to_rad(TURNS[-1]) / rate)
			one.show(1.0 / rate, goes.length(), faces, order[3] if stands != (order[3] in ["stalk", "low"]) else "", now)
			var meant: String = (
				order[3] if order[1] <= 0.0 and order[3] in row.motions and order[3] not in Onward.GOES
				else "run" if order[1] >= float(row.motions.run.fits_mps[0])
				else "stalk" if order[1] > 0.0 and order[3] in ["stalk", "low"] and "stalk" in row.motions
				else "move" if order[1] > 0.0
				else "rest"
			)
			_expect(holds or one.clip == meant, "%s: is told %s and does %s" % [id, meant, one.clip])
			var spots := []
			for bone in one.bones.get_bone_count():
				var pose := one.bones.get_bone_global_pose(bone)
				spots.append(pose.origin)
				for corner: Vector3 in soles.get(bone, []):
					spots.append(pose * corner)
			if one.clip != last[1]:
				last = [last[1], one.clip]
			var usual: Array = own.get(one.clip, [])
			for k in before.size():
				var far: float = spots[k].distance_to(before[k])
				if learn:
					usual.resize(maxi(usual.size(), before.size()))
					usual[k] = maxf(usual[k] if usual[k] else 0.0, far)
					continue
				far = (far - maxf(usual[k], own[last[0]][k] if last[0] != "" else 0.0)) * rate / 60.0
				if far > out[0]:
					out = [far, "point %d at %.2f s, %.2f into %s" % [k, now, i / float(rate), order]]
			if learn:
				own[one.clip] = usual
			before = spots
	node.free()
	return out


## A running bite opens before contact (and closes at contact on clip-driven jaws, or stays widest
## at contact and snaps shut right after on shared-mouth jaws) while the legs keep running without sliding.
func _bites(id: String, row: Dictionary) -> void:
	const rate := 120
	var speed: float = row.motions.run.fits_mps[1]
	var fits: Array = row.motions.bite.fits_ticks
	for ticks: int in [int(fits[0]), roundi((int(fits[0]) + int(fits[1])) / 2.0), int(fits[1])]:
		var node := Wildlife.body(id)
		root.add_child(node)
		var one := Onward.new(row, node, 7)
		var soles := _soles_of(id, node, one.bones)
		var jaw := one.bones.find_bone("jaw")
		var shared_mouth := one.mouth != null
		var trod := {}
		var slip := 0.0
		var widest := 0.0
		var at_hit := 999.0
		var after_snap := 999.0
		var at := Vector3.ZERO
		var start := rate / 2
		var hit_step := start + roundi(ticks / 64.0 * rate)
		var snap_step := hit_step + ceili((Onward.Mouth.CLOSE_SEC + 0.01) * rate)
		var total_steps := maxi(start + rate, snap_step + 4)
		for i in total_steps:
			if i == start:
				one.bite(ticks)
			at += Vector3.BACK * speed / rate
			one.show(1.0 / rate, speed, 0.0, "", i / float(rate))
			node.transform = Transform3D(Basis.IDENTITY, at)
			if i >= start and jaw >= 0:
				var deg := rad_to_deg(one.bones.get_bone_pose_rotation(jaw).get_angle())
				if i <= hit_step:
					widest = maxf(widest, deg)
				if i == hit_step:
					at_hit = deg
				if i == snap_step:
					after_snap = deg
			if i >= start:
				for said: Dictionary in row.motions.run.contacts:
					if fposmod(one.strides() - float(said.start), 1.0) > float(said.share):
						trod.erase(said.joint)
						continue
					var bone := one.bones.find_bone(said.joint)
					var places: Array = soles[bone].map(func(corner: Vector3) -> Vector3: return one.bones.global_transform * one.bones.get_bone_global_pose(bone) * corner)
					if said.joint not in trod:
						trod[said.joint] = places
					for k in places.size():
						var off: Vector3 = places[k] - trod[said.joint][k]
						slip = maxf(slip, Vector2(off.x, off.z).length())
		node.free()
		_expect(slip <= SLIP, "%s bite (%d ticks): a foot slides %.4f m while biting in the run" % [id, ticks, slip])
		if jaw >= 0:
			_expect(widest >= 40.0, "%s bite (%d ticks): jaw opens only %.1f deg" % [id, ticks, widest])
			if shared_mouth:
				_expect(at_hit >= 40.0, "%s bite (%d ticks): shared mouth is only %.1f deg open at contact" % [id, ticks, at_hit])
				_expect(after_snap <= 8.0, "%s bite (%d ticks): shared mouth is still %.1f deg open after miss snap" % [id, ticks, after_snap])
			else:
				_expect(at_hit <= 8.0, "%s bite (%d ticks): jaw is still %.1f deg open at contact" % [id, ticks, at_hit])


func _soles_of(id: String, node: Node3D, bones: Skeleton3D) -> Dictionary:
	if id not in _soles_cache:
		_soles_cache[id] = Onward.soles(node, bones)
	return _soles_cache[id]


func _skin_of(id: String, node: Node3D, bones: Skeleton3D) -> Array:
	if id not in _skin_cache:
		_skin_cache[id] = _skin(node, bones)
	return _skin_cache[id]


## The non-redundant extreme vertices of the skin by how they hang: drops any point strictly between two other points
## of the same hold group along any axis (convex combinations are never lower than their endpoints).
## Returns [rigid_groups ([bone, Array[Vector3]]), blended_points (Array of [bone, local_pos, weight])].
static func _skin(node: Node3D, bones: Skeleton3D) -> Array:
	var groups := {}
	var mesh: MeshInstance3D = node.find_children("*", "MeshInstance3D", true, false)[0]
	for surface in mesh.mesh.get_surface_count():
		var arrays := mesh.mesh.surface_get_arrays(surface)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for i in points.size():
			var holds := []
			var key := ""
			for k in 4:
				var weight: float = arrays[Mesh.ARRAY_WEIGHTS][4 * i + k]
				if weight > 0.0:
					var bind: int = arrays[Mesh.ARRAY_BONES][4 * i + k]
					var bone := mesh.skin.get_bind_bone(bind)
					if bone < 0:
						bone = bones.find_bone(mesh.skin.get_bind_name(bind))
					holds.append([bone, mesh.skin.get_bind_pose(bind) * points[i], weight])
					key += "%d:%.3f," % [bone, weight]
			if key not in groups:
				groups[key] = {}
			groups[key][points[i].snappedf(0.0005)] = holds
	var rigid := []
	var blend := []
	for group: Dictionary in groups.values():
		var pts: Array = group.keys()
		var interior := {}
		for axis in 3:
			var lines := {}
			for p: Vector3 in pts:
				var k2 := Vector2(p[(axis + 1) % 3], p[(axis + 2) % 3]).snappedf(0.0005)
				if k2 not in lines:
					lines[k2] = [p[axis], p[axis]]
				else:
					lines[k2][0] = minf(lines[k2][0], p[axis])
					lines[k2][1] = maxf(lines[k2][1], p[axis])
			for p: Vector3 in pts:
				var k2 := Vector2(p[(axis + 1) % 3], p[(axis + 2) % 3]).snappedf(0.0005)
				if p[axis] > lines[k2][0] + 1e-4 and p[axis] < lines[k2][1] - 1e-4:
					interior[p] = true
		var kept_rigid := []
		var rigid_bone := -1
		for p: Vector3 in pts:
			if p in interior:
				continue
			var holds: Array = group[p]
			if holds.size() == 1 and absf(float(holds[0][2]) - 1.0) < 1e-3:
				rigid_bone = holds[0][0]
				kept_rigid.append(holds[0][1])
			else:
				blend.append(holds)
		if rigid_bone >= 0 and not kept_rigid.is_empty():
			rigid.append([rigid_bone, kept_rigid])
	return [rigid, blend]
