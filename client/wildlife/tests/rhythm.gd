extends RefCounted
## A trial for whoever moves bodies (#140), not part of the game: what a body does on its way. How much of a beat a wing makes and
## when, and how quick each step is: from nothing but who it is, how long it has been at it and what it needs of its wings. So everyone
## who sees the same animal sees it do the same, someone who comes late too, and nothing of it is kept, sent or asked by a rule. Nothing here knows what an animal is. What it does as it stands is in turns.gd.

const Turns := preload("res://wildlife/tests/turns.gd")
## Of a flight: how long it is from one setting-in of the wings to the next [s].
const BOUT := 2.7
## So long a stretch of it is laid out at once [s]: the hundredth minute is found as soon as the first.
const WINDOW := 40.0
## How long the wings take from a glide into full beats [s].
const INTO := 0.32
const GRAVITY := 9.81


## Puts a skeleton into a moment of a motion, or only so far on its way from where it is (``share``).
static func show(skeleton: Skeleton3D, motion: Animation, at: float, share := 1.0) -> void:
	for i in motion.get_track_count():
		var bone := skeleton.find_bone(motion.track_get_path(i).get_subname(0))
		match motion.track_get_type(i):
			Animation.TYPE_ROTATION_3D:
				var turned := motion.rotation_track_interpolate(i, at)
				skeleton.set_bone_pose_rotation(bone, turned if share >= 1.0 else skeleton.get_bone_pose_rotation(bone).slerp(turned, share))
			Animation.TYPE_POSITION_3D:
				var moved := motion.position_track_interpolate(i, at)
				skeleton.set_bone_pose_position(bone, moved if share >= 1.0 else skeleton.get_bone_pose_position(bone).lerp(moved, share))


## -1 to 1, smoothly from one number to the next.
static func _drift(at: float, words: Array) -> float:
	var whole := floori(at)
	return 2.0 * lerpf(Turns.chance(words + [whole]), Turns.chance(words + [whole + 1]), smoothstep(0.0, 1.0, at - whole)) - 1.0


# --- in the air


## What the wings of one bird are seen to do. ``beating`` says it for as long as what it needs stays as it is; as that changes in the middle of a
## bout, the wings go over to the new answer no quicker than they ever set in, and it rises and falls no quicker either. Who comes late
## begins with the answer, and sees the same as everybody else within half a second.
class Wings:
	extends RefCounted
	const SETS_IN := 5.0
	const RISES := 1.6
	var _shown := []

	## ``now`` is what ``beating`` says, ``delta`` the time since it was last asked [s].
	func shown(now: Array, delta: float) -> Array:
		if not _shown.is_empty():
			now[0] = move_toward(_shown[0], now[0], SETS_IN * delta)
			now[2] = move_toward(_shown[2], now[2], RISES * delta)
		_shown = now
		return now


## How much of the time a bird beats its wings, 0 to 1. What it gains of height and of speed a second is paid for by
## the beats, and so is what it would sink in a glide: more of it in a turn, where the wings carry more than the weight. ``wings`` is
## the list's: how fast it ``sinks`` as it glides, and how fast it ``climbs`` when it beats all the time [m/s].
static func needed(wings: Dictionary, speed: float, gains: float, climbs: float, turns: float) -> float:
	var weight := sqrt(1.0 + pow(speed * turns / GRAVITY, 2.0))
	var sinks := float(wings.sinks) * pow(weight, 1.5)
	return clampf((climbs + speed * gains / GRAVITY + sinks) / (float(wings.climbs) + float(wings.sinks)), 0.0, 1.0)


## [How much of a beat the wings make, 0 for a glide; how far through a beat they are; how high it is over its way, 0 to 1 of its rise and fall].
## It beats at the beginning of each bout for as much of it as it needs, and glides for the rest: need more while it glides and it sets
## in again. Every bout begins and ends in the beat and on its way, so any bout may follow any other.
static func beating(who: int, since: float, needs: float, beat: float) -> Array:
	var window := floori(since / WINDOW)
	var left := since - window * WINDOW
	var bouts := []
	var sum := 0.0
	while sum < WINDOW:
		bouts.append(BOUT * Turns.about_one([who, window, bouts.size(), "bout"]))
		sum += bouts[-1]
	var long := 0.0
	for one: float in bouts:
		long = one * WINDOW / sum
		if left < long:
			break
		left -= long
	var beats := needs * long
	# A glide shorter than it takes to begin and end one is none.
	var glides := smoothstep(INTO, 2.5 * INTO, long - beats)
	var off := maxf(0.0, beats - INTO)
	var share := 1.0 - glides * smoothstep(off, off + INTO, left) * (1.0 - smoothstep(long - INTO, long, left))
	# In level flight the beats are smaller than in a climb, and there are none where the way down pays for all.
	share *= lerpf(0.72, 1.0, needs) * smoothstep(0.0, 0.12, needs)
	var high := smoothstep(0.0, 1.0, left / maxf(0.01, beats)) if left < beats else 1.0 - smoothstep(0.0, 1.0, (left - beats) / maxf(0.01, long - beats))
	# A short bout carries it less far up and down.
	high *= glides * minf(1.0, minf(beats, long - beats) / 1.2)
	return [share, since / beat + 0.22 * _drift(since / 1.7, [who, "beat"]), high]


# --- on foot


## How quick this step is against the motion's own: nearly even, as a sound animal's are (cows 1.26 s, give or take 0.03: Van Nuffel et al. 2009,
## as cited by a thesis). Feet and ground take it alike, so that no foot slides.
static func pace(who: int, since: float) -> float:
	return 1.0 + 0.05 * _drift(since / 1.3, [who, "pace"])
