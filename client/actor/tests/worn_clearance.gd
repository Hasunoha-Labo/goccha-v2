extends SceneTree
## Armour adds no interference to the protagonist's motion (#140, #144). The drawn cells are
## posed by CPU skinning, as the GPU draws them, through standing, walking, running, keeping low,
## the attack with every weapon, the throw, a hurt recoil and the collapse.
##
## Threshold, declared before measuring: two parts interpenetrate where a posed cell centre (or
## a point of the weapon's surface, sampled at half a voxel) comes closer than OVERLAP to
## another part's cell centre. Counted are
##   arms: free arm cells (below the shoulder rows v1's wardrobe keeps as a bridge,
##         z < SHOULDER - 2) against the head and hair, body, outfit, armour and cape (not the
##         shoulder caps, which ride the upper arm), and the left arm against the right;
##   weapon: the weapon's surface against everything but the arms that grip it.
## v1 certified its clips on the bare body, so each armoured sample may not exceed the bare
## body's count in the same sample. A weapon in both hands is the exception: v1's clips bring both
## arms across the chest, which armour makes wider and deeper, and neither hands further forward
## nor elbows further out took anything off it. There CROSSED more are let through. What the bare body itself overlaps is no pass: it is printed
## as BASELINE CLIPPING for someone to look at. Controls that must fail: the arm bones left
## where the bare arms were (the fit undone) and a weapon put through the chest.
##
## The weapon is in the hand, the only place an observation puts it. A test goes through those that one
## hand holds or those that both do.

const Beat := preload("res://actor/attack_beat.gd")
const CombatGear := preload("res://actor/combat_gear.gd")
const Figure := preload("res://actor/protagonist_figure.gd")
const PosedBody := preload("res://actor/tests/posed_body.gd")
const SkinContract := preload("res://actor/skin_contract.gd")
const DT := 1.0 / 60.0
## v1 wardrobe: rows from SHOULDER - 2 up join the arm to the trunk (tools/art/wear.py).
const SHOULDER := 12
const ARMS: Array[int] = [SkinContract.REGION_ARM_L, SkinContract.REGION_ARM_R]
const CAPS: Array[int] = [SkinContract.REGION_CAP_L, SkinContract.REGION_CAP_R]
const KINDS: Array[String] = ["arms", "weapon"]
## Frames of movement sampled, and how many frames apart.
const PACES := [["walk", 0.6, 150], ["run", 3.0, 90]]
const LOW_PACES := [["low stand", 0.0, 60], ["low walk", 0.48, 150]]
const EVERY := 10
## Moments sampled through each combat phase; the swing itself is the last quarter of a windup.
const PHASE_STEPS := 16
const BLOW: Array[String] = ["windup", "strike", "recover"]
## The most that was measured: overlaps of 60 arm cells, and of 150 to 480 points of a weapon.
const CROSSED := {"arms": 14, "weapon": 11}

var bodies := PosedBody.new()
var samples := 0
var compared := 0
var _crossed := {}
var failures: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for control in _controls():
		control.call()
	for weapon: String in CombatGear.weapon_keys():
		var figure := _figure({"hand": weapon, "body": ""})
		var both: bool = figure._gear.is_in_both_hands()
		figure.free()
		if both == _both():
			_compare_with_bare(weapon)
	print("over the bare body at most: %s" % _crossed)
	print("clearance samples: %d, armoured comparisons: %d" % [samples, compared])
	if compared == 0:
		failures.append("no armoured sample was compared")
	if not failures.is_empty():
		push_error("%d clearance failures:\n%s" % [failures.size(), "\n".join(failures)])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _both() -> bool:
	return false


## The bare body first, which the others are measured by.
func _looks() -> Array[String]:
	return ["", "scale_armor", "vest"]


## How many more overlaps than the bare body's a look is let have.
func _more(_look: String, _kind: String) -> int:
	return 0


func _controls() -> Array[Callable]:
	return []


## Samples every motion the same way for each look; an armoured count may not exceed the bare
## one. Prints each motion's worst count per look, so nothing hides behind the comparison.
func _compare_with_bare(gear: String) -> void:
	var counts := {}
	for look in _looks():
		counts[look] = _scenario(look, gear)
	var worst := {}
	var closest := {}
	var crossed: bool = counts[""][0].both
	for look in _looks():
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
				var over: int = worn[kind] - bare[kind]
				if crossed or _more(look, kind) > 0:
					_crossed["%s, %s" % [look, kind]] = maxi(_crossed.get("%s, %s" % [look, kind], 0), over)
				if over > maxi(CROSSED[kind] if crossed else 0, _more(look, kind)):
					failures.append("%s, %s at %s: %d %s overlaps, bare %d" % [gear, look, worn.label, worn[kind], kind, bare[kind]])
			if look != "":
				compared += 1
	var reach := PosedBody.REACH / PosedBody.VOXEL
	for key: String in worst:
		var flag := "  BASELINE CLIPPING" if worst[key][""] > 0 else ""
		var line := PackedStringArray()
		for look in _looks():
			var gap: float = closest[key + look]
			line.append("%s %d (closest %s)" % [look if look != "" else "bare", worst[key][look], "%.2f" % gap if gap < reach else "over %.1f" % reach])
		print("%s: %s%s" % [key, ", ".join(line), flag])


## The armoured body with its arm bones back where the bare arms were must show interference.
func _unfitted_arms_are_caught() -> void:
	var look := _looks()[1]
	var figure := _figure({"hand": "", "body": look})
	var rig: Node3D = figure.body()
	var fitted := _count(figure, "stand", "fitted")
	rig._move_arms(-rig.arm_room)
	var unfitted := _count(figure, "stand", "unfitted")
	figure.free()
	print("control, arms: fitted %d, unfitted %d" % [fitted.arms, unfitted.arms])
	if unfitted.arms <= fitted.arms + _more(look, "arms"):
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
	# Every blow, each after the one before it, and the first again after the last.
	for turn in Beat.moves(figure._gear.parts, figure._gear.is_in_both_hands()).size() + 1:
		for phase in BLOW.size():
			for step in PHASE_STEPS + 1:
				var progress := float(step) / PHASE_STEPS
				figure.present_combat({"observed_id": 0, "heading": 0.0, "phase": BLOW[phase], "phase_start_tick": turn * 10 + phase}, progress, turn + phase + step == 0)
				out.append(_count(figure, "%s %s" % [figure._last_move, BLOW[phase]], "%.2f" % progress))
	for phase: String in ["hurt", "fallen"]:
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
	_dress(figure, look)
	figure.advance(DT)
	if figure.worn().hand != look.hand:
		failures.append("%s shows %s" % [look, figure.worn()])
	return figure


func _dress(figure: Node3D, look: Dictionary) -> void:
	figure.wear(look)


## The overlaps in the figure's current pose.
func _count(figure: Node3D, motion: String, moment: String) -> Dictionary:
	samples += 1
	var arms := {SkinContract.REGION_ARM_L: [], SkinContract.REGION_ARM_R: []}
	var trunk := []
	var around := []
	var gripping: Array[int] = []
	if figure.weapon() != null:
		gripping.append(SkinContract.REGION_ARM_R)
	if figure._gear.is_in_both_hands():
		gripping.append(SkinContract.REGION_ARM_L)
	var cells := bodies.cells(figure)
	if cells.is_empty() and not "body at rest" in failures:
		failures.append("body at rest")
	for cell: Array in cells:
		var region: int = cell[0]
		var at: Vector3 = cell[2]
		if region in ARMS:
			if cell[1] < SHOULDER - 2:
				arms[region].append(at)
		elif region not in CAPS:
			trunk.append(at)
		if not region in gripping:
			around.append(at)
	var left: Array = arms[SkinContract.REGION_ARM_L]
	var right: Array = arms[SkinContract.REGION_ARM_R]
	var by_trunk := PosedBody.approach(left + right, trunk)
	var by_weapon := PosedBody.approach(bodies.weapon(figure), around)
	return {"motion": motion, "label": "%s %s" % [motion, moment], "arms": by_trunk.pairs + PosedBody.approach(left, right).pairs,
		"weapon": by_weapon.points, "near": {"arms": by_trunk.closest, "weapon": by_weapon.closest}, "both": gripping.size() == 2}
