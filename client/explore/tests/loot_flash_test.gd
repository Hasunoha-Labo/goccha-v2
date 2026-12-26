extends SceneTree
## The start with its first opponent in an armour, felled with real attacks: the one drop the world
## reports lies there and is rimmed at once, once and never again, then taken from beside it
## with one G.
## tools/offscreen/run.sh also runs this with --capture for visual inspection.
## just pixels:

const Driver := preload("res://explore/tests/driver.gd")
const CladBeetle := preload("res://explore/tests/clad_beetle.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const DrawnObjects := preload("res://explore/tests/drawn_objects.gd")
const Cover := preload("res://explore/tests/drawn_cover.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const FIGHT_TICKS := 1200

var drive: Driver


func _initialize() -> void:
	Engine.max_fps = 60
	_run.call_deferred()


func _run() -> void:
	await CaseRunner.run(self, [_the_fallen_opponents_armour_is_lit_once], _close,
			func(ran: int) -> String:
				if OS.get_cmdline_user_args().has("--capture"):
					print("GOCCHA_LOOT_FLASH_TEST_OK")
				return "loot flash: %d cases" % ran)


func _close() -> void:
	if drive != null:
		await drive.dispose()
	drive = null


func _start() -> void:
	await _close()
	var view: Node3D = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	# Rims age by hand here, so a captured frame does not shorten them.
	view.objects.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)


## Fights the first opponent to its fall. Returns its row and the one item that fell from it,
## or why not.
func _fell() -> Dictionary:
	var port: RefCounted = drive.view.port
	var objects: Node3D = drive.view.objects
	var dt: float = 1.0 / port.ticks_per_second()
	var floor_before := _floor(port)
	var body := {}
	var hidden := 0
	for i in FIGHT_TICKS:
		var me := {}
		var foe := {}
		for row: Dictionary in port.objects.combatants:
			if row.observed_id == 0:
				me = row
			elif foe.is_empty():
				foe = row
		# A gatepost hides it for a moment on the way to it.
		hidden = hidden + 1 if foe.is_empty() else 0
		if hidden > port.ticks_per_second():
			return {"failure": "no opponent in sight at tick %d" % port.snapshot.tick}
		if hidden > 0:
			drive.frame(dt)
			continue
		if foe.phase == "fallen":
			body = foe
			break
		if not objects._flashes.is_empty() or not objects._pending.is_empty():
			return {"failure": "a drop was lit before the opponent fell"}
		var answer: String = port.query_attack(foe.observed_id)
		if answer == "out_of_reach" and foe.phase != "windup":
			port.set_move(Vector2(foe.position - me.position).normalized())
		else:
			port.set_move(Vector2.ZERO)
			if answer == "":
				port.attack(foe.observed_id)
		drive.frame(dt)
	port.set_move(Vector2.ZERO)
	if body.is_empty():
		return {"failure": "the opponent stood after %d ticks" % FIGHT_TICKS}
	var loot: Array = _floor(port).filter(func(id: int) -> bool: return id not in floor_before)
	if loot.size() != 1:
		return {"failure": "expected one drop, got %s" % [loot]}
	return {"failure": "", "body": body, "loot": loot}


func _the_fallen_opponents_armour_is_lit_once() -> String:
	var dir := DirAccess.create_temp("lit")
	var clad := CladBeetle.put(dir.get_current_dir())
	if clad != "":
		return clad
	await _start()
	var view := drive.view
	var port: RefCounted = view.port
	var objects: Node3D = view.objects
	var dt: float = 1.0 / port.ticks_per_second()
	var rows: Array = port.objects.combatants
	if rows.size() > 1:
		drive.face(Vector2(rows[1].position - rows[0].position))
	var fall := _fell()
	if fall.failure != "":
		return fall.failure
	var body: Dictionary = fall.body
	var loot: Array = fall.loot
	drive.frame(dt)
	if objects._flashes.keys() != loot:
		return "the drop %s lit %s" % [loot, objects._flashes.keys()]
	print("loot %d: pick_up '%s', rimmed %s" % [loot[0], port.query_pick_up(loot[0]), objects.rimmed()])
	if not _lies(loot[0]):
		return "the loot does not lie where it fell"
	if objects.rimmed() != loot:
		return "the drop %s is not rimmed in view: %s" % [loot, objects.rimmed()]
	var problem := DrawnObjects.check(view)
	if problem != "":
		return problem
	if not await _still("loot_flash_dropped"):
		return "could not capture"
	objects.advance(objects.FLASH_SECONDS - 0.1)
	drive.frame(dt)
	if objects.rimmed() != loot:
		return "the rim went out early: %s" % [objects.rimmed()]
	objects.advance(0.2)
	# Long enough for the body to turn over and come to rest.
	var fallen: Node3D = view.combat.creatures[body.observed_id]
	for i in maxi(30, ceili(fallen.fall_seconds / dt)):
		drive.frame(dt)
		if objects.rimmed() != [] or not objects._flashes.is_empty():
			return "the drop was lit again %d ticks later" % i
	# The body has come to rest by now, and it must not lie over what it left.
	print("loot at %s, body at %s" % [_row(port.objects.items, loot[0]).position, body.position])
	var item: MeshInstance3D = objects._markers[loot[0]].get_node("Body/Model")
	var seen := await _cover("default", item, fallen)
	if seen.failure != "":
		return seen.failure
	if seen.share > 0.5:
		return "the fallen body hides the loot"
	if not await _still("loot_flash_after"):
		return "could not capture"
	# The same rest from the opposite side, reported only.
	_turn_round()
	seen = await _cover("behind", item, fallen)
	if seen.failure != "":
		return seen.failure
	if not await _still("loot_rest_behind"):
		return "could not capture"
	var problem_behind := await _found_behind(loot)
	if problem_behind != "":
		return problem_behind
	_turn_round()
	return await _taken_once(loot[0])


func _lies(id: int) -> bool:
	return drive.view.objects._markers[id].get_node("Body/Model").is_visible_in_tree()


## Turns the camera half way round, as a right-drag does.
func _turn_round() -> void:
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(180.0 / Driver.DEGREES_PER_PIXEL, 0))
	drive.frame(0.0)


## Alt tells the loot in reach from the body in front of it, and rims nothing else gold. A captured
## run also counts the gold it adds to the picture: the rim is cut where the body is nearer, so
## it need only be a fifth of the 270 or so pixels it has in the clear.
func _found_behind(loot: Array) -> String:
	if drive.view.port.query_pick_up(loot[0]) != "":
		return "the loot behind the body is out of reach"
	var capture := OS.get_cmdline_user_args().has("--capture")
	var before := _gold() if capture else 0
	drive.hold(KEY_ALT, true)
	drive.frame(0.0)
	var pale: Array = drive.view.objects.rimmed(true)
	var lit: Array = drive.view.objects.rimmed().filter(func(id: int) -> bool: return not id in pale)
	var shot := await _still("loot_rest_behind_alt")
	var added := _gold() - before if capture else 0
	drive.hold(KEY_ALT, false)
	drive.frame(0.0)
	if lit != loot or not shot:
		return "behind the body Alt rims %s gold, not %s" % [lit, loot]
	if not drive.view.objects.rimmed().is_empty():
		return "the rim behind the body outlived Alt"
	if capture:
		print("Alt behind the body adds %d gold pixels" % added)
		if added < 54:
			return "the rim behind the body cannot be seen"
	return ""


## Pixels of the last picture in the rim's gold; the selection ring has some too.
func _gold() -> int:
	var image := root.get_texture().get_image()
	var count := 0
	for y in image.get_height():
		for x in image.get_width():
			var colour := image.get_pixel(x, y)
			if colour.r > 0.8 and colour.g > 0.76 and colour.b < 0.65:
				count += 1
	return count


## How much of the item's whole silhouette `body` hides from the camera. A captured run also
## counts the item's pixels in the picture, with the body and without it, and the two must agree.
## The body is skinned, so its triangles are taken as posed, not at rest.
func _cover(label: String, item: MeshInstance3D, body: Node3D) -> Dictionary:
	var seen := Cover.hidden(Cover.drawn(item), Cover.drawn(body, Probe.triangles(body.skeleton)), drive.view.camera)
	print("covered from %s: %.3f, %d of %d pixels" % [label, seen.share, seen.hidden, seen.pixels])
	seen.failure = ""
	if not OS.get_cmdline_user_args().has("--capture"):
		return seen
	var paint := StandardMaterial3D.new()
	paint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	paint.albedo_color = Color.MAGENTA
	var own := item.material_override
	item.material_override = paint
	var shown := await _painted("loot_cover_%s" % label)
	body.visible = false
	var whole := await _painted("loot_cover_%s_alone" % label)
	body.visible = true
	item.material_override = own
	var share := 1.0 - float(shown) / maxi(whole, 1)
	print("in the picture from %s: %.3f, %d of %d pixels" % [label, share, whole - shown, whole])
	if whole == 0 or absf(share - seen.share) > 0.1:
		seen.failure = "the picture hides %.2f of the loot and the measure says %.2f" % [share, seen.share]
	return seen


## Saves the view and counts the painted pixels in it. The view's tone mapping pales the paint
## to about (0.87, 0.45, 0.84); nothing else in the scene is pinker than 0.05.
func _painted(label: String) -> int:
	if not await _still(label):
		return 0
	var image := root.get_texture().get_image()
	var count := 0
	for y in image.get_height():
		for x in image.get_width():
			var colour := image.get_pixel(x, y)
			if minf(colour.r, colour.b) - colour.g > 0.2:
				count += 1
	return count


## Walks up to the dropped armour, rims it with Alt and takes it with one press of G.
func _taken_once(id: int) -> String:
	var view := drive.view
	var port: RefCounted = view.port
	var objects: Node3D = view.objects
	var dt: float = 1.0 / port.ticks_per_second()
	var row := _row(port.objects.items, id)
	for i in 300:
		if port.query_pick_up(id) != "out_of_reach":
			break
		port.set_move(Vector2(row.position - port.snapshot.player.position).normalized())
		drive.frame(dt)
	port.set_move(Vector2.ZERO)
	drive.frame(dt)
	if port.query_pick_up(id) != "":
		return "the drop cannot be picked up from beside it: %s" % port.query_pick_up(id)
	for i in port.objects.items.size():
		if view.pickup.target == id:
			break
		drive.tap(KEY_X)
	drive.hold(KEY_ALT, true)
	drive.frame(dt)
	var lit: bool = id in objects.rimmed()
	var shot := await _still("loot_drop_alt")
	drive.hold(KEY_ALT, false)
	drive.frame(dt)
	if not lit or not shot or objects.rimmed() != []:
		return "Alt did not rim the drop in reach, or its rim stayed"
	drive.tap(KEY_G)
	drive.frame(dt)
	objects.advance(objects.LIFT_SECONDS * 0.4)
	var taken: Array = port.issued.filter(
			func(command: Array) -> bool: return command[0] == "pick_up")
	var carried := _row(port.objects.bag.items, id)
	print("took %s, lifting %d, bag row %s" % [taken, objects.lifting(), carried.get("appearance")])
	if taken != [["pick_up", id, ""]] or objects.lifting() != 1 or id in objects._markers:
		return "one G did not take the drop once"
	if row.appearance != "scale_armor" or carried.get("appearance") != row.appearance:
		return "the bag shows another look than the floor did"
	var problem := DrawnObjects.check(view)
	if problem != "":
		return problem
	return "" if await _still("loot_drop_taken") else "could not capture"


static func _row(rows: Array, id: int) -> Dictionary:
	for row: Dictionary in rows:
		if row.observed_id == id:
			return row
	return {}


static func _floor(port: RefCounted) -> Array:
	return port.objects.items.filter(func(row: Dictionary) -> bool: return row.visible).map(
			func(row: Dictionary) -> int: return row.observed_id)


func _still(label: String) -> bool:
	if not OS.get_cmdline_user_args().has("--capture"):
		return true
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image().save_png("/out/%s.png" % label) == OK
