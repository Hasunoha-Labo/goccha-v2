extends SceneTree
## Hold the real mixer past the old 100 ms wait, either briefly or until disposal.

const Sounds := preload("res://actor/protagonist_sounds.gd")
const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const BRIEF_MS := 200
const WATCHDOG_MS := 2500


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var cases := [
		_close.bind("idle"), _close.bind("walking"),
		_close.bind("footstep"), _close.bind("Music"), _close.bind("AmbienceNight"),
		_stalled,
	]
	await CaseRunner.run(self, cases, func() -> void: pass, func(ran: int) -> String:
		return "explore close: %d cases" % ran)


func _playing(players: Array[Node]) -> Array[WeakRef]:
	var refs: Array[WeakRef] = []
	for player: AudioStreamPlayer in players:
		if player.playing:
			refs.append(weakref(player.get_stream_playback()))
	return refs


func _alive(ref: WeakRef) -> bool:
	return ref.get_ref() != null


# Release the mixer even if the tree exits during a locked wait.
func _lock_mixer() -> void:
	root.tree_exiting.connect(AudioServer.unlock, CONNECT_ONE_SHOT)
	AudioServer.lock()


func _unlock_mixer() -> void:
	AudioServer.unlock()
	root.tree_exiting.disconnect(AudioServer.unlock)


func _drain(refs: Array[WeakRef]) -> void:
	var until := Time.get_ticks_msec() + WATCHDOG_MS
	while refs.any(_alive) and Time.get_ticks_msec() < until:
		await process_frame


## Let every other source leave the mixer first. For the footstep, walk far
## enough to reuse the voices, drain the first twelve steps and take one more.
func _isolate(drive: Driver, players: Array[Node], source: String) -> bool:
	if source == "footstep":
		drive.hold(KEY_UP, true)
		_walk_until(drive, 12)
	var stopped: Array[WeakRef] = []
	for player: AudioStreamPlayer in players:
		if player.playing and player.name != source:
			stopped.append(weakref(player.get_stream_playback()))
			player.stop()
	await _drain(stopped)
	return not stopped.any(_alive)


func _walk_until(drive: Driver, steps: int) -> void:
	for i in 120:
		if drive.view.sounds.observe().steps >= steps:
			break
		drive.frame()


func _close(source: String) -> String:
	var drive := Driver.new(self)
	var players := drive.view.find_children("*", "AudioStreamPlayer", true, false)
	var isolated := source != "idle" and source != "walking"
	# A distant sound may start any time after 2.5 s; an isolated close counts only its source.
	if isolated:
		players.assign(players.filter(func(player: Node) -> bool: return player.name != "Distant"))
	if isolated and not await _isolate(drive, players, source):
		drive.hold(KEY_UP, false)
		await drive.dispose()
		return "%s: other sources still alive" % source

	_lock_mixer()
	if source == "walking":
		# Until a footstep has just begun, which the close then cuts off.
		drive.hold(KEY_UP, true)
		_walk_until(drive, 3)
	elif source == "footstep":
		_walk_until(drive, 13)
		drive.hold(KEY_UP, false)
	# Keep the real process loop and any held key active during shutdown.
	drive.view.set_process(true)
	var refs := _playing(players)
	var steps: int = drive.view.sounds.observe().steps
	var loops := 0
	for player: AudioStreamPlayer in players:
		if player.playing and player.stream is AudioStreamOggVorbis:
			loops += 1
	drive.dispose()
	var until := Time.get_ticks_msec() + BRIEF_MS
	while Time.get_ticks_msec() < until:
		await process_frame
	var early := not is_instance_valid(drive.view)
	var restarted := not early and not _playing(players).is_empty()
	var live := refs.all(_alive)
	_unlock_mixer()
	if source == "walking":
		drive.hold(KEY_UP, false)
	while is_instance_valid(drive.view):
		# Idle has exactly the two observed loops. If they died after close's
		# last poll, its next process_frame must finish close and free the view.
		var released := source == "idle" and not refs.any(_alive)
		await process_frame
		if released and is_instance_valid(drive.view):
			return "idle: still closing one frame after playback release"
	var survived := refs.any(_alive)
	await _drain(refs)
	if isolated:
		if refs.size() != 1 or (source == "footstep" and steps != 13):
			return "%s: started %d sources after %d steps" % [source, refs.size(), steps]
	elif loops != 2 or (refs.size() > loops) != (source == "walking"):
		return "%s: started %d loops and %d voices" % [source, loops, refs.size() - loops]
	if early or not live:
		return "%s: scene or playback freed while the mixer was blocked" % source
	if restarted:
		return "%s: sound still playing during close" % source
	if survived:
		return "%s: playback outlived disposal" % source
	return ""


func _stalled() -> String:
	var drive := Driver.new(self)
	var refs := _playing(drive.view.find_children("*", "AudioStreamPlayer", true, false))
	paused = true
	_lock_mixer()
	var start := Time.get_ticks_msec()
	drive.dispose()
	# dispose() has now set its deadline and subscribed to process_frame
	# before us. Give it one poll after even the latest possible deadline.
	# This also bounds the wait if the mixer never releases the playbacks.
	var deadline := Time.get_ticks_msec() + Sounds.RELEASE_TIMEOUT_MS
	while is_instance_valid(drive.view) and Time.get_ticks_msec() < deadline:
		await process_frame
	if is_instance_valid(drive.view):
		await process_frame
	var elapsed := Time.get_ticks_msec() - start
	var disposed := not is_instance_valid(drive.view)
	var live := refs.all(_alive)
	_unlock_mixer()
	paused = false
	await _drain(refs)
	if not disposed:
		return "still closing after %d ms with a stalled mixer" % elapsed
	if refs.size() != 2 or not live or refs.any(_alive):
		return "expected both loops to survive until unlock and then drain"
	if elapsed < Sounds.RELEASE_TIMEOUT_MS:
		return "stalled mixer: disposed after %d ms" % elapsed
	return ""
