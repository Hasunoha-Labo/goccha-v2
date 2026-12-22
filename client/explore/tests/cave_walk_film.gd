extends SceneTree
## Offscreen film of the walk the owner judged the cave walls on (#118): from the camp to the
## first entrance with nothing drawn on the way, one turn of the camera while standing, then the
## same five legs into land not yet seen. Nothing in it asks for a wall to be lowered, so the
## same script films, and measures, builds with and without them.
## Through tools/offscreen/run.sh. To film, before `--`: --write-movie /out/walk.avi --fixed-fps 30.
## To measure, before `--`: --fixed-fps 30, and after it: --cost. Every fifth frame of the walk
## below is then rendered, and /out/cost.json holds what one took: `cpu_ms`, all threads of the
## process with the software renderer, which other work on the host disturbs less than `wall_ms`;
## and `tick_ms`, the view's own work, over every frame.
## `--place <kind>` below ground dresses the walls as another kind of place would.

const SCENE := "res://explore/explore.tscn"
const UNIT := GocchaExplore.UNITS_PER_TILE
const DT := 1.0 / 30.0
## Where the approved walk went. Fixed, so that builds that see further walk the same way.
const LEGS: Array[Vector2] = [Vector2(13.5, 18.5), Vector2(11.5, 12.5), Vector2(4.5, 16.5), Vector2(6.5, 9.5), Vector2(4.5, 2.5)]
## Kernel clock ticks to milliseconds, for /proc/self/stat.
const JIFFY_MS := 10.0
const RENDERED_EVERY := 5

var view: Node3D
var port: RefCounted
var failure := ""
var _start := 0
var _measuring := false
var _ticks := PackedInt64Array()
var _rendered := 0
var _cpu := 0.0
var _wall := 0.0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	view = load(SCENE).instantiate()
	view.get_node("JourneySave").path = DirAccess.create_temp("film").get_current_dir().path_join("journey")
	root.add_child(view)
	current_scene = view
	view.set_process(false)
	port = view.port
	_start = Engine.get_process_frames()
	await _wait(2)
	_tap(KEY_C)
	await _descend()
	if failure == "":
		await _walk()
	await view.close()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_CAVE_WALK_FILM_OK")
	quit()


## Fells the creature on the road bare-handed and takes the first stairs down.
func _descend() -> void:
	RenderingServer.render_loop_enabled = false
	for i in 900:
		var gap := Vector2(port.objects.combatants[1].position) / UNIT - _here()
		if gap.length() < 1.5:
			break
		if i % 15 == 0:
			_order(_here() + gap - gap.normalized())
		await _wait(1)
	_order(_here())
	for i in 1500:
		var rows: Array = port.objects.combatants
		if rows[0].phase == "fallen" or rows[1].phase == "fallen":
			break
		if i % 8 == 0:
			_tap(KEY_J)
		await _wait(1)
	if port.objects.combatants[0].phase == "fallen":
		failure = "the traveller fell on the road"
		return
	await _travel(Vector2(_here().x, port.landmark_point().z + 4.0), 400)
	var gate := Vector2.INF
	for i in 60:
		for entity: Dictionary in port.snapshot.entities:
			if entity.visible and entity.kind == "dungeon_entrance":
				gate = Vector2(entity.position) / UNIT
				_mark("entrance %s" % [entity.get("entrance_kind", "?")])
		if gate.is_finite():
			break
		await _wait(1)
	# The approved film looked for the entrance for this long.
	await _wait(59)
	if not gate.is_finite():
		failure = "no entrance in sight from the road's end"
		return
	await _travel(gate, 600)
	_stairs_down()
	var place := _argument("--place")
	if place != "":
		view.terrain.cave.dress(place)
		for key: Vector2i in view.terrain._chunks.keys():
			view.terrain._rebuild(key)
	await _wait(2)
	if port.stairs.return_at == null:
		failure = "did not descend"
	RenderingServer.render_loop_enabled = true


func _walk() -> void:
	_mark("below at %s" % _here())
	_measuring = OS.get_cmdline_user_args().has("--cost")
	await _wait(30)
	for leg in LEGS.size():
		_mark("leg %d to %s" % [leg, LEGS[leg]])
		await _travel(LEGS[leg], 220)
		await _wait(10)
		if leg == 1:
			_mark("standing, camera turning")
			for i in 120:
				view.camera.yaw -= 3.0
				await _wait(1)
			_mark("turned")
	_mark("walked, %d cells known" % port.known_land().size())
	if _measuring:
		_measuring = false
		_ticks.sort()
		var total := 0
		for spent in _ticks:
			total += spent
		var cost := JSON.stringify({"frames": _ticks.size(), "rendered": _rendered,
			"cpu_ms": _cpu / _rendered, "wall_ms": _wall / _rendered,
			"tick_ms": total / 1000.0 / _ticks.size(), "tick_p99_ms": _ticks[_ticks.size() * 99 / 100] / 1000.0,
			"tick_max_ms": _ticks[-1] / 1000.0})
		print("COST ", cost)
		FileAccess.open("/out/cost.json", FileAccess.WRITE).store_string(cost)


## User and system time of this process so far.
static func _cpu_ms() -> float:
	# A file of /proc has no length to read it by.
	var fields := FileAccess.open("/proc/self/stat", FileAccess.READ).get_line().get_slice(") ", 1).split(" ")
	return (int(fields[11]) + int(fields[12])) * JIFFY_MS


static func _argument(name: String) -> String:
	var args := OS.get_cmdline_user_args()
	var at := args.find(name)
	return args[at + 1] if at >= 0 and at + 1 < args.size() else ""


func _mark(text: String) -> void:
	var frame := Engine.get_process_frames() - _start
	print("MARK %05d %.2fs %s" % [frame, frame * DT, text])


func _wait(frames: int) -> void:
	for i in frames:
		if not _measuring:
			await process_frame
			view.tick(DT)
			continue
		var shown := _ticks.size() % RENDERED_EVERY == 0
		RenderingServer.render_loop_enabled = shown
		var cpu := _cpu_ms()
		var clock := Time.get_ticks_usec()
		view.tick(DT)
		_ticks.append(Time.get_ticks_usec() - clock)
		await process_frame
		if shown:
			_rendered += 1
			_cpu += _cpu_ms() - cpu
			_wall += (Time.get_ticks_usec() - clock) / 1000.0


func _here() -> Vector2:
	return Vector2(view.player.position.x, view.player.position.z)


## A travel order, as a left click on the ground gives.
func _order(goal: Vector2) -> bool:
	return port.move_to(view.land.on_ground(Vector3(goal.x, 0.0, goal.y), Vector3(goal.x, view.player.position.y, goal.y)))


func _travel(goal: Vector2, limit: int) -> void:
	if not _order(goal):
		_mark("travel to %s refused: %s" % [goal, port.last_refusal])
		return
	await _wait(1)
	for i in limit:
		if port.snapshot.player.destination == null:
			return
		await _wait(1)


func _tap(code: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = code
		event.pressed = pressed
		root.push_input(event)


func _stairs_down() -> void:
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.physical_keycode = KEY_PERIOD
		key.shift_pressed = true
		key.unicode = 62
		key.pressed = pressed
		root.push_input(key)
