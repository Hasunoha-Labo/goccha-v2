extends RefCounted
## A body on many legs for the tests of its walk (many_legs_*_test.gd): every kind whose row has a `gait`, and
## the iron beetle by the same rule. Shown as the combat view shows it, one step of the world a tick, and read
## off the drawn surface.

const Creature := preload("res://actor/creature_figure.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const TICK := 1.0 / 64.0
## How long a body stands before the world turns it, and the least a wind-up takes [ticks], and how fast it walks as
## it turns [m/s].
const STOOD := 24
const WINDUP := 48
const PACE := 1.1
## How quickly the world has a body on legs begin to turn, and leave off, at most (enemies.json) [rad/s²].
const SPINS := 36.0

var figure: Node3D
var kind: String
## Tibias front to back, the left ones and then the right ones.
var ends := PackedStringArray()
## By bone, the corners it carries, once each, in its own frame, and for a tibia those of its sole.
var corners := {}
var _soles := {}
## Both of each kind made so far: a kind has them once and for all, and they take long to find.
static var _known := {}


static func kinds() -> Array[String]:
	var out: Array[String] = ["iron_beetle"]
	for each: String in Bodies.ROWS:
		if Bodies.ROWS[each].get("gait", false):
			out.append(each)
	return out


## The beetle's weight sways it over the feet of its clip twice as far as legs that hold their ground let it.
static func row(of: String) -> Dictionary:
	var out: Dictionary = Bodies.row(of)
	if out.get("gait", false):
		return out
	var weight: Dictionary = out.weight.duplicate(true)
	weight.shift *= 0.5
	weight.sink *= 0.5
	for bone: String in weight.lean:
		weight.lean[bone] *= 0.5
	return out.merged({"gait": true, "weight": weight}, true)


func _init(under: Node, of: String, id := 0) -> void:
	kind = of
	figure = Creature.new(kind, id, row(kind))
	under.add_child(figure)
	var bones: Skeleton3D = figure.skeleton
	for femur: String in figure._row.planted:
		ends.append(bones.get_bone_name(bones.get_bone_children(bones.find_bone(femur))[0]))
	if not _known.has(kind):
		_known[kind] = _corners()
	corners = _known[kind][0]
	_soles = _known[kind][1]


func _corners() -> Array[Dictionary]:
	var bones: Skeleton3D = figure.skeleton
	var out: Array[Dictionary] = [{}, {}]
	figure._seek(figure._row.idle, 0.0)
	for attach in bones.find_children("*", "BoneAttachment3D", false, false):
		(attach as BoneAttachment3D).on_skeleton_update()
	var lows := {}
	var all := {}
	for vertex in Probe.posed(bones):
		var place := bones.global_transform * bones.get_bone_global_pose(bones.find_bone(vertex.bone))
		(all.get_or_add(vertex.bone, {}) as Dictionary)[(place.affine_inverse() * (vertex.point as Vector3)).snappedf(0.00001)] = vertex.point.y
		lows[vertex.bone] = minf(lows.get(vertex.bone, INF), vertex.point.y)
	for attach: BoneAttachment3D in bones.find_children("*", "BoneAttachment3D", false, false):
		if attach.get_meta("held", false):
			continue
		var bone := attach.bone_name
		var place := bones.global_transform * bones.get_bone_global_pose(bones.find_bone(bone))
		var inv := place.affine_inverse()
		for mesh: MeshInstance3D in attach.find_children("*", "MeshInstance3D", true, false):
			var xf := mesh.global_transform
			for surface in mesh.mesh.get_surface_count():
				var verts: PackedVector3Array = mesh.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
				for v in verts:
					var wp := xf * v
					(all.get_or_add(bone, {}) as Dictionary)[(inv * wp).snappedf(0.00001)] = wp.y
	for bone: String in all:
		out[0][bone] = PackedVector3Array(all[bone].keys())
		if bone in ends:
			out[1][bone] = PackedVector3Array(all[bone].keys().filter(func(at: Vector3) -> bool: return all[bone][at] <= lows[bone] + 0.015))
	return out


## The bones of its legs and all that hangs from them.
static func limbs(of: Node3D) -> PackedInt32Array:
	var out: PackedInt32Array = of._legs.bones()
	for bone in out.duplicate():
		for each: int in of._weight._descendants(of.skeleton, bone):
			if not each in out:
				out.append(each)
	return out


func free_it() -> void:
	figure.free()


func place(bone: String) -> Transform3D:
	var bones: Skeleton3D = figure.skeleton
	return bones.global_transform * bones.get_bone_global_pose(bones.find_bone(bone))


## Of each foot, the middle of its sole with the height of its lowest corner over `ground`.
func soles(ground := 0.0) -> PackedVector3Array:
	var out := PackedVector3Array()
	for bone in ends:
		var at := place(bone)
		var middle := Vector3.ZERO
		var low := INF
		for corner: Vector3 in _soles[bone]:
			var point := at * corner
			middle += point
			low = minf(low, point.y)
		middle /= (_soles[bone] as PackedVector3Array).size()
		out.append(Vector3(middle.x, low - ground, middle.z))
	return out


## How deep the lowest drawn corner is in the ground, and of which bone. A part scaled away is not there.
func deepest() -> Array:
	var out := [0.0, ""]
	for bone: String in corners:
		var at := place(bone)
		if at.basis.get_scale().x < 0.01:
			continue
		for corner: Vector3 in corners[bone]:
			var point := at * corner
			if -point.y > out[0]:
				out = [-point.y, bone]
	return out


## Another pace is no new walk to the world.
## One row a tick of [phase, ticks, pace, turn a second, how far aside of its heading it goes, held ticks, after
## how many ticks it is broken off].
func ticks(script: Array, heading := 0.4) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var at := Vector3.ZERO
	var spin := 0.0
	for part: Array in script:
		var goes_on: bool = not out.is_empty() and out[-1].phase == part[0] and part[0] in ["idle", "move"]
		var start: int = out[-1].start if goes_on else out.size()
		var told := part + [0.0, 0.0, 0.0, 0, part[1]].slice(part.size() - 2)
		var span: float = figure.fall_seconds if part[0] == "fallen" else part[1] * TICK
		if part[0] == "notice":
			span = figure._window(figure._row.notice).y
		for i: int in told[6]:
			spin = move_toward(spin, told[3], SPINS * TICK) if part[0] in ["idle", "move"] else 0.0
			heading += spin * TICK
			if part[0] == "move":
				at += Vector3(sin(heading + told[4]), 0.0, cos(heading + told[4])) * told[2] * TICK
			out.append({"phase": part[0], "start": start, "ticks": part[1], "held": told[5], "span": span, "at": at, "heading": heading})
	return out


## The same of a body that the world turns by `angle` as it does (crates/sim/src/explore/motion/turn.rs), no faster
## than `rate` has it [rad/s, rad/s²], while it stands, walks or winds up a blow, which comes once it has come round.
static func turned(phase: String, angle: float, rate: Vector2) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var heading := 0.4
	var spin := 0.0
	var come := 0.0
	var at := Vector3.ZERO
	var most := absf(angle)
	for i in STOOD:
		out.append({"phase": "idle", "start": 0, "ticks": STOOD, "held": 0, "span": 0.0, "at": at, "heading": heading})
	var ways := PackedFloat32Array()
	while come < most - 0.0001 or ways.size() < (WINDUP if phase == "windup" else 50):
		spin = minf(minf(spin + rate.y * TICK, rate.x), sqrt(maxf(2.0 * rate.y * (most - come), 0.0)))
		come = minf(come + maxf(spin * TICK, 0.0002), most)
		ways.append(come * signf(angle))
	# And a while after.
	if phase != "windup":
		for i in 40:
			ways.append(ways[-1])
	for i in ways.size():
		# It has only a part of its speed until it points where it goes.
		if phase == "move":
			at += Vector3(sin(heading + ways[i]), 0.0, cos(heading + ways[i])) * PACE * (0.5 + 0.5 * cos(most - absf(ways[i]))) * TICK
		out.append({"phase": phase, "start": STOOD, "ticks": ways.size(), "held": 0, "span": ways.size() * TICK, "at": at, "heading": heading + ways[i]})
	heading += ways[-1]
	var then: Array = [["strike", 6], ["recover", 40], ["idle", 40]] if phase == "windup" else [["idle", 40]] if phase == "move" else []
	for part: Array in then:
		var start := out.size()
		for i: int in part[1]:
			out.append({"phase": part[0], "start": start, "ticks": part[1], "held": 0, "span": part[1] * TICK, "at": at, "heading": heading})
	return out


func show(row: Dictionary, tick: float) -> void:
	present(figure, row, tick)


static func present(of: Node3D, row: Dictionary, tick: float) -> void:
	var timed: bool = not row.phase in ["idle", "move"]
	var held: float = row.held * TICK
	var progress := clampf(((tick - row.start) * TICK - held) / (row.span - held), 0.0, 1.0) if timed else 0.0
	of.present(row.at, {"phase": row.phase, "heading": row.heading, "phase_start_tick": row.start,
			"phase_end_tick": row.start + row.ticks if timed and row.phase != "fallen" else 0}, progress,
			row.span if timed else 0.0, tick * TICK, {"push": Vector3(0.3, 0.0, -0.9).normalized(), "scale": 1.0})


func has_notice() -> bool:
	return figure._row.has("notice")


## Keeps in `row` the greatest `value` yet and when it was.
static func note(row: Array, value: float, when: String) -> void:
	if value > row[0]:
		row[0] = value
		row[1] = when
