extends SceneTree
## The trial of trail.gd (#265) in numbers: a body that slides and a line of animals on feet on winding ways, level and
## not, at several frame rates, measured in the bones as Godot has them. The limits are those of
## tools/art/wildlife/limits.py. The same body turned about as one stiff piece has to break them.
## Its bodies are these two, whatever else the list has: the kinds of the list are judged by ``just wildlife check``.

const Wildlife := preload("res://wildlife/wildlife.gd")
const Trail := preload("res://wildlife/tests/trail.gd")
const Course := preload("res://wildlife/tests/trail_course.gd")
const BODIES := ["snake", "ants"]
const FADE := 0.25
## In cells: beside the way of the head (TRAIL_CELLS). In metres: a foot that stands (SLIP_OF_STRIDE of
## the stride), a link that is stretched, what goes under the ground, a point in 1/60 s (POP).
const ASIDE := 0.5
const SLIP_OF_STRIDE := 0.1
const STRETCH := 0.0001
const SUNK_CELLS := 0.5
const POP := 0.06
## How far a set of feet that stands may be from where the motion has it under its animal, in cells: at the
## first step and at a halt in the middle of one. Its feet are two cells high.
const REACH_CELLS := 1.5
## Between one link and the next [rad]; at rest the file has them at 0.59.
const BEND := deg_to_rad(45.0)

var _wrong: Array[String] = []
var _full := false


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_full = "--figures" in OS.get_cmdline_user_args() or OS.has_environment("GOCCHA_TRAIL_FIGURES")
	var level := func(_spot: Vector3) -> float: return 0.0
	# One step of the ground up over a metre and one down: no way in the game is steeper (SLOPE_LIMIT_STEPS).
	var slopes := func(spot: Vector3) -> float: return 0.3 * clampf(spot.z - 0.3, 0.0, 1.0) - 0.3 * clampf(spot.z - 1.5, 0.0, 1.0)
	var seen := 0
	for id: String in BODIES:
		for row: Dictionary in Wildlife.kind(id).bodies:
			seen += 1
			for course: String in Course.COURSES:
				for rate: int in [60] if course not in ["winding", "halts"] else [30, 60, 144]:
					_hold(id, row, course, rate, level, "level")
			_hold(id, row, "winding", 60, slopes, "slopes")
			var stiff := _measure(id, row, "winding", 60, level, true)
			_expect(stiff.aside > ASIDE * float(row.cell_m) or stiff.slip > SLIP_OF_STRIDE * float(row.motions.move.stride_m), "%s as one stiff piece breaks nothing: %s" % [id, stiff])
			if _full:
				print("%s stiff: %s" % [id, stiff])
				_step(id, row)
				_cost(id, row)
	for line in _wrong:
		push_error(line)
	if _wrong.is_empty():
		print("trail: %d bodies" % seen)
		print("GOCCHA_TEST_OK")
	quit(0 if _wrong.is_empty() else 1)


func _expect(right: bool, what: String) -> void:
	if not right:
		_wrong.append(what)


func _hold(id: String, row: Dictionary, course: String, rate: int, height: Callable, ground: String) -> void:
	var seen := _measure(id, row, course, rate, height)
	var cell: float = row.cell_m
	var most := {
		"aside": ASIDE * cell, "slip": SLIP_OF_STRIDE * float(row.motions.move.stride_m), "stretch": STRETCH, "bend": BEND,
		"creep": 0.0002, "pop": POP * minf(1.0, cell * 32.0), "strain": REACH_CELLS * cell, "sunk": SUNK_CELLS * cell,
	}
	if _full:
		print("%s %s %d %s: %s" % [id, course, rate, ground, ", ".join(seen.keys().map(func(key: String) -> String: return "%s %.4f" % [key, seen[key]]))])
	for key: String in most:
		_expect(seen[key] <= most[key], "%s, %s at %d a second, %s: %s is %.4f, allowed %.4f" % [id, course, rate, ground, key, seen[key], most[key]])
	_expect(seen.gone > 0.3, "%s, %s: it went only %.2f m" % [id, course, seen.gone])


## Told, not judged: up and down an upright step a third of a body's height, which the game's ground does not have.
func _step(id: String, row: Dictionary) -> void:
	var step := func(spot: Vector3) -> float: return 0.1 if spot.z > 0.5 and spot.z < 1.2 else 0.0
	print("%s over a step of 0.1 m: %s" % [id, _measure(id, row, "winding", 60, step)])


## Told, not judged: what so many of a body cost a frame on the main thread [us], a frame apart in what they
## do, the median of many frames: the motion of the file alone, with the way over it, and standing.
func _cost(id: String, row: Dictionary) -> void:
	for count: int in [1, 10, 50, 100]:
		var herd := []
		for i in count:
			var node := Wildlife.body(id, row.stage)
			root.add_child(node)
			var player: AnimationPlayer = node.find_children("*", "AnimationPlayer", true, false)[0]
			player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
			player.play("move")
			player.advance(0.013 * i)
			var trail := Trail.new(node, row, Course.tightest(row), func(_spot: Vector3) -> float: return 0.0)
			trail.lay(Vector3(i, 0, 0), 0.0)
			herd.append([node, player, trail])
		var spent := [[], [], []]
		var speed: float = row.motions.move.speed_mps
		for frame in 240:
			var marks := [Time.get_ticks_usec()]
			for one: Array in herd:
				(one[1] as AnimationPlayer).advance(1.0 / 60.0)
			marks.append(Time.get_ticks_usec())
			for one: Array in herd:
				var trail: Trail = one[2]
				var facing := trail.heading + speed / trail.radius * sin(0.02 * frame) / 60.0
				trail.go(trail.at + Vector3(sin(facing), 0, cos(facing)) * speed / 60.0, facing)
			marks.append(Time.get_ticks_usec())
			for one: Array in herd:
				one[0].transform = Transform3D(Basis(Vector3.UP, one[2].heading), one[2].at)
				(one[2] as Trail).pose(1.0 / 60.0)
			marks.append(Time.get_ticks_usec())
			for k in 3:
				spent[k].append(marks[k + 1] - marks[k])
		for k in 3:
			spent[k].sort()
		print("%s cost of %d [us]: motion %d, way %d, parts %d; kept of each: %d points, %d bytes" % [id, count, spent[0][120], spent[1][120], spent[2][120], herd[0][2].way.size(), herd[0][2].way.size() * 16 + (0 if row.loose.is_empty() else row.loose.size() * 68) + 40])
		for one: Array in herd:
			one[0].free()


## What a body does on a course. `stiff` is as today: the whole of it turned about its middle.
func _measure(id: String, row: Dictionary, course: String, rate: int, height: Callable, stiff := false) -> Dictionary:
	var node := Wildlife.body(id, row.stage)
	root.add_child(node)
	var skeleton: Skeleton3D = node.find_children("*", "Skeleton3D", true, false)[0]
	var player: AnimationPlayer = node.find_children("*", "AnimationPlayer", true, false)[0]
	player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	for clip: String in ["rest", "move"]:
		player.get_animation(clip).loop_mode = Animation.LOOP_LINEAR
	var mover := Course.new(row, Course.COURSES[course], 1.0 if row.loose.is_empty() else 2.0)
	var trail := Trail.new(node, row, mover.radius, height)
	var chain: bool = row.loose.is_empty()
	var parts := PackedInt32Array()
	if chain:
		for joint: String in row.trunk:
			parts.append(skeleton.find_bone(joint))
	else:
		for one: Dictionary in row.motions.move.contacts:
			var part := skeleton.get_bone_parent(skeleton.find_bone(one.joint))
			if part not in parts:
				parts.append(part)
	var feet := PackedInt32Array()
	if not chain:
		for one: Dictionary in row.motions.move.contacts:
			feet.append(skeleton.find_bone(one.joint))
	var soles := _soles(node, skeleton, feet)
	var belly := _soles(node, skeleton, parts)
	var out := {"aside": 0.0, "slip": 0.0, "stretch": 0.0, "bend": 0.0, "creep": 0.0, "pop": 0.0, "sunk": 0.0, "strain": 0.0, "brushes": 0.0, "gone": 0.0, "behind": 0.0}
	player.play("rest")
	player.advance(0.0)
	var went := PackedVector3Array()
	var last := PackedVector3Array()
	var trod := {}
	var clip := "rest"
	var stood := 0.0
	var free := course in ["spot", "darts"]
	while not mover.is_done():
		mover.advance(1.0 / rate)
		var wanted := "move" if mover.goes else "rest"
		if free and wanted == "rest" and trail.gone > 0.0 and out.now_behind > 0.02 and out.now_going:
			wanted = "move"
		if wanted != clip:
			player.play(wanted, FADE)
			clip = wanted
		var before := trail.at
		var far := mover.pace / rate
		if not stiff:
			if trail.way.is_empty():
				trail.lay(mover.at, mover.heading)
			far = trail.go_after(mover.at, mover.heading, mover.pace, mover.speed, 1.0 / rate) if free else trail.go(mover.at, mover.heading)
		# Its legs go as fast as it does.
		player.advance((clampf(far * rate / mover.speed, 0.1, 2.0) if clip == "move" else 1.0) / rate)
		var said := {}
		for foot in feet:
			said[foot] = skeleton.get_bone_pose(foot).origin
		if stiff:
			node.transform = Transform3D(Basis(Vector3.UP, mover.heading), mover.at)
		else:
			node.transform = Transform3D(Basis(Vector3.UP, trail.heading), Vector3(trail.at.x, float(height.call(trail.at)), trail.at.z))
			trail.pose(1.0 / rate)
		out.gone += trail.at.distance_to(before) if not stiff else mover.pace / rate
		out.now_behind = Vector2(trail.at.x - mover.at.x, trail.at.z - mover.at.z).length()
		out.now_going = trail.at.distance_to(before) > 1e-5
		out.behind = maxf(out.behind, out.now_behind)
		# In the bones, as they are shown.
		var spots := PackedVector3Array()
		for part in parts:
			spots.append(skeleton.global_transform * skeleton.get_bone_global_pose(part).origin)
		if went.is_empty():
			for i in range(spots.size() - 1, -1, -1):
				went.append(spots[i])
		elif went[-1].distance_to(spots[0]) > 0.004:
			went.append(spots[0])
		for i in spots.size():
			out.aside = maxf(out.aside, _off(spots[i], went) if i > 0 else 0.0)
			if chain and i > 0:
				out.stretch = maxf(out.stretch, absf(spots[i].distance_to(spots[i - 1]) - skeleton.get_bone_rest(parts[1]).origin.length()))
				out.bend = maxf(out.bend, (skeleton.get_bone_global_pose(parts[i]).basis.z).angle_to(skeleton.get_bone_global_pose(parts[i - 1]).basis.z))
			if not last.is_empty():
				var step := spots[i].distance_to(last[i])
				out.pop = maxf(out.pop, step * rate / 60.0)
				if not out.now_going and mover.pace == 0.0:
					out.creep = maxf(out.creep, step)
		last = spots
		if chain:
			for i in parts.size():
				for corner: Vector3 in belly[parts[i]]:
					var spot := skeleton.global_transform * skeleton.get_bone_global_pose(parts[i]) * corner
					out.sunk = maxf(out.sunk, float(height.call(spot)) - spot.y)
		for foot in feet:
			var places := PackedVector3Array()
			var high := INF
			for corner: Vector3 in soles[foot]:
				var spot := skeleton.global_transform * skeleton.get_bone_global_pose(foot) * corner
				places.append(spot)
				high = minf(high, spot.y - float(height.call(spot)))
			var body := skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.get_bone_parent(foot))
			var up := (body.affine_inverse() * skeleton.global_transform * skeleton.get_bone_global_pose(foot)).origin.y - skeleton.get_bone_rest(foot).origin.y
			out.strain = maxf(out.strain, skeleton.get_bone_pose(foot).origin.distance_to(said[foot]))
			if up > 0.0015:
				trod.erase(foot)
				out.brushes = maxf(out.brushes, -high)
				continue
			out.sunk = maxf(out.sunk, -high)
			if foot not in trod:
				trod[foot] = places
			else:
				for i in places.size():
					var off: Vector3 = places[i] - trod[foot][i]
					out.slip = maxf(out.slip, Vector2(off.x, off.z).length())
	out.erase("now_going")
	out.erase("now_behind")
	node.free()
	return out


## The lowest corners of the skin of each of these bones, in the bone's own frame.
static func _soles(node: Node3D, skeleton: Skeleton3D, bones: PackedInt32Array) -> Dictionary:
	var out := {}
	for bone in bones:
		out[bone] = {}
	var mesh: MeshInstance3D = node.find_children("*", "MeshInstance3D", true, false)[0]
	for surface in mesh.mesh.get_surface_count():
		var arrays := mesh.mesh.surface_get_arrays(surface)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var holds: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var shares: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		for i in points.size():
			for k in 4:
				if shares[4 * i + k] > 0.4 and points[i].y < 0.002:
					var bind := holds[4 * i + k]
					var bone := mesh.skin.get_bind_bone(bind)
					if bone < 0:
						bone = skeleton.find_bone(mesh.skin.get_bind_name(bind))
					if bone in out:
						out[bone][mesh.skin.get_bind_pose(bind) * points[i]] = true
	for bone in bones:
		out[bone] = out[bone].keys()
	return out


static func _off(spot: Vector3, line: PackedVector3Array) -> float:
	var flat := Vector2(spot.x, spot.z)
	var least := INF
	# The latest part of it that the body can lie on.
	var length := 0.0
	for i in range(line.size() - 1, 0, -1):
		var a := Vector2(line[i].x, line[i].z)
		var b := Vector2(line[i - 1].x, line[i - 1].z)
		least = minf(least, flat.distance_to(Geometry2D.get_closest_point_to_segment(flat, a, b)))
		length += a.distance_to(b)
		if length > 1.3:
			break
	return least if line.size() > 1 else 0.0
