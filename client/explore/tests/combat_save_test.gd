extends SceneTree
## Saving and loading during a fight, through the keys and a real file. The
## scene is replaced on every load. Never read or write the player's slot.

const Driver := preload("res://explore/tests/driver.gd")
const CladBeetle := preload("res://explore/tests/clad_beetle.gd")
const DrawnCombatants := preload("res://explore/tests/drawn_combatants.gd")
const NoticeLayout := preload("res://explore/tests/notice_layout.gd")
const WorldPort := preload("res://explore/world_port.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var dir := DirAccess.create_temp("fight")
	# The creature wears an armour, so that a drop is saved as it falls.
	var failure := CladBeetle.put(dir.get_current_dir())
	if failure == "":
		failure = await _fight(dir.get_current_dir().path_join("fight"))
	if failure == "":
		failure = await _defeat(dir.get_current_dir().path_join("defeat"))
	if current_scene != null:
		await current_scene.close()
		current_scene.free()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


## Save and load from the keyboard with both blows raised, again with the
## creature down, again with its armor in the bag. A port that never stops
## gets the same orders and must see the same world and events.
func _fight(path: String) -> String:
	var scene := await _open(path)
	var drive := Driver.new(self, null, null, scene)
	var plain := WorldPort.new()
	var dt := 1.0 / plain.ticks_per_second()
	drive.frame(0.0)
	plain.observe()
	var rows: Array = plain.objects.combatants
	var foe: int = rows[1].observed_id
	var forward := Vector2(rows[1].position - rows[0].position).normalized()
	for port: RefCounted in [scene.port, plain]:
		port.set_move(forward)
	for i in 240:
		_both(drive, plain, dt)
		# A gatepost hides it for a moment on the way to it.
		if plain.objects.combatants.size() > 1 and plain.objects.combatants[1].phase == "windup":
			break
	for port: RefCounted in [scene.port, plain]:
		port.set_move(Vector2.ZERO)
		if port.attack(foe) != "":
			return "could not raise a blow"
	for i in 5:
		_both(drive, plain, dt)
	if plain.objects.combatants[0].phase != "windup" or plain.objects.combatants[1].phase != "windup":
		return "expected both blows raised: %s" % [plain.objects.combatants]
	var loaded := await _reload(drive, plain)
	if loaded != "":
		return "both blows raised: " + loaded
	drive = Driver.new(self, null, null, current_scene)
	var since: int = plain.snapshot.tick
	var swings := 1
	for i in 600:
		if plain.objects.combatants[1].phase == "fallen":
			break
		var ready: String = plain.query_attack(foe)
		if current_scene.port.query_attack(foe) != ready:
			return "a different answer after the load"
		if ready == "":
			plain.attack(foe)
			current_scene.port.attack(foe)
			swings += 1
		_both(drive, plain, dt)
		if current_scene.port.snapshot != plain.snapshot or current_scene.port.objects != plain.objects:
			return "the fight differs %d ticks after the load" % i
	var after := plain.events.filter(func(e: Dictionary) -> bool: return e.tick > since)
	if current_scene.port.events != after:
		return "different events after the load"
	var count := func(id: int, cue: String) -> int:
		return after.filter(func(e: Dictionary) -> bool: return e.get("cue") == cue and e.observed_id == id).size()
	if count.call(0, "swing") != swings or count.call(foe, "fall") != 1 or count.call(0, "windup") != swings - 1:
		return "a blow was lost or repeated: %d swings, %s" % [swings, after]
	var drops := after.filter(func(e: Dictionary) -> bool: return e.kind == "loot_dropped")
	if drops.size() != 1:
		return "expected one drop, got %s" % [drops]
	var loot: int = drops[0].observed_id
	loaded = await _reload(drive, plain)
	if loaded != "":
		return "creature down: " + loaded
	drive = Driver.new(self, null, null, current_scene)
	for i in 20:
		_both(drive, plain, dt)
	if not current_scene.port.events.is_empty() or not current_scene.combat.effects._effects.is_empty():
		return "the load replayed the fall: %s" % [current_scene.port.events]
	if not current_scene.objects.rimmed().is_empty() \
			or not current_scene.objects._markers[loot].get_node("Body/Model").is_visible_in_tree():
		return "armor saved as it fell does not simply lie on the ground after the load"
	for port: RefCounted in [current_scene.port, plain]:
		if port.pick_up(drops[0].observed_id) != "":
			return "the armor could not be taken after the load"
	_both(drive, plain, 0.0)
	loaded = await _reload(drive, plain)
	if loaded != "":
		return "armor taken: " + loaded
	if current_scene.port.pick_up(drops[0].observed_id) != "unavailable" or current_scene.port.objects.bag.items.size() != 1:
		return "the armor exists twice after the load"
	print("fight: %d swings, one fall, one drop, three loads" % swings)
	return ""


func _both(drive: Driver, plain: RefCounted, dt: float) -> void:
	drive.frame(dt)
	plain.advance(dt)
	plain.observe()


## F5, then F9 twice. The new scene shows what
## `plain` sees, draws it, and has nothing to announce.
func _reload(drive: Driver, plain: RefCounted) -> String:
	var old := current_scene
	var slot := old.get_node("JourneySave")
	drive.tap(KEY_F5)
	if not slot.notice.text.contains("保存しました"):
		return "not saved: " + slot.notice.text
	var covered := await NoticeLayout.check(old)
	if covered != "":
		return covered
	drive.tap(KEY_F9)
	drive.tap(KEY_F9)
	await scene_changed
	var fresh := current_scene
	if fresh == old:
		return "no fresh scene"
	fresh.set_process(false)
	Driver.new(self, null, null, fresh).frame(0.0)
	if fresh.port.snapshot != plain.snapshot or fresh.port.objects != plain.objects:
		return "the record differs from the game it saved"
	var health: Dictionary = plain.objects.combatants[0]
	if fresh.status_panel.hp_value.text != "%d / %d" % [health.hp, health.max_hp]:
		return "the HP panel shows %s" % fresh.status_panel.hp_value.text
	if not fresh.port.events.is_empty():
		return "the load announced %s" % [fresh.port.events]
	var drawn := DrawnCombatants.check(fresh, {})
	return drawn if drawn != "" else await NoticeLayout.check(fresh)


## v1 writes nothing once the traveller falls, and the last record still loads.
func _defeat(path: String) -> String:
	var scene := await _open(path)
	var slot := scene.get_node("JourneySave")
	var drive := Driver.new(self, null, null, scene)
	drive.frame(0.0)
	drive.tap(KEY_F5)
	var bytes := FileAccess.get_file_as_bytes(path)
	var rows: Array = scene.port.objects.combatants
	scene.port.set_move(Vector2(rows[1].position - rows[0].position).normalized())
	for i in 2000:
		drive.frame(1.0 / scene.port.ticks_per_second())
		rows = scene.port.objects.combatants
		if rows.size() > 1 and rows[1].phase == "windup":
			scene.port.set_move(Vector2.ZERO)
		if rows[0].phase == "fallen":
			break
	if rows[0].phase != "fallen" or bytes.is_empty():
		return "the traveller did not fall"
	if scene.status_panel.hp_value.text != "0 / 36":
		return "the status panel shows a fallen traveller at %s" % scene.status_panel.hp_value.text
	for i in 3:
		drive.tap(KEY_F5)
		if slot.notice.visible or scene.port.save_journey(path) != "defeated":
			return "a defeat offered to save: %s" % slot.notice.text
	if FileAccess.get_file_as_bytes(path) != bytes:
		return "a defeat changed the record"
	drive.tap(KEY_F9)
	drive.tap(KEY_F9)
	await scene_changed
	current_scene.set_process(false)
	Driver.new(self, null, null, current_scene).frame(0.0)
	if current_scene.port.objects.combatants[0].hp != 36:
		return "the last record did not load after a defeat"
	var shown: String = current_scene.status_panel.hp_value.text
	return "" if shown == "36 / 36" else "the status panel shows %s after a defeat was loaded away" % shown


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
