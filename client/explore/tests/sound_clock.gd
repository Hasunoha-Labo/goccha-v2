extends Node
## The time in which the sounds of a driven scene run: that of its own frames. Driver puts one into each.
##
## The engine mixes in real time on a thread of its own, also headless, and the shortest sound lasts 64 ms. A
## script that drives many frames in one of the engine's, or a machine that stands still for a moment, would
## find a sound over or still running by chance. So while a driven scene is in the tree the engine's mixer is
## held back, and each frame of the scene plays its sounds on by as much as that frame lasts. A sound ends by
## itself after its own length, however long the machine takes, and one that is over sooner was stopped.
## The loops, which never end, stay where they are. What ends here does not emit `finished`; the game does
## not use it.
## A film that the engine writes with its sound (quiet_film.gd) is left alone: there it mixes by the frame.

const NAME := "SoundClock"
## As good as standing still: an hour of the machine is a third of a second of sound.
const HELD_BACK := 0.0001

## How many driven scenes are in the tree. A script may have two at once.
static var _scenes := 0


## The clock of `view`, which gets one unless it has it already.
static func of(view: Node) -> Node:
	var clock := view.get_node_or_null(NAME)
	if clock == null:
		clock = new()
		clock.name = NAME
		view.add_child(clock)
	return clock


func _enter_tree() -> void:
	_scenes += 1
	if not OS.has_feature("movie"):
		AudioServer.playback_speed_scale = HELD_BACK


func _exit_tree() -> void:
	_scenes -= 1
	if _scenes == 0:
		AudioServer.playback_speed_scale = 1.0


## A scene that is left to run by itself, not frame by frame through the driver.
func _process(delta: float) -> void:
	if get_parent().is_processing():
		run(delta)


## Plays every sound that is under way on by `dt` seconds and lets go of those that end in it.
func run(dt: float) -> void:
	var sounds: Node = get_parent().get("sounds")
	if dt <= 0.0 or sounds == null or OS.has_feature("movie"):
		return
	for player in sounds.get_children():
		if not player is AudioStreamPlayer or not player.playing or player.stream.get("loop") == true:
			continue
		var playback: AudioStreamPlayback = player.get_stream_playback()
		AudioServer.lock()
		AudioServer.playback_speed_scale = 1.0
		playback.mix_audio(player.pitch_scale, roundi(dt * AudioServer.get_mix_rate()))
		AudioServer.playback_speed_scale = HELD_BACK
		AudioServer.unlock()
		if not playback.is_playing():
			player.stop()
