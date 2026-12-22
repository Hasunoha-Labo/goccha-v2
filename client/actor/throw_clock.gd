extends RefCounted
## Clock of one throw: follows the clip time and hands back each marker
## (telegraph_hold, emit_start, contact, emit_stop, cancel_open) once, when the
## time first reaches it, even if a frame skips past several. The throw is a
## one-shot action in v1, so the telegraph is a marker here, not a held pose.
## Ported from the follow() path of v1 src/view/voxel_attack_timeline.gd @ ba6af630.

const END_EPSILON := 0.000001

var clip := ""
## Play window length [clip seconds].
var duration := 0.0
var contact_t := -1.0
var cancel_t := 0.0
var cancel_declared := false
## {name, t, socket, fx} in time order, t in clip seconds.
var events: Array[Dictionary] = []
var t := 0.0
var _next_event := 0
var _contact_fired := false


func _init(clip_name: String, play_duration: float, clip_events: Array[Dictionary]) -> void:
	clip = clip_name
	duration = maxf(0.0, play_duration)
	events = clip_events.duplicate()
	cancel_t = duration
	for event: Dictionary in events:
		match str(event.name):
			"contact":
				if contact_t < 0.0:
					contact_t = event.t
			"cancel_open":
				cancel_t = event.t
				cancel_declared = true
	if contact_t >= 0.0:
		cancel_t = maxf(cancel_t, contact_t)


## Moves the clock to new_t and returns the markers crossed on the way.
func follow(new_t: float) -> Array[Dictionary]:
	var crossed: Array[Dictionary] = []
	t = clampf(new_t, t, duration)
	while _next_event < events.size():
		var event: Dictionary = events[_next_event]
		if float(event.t) > t + END_EPSILON:
			break
		_next_event += 1
		if event.name == "contact":
			_contact_fired = true
		crossed.append(event)
	return crossed


## Whether moving may cut the throw short: never before the release.
func cancel_open() -> bool:
	if contact_t >= 0.0 and not _contact_fired:
		return false
	return t >= cancel_t - END_EPSILON
