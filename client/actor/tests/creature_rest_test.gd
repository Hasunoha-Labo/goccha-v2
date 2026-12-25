extends SceneTree
## Checks every creature in creature_bodies.gd on the last frame of every way it can die against
## the shared physical resting rule (body_rest.gd): weight on the ground, centre of mass inside
## the ground-contact hull, no sinking past SUNK, and no limb, arm or tail held up in midair.
##
## Known pre-existing failures from main are listed in KNOWN_MAIN_FAULTS; the test fails if any
## listed entry passes so the list can only shrink. Synthetic negative tests break each part of
## the rule on a passing corpse and assert that BodyRest catches every fault.

const Creature := preload("res://actor/creature_figure.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const BodyRest := preload("res://actor/tests/body_rest.gd")
const EnemyRecord := preload("res://actor/tests/enemy_record.gd")
const Fall := preload("res://actor/fall_body.gd")
const FallBlow := preload("res://actor/fall_blow.gd")
const FallGround := preload("res://actor/fall_ground.gd")

const DIRS := [
	["front", Vector3.BACK],
	["back", Vector3.FORWARD],
	["left", Vector3.LEFT],
	["right", Vector3.RIGHT],
]

## Pre-existing main-branch creatures that do not yet satisfy BodyRest. Each entry must fail;
## if one starts passing, this test fails until it is removed (list can only shrink).
const KNOWN_MAIN_FAULTS := {
	"iron_beetle:overturn_front": true,
	"iron_beetle:overturn_back": true,
	"iron_beetle:overturn_left": true,
	"iron_beetle:overturn_right": true,
	"cave_bat:limp_right": true,
	"shadow_hound:drop": true,
	"lizard_lancer:clip": true,
	"crypt_guardian:limp_front": true,
	"crypt_guardian:limp_left": true,
	"crypt_guardian:limp_right": true,
	"crypt_guardian:limp_unseen": true,
}


func _initialize() -> void:
	_run.call_deferred()


static func _open(_cell: Vector2i) -> Dictionary:
	return {"corners": Vector4.ZERO, "solid": false, "boxes": [] as Array[AABB]}


func _run() -> void:
	var seen_known := {}
	var failures: Array[String] = []
	var checked := 0
	for kind: String in Bodies.ROWS:
		var row := Bodies.row(kind)
		var cases := _cases_for(kind, row)
		for entry: Array in cases:
			checked += 1
			var case_id: String = entry[0]
			var result: Dictionary = entry[1]
			var status := "PASS" if result.ok else "FAIL"
			var tag := " (known main)" if KNOWN_MAIN_FAULTS.has(case_id) else ""
			print("%-30s %s%s min=%.4f trunk=%.4f(%s) margin=%+.4f%s" % [
				case_id, status, tag, result.min_y, result.trunk_min, result.carried_by, result.com_margin,
				"" if result.faults.is_empty() else " faults=%s" % str(result.faults)])
			if KNOWN_MAIN_FAULTS.has(case_id):
				seen_known[case_id] = true
				if result.ok:
					failures.append("known main fault %s now passes: remove it from KNOWN_MAIN_FAULTS" % case_id)
			elif not result.ok:
				failures.append("%s: %s" % [case_id, "; ".join(result.faults)])
	for case_id: String in KNOWN_MAIN_FAULTS:
		if not seen_known.has(case_id):
			failures.append("stale entry in KNOWN_MAIN_FAULTS: %s" % case_id)
	var neg_err := _check_broken_poses_fail()
	if neg_err != "":
		failures.append("negative check: %s" % neg_err)
	if not failures.is_empty():
		for msg in failures:
			push_error(msg)
		quit(1)
		return
	print("creature_rest: %d death cases checked (%d known main), 5 negative checks passed" % [checked, seen_known.size()])
	print("GOCCHA_TEST_OK")
	quit()


func _cases_for(kind: String, row: Dictionary) -> Array[Array]:
	var out: Array[Array] = []
	if row.fall == "overturn":
		for pair in DIRS:
			var body: Node3D = Creature.new(kind, 1)
			root.add_child(body)
			body.present(Vector3.ZERO, EnemyRecord.told({"phase": "idle", "heading": 0.0}, kind), 0.0, 0.0, 0.0)
			body.present(Vector3.ZERO, EnemyRecord.told({"phase": "fallen", "heading": 0.0}, kind),
				1.0, body.fall_seconds, body.fall_seconds, {"push": pair[1]})
			out.append(["%s:overturn_%s" % [kind, pair[0]], BodyRest.measure(body)])
			body.free()
	elif row.fall == "limp":
		for pair in DIRS:
			var body: Node3D = Creature.new(kind, 1)
			root.add_child(body)
			body.present(Vector3.ZERO, EnemyRecord.told({"phase": "idle", "heading": 0.0}, kind), 0.0, 0.0, 0.0)
			var blow := FallBlow.new()
			blow.motion = pair[1]
			blow.toward = pair[1]
			blow.at = Vector3.UP * body.chest - (pair[1] as Vector3) * 0.15
			blow.force = 1.0
			var run: Variant = body.fall_by(blow, FallGround.new(Vector3.ZERO, _open), Vector3.ZERO, 0.0)
			run.pose_at(Fall.END)
			body.present(Vector3.ZERO, EnemyRecord.told({"phase": "fallen", "heading": 0.0}, kind),
				1.0, Fall.END, Fall.END, {"fall": {"run": run, "seconds": Fall.END}})
			out.append(["%s:limp_%s" % [kind, pair[0]], BodyRest.measure(body)])
			body.free()
		var unseen: Node3D = Creature.new(kind, 1)
		root.add_child(unseen)
		unseen.present(Vector3.ZERO, EnemyRecord.told({"phase": "fallen", "heading": 0.0}, kind),
			1.0, Fall.END, Fall.END, {"push": Vector3.BACK})
		out.append(["%s:limp_unseen" % kind, BodyRest.measure(unseen)])
		unseen.free()
	else:
		var body: Node3D = Creature.new(kind, 1)
		root.add_child(body)
		body.present(Vector3.ZERO, EnemyRecord.told({"phase": "idle", "heading": 0.0}, kind), 0.0, 0.0, 0.0)
		body.present(Vector3.ZERO, EnemyRecord.told({"phase": "fallen", "heading": 0.0}, kind),
			1.0, body.fall_seconds, body.fall_seconds)
		out.append(["%s:%s" % [kind, row.fall], BodyRest.measure(body)])
		body.free()
	return out


## Perturbs a passing grounded corpse with each of the 5 failure modes (sinking, floating trunk,
## centre of mass outside support, a limb held up in the air, and one that props itself up from the
## ground) and verifies BodyRest catches each.
func _check_broken_poses_fail() -> String:
	# Pick the first grounded passing clip-based body with at least one limb chain from Bodies.ROWS.
	var picked := ""
	var picked_limb := -1
	for kind: String in Bodies.ROWS:
		var row := Bodies.row(kind)
		if row.fall != "clip" or KNOWN_MAIN_FAULTS.has("%s:clip" % kind):
			continue
		var probe: Node3D = Creature.new(kind, 1)
		root.add_child(probe)
		probe.present(Vector3.ZERO, EnemyRecord.told({"phase": "fallen", "heading": 0.0}, kind),
			1.0, probe.fall_seconds, probe.fall_seconds)
		var res := BodyRest.measure(probe)
		if res.grounded and res.ok:
			var skel: Skeleton3D = probe.skeleton
			for i in skel.get_bone_count():
				var bn := skel.get_bone_name(i)
				if not (bn in res.trunk) and not skel.get_bone_children(i).is_empty():
					picked = kind
					picked_limb = i
					break
		probe.free()
		if picked != "":
			break
	if picked == "":
		return "no passing grounded multi-bone corpse available for negative checks"
	# 1. Sinking below ground limit.
	var sunk_res := _perturbed(picked, func(b: Node3D) -> void:
		b._model.position.y -= 0.04)
	if sunk_res.ok or not _has_fault(sunk_res, "sinks"):
		return "sinking not caught on %s: %s" % [picked, str(sunk_res.faults)]
	# 2. Lifting trunk off the ground.
	var float_res := _perturbed(picked, func(b: Node3D) -> void:
		b._model.position.y += 0.08)
	if float_res.ok or not _has_fault(float_res, "trunk"):
		return "floating trunk not caught on %s: %s" % [picked, str(float_res.faults)]
	# 3. Tipping corpse onto one corner so CoM overhangs outside support hull.
	var tip_res := _perturbed(picked, func(b: Node3D) -> void:
		b._model.basis = Basis(Vector3.RIGHT, deg_to_rad(55.0)) * b._model.basis
		var low: float = BodyRest.measure(b).min_y
		b._model.position.y -= low)
	if tip_res.ok or not _has_fault(tip_res, "CoM"):
		return "tipped overhang CoM fault not caught on %s: %s" % [picked, str(tip_res.faults)]
	# 4. Holding a limb chain stiffly up into the air.
	var limb_res := _perturbed(picked, func(b: Node3D) -> void:
		var skel: Skeleton3D = b.skeleton
		var gp := skel.get_bone_global_pose(picked_limb)
		gp.origin.y += 0.35
		skel.set_bone_global_pose(picked_limb, gp))
	if limb_res.ok or not _has_fault(limb_res, "afloat"):
		return "raised limb not caught on %s: %s" % [picked, str(limb_res.faults)]
	# 5. Standing a part of a limb beside each corpse that dies by a clip: a strut at 45 degrees, but not
	# one that hangs straight down.
	var struts := [0]
	for kind: String in Bodies.ROWS:
		if Bodies.row(kind).fall != "clip":
			continue
		for off: float in [45.0, 0.0]:
			var before: int = struts[0]
			var res := _perturbed(kind, func(b: Node3D) -> void:
				_stand_as_strut(b, struts, off))
			if struts[0] > before and _has_fault(res, "braces") != (off > 0.0):
				return "limb %.0f deg off straight down on %s: %s" % [off, kind, str(res.faults)]
	if struts[0] == 0:
		return "no body has a limb long enough to stand as a strut"
	return ""


## Puts the longest part beyond the first of a paired limb beside the body, its tip on the ground, `off` degrees
## off straight down.
func _stand_as_strut(body: Node3D, found: Array, off: float) -> void:
	var skel: Skeleton3D = body.skeleton
	var trunk: Array = BodyRest.measure(body).trunk
	var points: Dictionary = BodyRest._collect_geometry(skel, 0.0).pts
	var best := -1
	var tip := Vector3.ZERO
	for bname: String in points:
		var i := skel.find_bone(bname)
		var up := BodyRest._geo_parent(skel, i, points)
		if bname in trunk or up == "" or up in trunk or absf(skel.get_bone_global_rest(i).origin.x) < 0.03:
			continue
		var joint := (skel.global_transform * skel.get_bone_global_pose(i)).origin
		for p: Vector3 in points[bname]:
			if p.distance_to(joint) > tip.length():
				tip = p - joint
				best = i
	if tip.length() * cos(deg_to_rad(45.0)) < BodyRest.PROP_HIGH:
		return
	found[0] += 1
	var to_world := skel.global_transform
	var pose := to_world * skel.get_bone_global_pose(best)
	var way := Vector3.DOWN.rotated(Vector3.BACK, deg_to_rad(off))
	pose.basis = Basis(Quaternion(tip.normalized(), way)) * pose.basis
	var back := (to_world * skel.get_bone_global_pose(best)).affine_inverse()
	pose.origin = Vector3.RIGHT * 3.0
	var low := INF
	for p: Vector3 in points[skel.get_bone_name(best)]:
		low = minf(low, (pose * (back * p)).y)
	pose.origin.y = -low
	skel.set_bone_global_pose(best, to_world.affine_inverse() * pose)


func _perturbed(kind: String, mutate: Callable) -> Dictionary:
	var body: Node3D = Creature.new(kind, 1)
	root.add_child(body)
	body.present(Vector3.ZERO, EnemyRecord.told({"phase": "fallen", "heading": 0.0}, kind),
		1.0, body.fall_seconds, body.fall_seconds)
	mutate.call(body)
	var res := BodyRest.measure(body)
	body.free()
	return res


static func _has_fault(res: Dictionary, needle: String) -> bool:
	for f: String in res.faults:
		if f.contains(needle):
			return true
	return false
