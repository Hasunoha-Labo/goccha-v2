extends SceneTree
## The sounds of the place on the route a player takes: the default journey to the gate,
## down, up and down again, saved and resumed below, and home, through a dawn below and above.
## Raw input and passing time only. The journey begins at midnight, and the one that meets the dawn
## shortly before it; journey_start_test.gd hears the game's own morning.

const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const World := preload("res://explore/tests/scripted_world.gd")
const WorldPort := preload("res://explore/world_port.gd")
const PastCreature := preload("res://explore/tests/past_creature.gd")
const JourneyStart := preload("res://explore/tests/journey_start.gd")
const Sounds := preload("res://actor/protagonist_sounds.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
## Player names and what each plays, outdoors by night and day and in the dungeon, with v1's crossfades [s].
const NIGHT := ["AmbienceNight", "Music"]
const DAY := ["Ambience", "Music"]
const BELOW := ["AmbienceBelow", "MusicBelow"]
const STREAMS := {
	"Ambience": "amb_day_01.ogg", "Music": "bgm_wilderness.ogg",
	"AmbienceNight": "amb_night_01.ogg", "AmbienceBelow": "amb_cave_01.ogg", "MusicBelow": "bgm_dungeon.ogg",
}
const MUSIC_FADE := 1.8
const BED_FADE := 4.0
## v1's level for each loop once it has settled: cue plus bus, the bed also breathes down to -11.
const SETTLED := {
	"Ambience": Vector2(-26.0, -15.0), "AmbienceNight": Vector2(-33.0, -22.0), "AmbienceBelow": Vector2(-23.0, -12.0),
	"Music": Vector2(-16.0, -16.0), "MusicBelow": Vector2(-16.0, -16.0),
}

var drive: Driver
var saves := DirAccess.create_temp("audio")
var gate := Vector2.INF


## Remembers a beetle that is out of sight and about to strike, beside the player.
class Haunted extends World:
	var haunted := false

	func object_snapshot() -> Dictionary:
		var out := super()
		out.combatants = [] if not haunted else [{
			"observed_id": 9, "kind": "iron_beetle", "position": Vector2i(_position * UNIT) + Vector2i(UNIT, 0),
			"heading": 0.0, "phase": "windup", "phase_start_tick": _tick, "phase_end_tick": _tick + 20,
			"weapon": "", "armor": "", "visible": false,
		}]
		return out


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	JourneyStart.at(saves, 0, 0)
	var view: Node3D = load(Driver.SCENE).instantiate()
	view.get_node("JourneySave").path = saves.get_current_dir().path_join("journey")
	root.add_child(view)
	current_scene = view
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	var cases := [_outdoors, _descend, _turn_back_midway, _pause_midway, _resume_below, _ascend, _dawn_below, _dawn_paused,
			_muted_world_is_the_same, _unseen_changes_nothing, _close_midway]
	await CaseRunner.run(self, cases, func() -> void:
		AudioServer.set_bus_mute(0, false)
		if drive != null:
			await drive.dispose(), func(ran: int) -> String:
		return "explore audio: %d cases" % ran)


## Takes the stairs by key and lets `view`, the driven one unless given, see it in a frame
## that moves no time.
func _stairs(unicode: int, view: Node3D = null) -> void:
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.physical_keycode = KEY_COMMA if unicode == 60 else KEY_PERIOD
		key.shift_pressed = true
		key.unicode = unicode
		key.pressed = pressed
		root.push_input(key)
	(view if view != null else drive.view).tick(0.0)


func _player(name: String) -> AudioStreamPlayer:
	return drive.view.sounds.get_node(name)


## Every looped player that is sounding, also one that some other code might have added.
func _loops() -> Array:
	var out := []
	for player: AudioStreamPlayer in drive.view.find_children("*", "AudioStreamPlayer", true, false):
		if player.playing and player.stream is AudioStreamOggVorbis and player.stream.loop:
			out.append(String(player.name))
	out.sort()
	return out


func _wait(seconds: float) -> void:
	for i in ceili(seconds / Driver.DT) + 1:
		drive.frame()


## No loop cuts in, out or up between two frames; `last` carries each one's level over.
## A settled loop is at 0.16 to 0.25, and v1's steepest fade moves 0.012 a frame.
func _smooth(last: Dictionary) -> String:
	for name: String in STREAMS:
		var level := db_to_linear(_player(name).volume_db) if _player(name).playing else 0.0
		if last.has(name) and absf(level - last[name]) > 0.02:
			return "%s jumped from %.3f to %.3f" % [name, last[name], level]
		last[name] = level
	return ""


## Only these loops sound, each the right file, endless and at v1's level.
func _settled(names: Array) -> String:
	if _loops() != names:
		return "expected %s to sound, got %s" % [names, _loops()]
	for name: String in names:
		var player := _player(name)
		var heard: String = player.get_meta("stream")
		if heard.get_file() != STREAMS[name] or not player.stream.loop:
			return "%s plays %s, loop %s" % [name, heard, player.stream.loop]
		if player.volume_db < SETTLED[name].x - 0.001 or player.volume_db > SETTLED[name].y + 0.001:
			return "%s settled at %.2f dB" % [name, player.volume_db]
	return ""


## Listens for `seconds`: only `cue` comes and goes over the bed, and it does.
func _far(cue: String, seconds: float) -> String:
	var heard := 0
	var count: int = drive.view.sounds.observe().distant.count
	for i in ceili(seconds / Driver.DT):
		drive.frame()
		var distant: Dictionary = drive.view.sounds.observe().distant
		if distant.cue != cue and distant.cue != "":
			return "heard %s, expected only %s" % [distant.cue, cue]
		if _outlasts(distant):
			return "%s sounds on after its end" % _player("Distant").stream.resource_path
		heard = distant.count - count
	return "" if heard > 0 else "no %s in %d s" % [cue, seconds]


## Whether the far-off sound goes on in the mixer though it is over for the game.
func _outlasts(distant: Dictionary) -> bool:
	return distant.cue == "" and _player("Distant").playing


func _steps() -> int:
	return drive.view.sounds.observe().steps


## Walks and checks that every footstep took the cue of the ground under the player. Like the
## stairs test, steps out of the line of a creature's raised blow and goes on past it.
func _walk(to: Vector2, heard: Dictionary = {}) -> String:
	var failure := _walk_once(to, heard, true)
	if failure == "raised":
		var creature := PastCreature.raised(drive)
		var towards := (Vector2(creature.position) / UNIT - drive.here()).normalized()
		failure = _walk_once(drive.here() + towards.orthogonal() * PastCreature.ASIDE, heard, false)
		if failure == "":
			failure = _walk_once(to, heard, false)
	return failure


func _walk_once(to: Vector2, heard: Dictionary, wary: bool) -> String:
	var count := [_steps()]
	return drive.walk_to(to, func() -> String:
		if wary and not PastCreature.raised(drive).is_empty():
			return "raised"
		var seen: Dictionary = drive.view.sounds.observe()
		if seen.steps == count[0]:
			return ""
		if seen.steps != count[0] + 1:
			return "%d footsteps in one frame" % (seen.steps - count[0])
		count[0] = seen.steps
		var port: RefCounted = drive.view.port
		var cell: Vector2i = port.snapshot.player.cell
		var ground: String = port.known_land()[cell].ground
		heard[ground] = heard.get(ground, 0) + 1
		return "" if seen.last_step.cue == Sounds.step_cue(ground) else "%s on %s" % [seen.last_step.cue, ground])


## From the start. Straight off, as the stairs test does: creatures that wander onto the road block it.
func _to_the_gate(heard := {}) -> String:
	var marker: Vector3 = drive.view.port.landmark_point()
	var failure := _walk(Vector2(drive.here().x, marker.z + 4.0), heard)
	if failure != "":
		return failure
	gate = Vector2(Driver.nearest_gate(drive.view.port).position) / UNIT
	return _walk(gate, heard)


func _outdoors() -> String:
	if _loops() != NIGHT:
		return "the journey opened with %s" % [_loops()]
	var heard := {}
	var failure := _to_the_gate(heard)
	print("  surface footsteps by ground: %s" % heard)
	if failure == "" and (heard.get("grass", 0) == 0 or heard.size() < 2):
		return "the route crossed only %s" % heard
	if failure == "":
		failure = _settled(NIGHT)
	return failure if failure != "" else _far("amb_gust", 40.0)


## Takes the stairs: the change itself makes no footstep, and nothing cuts in or out.
func _change(unicode: int, expected: Array) -> String:
	var steps := _steps()
	_stairs(unicode)
	if (drive.view.port.stairs.return_at != null) != (unicode == 62):
		return "the stairs did not change the floor"
	if _steps() != steps:
		return "the change of floor made a footstep"
	var both := NIGHT + BELOW
	both.sort()
	if _loops() != both:
		return "expected a crossfade of all four loops, got %s" % [_loops()]
	for name: String in expected:
		if _player(name).volume_db > -50.0:
			return "%s cut in at %.2f dB" % [name, _player(name).volume_db]
	return ""


## Two tiles away from the flight one has come down.
func _off_the_stairs() -> Vector2:
	return -2.0 * Vector2(drive.view.port.stairs.ways[0].towards)


func _descend() -> String:
	var failure := _change(62, BELOW)
	if failure != "":
		return failure
	# No level jumps on the way, and the music has changed before the slower bed.
	var last := {}
	for i in ceili(BED_FADE / Driver.DT) + 1:
		drive.frame()
		failure = _smooth(last)
		if failure != "":
			return failure
		if i == ceili(MUSIC_FADE / Driver.DT) and _loops() != ["AmbienceBelow", "AmbienceNight", "MusicBelow"]:
			return "after the music's fade: %s" % [_loops()]
	failure = _settled(BELOW)
	if failure == "":
		failure = _far("amb_drip", 20.0)
	if failure != "":
		return failure
	var heard := {}
	failure = _walk(drive.here() + _off_the_stairs(), heard)
	print("  footsteps below by ground: %s" % heard)
	# Each step already took its own ground's cue; the dungeon has no grass.
	if failure == "" and (heard.is_empty() or heard.has("grass")):
		return "heard %s below" % heard
	if failure == "":
		failure = drive.walk_to(Vector2(drive.view.port.stairs.return_at) / UNIT, func() -> String: return "")
	return failure


func _turn_back_midway() -> String:
	# However quickly the player changes their mind, a loop still sounding is turned around,
	# not started again. Longer up than down, so that no loop fades out on the way.
	var playing := {}
	var last := {}
	for turn in 7:
		_stairs(60 if turn % 2 == 0 else 62)
		for i in 8 if turn % 2 == 0 else 4:
			drive.frame()
			if _loops().size() != 4:
				return "turn %d sounds %s" % [turn, _loops()]
			var jump := _smooth(last)
			if jump != "":
				return jump
			for name: String in _loops():
				var playback := _player(name).get_stream_playback()
				if playing.get_or_add(name, playback) != playback:
					return "%s started over while it was still sounding" % name
	playing.clear()
	if drive.view.port.stairs.return_at != null:
		return "an odd number of changes should end outdoors"
	_wait(BED_FADE)
	var failure := _settled(NIGHT)
	if failure != "":
		return failure
	_stairs(62)
	_wait(BED_FADE)
	return _settled(BELOW)


func _pause_midway() -> String:
	_stairs(60)
	drive.frame()
	drive.hold(KEY_UP, true)
	drive.tap(KEY_SPACE)
	var steps := _steps()
	_wait(BED_FADE)
	var failure := _settled(NIGHT)
	if failure == "" and (_steps() != steps or not drive.view.port.snapshot.paused):
		failure = "footsteps sounded while paused"
	drive.hold(KEY_UP, false)
	drive.tap(KEY_SPACE)
	drive.frame()
	if failure != "":
		return failure
	failure = _walk(gate)
	if failure != "":
		return failure
	_stairs(62)
	_wait(BED_FADE)
	return _settled(BELOW)


func _seed_sounds(node: Node, value: int) -> void:
	if node is Sounds:
		node.rng_seed = value


func _resume_below() -> String:
	var old: Array[WeakRef] = []
	for name: String in _loops():
		old.append(weakref(_player(name).get_stream_playback()))
	# This seed starts and finishes a short drip within the four driven seconds.
	var seeded := _seed_sounds.bind(11)
	node_added.connect(seeded)
	drive.tap(KEY_F5)
	drive.tap(KEY_F9)
	drive.tap(KEY_F9)
	await scene_changed
	node_added.disconnect(seeded)
	# The surface loops and earlier effects stay out from the first frame on.
	current_scene.set_process(false)
	drive = Driver.new(self, null, null, current_scene)
	if old.any(func(ref: WeakRef) -> bool: return ref.get_ref() != null):
		return "the scene before the load is still sounding"
	if drive.view.port.stairs.return_at == null or _steps() != 0:
		return "expected to resume below without a footstep"
	var drip: AudioStreamPlayback
	for i in ceili(BED_FADE / Driver.DT) + 1:
		for player: AudioStreamPlayer in drive.view.find_children("*", "AudioStreamPlayer", true, false):
			if not player.playing or String(player.name) in BELOW:
				continue
			if player.name != "Distant":
				return "%s sounded after resuming below" % player.name
			var distant: Dictionary = drive.view.sounds.observe().distant
			var playback := player.get_stream_playback()
			if drip == null and player.stream.resource_path.get_file().match("amb_drip_??.ogg"):
				drip = playback
			if drip != playback or distant.cue != "amb_drip":
				return "unexpected distant sound after resuming below: %s" % player.stream.resource_path
		drive.frame()
	if drip == null or drive.view.sounds.observe().distant.cue != "" or _player("Distant").playing:
		return "expected a drip to start and finish below"
	return _settled(BELOW)


func _ascend() -> String:
	var failure := _change(60, NIGHT)
	if failure != "":
		return failure
	_wait(BED_FADE)
	failure = _settled(NIGHT)
	if failure != "":
		return failure
	var heard := {}
	failure = _walk(gate + Vector2(0.0, 3.0), heard)
	print("  footsteps after the return by ground: %s" % heard)
	if failure == "" and heard.is_empty():
		return "no footsteps after the return"
	return failure


func _hour() -> int:
	return drive.view.port.snapshot.clock.hour


## Lets the world run until `minute` past `hour`, in single frames for the last minute.
func _run_until(hour: int, minute: int) -> String:
	while true:
		var clock: Dictionary = drive.view.port.snapshot.clock
		var left: int = hour * 60 + minute - (clock.hour * 60 + clock.minute)
		if left < 0:
			return "missed %02d:%02d at %s" % [hour, minute, clock]
		if left == 0:
			return ""
		drive.frame(5.0 if left > 1 else Driver.DT)
	return ""


## Day breaks while the player is below. Nothing of it is heard there; going up meets the
## day and not the night that was left behind. The journey is saved at the gate first, for
## the same dawn met outdoors.
func _dawn_below() -> String:
	await drive.dispose()
	JourneyStart.at(saves, 5, 45)
	drive = Driver.new(self, WorldPort.begin(WorldPort.SEED).world)
	var failure := _to_the_gate()
	if failure == "":
		failure = _run_until(5, 58)
	if failure != "":
		return failure
	if drive.view.port.save_journey(saves.get_current_dir().path_join("dawn")) != "":
		return "could not save before the dawn"
	_stairs(62)
	_wait(BED_FADE)
	while _hour() == 5:
		if _loops() != BELOW or drive.view.sounds.observe().distant.cue not in ["amb_drip", ""]:
			return "before the dawn, below: %s" % [drive.view.sounds.observe()]
		drive.frame()
	_wait(BED_FADE)
	failure = _settled(BELOW)
	if failure != "":
		return failure
	_stairs(60)
	var last := {}
	for i in ceili(BED_FADE / Driver.DT) + 1:
		drive.frame()
		if _player("AmbienceNight").playing:
			return "the night came back at %s" % [drive.view.port.snapshot.clock]
		failure = _smooth(last)
		if failure != "":
			return failure
	failure = _settled(DAY)
	return failure if failure != "" else _far("amb_bird", 30.0)


## Resumed at the gate before the same dawn and paused a minute before it, the night holds
## however long that takes; then the day takes over smoothly, and the music, which is the
## same, plays on. The dusk runs the same way back, which sounds_test checks hour by hour.
func _dawn_paused() -> String:
	await drive.dispose()
	drive = Driver.new(self, WorldPort.resume_journey(saves.get_current_dir().path_join("dawn")).world)
	var failure := _run_until(5, 59)
	if failure != "":
		return failure
	drive.tap(KEY_SPACE)
	_wait(30.0)
	failure = _settled(NIGHT)
	if failure == "" and not drive.view.port.snapshot.paused:
		failure = "the world did not pause"
	drive.tap(KEY_SPACE)
	var music := _player("Music").get_stream_playback()
	var last := {}
	while failure == "" and _hour() == 5:
		drive.frame()
		failure = _smooth(last)
	if failure == "" and _loops() != ["Ambience", "AmbienceNight", "Music"]:
		failure = "dawn sounds %s" % [_loops()]
	for i in ceili(BED_FADE / Driver.DT) + 1:
		drive.frame()
		if failure == "":
			failure = _smooth(last)
	if failure == "":
		failure = _settled(DAY)
	if failure == "" and _player("Music").get_stream_playback() != music:
		failure = "dawn started the music over"
	return failure if failure != "" else _far("amb_bird", 30.0)


## The same save played twice with the same keys, once muted: the creatures below and
## everything else the world reports agree tick for tick.
func _muted_world_is_the_same() -> String:
	var failure := _walk(gate)
	if failure != "":
		return failure
	_stairs(62)
	drive.frame()
	var path := saves.get_current_dir().path_join("twin")
	if drive.view.port.save_journey(path) != "":
		return "could not save the twin"
	await drive.dispose()
	var told := []
	for muted in [false, true]:
		drive = Driver.new(self, WorldPort.resume_journey(path).world)
		# The screen applies the saved volume when it is made, so the player's choice comes after it.
		drive.view.graphics.preview_volume(0 if muted else 100)
		var told_now := []
		drive.face(_off_the_stairs())
		drive.hold(KEY_UP, true)
		for i in 300:
			drive.frame()
			if AudioServer.is_bus_mute(0) != muted:
				return "the sound was %s in frame %d" % ["on" if muted else "off", i]
			told_now.append([drive.view.port.snapshot, drive.view.port.objects])
		drive.hold(KEY_UP, false)
		if _steps() == 0:
			return "the twin did not walk"
		told.append(told_now)
		await drive.dispose()
	AudioServer.set_bus_mute(0, false)
	return "" if told[0] == told[1] else "muting changed the world"


## A creature the player only remembers leaves every choice, level and voice as it was.
func _unseen_changes_nothing() -> String:
	var told := []
	# Before its first frame, so both runs draw the same chances.
	var seeded := _seed_sounds.bind(5)
	node_added.connect(seeded)
	for haunted in [false, true]:
		var world := Haunted.new(World.meadow(Vector2i(30, 30)), Vector2(15.5, 25.5))
		world.haunted = haunted
		drive = Driver.new(self, world)
		var told_now := []
		drive.hold(KEY_UP, true)
		for i in 150:
			drive.frame()
			told_now.append(drive.view.sounds.observe().duplicate(true))
			for player: AudioStreamPlayer in drive.view.sounds.find_children("Combat*", "AudioStreamPlayer", false, false):
				if player.playing:
					return "an unseen creature was heard"
		drive.hold(KEY_UP, false)
		if told_now.back().steps == 0:
			return "the haunted walk made no footsteps"
		told.append(told_now)
		await drive.dispose()
	drive = null
	node_added.disconnect(seeded)
	return "" if told[0] == told[1] else "an unseen creature changed the sounds"


## Closing in the middle of a crossfade lets the drip and all four loops go, and stairs taken while the
## mixer releases them start nothing.
func _close_midway() -> String:
	drive = Driver.new(self, WorldPort.resume_journey(saves.get_current_dir().path_join("twin")).world)
	# The twin was saved on the landing; step off it and back to take the stairs.
	var landing := Vector2(drive.view.port.stairs.return_at) / UNIT
	var failure := drive.walk_to(landing + _off_the_stairs(), func() -> String: return "")
	if failure == "":
		failure = drive.walk_to(landing, func() -> String: return "")
	if failure != "":
		return failure
	var begun: int = drive.view.sounds.observe().distant.count
	for i in ceili(40.0 / Driver.DT):
		if drive.view.sounds.observe().distant.count > begun:
			break
		drive.frame()
	_stairs(60)
	if drive.view.port.stairs.return_at != null:
		return "the stairs refused: %s" % drive.view.port.last_refusal
	drive.frame()
	var drip: AudioStreamPlayer = drive.view.sounds.get_node("Distant")
	var refs: Array[WeakRef] = [weakref(drip.get_stream_playback())]
	for name: String in _loops():
		refs.append(weakref(_player(name).get_stream_playback()))
	if refs.size() != 5 or not drip.playing:
		return "expected a drip and four loops midway, got %d" % refs.size()
	var view := drive.view
	drive = null
	var closing: Callable = func() -> void:
		await view.close()
		view.free()
	closing.call()
	_stairs(62, view)
	for player: AudioStreamPlayer in view.find_children("*", "AudioStreamPlayer", true, false):
		if player.playing:
			return "%s started while closing" % player.name
	if drip.playing:
		return "the drip went on while closing"
	var until := Time.get_ticks_msec() + 2 * Sounds.RELEASE_TIMEOUT_MS
	while is_instance_valid(view) and Time.get_ticks_msec() < until:
		await process_frame
	if is_instance_valid(view) or refs.any(func(ref: WeakRef) -> bool: return ref.get_ref() != null):
		return "a loop outlived the scene"
	return ""
