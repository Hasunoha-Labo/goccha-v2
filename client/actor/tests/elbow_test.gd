extends SceneTree
## The protagonist's sleeves bend at the elbow's joint (#393): skin_contract.gd elbow_weight().
## No clip bends it deeper than the rule is made for. Up to that bend the sleeve neither folds in
## nor shrinks more than under the baked body's even blend, which bows the whole arm to avoid it.
## Picking up goes deeper the higher the middle of the thing lies, up to 141 degrees; there the
## sleeve keeps more of its volume than under the even blend, but folds in more. Measured on the
## drawn cells of each look, each cut into six tetrahedra: one whose volume turns negative is
## inside out, which is how the inside of a bend folds.
##
## Limits, in cells of one sleeve and in shares of its volume:
##   FOLDED   more of it inside out than under the even blend, up to the bend it is made for;
##   DEEPER   the same beyond that bend;
##   SHRUNK   less of its volume left than under the even blend, at any bend.
## Control that must fail: a rule made for half as deep a bend.

const Figure := preload("res://actor/protagonist_figure.gd")
const PosedBody := preload("res://actor/tests/posed_body.gd")
const SkinContract := preload("res://actor/skin_contract.gd")
const WornBody := preload("res://actor/worn_body.gd")
const DT := 1.0 / 60.0
const FOLDED := 0.05
const DEEPER := 0.15
const SHRUNK := 0.005
const LOOKS: Array[String] = ["", "scale_armor", "vest"]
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


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_shares()
	_bend()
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
	for look in LOOKS:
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
			if folded > (DEEPER if deep else FOLDED) or shrunk > SHRUNK:
				failures.append("'%s', %s (%.0f degrees): %.2f cells more inside out and %.1f%% less volume than bent evenly" % [
					look, key, poses[key][0], folded, shrunk * 100.0])
			if _sleeve(look, side, poses[key][1], SkinContract.DEEPEST_BEND / 2.0).folded - even.folded > (DEEPER if deep else FOLDED):
				caught += 1
		print("'%s': at most %.3f cells more inside out than bent evenly, %.3f beyond %.0f degrees; %.2f%% less volume" % [
			look, most.folded, most.deeper, SkinContract.DEEPEST_BEND, most.shrunk * 100.0])
	print("control, made for half the bend: %d sleeves caught" % caught)
	if caught == 0:
		failures.append("control: a sleeve made for half the bend was not caught")


## {folded: cells of it inside out, left: the share of its volume at rest}.
func _sleeve(look: String, side: String, turned: Dictionary, bend: float) -> Dictionary:
	bodies.contract.deepest_bend = bend
	var cells := WornBody.cells(look)
	var room := WornBody.room(look)
	# The bones move out with the sleeve.
	var aside := Vector3(-room.x if side == "l" else room.y, 0.0, 0.0) * PosedBody.VOXEL
	var out := {"folded": 0.0, "left": 0.0}
	var rest := 0.0
	var found := {}
	for cell: Vector3i in cells:
		if cells[cell][1] != SIDES[side] or cell.z <= bodies.contract.arm_fist_z_max:
			continue
		var was: Array[Vector3] = []
		var now: Array[Vector3] = []
		for k in 8:
			var lattice := Vector3(cell + Vector3i(k & 1, k >> 1 & 1, k >> 2))
			if not found.has(lattice):
				var at := bodies._rest_point(lattice, SIDES[side]) - aside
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


## In cells; negative when it is inside out.
static func _volume(points: Array[Vector3], corners: Array) -> float:
	var from := points[corners[0]]
	return (points[corners[1]] - from).cross(points[corners[2]] - from).dot(points[corners[3]] - from) / (6.0 * PosedBody.VOXEL ** 3)
