extends SceneTree
## The rule by which tails and ears sway (parts_sway.gd), over generated pieces and courses of motion
## and not over the parts of the list: any length, weight, root and bend, on a body that runs, stops
## and turns at random. Asked of each:
##   late:   when the body sets off, the piece first stays behind;
##   soft:   it leaves its place slowly, whatever the body does in one frame;
##   within: it never turns further than its shape allows, nor to anything that is no number;
##   rest:   once the body stands, it comes to where it was drawn and stays;
##   frames: the same course of time gives the same picture in 24, 30, 60 or uneven frames;
##   rhythm: a body moving in an exact beat does not make it repeat itself.
## Then of a figure of the game: a pause and slowed time hold it, a teleport does not whip it, no joint
## comes apart, what stands still at the root stays there, and nothing is done for who wears nothing.

const PartsSway := preload("res://actor/parts_sway.gd")
const PartsHang := preload("res://actor/parts_hang.gd")
const CharacterParts := preload("res://actor/character_parts.gd")
const WornBody := preload("res://actor/worn_body.gd")
const Figure := preload("res://actor/protagonist_figure.gd")
const CASES := 160
const FINE := 480.0
const RATES := [24.0, 30.0, 60.0, 0.0]
## Seconds the generated body moves before it stands.
const MOVES := 2.0
## Radians: what two frame rates may differ by, and what counts as at rest.
const SAME := 0.12
const STILL := 0.01
## The share of its largest turn a piece may have made a sixtieth of a second after the start.
const FIRST := 0.2
## A turn too small to be seen as a jerk.
const JERK := 0.1

var failures: Array[String] = []
var _dice := RandomNumberGenerator.new()


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_dice.seed = 229
	var most := {"frames": 0.0, "first": 0.0, "leap": 0.0, "rest": 0.0, "turn": 0.0}
	for i in CASES:
		_one(i, most)
	print("sway: %d generated pieces; frame rates differ by at most %.3f rad, %.0f%% of the largest turn after a sixtieth of a second (%.3f rad at most), %.4f rad left at rest, largest turn %.2f" % [CASES, most.frames, most.first * 100.0, most.leap, most.rest, most.turn])
	_nature()
	_rhythm()
	_figure_holds()
	if not failures.is_empty():
		push_error("%d sway failures:\n%s" % [failures.size(), "\n".join(failures.slice(0, 20))])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _piece() -> PartsSway.Chain:
	var chain := PartsSway.Chain.new()
	var count := _dice.randi_range(1, PartsHang.JOINTS)
	var length := exp(_dice.randf_range(log(0.06), log(0.9)))
	var way := Vector3(_dice.randf_range(-1, 1), _dice.randf_range(-1, 1), _dice.randf_range(-1, 0.2)).normalized()
	var at := Vector3(0.0, 0.3, -0.1)
	chain.joints.append(at)
	for k in count:
		at += way * length / count
		chain.joints.append(at)
		way = (way + Vector3(_dice.randf_range(-1, 1), _dice.randf_range(-1, 1), _dice.randf_range(-1, 1)) * 0.6).normalized()
	chain.length = length
	var cells := exp(_dice.randf_range(log(12.0), log(600.0)))
	PartsSway.set_nature(chain, cells, cells * _dice.randf_range(0.8, 4.5), _dice.randf_range(1.0, 20.0))
	return chain


## A body's course: [until, metres a second, turns a second], and how long each change takes.
func _course() -> Array:
	var out := []
	var at := 0.1
	while at < MOVES:
		var until := minf(at + _dice.randf_range(0.2, 0.9), MOVES)
		out.append([at, until, _dice.randf_range(0.0, 3.2), _dice.randf_range(-2.0, 2.0)])
		at = until
	return out


## Where the body stands at every FINE-th of a second: it speeds up and turns within a tenth.
func _walk(course: Array, seconds: float) -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	var place := Vector3.ZERO
	var heading := 0.0
	var pace := 0.0
	var turning := 0.0
	for i in ceili(seconds * FINE) + 1:
		var now := i / FINE
		var wanted := [0.0, 0.0]
		for act: Array in course:
			if now >= act[0] and now < act[1]:
				wanted = [act[2], act[3]]
		pace += (wanted[0] - pace) * (1.0 - exp(-1.0 / FINE / 0.05))
		turning += (wanted[1] - turning) * (1.0 - exp(-1.0 / FINE / 0.05))
		heading += turning * TAU / FINE
		place += Vector3.BACK.rotated(Vector3.UP, heading) * pace / FINE
		var bob := absf(sin(now * 9.0)) * 0.02 * pace / 3.0
		out.append(Transform3D(Basis(Vector3.UP, heading), place + Vector3.UP * bob))
	return out


static func _again(chain: PartsSway.Chain) -> void:
	chain.known = false


## The turns of the piece at every quarter of a second of the course, stepped at `rate` (0: uneven).
func _played(chain: PartsSway.Chain, walk: Array[Transform3D], rate: float) -> Array[PackedVector3Array]:
	var out: Array[PackedVector3Array] = []
	_again(chain)
	var last := 0
	PartsSway.follow(chain, walk[0], 1.0 / FINE, 0.0)
	var stop := int(FINE / 4.0)
	while last < walk.size() - 1:
		var step := int(FINE / rate) if rate > 0.0 else _dice.randi_range(4, 24)
		# Every rate meets the quarters, where the pictures are compared.
		var next := mini(mini(last + step, (last / stop + 1) * stop), walk.size() - 1)
		PartsSway.follow(chain, walk[next], (next - last) / FINE, next / FINE)
		last = next
		if last % stop == 0:
			out.append(PartsSway.turns(chain, walk[last]))
	return out


func _one(i: int, most: Dictionary) -> void:
	var chain := _piece()
	var named := "piece %d (%.2f m, %d joints, spring %.0f)" % [i, chain.length, chain.lag.size(), chain.spring]
	var rest := 12.0 / (chain.own + chain.air) + 0.3
	var walk := _walk(_course(), MOVES + rest)
	var fine := _played(chain, walk, FINE)
	for turn: Vector3 in fine[-1]:
		most.rest = maxf(most.rest, turn.length())
		if turn.length() > STILL:
			failures.append("%s: %.3f rad from its place %.1f s after the body stood" % [named, turn.length(), rest])
	var largest := 0.0
	for row in fine:
		for turn in row:
			largest = maxf(largest, turn.length())
			if not turn.is_finite() or turn.length() > chain.bend + 1e-4:
				failures.append("%s: turns %s, at most %.2f" % [named, turn, chain.bend])
	most.turn = maxf(most.turn, largest)
	for rate: float in RATES:
		var other := _played(chain, walk, rate)
		for at in fine.size():
			for k in chain.lag.size():
				var apart := fine[at][k].distance_to(other[at][k])
				most.frames = maxf(most.frames, apart)
				if apart > SAME:
					failures.append("%s: %.3f rad apart at %.0f frames a second, %.2f s" % [named, apart, rate, (at + 1) / 4.0])
	_start(chain, named, most)


## The body jumps to a run within one frame, as hard a start as there is.
func _start(chain: PartsSway.Chain, named: String, most: Dictionary) -> void:
	_again(chain)
	PartsSway.follow(chain, Transform3D.IDENTITY, 1.0 / 60.0, 0.0)
	var tip := chain.lag.size() - 1
	var along := (chain.joints[tip + 1] - chain.joints[tip]).normalized()
	var first := 0.0
	var largest := 0.0
	for i in 60:
		PartsSway.follow(chain, Transform3D(Basis.IDENTITY, Vector3.BACK * 3.0 * (i + 1) / 60.0), 1.0 / 60.0, i / 60.0)
		var turn := PartsSway.turns(chain, Transform3D.IDENTITY)[tip]
		largest = maxf(largest, turn.length())
		if i == 0:
			first = turn.length()
			if turn.cross(along).z > 1e-6:
				failures.append("%s: leads the body it hangs from" % named)
	if largest > 0.05:
		most.first = maxf(most.first, first / largest)
		most.leap = maxf(most.leap, first)
		if first / largest > FIRST and first > JERK:
			failures.append("%s: %.2f of %.2f rad in the first frame" % [named, first, largest])


## Longer is slower, a wider root and less weight on it are quicker, more surface is held by the air.
func _nature() -> void:
	for i in CASES:
		var given := [_dice.randf_range(0.06, 0.8), _dice.randf_range(15.0, 500.0), _dice.randf_range(1.0, 4.0), _dice.randf_range(1.0, 16.0)]
		var base := _natured(given)
		for change: Array in [[0, "spring", -1.0], [1, "spring", -1.0], [3, "spring", 1.0], [2, "air", 1.0], [0, "bend", 1.0], [3, "bend", -1.0]]:
			var more := given.duplicate()
			more[change[0]] *= 1.3
			if (float(_natured(more).get(change[1])) - float(base.get(change[1]))) * change[2] <= 0.0:
				failures.append("%s of %s does not go the right way with quantity %d" % [change[1], given, change[0]])


static func _natured(given: Array) -> PartsSway.Chain:
	var chain := PartsSway.Chain.new()
	chain.joints = PackedVector3Array([Vector3.ZERO, Vector3.UP * float(given[0])])
	chain.length = given[0]
	PartsSway.set_nature(chain, given[1], given[1] * given[2], given[3])
	return chain


## On a body that bobs and sways in one exact beat, no two beats look the same; and when it stops, it is still.
func _rhythm() -> void:
	var alike := 0
	for i in 12:
		var chain := _piece()
		_again(chain)
		var beats: Array[PackedVector3Array] = []
		for frame in 60 * 8:
			var now := (frame + 1) / 60.0
			var place := Vector3(sin(now * TAU * 2.0) * 0.02, absf(sin(now * TAU * 2.0)) * 0.03, now * 2.4)
			PartsSway.follow(chain, Transform3D(Basis.IDENTITY, place), 1.0 / 60.0, now)
			if frame >= 120 and frame % 30 == 0:
				beats.append(PartsSway.turns(chain, Transform3D.IDENTITY))
		var most := 0.0
		var apart := 0.0
		for at in range(1, beats.size()):
			most = maxf(most, beats[at][-1].length())
			apart = maxf(apart, beats[at][-1].distance_to(beats[at - 1][-1]))
		if apart < most * 0.05:
			alike += 1
	if alike > 0:
		failures.append("%d of 12 pieces repeat themselves on an even beat" % alike)


func _binds(figure: Node3D) -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	var skin: Skin = figure.body_mesh().skin
	for bind in skin.get_bind_count():
		out.append(skin.get_bind_pose(bind))
	return out


func _worn(ids: Array) -> Node3D:
	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	figure.teleport(Vector3.ZERO, 0.0)
	figure.body().show_character(CharacterParts.look([CharacterParts.catalog().body] + ids))
	return figure


func _ran(figure: Node3D, frames: int, pace := 3.0) -> void:
	for i in frames:
		figure.place(figure.position + Vector3.BACK * pace / 60.0, 0.0)
		figure.advance(1.0 / 60.0)
		figure.body().sway._process(1.0 / 60.0)


func _figure_holds() -> void:
	var tail := ""
	var ears := ""
	for id: String in CharacterParts.rows():
		var hang: Dictionary = CharacterParts.part(id).get("hang", {})
		if not hang.is_empty() and hang.pieces[0].joints.size() > 3 and CharacterParts.rows()[id].slot == "tail":
			tail = id
		elif hang.get("pieces", []).size() == 2:
			ears = id
	var figure := _worn([tail, ears])
	var sway: Node = figure.body().sway
	var drawn := _binds(figure)
	_ran(figure, 2, 0.0)
	_ran(figure, 20)
	var running := _binds(figure)
	if running == drawn:
		failures.append("a running figure's tail and ears do not move")
	for chain: PartsSway.Chain in sway._chains:
		var before := Transform3D.IDENTITY
		for k in chain.lag.size():
			var pose: Transform3D = chain.baked.affine_inverse() * running[chain.bind + k]
			var gap := (pose * chain.joints[k]).distance_to(before * chain.joints[k])
			var size := pose.basis.get_scale().distance_to(Vector3.ONE)
			if gap > 1e-4 or size > 1e-3:
				failures.append("joint %d of a chain comes apart by %.4f, scaled by %.4f" % [k, gap, size])
			before = pose
	figure.paused = true
	_ran(figure, 30, 0.0)
	if _binds(figure) != running:
		failures.append("tail and ears move while the world is paused")
	figure.paused = false
	var clock: float = sway.clock
	figure.time_scale = 0.5
	sway._process(0.1)
	if not is_equal_approx(sway.clock - clock, 0.05):
		failures.append("slowed time moves them by %.3f s of 0.050" % (sway.clock - clock))
	figure.time_scale = 1.0
	figure.teleport(Vector3(40, 0, -20), 1.0)
	figure.advance(1.0 / 60.0)
	sway._process(1.0 / 60.0)
	for chain: PartsSway.Chain in sway._chains:
		for turn in PartsSway.turns(chain, Transform3D.IDENTITY):
			if turn != Vector3.ZERO:
				failures.append("a figure put elsewhere arrives with its tail turned by %s" % turn)
	figure.free()
	var plain := _worn([])
	if plain.body().sway.is_processing() or plain.body_mesh().skin.get_bind_count() != plain.body()._baked.skin.get_bind_count():
		failures.append("a figure without tail or ears is given joints for them")
	plain.free()
