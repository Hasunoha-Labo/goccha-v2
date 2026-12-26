extends SceneTree
## The traveller's body through ordinary play: carry too much, walk, pause, save and load
## with F5 and F9, and eat. The bag is worked through the folio's own menu. Uses its own
## temporary slot, never the player's.

const Card := preload("res://explore/inventory/item_card.gd")
const Driver := preload("res://explore/tests/driver.gd")
const HeavyCache := preload("res://explore/tests/heavy_cache.gd")
const OwnNumbers := preload("res://explore/tests/own_numbers.gd")
const WorldPort := preload("res://explore/world_port.gd")
const NoticeLayout := preload("res://explore/tests/notice_layout.gd")
const EncumbranceView := preload("res://explore/ui/encumbrance_view.gd")
const StatusPanel := preload("res://explore/ui/status_panel.gd")
## Ticks per drawn frame. The seconds are exact in binary, so a resumed port rounds real
## time like the first one.
const STEP_TICKS := 8
const STEP := float(STEP_TICKS * GocchaExplore.TICK_USEC) / 1_000_000.0
## Satiety falls on these ticks whatever the traveller does (metabolism.tsv: 6 world minutes).
const MEAL_TICKS := 2304
## Walking this long under the shipped overburdened rate (20 per 1000 m) costs one point.
const POINT_TICKS := 1334
const RATION := "携帯食"
## The one line the folio tells of any order given after the fall.
const FALLEN_TOLD := "倒れていて動けない"

var refused := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var dir := DirAccess.create_temp("vitals")
	var failure := OwnNumbers.put(dir.get_current_dir().path_join("own"))
	if failure == "":
		failure = HeavyCache.put(dir.get_current_dir())
	if failure == "":
		failure = await _story(dir.get_current_dir())
	if current_scene != null:
		await current_scene.close()
		current_scene.free()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("%s (%d frames)" % [get_script().resource_path.get_file(), Engine.get_process_frames()])
	print("GOCCHA_TEST_OK")
	quit()


func _story(dir: String) -> String:
	var failure := _tier_notice(dir.path_join("tier"))
	return failure if failure != "" else await _play(dir.path_join("slot"))


## A save just before the tier changes: both copies hear of it once, and a save after it
## never repeats it.
func _tier_notice(path: String) -> String:
	var texts := WorldPort.definitions()
	texts[3] = texts[3].replace("\t1000\t750\t6", "\t1000\t850\t6")
	var live: GocchaExplore = GocchaExplore.expedition(7, 64, texts[0], texts[1], texts[2], texts[3], texts[4]).world
	if live.snapshot().vitals.hunger_tier != "full":
		return "did not start at the edge of the full tier"
	while live.snapshot().tick < MEAL_TICKS - 16:
		if not _tiers(live.advance(16 * GocchaExplore.TICK_USEC)).is_empty():
			return "a tier notice without a change"
	for expected: Array in [["normal"], []]:
		if live.save_journey(path) != "":
			return "could not save around the tier change"
		var other: GocchaExplore = GocchaExplore.resume_journey(path, texts[0], texts[1], texts[2], texts[3], texts[4]).world
		for world: GocchaExplore in [live, other]:
			var heard: Array = []
			for i in 4:
				heard += _tiers(world.advance(16 * GocchaExplore.TICK_USEC))
			if heard != expected:
				return "tier notices %s instead of %s" % [heard, expected]
		if live.snapshot() != other.snapshot():
			return "the copies differ after the tier change"
	return ""


func _tiers(events: Array) -> Array:
	return events.filter(func(e: Dictionary) -> bool: return e.get("kind") == "hunger_tier") \
			.map(func(e: Dictionary) -> String: return e.tier)


func _open(path: String) -> Node:
	if current_scene != null:
		await current_scene.close()
		current_scene.free()
	var scene: Node = load(Driver.SCENE).instantiate()
	scene.get_node("JourneySave").path = path
	root.add_child(scene)
	current_scene = scene
	scene.set_process(false)
	return scene


## Walks up to the beetle and lets it beat the traveller down.
func _beaten(drive: Driver) -> String:
	var port: RefCounted = drive.view.port
	var rows: Array = port.objects.combatants
	port.set_move(Vector2(rows[1].position - rows[0].position).normalized())
	for i in 2000:
		drive.frame(1.0 / port.ticks_per_second())
		rows = port.objects.combatants
		if rows.size() > 1 and rows[1].phase == "windup":
			port.set_move(Vector2.ZERO)
		if rows[0].phase == "fallen":
			return "" if rows[0].hp == 0 else "fallen with %d health" % rows[0].hp
	return "still standing: %s" % [rows]


func _play(path: String) -> String:
	var scene := await _open(path)
	var drive := Driver.new(self, null, null, scene)
	var port: RefCounted = scene.port
	drive.frame(STEP)
	var failure := ""
	var rations := _total(port.objects.items)
	for i in port.objects.items.size():
		drive.tap(KEY_G)
		drive.frame(STEP)
	if rations != 2 or not port.objects.items.is_empty() or _total(port.objects.bag.items) != rations:
		return "the departure kit was not picked up whole: %s" % [port.objects]
	if port.snapshot.vitals.burden_tier != "overburdened":
		return "the unknown sword's weight does not burden: %s" % [port.snapshot.vitals]
	var expected_before := "24.9s / 29.0s"
	var expected_after := "24.8s / 29.0s"
	failure = _hud(scene)
	if failure != "" or scene.status_panel.weight_value.text != expected_before:
		return "before identifying: %s %s (expected %s)" % [failure, scene.status_panel.weight_value.text, expected_before]
	drive.tap(KEY_TAB)
	var folio := _folio(drive)
	failure = await _menu(drive, "未鑑定の剣")
	if failure == "":
		failure = _load_shown(drive, "overburdened")
	if failure != "":
		return failure
	if not _choose(drive, "巻物で鑑定"):
		return "the menu offers no scroll"
	drive.frame(0.0)
	await _settle()
	if not folio._footer.text.contains("鑑定結果　" + HeavyCache.SWORD):
		return "the folio tells %s of the appraisal" % folio._footer.text
	# How long each takes to raise: gold is heavier than iron.
	var raised := {}
	for row: Dictionary in port.objects.bag.items:
		if row.get("gear_stats", {}).has("windup_ticks"):
			raised[row.name] = row.gear_stats.windup_ticks
	if raised != {"鉄製の剣": 10, "鉄製の槍": 20, HeavyCache.SWORD: 13}:
		return "the weapons in the bag are raised in %s" % raised
	failure = _load_shown(drive, "overburdened")
	if failure != "":
		return failure
	drive.tap(KEY_TAB)
	drive.frame(STEP)
	var vitals: Dictionary = port.snapshot.vitals
	if vitals.burden_tier != "overburdened" or vitals.hunger != 750:
		return "identifying the heavy sword changed the body: %s" % [vitals]
	if port.objects.bag.weight_g * 1000 < vitals.burden_threshold_permille * port.objects.bag.max_weight_g:
		return "overburdened below the published threshold"
	failure = _hud(scene)
	if failure != "":
		return "after identifying: " + failure
	if scene.status_panel.weight_value.text != expected_after:
		return "the heavy kit reads %s (expected %s)" % [scene.status_panel.weight_value.text, expected_after]

	# Half a point of satiety in strides, then a pause that costs nothing.
	var walk := _walk(drive, POINT_TICKS / 2)
	if walk.failure != "":
		return walk.failure
	drive.tap(KEY_SPACE)
	drive.frame(0.0)
	var saved: Dictionary = port.snapshot
	drive.hold(KEY_UP, true)
	for i in 100:
		drive.frame(STEP)
	drive.hold(KEY_UP, false)
	drive.frame(0.0)
	if not port.paused or port.snapshot.tick != saved.tick or port.snapshot.vitals != saved.vitals:
		return "pausing did not stop the body"
	drive.tap(KEY_F5)
	if not FileAccess.file_exists(path):
		return "F5 did not save"
	# The full panel with the heaviest load of the shipped kit, the pause line and the notice.
	failure = await NoticeLayout.check(scene)
	if failure != "":
		return failure
	var ground: Array = port.objects.items

	# The unbroken walk owes its point before a walk starting from nothing would.
	drive.tap(KEY_SPACE)
	var unbroken := _walk(drive, POINT_TICKS - 200)
	if unbroken.failure != "":
		return unbroken.failure
	if unbroken.paid.is_empty():
		return "walking overburdened cost no satiety before F9"
	var expected: Dictionary = port.snapshot

	drive.tap(KEY_F9)
	drive.tap(KEY_F9)
	await scene_changed
	scene = current_scene
	scene.set_process(false)
	drive = Driver.new(self, null, null, scene)
	port = scene.port
	drive.frame(0.0)
	if port.snapshot.tick != saved.tick or port.snapshot.vitals != saved.vitals:
		return "F9 did not bring back the saved body"
	failure = _hud(scene)
	if failure != "":
		return "after F9: " + failure
	if port.objects.items != ground or _total(port.objects.bag.items) != rations:
		return "F9 issued supplies again"
	drive.tap(KEY_SPACE)
	var resumed := _walk(drive, POINT_TICKS - 200)
	if resumed != unbroken or port.snapshot != expected:
		return "the resumed walk differs: %s and %s" % [resumed, unbroken]
	return await _eat(drive, path, rations)


## Eats one ration of two, is refused the one that would be wasted, and loads the rest.
func _eat(drive: Driver, path: String, rations: int) -> String:
	var port: RefCounted = drive.view.port
	drive.tap(KEY_SPACE)
	drive.frame(0.0)
	drive.tap(KEY_TAB)
	var folio := _folio(drive)
	for answer: Array in [[BagContract.ACCEPTED, "携帯食　使った"], [BagContract.NO_EFFECT, "今は効果がない"]]:
		var expected: String = answer[0]
		var failure := await _menu(drive, RATION)
		if failure != "":
			return failure
		drive.tap(KEY_U)
		drive.frame(0.0)
		await _settle()
		var used: Array = port.issued.back()
		if used[0] != "bag_action" or used[1][1] != BagContract.USE or used[2] != expected:
			return "eating answered %s instead of '%s'" % [used, expected]
		var vitals: Dictionary = port.snapshot.vitals
		if vitals.hunger != vitals.max_hunger or vitals.hunger_tier != "full" or _total(port.objects.bag.items) != rations - 1:
			return "a ration was not eaten exactly once: %s" % [vitals]
		failure = _hud(drive.view)
		if failure != "":
			return "after eating: " + failure
		if folio.menu.visible or not folio._footer.text.contains(answer[1]):
			return "the folio tells %s instead of %s" % [folio._footer.text, answer[1]]
	# F5 writes over the journey's own record at once and F9 asks first; the open folio tells both.
	var before := FileAccess.get_file_as_bytes(path)
	drive.tap(KEY_F5)
	await _settle()
	if not folio.book.visible or not folio._footer.text.contains("保存しました") or FileAccess.get_file_as_bytes(path) == before:
		return "F5 in the folio tells %s" % folio._footer.text
	var snapshot: Dictionary = port.snapshot
	var objects: Dictionary = port.objects
	drive.tap(KEY_F9)
	await _settle()
	if not folio._footer.text.contains("未保存の進行は失われます"):
		return "F9 in the folio tells %s" % folio._footer.text
	drive.tap(KEY_F9)
	await scene_changed
	current_scene.set_process(false)
	drive = Driver.new(self, null, null, current_scene)
	port = current_scene.port
	drive.frame(0.0)
	if port.snapshot != snapshot or port.objects != objects:
		return "the meal was not saved"
	drive.tap(KEY_SPACE)
	for i in 64:
		drive.frame(STEP)
	if not _tiers(port.events).is_empty():
		return "loading repeated a tier notice"
	return ""


## The status panel says what this frame's observation does.
func _hud(scene: Node) -> String:
	var vitals: Dictionary = scene.port.snapshot.vitals
	var bag: Dictionary = scene.port.objects.bag
	var own: Dictionary = scene.port.objects.combatants[0]
	var panel: StatusPanel = scene.status_panel
	var look := EncumbranceView.style(vitals.burden_tier)
	var rows := {
		"HP": [panel.hp_value.text, "%d / %d" % [own.hp, own.max_hp]],
		"SP": [panel.sp_value.text, "%d / %d" % [vitals.sp, vitals.max_sp]],
		"satiety": [panel.hunger_bar.value, float(vitals.hunger)],
		"satiety tier": [panel.hunger_value.text, StatusPanel.HUNGER_LABELS[vitals.hunger_tier]],
		"load": [panel.weight_value.text, "%s / %s" % [EncumbranceView.grams(bag.weight_g), EncumbranceView.grams(bag.max_weight_g)]],
		"load tier": [panel.weight_value.get_theme_color("font_color"), look.pill_fg],
	}
	for row: String in rows:
		if rows[row][0] != rows[row][1]:
			return "the panel shows %s %s instead of %s" % [row, rows[row][0], rows[row][1]]
	return ""


## Strides back and forth with the arrow keys for `ticks`. Returns the [tick, satiety] of each
## point paid off the meal ticks, which only walking can take.
func _walk(drive: Driver, ticks: int) -> Dictionary:
	var port: RefCounted = drive.view.port
	var paid := []
	var until: int = port.snapshot.tick + ticks
	var frames := 0
	var key := KEY_UP
	var hunger: int = port.snapshot.vitals.hunger
	while port.snapshot.tick < until:
		if frames % 15 == 0:
			drive.hold(key, false)
			key = KEY_DOWN if key == KEY_UP else KEY_UP
			drive.hold(key, true)
		frames += 1
		var before: int = port.snapshot.tick
		drive.frame(STEP)
		var vitals: Dictionary = port.snapshot.vitals
		if port.snapshot.tick != before + STEP_TICKS:
			break
		if vitals.sp != vitals.max_sp:
			drive.hold(key, false)
			return {"failure": "walking spent SP: %s" % [vitals], "paid": paid}
		if vitals.hunger != hunger and before / MEAL_TICKS == port.snapshot.tick / MEAL_TICKS:
			paid.append([port.snapshot.tick, vitals.hunger])
		hunger = vitals.hunger
	drive.hold(key, false)
	drive.frame(STEP)
	var failure := "" if port.snapshot.tick >= until else "time stopped at tick %d" % port.snapshot.tick
	return {"failure": failure, "paid": paid}


func _folio(drive: Driver) -> Control:
	return drive.view.find_child("Inventory", true, false)


## Lets the folio read the observation: process_frame fires before the nodes process.
func _settle() -> void:
	await process_frame
	await process_frame


## Right-clicks the piece called `name` in the open folio.
func _menu(drive: Driver, name: String) -> String:
	await _settle()
	var folio := _folio(drive)
	var rows: Array = drive.view.port.objects.bag.items
	var index := rows.find_custom(func(r: Dictionary) -> bool: return r.name == name)
	if index < 0 or not folio.book.visible:
		return "%s is not in the open bag: %s" % [name, rows]
	var piece: Control = folio.find_child("Item%d" % rows[index].observed_id, true, false)
	drive.click(MOUSE_BUTTON_RIGHT, piece.get_global_rect().get_center())
	await _settle()
	return "" if folio.menu.visible else "no menu on %s" % name


func _choose(drive: Driver, text: String) -> bool:
	for button: Button in _folio(drive).menu.find_children("*", "Button", true, false):
		if button.is_visible_in_tree() and button.text.begins_with(text):
			drive.click(MOUSE_BUTTON_LEFT, button.get_global_rect().get_center())
			return true
	return false


## The folio and the status panel tell the bag's own weight, in the colour of the published tier.
func _load_shown(drive: Driver, tier: String) -> String:
	var bag: Dictionary = drive.view.port.objects.bag
	var text := "%s / %s" % [EncumbranceView.grams(bag.weight_g), EncumbranceView.grams(bag.max_weight_g)]
	var shown: Label = _folio(drive)._weight.text
	if shown.text != text or drive.view.status_panel.weight_value.text != text:
		return "the load %s reads %s and %s" % [text, shown.text, drive.view.status_panel.weight_value.text]
	if shown.get_theme_color("font_color") != EncumbranceView.style(tier).text:
		return "the folio does not show the %s load" % tier
	return ""


## How many rations lie in these rows; a ground item counts as one.
func _total(rows: Array) -> int:
	var total := 0
	for row: Dictionary in rows:
		if row.name == RATION:
			total += row.get("count", 1)
	return total


## "" when exactly `action` was sent since `asked`, refused for the fall, and nothing changed.
func _unmoved(port: RefCounted, asked: int, action: String, bag: Dictionary, vitals: Dictionary) -> String:
	var sent: Array = port.issued.slice(asked)
	if sent.size() != 1 or sent[0][0] != "bag_action" or sent[0][1][1] != action or sent[0][2] != BagContract.FALLEN:
		return "answered %s" % [sent]
	if port.objects.bag != bag or port.snapshot.vitals != vitals:
		return "changed the bag or the body"
	refused += 1
	return ""


func _row(port: RefCounted, name: String) -> Dictionary:
	for row: Dictionary in port.objects.bag.items:
		if row.name == name:
			return row
	return {}


## Where the piece called `name` is drawn in the open folio's tray.
func _piece(drive: Driver, name: String) -> Rect2:
	return _piece_of(drive, _row(drive.view.port, name).observed_id)


## Names repeat, so one thing among several alike is found by the id it is observed under.
func _piece_of(drive: Driver, id: int) -> Rect2:
	return _folio(drive).find_child("Item%d" % id, true, false).get_global_rect()


func _motion(at: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	root.push_input(event, true)


func _left(at: Vector2, pressed: bool, twice := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.double_click = twice and pressed
	root.push_input(event, true)


func _double(at: Vector2) -> void:
	_motion(at)
	for twice in [false, true]:
		_left(at, true, twice)
		_left(at, false)


func _still(label: String) -> bool:
	if not OS.get_cmdline_user_args().has("--capture"):
		return true
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image().save_png("/out/%s.png" % label) == OK
