extends AudioStreamPlayer
## The far-off sounds that come and go over the bed: birds by day, gusts by night, drips
## below. They belong to the place alone, as in v1: nothing in the world makes them, so they
## tell the player nothing. They sound in the middle; v1 put each to one side at random,
## which waits for sounds placed in the world (#142).
##
## One voice, so two never overlap. Waits are random and no variant follows itself; a bird or
## a drip is sometimes answered soon after it ends. A change of place starts the wait over
## and takes what is still sounding away with its bed.
## Ported from v1 @ 97d5acbc: src/view/ambience.gd (_advance_details, _play_detail) and
## src/view/ambience_rules.gd (detail_keys, DETAIL_GAPS); cue levels from
## assets/manifest/audio_manifest.json. v1 could overlap an answer with its call.

const DIR := "res://assets/v1/audio/ambience/"
## Place to [cue, variants, volume_db, pitch_jitter, seconds from one to the next, answered].
const CUES := {
	"day": ["amb_bird", 8, -22.0, 0.05, Vector2(5.0, 15.0), true],
	"night": ["amb_gust", 4, -20.0, 0.08, Vector2(16.0, 38.0), false],
	"below": ["amb_drip", 5, -17.0, 0.12, Vector2(4.0, 14.0), true],
}
const FIRST_SEC := Vector2(2.5, 7.0)
const ANSWER_CHANCE := 0.35
const ANSWER_SEC := Vector2(0.9, 2.4)
const LEVEL_DB := Vector2(-7.0, 0.0)
## A frame longer than this (a hitch, a load) lets the moment pass: the wait is drawn again
## rather than the sound played late.
const LATE_SEC := 1.0

var _rng: RandomNumberGenerator
var _fade_sec := 0.0
var _streams := {}
var _last := {}
var _place := ""
## Where the sound under way began, the seconds it has left and how much of it is let through.
var _from := ""
var _left := 0.0
var _presence := 0.0
var _volume := 0.0
var _wait := 0.0
var _answering := false
var _count := 0


func _init(rng: RandomNumberGenerator, fade_sec: float) -> void:
	_rng = rng
	_fade_sec = fade_sec
	name = "Distant"
	for place: String in CUES:
		var streams: Array[AudioStream] = []
		for i in CUES[place][1]:
			streams.append(load("%s%s_%02d.ogg" % [DIR, CUES[place][0], i + 1]))
		_streams[place] = streams
		_last[place] = -1


## One frame at `place`; `play` starts this player.
func advance(delta: float, place: String, play: Callable) -> void:
	if place != _place:
		_place = place
		_wait = _between(FIRST_SEC)
		_answering = false
	_wait -= delta
	if _left > 0.0:
		_left = maxf(0.0, _left - delta)
		_presence = move_toward(_presence, float(place == _from), delta / _fade_sec)
		if _presence <= 0.0:
			_left = 0.0
			stop()
		else:
			volume_db = _volume + linear_to_db(sin(_presence * PI * 0.5))
	elif _wait <= 0.0 and delta > LATE_SEC:
		_wait = _between(CUES[place][4])
	elif _wait <= 0.0:
		_start(place)
		play.call(self)


func _start(place: String) -> void:
	var cue: Array = CUES[place]
	var streams: Array = _streams[place]
	# Any but the last one; every one the first time.
	var index := _rng.randi_range(0, streams.size() - (1 if _last[place] < 0 else 2))
	if _last[place] >= 0 and index >= _last[place]:
		index += 1
	_last[place] = index
	stream = streams[index]
	pitch_scale = 1.0 + _rng.randf_range(-cue[3], cue[3])
	_volume = cue[2] + _between(LEVEL_DB)
	volume_db = _volume
	_from = place
	_presence = 1.0
	_left = stream.get_length() / pitch_scale
	_answering = cue[5] and not _answering and _rng.randf() < ANSWER_CHANCE
	_wait = _left + _between(ANSWER_SEC) if _answering else _between(cue[4])
	_count += 1


func _between(span: Vector2) -> float:
	return _rng.randf_range(span.x, span.y)


## Sounds started so far and the one under way: its cue, stream, level and
## pitch, or an empty cue while there is none.
func observe() -> Dictionary:
	var sounding := _left > 0.0
	return {
		"count": _count,
		"cue": CUES[_from][0] if sounding else "",
		"stream": stream.resource_path if sounding else "",
		"volume_db": volume_db if sounding else -INF,
		"pitch": pitch_scale,
	}
