extends SceneTree
## Offscreen films of the #423 animated monsters (frost_golem, thorn_spriggan, steppe_harpy) on
## the game's own ground, in its light and through its camera, posed as the combat view poses them,
## one step of the world a tick. Sequences idle, notice, walk, stop, run, attack, struck and fall
## within <= 9 seconds.
##
##   bash tools/offscreen/run.sh build/monsters-moves res://explore/tests/monsters_moves_film.gd -- \
##       frost_golem:near frost_golem:play thorn_spriggan:near thorn_spriggan:play steppe_harpy:near steppe_harpy:play

const Driver := preload("res://explore/tests/driver.gd")
const Film := preload("res://explore/tests/film.gd")
const Daylight := preload("res://explore/daylight.gd")
const Creature := preload("res://actor/creature_figure.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const StruckSway := preload("res://actor/struck_sway.gd")
const Blow := preload("res://actor/fall_blow.gd")

const TPS := 64.0
const FPS := 30
const PLAY := 15.5
const NEAR := 5.2
const RIGHT := PI / 4.0
const FACING := 0.48
const HELD := 4

## Walk and run speeds [m/s] chosen per body's authored walk/run gait bands.
const PACES := {
	"frost_golem": Vector2(0.43, 0.85),
	"thorn_spriggan": Vector2(0.71, 1.63),
	"steppe_harpy": Vector2(0.77, 1.73),
}
const HERO_GAP := {
	"frost_golem": 1.38,
	"thorn_spriggan": 1.25,
	"steppe_harpy": 1.18,
}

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
	for arg: String in OS.get_cmdline_user_args():
		if arg.contains(":") and failure == "":
			failure = await _film(arg.get_slice(":", 0), arg.get_slice(":", 1))
	if failure != "":
		push_error(failure)
		quit(1)
		return
	await drive.dispose()
	print("GOCCHA_MONSTERS_MOVES_FILM_OK")
	quit()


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
	view.camera.look = at + Vector3.UP * (height - 0.25)
	view.camera.distance = distance
	view.camera.yaw = -45.0
	view.camera.pitch = pitch
	view.camera.follow(view.camera.look, 0.0)
	view.terrain.show_around(at, view.player.position)


func _script_for(kind: String) -> Array:
	var pace: Vector2 = PACES.get(kind, Vector2(0.65, 1.5))
	return [
		["idle", 22],
		["notice", 0],
		["move", 64, pace.x],
		["idle", 14],
		["move", 48, pace.y],
		["windup", 44],
		["strike", 8],
		["recover", 42],
		["idle", 8],
		["hurt", 12],
		["idle", 16],
		["hurt", 6],
		["fallen", 136],
	]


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
			if part[0] == "move":
				at += Vector3(sin(heading), 0.0, cos(heading)) * float(part[2]) / TPS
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
	body.present(_on(row.at), {
		"phase": row.phase, "heading": row.heading, "phase_start_tick": row.start,
		"phase_end_tick": row.start + row.ticks if timed and row.phase != "fallen" else 0,
	}, clampf((into - held) / (span - held), 0.0, 1.0) if timed else 0.0,
			span if timed else 0.0, clock / TPS, {"push": Vector3(-0.8, 0.0, -0.3).normalized()})


func _blow(turn: float) -> Blow:
	var blow := Blow.new()
	blow.toward = Vector3.BACK.rotated(Vector3.UP, turn)
	blow.motion = (blow.toward * 0.6 + blow.toward.cross(Vector3.UP) * 0.7 + Vector3.DOWN * 0.4).normalized()
	blow.at = Vector3.UP * 0.55 - blow.toward * 0.2
	blow.force = 1.15
	return blow


func _film(kind: String, how: String) -> String:
	var row := Bodies.row(kind)
	var body: Node3D = Creature.new(kind, 3, row)
	view.add_child(body)
	var heading := RIGHT - FACING
	var way := Vector3(sin(heading), 0.0, cos(heading))
	var script := _script_for(kind)
	# Compute total travel so the creature stays centered around _spot.
	var probe := _ticks(body, script, Vector3.ZERO, heading)
	var travel: Vector3 = probe[-1].at
	var from := _spot - travel * 0.52
	var rows := _ticks(body, script, from, heading)
	var sway := StruckSway.new()
	for i in rows.size():
		var r: Dictionary = rows[i]
		if r.phase == "hurt" and r.start == i:
			sway.take(i, _blow(heading + PI * 0.9), 1.0)
			sway.stop(i, HELD)
	view.player.visible = true
	var gap: float = HERO_GAP.get(kind, 1.1)
	view.player.position = _on((rows[-1].at as Vector3) + way * gap)
	view.player.rotation.y = heading + PI
	var film := Film.new(FPS, false, "/out/%s_%s.mp4" % [kind, how])
	var seen := Vector3.INF
	var ticks := rows.size()
	var frames := floori(ticks * FPS / TPS)
	for frame in frames:
		var clock := frame * TPS / FPS
		_show(body, rows, clock, sway)
		var middle := _spot
		if how == "near":
			seen = body.position if not seen.is_finite() else seen.lerp(body.position, 0.14)
			middle = seen
		_look(middle, NEAR if how == "near" else PLAY, 27.0 if how == "near" else 39.0, 0.65 if how == "near" else 0.50)
		view.terrain.run_wind(1.0 / FPS)
		await RenderingServer.frame_post_draw
		film.add(root.get_texture().get_image())
	body.free()
	return film.finish()
