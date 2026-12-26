extends SceneTree
## Offscreen films of bodies on many legs (#423) on the game's own ground, in its light and through its
## camera, posed as the combat view poses them, one step of the world a tick. No world holds them yet, so what
## they do is told here: they stand, notice somebody, go, stop, run, strike, are struck and fall.
##
##   bash tools/offscreen/run.sh build/legs/<name> res://explore/tests/many_legs_film.gd -- <film> [<film>..]
##
## A film is `<kind>:<view>`; it is written to /out/<kind>_<view>.mp4. Views:
##   near   from close by, the camera going along      play   from where the game's camera opens
##   fall   it is struck and falls, from close by
##   turns  it goes slowly, faster, round in a bend, aside and turns on the spot, from close by
## `beside:<kind>,<kind>..` has several stand, notice and go beside the protagonist, and `rule:<kind>` one that
## walks on the feet of its clip (behind) beside the same by the rule for many legs (in front).
## `round:<kind>,<kind>..` has them stand about the protagonist with the side and then the back to them, turned by
## the world as it turns the iron beetle, and strike: from close by and then from where the game's camera opens.

const Driver := preload("res://explore/tests/driver.gd")
const Film := preload("res://explore/tests/film.gd")
const Daylight := preload("res://explore/daylight.gd")
const Creature := preload("res://actor/creature_figure.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const LegsBody := preload("res://actor/tests/many_legs_body.gd")
const StruckSway := preload("res://actor/struck_sway.gd")
const Blow := preload("res://actor/fall_blow.gd")
const TPS := 64.0
const FPS := 30
const PLAY := 15.5
const NEAR := 4.6
## To the right of the picture, and as much of it towards the camera as shows a body best [rad].
const RIGHT := PI / 4.0
const FACING := 0.45
const HELD := 4

## [phase, ticks, pace m/s, turn rad/s, how far aside of its heading it goes]
const SHOWN := [["idle", 28], ["notice", 0], ["move", 52, 0.7], ["idle", 14], ["move", 40, 1.9], ["windup", 48], ["strike", 6],
	["recover", 44], ["idle", 8], ["hurt", 10], ["idle", 16], ["hurt", 6], ["fallen", 166]]
const TURNS := [["idle", 30], ["move", 110, 0.45], ["move", 90, 1.2], ["move", 80, 2.4], ["move", 90, 1.4, 1.7], ["idle", 30],
	["idle", 60, 0.0, 2.2], ["move", 70, 0.9, 0.0, 1.57], ["idle", 60]]
const FALLS := [["idle", 20], ["hurt", 6], ["fallen", 170]]
const BESIDE := [["idle", 100], ["notice", 0], ["idle", 20], ["move", 60, 0.9], ["idle", 26], ["move", 40, 1.7], ["idle", 150]]
## What a body turns by before its blow [rad], how fast [rad/s, rad/s²], and how much of that is shown [ticks].
const ROUND := [PI / 2.0, PI]
const RATE := Vector2(6.0, 36.0)
const CUT := 120
const PLAIN := [["idle", 50], ["move", 110, 1.7], ["idle", 60], ["move", 80, 0.8], ["idle", 60]]

var drive: Driver
var view: Node3D
var _spot := Vector3.ZERO


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	RenderingServer.render_loop_enabled = false
	view = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)
	for part: Node in [view.get_node("Hud"), view.objects, view.combat]:
		part.visible = false
	view.daylight._apply(Daylight.look(Daylight.UNTIMED, false))
	view.camera.attached = false
	view.camera.near = 0.05
	_spot = _level()
	RenderingServer.render_loop_enabled = true
	var failure := ""
	for film: String in OS.get_cmdline_user_args():
		if film.contains(":") and failure == "":
			failure = await _film(film.get_slice(":", 0), film.get_slice(":", 1))
	if failure != "":
		push_error(failure)
		quit(1)
		return
	await drive.dispose()
	print("GOCCHA_MANY_LEGS_FILM_OK")
	quit()


## The most level place near the start with nothing standing about it, nor between it and the camera.
func _level() -> Vector3:
	var start: Vector3 = view.port.player_point()
	var best := start
	var least := INF
	for dz in range(-24, 25, 2):
		for dx in range(-24, 25, 2):
			var middle := start + Vector3(dx, 0, dz)
			var low := INF
			var high := -INF
			for z in range(-3, 4):
				for x in range(-3, 4):
					var height: float = view.terrain.height(middle + Vector3(x, 0, z) * 0.8)
					low = minf(low, height if is_finite(height) else 1000.0)
					high = maxf(high, height if is_finite(height) else 2000.0)
			var crowd := 0
			for z in range(-4, 9):
				for x in range(-8, 5):
					var cell := Vector2i(floori(middle.x) + x, floori(middle.z) + z)
					crowd += int(not view.terrain.standing_in(cell).is_empty() or not view.land.standing_in(cell).is_empty())
			var off := high - low + 0.3 * crowd + 0.002 * Vector2(dx, dz).length()
			if off < least:
				least = off
				best = middle
	return best


func _on(at: Vector3) -> Vector3:
	return Vector3(at.x, view.terrain.height(at), at.z)


func _look(at: Vector3, distance: float, pitch: float, height: float) -> void:
	view.camera.look = at + Vector3.UP * (height - 0.35)
	view.camera.distance = distance
	view.camera.yaw = -45.0
	view.camera.pitch = pitch
	view.camera.follow(view.camera.look, 0.0)
	view.terrain.show_around(at, view.player.position)


## One row a tick: {phase, start, ticks, at, heading}, `along` where it begins.
func _ticks(body: Node3D, script: Array, from: Vector3, heading: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var at := from
	for part: Array in script:
		var ticks: int = part[1]
		if part[0] == "notice":
			if not body._row.has("notice"):
				continue
			ticks = roundi(body._window(body._row.notice).y * TPS)
		var start := out.size()
		for i in ticks:
			heading += (float(part[3]) if part.size() > 3 else 0.0) / TPS
			var way: float = heading + (float(part[4]) if part.size() > 4 else 0.0)
			if part[0] == "move":
				at += Vector3(sin(way), 0.0, cos(way)) * float(part[2]) / TPS
			out.append({"phase": part[0], "start": start, "ticks": ticks, "at": at, "heading": heading})
	return out


func _show(body: Node3D, rows: Array[Dictionary], clock: float, sway: StruckSway) -> void:
	var tick := mini(floori(clock + 0.0001), rows.size() - 1)
	var row := rows[tick]
	var timed: bool = not row.phase in ["idle", "move"]
	var span: float = body.fall_seconds if row.phase == "fallen" else row.ticks / TPS
	var held := HELD / TPS if row.phase == "hurt" else 0.0
	var into: float = (clock - row.start) / TPS
	if sway != null:
		sway.look({"phase": row.phase, "phase_start_tick": row.start, "phase_end_tick": row.start + row.ticks}, clock, TPS)
	body.struck = sway
	body.present(_on(row.at), {"phase": row.phase, "heading": row.heading, "phase_start_tick": row.start,
			"phase_end_tick": row.start + row.ticks if timed and row.phase != "fallen" else 0},
			clampf((into - held) / (span - held), 0.0, 1.0) if timed else 0.0, span if timed else 0.0, clock / TPS,
			{"push": Vector3(-0.8, 0.0, -0.3).normalized()})


func _blow(turn: float) -> Blow:
	var blow := Blow.new()
	blow.toward = Vector3.BACK.rotated(Vector3.UP, turn)
	blow.motion = (blow.toward * 0.6 + blow.toward.cross(Vector3.UP) * 0.7 + Vector3.DOWN * 0.4).normalized()
	blow.at = Vector3.UP * 0.4 - blow.toward * 0.2
	blow.force = 1.1
	return blow


func _round(kinds: PackedStringArray) -> String:
	var film := Film.new(FPS, false, "/out/round_%s.mp4" % "_".join(kinds))
	view.player.visible = true
	view.player.position = _on(_spot)
	view.player.rotation.y = RIGHT - PI * 0.5
	# Their middle lies on the camera's side of the protagonist.
	var middle := _spot + Vector3(sin(RIGHT - PI * 0.5), 0.0, cos(RIGHT - PI * 0.5)) * 0.6
	for distance: float in [6.9, PLAY]:
		for angle: float in ROUND:
			var bodies: Array[Node3D] = []
			var rows := []
			for i in kinds.size():
				var body: Node3D = Creature.new(kinds[i], 3 + i)
				view.add_child(body)
				bodies.append(body)
				# About the protagonist, on the side the camera sees.
				var out := RIGHT - PI * 0.5 + TAU / 4.5 * (i - 0.5 * (kinds.size() - 1))
				var told := LegsBody.turned("windup", angle * (1.0 if i % 2 == 0 else -1.0), RATE).slice(0, CUT)
				var off: float = out + PI - told[-1].heading
				for row in told:
					row.at = _spot + Vector3(sin(out), 0.0, cos(out)) * 1.5
					row.heading += off
				rows.append(told)
			for frame in floori(CUT * FPS / TPS):
				for i in bodies.size():
					_show(bodies[i], rows[i], frame * TPS / FPS, null)
				_look(middle, distance, 39.0, 0.35)
				view.terrain.run_wind(1.0 / FPS)
				await RenderingServer.frame_post_draw
				film.add(root.get_texture().get_image())
			for body in bodies:
				body.free()
	return film.finish()


func _film(name: String, how: String) -> String:
	if name == "round":
		return await _round(how.split(","))
	var kinds := PackedStringArray([name])
	if name == "beside":
		kinds = how.split(",")
	elif name == "rule":
		kinds = [how, how]
	var script: Array = {"beside": BESIDE, "rule": PLAIN}.get(name, {"turns": TURNS, "fall": FALLS}.get(how, SHOWN))
	var across := Vector3(sin(RIGHT), 0.0, cos(RIGHT))
	var toward := Vector3(sin(RIGHT - PI * 0.5), 0.0, cos(RIGHT - PI * 0.5))
	var heading := RIGHT - FACING if name != "rule" else RIGHT - 0.25
	var way := Vector3(sin(heading), 0.0, cos(heading))
	var bodies: Array[Node3D] = []
	var rows := []
	var sways: Array[StruckSway] = []
	for i in kinds.size():
		var kind := kinds[i]
		var row := Bodies.row(kind)
		if name == "rule" and i == 1:
			row = LegsBody.row(kind)
		var body: Node3D = Creature.new(kind, 3 + i, row)
		view.add_child(body)
		bodies.append(body)
		var from := _spot
		if kinds.size() > 1:
			from += toward * (i - 0.5 * (kinds.size() - 1)) * -1.6 - across * (0.9 if name == "beside" else 1.9) + across * 0.5 * i
		elif how == "turns":
			from -= way * 2.2
		else:
			from -= way * 1.35
		# Several do not all do the same at once.
		var told: Array = script.duplicate(true)
		if name == "beside":
			told[0][1] += 26 * i
		rows.append(_ticks(body, told, from, heading))
		sways.append(StruckSway.new())
	var last: Dictionary = rows[0][-1]
	for i in rows[0].size():
		var row: Dictionary = rows[0][i]
		if row.phase == "hurt" and row.start == i:
			sways[0].take(i, _blow(heading + PI * 0.9), 1.0)
			sways[0].stop(i, HELD)
	view.player.visible = how != "turns"
	view.player.position = _on((last.at as Vector3) + way * 0.98) if kinds.size() == 1 else _on(_spot - across * 2.4 - toward * 0.4)
	view.player.rotation.y = heading + PI if kinds.size() == 1 else RIGHT - 1.2
	if name == "rule":
		view.player.visible = false
	var film := Film.new(FPS, false, "/out/%s_%s.mp4" % [name, how.replace(",", "_")])
	var seen := Vector3.INF
	var ticks := 0
	for row: Array in rows:
		ticks = maxi(ticks, row.size())
	for frame in floori(ticks * FPS / TPS):
		var clock := frame * TPS / FPS
		for i in bodies.size():
			_show(bodies[i], rows[i], clock, sways[i])
		var middle := _spot
		if how in ["near", "turns", "fall"]:
			seen = bodies[0].position if not seen.is_finite() else seen.lerp(bodies[0].position, 0.08)
			middle = seen
		_look(middle, {"near": NEAR, "turns": NEAR, "fall": 3.4}.get(how, PLAY if name != "rule" else 9.0), 39.0 if how == "play" else 33.0, 0.45)
		view.terrain.run_wind(1.0 / FPS)
		await RenderingServer.frame_post_draw
		film.add(root.get_texture().get_image())
	for body in bodies:
		body.free()
	return film.finish()
