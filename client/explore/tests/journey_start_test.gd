extends "save_stage.gd"
## When a journey begins: the game's own start in the morning, records that keep their own time
## whatever the start is changed to, and a start that cannot be read.

const JourneyStart := preload("res://explore/tests/journey_start.gd")
const WorldPort := preload("res://explore/world_port.gd")
const Daylight := preload("res://explore/daylight.gd")
const Taking := preload("res://explore/loot/taking.gd")
const MaterialLooks := preload("res://explore/material_looks.gd")
const NAME := "content/journey/start.json"


func _cases() -> Array:
	return [_opens_in_the_morning, _a_record_keeps_its_time, _a_named_world_begins, _the_world_runs_before, _an_unreadable_start_is_named, _a_broken_table_stops_the_start]


func _clock() -> Array:
	var clock: Dictionary = drive.view.port.snapshot.clock
	return [clock.year, clock.month, clock.day, clock.hour, clock.minute]


## The exploration scene with the shipped start: 08:00 (#115), under the morning's light and sounds.
func _opens_in_the_morning() -> String:
	await _open("morning")
	var view := drive.view
	if _clock() != [1, 1, 1, 8, 0] or view.port.snapshot.tick != 0:
		return "opened at %s, tick %d" % [_clock(), view.port.snapshot.tick]
	var morning := Daylight.look(8 * 60, false)
	var lamp: OmniLight3D = view.player.get_node("Lamp")
	var sun: DirectionalLight3D = view.get_node("Sun")
	if lamp.light_energy > 0 or not is_equal_approx(sun.light_energy, morning.sun_energy):
		return "lit by lamp %.2f and sun %.2f" % [lamp.light_energy, sun.light_energy]
	for loop: String in ["Ambience", "Music", "AmbienceNight", "AmbienceBelow", "MusicBelow"]:
		if view.sounds.get_node(loop).playing != (loop in ["Ambience", "Music"]):
			return "%s is wrong for the morning" % loop
	return ""


## Saved with F5 at 22:01, then the start is edited: F9 goes back to 22:01 and time goes on from
## there. Only the next new journey follows the edit.
func _a_record_keeps_its_time() -> String:
	JourneyStart.at(dir, 21, 58)
	await _open("late")
	if _clock() != [1, 1, 1, 21, 58]:
		return "the edited start opened at %s" % [_clock()]
	for i in 3 * 384 / 16:
		drive.frame(16 * TICK)
	var saved := _seen()
	if _clock() != [1, 1, 1, 22, 1]:
		return "three minutes later it was %s" % [_clock()]
	var failure := _save()
	if failure != "":
		return failure
	JourneyStart.at(dir, 6, 0)
	for i in 384 / 16:
		drive.frame(16 * TICK)
	failure = await _load()
	if failure != "":
		return failure
	if _seen() != saved:
		return "resumed at %s instead of 22:01" % [_clock()]
	for i in 384 / 16:
		drive.frame(16 * TICK)
	if _clock() != [1, 1, 1, 22, 2]:
		return "a minute after the load it was %s" % [_clock()]
	await _open("early")
	return "" if _clock() == [1, 1, 1, 6, 0] else "the next journey opened at %s" % [_clock()]


## The game begins in the very world it is told, whole or not, and else as the scene asks for.
func _a_named_world_begins() -> String:
	# The third land has no river, and so not every kind of dungeon.
	for case: Array in [[[], WorldPort.SEED], [["seed=3"], 3], [["--capture", "seed=999999"], 999999], [["seed=-1"], -1]]:
		var begun := WorldPort.arrived(WorldPort.set_out_told(case[0]))
		if begun.has("error") or WorldPort.new(begun.world).number() != case[1]:
			return "told %s: %s" % [case[0], begun]
	var other := func() -> Dictionary: return {"other": true}
	if WorldPort.set_out_told([], other) != other.call() or WorldPort.set_out_told(["seed=3"], other).has("other"):
		return "the number told does not go before what the scene asks for"
	if WorldPort.begin(3, true).world.seed() <= 3:
		return "a whole world from the third on is the third"
	for word: String in ["seed=", "seed=seven", "seed=7.5", "seed=99999999999999999999"]:
		if not WorldPort.set_out_told([word]).get("error", "").contains(word):
			return "told %s, it begins" % word
	return ""


## However the time before is cut, the traveller comes into the very same world, at the hour asked for.
func _the_world_runs_before() -> String:
	JourneyStart.write(dir, JourneyStart.text(8, 0, 90))
	var records: Array[PackedByteArray] = []
	for ticks: int in [0, 1, 777, 1 << 40]:
		var begun := WorldPort.set_out(WorldPort.SEED)
		var left: int = begun.under_way.advance(ticks)
		for i in 5:
			left = begun.under_way.advance(ticks)
		if left != maxi(0, 90 * 384 - 6 * ticks):
			return "%d ticks are left after 6 times %d" % [left, ticks]
		var world: GocchaExplore = WorldPort.arrived(begun).world
		var seen := world.snapshot()
		if seen.tick != 90 * 384 or [seen.clock.day, seen.clock.hour, seen.clock.minute] != [1, 8, 0]:
			return "arrived at tick %d, %s" % [seen.tick, seen.clock]
		var path := dir.get_current_dir().path_join("before")
		world.save_journey(path)
		records.append(FileAccess.get_file_as_bytes(path))
	return "" if not records[0].is_empty() and records.count(records[0]) == records.size() else "the cut changes the world"


## Named on the start screen with what is wrong. A record needs no start and still opens.
func _an_unreadable_start_is_named() -> String:
	for case: Array in [
		[JourneyStart.text(24, 0), "start_hour: 24 is not from 0 to 23"],
		[JourneyStart.text(8, 60), "start_minute: 60 is not from 0 to 59"],
		[JourneyStart.text(8, 0).replace("start_hour", "hour"), "hour: unknown field"],
		[JourneyStart.text(8, 0, 1441), "minutes_before: 1441"],
		["", "EOF"],
	]:
		var told: String = GocchaExplore.set_out(WorldPort.SEED, 64, false, WorldPort.content_root,
				PackedStringArray(WorldPort.definitions().slice(1)), case[0]).get("error", "")
		if not told.begins_with(NAME) or not told.contains(case[1]):
			return "%s was answered with %s" % [case, told]
		if case[0] == "":
			WorldPort.start_file = dir.get_current_dir().path_join("none.json")
		else:
			JourneyStart.write(dir, case[0])
		var shown: String = WorldPort.new().startup_error
		if not shown.contains(told):
			return "%s was reported as: %s" % [told, shown]
	var record := WorldPort.resume_journey(dir.get_current_dir().path_join("late"))
	if record.has("error") or WorldPort.new(record.world).startup_error != "":
		return "a record would not open without a start: %s" % [record]
	return ""


## The screen's own table stops the scene as the world's do: it says which file, and there is no
## journey to save or load.
func _a_broken_table_stops_the_start() -> String:
	JourneyStart.at(dir, 8, 0)
	var missing := dir.get_current_dir().path_join("none.json")
	var windows := Taking.file
	Taking.file = missing
	var failure := _stopped_naming("content/ui/taking.json")
	Taking.file = windows
	if failure != "":
		return failure
	var looks := MaterialLooks.file
	MaterialLooks.file = missing
	failure = _stopped_naming("content/materials/looks.json")
	MaterialLooks.file = looks
	return failure


func _stopped_naming(table: String) -> String:
	var scene: Node = load(Driver.SCENE).instantiate()
	var slot := scene.get_node("JourneySave")
	slot.path = dir.get_current_dir().path_join("broken")
	# The scene reports what is wrong as an error, which is expected here.
	Engine.print_error_messages = false
	root.add_child(scene)
	Engine.print_error_messages = true
	var shown: String = scene.get_child(-1).text if scene.get_child(-1) is Label else ""
	for request: Callable in [slot.request_save, slot.request_load]:
		request.call()
		request.call()
	var saved: bool = slot.has_record() or slot.notice.text != ""
	JourneyStart.drop(scene)
	return "" if shown.contains(table) and not saved else "shown %s, saved %s" % [shown, saved]
