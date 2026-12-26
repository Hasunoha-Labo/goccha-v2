extends RefCounted
## The blow as v1's clips have it, posed and timed as the figure did until its blows were worked out
## from the weapon (attack_beat.gd): what a new blow is measured against and filmed beside.

const DRAW_END := 0.61
const SWING_START := 0.74


## Poses `figure`, which wears what it strikes with, at `progress` of `phase`.
static func pose(figure: Node3D, phase: String, progress: float) -> void:
	var rig: Node3D = figure.body()
	var clip: String = figure._gear.attack_clip()
	figure._gear.lies = Quaternion.IDENTITY
	figure._gear.apart = figure._gear.default_apart()
	rig.seek_action(clip, at(figure, phase, progress), false)
	if figure._gear.is_in_both_hands():
		figure._hold_haft(1.0)
	rig.sync_attachments()


## Where in its clip that is [s].
static func at(figure: Node3D, phase: String, progress: float) -> float:
	var rig: Node3D = figure.body()
	var clip: String = figure._gear.attack_clip()
	var length: float = rig.action_length(clip, false)
	var marks := {}
	for event: Dictionary in rig.meta.events(clip, length):
		marks[event.name] = event.t
	match phase:
		"windup":
			var drawn := marks.telegraph_hold * smoothstep(0.0, DRAW_END, progress) as float
			return lerpf(drawn, marks.contact, smoothstep(SWING_START, 1.0, progress))
		"strike":
			return lerpf(marks.contact, marks.get("emit_stop", marks.contact), progress)
	return lerpf(marks.get("emit_stop", marks.contact), length, progress)
