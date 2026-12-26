extends SceneTree
## What holds for every blow of the hero (attack_beat.gd, attack_pose.gd), whatever is in the hand: each
## weapon of the game and hafts with heads made up here, over the lengths and weights a weapon may
## have; every move, each after the one before it; at every moment.

const Beat := preload("res://actor/attack_beat.gd")
const EdgeLead := preload("res://actor/tests/edge_lead.gd")
const EnemyRecord := preload("res://actor/tests/enemy_record.gd")
const JointRange := preload("res://actor/tests/joint_range.gd")
const Parts := preload("res://actor/weapon_parts.gd")
const ClipBlow := preload("res://actor/tests/clip_blow.gd")
const CombatGear := preload("res://actor/combat_gear.gd")
const Figure := preload("res://actor/protagonist_figure.gd")
const Heft := preload("res://actor/weapon_heft.gd")
const ItemLook := preload("res://explore/item_look.gd")

const PHASES: Array[String] = ["windup", "strike", "recover"]
const STEPS := 32
## A foot no higher than this over where it stands stands there, and then it goes no further from one
## look to the next than the other [m].
const STANDS := 0.001
const SLIDES := 0.002
## A knee this near to the ground has its shin lie on it [m].
const KNEE := Figure.KNEE_CLEAR
## The left hand is on the haft within a voxel of its model [m].
const OFF := 1.0 / 128.0
## The same place [m].
const SAME := 0.0005
## A new blow begins this near to the pose it is found in [m].
const JOINS := 0.01
## What strikes looks the way it goes, all through the strike and what follows it [degrees].
const ASTRAY := 10.0
## A fist keeps hold: in the strike nothing turns round in it by more than this [degrees].
const SLIPS := 1.0
## A blow is seen to come once a part of the body or the end of the weapon has gone so far [m].
const SEEN := 0.1
## Hafts made up, held as a weapon for one hand and as one for both: their lengths and the widths of
## their heads [m]; and what strikes of them, an edge or two, a face, or whatever goes ahead.
const MADE_UP := {"sword": [0.25, 0.55, 1.1], "great_sword": [0.6, 0.9, 1.3]}
const HEADS: Array[float] = [0.02, 0.09, 0.2]
const STRIKES_WITH := {"edge": [1.0], "back edge": [-1.0], "two edges": [1.0, -1.0], "any side": []}

var _failures := {}
var _looks := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_beats_by_weight()
	_goes_on_from_the_side_it_ended_on()
	# Armour moves the shoulders apart.
	for body: String in ["", "scale_armor"]:
		for key: String in [""] + Array(CombatGear.weapon_keys()):
			_strikes(key, null, [], body)
	for key: String in CombatGear.weapon_keys():
		var broken := ItemLook.mesh(key, "", true)
		_strikes(key, broken, Parts.of(key, broken))
	for key: String in MADE_UP:
		for long: float in MADE_UP[key]:
			for i in STRIKES_WITH.size() * HEADS.size():
				var wide := HEADS[i % HEADS.size()]
				_strikes(key, _haft(long, wide), _sides(long, wide, STRIKES_WITH.values()[i % STRIKES_WITH.size()]))
	print("%d looks at a blow" % _looks)
	if not _failures.is_empty():
		var said: Array = _failures.values().map(func(row: Array) -> String: return "%s (%d times)" % [row[1], row[2]])
		push_error("%d kinds of failure:\n%s" % [said.size(), "\n".join(said)])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


## Keeps the worst of each kind of failure for one thing in the hand.
func _fails(kind: String, by: float, said: String) -> void:
	var row: Array = _failures.get_or_add(kind, [-INF, "", 0])
	row[2] += 1
	if by > row[0]:
		row[0] = by
		row[1] = "%s: %s" % [kind, said]


## Over all weights: every part gets there as the blow lands, the hips before the chest before the arm
## before the end; what is heavier strikes as late and comes home later.
func _beats_by_weight() -> void:
	var parts: Array[float] = [Beat.HIPS, Beat.CHEST, Beat.ARM, Beat.END]
	for weight in 11:
		var heft := weight / 10.0
		for part in parts:
			for wrong: Array in [["not drawn back at first", Beat.drawn(0.0, part, heft)], ["struck at first", Beat.struck(0.0, part, heft)],
					["not struck as it lands", 1.0 - Beat.struck(1.0, part, heft)], ["home at first", Beat.home(0.0, part, heft)], ["not home at last", 1.0 - Beat.home(1.0, part, heft)]]:
				if absf(wrong[1]) > 0.0001:
					_fails("beat", absf(wrong[1]), "%s, late %.2f, heft %.1f" % [wrong[0], part, heft])
		for step in 101:
			var at := step / 100.0
			for i in range(1, parts.size()):
				for goes: Callable in [Beat.drawn, Beat.struck, Beat.home]:
					var ahead: float = goes.call(at, parts[i], heft) - goes.call(at, parts[i - 1], heft)
					if ahead > 0.0001:
						_fails("order", ahead, "a later part is ahead at %.2f, heft %.1f" % [at, heft])
			if weight > 0 and Beat.home(at, Beat.END, heft) > Beat.home(at, Beat.END, heft - 0.1) + 0.0001:
				_fails("follow", 1.0, "a heavier weapon is home sooner at %.2f, heft %.1f" % [at, heft])


## Each move is raised on the side where the one before it ended.
func _goes_on_from_the_side_it_ended_on() -> void:
	for table: Dictionary in [Beat.ONE_HANDED, Beat.BOTH_HANDED]:
		for move: String in table:
			var after: Dictionary = table[Beat.next(move, table.keys())]
			if table[move].get("straight", false) or after.get("straight", false):
				continue
			var ends := Beat.points(table[move], 2.0, 0.5)
			var begins := Beat.points(after, 0.0, 0.5)
			if ends.x * begins.x < 0.0 and absf(ends.x) > 0.4:
				_fails("side", 1.0, "%s ends towards %s and the next is raised towards %s" % [move, ends.snappedf(0.01), begins.snappedf(0.01)])


func _haft(long: float, wide: float) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	_box(mesh, Vector3(0.02, long, 0.02), long * 0.5)
	_box(mesh, Vector3(wide, 0.1, 0.04), long + 0.05)
	return mesh


func _box(mesh: ArrayMesh, size: Vector3, middle: float) -> void:
	var box := BoxMesh.new()
	box.size = size
	var arrays := box.surface_get_arrays(0)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in points.size():
		points[i].y += middle
	arrays[Mesh.ARRAY_VERTEX] = points
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)


func _sides(long: float, wide: float, looks: Array) -> Array[Parts.Part]:
	var out: Array[Parts.Part] = [Parts.made("point", Vector3(0.0, long + 0.1, 0.0), Vector3(0.0, long + 0.1, 0.0), Vector3.UP)]
	for side: float in looks if not looks.is_empty() else [0.0]:
		out.append(Parts.made("edge", Vector3(wide * 0.5 * side, long, 0.0), Vector3(wide * 0.5 * side, long + 0.1, 0.0), Vector3(side, 0.0, 0.0)))
	return out


func _figure(key: String, mesh: Mesh, parts: Array[Parts.Part], body := "") -> Node3D:
	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	figure.wear({"hand": key, "body": body})
	figure.teleport(Vector3.ZERO, 0.0)
	for i in 40:
		figure.advance(1.0 / 60.0)
	if mesh != null:
		figure.weapon().mesh = mesh
		figure._gear.parts = parts
	return figure


func _strikes(key: String, mesh: Mesh, parts: Array[Parts.Part], body := "") -> void:
	var figure := _figure(key, mesh, parts, body)
	var seldom := _figure(key, mesh, parts, body)
	var heft: Heft = figure._gear.heft()
	var both: bool = figure._gear.is_in_both_hands()
	var what := "%s, %.2f m, heft %.2f%s" % [key, heft.above, heft.heft(), "" if body == "" else ", in " + body]
	var among := Beat.moves(figure._gear.parts, both)
	var ticks: Array = EnemyRecord.wielded(key)
	var joints := JointRange.new(figure.skeleton())
	var stood := [_foot(figure, 0).y, _foot(figure, 1).y]
	var old := {}
	if mesh == null:
		old = _clip(key, body)
	for turn in among.size() + 1:
		var began := _places(figure)
		var ended := PackedVector3Array()
		var course: Array[Transform3D] = []
		var times := PackedFloat64Array()
		var lands := 0
		var held := Vector2.INF
		for phase in PHASES:
			var moments := _moments(phase, heft.heft())
			for step in moments.size():
				var at := moments[step]
				var state := {"phase": phase, "heading": 0.0, "phase_start_tick": turn * 100 + PHASES.find(phase)}
				figure.present_combat(state, at, false)
				# One that is looked at now and then shows the same.
				var when := "%s, %s at %s %.2f" % [what, figure._last_move, phase, at]
				var now := _places(figure)
				if step % 8 == 0:
					seldom.present_combat(state, at, false)
					var other := _places(seldom)
					if _apart(now, other) > SAME:
						_fails("looks", _apart(now, other), "%.4f m elsewhere (%s) when it is looked at less often: %s" % [_apart(now, other), _furthest(figure, now, other), when])
				if step == 0:
					var before := began if phase == "windup" else ended
					if _apart(now, before) > (JOINS if phase == "windup" else SAME):
						_fails("jumps", _apart(now, before), "%.4f m from the pose before (%s): %s" % [_apart(now, before), _furthest(figure, now, before), when])
				_holds(figure, when, both)
				_stands(figure, when, ended, stood, phase, step, step == moments.size() - 1)
				_bends(joints, when)
				if key != "" and (phase == "strike" or phase == "windup" and at > 1.0 - Beat.strike_of(heft.heft())):
					if step == 0:
						lands = course.size() - 1
					else:
						course.append(figure.weapon().global_transform)
						times.append(at * ticks[0] if phase == "windup" else ticks[0] + at * ticks[1])
					held = _grasps(figure, when, both, held)
				ended = now
				_looks += 1
			if phase == "strike" and key != "":
				var astray := EdgeLead.measure(course, times, figure._gear.parts, Beat.is_straight(figure._last_move, both), lands)
				if astray.worst > ASTRAY:
					_fails("astray", astray.worst, "what strikes looks %.0f degrees aside from where it goes, %d of %d into the strike: %s, %s" % [
							astray.worst, astray.at, course.size(), what, figure._last_move])
			if phase == "windup":
				var tip: Vector3 = figure._striking_end()
				if tip.z < absf(tip.x) * 2.0:
					_fails("aim", absf(tip.x), "it lands beside the target at %s: %s, %s" % [tip.snappedf(0.01), what, figure._last_move])
				if not old.is_empty() and tip.z < old.reach - SAME:
					_fails("reach", old.reach - tip.z, "it lands at %.3f m, v1's at %.3f: %s, %s" % [tip.z, old.reach, what, figure._last_move])
	if not old.is_empty():
		_warns(figure, what, old, among)
	_lets_go(figure, what)
	figure.free()
	seldom.free()


## The strike is looked at more closely than the rest: it is quick.
func _moments(phase: String, heft: float) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	var begins := 1.0 - Beat.strike_of(heft)
	for step in STEPS + 1:
		var on := float(step) / STEPS
		out.append(on if phase != "windup" else begins * on * 2.0 if on <= 0.5 else lerpf(begins, 1.0, on * 2.0 - 1.0))
	return out


## No joint goes beyond a living one's range in any phase.
func _bends(joints: JointRange, when: String) -> void:
	for row in joints.measure():
		if row[2] > 0.0:
			_fails(row[0], row[2], "%s is at %.0f degrees, %.0f beyond its range: %s" % [row[0], row[1], row[2] + JointRange.TOLERANCE, when])


## How far each fist is turned round what it holds [left, right], which stays so from `before` on.
func _grasps(figure: Node3D, when: String, both: bool, before: Vector2) -> Vector2:
	var sk: Skeleton3D = figure.skeleton()
	var weapon: Basis = figure.weapon().global_basis.orthonormalized()
	var fist: Basis = figure._gear.in_hand().basis * Basis(figure._gear.lies.inverse())
	var out := Vector2.ZERO
	for side: int in [0, 1] if both else [1]:
		var hand := sk.global_basis * sk.get_bone_global_pose(sk.find_bone(["hand_l", "hand_r"][side])).basis * fist
		out[side] = hand.x.slide(weapon.y).signed_angle_to(weapon.x, weapon.y)
		var slips := absf(rad_to_deg(angle_difference(before[side], out[side]))) if before.is_finite() else 0.0
		if slips > SLIPS:
			_fails("slips", slips, "the weapon turns %.1f degrees in the %s hand as it strikes: %s" % [slips, ["left", "right"][side], when])
	return out


## One hurt in the middle of its blow lets go of it from the pose it was in, weapon and all.
func _lets_go(figure: Node3D, what: String) -> void:
	figure.present_combat({"phase": "windup", "heading": 0.0, "phase_start_tick": 9000}, 1.0, false)
	figure.present_combat({"phase": "strike", "heading": 0.0, "phase_start_tick": 9001}, 0.5, false)
	var before := _places(figure)
	figure.present_combat({"phase": "hurt", "heading": 0.0, "phase_start_tick": 9002}, 0.0, false)
	var now := _places(figure)
	if _apart(now, before) > JOINS:
		_fails("lets go", _apart(now, before), "%.3f m from the pose it is hurt in (%s): %s, %s" % [_apart(now, before), _furthest(figure, now, before), what, figure._last_move])


func _holds(figure: Node3D, when: String, both: bool) -> void:
	var weapon: MeshInstance3D = figure.weapon()
	if weapon == null:
		return
	var box := weapon.mesh.get_aabb()
	var low := INF
	for corner in 8:
		low = minf(low, (weapon.global_transform * box.get_endpoint(corner)).y)
	if low < 0.0:
		_fails("ground", -low, "the weapon is %.4f m in the ground: %s" % [-low, when])
	if both:
		var sk: Skeleton3D = figure.skeleton()
		var palm := weapon.global_transform.affine_inverse() * sk.global_transform * sk.get_bone_global_pose(sk.find_bone("hand_l")).origin
		var off := Vector3(palm.x, maxf(0.0, box.position.y - palm.y), palm.z).length()
		if off > OFF:
			_fails("haft", off, "the left hand is %.4f m off: %s" % [off, when])


## A foot on the ground stays where it is, and the front one stands there from before the blow lands.
func _stands(figure: Node3D, when: String, before: PackedVector3Array, stood: Array, phase: String, step: int, last: bool) -> void:
	var sk: Skeleton3D = figure.skeleton()
	for side in 2:
		var bone := sk.find_bone(["foot_l", "foot_r"][side])
		var foot := _foot(figure, side)
		var high: float = foot.y - stood[side]
		var knee := (sk.global_transform * sk.get_bone_global_pose(sk.find_bone(["shin_l", "shin_r"][side])).origin).y
		if knee < KNEE:
			_fails("knee", KNEE - knee, "a knee is %.4f m over the ground: %s" % [knee, when])
		if high < -SLIDES:
			_fails("sinks", -high, "a foot is %.4f m lower than it stands: %s" % [-high, when])
		if (phase == "strike" or phase == "windup" and last) and high > STANDS:
			_fails("lands", high, "a foot is %.4f m up as the blow lands: %s" % [high, when])
		if step > 0 and high < STANDS and before[bone].y - stood[side] < STANDS:
			var slid := Vector2(foot.x - before[bone].x, foot.z - before[bone].z).length()
			if slid > SLIDES:
				_fails("slides", slid, "a standing foot goes %.4f m: %s" % [slid, when])


func _foot(figure: Node3D, side: int) -> Vector3:
	var sk: Skeleton3D = figure.skeleton()
	return sk.global_transform * sk.get_bone_global_pose(sk.find_bone(["foot_l", "foot_r"][side])).origin


## It is seen to come no later than v1's clip after its first pose, which that cut to.
func _warns(figure: Node3D, what: String, old: Dictionary, among: Array) -> void:
	for move: String in among:
		figure._stand_ready()
		figure._rig.sync_attachments()
		var from := _shows(figure)
		var blow: RefCounted = figure.AttackPose.new(figure._rig, figure._gear)
		blow.begin(move, null, figure._stand_ready)
		var seen := 1.0
		for step in STEPS + 1:
			blow.show("windup", float(step) / STEPS)
			figure._rig.sync_attachments()
			if _apart(_shows(figure), from) > SEEN:
				seen = float(step) / STEPS
				break
		if seen > old.seen:
			_fails("warns", seen - old.seen, "seen at %.2f of its windup, v1's at %.2f: %s, %s" % [seen, old.seen, what, move])


## Where v1's blow lands, and when it is seen to come.
func _clip(key: String, body: String) -> Dictionary:
	var figure := _figure(key, null, [], body)
	ClipBlow.pose(figure, "windup", 0.0)
	var from := _shows(figure)
	var out := {"seen": 1.0}
	for step in STEPS + 1:
		ClipBlow.pose(figure, "windup", float(step) / STEPS)
		if out.seen == 1.0 and _apart(_shows(figure), from) > SEEN:
			out.seen = float(step) / STEPS
	out.reach = figure._striking_end().z
	figure.free()
	return out


func _places(figure: Node3D) -> PackedVector3Array:
	var sk: Skeleton3D = figure.skeleton()
	var out := PackedVector3Array()
	for bone in sk.get_bone_count():
		out.append(sk.global_transform * sk.get_bone_global_pose(bone).origin)
	if figure.weapon() != null:
		# Its end, and beside it, which tells how it is turned.
		for aside: float in [0.0, 0.1]:
			out.append(figure.weapon().global_transform * Vector3(aside, figure.weapon().mesh.get_aabb().end.y, 0.0))
	return out


func _shows(figure: Node3D) -> PackedVector3Array:
	var out := _places(figure)
	out.append(figure._striking_end())
	return out


func _furthest(figure: Node3D, one: PackedVector3Array, other: PackedVector3Array) -> String:
	var most := 0
	for bone in one.size():
		if one[bone].distance_to(other[bone]) > one[most].distance_to(other[most]):
			most = bone
	return "weapon" if most >= figure.skeleton().get_bone_count() else figure.skeleton().get_bone_name(most)


func _apart(one: PackedVector3Array, other: PackedVector3Array) -> float:
	var most := 0.0
	for bone in one.size():
		most = maxf(most, one[bone].distance_to(other[bone]))
	return most
