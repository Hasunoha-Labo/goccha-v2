extends Node
## The protagonist's sounds, apart from the figure so a view can use the figure
## silently: footsteps on the figure's footstep events and, for the place the view
## reports, an ambience bed and music, both looped at runtime.
##
## A place is day, night or below ground, and the ground underfoot. A change of place
## crossfades its two loops; each loop owns one player, so going back before the
## fade ends turns the same loops around. Nothing plays until a place is reported,
## so a journey resumed below never starts the surface loops. Birds, gusts and drips
## come and go over the bed (DistantSounds).
## Footsteps pick a variant at random but never the one just played, at v1's
## cue level with the walking trim, a ±1.5 dB sway and the cue's pitch jitter. A louder
## step of the player's own body is louder here too, by STEP_DB_PER_DECADE.
## The bed's level drifts slowly ("breath") as in v1. Pause and slowed time
## leave the bed and the music alone; footsteps stop because the figure stops.
## v1 ran these through its own buses (Footsteps under SFX, Ambience, BGM at
## -16 dB); here each player carries its bus level so project.godot stays as is.
## Ported from v1 @ ba6af630: src/view/sound_engine.gd (play_footstep,
## _play_cue, _crossfade), src/view/sound_bank.gd (pick, looped_copy) and the bed
## layer of src/view/ambience.gd; cue levels from assets/manifest/audio_manifest.json.

const CombatAudio := preload("res://actor/combat_audio.gd")
const DistantSounds := preload("res://actor/distant_sounds.gd")
const WorldPort := preload("res://explore/world_port.gd")
const DIR := "res://assets/v1/audio/"

## v1 audio manifest sfx cues, with the walking trim of v1 sound_engine.gd:
## [volume_db, pitch_jitter, trim, each variant's gain_db].
const STEP_CUES := {
	"step_grass": [-16.0, 0.08, -7.0, [0.0, 0.0, 0.0, 0.0, 0.0, 0.0]],
	"step_dirt": [-15.0, 0.08, -4.0, [-2.8, -2.0, 1.4, 0.0, 0.0, 0.0]],
}
## Where in a variant its foot strikes [s], and what it gets to be as loud as the others [dB]. These
## were recorded of a slow walker, whose heel and toe strike up to an eighth of a second apart: as
## long as a whole step here, so that one foot sounded like two and the loud one came late. Each is
## played from the strike after which no other is near as loud, and dies away before what follows it
## (sounds_test.gd).
const STEP_STRIKES := {
	"step_dirt": [[0.140, 9.0], [0.084, 2.6], [0.094, 2.8], [0.0, -1.8], [0.039, -1.6], [0.126, 3.9]],
}
## How long that strike sounds as recorded, and how long it takes to die away [s].
const STRIKE_LASTS := 0.05
const STRIKE_DIES := 0.04
const DIED_DB := -40.0
## Stand-in, not v1's choice: v1 walked on stone with step_stone, its own mix, whose
## terms provenance/p1 does not admit. #142 tracks the rights; name the cue here then.
const HARD_GROUND := "step_dirt"
## Ground that rings (WorldPort.ground_rings) less than SOFT_RING sounds like turf, from HARD_RING on
## like hard ground, and between them like soil.
const SOFT_RING := 400
const HARD_RING := 2500

## How the grounds ring by the rules under this folder.
static var _rings := {}
static var _rings_under := ""

## v1 audio manifest sfx cues of things in the world: [volume_db, pitch_jitter, variant numbers].
## A chest's first variant is under CC BY, which provenance/p1 does not admit; these are CC0.
## v1 had no sound for gear that breaks; its own sound of broken metal stands for it.
const WORLD_CUES := {
	"chest": [-8.0, 0.03, [2, 3]],
	GEAR_BREAK: [-5.5, 0.04, [1, 2, 3]],
}
const GEAR_BREAK := "structure_break_metal"

## The hours v1 lit as day (zone_lighting_3d.gd preset_name), from the first up to the second.
const DAY_HOURS := Vector2i(6, 19)
## v1 audio manifest: sfx.amb_day, amb_night and amb_cave, bgm.wilderness and dungeon.
const AMBIENCE := "res://assets/v1/audio/ambience/amb_day_01.ogg"
const AMBIENCE_VOLUME_DB := -15.0
const AMBIENCE_NIGHT := "res://assets/v1/audio/ambience/amb_night_01.ogg"
const AMBIENCE_NIGHT_VOLUME_DB := -22.0
const AMBIENCE_BELOW := "res://assets/v1/audio/ambience/amb_cave_01.ogg"
const AMBIENCE_BELOW_VOLUME_DB := -12.0
const BGM := "res://assets/v1/audio/bgm/bgm_wilderness.ogg"
const BGM_BELOW := "res://assets/v1/audio/bgm/bgm_dungeon.ogg"
const BGM_OFFSET_DB := 0.0
## v1 sound_engine.gd: per-step sway, BGM bus level, crossfade.
const WALK_SWAY_DB := 1.5
## A step ten times as far heard would be 20 dB louder. Half of that keeps armor on grass,
## which carries twenty times as far as bare feet, inside the mix and every change audible.
const STEP_DB_PER_DECADE := 10.0
const STEP_DB := Vector2(-12.0, 14.0)
const BGM_BUS_DB := -16.0
const BGM_FADE_SEC := 1.8
## v1 ambience.gd: bed crossfade and the slow level drift.
const BED_FADE_SEC := 4.0
const BREATH_DB := Vector2(-11.0, 0.0)
const BREATH_SEC := Vector2(9.0, 22.0)
const BREATH_DB_PER_SEC := 1.2
const SILENT_DB := -60.0
const BGM_SILENT_DB := -50.0
const STEP_VOICES := 4

# At 16 kHz a Dummy mix takes 4096 / 16000 = 256 ms. Allow four cycles
# for the mix, main-thread cleanup and scheduling, then quit even if audio stalled.
const RELEASE_TIMEOUT_MS := 1024


class Loop:
	var player: AudioStreamPlayer
	var places: Array
	var target_db := 0.0
	var level := 0.0


## Negative picks a random seed.
@export var rng_seed := -1

var _bank := {}
var _world_voice := AudioStreamPlayer.new()
var _combat_voices: Array[AudioStreamPlayer] = []
var _next_combat := 0
var _rng := RandomNumberGenerator.new()
## Cue to its streams and the variant played last.
var _steps := {}
var _ground := ""
var _loudness_db := 0.0
var _voices: Array[AudioStreamPlayer] = []
var _playbacks: Array[WeakRef] = []
var _next_voice := 0
var _step_count := 0
var _last_step := {}
var _beds: Array[Loop] = []
var _tunes: Array[Loop] = []
var _distant: DistantSounds
var _silenced := false
var _breath := -6.0
var _breath_target := -6.0
var _breath_left := 0.0


func _init() -> void:
	for i in 8:
		var voice := AudioStreamPlayer.new()
		voice.name = "Combat%d" % i
		add_child(voice)
		_combat_voices.append(voice)
	_world_voice.name = "World"
	add_child(_world_voice)
	for cue: String in STEP_CUES:
		var streams: Array[AudioStream] = []
		for i in STEP_CUES[cue][3].size():
			streams.append(load("%sfootsteps/%s_%02d.wav" % [DIR, cue, i + 1]))
		_steps[cue] = {"streams": streams, "last": -1}
	for i in STEP_VOICES:
		var voice := AudioStreamPlayer.new()
		voice.name = "Step%d" % i
		add_child(voice)
		_voices.append(voice)
	_beds = [_loop("Ambience", AMBIENCE, ["day"], AMBIENCE_VOLUME_DB),
			_loop("AmbienceNight", AMBIENCE_NIGHT, ["night"], AMBIENCE_NIGHT_VOLUME_DB),
			_loop("AmbienceBelow", AMBIENCE_BELOW, ["below"], AMBIENCE_BELOW_VOLUME_DB)]
	_tunes = [_loop("Music", BGM, ["day", "night"], BGM_BUS_DB + BGM_OFFSET_DB),
			_loop("MusicBelow", BGM_BELOW, ["below"], BGM_BUS_DB + BGM_OFFSET_DB)]
	_distant = DistantSounds.new(_rng, BED_FADE_SEC)
	add_child(_distant)


func _ready() -> void:
	if rng_seed < 0:
		_rng.randomize()
	else:
		_rng.seed = rng_seed


## A reused footstep voice may still have a previous playback in the mixer.
## Track each start without keeping the playback alive ourselves.
func _play(player: AudioStreamPlayer, from := 0.0) -> void:
	player.play(from)
	_playbacks = _playbacks.filter(_still_alive)
	_playbacks.append(weakref(player.get_stream_playback()))


static func _still_alive(playback: WeakRef) -> bool:
	return playback.get_ref() != null


## stop() clears the player immediately. The audio server still owns the
## playback until it mixes the fade-out and cleans up on the main thread.
func silence_and_wait() -> void:
	silence()
	var deadline := Time.get_ticks_msec() + RELEASE_TIMEOUT_MS
	while _playbacks.any(_still_alive) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame


## For good: a view that is closing must not start its loops again.
func silence() -> void:
	_silenced = true
	for player in find_children("*", "AudioStreamPlayer", false, false):
		(player as AudioStreamPlayer).stop()


func _exit_tree() -> void:
	silence()


func _loop(player_name: String, path: String, places: Array, target_db: float) -> Loop:
	var loop := Loop.new()
	loop.places = places
	loop.target_db = target_db
	loop.player = AudioStreamPlayer.new()
	loop.player.name = player_name
	# The import keeps loop off; v1 looped a runtime copy.
	var source: AudioStreamOggVorbis = load(path)
	var stream: AudioStreamOggVorbis = source.duplicate()
	stream.loop = true
	loop.player.stream = stream
	loop.player.set_meta("stream", path)
	add_child(loop.player)
	return loop


## Plays a footstep for each footstep event of `figure`.
func follow(figure: Node) -> void:
	figure.footstep.connect(step)


## The cue of a step on ground that rings like this.
static func cue_for_ring(ring: int) -> String:
	return "step_grass" if ring < SOFT_RING else (HARD_GROUND if ring >= HARD_RING else "step_dirt")


## The cue of a step on `ground`, or "" where the rules know no such ground.
static func step_cue(ground: String) -> String:
	if _rings_under != WorldPort.content_root:
		_rings_under = WorldPort.content_root
		_rings = WorldPort.ground_rings()
	return cue_for_ring(_rings[ground]) if _rings.has(ground) else ""


## One footstep on the ground last reported; `foot` is &"foot_l" or &"foot_r" (both sound
## alike in v1).
func step(_foot: StringName = &"") -> void:
	var cue := step_cue(_ground)
	if cue == "":
		return
	var level: Array = STEP_CUES[cue]
	var index := _pick(_steps[cue])
	var sway := _rng.randf_range(-WALK_SWAY_DB, WALK_SWAY_DB)
	var strike: Array = STEP_STRIKES[cue][index] if STEP_STRIKES.has(cue) else [0.0, 0.0]
	var volume: float = level[0] + level[3][index] + level[2] + strike[1] + sway + _loudness_db
	var pitch := 1.0 + _rng.randf_range(-level[1], level[1])
	var voice := _voices[_next_voice]
	_next_voice = (_next_voice + 1) % _voices.size()
	voice.stop()
	voice.stream = _steps[cue].streams[index]
	voice.volume_db = volume
	voice.pitch_scale = pitch
	_play(voice, strike[0])
	if voice.has_meta("dying"):
		(voice.get_meta("dying") as Tween).kill()
	if STEP_STRIKES.has(cue):
		var dying := voice.create_tween()
		dying.tween_method(func(after: float) -> void: voice.volume_db = volume + dying_db(after), 0.0,
				STRIKE_LASTS + STRIKE_DIES, STRIKE_LASTS + STRIKE_DIES)
		voice.set_meta("dying", dying)
	_step_count += 1
	_last_step = {"cue": cue, "stream": voice.stream.resource_path, "volume_db": volume, "pitch": pitch}


## How much a strike has died away so long after it began.
static func dying_db(after: float) -> float:
	return DIED_DB * clampf((after - STRIKE_LASTS) / STRIKE_DIES, 0.0, 1.0)


## A random variant of `bank` other than the one played last.
func _pick(bank: Dictionary) -> int:
	var count: int = bank.streams.size()
	var index := _rng.randi_range(0, count - 1)
	if count > 1 and index == bank.last:
		index = (index + 1 + _rng.randi_range(0, count - 2)) % count
	bank.last = index
	return index


## One frame at the place the world reports: whether the player is below ground, the ground
## they stand on ("" when it is not known) and the hour of the world's clock. Call it before
## the figure moves, so a step in the same frame lands on this ground. `step_permille` is how
## far the player's steps carry against a plain walk; at 0, standing, the last step's stays for
## the foot still to come down.
func advance(delta: float, below: bool, ground: String, hour: int, step_permille := 0) -> void:
	if _silenced:
		return
	_ground = ground
	if step_permille > 0:
		var louder := STEP_DB_PER_DECADE * log(step_permille / 1000.0) / log(10.0)
		_loudness_db = clampf(louder, STEP_DB.x, STEP_DB.y)
	var day := hour >= DAY_HOURS.x and hour < DAY_HOURS.y
	var place := "below" if below else "day" if day else "night"
	_breath_left -= delta
	if _breath_left <= 0.0:
		_breath_left = _rng.randf_range(BREATH_SEC.x, BREATH_SEC.y)
		_breath_target = _rng.randf_range(BREATH_DB.x, BREATH_DB.y)
	_breath = move_toward(_breath, _breath_target, BREATH_DB_PER_SEC * delta)
	for bed in _beds:
		# As in v1, a bed starts somewhere along its loop, so returns do not all open alike.
		if _begins(bed, place):
			_start(bed, _rng.randf() * bed.player.stream.get_length())
		_fade(bed, place, delta / BED_FADE_SEC)
		# Equal power, so a crossfade does not thin out halfway.
		bed.player.volume_db = bed.target_db + _breath + maxf(SILENT_DB, linear_to_db(sin(bed.level * PI * 0.5)))
	for tune in _tunes:
		if _begins(tune, place):
			_start(tune, 0.0)
		_fade(tune, place, delta / BGM_FADE_SEC)
		tune.player.volume_db = lerpf(BGM_SILENT_DB, tune.target_db, tune.level)
	_distant.advance(delta, place, _play)


## The loop belongs to the place and is not sounding yet, not even on its way out.
static func _begins(loop: Loop, place: String) -> bool:
	return loop.places.has(place) and loop.level <= 0.0 and not loop.player.playing


func _start(loop: Loop, from: float) -> void:
	loop.player.volume_db = SILENT_DB
	_play(loop.player, from)


## Raises the loop that belongs to the place and lowers the others, stopping each once silent.
static func _fade(loop: Loop, place: String, amount: float) -> void:
	loop.level = move_toward(loop.level, float(loop.places.has(place)), amount)
	if not loop.places.has(place) and loop.level <= 0.0 and loop.player.playing:
		loop.player.stop()


## Steps played so far, the last step's cue, stream, level and pitch, and the loops of the
## bed and the music that are sounding, by stream with their level, and the distant sound.
func observe() -> Dictionary:
	return {
		"steps": _step_count,
		"last_step": _last_step,
		"ambience": _sounding(_beds),
		"bgm": _sounding(_tunes),
		"distant": _distant.observe(),
	}


static func _sounding(loops: Array[Loop]) -> Dictionary:
	var out := {}
	for loop in loops:
		if loop.player.playing:
			out[loop.player.get_meta("stream")] = loop.player.volume_db
	return out


## A voice belongs to its public source only while the source is visible.
## `cue` names a v1 combat cue (CombatAudio.CUES); successive picks avoid
## repeating the previous variant, as v1's sound bank did.
func combat_cue(id: int, cue: String, offset_db := 0.0) -> void:
	if not CombatAudio.CUES.has(cue):
		return
	if not _bank.has(cue):
		var streams: Array[AudioStream] = []
		for path in CombatAudio.paths(cue):
			streams.append(load(path))
		_bank[cue] = {"streams": streams, "last": -1}
	var bank: Dictionary = _bank[cue]
	var count: int = bank.streams.size()
	var pick := _rng.randi_range(0, count - 1)
	if count > 1 and pick == bank.last:
		pick = (pick + 1 + _rng.randi_range(0, count - 2)) % count
	bank.last = pick
	var level: Array = CombatAudio.CUES[cue]
	var voice: AudioStreamPlayer = _combat_voices[_next_combat]
	_next_combat = (_next_combat + 1) % _combat_voices.size()
	voice.stop()
	voice.set_meta("source", id)
	voice.set_meta("cue", cue)
	voice.stream = bank.streams[pick]
	voice.pitch_scale = 1.0 + _rng.randf_range(-level[1], level[1])
	voice.volume_db = level[0] + offset_db
	_play(voice)


## Something in the world that sounds by the player's own hand, once.
func world_cue(cue: String) -> void:
	var level: Array = WORLD_CUES[cue]
	if not _bank.has(cue):
		var streams: Array[AudioStream] = []
		for n: int in level[2]:
			streams.append(load("%sworld/%s_%02d.wav" % [DIR, cue, n]))
		_bank[cue] = {"streams": streams, "last": -1}
	_world_voice.stop()
	_world_voice.set_meta("cue", cue)
	_world_voice.stream = _bank[cue].streams[_pick(_bank[cue])]
	_world_voice.pitch_scale = 1.0 + _rng.randf_range(-level[1], level[1])
	_world_voice.volume_db = level[0]
	_play(_world_voice)


func retain_combat_sources(visible: Dictionary) -> void:
	for voice in _combat_voices:
		if voice.playing and not visible.has(voice.get_meta("source")):
			voice.stop()
