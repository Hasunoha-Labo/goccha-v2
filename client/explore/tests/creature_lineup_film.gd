extends SceneTree
## Offscreen film of creature bodies side by side on the game's own ground, in its light and
## from its camera's angle, with the hero for scale: idle, a walk over real ground at the pace
## of each body's own clip, then attacks, wind-up and strike, at full speed and slowed down.
## Every pose goes through CreatureFigure.present(), as the fight view calls it. The bodies are
## set here by hand: no world holds these creatures, so nothing is hit and nothing sounds. The
## attack takes the iron beetle's times (content/enemies/enemies.json) for every kind, since a
## kind the world does not hold has none. Arguments after `--`:
##   kinds=a,b      rows of creature_bodies.gd to film, left to right; all of them if left out
##   take=line|each all together, or one after another close up
##   turn=90        which way the bodies face and walk, in degrees: 0 shows their front and one
##                  side, 90 (away to the right) and -90 the others
##   pace=1.7       the walk's speed [m/s] in place of each clip's own
##   walk=1.2       how much ground the walk covers [m]
##   distance=15.5  how far off the camera stands [m]: 15.5 is where the game starts it
##   names=甲虫,…   what to call the bodies in the picture, in the order of `kinds`
##   part=1/3       only every third frame, from the first, each as a PNG: a long film is drawn
##                  by several runs side by side, whose frames then go into one folder
## Writes the film as film.gd does and /out/log.tsv, one line a frame and body with what is
## shown. Through tools/offscreen/run.sh.

const Driver := preload("res://explore/tests/driver.gd")
const Film := preload("res://explore/tests/film.gd")
const Creature := preload("res://actor/creature_figure.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const EnemyRecord := preload("res://actor/tests/enemy_record.gd")
const FONT := preload("res://assets/MPLUSRounded1c-Medium.ttf")
const FPS := 30
const TICK := 1.0 / 64.0
## The iron beetle's wind-up, strike and recovery [ticks].
const ATTACK := {"windup": 48, "strike": 6, "recover": 44}
## Metres between two bodies across the picture.
const APART := 1.7
const SLOW := 0.25

var drive: Driver
var view: Node3D
var bodies: Array[Creature] = []
var places: Array[Vector3] = []
var _title: Label
var _names: Array[Label] = []
var _log: FileAccess
var _clock := 0.0
var _shots := 0
var _film: Film
var _part := 0
## Facing world +Z (0), a body is seen from its front and side by the game's camera, turned -45.
var _heading := 0.0
var _pace := 0.0
var _far := 0.0
var _distance := 0.0
var _called := PackedStringArray()
var _parts := 1


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var asked := {"kinds": ",".join(Bodies.ROWS.keys()), "take": "line", "part": "1/1", "turn": "0", "pace": "0", "walk": "1.2", "distance": "0", "names": ""}
	for word in OS.get_cmdline_user_args():
		if word.contains("="):
			asked[word.get_slice("=", 0)] = word.get_slice("=", 1)
	var kinds: PackedStringArray = asked.kinds.split(",")
	_heading = deg_to_rad(float(asked.turn))
	_pace = float(asked.pace)
	_far = float(asked.walk)
	_distance = float(asked.distance)
	_called = (asked.names as String).split(",", false)
	_part = int(asked.part.get_slice("/", 0)) - 1
	_parts = int(asked.part.get_slice("/", 1))
	var failure: String = "" if _part >= 0 and _part < _parts else "expected part=1/3, not " + asked.part
	for kind in kinds:
		if not Bodies.has(kind):
			failure = "no body for " + kind
	if asked.take not in ["line", "each"]:
		failure = "expected take=line or take=each, not " + asked.take
	if failure == "":
		_film = Film.new(FPS, _parts > 1)
		_log = FileAccess.open("/out/log.tsv", FileAccess.WRITE)
		_log.store_line("frame\tkind\tphase\tprogress\tclip\tat\tx\tz")
		view = load(Driver.SCENE).instantiate()
		root.add_child(view)
		view.set_process(false)
		drive = Driver.new(self, null, null, view)
		drive.frame(0.0)
		_stage(kinds, asked.take == "line")
		if asked.take == "line":
			await _film_line()
		else:
			for i in bodies.size():
				await _film_one(i)
		failure = _film.finish()
		await drive.dispose()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("video frames: %d at %d fps, of which part %d/%d" % [_shots, FPS, _part + 1, _parts])
	print("GOCCHA_CREATURE_LINEUP_FILM_OK")
	quit()


## Clears the picture of everything but the ground, the hero and the bodies, and stands them
## in a line across it where the ground near the start is most level.
func _stage(kinds: PackedStringArray, hero: bool) -> void:
	for part: Node in [view.get_node("Hud"), view.land, view.objects, view.combat]:
		part.visible = false
	var layer := CanvasLayer.new()
	view.add_child(layer)
	_title = _caption(layer, 26)
	var line := kinds.size() + int(hero)
	var from := _open_ground(line)
	for i in line:
		var at := from + _across() * APART * (i - (line - 1) / 2.0)
		if hero and i == 0:
			view.player.position = _on_ground(at)
			view.player.rotation.y = _heading + PI
			continue
		var body := Creature.new(kinds[bodies.size()], bodies.size())
		view.add_child(body)
		bodies.append(body)
		places.append(at)
		_names.append(_caption(layer, 18))
		_names[-1].text = _called[bodies.size() - 1] if bodies.size() <= _called.size() else body.kind
	if not hero:
		view.player.visible = false


static func _caption(layer: CanvasLayer, size: int) -> Label:
	var label := Label.new()
	label.add_theme_font_override("font", FONT)
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 8)
	label.position = Vector2(24, 18)
	layer.add_child(label)
	return label


func _across() -> Vector3:
	return Vector3(view.camera.global_basis.x.x, 0.0, view.camera.global_basis.x.z).normalized()


func _ahead() -> Vector3:
	return Vector3(sin(_heading), 0.0, cos(_heading))


func _on_ground(at: Vector3) -> Vector3:
	return Vector3(at.x, view.terrain.height(at), at.z)


## The middle of the most level line of `count` bodies, with room to walk and nothing standing
## in the way, close enough to the start for the land to be known.
func _open_ground(count: int) -> Vector3:
	var start: Vector3 = view.port.player_point()
	var best := start
	var least := INF
	for dz in range(-6, 7):
		for dx in range(-6, 7):
			var middle := start + Vector3(dx, 0, dz)
			var low := INF
			var high := -INF
			for i in range(-1, count + 1):
				for step in ceili(_far / 0.5) + 3:
					var at := middle + _across() * APART * (i - (count - 1) / 2.0) + _ahead() * (step * 0.5 - 0.5)
					var cell := Vector2i(floori(at.x), floori(at.z))
					var height: float = view.terrain.height(at)
					if not is_finite(height) or not view.terrain.standing_in(cell).is_empty():
						height = 100.0 * (1 + i + step)
					low = minf(low, height)
					high = maxf(high, height)
			if high - low + 0.001 * Vector2(dx, dz).length() < least:
				least = high - low + 0.001 * Vector2(dx, dz).length()
				best = middle
	print("ground: %s, %.3f m from level" % [best, least])
	return best


func _film_line() -> void:
	var all := range(bodies.size())
	var middle: Vector3 = view.player.position
	for at in places:
		middle += at
	_look(middle / (places.size() + 1.0) + _ahead() * _far / 2.0, 7.0 + 1.5 * bodies.size())
	await _idle(all, 3.0)
	await _walk(all)
	await _idle(all, 0.6)
	for again in 2:
		await _attack(all, 1.0)
		await _idle(all, 0.5)
	await _attack(all, SLOW)
	await _idle(all, 0.5)


func _film_one(i: int) -> void:
	for other in bodies.size():
		bodies[other].visible = other == i
		_names[other].visible = other == i
	_look(places[i] + _ahead() * _far / 2.0, 6.0)
	await _idle([i], 1.0)
	await _walk([i])
	_look(places[i], 5.0)
	await _idle([i], 0.3)
	await _attack([i], 1.0)
	await _idle([i], 0.3)
	await _attack([i], 0.5)
	await _idle([i], 0.3)


func _look(at: Vector3, distance: float) -> void:
	view.camera.attached = false
	view.camera.look = _on_ground(at)
	view.camera.distance = _distance if _distance > 0.0 else distance
	view.camera.follow(view.camera.look, 0.0)
	view.terrain.show_around(view.camera.look, view.player.position)


func _idle(which: Array, seconds: float) -> void:
	for frame in int(seconds * FPS):
		_clock += 1.0 / FPS
		for i in which:
			_show(i, "idle", 0.0, 0.0)
		await _shoot("待機", which)


## Everyone walks the same ground, each at the pace its clip was drawn for, and waits there.
func _walk(which: Array) -> void:
	var from := places.duplicate()
	var left := _far
	while left > 0.0:
		_clock += 1.0 / FPS
		left = 0.0
		for i: int in which:
			var row := Bodies.row(bodies[i].kind)
			var pace: float = _pace if _pace > 0.0 else row.move_stride_m * row.stride_cycles / bodies[i].meta.entry(row.move).duration_sec
			var covered: float = _ahead().dot(places[i] - from[i])
			var gone := minf(covered + pace / FPS, _far)
			var moving := covered < _far - 0.0001
			places[i] = from[i] + _ahead() * gone
			_show(i, "move" if moving else "idle", 0.0, 0.0)
			left = maxf(left, _far - gone)
		await _shoot("移動", which)


func _attack(which: Array, speed: float) -> void:
	var ticks := 0.0
	var whole: int = ATTACK.windup + ATTACK.strike + ATTACK.recover
	var slowed := "" if speed == 1.0 else "（%d分の1の速さ）" % roundi(1.0 / speed)
	while ticks < whole:
		var phase := "windup"
		var into := ticks
		for each: String in ATTACK:
			phase = each
			if into < ATTACK[each]:
				break
			into -= ATTACK[each]
		for i in which:
			_show(i, phase, into / ATTACK[phase], ATTACK[phase] * TICK)
		await _shoot({"windup": "攻撃：構え", "strike": "攻撃：打撃", "recover": "攻撃：戻り"}[phase] + slowed, which)
		_clock += speed / FPS
		ticks += speed / FPS / TICK


func _show(i: int, phase: String, progress: float, span: float) -> void:
	bodies[i].present(_on_ground(places[i]), EnemyRecord.told({"phase": phase, "heading": _heading}, bodies[i].kind), progress, span, _clock)
	var shown: Dictionary = bodies[i].observe()
	_log.store_line("%d\t%s\t%s\t%.3f\t%s\t%.3f\t%.3f\t%.3f" % [_shots + 1, bodies[i].kind, phase, progress, shown.clip, shown.at,
		places[i].x, places[i].z])


func _shoot(title: String, which: Array) -> void:
	_shots += 1
	if (_shots - 1) % _parts != _part:
		return
	_title.text = title
	for i in which:
		var at: Vector2 = view.camera.unproject_position(_on_ground(places[i]))
		_names[i].position = at + Vector2(-_names[i].size.x / 2.0, 640.0 / view.camera.distance)
	await RenderingServer.frame_post_draw
	_film.add(root.get_texture().get_image(), _shots)
