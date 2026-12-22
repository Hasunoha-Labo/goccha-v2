extends "res://explore/tests/combined_fight_test.gd"
## Measures, without judging, where a hero led by real input can be when the creature's blow
## ends, and how each place is drawn. Every case replays one program of moves from the same saved
## moment, the tick the windup began, a tick a frame, so the hero is drawn a full tick behind.
## Not a smoke test: godot --headless --script res://explore/tests/contact_edges.gd -- <mode>...
##   depth   how far the hero's drawn body stands out toward the horn, by the way it faces
##   cases   heroes who stand, each way they can face
##   edges   places on either side of the horn's line and of reach
##   turned  the same, for heroes who end facing the creature or the other way
##   late    heroes who come into the line or into reach on the last tick, or leave them on it
##   cloak   the same, for heroes who run off
## A move is [first tick of the windup, last, degrees off the way out from the creature]; the
## last tick is the one the blow lands on. A hero walks 38.4 Pos a tick. Places are Pos along the committed aim and across it.
##   side    turn the camera to the side of the blow; the game's own direction otherwise
##   shown   only the few places worth a picture, from each of the lists above
## With --capture each replay leaves the frame of its blow in /out.

const WorldPort := preload("res://explore/world_port.gd")
const Creature := preload("res://actor/creature_figure.gd")
const TICK := 1.0 / 64.0
const WINDUP := 48
const CASES := {
	"stands": ["stand", []],
	# A step aside and one back: dead ahead again, but standing side-on, as after a sidestep.
	"side-on": ["stand", [[1, 1, 90], [2, 2, -90]]],
	"side-on, other side": ["stand", [[1, 1, -90], [2, 2, 90]]],
	"side-on a step in": ["stand", [[1, 2, 180], [3, 3, 90], [4, 4, -90]]],
	"side-on two steps in": ["stand", [[1, 4, 180], [5, 5, 90], [6, 6, -90]]],
	"side-on near": ["stand", [[1, 7, 180], [8, 8, 90], [9, 9, -90]]],
	"aslant": ["stand", [[1, 1, 135], [2, 2, -45]]],
	"aslant, nearer": ["stand", [[1, 4, 180], [5, 5, -45], [6, 6, 135]]],
	"walked aside, stopped": ["stand", [[36, 41, 90]]],
	"walked aside, stopped, other side": ["stand", [[36, 41, -90]]],
	"walked in, then aside, stopped": ["stand", [[1, 5, 180], [36, 41, 90]]],
	"side-on, just in reach": ["stand", [[1, 1, 58], [2, 2, -58], [3, 3, 90], [4, 4, -90]]],
	"side-on, just out of reach": ["stand", [[1, 1, 53], [2, 2, -53], [3, 3, 90], [4, 4, -90]]],
	"side-on, out of reach": ["stand", [[1, 2, 0], [3, 3, 90], [4, 4, -90]]],
	"turned its back, stopped": ["stand", [[1, 5, 180], [40, 41, 0]]],
	"charge, stands": ["charge", []],
	"charge, side-on": ["charge", [[1, 1, 90], [2, 2, -90]]],
	"charge, side-on, other side": ["charge", [[1, 1, -90], [2, 2, 90]]],
	"charge, swayed, stopped": ["charge", [[30, 34, 90]]],
	"charge, walked aside, stopped": ["charge", [[20, 24, -90]]],
}
const EDGES := {
	"0 in, 7 aside": ["stand", [[39, 45, 90]]],
	"0 in, 7 aside, moving": ["stand", [[42, 48, 90]]],
	"0 in, 8 aside": ["stand", [[38, 45, 90]]],
	"0 in, 8 aside, moving": ["stand", [[41, 48, 90]]],
	"2 in, 7 aside": ["stand", [[1, 2, 180], [39, 45, 90]]],
	"2 in, 7 aside, moving": ["stand", [[1, 2, 180], [42, 48, 90]]],
	"2 in, 8 aside": ["stand", [[1, 2, 180], [38, 45, 90]]],
	"2 in, 8 aside, moving": ["stand", [[1, 2, 180], [41, 48, 90]]],
	"4 in, 7 aside": ["stand", [[1, 4, 180], [39, 45, 90]]],
	"4 in, 7 aside, moving": ["stand", [[1, 4, 180], [42, 48, 90]]],
	"4 in, 8 aside": ["stand", [[1, 4, 180], [38, 45, 90]]],
	"4 in, 8 aside, moving": ["stand", [[1, 4, 180], [41, 48, 90]]],
	"5 in, 8 aside": ["stand", [[1, 5, 180], [38, 45, 90]]],
	"5 in, 8 aside, moving": ["stand", [[1, 5, 180], [41, 48, 90]]],
	"6 in, 8 aside": ["stand", [[1, 6, 180], [38, 45, 90]]],
	"6 in, 8 aside, moving": ["stand", [[1, 6, 180], [41, 48, 90]]],
	"7 in, 8 aside": ["stand", [[1, 7, 180], [38, 45, 90]]],
	"7 in, 8 aside, moving": ["stand", [[1, 7, 180], [41, 48, 90]]],
	"8 in, 8 aside": ["stand", [[1, 8, 180], [38, 45, 90]]],
	"8 in, 8 aside, moving": ["stand", [[1, 8, 180], [41, 48, 90]]],
	"8 in, 9 aside": ["stand", [[1, 8, 180], [37, 45, 90]]],
	"8 in, 9 aside, moving": ["stand", [[1, 8, 180], [40, 48, 90]]],
	"9 in, 8 aside": ["stand", [[1, 9, 180], [38, 45, 90]]],
	"9 in, 8 aside, moving": ["stand", [[1, 9, 180], [41, 48, 90]]],
	"9 in, 9 aside": ["stand", [[1, 9, 180], [37, 45, 90]]],
	"9 in, 9 aside, moving": ["stand", [[1, 9, 180], [40, 48, 90]]],
	"9 in, 10 aside": ["stand", [[1, 9, 180], [36, 45, 90]]],
	"9 in, 10 aside, moving": ["stand", [[1, 9, 180], [39, 48, 90]]],
	"10 in, 9 aside": ["stand", [[1, 10, 180], [37, 45, 90]]],
	"10 in, 9 aside, moving": ["stand", [[1, 10, 180], [40, 48, 90]]],
	"10 in, 10 aside": ["stand", [[1, 10, 180], [36, 45, 90]]],
	"10 in, 10 aside, moving": ["stand", [[1, 10, 180], [39, 48, 90]]],
	"10 in, 11 aside": ["stand", [[1, 10, 180], [35, 45, 90]]],
	"10 in, 11 aside, moving": ["stand", [[1, 10, 180], [38, 48, 90]]],
	"11 in, 10 aside": ["stand", [[1, 11, 180], [36, 45, 90]]],
	"11 in, 10 aside, moving": ["stand", [[1, 11, 180], [39, 48, 90]]],
	"11 in, 12 aside": ["stand", [[1, 11, 180], [34, 45, 90]]],
	"11 in, 12 aside, moving": ["stand", [[1, 11, 180], [37, 48, 90]]],
	"12 in, 12 aside": ["stand", [[1, 12, 180], [34, 45, 90]]],
	"12 in, 12 aside, moving": ["stand", [[1, 12, 180], [37, 48, 90]]],
	"12 in, 14 aside": ["stand", [[1, 12, 180], [32, 45, 90]]],
	"12 in, 14 aside, moving": ["stand", [[1, 12, 180], [35, 48, 90]]],
	"12 in, 15 aside": ["stand", [[1, 12, 180], [31, 45, 90]]],
	"12 in, 15 aside, moving": ["stand", [[1, 12, 180], [34, 48, 90]]],
	"12 in, 16 aside": ["stand", [[1, 12, 180], [30, 45, 90]]],
	"12 in, 16 aside, moving": ["stand", [[1, 12, 180], [33, 48, 90]]],
	"charge, 7 aside": ["charge", [[30, 36, 90]]],
	"charge, 8 aside": ["charge", [[30, 37, 90]]],
	"charge, 8 aside, moving": ["charge", [[41, 48, 90]]],
}
const TURNED := {
	"5 in, 8 aside, turned to it": ["stand", [[1, 4, 180], [37, 44, 90], [45, 45, 180]]],
	"5 in, 8 aside, other side": ["stand", [[1, 5, 180], [38, 45, -90]]],
	"5 in, 8 aside, turned back": ["stand", [[1, 5, 180], [36, 44, 90], [45, 45, -90]]],
	"6 in, 8 aside, turned to it": ["stand", [[1, 5, 180], [37, 44, 90], [45, 45, 180]]],
	"6 in, 8 aside, other side": ["stand", [[1, 6, 180], [38, 45, -90]]],
	"6 in, 8 aside, turned back": ["stand", [[1, 6, 180], [36, 44, 90], [45, 45, -90]]],
	"7 in, 8 aside, turned to it": ["stand", [[1, 6, 180], [37, 44, 90], [45, 45, 180]]],
	"7 in, 8 aside, other side": ["stand", [[1, 7, 180], [38, 45, -90]]],
	"7 in, 8 aside, turned back": ["stand", [[1, 7, 180], [36, 44, 90], [45, 45, -90]]],
	"8 in, 8 aside, turned to it": ["stand", [[1, 7, 180], [37, 44, 90], [45, 45, 180]]],
	"8 in, 8 aside, other side": ["stand", [[1, 8, 180], [38, 45, -90]]],
	"8 in, 8 aside, turned back": ["stand", [[1, 8, 180], [36, 44, 90], [45, 45, -90]]],
	"8 in, 9 aside, turned to it": ["stand", [[1, 7, 180], [36, 44, 90], [45, 45, 180]]],
	"8 in, 9 aside, other side": ["stand", [[1, 8, 180], [37, 45, -90]]],
	"8 in, 9 aside, turned back": ["stand", [[1, 8, 180], [35, 44, 90], [45, 45, -90]]],
	"9 in, 9 aside, turned to it": ["stand", [[1, 8, 180], [36, 44, 90], [45, 45, 180]]],
	"9 in, 9 aside, other side": ["stand", [[1, 9, 180], [37, 45, -90]]],
	"9 in, 9 aside, turned back": ["stand", [[1, 9, 180], [35, 44, 90], [45, 45, -90]]],
	"in to the head, 14 aside": ["stand", [[1, 15, 180], [32, 45, 90]]],
	"charge, 14 aside at the head": ["charge", [[1, 15, 180], [32, 45, 90]]],
	"beside the head": ["stand", [[1, 15, 180], [32, 45, 120]]],
	"charge, beside the head": ["charge", [[1, 15, 180], [32, 45, 120]]],
	"charge, far beside the head": ["charge", [[1, 12, 180], [29, 45, 120]]],
}
const LATE := {
	"into reach on the last tick": ["stand", [[1, 3, 0], [47, 48, 180]]],
	"into reach on the last tick but one": ["stand", [[1, 3, 0], [46, 48, 180]]],
	"into reach aslant on the last tick": ["stand", [[1, 4, 0], [46, 48, 150]]],
	"into the line on the last tick": ["stand", [[1, 8, 90], [48, 48, -90]]],
	"into the line on the last tick but one": ["stand", [[1, 8, 90], [47, 48, -90]]],
	"into the line on the last tick, nearer": ["stand", [[1, 4, 180], [5, 12, 90], [48, 48, -90]]],
	"into the line on the last tick, at the head": ["stand", [[1, 9, 180], [10, 18, 90], [48, 48, -90]]],
	"into the line and reach on the last tick": ["stand", [[1, 8, 90], [9, 9, 0], [48, 48, -120]]],
	"into a charge's line on the last tick": ["charge", [[1, 8, 90], [48, 48, -90]]],
	"out of reach on the last tick": ["stand", [[47, 48, 0]]],
	"out of the line on the last tick": ["stand", [[41, 48, 90]]],
	"out of the line on the last tick, nearer": ["stand", [[1, 4, 180], [41, 48, 90]]],
}
const CLOAK := {
	"runs straight off": ["stand", [[44, 48, 0]]],
	"runs off, just out of reach": ["stand", [[1, 3, 180], [4, 4, 114], [5, 5, -114], [44, 48, 0]]],
	"runs off aslant, just out of reach": ["stand", [[1, 3, 180], [43, 48, 30]]],
	"runs off early": ["stand", [[40, 48, 0]]],
	"runs off aslant": ["stand", [[40, 48, 40]]],
	"runs off aslant, other side": ["stand", [[40, 48, -40]]],
	"runs across and off": ["stand", [[36, 48, 70]]],
	"runs off in reach": ["stand", [[1, 8, 180], [43, 48, 0]]],
	"runs across in reach": ["stand", [[1, 5, 180], [36, 48, 90]]],
	"runs off from a charge": ["charge", [[36, 48, 0]]],
	"runs across a charge": ["charge", [[38, 48, 90]]],
}
const SHOWN := ["stands", "side-on", "side-on two steps in", "walked aside, stopped", "charge, side-on",
	"into reach on the last tick", "into the line on the last tick", "out of reach on the last tick",
	"out of the line on the last tick", "runs straight off", "runs off, just out of reach", "5 in, 8 aside, turned to it"]

var _dir: DirAccess
var _starts := {}
var _shots := 0


func _run() -> void:
	_dir = DirAccess.create_temp("contact")
	var modes := OS.get_cmdline_user_args()
	var failure := await _save("stand")
	if failure == "" and "depth" in modes:
		failure = await _depths()
	await _close()
	if failure == "":
		failure = await _save("charge")
		await _close()
	var shown := {}
	for list: Dictionary in [CASES, EDGES, TURNED, LATE, CLOAK]:
		for label: String in list:
			if label in SHOWN:
				shown[label] = list[label]
	for mode: Array in [["cases", CASES], ["edges", EDGES], ["turned", TURNED], ["late", LATE], ["cloak", CLOAK], ["shown", shown]]:
		if failure == "" and mode[0] in modes:
			failure = await _replay_all(mode[1])
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_CONTACT_EDGES_OK")
	quit()


func _open(world: Object) -> void:
	view = load(Driver.SCENE).instantiate()
	view.world = world
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	fight = RealFight.new(drive)
	fight.seconds = TICK
	drive.frame(0.0)


func _close() -> void:
	if drive != null:
		await drive.dispose()
	drive = null


## Dresses the hero, draws out the first blow of that kind and saves the tick its windup began.
func _save(start: String) -> String:
	_open(null)
	var failure := await _dresses()
	if failure != "":
		return failure
	var since: int = view.port.snapshot.tick
	if start == "charge":
		failure = await fight.approach(fight.BAIT)
	if failure == "":
		failure = await fight._walk_until(fight._in_windup(since),
				func() -> Vector2: return Vector2.ZERO if start == "charge" else -fight.apart().normalized())
	if failure != "":
		return failure
	var foe := fight.foe()
	var path := _dir.get_current_dir().path_join(start)
	failure = view.port.save_journey(path)
	if failure != "" or foe.phase_start_tick != view.port.snapshot.tick:
		return "could not save the windup: %s, %s" % [failure, foe]
	_starts[start] = {"path": path, "foe": fight.foe_id, "tick": view.port.snapshot.tick, "hp": fight.me().hp,
		"out": fight.apart().normalized(), "heading": foe.heading}
	print("start %s: seed %d, tick %d, creature at %s heading %.4f, hero at %s, %.0f Pos apart, hp %d" % [start, WorldPort.SEED,
		view.port.snapshot.tick, foe.position, foe.heading, fight.me().position, Vector2(fight.me().position - foe.position).length(), fight.me().hp])
	return ""


func _resume(start: String) -> Object:
	var found := WorldPort.resume_journey(_starts[start].path)
	return found.get("world")


static func _way(moves: Array, tick: int, out: Vector2) -> Vector2:
	for move: Array in moves:
		if tick >= move[0] and tick <= move[1]:
			return out.rotated(deg_to_rad(move[2]))
	return Vector2.ZERO


## Where `rows` have the hero, along the creature's committed aim and across it [Pos].
func _place(rows: Array, start: String) -> Dictionary:
	var me := {}
	var foe := {}
	for row: Dictionary in rows:
		if row.observed_id == 0:
			me = row
		elif row.observed_id == _starts[start].foe:
			foe = row
	var to := Vector2(me.position - foe.position)
	var aim := Vector2(sin(foe.heading), cos(foe.heading))
	return {"ahead": aim.dot(to), "across": aim.cross(to), "me": me, "foe": foe}


func _replay_all(programs: Dictionary) -> String:
	print("case\tmoves\ttick\tcreature\theading\thero\tahead\tacross\trule\tfaces_deg\tlunge\tnear\tgap\tdeepest\tcape_near\tcape_gap\treads")
	for label: String in programs:
		var failure := await _replay(label, programs[label][0], programs[label][1])
		if failure != "":
			return "%s: %s" % [label, failure]
	return ""


func _replay(label: String, start: String, moves: Array) -> String:
	_open(_resume(start))
	fight.foe_id = _starts[start].foe
	var port: RefCounted = view.port
	if "side" in OS.get_cmdline_user_args():
		drive.face(_starts[start].out.orthogonal())
	for tick in range(1, WINDUP + 1):
		port.set_move(_way(moves, tick, _starts[start].out))
		drive.frame(TICK)
	if fight.foe().phase != "strike" or port.snapshot.tick != _starts[start].tick + WINDUP:
		return "the blow did not end on time: %s" % fight.foe()
	var place := _place(port.objects.combatants, start)
	var hit: bool = "hit" in fight.cues(fight.foe_id)
	var blow := _read()
	var reads := "ok"
	if hit and blow.near > TOUCH:
		reads = "HIT SHORT"
	elif hit and blow.gap < -TOUCH:
		reads = "HIT DEEP"
	elif not hit and blow.near <= TOUCH:
		reads = "MISS TOUCHES"
	elif not hit and blow.cape_near <= TOUCH:
		reads = "MISS MEETS CAPE"
	print("\t".join([label, str(moves).replace(" ", ""), str(port.snapshot.tick), str(place.foe.position).replace(" ", ""),
		"%.4f" % place.foe.heading, str(place.me.position).replace(" ", ""), "%.0f" % place.ahead, "%.0f" % place.across,
		"hit" if hit else "miss", "%.0f" % rad_to_deg(blow.faces), "%.3f" % blow.lunge, "%.3f" % blow.near, "%.3f" % blow.gap,
		blow.deepest, "%.3f" % blow.cape_near, "%.3f" % blow.cape_gap, reads]))
	if OS.get_cmdline_user_args().has("--capture"):
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("/out/%02d_%s.png" % [_shots, label.replace(" ", "_").replace(",", "")])
		_shots += 1
	await _close()
	return ""


## The frame now drawn: horn and head against the hero's body and cape, and what it meets first.
func _read() -> Dictionary:
	var creature: Node3D = view.combat.creatures[fight.foe_id]
	var hero: Skeleton3D = view.player.skeleton()
	var body := Probe.spread(Probe.triangles(hero, func(bone: String) -> bool: return bone not in CAPE), GRAIN)
	var cape := Probe.spread(Probe.triangles(hero, func(bone: String) -> bool: return bone in CAPE), GRAIN)
	var head := Probe.spread(Probe.triangles(creature.skeleton, func(bone: String) -> bool: return bone == "head"), GRAIN)
	var points := Probe.points(creature.skeleton)
	var along: Vector3 = creature.global_basis.z
	var above: float = creature.global_position.y + BLOW_ABOVE
	var parts := {}
	for vertex in Probe.posed(hero):
		if vertex.bone not in CAPE:
			(parts.get_or_add(vertex.bone, []) as Array).append(vertex.point)
	var deepest := "-"
	var least := INF
	for bone: String in parts:
		var room := Probe.gap(points, PackedVector3Array(parts[bone]), along, above)
		if room < least:
			least = room
			deepest = "%s %.3f" % [bone, room]
	return {"near": Probe.nearest(head, body, FAR), "gap": Probe.gap(points, body, along, above),
		"cape_near": Probe.nearest(head, cape, FAR), "cape_gap": Probe.gap(points, cape, along, above), "deepest": deepest,
		"lunge": creature.observe().lunge, "faces": angle_difference(creature.rotation.y + PI, view.player.body().global_rotation.y)}


## How far the drawn body stands out from its middle toward a horn it meets head-on, by how far
## it faces away from the creature: standing, and the most and least over a stride.
func _depths() -> String:
	var beetle: Node3D = Creature.new("iron_beetle", 99)
	root.add_child(beetle)
	var row := {"phase": "strike", "heading": 0.0, "phase_start_tick": 0}
	beetle.present(Vector3.ZERO, row, 0.0, 0.1, 0.0)
	var horn := Probe.points(beetle.skeleton)
	var reach: float = Creature.Bodies.row("iron_beetle").horn
	var still: Array[PackedVector3Array] = [_own_frame()]
	var strides: Array[PackedVector3Array] = []
	var out := fight.apart().normalized()
	for i in 40:
		view.port.set_move(out)
		await fight.step()
		if i >= 16:
			strides.append(_own_frame())
	view.port.set_move(Vector2.ZERO)
	print("faces_deg\tstanding\tstride_least\tstride_most")
	for degrees in range(-180, 180, 15):
		var line := ["%d" % degrees]
		for poses: Array in [still, strides]:
			var least := INF
			var most := -INF
			for pose: PackedVector3Array in poses:
				var placed := Transform3D(Basis(Vector3.UP, PI + deg_to_rad(degrees)), Vector3.BACK) * pose
				var depth := 1.0 - reach - Probe.gap(horn, placed, Vector3.BACK, BLOW_ABOVE)
				least = minf(least, depth)
				most = maxf(most, depth)
			line.append_array(["%.3f" % least] if poses.size() == 1 else ["%.3f" % least, "%.3f" % most])
		print("\t".join(line))
	beetle.free()
	return ""


func _own_frame() -> PackedVector3Array:
	var points := Probe.spread(Probe.triangles(view.player.skeleton(), func(bone: String) -> bool: return bone not in CAPE), GRAIN)
	return Transform3D(Basis(Vector3.UP, view.player.body().global_rotation.y), view.player.global_position).affine_inverse() * points
