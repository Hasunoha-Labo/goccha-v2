extends SceneTree
## Holds every enemy defined in content/enemies/enemies.json to its model contact geometry:
## positive horn and depth, hits within TOUCH across [2 * walk_radius, reach], misses clearing
## TOUCH past reach, no floor sinking, and planted-foot / leap-landing soundness for gait bodies.
## Reads enemies.json directly and never branches on a creature's name.

const Creature := preload("res://actor/creature_figure.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const EnemyRecord := preload("res://actor/tests/enemy_record.gd")
const WANDERER := "res://assets/v1/actors/actor_player_wanderer_anim.glb"

const TPS := 64.0
const TICK := 1.0 / TPS
const STRIKE := 6
const UNIT_M := 1.0 / 1024.0
const HERO_RADIUS_M := 328.0 * UNIT_M
const CONTACT := 0.012
const BEARING := 0.015
const TOUCH := 0.10
const VOXEL := 0.03125
const SKATE := 0.02
const BLOW_ABOVE := 0.20
const LAND_STEP_LIMIT := 0.18

var hero_vertices := PackedVector3Array()


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var model := (load(WANDERER) as PackedScene).instantiate() as Node3D
	root.add_child(model)
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		for surface in mesh.mesh.get_surface_count():
			hero_vertices.append_array(mesh.global_transform * (mesh.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX] as PackedVector3Array))
	model.free()
	var ids := EnemyRecord.ids()
	if ids.is_empty():
		push_error("no enemies defined")
		quit(1)
		return
	var checked := 0
	for kind in ids:
		var failure := _check_enemy(kind)
		if failure != "":
			push_error("%s: %s" % [kind, failure])
			quit(1)
			return
		checked += 1
	print("enemy contact checks ran: %d enemies" % checked)
	print("GOCCHA_TEST_OK")
	quit()


func _limbs(body: Node3D, row: Dictionary) -> Array:
	if not row.get("gait", false):
		return []
	var out: Array = []
	for femur: String in row.planted:
		var fi: int = body.skeleton.find_bone(femur)
		out.append(body.skeleton.get_bone_name(body.skeleton.get_bone_children(fi)[0]))
	return out


## What strikes: all of it but the legs it walks on, which pass beside whoever it bites.
func _trunk(body: Node3D, row: Dictionary) -> PackedVector3Array:
	var legs := {}
	if row.get("gait", false):
		for bone: int in body.skeleton.get_bone_count():
			var over := bone
			while over >= 0 and body.skeleton.get_bone_name(over) not in row.planted:
				over = body.skeleton.get_bone_parent(over)
			if over >= 0:
				legs[body.skeleton.get_bone_name(bone)] = true
	var out := PackedVector3Array()
	for vertex in Probe.posed(body.skeleton):
		if not legs.has(vertex.bone):
			out.append(vertex.point)
	return out


## Runs one full attack (idle -> windup -> strike -> recover) and measures contact gap, sinking,
## foot slip, and leap landing smoothness.
func _trial(kind: String, record: Dictionary, away: float, ramming: bool, lunging := true, aside := 0.0) -> Dictionary:
	var row := Bodies.row(kind)
	if not lunging:
		row = row.merged({"horn": 0.0}, true)
	var body: Node3D = Creature.new(kind, 1, row)
	root.add_child(body)
	var windup := int(record.attack.windup_ticks)
	var recover := int(record.attack.recovery_ticks)
	var ram_ticks := int(record.ram.duration_ticks) if ramming and record.ram != null else 0
	var mps := float(record.ram.speed_mm_per_second) / 1000.0 if ramming and record.ram != null else 0.0
	var stop_m: float = float(record.body.walk_radius_units) * UNIT_M + HERO_RADIUS_M
	var wall := away - stop_m if ramming else INF
	var limbs := _limbs(body, row)
	var stances := {}
	var at := Vector3.ZERO
	var target := Vector3(aside, 0.0, away)
	var base_t := 8
	for t in base_t:
		body.present(at, {"phase": "idle", "heading": 0.0, "phase_start_tick": 0}, 0.0, 0.0, t * TICK, {}, target)
	var gap := INF
	var blow := INF
	var lunge := 0.0
	var min_y := INF
	var land_step := 0.0
	var prev_feet: Array[Vector3] = []
	for tick in windup + STRIKE + recover:
		if ramming and tick > windup - ram_ticks and tick <= windup:
			at.z = minf(at.z + mps * TICK, wall)
		var obs: Dictionary
		var prog: float
		var span: float
		if tick < windup:
			obs = EnemyRecord.told({"phase": "windup", "heading": 0.0, "phase_start_tick": base_t}, kind, ramming)
			prog = float(tick) / windup
			span = windup * TICK
		elif tick < windup + STRIKE:
			obs = {"phase": "strike", "heading": 0.0, "phase_start_tick": base_t + windup}
			prog = float(tick - windup) / STRIKE
			span = STRIKE * TICK
		else:
			obs = {"phase": "recover", "heading": 0.0, "phase_start_tick": base_t + windup + STRIKE}
			prog = float(tick - windup - STRIKE) / recover
			span = recover * TICK
		body.present(at, obs, prog, span, (base_t + tick) * TICK, {}, target)
		if tick == windup:
			var hero := Transform3D(Basis(Vector3.UP, PI), target) * hero_vertices
			gap = Probe.gap(Probe.points(body.skeleton), hero, Vector3.BACK, BLOW_ABOVE)
			# On two grids half a cell apart, or it depends on which side of a line an edge falls.
			var trunk := _trunk(body, row)
			var half := Transform3D(Basis.IDENTITY, Vector3.RIGHT * Probe.CELL / 2.0)
			blow = minf(Probe.gap(trunk, hero, Vector3.BACK, BLOW_ABOVE), Probe.gap(half * trunk, half * hero, Vector3.BACK, BLOW_ABOVE))
			lunge = body.observe().lunge
		var low := Probe.lowest(body.skeleton, 0.0, limbs)
		min_y = minf(min_y, low.all)
		if not limbs.is_empty():
			Probe.track(body.skeleton, limbs, 0.0, BEARING, (base_t + tick) * TICK, stances)
			var feet: Array[Vector3] = body._feet()
			if tick == windup and not prev_feet.is_empty():
				for i in feet.size():
					land_step = maxf(land_step, feet[i].distance_to(prev_feet[i]))
			prev_feet = feet
	var raw_slip := 0.0
	if not limbs.is_empty():
		Probe.slip(stances, true)
		raw_slip = stances.raw
	body.free()
	return {"gap": gap, "blow": blow, "lunge": lunge, "at": at.z, "min_y": min_y, "slip": raw_slip, "land_step": land_step}


func _check_enemy(kind: String) -> String:
	var record := EnemyRecord.of(kind)
	var row := Bodies.row(kind)
	if float(row.horn) <= 0.0 or float(row.depth) <= 0.0:
		return "missing measured horn/depth in creature_bodies.gd: %s" % [row]
	var stop_m: float = float(record.body.walk_radius_units) * UNIT_M + HERO_RADIUS_M
	var reach_m: float = float(record.attack.reach_units) * UNIT_M
	# Hits from body contact to edge of reach must reach within TOUCH.
	for away: float in [stop_m, lerpf(stop_m, reach_m, 0.5), reach_m]:
		var res := _trial(kind, record, away, false)
		print("  %-12s hit  @%.3fm: lunge=%.3f gap=%+.3f min_y=%+.4f slip=%.4f" % [
			kind, away, res.lunge, res.blow, res.min_y, res.slip])
		if res.blow > TOUCH or res.blow < -1.5 * TOUCH:
			return "standing hit at %.3f m ended with gap %+.3f m" % [away, res.blow]
		if res.min_y < -CONTACT:
			return "standing hit at %.3f m sank %.4f m" % [away, -res.min_y]
		if res.slip > SKATE:
			return "standing hit at %.3f m slid %.4f m" % [away, res.slip]
	# So must one that lands on the very edge of the ground it covers to either side, but for what the
	# lunge fades over. A round front is a voxel further off there than one that is flat.
	var edge: float = float(record.attack.contact.far_half_width_units) * UNIT_M - Creature.ASIDE
	for aside: float in [-edge, edge]:
		var away := sqrt(reach_m ** 2 - edge ** 2) - UNIT_M
		var res := _trial(kind, record, away, false, true, aside)
		print("  %-12s edge @%.3fm %+.3fm: lunge=%.3f gap=%+.3f" % [kind, away, aside, res.lunge, res.blow])
		if res.blow > TOUCH + VOXEL or res.blow < -1.5 * TOUCH:
			return "hit %+.3f m to the side ended with gap %+.3f m" % [aside, res.blow]
	# Negative control: holding back the lunge stops short at the edge of reach when a lunge is needed.
	if reach_m - float(row.horn) - float(row.depth) - Creature.SHY > 0.05:
		var held := _trial(kind, record, reach_m, false, false)
		if held.gap <= TOUCH:
			return "control without lunge still passed at edge of reach (gap %+.3f m)" % held.gap
	# Misses beyond reach must stay clear by more than TOUCH.
	for away: float in [reach_m + UNIT_M, reach_m + 0.08, reach_m + 0.15]:
		var res := _trial(kind, record, away, false)
		print("  %-12s miss @%.3fm: lunge=%.3f gap=%+.3f min_y=%+.4f slip=%.4f" % [
			kind, away, res.lunge, res.gap, res.min_y, res.slip])
		if res.gap <= TOUCH:
			return "standing miss at %.3f m touched hero (gap %+.3f m)" % [away, res.gap]
		if res.min_y < -CONTACT or res.slip > SKATE:
			return "standing miss at %.3f m sank %.4f m or slid %.4f m" % [away, -res.min_y, res.slip]
	# Charging enemies: ram from near_units to far_units must reach, land smoothly, and not slide.
	if record.ram != null:
		var ram_near: float = float(record.ram.near_units) * UNIT_M
		var ram_far: float = float(record.ram.far_units) * UNIT_M
		for away: float in [ram_near, lerpf(ram_near, ram_far, 0.5), ram_far]:
			var res := _trial(kind, record, away, true)
			print("  %-12s ram  @%.3fm: at=%.3f lunge=%.3f gap=%+.3f min_y=%+.4f slip=%.4f land=%.3f" % [
				kind, away, res.at, res.lunge, res.blow, res.min_y, res.slip, res.land_step])
			if away - res.at > reach_m + 0.001:
				return "ram from %.3f m stopped %.3f m short of reach %.3f m" % [away, away - res.at, reach_m]
			if res.blow > TOUCH or res.blow < -1.5 * TOUCH:
				return "ram hit from %.3f m ended with gap %+.3f m" % [away, res.blow]
			if res.min_y < -CONTACT or res.slip > SKATE:
				return "ram from %.3f m sank %.4f m or slid %.4f m" % [away, -res.min_y, res.slip]
			if res.land_step > LAND_STEP_LIMIT:
				return "ram from %.3f m snapped foot %.3f m on landing" % [away, res.land_step]
	return ""
