extends SceneTree
## Plays the protagonist's sounds the way the view would: footsteps from the
## figure's footstep events, and the ambience bed and music of each place.
## Cue levels are read from the provenance manifest, which recorded v1's audio
## manifest entries, not from the sound node.

const Figure := preload("res://actor/protagonist_figure.gd")
const Sounds := preload("res://actor/protagonist_sounds.gd")
const EditedContent := preload("res://explore/tests/edited_content.gd")
const WorldPort := preload("res://explore/world_port.gd")
const PROVENANCE := "../provenance/p1/manifest.json"
const DT := 1.0 / 60.0
## v1 src/view/sound_engine.gd: steps play this much down while walking and
## sway by up to 1.5 dB each step.
const V1_WALK_TRIM_DB := {"step_grass": -7.0, "step_dirt": -4.0}
const V1_WALK_SWAY_DB := 1.5
## v1 src/view/sound_engine.gd BGM bus level and src/view/ambience.gd breath range.
const V1_BGM_BUS_DB := -16.0
const V1_BREATH_DB := Vector2(-11.0, 0.0)
## v1 src/view/ambience.gd and ambience_rules.gd: the wait after entering a place, the wait
## from one distant sound to the next, an answer's wait and the level under the cue's.
const V1_FIRST_SEC := Vector2(2.5, 7.0)
const V1_ANSWER_SEC := Vector2(0.9, 2.4)
const V1_DISTANT_DB := Vector2(-7.0, 0.0)
const BED_FADE_SEC := 4.0
## How finely a recorded step is looked at, how soon it has to strike and for how long that lasts,
## how much louder than all after it, and how much the variants may differ.
const WINDOW_MS := 10
const AT_ONCE_MS := 20
const ONE_STRIKE_MS := 45
const STANDS_OUT_DB := 10.0
const ALIKE_DB := 5.0
const NOON := 12
const MIDNIGHT := 0

var cues := {}
var cases := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var path := ProjectSettings.globalize_path("res://").path_join(PROVENANCE)
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not manifest is Dictionary:
		push_error("cannot read the provenance manifest at %s" % path)
		quit(1)
		return
	for entry: Dictionary in manifest.files:
		if entry.has("v1_audio_manifest"):
			var record: Dictionary = entry.v1_audio_manifest
			var file := "res://" + String(entry.path).trim_prefix("client/")
			var cue: Dictionary = cues.get_or_add(record.pointer[1], record.cue.merged({"path": file, "gains": {}}))
			cue.gains[file] = float(record.variant.get("gain_db", 0.0))
	for check in _checks():
		var failure: String = await check.call()
		cases += 1
		if failure != "":
			push_error("%s: %s" % [check.get_method(), failure])
			quit(1)
			return
	print("sound checks ran: %d" % cases)
	# Let the audio server drop the stopped playbacks before exiting.
	for i in 10:
		OS.delay_msec(20)
		await process_frame
	print("GOCCHA_TEST_OK")
	quit()


func _checks() -> Array[Callable]:
	return [
		_footsteps_vary_the_v1_way.bind("grass", "step_grass"),
		_footsteps_vary_the_v1_way.bind("dirt", "step_dirt"),
		_a_step_strikes_once_and_at_once,
		_a_strike_dies_away_as_it_sounds,
		_each_ground_has_its_step,
		_a_step_goes_by_how_its_ground_rings,
		_steps_go_by_the_definitions_of_the_world,
		_a_louder_step_is_louder,
		_footsteps_follow_the_figure_and_stop_while_paused,
		_ambience_and_music_loop_at_their_levels.bind(false, NOON, "amb_day", "wilderness"),
		_ambience_and_music_loop_at_their_levels.bind(false, MIDNIGHT, "amb_night", "wilderness"),
		_ambience_and_music_loop_at_their_levels.bind(true, NOON, "amb_cave", "dungeon"),
		_the_bed_follows_the_hours_of_daylight,
		_distant_sounds_come_and_go.bind(false, NOON, "amb_bird", Vector2(5.0, 15.0), true),
	]


func _sounds(rng_seed := 11) -> Node:
	var sounds: Node = Sounds.new()
	sounds.rng_seed = rng_seed
	root.add_child(sounds)
	return sounds


func _footsteps_vary_the_v1_way(ground: String, key: String) -> String:
	var cue: Dictionary = cues.get(key, {})
	if cue.is_empty():
		return "the provenance manifest has no %s cue" % key
	var sounds := _sounds()
	sounds.advance(0.0, false, ground, NOON)
	var jitter: float = cue.pitch_jitter
	var used := {}
	var last := ""
	var louder := 0
	var higher := 0
	var count := 600
	for i in count:
		sounds.step(&"foot_l" if i % 2 == 0 else &"foot_r")
		var heard: Dictionary = sounds.observe().last_step
		if heard.stream == last:
			sounds.free()
			return "variant %s played twice in a row" % last
		last = heard.stream
		used[last] = true
		if not cue.gains.has(last):
			sounds.free()
			return "unexpected footstep stream %s" % last
		var base: float = cue.volume_db + cue.gains[last] + V1_WALK_TRIM_DB[key] + _strike(key, last)[1]
		if absf(heard.volume_db - base) > V1_WALK_SWAY_DB + 0.0001:
			sounds.free()
			return "step at %.2f dB, outside %.1f ± %.1f dB" % [heard.volume_db, base, V1_WALK_SWAY_DB]
		if absf(heard.pitch - 1.0) > jitter + 0.0001:
			sounds.free()
			return "step pitch %.3f outside 1 ± %.2f" % [heard.pitch, jitter]
		louder += 1 if heard.volume_db > base else 0
		higher += 1 if heard.pitch > 1.0 else 0
	sounds.free()
	if used.size() != 6:
		return "only %d of the 6 %s variants played" % [used.size(), key]
	if louder < count / 3 or louder > count * 2 / 3 or higher < count / 3 or higher > count * 2 / 3:
		return "volume and pitch should sway both ways: %d louder, %d higher of %d" % [louder, higher, count]
	return ""


## From where and by how much louder the variant at `path` is played.
func _strike(key: String, path: String) -> Array:
	var number := path.get_basename().right(2).to_int()
	return Sounds.STEP_STRIKES[key][number - 1] if Sounds.STEP_STRIKES.has(key) else [0.0, 0.0]


## One foot is one strike, at once: whatever variant is played, its loudest is as it begins, and
## nothing that another foot could be taken for comes after it. All are about as loud.
func _a_step_strikes_once_and_at_once() -> String:
	for key: String in V1_WALK_TRIM_DB:
		var peaks := []
		for path: String in cues[key].gains:
			var strike := _strike(key, path)
			var bytes := FileAccess.get_file_as_bytes(path)
			var data := bytes.slice(bytes.find(0x64, 36) + 8)
			var levels := PackedFloat32Array()
			for at in range(roundi(float(strike[0]) * 1000.0), data.size() / 2 * 1000 / 44100 - WINDOW_MS):
				var sum := 0.0
				for i in range(at * 44100 / 1000, (at + WINDOW_MS) * 44100 / 1000, 4):
					sum += pow(data.decode_s16(i * 2) / 32768.0, 2.0)
				var after := at / 1000.0 - float(strike[0])
				levels.append(sum * db_to_linear(2.0 * Sounds.dying_db(after) if Sounds.STEP_STRIKES.has(key) else 0.0))
			var loudest := 0
			for i in levels.size():
				loudest = i if levels[i] > levels[loudest] else loudest
			var later := 0.0
			for i in range(loudest + ONE_STRIKE_MS, levels.size()):
				later = maxf(later, levels[i])
			var down := 10.0 * log(levels[loudest] / maxf(later, 1e-9)) / log(10.0)
			if loudest > AT_ONCE_MS or down < STANDS_OUT_DB:
				return "%s is loudest %d ms on, and %.1f dB less later" % [path, loudest, down]
			peaks.append(10.0 * log(levels[loudest]) / log(10.0) + float(strike[1]) + float(cues[key].gains[path]))
		print("  %s: strikes from %.1f to %.1f dB" % [key, peaks.min(), peaks.max()])
		if peaks.max() - peaks.min() > ALIKE_DB:
			return "variants of %s differ by %.1f dB: %s" % [key, peaks.max() - peaks.min(), peaks]
	return ""


## The voice that plays a step goes down as reckoned above, also where it was cut short before.
func _a_strike_dies_away_as_it_sounds() -> String:
	var sounds := _sounds()
	sounds.advance(0.0, false, "stone", NOON)
	for i in 2 * Sounds.STEP_VOICES:
		sounds.step()
	var loud: float = sounds.observe().last_step.volume_db
	var last: AudioStreamPlayer = sounds._voices[(sounds._next_voice + Sounds.STEP_VOICES - 1) % Sounds.STEP_VOICES]
	var began := last.volume_db
	var until := Time.get_ticks_msec() + 300
	while Time.get_ticks_msec() < until:
		await process_frame
	var ended := last.volume_db
	sounds.free()
	return "" if absf(began - loud) < 0.01 and absf(ended - loud - Sounds.DIED_DB) < 0.01 else \
			"a step of %.1f dB begins at %.1f and ends at %.1f" % [loud, began, ended]


## Every walkable ground in the simulation and in substances.json plays a valid step cue
## from its substance's ring, including rock; only "" and "unknown" stay silent.
func _each_ground_has_its_step() -> String:
	var substances: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(WorldPort.content_root.path_join("content/materials/substances.json")))
	var materials: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(WorldPort.content_root.path_join("content/materials/materials.json")))
	var by_id := {}
	for row: Dictionary in substances.records + materials.records:
		by_id[row.id] = row.properties_percent
	var world_grounds: Array = Array(GocchaExplore.frontier(7).terrain(Vector2i.ZERO, Vector2i.ONE).ground_names).filter(
			func(g: String) -> bool: return g != "unknown")
	var defined_grounds: Array = substances.grounds.keys()
	world_grounds.sort()
	defined_grounds.sort()
	if world_grounds != defined_grounds:
		return "world grounds %s differ from substances.json grounds %s" % [world_grounds, defined_grounds]
	var sounds := _sounds()
	var heard := {}
	for ground: String in defined_grounds + ["", "unknown"]:
		sounds.advance(0.0, true, ground, NOON)
		var before: int = sounds.observe().steps
		sounds.step(&"foot_l")
		var seen: Dictionary = sounds.observe()
		heard[ground] = seen.last_step.cue if seen.steps > before else "silent"
	sounds.free()
	for ground: String in defined_grounds:
		var props: Dictionary = by_id[substances.grounds[ground]]
		var expected := Sounds.cue_for_ring(roundi(float(props.hardness)) * (100 - roundi(float(props.absorbent))))
		if not Sounds.STEP_CUES.has(heard[ground]) or heard[ground] != expected:
			return "%s played %s, expected %s" % [ground, heard[ground], expected]
	if heard["grass"] != "step_grass" or heard["dirt"] != "step_dirt" or heard["rock"] != Sounds.HARD_GROUND \
			or heard["stone"] != Sounds.HARD_GROUND or heard[""] != "silent" or heard["unknown"] != "silent":
		return "footsteps by ground: %s" % heard
	return ""


## The harder ground rings, the further its step is from turf: the cues change once each, at the bounds.
func _a_step_goes_by_how_its_ground_rings() -> String:
	for ring in range(0, 10001):
		var expected := "step_grass" if ring < Sounds.SOFT_RING else "step_dirt" if ring < Sounds.HARD_RING else Sounds.HARD_GROUND
		if Sounds.cue_for_ring(ring) != expected:
			return "ground that rings %d plays %s, expected %s" % [ring, Sounds.cue_for_ring(ring), expected]
	return ""


## Steps go by the definitions the world reads, wherever those are, and not by the shipped ones. Where
## they cannot be read a step is silent.
func _steps_go_by_the_definitions_of_the_world() -> String:
	var shipped := WorldPort.content_root
	var dir := DirAccess.create_temp("steps")
	var paved := dir.get_current_dir().path_join("paved")
	var failure := EditedContent.put(paved, {"materials/substances": ['"grass": "grass"', '"grass": "stone"']})
	if failure == "":
		for of: Array in [[shipped, "step_grass"], [paved, Sounds.HARD_GROUND], [dir.get_current_dir(), "silent"], [shipped, "step_grass"]]:
			WorldPort.content_root = of[0]
			var sounds := _sounds()
			sounds.advance(0.0, false, "grass", NOON)
			# What cannot be read is told of in the log, as it should be.
			Engine.print_error_messages = of[1] != "silent"
			for i in 2:
				sounds.step()
			Engine.print_error_messages = true
			var seen: Dictionary = sounds.observe()
			sounds.free()
			var heard: String = seen.last_step.cue if seen.steps > 0 else "silent"
			if heard != of[1]:
				failure = "grass by the definitions in %s played %s, expected %s" % [of[0], heard, of[1]]
				break
	WorldPort.content_root = shipped
	return failure


## A plain walk is at its cue's level, whatever is further heard is louder and never drowns the
## rest, and the last foot of a walk comes down as loud as the one before it.
func _a_louder_step_is_louder() -> String:
	var levels := []
	for permille: int in [0, 1, 300, 650, 1000, 1300, 2000, 5000, 15000, 25000, 0]:
		var sounds := _sounds()
		if permille == 0 and not levels.is_empty():
			sounds.advance(0.0, false, "grass", NOON, 25000)
		sounds.advance(0.0, false, "grass", NOON, permille)
		sounds.step(&"foot_l")
		levels.append(sounds.observe().last_step.volume_db)
		sounds.free()
	# The same seed each time, so only the loudness differs.
	var plain: float = levels.pop_front()
	var after: float = levels.pop_back()
	if levels[3] != plain or after != levels[-1]:
		return "a plain walk or a last step is off its level: %s" % [levels]
	for i in range(1, levels.size()):
		if levels[i] <= levels[i - 1]:
			return "no louder for being heard further: %s" % [levels]
	if levels[-1] > plain + 14.0 or levels[0] < plain - 14.0:
		return "out of the mix: %s" % [levels]
	return ""


func _footsteps_follow_the_figure_and_stop_while_paused() -> String:
	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	var sounds := _sounds()
	sounds.advance(0.0, false, "grass", NOON)
	sounds.follow(figure)
	var position := Vector3.ZERO
	var events := [0]
	figure.footstep.connect(func(_foot: StringName) -> void: events[0] += 1)
	for i in 180:
		position += Vector3(0.6, 0.0, 0.8) * 2.4 * DT
		figure.place(position, atan2(0.6, 0.8))
		figure.advance(DT)
	var running: int = sounds.observe().steps
	if running == 0 or running != events[0]:
		return _free(figure, sounds, "running gave %d footstep events and %d sounds" % [events[0], running])
	figure.paused = true
	for i in 180:
		position += Vector3(0.6, 0.0, 0.8) * 2.4 * DT
		figure.place(position, atan2(0.6, 0.8))
		figure.advance(DT)
	if sounds.observe().steps != running:
		return _free(figure, sounds, "footsteps sounded while paused")
	return _free(figure, sounds, "")


func _ambience_and_music_loop_at_their_levels(below: bool, hour: int, bed_key: String, music_key: String) -> String:
	var bed: Dictionary = cues.get(bed_key, {})
	var music: Dictionary = cues.get(music_key, {})
	if bed.is_empty() or music.is_empty():
		return "the provenance manifest lacks %s or %s" % [bed_key, music_key]
	var sounds := _sounds()
	if sounds.observe().ambience != {} or sounds.observe().bgm != {}:
		sounds.free()
		return "a loop sounded before any place was reported"
	for i in roundi(30.0 / DT):
		sounds.advance(DT, below, "stone", hour)
	var heard: Dictionary = sounds.observe()
	var endless := 0
	for player: AudioStreamPlayer in sounds.find_children("*", "AudioStreamPlayer", false, false):
		if player.playing and player.stream.loop:
			endless += 1
	sounds.free()
	if heard.ambience.keys() != [bed.path] or heard.bgm.keys() != [music.path] or endless != 2:
		return "expected only %s and %s, endless, got %s" % [bed.path, music.path, heard]
	for path: String in [bed.path, music.path]:
		var imported: AudioStreamOggVorbis = load(path)
		if imported.loop:
			return "%s was changed in place; v1 loops a runtime copy" % path
	var low: float = bed.volume_db + V1_BREATH_DB.x
	var high: float = bed.volume_db + V1_BREATH_DB.y
	var level: float = heard.ambience[bed.path]
	if level < low - 0.001 or level > high + 0.001:
		return "ambience at %.2f dB, outside %.1f..%.1f dB" % [level, low, high]
	var expected: float = V1_BGM_BUS_DB + float(music.get("volume_offset_db", 0.0))
	if absf(heard.bgm[music.path] - expected) > 0.001:
		return "music at %.2f dB, v1 played it at %.2f dB" % [heard.bgm[music.path], expected]
	return ""


## v1 lit 6 to 19 as day; the crossfade at either end takes the bed's four seconds.
func _the_bed_follows_the_hours_of_daylight() -> String:
	var sounds := _sounds()
	var day := []
	for hour in 24:
		for i in roundi(BED_FADE_SEC / DT) + 1:
			sounds.advance(DT, false, "grass", hour)
		var beds: Array = sounds.observe().ambience.keys()
		if beds == [cues.amb_day.path]:
			day.append(hour)
		elif beds != [cues.amb_night.path]:
			sounds.free()
			return "at %d:00 the beds are %s" % [hour, beds]
	sounds.free()
	return "" if day == range(6, 19) else "the day bed sounds at %s" % [day]


## Twenty minutes at one place: v1's waits, never two at once, never the same one twice in a
## row, and no steady beat.
func _distant_sounds_come_and_go(below: bool, hour: int, key: String, gap: Vector2, answered: bool) -> String:
	var step := 0.05
	var cue: Dictionary = cues.get(key, {})
	if cue.is_empty():
		return "the provenance manifest has no %s cue" % key
	var sounds := _sounds()
	var failure := ""
	var starts: Array[float] = []
	var used := {}
	var last := ""
	var ends := 0.0
	var answers := 0
	var after_answer := false
	var waits := Vector2(INF, -INF)
	for i in roundi(1200.0 / step):
		sounds.advance(step, below, "stone", hour)
		var heard: Dictionary = sounds.observe().distant
		if heard.count == starts.size():
			continue
		var now := i * step
		var wait: float = now - (starts.back() if not starts.is_empty() else 0.0)
		var lull := now - ends
		var answer := not starts.is_empty() and wait < gap.x - step
		if not cue.gains.has(heard.stream) or heard.stream == last:
			failure = "%s after %s" % [heard.stream, last]
		elif starts.is_empty() and (wait < V1_FIRST_SEC.x - step or wait > V1_FIRST_SEC.y + step):
			failure = "the first came after %.2f s" % wait
		elif lull < -step or wait > gap.y + step:
			failure = "one came %.2f s after the last began and %.2f s after it ended" % [wait, lull]
		elif answer and (after_answer or lull < V1_ANSWER_SEC.x - step or lull > V1_ANSWER_SEC.y + step):
			failure = "an answer came %.2f s after the last ended" % lull
		elif heard.volume_db < cue.volume_db + V1_DISTANT_DB.x - 0.001 or heard.volume_db > cue.volume_db + 0.001:
			failure = "%s at %.2f dB" % [heard.stream, heard.volume_db]
		elif absf(heard.pitch - 1.0) > cue.pitch_jitter + 0.0001:
			failure = "%s at pitch %.3f" % [heard.stream, heard.pitch]
		if failure != "":
			break
		if not answer and not starts.is_empty():
			waits = Vector2(minf(waits.x, wait), maxf(waits.y, wait))
		answers += int(answer)
		after_answer = answer
		starts.append(now)
		# Let the mixer release old playbacks. The next step still advances exactly 50 ms.
		await process_frame
		last = heard.stream
		used[last] = true
		ends = now + load(last).get_length() / heard.pitch
	await sounds.silence_and_wait()
	sounds.free()
	print("  %s: %d in 20 min, %d answers, waits %.1f to %.1f s" % [key, starts.size(), answers, waits.x, waits.y])
	if failure != "":
		return "%s: %s" % [key, failure]
	if used.size() != cue.gains.size():
		return "%s: %d of %d variants" % [key, used.size(), cue.gains.size()]
	if waits.y - waits.x < (gap.y - gap.x) * 0.5 or (answers > 0) != answered:
		return "%s keeps a beat: waits %s, %d answers" % [key, waits, answers]
	return ""


## Going below takes a singing bird away with the day's bed. Changing places faster than
## v1's first wait starts nothing, and neither do long frames or a closing view.
func _a_distant_sound_leaves_with_its_place() -> String:
	# Seed 290 gives a drip and its answer before the first turn back upstairs.
	var sounds := _sounds(290)
	var bird: AudioStreamPlayer = sounds.get_node("Distant")
	# A song long enough to outlast the fade.
	for i in roundi(1200.0 / DT):
		sounds.advance(DT, false, "grass", NOON)
		if sounds.observe().distant.cue == "amb_bird" and bird.stream.get_length() >= BED_FADE_SEC + 0.2:
			break
	var before: Dictionary = sounds.observe().distant
	if before.cue != "amb_bird" or bird.stream.get_length() < BED_FADE_SEC + 0.2:
		sounds.free()
		return "no long song to fade"
	var failure := _listen_below(sounds, before)
	var count: int = sounds.observe().distant.count
	# From the first change on, every stay is shorter than the first wait.
	for i in range(1, 60):
		for j in roundi(2.0 / DT):
			sounds.advance(DT, i % 2 == 0, "stone", NOON)
	if failure == "" and sounds.observe().distant.count != count:
		failure = "restless stairs set off %d sounds" % (sounds.observe().distant.count - count)
	count = sounds.observe().distant.count
	for i in 120:
		sounds.advance(5.0, false, "grass", NOON)
	if failure == "" and sounds.observe().distant.count != count:
		failure = "long frames set off %d late sounds" % (sounds.observe().distant.count - count)
	sounds.silence()
	count = sounds.observe().distant.count
	for i in roundi(60.0 / DT):
		sounds.advance(DT, false, "grass", NOON)
	if failure == "" and (bird.playing or sounds.observe().distant.count != count):
		failure = "a closing view went on"
	await sounds.silence_and_wait()
	sounds.free()
	return failure


## The first two seconds of the stairs are still below. A wait begun during the
## fade may end here, with enough time left for an answer, never another call.
func _listen_below(sounds: Node, song: Dictionary) -> String:
	var count: int = song.count
	var level: float = song.volume_db
	var drip := ""
	var ends := 0.0
	var fade := roundi(BED_FADE_SEC / DT) + 1
	for i in fade + roundi(2.0 / DT):
		sounds.advance(DT, true, "stone", NOON)
		var heard: Dictionary = sounds.observe().distant
		if heard.cue == "amb_bird":
			if heard.count != song.count or heard.volume_db > level:
				return "the bird did not fade"
			if i + 1 >= fade:
				return "a bird still sings below"
			level = heard.volume_db
		elif heard.cue == "" and count == song.count and sounds.get_node("Distant").playing:
			return "the bird is gone and still sounds"
		if heard.count == count:
			continue
		if heard.count != count + 1 or heard.cue != "amb_drip" or not cues.amb_drip.gains.has(heard.stream):
			return "unexpected sound below: %s" % heard
		var now := (i + 1) * DT
		if drip == "":
			if now < V1_FIRST_SEC.x - DT:
				return "a drip came after %.2f s" % now
			drip = heard.stream
			ends = now + load(drip).get_length() / heard.pitch
		else:
			var lull := now - ends
			if heard.count != song.count + 2 or heard.stream == drip or lull < V1_ANSWER_SEC.x - DT or lull > V1_ANSWER_SEC.y + DT:
				return "unexpected answer %.2f s after the drip: %s" % [lull, heard]
		count = heard.count
	print("  starts below before turning back: %d" % (count - song.count))
	return ""


func _free(figure: Node, sounds: Node, failure: String) -> String:
	figure.free()
	sounds.free()
	return failure
