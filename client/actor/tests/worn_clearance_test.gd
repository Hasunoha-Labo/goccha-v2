extends SceneTree
## Armour adds no interference to the protagonist's motion (#140, #144). The drawn cells are
## posed by CPU skinning, as the GPU draws them, through standing, walking, running, keeping
## low, the sword and spear attacks, the throw, a hurt recoil and the collapse.
##
## Threshold, declared before measuring: two parts interpenetrate where a posed cell centre (or
## a point of the weapon's surface, sampled at half a voxel) comes closer than OVERLAP to
## another part's cell centre. Counted are
##   arms: free arm cells (below the shoulder rows v1's wardrobe keeps as a bridge,
##         z < SHOULDER - 2) against the head and hair, body, outfit, armour and cape (not the
##         shoulder caps, which ride the upper arm), and the left arm against the right;
##   weapon: the weapon's surface against everything but the arm that grips it.
## v1 certified its clips on the bare body, so each armoured sample may not exceed the bare
## body's count in the same sample. What the bare body itself overlaps is no pass: it is printed
## as BASELINE CLIPPING for someone to look at. Controls that must fail: the arm bones left
## where the bare arms were (the fit undone) and a weapon put through the chest.
##
## The weapon is in the hand, the only place an observation puts it.

const Figure := preload("res://actor/protagonist_figure.gd")
const PosedBody := preload("res://actor/tests/posed_body.gd")
const SkinContract := preload("res://actor/skin_contract.gd")
const DT := 1.0 / 60.0
## v1 wardrobe: rows from SHOULDER - 2 up join the arm to the trunk (tools/art/wear.py).
const SHOULDER := 12
const LOOKS: Array[String] = ["", "scale_armor", "vest"]
const ARMS: Array[int] = [SkinContract.REGION_ARM_L, SkinContract.REGION_ARM_R]
const CAPS: Array[int] = [SkinContract.REGION_CAP_L, SkinContract.REGION_CAP_R]
const KINDS: Array[String] = ["arms", "weapon"]
## Frames of movement sampled, and how many frames apart.
const PACES := [["walk", 0.6, 150], ["run", 3.0, 90]]
const LOW_PACES := [["low stand", 0.0, 60], ["low walk", 0.48, 150]]
const EVERY := 10
## Moments sampled through each combat phase; the swing itself is the last quarter of a windup.
const PHASE_STEPS := 16

var bodies := PosedBody.new()
var samples := 0
var compared := 0
var failures: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_unfitted_arms_are_caught()
	_weapon_through_the_chest_is_caught()
	for weapon: String in ["sword", "spear"]:
		_compare_with_bare(weapon)
	print("clearance samples: %d, armoured comparisons: %d" % [samples, compared])
	if compared == 0:
		failures.append("no armoured sample was compared")
	if not failures.is_empty():
		push_error("%d clearance failures:\n%s" % [failures.size(), "\n".join(failures)])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


## Samples every motion the same way for each look; an armoured count may not exceed the bare
## one. Prints each motion's worst count per look, so nothing hides behind the comparison.
func _compare_with_bare(gear: String) -> void:
	var counts := {}
	for look in LOOKS:
		counts[look] = _scenario(look, gear)
	var worst := {}
	var closest := {}
	for look in LOOKS:
		if counts[look].size() != counts[""].size() or counts[look].is_empty():
			failures.append("%s: '%s' ran %d samples, bare %d" % [gear, look, counts[look].size(), counts[""].size()])
			return
		for i: int in counts[look].size():
			var bare: Dictionary = counts[""][i]
			var worn: Dictionary = counts[look][i]
			var motion: String = worn.motion
			for kind in KINDS:
				var key := "%s, %s, %s" % [gear, motion, kind]
				if not worst.has(key):
					worst[key] = {}
				worst[key][look] = maxi(worst[key].get(look, 0), worn[kind])
				closest[key + look] = minf(closest.get(key + look, INF), worn.near[kind])
				if worn[kind] > bare[kind]:
					failures.append("%s, %s at %s: %d %s overlaps, bare %d" % [gear, look, worn.label, worn[kind], kind, bare[kind]])
			if look != "":
				compared += 1
	for key: String in worst:
		var flag := "  BASELINE CLIPPING" if worst[key][""] > 0 else ""
		var line := PackedStringArray()
		for look in LOOKS:
			var gap: float = closest[key + look]
			line.append("%s %d (closest %s)" % [look if look != "" else "bare", worst[key][look], "%.2f" % gap if gap < PosedBody.REACH * 0.6 else "over %.1f" % (PosedBody.REACH * 0.6)])
		print("%s: %s%s" % [key, ", ".join(line), flag])


## The armoured body with its arm bones back where the bare arms were must show interference.
func _unfitted_arms_are_caught() -> void:
	var figure := _figure({"hand": "", "body": "scale_armor"})
	var rig: Node3D = figure.body()
	var fitted := _count(figure, "stand", "fitted")
	rig._move_arms(-rig.arm_room)
	var unfitted := _count(figure, "stand", "unfitted")
	figure.free()
	print("control, arms: fitted %d, unfitted %d" % [fitted.arms, unfitted.arms])
	if unfitted.arms <= fitted.arms:
		failures.append("control: arms left inside the armour were not caught")


func _weapon_through_the_chest_is_caught() -> void:
	var figure := _figure({"hand": "sword", "body": ""})
	var skeleton: Skeleton3D = figure.skeleton()
	var held := _count(figure, "stand", "held")
	var sword: MeshInstance3D = figure.weapon()
	var chest := skeleton.get_bone_global_pose(skeleton.find_bone("chest")).origin
	sword.global_transform = skeleton.global_transform * Transform3D(Basis.IDENTITY, chest - sword.mesh.get_aabb().get_center())
	var through := _count(figure, "stand", "through")
	figure.free()
	print("control, weapon: held %d, through the chest %d" % [held.weapon, through.weapon])
	if through.weapon <= held.weapon:
		failures.append("control: a sword through the chest was not caught")


func _scenario(look: String, weapon: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var figure := _figure({"hand": weapon, "body": look})
	for i in 60:
		figure.advance(DT)
		if i % 15 == 14:
			out.append(_count(figure, "stand", str(i)))
	var at := Vector3.ZERO
	for pace: Array in PACES + LOW_PACES:
		figure.crouched = pace in LOW_PACES
		for i: int in pace[2]:
			at += Vector3(0, 0, 1) * float(pace[1]) * DT
			figure.place(at, 0.0)
			figure.advance(DT)
			if i % EVERY == EVERY - 1:
				out.append(_count(figure, pace[0], str(i)))
	for step in PHASE_STEPS + 1:
		var progress := float(step) / PHASE_STEPS
		figure.present_combat({"observed_id": 0, "heading": 0.0, "phase": "hurt"}, progress, true)
		out.append(_count(figure, "low hurt", "%.2f" % progress))
	figure.present_combat({"observed_id": 0, "heading": 0.0}, 0.0, true)
	figure.crouched = false
	for i in 30:
		figure.advance(DT)
	if not figure.throw():
		failures.append("'%s' with %s: the throw did not start" % [look, weapon])
	for i in ceili(float(figure.throw_timeline().duration) / DT):
		figure.advance(DT)
		if i % 6 == 5:
			out.append(_count(figure, "throw", str(i)))
	for phase: String in ["windup", "strike", "recover", "hurt", "fallen"]:
		for step in PHASE_STEPS + 1:
			var progress := float(step) / PHASE_STEPS
			figure.present_combat({"observed_id": 0, "heading": 0.0, "phase": phase}, progress, true)
			out.append(_count(figure, phase, "%.2f" % progress))
	figure.free()
	return out


func _figure(look: Dictionary) -> Node3D:
	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	figure.teleport(Vector3.ZERO, 0.0)
	figure.wear(look)
	figure.advance(DT)
	if figure.worn() != look:
		failures.append("%s shows %s" % [look, figure.worn()])
	return figure


## The overlaps in the figure's current pose.
func _count(figure: Node3D, motion: String, moment: String) -> Dictionary:
	samples += 1
	var arms := {SkinContract.REGION_ARM_L: [], SkinContract.REGION_ARM_R: []}
	var right := {}
	var trunk := {}
	var around := {}
	var gripping: bool = figure.weapon() != null
	var cells := bodies.cells(figure)
	if cells.is_empty() and not "body at rest" in failures:
		failures.append("body at rest")
	for cell: Array in cells:
		var region: int = cell[0]
		var at: Vector3 = cell[2]
		if region in ARMS:
			if cell[1] < SHOULDER - 2:
				arms[region].append(at)
				if region == SkinContract.REGION_ARM_R:
					PosedBody.bucket(right, at)
		elif region not in CAPS:
			PosedBody.bucket(trunk, at)
		if not gripping or region != SkinContract.REGION_ARM_R:
			PosedBody.bucket(around, at)
	var arm_hits := 0
	for region in ARMS:
		for at: Vector3 in arms[region]:
			arm_hits += PosedBody.near(trunk, at)
			if region == SkinContract.REGION_ARM_L:
				arm_hits += PosedBody.near(right, at)
	var near := {"arms": PosedBody.closest(arms[SkinContract.REGION_ARM_L] + arms[SkinContract.REGION_ARM_R], trunk), "weapon": INF}
	var weapon_hits := 0
	var points := bodies.weapon(figure)
	for point: Vector3 in points:
		if PosedBody.near(around, point) > 0:
			weapon_hits += 1
	if not points.is_empty():
		near.weapon = PosedBody.closest(points, around)
	return {"motion": motion, "label": "%s %s" % [motion, moment], "arms": arm_hits, "weapon": weapon_hits, "near": near}
