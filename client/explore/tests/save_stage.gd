extends SceneTree
## The stage the save tests play on: the game's own start in a scene of its own, saved and loaded
## with F5 and F9, with the numbers of the tests (own_numbers.gd). A test extends this and lists its cases. Never read or write the player's slot.

const Bodies := preload("res://actor/creature_bodies.gd")
const Driver := preload("res://explore/tests/driver.gd")
const Inventory := preload("res://explore/inventory/inventory.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const OwnNumbers := preload("res://explore/tests/own_numbers.gd")
const TICK := GocchaExplore.TICK_USEC / 1000000.0

var drive: Driver
var dir := DirAccess.create_temp("save")
var _last_foe := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Driver.game_window()
	var failure := OwnNumbers.put(dir.get_current_dir().path_join("own_numbers"))
	if failure != "":
		push_error(failure)
		quit(1)
		return
	await CaseRunner.run(self, _cases(), _leave, func(ran: int) -> String: return "saved and loaded: %d cases" % ran)


func _cases() -> Array:
	return []


func _leave() -> void:
	for key: Key in [KEY_UP, KEY_RIGHT, KEY_DOWN, KEY_W]:
		drive.hold(key, false)
	if current_scene != null:
		await current_scene.close()
		current_scene.free()


## A journey of its own, on the game's own start.
func _open(slot: String) -> void:
	if current_scene != null:
		await current_scene.close()
		current_scene.free()
	_last_foe = {}
	var scene: Node = load(Driver.SCENE).instantiate()
	scene.get_node("JourneySave").path = dir.get_current_dir().path_join(slot)
	root.add_child(scene)
	current_scene = scene
	scene.set_process(false)
	drive = Driver.new(self, null, null, scene)
	drive.frame(0.0)


func _save() -> String:
	var slot := current_scene.get_node("JourneySave")
	drive.tap(KEY_F5)
	return "" if slot.notice.text.contains("保存しました") else "not saved: " + slot.notice.text


## The new scene is looked at before anyone can touch it.
func _load() -> String:
	var old := current_scene
	drive.tap(KEY_F9)
	drive.tap(KEY_F9)
	await scene_changed
	if current_scene == old:
		return "no fresh scene"
	current_scene.set_process(false)
	drive = Driver.new(self, null, null, current_scene)
	return ""


func _seen() -> Array:
	var port: RefCounted = drive.view.port
	return [port.snapshot, port.objects]


func _play(ticks: int, keys := {}) -> Array:
	var trace := []
	for i in ticks:
		if keys.has(i):
			keys[i].call()
		drive.frame(TICK)
		trace.append([_seen(), drive.view.camera.state()])
	return trace


## Saves here, plays on, loads, and plays the same again with the keys as they are.
func _twice(ticks: int, keys := {}) -> String:
	var failure := _save()
	if failure != "":
		return failure
	var saved := [_seen(), drive.view.camera.state()]
	var told: int = drive.view.port.events.size()
	var first := _play(ticks, keys)
	var events: Array = drive.view.port.events.slice(told)
	failure = await _load()
	if failure != "":
		return failure
	var port: RefCounted = drive.view.port
	if [_seen(), drive.view.camera.state()] != saved or not port.events.is_empty():
		return "the record is not the moment it was saved:\n%s\n%s" % [saved, [_seen(), drive.view.camera.state()]]
	var again := _play(ticks, keys)
	for i in ticks:
		if again[i] != first[i]:
			return "tick %d after the load differs:\n%s\n%s" % [i, first[i], again[i]]
	return "" if port.events == events else "other events after the load: %s / %s" % [events, port.events]


func _ui() -> Inventory:
	return drive.view.inventory


func _bound() -> Array:
	return _ui().hotbar.bound.duplicate()


## What the player took off.
func _off() -> Array:
	return _ui().hotbar._removed.duplicate()


## The inventory reads the observation on its own frame.
func _settle() -> void:
	drive.frame(0.0)
	await process_frame
	await process_frame


func _take_all() -> void:
	while drive.view.pickup.target:
		drive.tap(KEY_G)
		drive.frame(0.0)
	await _settle()


func _row(id: int) -> Dictionary:
	for row: Dictionary in drive.view.port.objects.bag.items:
		if row.observed_id == id:
			return row
	return {}


func _named(name: String) -> int:
	for row: Dictionary in drive.view.port.objects.bag.items:
		if row.name == name:
			return row.observed_id
	return 0


## Chooses each of `names` with X and takes it.
func _take(names: Array) -> String:
	for name: String in names:
		drive.choose_at_hand(name)
		drive.tap(KEY_G)
		drive.frame(0.0)
		if _named(name) == 0:
			return "could not take %s" % name
	await _settle()
	return ""


## The opponent as last seen: a gatepost hides it for a moment on the way to it.
func _foe() -> Dictionary:
	for row: Dictionary in drive.view.port.objects.combatants:
		if row.observed_id != 0 and Bodies.has(row.kind):
			_last_foe = row
			break
	return _last_foe


func _toward_foe() -> Vector2:
	return Vector2(_foe().position - drive.view.port.snapshot.player.position)


## Walks to the shopkeeper and answers who it is once they trade, or 0.
func _to_the_store() -> int:
	var port: RefCounted = drive.view.port
	var there := Vector2i.ZERO
	for i in 2000:
		drive.frame(TICK)
		for person: Dictionary in port.objects.residents:
			if port._world.query_trade(person.observed_id).reason == "" and person.velocity == Vector2.ZERO:
				port.stop()
				return person.observed_id
			if person.visible and person.get("calling", "") == "shopkeeper" and person.position != there:
				there = person.position
				port.move_to(port.point(there, 0))
	return 0


func _until_windup(limit: int) -> bool:
	for i in limit:
		if _foe().phase == "windup":
			return true
		drive.frame(TICK)
	return false


## Presses the digit of slot `index`, then clicks it. Nothing may be sent, refused or changed.
func _idle(index: int) -> String:
	var port: RefCounted = drive.view.port
	var before := [port.issued.duplicate(), port.refusals.duplicate(), port.objects.duplicate(true)]
	for attempt in 2:
		if attempt == 0:
			drive.tap(KEY_0 + (index + 1) % 10)
		else:
			drive.click(MOUSE_BUTTON_LEFT, _ui().hotbar.slots[index].get_global_rect().get_center())
		await _settle()
		if [port.issued, port.refusals, port.objects] != before:
			return "slot %d did something: %s" % [index + 1, port.issued.slice(before[0].size())]
	return ""


## What slot `index` shows: its count and whether a picture stands there.
func _shows(index: int) -> Array:
	var stack: Control = _ui().hotbar.slots[index].get_child(0)
	return [stack.get_node("Count").text, stack.get_node("Icon").texture != null]
