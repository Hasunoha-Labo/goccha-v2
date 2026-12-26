extends SceneTree
## The real first opponent strikes the protagonist from the front, the rear and both sides, with
## and without gear: the hero meets the blow standing, only its cloak pressed away from the
## striker, then leans away from the body that struck it and no nearer to it than it stands, the same in slow time, holds still while paused, and
## stands, with no side guessed, when the journey is saved and loaded in the middle of it.
## Orders go through the port, pause, save and load through keys, the record to a temporary
## file. With --capture the frames round each blow go to /out/<case>/ at the game's own camera:
## tools/offscreen/run.sh <out> res://explore/tests/struck_test.gd

const Driver := preload("res://explore/tests/driver.gd")
const Cases := preload("res://explore/tests/case_runner.gd")
const RecoilTrack := preload("res://actor/tests/recoil_track.gd")
const PosedBody := preload("res://actor/tests/posed_body.gd")
const SkinContract := preload("res://actor/skin_contract.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const DT := 1.0 / 60.0
const UNIT := float(GocchaExplore.UNITS_PER_TILE)
## The bones the blow may move as it lands: the cloak gives way at once.
const CLOAK := ["cape_0", "cape_1"]
## What the hero does in the warning, as [first tick, last, degrees off straight away from the
## opponent]; they stand otherwise, and have turned round by the time it lands. "turned" and "runs"
## are the two programs of the creature's contact_edges.gd (e534ee7) that drew the old pose's head
## 0.158 m into the horn.
const FACES := [[1, 5, 180]]
const TURNED := [[1, 5, 180], [16, 17, 0]]
const RUNS := [[1, 8, 180], [18, 19, 0], [43, 48, 0]]
## Sent away with the blow already coming down: it lands on one who still turns its back.
const TURNING := [[1, 5, 180], [36, 37, 0]]
const SIDE_A := [[1, 5, 180], [16, 16, 90], [17, 17, -90]]
const SIDE_B := [[1, 5, 180], [16, 16, -90], [17, 17, 90]]
const CASES := {
	"front_bare": ["", "", FACES],
	"front_scale": ["scale_armor", "sword", FACES],
	"turned_bare": ["", "", TURNED],
	"turned_scale": ["scale_armor", "sword", TURNED],
	"turned_vest": ["vest", "spear", TURNED],
	"runs_bare": ["", "", RUNS],
	"runs_scale": ["scale_armor", "sword", RUNS],
	"runs_vest": ["vest", "spear", RUNS],
	"side_a_scale": ["scale_armor", "sword", SIDE_A],
	"side_b_vest": ["vest", "spear", SIDE_B],
}
## The least a clean blow leans the head off the chest [m].
const LEAN := 0.05
## How far the head of one that only stands moves off its chest meanwhile [m].
const STIRS := 0.005
## Further toward the striker than standing, the sway may bring nothing but this [m].
const TOWARD := 1.0 / 32.0
## Feet are left out, as the creature's own measure does [m].
const ABOVE := 0.2
const CAPTURED := 6

var drive: Driver
var view: Node3D
var _dir: DirAccess
var _label := ""
var _shots := 0
var _foe := 0
var bodies := PosedBody.new()


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_dir = DirAccess.create_temp("struck")
	var cases := _cases()
	# Keep the original offscreen entry point for a capture of every blow.
	if OS.get_cmdline_user_args().has("--capture"):
		cases = _blows([FACES, TURNED, RUNS, SIDE_A, SIDE_B]) + [_slow, _paused_then_loaded]
	await Cases.run(self, cases, _close, func(count: int) -> String:
		print("GOCCHA_STRUCK_TEST_OK")
		return "struck from each side: %d cases" % count)


## Each blow opens a fresh scene. Spread those starts across three headless runs.
func _cases() -> Array:
	return _blows([FACES, TURNED]) + [_struck_while_turning]


func _blows(plans: Array) -> Array:
	var cases := []
	for label: String in CASES:
		if CASES[label][2] in plans:
			cases.append(_struck.bind(label))
	return cases


func _close() -> void:
	if current_scene != null:
		await current_scene.close()
		current_scene.free()


func _open(label: String) -> void:
	# Leaving the tree silences each scene. Only the last waits for playback release.
	if current_scene != null:
		current_scene.free()
	_label = label
	_shots = 0
	view = load(Driver.SCENE).instantiate()
	view.get_node("JourneySave").path = _dir.get_current_dir().path_join(label)
	root.add_child(view)
	current_scene = view
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)


func _struck(label: String) -> String:
	_open(label)
	var failure := await _take_blow(CASES[label])
	if failure != "":
		return "%s: %s" % [label, failure]
	var away := _away()
	var scale := _softened()
	var facing: Vector3 = view.player.body().global_basis.z
	var turned := rad_to_deg(facing.angle_to(-away))
	var drawn := _bones()
	var pressed := _reach(-away, true)
	view.player.struck = null
	view.player.present_combat(_row(0), 1.0, true)
	var still := _bones()
	var skeleton: Skeleton3D = view.player.skeleton()
	if not range(still.size()).all(func(i: int) -> bool: return skeleton.get_bone_name(i) in CLOAK or still[i].is_equal_approx(drawn[i])):
		return "%s: the blow does not land on the standing hero" % label
	var hung := _reach(-away, true)
	# Upright, as it stands once what its steps in the warning left of a lean is gone as well.
	view.player.lean = Vector3.ZERO
	view.player.present_combat(_row(0), 1.0, true)
	var stands := {"lean": _lean(), "body": _reach(-away), "cloak": _reach(-away, true)}
	# Pressed along the blow, the cloak swings about its collar: from behind, its hem draws back.
	if pressed - hung > TOWARD or (CASES[label][2] in [TURNED, RUNS] and pressed >= hung):
		return "%s: the cloak meets the blow %.3f m nearer the striker than standing" % [label, pressed - hung]
	view.player.body().pose.rotate_model_space({
		"chest": Quaternion(Vector3.RIGHT, -0.62 * scale), "head": Quaternion(Vector3.RIGHT, -0.26 * scale)}, PackedStringArray())
	view.player.body().sync_attachments()
	var old: float = _reach(-away) - stands.body
	await _shot("old_pose")
	var seen := await _sway(stands, away)
	print("%s: %.0f Pos apart, turned %.0f deg from the striker, hurt x%.2f; by frame, leans %s m, body toward the striker %s m, cloak %s m, pressed %.3f m as it lands; the first pose %.3f m" % [
		label, _apart() * UNIT, turned, scale, _metres(seen.lean), _metres(seen.body), _metres(seen.cloak), pressed - hung, old])
	var problem := RecoilTrack.problem(seen.lean, away, LEAN * scale, STIRS)
	if problem != "":
		return "%s: %s" % [label, problem]
	if seen.body.max() > TOWARD:
		return "%s: reaches %.3f m further toward the striker than standing" % [label, seen.body.max()]
	# The pose before this one, thrown back whichever way the blow came, must fail that.
	if CASES[label][2] in [TURNED, RUNS] and (turned < 150.0 or old <= TOWARD):
		return "%s: control: turned %.0f deg, the old pose reaches %.3f m" % [label, turned, old]
	for i in 6:
		await _step()
	if _row(0).phase != "idle" or _lean().length() > 0.02:
		return "%s: still leans %s, %s" % [label, _lean(), _row(0).phase]
	return ""


## Every frame of the sway from the one that shows the blow land: the lean off standing, and,
## while the world has it hurt, how much further toward the striker than standing the body and the
## cloak reach.
func _sway(stands: Dictionary, away: Vector3, frames := 60) -> Dictionary:
	var seen := {"lean": [Vector3.ZERO], "body": [0.0], "cloak": [0.0]}
	for i in frames:
		await _step()
		if not view.combat._struck.has(0):
			break
		seen.lean.append(_lean() - stands.lean)
		if _row(0).phase != "hurt":
			continue
		seen.body.append(_reach(-away) - stands.body)
		seen.cloak.append(_reach(-away, true) - stands.cloak)
	return seen


static func _metres(values: Array) -> String:
	return " ".join(values.map(func(value: Variant) -> String: return "%.3f" % (value.length() if value is Vector3 else value)))


## Struck in the middle of its turn, the body still comes no nearer to the striker than one that
## stands as far round as it is on that frame.
func _struck_while_turning() -> String:
	_open("turning")
	var failure := await _take_blow(["scale_armor", "sword", TURNING])
	if failure != "":
		return failure
	var away := _away()
	var turned := []
	var reached := []
	var yaw: float = view.player.body().global_rotation.y
	view.player.body().pose.rotate_model_space({
		"chest": Quaternion(Vector3.RIGHT, -0.62 * _softened()), "head": Quaternion(Vector3.RIGHT, -0.26 * _softened())}, PackedStringArray())
	view.player.body().sync_attachments()
	var old := _reach(-away)
	view.player.present_combat(_row(0), 1.0, true)
	while view.combat._struck.has(0):
		turned.append(view.player.body().global_rotation.y)
		reached.append(_reach(-away))
		await _step()
	view.player.lean = Vector3.ZERO
	view.player.present_combat(_row(0), 1.0, true)
	var stands: float = view.player.body().global_rotation.y
	var nearer := []
	for i in turned.size():
		nearer.append(reached[i] - _reach((-away).rotated(Vector3.UP, stands - turned[i])))
	old -= _reach((-away).rotated(Vector3.UP, stands - yaw))
	var left := rad_to_deg(absf(angle_difference(yaw, stands)))
	print("struck while turning, %.0f deg still to go: by frame, body toward the striker %s m; the first pose %.3f m" % [left, _metres(nearer), old])
	if left < 30.0 or old <= TOWARD:
		return "control: %.0f deg still to go, the old pose reaches %.3f m" % [left, old]
	if nearer.max() > TOWARD:
		return "struck while turning, it reaches %.3f m further toward the striker than standing" % nearer.max()
	return ""


## The same blow at a quarter of the speed leans the hero the same way and as far, on four
## times the frames.
func _slow() -> String:
	var seen := {}
	for rate: int in [1, 4]:
		_open("slow_%d" % rate)
		var failure := await _take_blow(CASES.turned_scale)
		if failure == "" and rate > 1:
			failure = view.port._world.set_time_scale(1, rate)
		if failure != "":
			return failure
		var away := _away()
		var least := LEAN * _softened()
		seen[rate] = await _sway({"lean": _lean(), "body": _reach(-away), "cloak": _reach(-away, true)}, away, 240)
		var problem := RecoilTrack.problem(seen[rate].lean, away, least, STIRS)
		if problem != "":
			return "at 1/%d speed: %s" % [rate, problem]
	var most: Array = [1, 4].map(func(rate: int) -> float:
		return seen[rate].lean.map(func(lean: Vector3) -> float: return lean.length()).max())
	print("slow time: %d frames leaning to %.3f m, %d at speed to %.3f m" % [seen[4].lean.size(), most[1], seen[1].lean.size(), most[0]])
	if absf(most[0] - most[1]) > most[0] * 0.1 or seen[4].lean.size() < seen[1].lean.size() * 3:
		return "slow time changes the sway: %s" % [most]
	return ""


func _paused_then_loaded() -> String:
	_open("paused_then_loaded")
	var failure := await _take_blow(CASES.turned_scale)
	if failure != "":
		return failure
	for i in 4:
		await _step()
	var before := _bones()
	var lean := _lean()
	drive.tap(KEY_SPACE)
	for i in 4:
		await _step()
	if _row(0).phase != "hurt" or lean.length() < 0.02 or _bones() != before:
		return "the pause moved the struck body: %s, lean %s then %s" % [_row(0).phase, lean, _lean()]
	var old := current_scene
	drive.tap(KEY_F5)
	drive.tap(KEY_F9)
	drive.tap(KEY_F9)
	await scene_changed
	view = current_scene
	if view == old:
		return "nothing was loaded"
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	await _step()
	if not _posed_in_renderer():
		return "the first frame after the load draws no body"
	await _step()
	await _step()
	if _row(0).phase != "hurt" and _row(0).phase != "idle" or view.player.observe().clip != "Idle_Ready" or _lean().length() > 0.02:
		return "loaded in the middle of a sway, %s leans %s" % [_row(0).phase, _lean()]
	print("loaded in phase %s, lean %.3f m" % [_row(0).phase, _lean().length()])
	if view.player.worn() != {"hand": "sword", "body": "scale_armor"}:
		return "loaded wearing %s" % view.player.worn()
	if view.port.paused:
		drive.tap(KEY_SPACE)
	for i in 14:
		await _step()
	return "" if _row(0).phase == "idle" and _lean().length() <= 0.02 else "did not settle after the load"


## Dresses, walks at the opponent until it raises its blow, then moves as the case asks, a
## tick a frame, and stops on the frame that first shows it struck.
func _take_blow(plan: Array) -> String:
	for key: String in [plan[0], plan[1]]:
		var failure := _equip(key) if key != "" else ""
		if failure != "":
			return failure
	var port: RefCounted = view.port
	for row: Dictionary in port.objects.combatants:
		if row.observed_id != 0 and Bodies.has(row.kind):
			_foe = row.observed_id
			break
	var tick: float = 1.0 / port.ticks_per_second()
	for i in 3000:
		# A gatepost hides it for a moment on the way to it.
		if _row(_foe).is_empty():
			drive.frame(tick)
			continue
		if _row(_foe).phase == "windup":
			break
		port.set_move(-_out())
		drive.frame(tick)
	var raised := _row(_foe)
	if raised.get("phase") != "windup" or raised.phase_start_tick != port.snapshot.tick:
		return "no blow was raised"
	var hp: int = _row(0).hp
	var out := _out()
	var span: int = raised.phase_end_tick - raised.phase_start_tick
	for n in range(1, span + 1):
		var way := Vector2.ZERO
		for move: Array in plan[2]:
			if n >= move[0] and n <= move[1]:
				way = out.rotated(deg_to_rad(move[2]))
		port.set_move(way)
		await _step(tick, n > span - CAPTURED)
	port.set_move(Vector2.ZERO)
	if _row(0).phase != "hurt" or _row(0).hp >= hp or not "hit" in _cues(_foe):
		return "the blow did not land at %.3f m: %s" % [_apart(), _cues(_foe)]
	return ""


## What the world reported of `id` this tick.
func _cues(id: int) -> Array:
	return view.port.events.filter(func(event: Dictionary) -> bool:
		return event.get("kind") == "combat" and event.tick == view.port.snapshot.tick and event.observed_id == id
	).map(func(event: Dictionary) -> String: return event.cue)


## What armour leaves of the sway of the blow the hero just took: less than all of it.
func _softened() -> float:
	var share := 1.0
	for event: Dictionary in view.port.events:
		if event.get("cue") == "block" and event.tick == view.port.snapshot.tick and event.observed_id == 0:
			share = event.through / 100.0
	return share * share


## From the opponent to the hero by the rules: the way, and how far in metres.
func _out() -> Vector2:
	return Vector2(_row(0).position - _row(_foe).position).normalized()


func _apart() -> float:
	return Vector2(_row(0).position - _row(_foe).position).length() / UNIT


func _equip(key: String) -> String:
	for again in 2:
		for row: Dictionary in view.port.objects.bag.items:
			if row.appearance == key:
				var result: String = "" if row.equipped else view.port.bag_action(row.observed_id, BagContract.EQUIP)
				drive.frame()
				return "" if result in ["", BagContract.ACCEPTED] else "equip %s: %s" % [key, result]
		for row: Dictionary in view.port.objects.items:
			if row.appearance == key and view.port.query_pick_up(row.observed_id) == "":
				view.port.pick_up(row.observed_id)
				drive.frame()
				break
	return "no %s to equip" % key


func _row(id: int) -> Dictionary:
	for row: Dictionary in view.port.objects.combatants:
		if row.observed_id == id:
			return row
	return {}


## Level, from the drawn opponent to the drawn hero.
func _away() -> Vector3:
	var out: Vector3 = view.player.position - view.combat.creatures[_foe].position
	out.y = 0.0
	return out.normalized()


## How far the body leans, level, from its chest to its head: zero standing still.
func _lean() -> Vector3:
	var skeleton: Skeleton3D = view.player.skeleton()
	var chest := skeleton.find_bone("chest")
	var head := skeleton.find_bone("head")
	var now := skeleton.get_bone_global_pose(head).origin - skeleton.get_bone_global_pose(chest).origin
	var rest := skeleton.get_bone_global_rest(head).origin - skeleton.get_bone_global_rest(chest).origin
	var lean := skeleton.global_basis * (now - rest)
	lean.y = 0.0
	return lean


## The renderer holds this frame's pose for every bone of the body now drawn. Only a renderer can tell, so
## this passes unasked without --capture.
func _posed_in_renderer() -> bool:
	if not OS.get_cmdline_user_args().has("--capture"):
		return true
	var skeleton: Skeleton3D = view.player.skeleton()
	var body: MeshInstance3D = view.player.body_mesh()
	var held := body.get_skin_reference().get_skeleton()
	for bind in body.skin.get_bind_count():
		var bone := body.skin.get_bind_bone(bind)
		if bone < 0:
			bone = skeleton.find_bone(body.skin.get_bind_name(bind))
		var pose := skeleton.get_bone_global_pose(bone) * body.skin.get_bind_pose(bind)
		if not RenderingServer.skeleton_bone_get_transform(held, bind).is_equal_approx(pose):
			return false
	return body.skin.get_bind_count() > 0


func _bones() -> Array:
	var skeleton: Skeleton3D = view.player.skeleton()
	return range(skeleton.get_bone_count()).map(func(i: int) -> Transform3D: return skeleton.get_bone_global_pose(i))


## How far the drawn body, or only its cloak, stands out along `toward` from where the hero is.
func _reach(toward: Vector3, cloak := false) -> float:
	var skeleton: Skeleton3D = view.player.skeleton()
	var best := -INF
	for cell: Array in bodies.cells(view.player):
		var at: Vector3 = skeleton.global_transform * (cell[2] as Vector3) - view.player.global_position
		if (cell[0] == SkinContract.REGION_CAPE) == cloak and at.y > ABOVE:
			best = maxf(best, at.dot(toward))
	return best


func _step(seconds := DT, shown := true) -> void:
	drive.frame(seconds)
	if shown:
		await _shot(_row(0).get("phase", "none"))


func _shot(what: String) -> void:
	if not OS.get_cmdline_user_args().has("--capture"):
		return
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute("/out/" + _label)
	root.get_texture().get_image().save_jpg("/out/%s/%03d_%s.jpg" % [_label, _shots, what], 0.92)
	_shots += 1
