extends SceneTree
## The drawn people hold themselves as the world tells it: over every tick of a raised blow, a
## struck body and a fall, whichever way they face, on level and on sloping ground; and they walk
## without sliding. All of it is measured on the bones and on the skin as it is posed.

const Driver := preload("res://explore/tests/driver.gd")
const PersonView := preload("res://explore/person_view.gd")
const CharacterParts := preload("res://actor/character_parts.gd")
const FallRun := preload("res://actor/fall_run.gd")
const PersonLook := preload("res://actor/person_look.gd")
const ScriptedWorld := preload("res://explore/tests/scripted_world.gd")
const PosedBody := preload("res://actor/tests/posed_body.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
const TICKS := 1000000.0 / GocchaExplore.TICK_USEC
const START := Vector2(8.5, 8.5)
const WHO := 17
const HEADINGS := 8
## How deep the skin may be in the ground of someone who lies still [m].
const SUNK := 0.06
## No part of a body that is not falling goes further in a tick than this [m]: what the hands of the
## hero go as he comes on guard, which is the most there is in it.
const SNAP := 0.2
## How long a fall is watched [ticks]: until the body has come to rest.
const DOWN := 136
const CROWD := 6
## How many people nobody has seen before are found lying.
const STRANGERS := 6
## Ways to come into sight or back into it: what happens before, as [what, ticks]. "away" slides the
## camera off them, "unseen" hides them from the hero; whoever begins so was never seen before, and is
## found in the game's own way. All of them are looked at right afterwards.
const WAYS := {
	"found lying": [["unseen", 0], ["fallen", 20]],
	"stood outside": [["away", 14]],
	"walked before": [["move", 10], ["away", 14]],
	"set out outside": [["away", 10], ["move", 4]],
	"raised an arm outside": [["away", 10], ["windup", 4]],
	"struck outside": [["away", 10], ["hurt", 4]],
	"struck before": [["hurt", 2], ["away", 4]],
	"fell before": [["fallen", 8], ["away", 4]],
	"fell outside": [["away", 4], ["fallen", 200]],
	"lay before": [["fallen", 150], ["away", 14]],
	"got up outside": [["fallen", 150], ["away", 10], ["idle", 4]],
	"got up before": [["fallen", 150], ["idle", 1], ["away", 4]],
	"turned outside": [["away", 4], ["idle", 4]],
}
## A stride or a fall seen to begin goes on when they are back in the picture: only its end is as new.
const GOES_ON := ["walked before", "fell before"]
const HISTORIES := 12
## How far a breath and the sway of a stance put a part of two alike bodies apart [m].
const ALIKE := 0.06

var drive: Driver
var world: People
var posed := PosedBody.new()
## What `_as_new` found in the first frame [m].
var _apart_at_first := 0.0


class People extends ScriptedWorld:
	var row := {"name": "ミナ", "observed_id": WHO, "visible": true, "look": 4711, "calling": "",
			"position": Vector2i((START + Vector2(2, 1)) * UNIT), "velocity": Vector2.ZERO, "last_seen_tick": 0}

	var others: Array[Dictionary] = []

	func object_snapshot() -> Dictionary:
		var objects := super()
		objects.residents = ([row] + others).map(func(one: Dictionary) -> Dictionary: return one.duplicate())
		return objects


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await CaseRunner.run(self, [_blows.bind(0), _blows.bind(1), _falls.bind(0), _falls.bind(1), _walks, _turns, _found_lying, _stand_apart, _looks,
			_unseen, _come_into_sight, _outside_the_picture, _ways, _histories], func() -> void: await _leave(), func(ran: int) -> String: return "people's poses: %d cases" % ran)


func _leave() -> void:
	if drive != null:
		await drive.dispose()
		drive = null


func _open(steps: int) -> void:
	await _leave()
	var land := ScriptedWorld.meadow(Vector2i(20, 20))
	# The ground rises eastwards by so many steps a tile under the one who is looked at.
	for x in range(9, 13):
		for y in 21:
			ScriptedWorld.set_corner(land, Vector2i(x, y), 1 + steps * (x - 9))
	world = People.new(land, START)
	drive = Driver.new(self, world)
	drive.frame()


func _body() -> Node3D:
	return drive.view.objects.shown(WHO)


## The world has them do this from now on, for so many ticks, or for good.
func _begin(phase: String, length: int, heading: float) -> void:
	var now: int = drive.view.port.snapshot.tick
	world.row.merge({"phase": phase, "phase_start_tick": now, "phase_end_tick": now + length if length > 0 else 0,
			"heading": heading}, true)
	drive.frame(0.0)


func _tick() -> void:
	drive.frame(1.0 / TICKS)


## Where a bone is from the feet: along `heading`, and up.
func _at(bone: String, heading: float) -> Vector2:
	var bones: Skeleton3D = _body().figure.skeleton()
	var at: Vector3 = (bones.global_transform * bones.get_bone_global_pose(bones.find_bone(bone))).origin - _body().position
	return Vector2(at.dot(Vector3(sin(heading), 0.0, cos(heading))), at.y)


func _hands(heading: float) -> Array[Vector2]:
	return [_at("hand_r", heading), _at("hand_l", heading)]


func _joints() -> Array:
	var bones: Skeleton3D = _body().figure.skeleton()
	return ["head", "hand_l", "hand_r", "foot_l", "foot_r"].map(func(bone: String) -> Vector3:
		return (bones.global_transform * bones.get_bone_global_pose(bones.find_bone(bone))).origin)


## The highest and the deepest point of the body, each over the ground right there.
func _reach() -> Vector2:
	var found := Vector2(-INF, INF)
	var figure: Node3D = _body().figure
	for cell: Array in posed.cells(figure):
		var at: Vector3 = figure.skeleton().global_transform * cell[2]
		var over: float = at.y - drive.view.terrain.height(at)
		found = Vector2(maxf(found.x, over + PosedBody.VOXEL * 0.5), minf(found.y, over - PosedBody.VOXEL * 0.5))
	return found


## A blow of their own, and one they take.
func _blows(steps: int) -> String:
	await _open(steps)
	var least := {"raised": INF, "forward": INF, "back": INF}
	var fastest := 0.0
	for i in HEADINGS:
		var heading := TAU * i / HEADINGS - PI
		_begin("idle", 0, heading)
		for tick in 40:
			_tick()
		var stands := _hands(heading)
		var head := _at("head", heading)
		var raised := 0.0
		var forward := -INF
		var back := 0.0
		var before := _joints()
		for part: Array in [["windup", 16], ["strike", 4], ["recover", 28], ["idle", 24], ["hurt", 12], ["idle", 44]]:
			_begin(part[0], part[1] if part[0] != "idle" else 0, heading)
			for tick: int in part[1]:
				_tick()
				var now := _joints()
				for k in now.size():
					# The blow itself is as fast as the world has it.
					if part[0] != "strike":
						fastest = maxf(fastest, now[k].distance_to(before[k]))
				before = now
				if part[0] == "windup":
					raised = maxf(raised, _hands(heading)[0].distance_to(stands[0]))
				if part[0] in ["windup", "strike"]:
					# The hand that strikes is out as the windup ends, when the blow lands.
					for k in 2:
						forward = maxf(forward, _hands(heading)[k].x - stands[k].x)
				elif part[0] == "hurt":
					back = maxf(back, head.x - _at("head", heading).x)
		if _hands(heading)[0].distance_to(stands[0]) > 0.05 or _hands(heading)[1].distance_to(stands[1]) > 0.05 or _at("head", heading).distance_to(head) > 0.03:
			return "facing %.2f, the body does not come back to how it stood" % heading
		least = {"raised": minf(least.raised, raised), "forward": minf(least.forward, forward), "back": minf(least.back, back)}
	print("on ground rising %d steps a tile: the hand is raised by %.2f m, struck %.2f m forward, the head thrown %.2f m back at least; %.3f m a tick at most" % [
			steps, least.raised, least.forward, least.back, fastest])
	if least.raised < 0.15:
		return "the hand is raised by %.2f m alone" % least.raised
	if least.forward < 0.2:
		return "the blow goes %.2f m forward alone" % least.forward
	if least.back < 0.04:
		return "whoever is struck sways %.2f m back alone" % least.back
	return "" if fastest < SNAP else "a part jumps by %.2f m" % fastest


func _falls(steps: int) -> String:
	await _open(steps)
	var lying := 0.0
	var deepest := 0.0
	for i in HEADINGS:
		var heading := TAU * i / HEADINGS - PI
		_begin("idle", 0, heading)
		for tick in 30:
			_tick()
		var stands := _reach().x
		_begin("fallen", 0, heading)
		for tick in DOWN:
			_tick()
			if tick % 16 == 0 and _reach().x > stands + 0.05:
				return "someone falling rises to %.2f m of %.2f m at tick %d" % [_reach().x, stands, tick]
		var rests := _reach()
		if not is_finite(rests.x):
			return "nothing of the body could be measured"
		lying = maxf(lying, rests.x / stands)
		deepest = minf(deepest, rests.y)
		for tick in 40:
			_tick()
		if absf(_reach().x - rests.x) > 0.002:
			return "someone who lies still moves"
	print("on ground rising %d steps a tile: someone lying is at most %.2f of their height, %.3f m sunk" % [steps, lying, -deepest])
	if lying > 0.65:
		return "someone lying is still %.2f of their height" % lying
	return "" if deepest > -SUNK else "%.3f m of someone lying is in the ground" % -deepest


## At any pace up to the one they walk at, any way, with frames that fall between the ticks: a foot
## that is down stays where it is.
func _walks() -> String:
	await _open(0)
	var worst := 0.0
	var stances := 0
	var rest: Skeleton3D = _body().figure.skeleton()
	var stands := rest.get_bone_global_rest(rest.find_bone("foot_l")).origin.y + 0.0015
	var full: float = GocchaExplore.WALK_MILLIMETRES_PER_SECOND / 1000.0
	for share: float in [1.0, 0.7, 0.35]:
		for i in 4:
			var heading := TAU * i / 4 + 0.3
			var way := Vector2(sin(heading), cos(heading))
			var from: Vector2 = START + Vector2(2, 1) - way
			world.row.merge({"phase": "move", "phase_start_tick": 0, "phase_end_tick": 0, "heading": heading, "velocity": way * share * full}, true)
			var began: int = drive.view.port.snapshot.tick
			var down := {}
			for frame in 100:
				# Sixty frames to sixty-four ticks: some frames see two of them.
				var ran: int = drive.view.port.snapshot.tick - began
				world.row.position = Vector2i(((from + way * share * full * ran / TICKS) * UNIT).round())
				drive.frame(1.0 / 60.0)
				if frame < 30:
					continue
				var bones: Skeleton3D = _body().figure.skeleton()
				for foot: String in ["foot_l", "foot_r"]:
					var at := (bones.global_transform * bones.get_bone_global_pose(bones.find_bone(foot))).origin
					# Down is no higher than an ankle stands, as figure_test.gd has it of the hero.
					if at.y - _body().position.y <= stands:
						if not down.has(foot):
							down[foot] = at
							stances += 1
						worst = maxf(worst, Vector2(at.x - down[foot].x, at.z - down[foot].z).length())
					else:
						down.erase(foot)
			if _body().figure.observe().clip != "Run_Forward":
				return "at %.2f m/s they are seen in %s" % [share * full, _body().figure.observe().clip]
			# At their own pace not at all; one who walks slower than half of it may creep a little.
			if share >= 0.5 and worst > 0.005:
				return "a foot that is down slides by %.3f m at %.2f m/s" % [worst, share * full]
	print("walking: %d feet put down slid by %.3f m at most" % [stances, worst])
	if stances < 24:
		return "only %d feet were put down" % stances
	return "" if worst < 0.03 else "a foot that is down slides by %.3f m" % worst


## Someone who walks looks where they go; someone who stands, where the world says.
func _turns() -> String:
	await _open(0)
	_begin("idle", 0, 1.0)
	for tick in 40:
		_tick()
	if absf(angle_difference(_body().figure.observe().heading, 1.0)) > 0.01:
		return "stands turned by %.2f" % _body().figure.observe().heading
	world.row.velocity = Vector2(0, -1)
	_begin("move", 0, 1.0)
	for tick in 40:
		_tick()
	if absf(angle_difference(_body().figure.observe().heading, PI)) > 0.01:
		return "walks turned by %.2f" % _body().figure.observe().heading
	return ""


## Who had fallen before they came into view is found lying, however short a while ago and in
## whatever nobody has worn before, and nobody is seen to drop. In the game's own way no frame waits
## for the fall; one that opens the view does, and they are there in it. They lie as their own body
## fell: none of it is in the ground, and whoever looks again finds them as they were.
func _found_lying() -> String:
	for i in STRANGERS:
		var since: int = [0, 20, 200][i % 3]
		await _open(i % 2)
		world.row.merge({"visible": false, "look": 61000 + i}, true)
		_begin("fallen", 0, 0.7)
		for tick in since:
			_tick()
		var waited := FallRun.waited
		PersonView.at_once = false
		world.row.visible = true
		var frames := 0
		var worst := 0
		var began := Time.get_ticks_msec()
		var until := began + 20_000
		while _body() == null and Time.get_ticks_msec() < until:
			OS.delay_msec(1)
			await process_frame
			worst = maxi(worst, _timed_frame())
			frames += 1
		PersonView.at_once = true
		if _body() == null:
			return "someone who lies there is not seen"
		if FallRun.waited != waited:
			return "%d frames wait for the fall of someone found lying" % (FallRun.waited - waited)
		var first := _pose(_body().figure.skeleton())
		var reach := _reach()
		if reach.x > 0.75:
			return "someone who lay there for %d ticks is first seen %.2f m high" % [since, reach.x]
		if reach.y < -SUNK:
			return "%.3f m of stranger %d, found lying, is in the ground" % [-reach.y, i]
		for tick in 30:
			_tick()
		if _pose(_body().figure.skeleton()) != first:
			return "someone found lying after %d ticks still moves" % since
		print("found lying after %d ticks: there after %d ms and %d frames, the longest %.1f ms, %.2f m high" % [
				since, Time.get_ticks_msec() - began, frames, worst / 1000.0, reach.x])
		var opened: Node3D = PersonView.new()
		root.add_child(opened)
		opened.position = _body().position
		opened.rotation.y = _body().rotation.y
		PersonView.at_once = false
		opened.present(world.row, drive.view.port, drive.view.get("land"), 0.0, true)
		PersonView.at_once = true
		var there := opened.visible and _pose(opened.figure.skeleton()) == first
		opened.free()
		if not there:
			return "someone who lies there as the view opens is not drawn, or not as they lie"
	return ""


## People who stand side by side do not breathe as one.
func _stand_apart() -> String:
	await _open(0)
	for i in CROWD:
		world.others.append(world.row.merged({"observed_id": WHO + 1 + i, "look": 4712 + i,
				"position": Vector2i((START + Vector2(i - 3, -1)) * UNIT)}, true))
	for tick in 90:
		_tick()
		var poses := {}
		for id in range(WHO, WHO + 1 + CROWD):
			poses[_pose(drive.view.objects.shown(id).figure.skeleton())] = id
		if poses.size() <= CROWD:
			return "%d people share %d poses at tick %d" % [CROWD + 1, poses.size(), tick]
	return ""


## The parts are the look's: another number, another person; the same number, the same.
func _looks() -> String:
	await _open(0)
	var first: String = _body().figure.body().drawn
	world.row.visible = false
	drive.frame()
	world.row.visible = true
	drive.frame()
	if _body().figure.body().drawn != first:
		return "someone comes back in other clothes"
	world.row.look = 4712
	drive.frame()
	if _body().figure.body().drawn == first:
		return "another number shows the same person"
	world.row.look = 4711
	drive.frame()
	return "" if _body().figure.body().drawn == first else "the same number shows someone else"


## Of who fell out of sight only the place they were last seen at is left.
func _unseen() -> String:
	await _open(0)
	_begin("fallen", 0, 0.0)
	for key: String in ["heading", "phase", "phase_start_tick", "phase_end_tick", "look", "calling"]:
		world.row.erase(key)
	world.row.visible = false
	drive.frame(0.0)
	return "" if _body() == null else "someone out of sight is still drawn"


## Several people nobody has seen before come into sight together, in the game's own way: nobody is
## shown in part or in another's look, no two are made in one frame, and all are there soon.
func _come_into_sight() -> String:
	await _open(0)
	PersonView.at_once = false
	var usual := 0
	for i in 20:
		await process_frame
		usual = maxi(usual, _timed_frame())
	for i in CROWD:
		world.others.append(world.row.merged({"observed_id": WHO + 1 + i, "look": 52000 + i,
				"position": Vector2i((START + Vector2(i - 3, -1)) * UNIT)}, true))
	var seen := {}
	var frames := 0
	var problem := ""
	var worst := 0
	var until := Time.get_ticks_msec() + 20_000
	while seen.size() < CROWD and Time.get_ticks_msec() < until and problem == "":
		await process_frame
		worst = maxi(worst, _timed_frame())
		frames += 1
		var made := 0
		for row: Dictionary in world.others:
			var body: Node3D = drive.view.objects.shown(row.observed_id)
			if body == null or seen.has(row.observed_id):
				continue
			made += 1
			seen[row.observed_id] = true
			var look := PersonLook.of(row.look, "")
			if body.figure.body().drawn != CharacterParts.look_key(look.parts, look.colours):
				problem = "somebody is first seen in %s" % body.figure.body().drawn
		if made > 1:
			problem = "%d people are made in one frame" % made
		elif made == 0 and seen.size() < CROWD:
			OS.delay_msec(1)
	PersonView.at_once = true
	if problem == "" and seen.size() < CROWD:
		problem = "%d of %d people are there after %d frames" % [seen.size(), CROWD, frames]
	print("coming into sight: %d people within %d frames, the longest %.1f ms, without them %.1f ms" % [CROWD, frames, worst / 1000.0, usual / 1000.0])
	return problem


func _timed_frame() -> int:
	var began := Time.get_ticks_usec()
	drive.frame()
	return Time.get_ticks_usec() - began


## Somebody outside the picture goes where the world has them without being posed, and is as they
## should be when they are back in it: walking, or lying if they fell meanwhile.
func _outside_the_picture() -> String:
	await _open(0)
	var home: Vector2i = world.row.position
	var away := Vector2i((START + Vector2(9, 9)) * UNIT)
	for falls: bool in [false, true]:
		_begin("idle", 0, 1.0)
		var body := _body()
		world.row.merge({"position": away, "velocity": Vector2(0.0, 1.0)}, true)
		_tick()
		if not body._is_out_of_picture():
			return "nothing is outside the picture here"
		var bones: Skeleton3D = body.figure.skeleton()
		var before := _pose(bones)
		if falls:
			world.row.velocity = Vector2.ZERO
			_begin("fallen", 0, 1.0)
		for i in DOWN + 60:
			world.row.position += Vector2i.ZERO if falls else Vector2i(0, 4)
			_tick()
			# The worker needs time of its own.
			OS.delay_msec(1 if falls else 0)
		if not falls and _pose(bones) != before:
			return "somebody outside the picture is posed"
		if body.figure.position.distance_to(body.position) > 0.001:
			return "the body is left behind %.2f m" % body.figure.position.distance_to(body.position)
		world.row.position = home
		_tick()
		if _body() == null or _pose(bones) == before:
			return "back in the picture they are not posed"
		if falls and _reach().x > 0.7:
			return "who fell outside the picture stands %.2f m high" % _reach().x
	return ""


## However somebody came to be drawn, they stand or lie as if they were seen for the first time now,
## from the first frame in which they are there.
func _ways() -> String:
	var most := 0.0
	var i := 0
	for way: String in WAYS:
		i += 1
		var failure := await _as_new(WAYS[way], 1.0 + 0.4 * i, 63000 + i, 1, not way in GOES_ON)
		if failure != "":
			return "%s: %s" % [way, failure]
		most = maxf(most, _apart_at_first)
	print("back in sight in %d ways: %.3f m from somebody new at most" % [WAYS.size(), most])
	return ""


## The same after anything that may come before, once they have come to rest.
func _histories() -> String:
	var rng := RandomNumberGenerator.new()
	var fell := 0
	for i in HISTORIES:
		rng.seed = i
		var steps := [["unseen", 0]] if i % 3 == 0 else []
		var falls := false
		for k in rng.randi_range(2, 5):
			var what: String = ["idle", "move", "hurt", "windup", "fallen", "away", "away", "back", "unseen", "seen"][rng.randi() % 10]
			falls = what == "fallen" or falls and what in ["away", "back", "unseen", "seen"]
			steps.append([what, rng.randi_range(1, 40)])
		if i % 3 == 0 and not falls:
			steps.append(["fallen", rng.randi_range(0, 40)])
			falls = true
		fell += int(falls)
		var failure := await _as_new(steps, rng.randf_range(0.5, 5.5), 64000 + i, i % 2, false)
		if failure != "":
			return "after %s: %s" % [steps, failure]
	print("%d histories, %d of them end lying" % [HISTORIES, fell])
	return "" if fell > 2 and fell < HISTORIES - 2 else "%d of %d histories end lying" % [fell, HISTORIES]


## Has somebody in a look of their own go through `steps`, then looks at them beside a second view that
## opens in the frame they are there in. Whoever walks then stops after a while.
func _as_new(steps: Array, heading: float, look: int, slope: int, from_first: bool) -> String:
	await _open(slope)
	var own_way: bool = steps[0][0] == "unseen"
	PersonView.at_once = not own_way
	world.row.merge({"look": look, "visible": not own_way}, true)
	_begin("idle", 0, heading)
	for step: Array in steps:
		match step[0]:
			"unseen", "seen":
				world.row.visible = step[0] == "seen"
			"away":
				drive.view.camera.attached = false
				drive.view.camera.look += Vector3(60.0, 0.0, 0.0)
			"back":
				drive.view.camera.reset()
			_:
				# Each time they face another way.
				heading += 0.7
				world.row.velocity = Vector2(sin(heading), cos(heading)) * 1.2 if step[0] == "move" else Vector2.ZERO
				_begin(step[0], {"hurt": 12, "windup": 24}.get(step[0], 0), heading)
		await _pass(step[1], own_way)
	world.row.visible = true
	drive.view.camera.reset()
	var fresh: Node3D = PersonView.new()
	root.add_child(fresh)
	var failure := await _side_by_side(fresh, own_way, from_first)
	fresh.free()
	PersonView.at_once = true
	return failure


func _pass(ticks: int, own_way: bool) -> void:
	for tick in ticks:
		world.row.position += Vector2i((world.row.velocity * UNIT / TICKS).round())
		_tick()
		if own_way:
			await process_frame


func _side_by_side(fresh: Node3D, own_way: bool, from_first: bool) -> String:
	await _pass(1, own_way)
	var until := Time.get_ticks_msec() + 20_000
	while _body() == null and Time.get_ticks_msec() < until:
		if own_way:
			OS.delay_msec(1)
		await _pass(1, own_way)
	var body := _body()
	if body == null:
		return "nobody is there"
	var lies: bool = world.row.phase == "fallen"
	var before := []
	for tick in DOWN + 24 if lies else 80:
		if tick == 20 and world.row.phase == "move":
			world.row.velocity = Vector2.ZERO
			_begin("idle", 0, world.row.heading)
		if tick > 0:
			await _pass(1, own_way)
		fresh.position = body.position
		fresh.rotation.y = body.rotation.y
		fresh.present(world.row, drive.view.port, drive.view.get("land"), 1.0 / TICKS, true)
		var now := _parts(body)
		var apart := _apart(now, _parts(fresh))
		if tick == 0:
			_apart_at_first = apart if from_first else 0.0
			var off := absf(angle_difference(body.figure.skeleton().global_basis.get_euler().y, body.rotation.y))
			if off > 0.02:
				return "drawn turned by %.2f" % off
			if from_first and apart > ALIKE:
				return "a part is %.3f m from where it is on somebody new, in the first frame" % apart
		elif _apart(now, before) > SNAP:
			return "a part jumps by %.2f m %d ticks later" % [_apart(now, before), tick]
		before = now
	var apart := _apart(before, _parts(fresh))
	if apart > (0.001 if lies else ALIKE):
		return "a part is %.3f m from where it is on somebody new" % apart
	return "" if _reach().y > -SUNK else "%.3f m of them is in the ground" % -_reach().y


## Where the bones are from the feet.
func _parts(view: Node3D) -> Array:
	var bones: Skeleton3D = view.figure.skeleton()
	return range(bones.get_bone_count()).map(func(bone: int) -> Vector3:
		return (bones.global_transform * bones.get_bone_global_pose(bone)).origin - view.position)


func _apart(one: Array, other: Array) -> float:
	return range(one.size()).map(func(i: int) -> float: return (one[i] as Vector3).distance_to(other[i])).max()


func _pose(bones: Skeleton3D) -> Array:
	return range(bones.get_bone_count()).map(func(bone: int) -> Transform3D: return bones.get_bone_pose(bone))
