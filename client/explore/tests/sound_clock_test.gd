extends SceneTree
## Every sound that the game plays once starts where it should and ends by itself after its own length of the
## scene's time, however long the machine takes (sound_clock.gd). What stops a sound is tested where it
## happens: combat_view_test.gd, explore_audio_test.gd, explore_close_test.gd.

const Driver := preload("res://explore/tests/driver.gd")
const World := preload("res://explore/tests/scripted_world.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const CombatAudio := preload("res://actor/combat_audio.gd")
const Sounds := preload("res://actor/protagonist_sounds.gd")
const PICKS := 200
## Longer than the shortest sound [ms].
const STALL_MS := 100
## The mixer takes the first 128 samples as it starts a sound, and a frame is a whole number of them [s].
const TAKEN := 0.004


## A meadow with nobody but the player, whom the combat view has to see to let them be heard.
class Alone extends World:
	func object_snapshot() -> Dictionary:
		var out := super()
		out.combatants = [{"observed_id": 0, "kind": "player", "position": Vector2i(_position * GocchaExplore.UNITS_PER_TILE),
			"heading": 0.0, "phase": "idle", "phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": ""}]
		return out


var drive: Driver
var rng := RandomNumberGenerator.new()


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	rng.seed = 436
	drive = _scene()
	await CaseRunner.run(self, [_combat, _world, _steps, _two_scenes, _by_itself], func() -> void:
		await drive.dispose(), func(ran: int) -> String: return "sound clock: %d cases" % ran)


func _scene() -> Driver:
	return Driver.new(self, Alone.new(World.meadow(Vector2i(20, 20)), Vector2(8.5, 8.5)))


## Plays what `start` starts and returns the player of, until every one of `paths` was heard to its end.
func _all(paths: Array, start: Callable) -> String:
	var left := paths.duplicate()
	for i in PICKS:
		var player: AudioStreamPlayer = start.call()
		var path := player.stream.resource_path
		if not left.has(path):
			continue
		left.erase(path)
		var strike := 0.0
		for cue: String in Sounds.STEP_STRIKES:
			if path.contains(cue):
				strike = Sounds.STEP_STRIKES[cue][path.get_basename().right(2).to_int() - 1][0]
		var failure := _lasts(player, (player.stream.get_length() - strike) / player.pitch_scale)
		if failure != "":
			return "%s %s" % [path.get_file(), failure]
		if left.is_empty():
			return ""
	return "never heard %s" % [left]


## In frames of any length, one of which the machine takes long over.
func _lasts(player: AudioStreamPlayer, length: float) -> String:
	var spent := 0.0
	var dt := 0.0
	OS.delay_msec(STALL_MS)
	while player.playing and spent < length + 1.0:
		dt = rng.randf_range(0.001, 0.05)
		drive.frame(dt)
		spent += dt
	return "" if spent > length - TAKEN and spent - dt < length + TAKEN else "sounds for %.3f s, not %.3f" % [spent, length]


func _combat() -> String:
	var sounds: Node = drive.view.sounds
	for cue: String in CombatAudio.CUES:
		var failure := _all(CombatAudio.paths(cue), func() -> AudioStreamPlayer:
			var voice: AudioStreamPlayer = sounds._combat_voices[sounds._next_combat]
			sounds.combat_cue(0, cue)
			return voice)
		if failure != "":
			return failure
	return ""


func _world() -> String:
	var sounds: Node = drive.view.sounds
	for cue: String in Sounds.WORLD_CUES:
		var paths: Array = Sounds.WORLD_CUES[cue][2].map(func(n: int) -> String:
			return "%sworld/%s_%02d.wav" % [Sounds.DIR, cue, n])
		var failure := _all(paths, func() -> AudioStreamPlayer:
			sounds.world_cue(cue)
			return sounds._world_voice)
		if failure != "":
			return failure
	return ""


func _steps() -> String:
	var sounds: Node = drive.view.sounds
	for ground: String in ["grass", "dirt"]:
		var paths: Array = sounds._steps[Sounds.STEP_SOUNDS[ground]].streams.map(func(s: AudioStream) -> String:
			return s.resource_path)
		var failure := _all(paths, func() -> AudioStreamPlayer:
			var voice: AudioStreamPlayer = sounds._voices[sounds._next_voice]
			sounds._ground = ground
			sounds.step()
			return voice)
		if failure != "":
			return failure
	return ""


## Only with the last driven scene does the engine's mixer go on in its own time.
func _two_scenes() -> String:
	var other := _scene()
	await other.dispose()
	drive.view.sounds.combat_cue(0, "swing_light")
	OS.delay_msec(STALL_MS)
	var sounding := _sounding()
	await drive.dispose()
	var after := AudioServer.playback_speed_scale
	drive = _scene()
	return "" if sounding == 1 and after == 1.0 else "%d sounds left beside a scene that closed, then the mixer goes at %s" % [sounding, after]


func _sounding() -> int:
	return drive.view.sounds._combat_voices.filter(func(voice: AudioStreamPlayer) -> bool: return voice.playing).size()


## A scene that the engine runs plays its sounds by the engine's frames.
func _by_itself() -> String:
	drive.view.set_process(true)
	drive.view.sounds.combat_cue(0, "hit")
	var longest: float = CombatAudio.paths("hit").map(func(path: String) -> float: return load(path).get_length()).max()
	var spent := 0.0
	while _sounding() > 0 and spent < longest + 1.0:
		await process_frame
		spent += root.get_process_delta_time()
	drive.view.set_process(false)
	return "" if spent < longest + 1.0 else "a hit still sounds after %.2f s" % spent
