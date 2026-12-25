extends SceneTree
## Holds every row of creature_bodies.gd to what the shared drawing needs of it, whatever the
## body plan, so a kind can be added by a row alone or is refused here: colours that are its
## own, feet and belly on the ground, soles that stay where they are put at the pace the walk
## was drawn for, and an attack that reaches its pose, blow and end when its motion meta says.
## What one kind alone does is tested in creature_figure_test.gd.

const Creature := preload("res://actor/creature_figure.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const EnemyRecord := preload("res://actor/tests/enemy_record.gd")
## v1 measured its clips at their own 30 frames a second.
const FRAME := 1.0 / 30.0
## The limits of creature_figure_test.gd [m].
const CONTACT := 0.012
const BEARING := 0.015
const SKATE := 0.02
## v1 surfaces with these names are grey until v1's game dyed them by material or faction
## (model_catalog.gd tint_voxel_material @ 97d5acbc), which the shared drawing does not do.
const DYED := ["mat_", "fac_"]
## A body this far from where it stood has fallen, some part of it at least [m].
const FALLEN := 0.1

var cases := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for kind: String in Bodies.ROWS:
		for check: Callable in [_wears_its_own_colours, _keeps_to_the_ground, _soles_stay_put, _attack_keeps_the_metas_time]:
			var body: Node3D = Creature.new(kind, 1)
			root.add_child(body)
			var failure: String = check.call(body, Bodies.row(kind))
			body.free()
			cases += 1
			if failure != "":
				push_error("%s %s: %s" % [kind, check.get_method(), failure])
				quit(1)
				return
	var failure := _every_enemy_falls()
	if failure != "":
		push_error("_every_enemy_falls: " + failure)
		quit(1)
		return
	print("creature row checks ran: %d for %d kinds" % [cases, Bodies.ROWS.size()])
	print("GOCCHA_TEST_OK")
	quit()


func _show(body: Node3D, phase: String, progress: float, span: float, clock: float, at := Vector3.ZERO) -> void:
	body.present(at, EnemyRecord.told({"phase": phase, "heading": 0.0}, body.kind), progress, span, clock)


func _wears_its_own_colours(body: Node3D, _row: Dictionary) -> String:
	var seen := 0
	for drawn: MeshInstance3D in body.skeleton.find_children("*", "MeshInstance3D", true, false):
		for surface in drawn.mesh.get_surface_count():
			var colour: String = drawn.mesh.surface_get_material(surface).resource_name
			seen += 1
			for prefix: String in DYED:
				if colour.begins_with(prefix):
					return "surface %s waits for a dye" % colour
	return "" if seen > 0 else "no surface drawn"


## A body that stands is never sunk or lifted in rest or attack; one that flies stays clear.
func _keeps_to_the_ground(body: Node3D, row: Dictionary) -> String:
	for i in 8:
		_show(body, "idle", 0.0, 0.0, i * 0.4)
		var failure := _grounded(body, row.idle)
		if failure != "":
			return failure
	var corners := Probe.corners(body.skeleton)
	for phase: String in ["windup", "strike", "recover"]:
		for progress: float in [0.0, 0.25, 0.5, 0.75, 1.0]:
			_show(body, phase, progress, 0.5, 4.0)
			var low: float = Probe.lowest(body.skeleton, 0.0, []).all
			# The quick way that the longer trials take finds the same as every vertex does.
			var deep: float = Probe.depth(body.skeleton, corners, -INF)[0]
			if absf(deep + low) > 0.0001:
				return "%s at %.2f is %.5f m deep by its corners and %.5f m by all it has" % [phase, progress, deep, -low]
			if low < -CONTACT:
				return "%s at %.2f sinks %.3f m" % [phase, progress, -low]
	return ""


func _grounded(body: Node3D, clip: String) -> String:
	var low: float = Probe.lowest(body.skeleton, 0.0, []).all
	var stands: bool = body.meta.is_grounded(clip)
	if low < -CONTACT or (stands and low > CONTACT):
		return "%s has its lowest point at %.3f m" % [clip, low]
	return ""


func _soles_stay_put(body: Node3D, row: Dictionary) -> String:
	if not body.meta.is_grounded(row.move):
		return ""
	var walk: Dictionary = body.meta.entry(row.move)
	var limbs: Array = (walk.get("locomotion", {}).get("per_limb_peak_cm", {}) as Dictionary).keys()
	# One that walks by the rule for many legs has no steps in its clip: all its legs are judged.
	if row.get("gait", false):
		var bones: Skeleton3D = body.skeleton
		limbs = row.planted.map(func(femur: String) -> String:
			return bones.get_bone_name(bones.get_bone_children(bones.find_bone(femur))[0]))
	var cycle: float = float(walk.duration_sec) / float(row.stride_cycles)
	var pace: float = float(row.move_stride_m) / cycle
	var state := {}
	if row.get("gait", false):
		body._seek(row.idle, 0.0)
		state.soles = Probe.standing_soles(body.skeleton, limbs)
	# A foot already down as the walk begins has no touchdown to measure from.
	var waiting := limbs.duplicate()
	for frame in ceili(2.5 * cycle / FRAME):
		var clock := frame * FRAME
		_show(body, "move", 0.0, 0.0, clock, Vector3(0, 0, pace * clock))
		Probe.track(body.skeleton, limbs, 0.0, BEARING, clock, state)
		for limb: String in waiting.duplicate():
			if state.has(limb):
				state.erase(limb)
			else:
				waiting.erase(limb)
	var slid := Probe.slip(state)
	var judged := Probe.judged(state)
	print("%s: %d of %d feet judged, slid at most %.4f m at %.2f m/s" % [body.kind, judged.size(), limbs.size(), slid, pace])
	for limb: String in limbs:
		if limb not in judged:
			return "%s never %s" % [limb, "leaves the ground" if limb in waiting else "stands on the ground and leaves it"]
	if slid > SKATE:
		return "soles slid %.4f m" % slid
	return ""


func _attack_keeps_the_metas_time(body: Node3D, row: Dictionary) -> String:
	var attack: Dictionary = body.meta.entry(row.attack)
	var marks := {}
	for mark: String in attack.events:
		var value: Variant = attack.events[mark]
		var frame: float = value.frame if value is Dictionary else value
		marks[mark] = (frame - float(attack.play_range[0])) / body.meta.fps
	var end: float = (float(attack.play_range[1]) - float(attack.play_range[0])) / body.meta.fps
	for step: Array in [["windup", 0.0, 0.0], ["windup", Creature.RUSH, marks.telegraph_hold], ["windup", 1.0, marks.contact],
			["strike", 1.0, marks.get("emit_stop", marks.contact)], ["recover", 1.0, end]]:
		_show(body, step[0], step[1], 0.5, 4.0)
		var shown: Dictionary = body.observe()
		if shown.clip != row.attack or absf(shown.at - step[2]) > 0.02:
			return "%s at %.2f shows %s at %.3f s, not %.3f s" % [step[0], step[1], shown.clip, shown.at, step[2]]
	return ""


## A kind the game can kill must be seen to fall. A row alone may lack a fall, for as long as no
## enemy definition names its kind.
func _every_enemy_falls() -> String:
	var enemies := EnemyRecord.ids()
	if enemies.is_empty():
		return "no enemy is defined"
	for kind in enemies:
		if not Bodies.has(kind):
			return "%s has no body" % kind
	var standing: Array[String] = []
	for kind: String in Bodies.ROWS:
		if _fall_of(kind) < FALLEN:
			standing.append(kind)
			if kind in enemies:
				return "%s stays standing when killed" % kind
	print("enemies that fall: %s; bodies without a fall, no enemy yet: %s" % [enemies, standing])
	return ""


## The farthest any part of a killed body comes to lie from where it stood [m].
func _fall_of(kind: String) -> float:
	var body: Node3D = Creature.new(kind, 1)
	root.add_child(body)
	_show(body, "idle", 0.0, 0.0, 0.0)
	var stood := Probe.points(body.skeleton)
	_show(body, "fallen", 1.0, body.fall_seconds, body.fall_seconds)
	var lies := Probe.points(body.skeleton)
	body.free()
	var farthest := 0.0
	for i in stood.size():
		farthest = maxf(farthest, stood[i].distance_to(lies[i]))
	return farthest
