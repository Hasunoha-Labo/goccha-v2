extends SceneTree
## The protagonist's sleeves bend at the elbow's joint (#393): skin_contract.gd elbow_weight().
## No clip bends it deeper than the rule is made for. Up to that bend the sleeve neither folds in
## nor shrinks more than under the baked body's even blend, which bows the whole arm to avoid it.
## Picking up goes deeper the higher the middle of the thing lies, up to 141 degrees; there the
## sleeve keeps more of its volume than under the even blend, but folds in more. A blow of the hero's own
## (attack_pose.gd) does so too, and turns the upper arm as well. Measured on the
## drawn cells of each look, and on made-up sleeves of every lattice (worn_samples.gd) as well, each cut
## into six tetrahedra: one whose volume turns negative is inside out, which is how the inside of a bend folds.
##
## Limits, in cells of one sleeve and in shares of its volume:
##   FOLDED   more of it inside out than under the even blend, up to the bend it is made for;
##   DEEPER   the same beyond that bend;
##   WORN     the same two for a sleeve over the arm, which lies farther from the joint: over the width of one,
##            which is five cells, that is about a twentieth of a cell deep;
##   SHRUNK   less of its volume left than under the even blend, at any bend.
## Controls that must fail: a rule made for half as deep a bend, and a sleeve a whole cell thick over the arm.

const Beat := preload("res://actor/attack_beat.gd")
const CombatGear := preload("res://actor/combat_gear.gd")
const Figure := preload("res://actor/protagonist_figure.gd")
const PosedBody := preload("res://actor/tests/posed_body.gd")
const SkinContract := preload("res://actor/skin_contract.gd")
const WornBody := preload("res://actor/worn_body.gd")
const WornPiece := preload("res://actor/worn_piece.gd")
const WornSamples := preload("res://actor/tests/worn_samples.gd")
const DT := 1.0 / 60.0
const BLOW: Array[String] = ["windup", "strike", "recover"]
const LOOKED_AT := 24
const FOLDED := 0.05
const DEEPER := 0.15
const WORN := {"folded": 0.1, "deeper": 0.32}
const SHRUNK := 0.005
const LOOKS: Array[String] = ["", "scale_armor", "vest"]
const SLEEVES: Array[String] = ["sleeves_64", "sleeves_128"]
## A whole cell thick, which is the least there is on a lattice of 32.
const THICK: Array[String] = ["sleeves_32", "thick_sleeves_128"]
const SIDES := {"l": SkinContract.REGION_ARM_L, "r": SkinContract.REGION_ARM_R}
const EVEN := 0.0
## How far from the body a thing is taken from, and how high its middle is [m]: from lying flat to
## the highest the figure kneels for.
const REACHES: Array[float] = [0.02, 0.1, 0.16, 0.2, 0.23, 0.26, 0.3, 0.4]
const HIGHEST := 0.17
const HEIGHT_STEP := 0.01
## Above the origin of a thing without a model, where the hand takes it (pick()).
const GRAB := 0.03
## Nearer than this the body does not turn to it, so it lies on every side.
const BESIDE := 0.12
const TETRAHEDRA := [[0, 1, 3, 7], [0, 3, 2, 7], [0, 2, 6, 7], [0, 6, 4, 7], [0, 4, 5, 7], [0, 5, 1, 7]]

var bodies := PosedBody.new()
var failures: Array[String] = []
## Label and side -> [bend in degrees, {bone -> its skinning transform}], at its deepest.
var poses := {}
var _boxes := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	WornSamples.take()
	_shares()
	_bend()
	_strike()
	_sleeves()
	if not failures.is_empty():
		push_error("%d elbow failures:\n%s" % [failures.size(), "\n".join(failures.slice(0, 30))])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


## Whatever sleeve is drawn: the cuff stays with the fist and the shoulder with the upper arm, the
## share never falls on the way up, and the corner behind the joint is the forearm's.
func _shares() -> void:
	var contract: RefCounted = bodies.contract
	for bend: float in range(20, 180, 10):
		contract.deepest_bend = bend
		for y in range(-8, 9):
			var last := 0.0
			for step in 71:
				var z := 7.0 + step * 0.1
				var share: float = contract.elbow_weight(y, z)
				if share < last or (step == 0 and share > 0.0) or (z >= SkinContract.SHOULDER_Z and share < 1.0) \
						or (y > SkinContract.ELBOW.x and z <= SkinContract.ELBOW.y and share > 0.0):
					failures.append("made for %d, depth %d, height %.1f: the upper arm holds %.2f after %.2f" % [bend, y, z, share, last])
				last = share
	contract.deepest_bend = SkinContract.DEEPEST_BEND


## Every frame of every clip, and picking up, where the game bends the arm itself.
func _bend() -> void:
	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	figure.teleport(Vector3.ZERO, 0.0)
	figure.advance(DT)
	var rig: Node3D = figure.body()
	for clip: StringName in rig.anim_player.get_animation_list():
		for i in ceili(rig.action_length(clip, false) * 60.0) + 1:
			rig.seek_action(clip, i * DT, false)
			_see(clip, figure.skeleton())
	var picked := 0
	var laid := 0
	for step in roundi(HIGHEST / HEIGHT_STEP) + 1:
		var height := step * HEIGHT_STEP
		for reach in REACHES:
			for side in (8 if reach < BESIDE else 1):
				for i in 30:
					figure.advance(DT)
				var thing := Node3D.new()
				root.add_child(thing)
				laid += 1
				var towards: Vector3 = figure.body().global_basis.z.rotated(Vector3.UP, side * TAU / 8.0)
				thing.global_position = figure.global_position + towards * reach + Vector3.UP * (height - GRAB)
				if figure.pick(thing, func(_taken: bool) -> void: pass):
					picked += 1
					while figure.observe().picking:
						figure.advance(DT)
						_see("picking up at %.2f m" % height, figure.skeleton())
				thing.free()
	figure.free()
	var deepest := ""
	for key: String in poses:
		if deepest == "" or poses[key][0] > poses[deepest][0]:
			deepest = key
		if poses[key][0] > SkinContract.DEEPEST_BEND and not key.begins_with("picking"):
			failures.append("%s bends the elbow by %.1f degrees, the sleeve is made for %.1f" % [key, poses[key][0], SkinContract.DEEPEST_BEND])
	print("deepest bend: %.1f degrees, %s; %d arms, %d pickups" % [poses[deepest][0], deepest, poses.size(), picked])
	if picked != laid:
		failures.append("only %d of %d things were picked up" % [picked, laid])


## Every blow of every weapon, each after the one before it.
func _strike() -> void:
	for key: String in [""] + Array(CombatGear.weapon_keys()):
		var figure: Node3D = Figure.new()
		figure.auto_advance = false
		root.add_child(figure)
		figure.wear({"hand": key, "body": ""})
		figure.teleport(Vector3.ZERO, 0.0)
		figure.advance(DT)
		for turn in Beat.moves(figure._gear.parts, figure._gear.is_in_both_hands()).size() + 1:
			for phase in BLOW.size():
				for step in LOOKED_AT + 1:
					figure.present_combat({"phase": BLOW[phase], "heading": 0.0, "phase_start_tick": turn * 10 + phase}, float(step) / LOOKED_AT, false)
					_see("a blow of %s, %s" % ["the fist" if key == "" else key, figure._last_move], figure.skeleton())
		figure.free()
	var deepest := 0.0
	for key: String in poses:
		if key.begins_with("a blow"):
			deepest = maxf(deepest, poses[key][0])
	print("deepest bend in a blow: %.1f degrees" % deepest)


func _see(label: String, skeleton: Skeleton3D) -> void:
	for side: String in SIDES:
		var turned := {}
		for bone: String in ["arm_%s_up" % side, "arm_%s_lo" % side]:
			var index := skeleton.find_bone(bone)
			turned[bone] = skeleton.get_bone_global_pose(index) * skeleton.get_bone_global_rest(index).affine_inverse()
		var between: Basis = turned["arm_%s_up" % side].basis.inverse() * turned["arm_%s_lo" % side].basis
		var bend := rad_to_deg(Vector3.DOWN.angle_to(between * Vector3.DOWN))
		var key := "%s %s" % [label, side]
		if not poses.has(key) or bend > poses[key][0]:
			poses[key] = [bend, turned]


## Each look in the deepest bend of each arm in each motion.
func _sleeves() -> void:
	var caught := 0
	for look in LOOKS + SLEEVES + THICK:
		var limit := {"folded": FOLDED, "deeper": DEEPER} if look in LOOKS else WORN
		var too_much := 0
		var most := {"folded": -INF, "deeper": -INF, "shrunk": -INF}
		for key: String in poses:
			var side: String = key.right(1)
			var even := _sleeve(look, side, poses[key][1], EVEN)
			var ours := _sleeve(look, side, poses[key][1], SkinContract.DEEPEST_BEND)
			var folded: float = ours.folded - even.folded
			var shrunk: float = even.left - ours.left
			var deep: bool = poses[key][0] > SkinContract.DEEPEST_BEND
			most["deeper" if deep else "folded"] = maxf(most["deeper" if deep else "folded"], folded)
			most.shrunk = maxf(most.shrunk, shrunk)
			if folded > limit["deeper" if deep else "folded"] or shrunk > SHRUNK:
				too_much += 1
				if look not in THICK:
					failures.append("'%s', %s (%.0f degrees): %.2f cells more inside out and %.1f%% less volume than bent evenly" % [
					look, key, poses[key][0], folded, shrunk * 100.0])
			if look in LOOKS and _sleeve(look, side, poses[key][1], SkinContract.DEEPEST_BEND / 2.0).folded - even.folded > limit["deeper" if deep else "folded"]:
				caught += 1
		print("'%s': at most %.3f cells more inside out than bent evenly, %.3f beyond %.0f degrees; %.2f%% less volume" % [
			look, most.folded, most.deeper, SkinContract.DEEPEST_BEND, most.shrunk * 100.0])
		if look in THICK and too_much == 0:
			failures.append("control: %s runs into itself nowhere" % look)
	print("control, made for half the bend: %d sleeves caught" % caught)
	if caught == 0:
		failures.append("control: a sleeve made for half the bend was not caught")


## {folded: cells of it inside out, left: the share of its volume at rest}.
func _sleeve(look: String, side: String, turned: Dictionary, bend: float) -> Dictionary:
	bodies.contract.deepest_bend = bend
	var out := {"folded": 0.0, "left": 0.0}
	var rest := 0.0
	var found := {}
	if not _boxes.has(look):
		_boxes[look] = _sleeves_of(look)
	for box: Array in _boxes[look][side]:
		var was: Array[Vector3] = []
		var now: Array[Vector3] = []
		for k in 8:
			var lattice: Vector3 = box[0] + box[1] * Vector3(k & 1, k >> 1 & 1, k >> 2)
			if not found.has(lattice):
				var at := bodies._rest_point(lattice, SIDES[side])
				var share: float = bodies.contract.elbow_weight(lattice.y, lattice.z)
				found[lattice] = [at, (turned["arm_%s_lo" % side] * at).lerp(turned["arm_%s_up" % side] * at, share)]
			was.append(found[lattice][0])
			now.append(found[lattice][1])
		for corners: Array in TETRAHEDRA:
			rest += _volume(was, corners)
			var volume := _volume(now, corners)
			out.left += volume
			out.folded += maxf(0.0, -volume)
	out.left /= rest
	return out


## Side -> the parts of its sleeve above the fist as [corner, size] in cells of the body, none over two of them,
## where they are before the arm moves out.
func _sleeves_of(look: String) -> Dictionary:
	var worn := [] if look == "" else [[look, false]]
	var room := WornPiece.room(worn)
	var cells := WornBody.under("", worn)
	var out := {"l": [], "r": []}
	for side: String in SIDES:
		for cell: Vector3i in cells:
			if cells[cell][1] == SIDES[side] and cell.z > bodies.contract.arm_fist_z_max:
				out[side].append([Vector3(cell) + Vector3(room.x if side == "l" else -room.y, 0.0, 0.0), Vector3.ONE])
		if WornSamples.take().has(look):
			var boxes: Array = WornSamples.take()[look].boxes
			for i in range(0, boxes.size(), 7):
				if int(boxes[i + 6]) == SIDES[side]:
					out[side].append([Vector3(boxes[i], boxes[i + 1], boxes[i + 2]) / WornPiece.of(look).ratio,
						Vector3(boxes[i + 3], boxes[i + 4], boxes[i + 5]) / WornPiece.of(look).ratio])
	return out


## In cells; negative when it is inside out.
static func _volume(points: Array[Vector3], corners: Array) -> float:
	var from := points[corners[0]]
	return (points[corners[1]] - from).cross(points[corners[2]] - from).dot(points[corners[3]] - from) / (6.0 * PosedBody.VOXEL ** 3)
