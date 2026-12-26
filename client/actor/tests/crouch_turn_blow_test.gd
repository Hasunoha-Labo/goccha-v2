extends SceneTree
## Turning 90 to 180 degrees under the world's turning rule (#408) while crouched, then struck or
## striking at once: in the first frame of combat, the head and hips move no further (body
## translation subtracted) than in the same scene standing.
## Tested over generated scenes (turn angle, moment of the blow within the turn, from a stand or a
## walk, weapon, armour, frame rate 30 to 240 Hz). Fails if crouched yaw lags behind the rule
## (e.g. restoring YAW_RESPONSE_LOW) or if the low pelvis snaps into combat.

const Figure := preload("res://actor/protagonist_figure.gd")
const Blow := preload("res://actor/fall_blow.gd")
const StruckSway := preload("res://actor/struck_sway.gd")

const RATES: Array[float] = [30.0, 60.0, 144.0, 240.0]
const WEAPONS: Array[String] = ["", "sword", "spear", "great_sword", "halberd"]
const ARMORS: Array[String] = ["", "vest", "scale_armor"]
const CASES := 120

## The world's turning and walking rules (#408, #120): 64 ticks/s, 14 rad/s max, 140 rad/s^2,
## 2.4 m/s upright, 20% crouched, 0.40 s ramp.
const TPS := 64.0
const MAX_TURN := 14.0
const TURN_ACCEL := 140.0
const WALK_SPEED := 2.4
const LOW_PACE := 0.2
const RAMP_ACCEL := WALK_SPEED / 0.40
## Half-millimetre numerical tolerance for floating-point rounding.
const EPS := 0.0005


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4068
	var stats := {
		"hurt": _empty_stat(),
		"windup": _empty_stat(),
	}
	var buckets := {}
	var failures: Array[String] = []
	for c in CASES:
		var hz := RATES[c % RATES.size()]
		var action := "hurt" if (c / RATES.size()) % 2 == 0 else "windup"
		var from_walk := (c / (RATES.size() * 2)) % 2 == 0
		var weapon := WEAPONS[(c + c / 4) % WEAPONS.size()]
		var armor := ARMORS[(c / 3 + c / 12) % ARMORS.size()]
		var look := {"hand": weapon, "body": armor}
		var sign := 1.0 if rng.randf() < 0.5 else -1.0
		var turn_angle := sign * rng.randf_range(PI * 0.5, PI)
		var moment := rng.randf_range(0.04, 0.34)
		var hit_side := rng.randf_range(-PI, PI)
		var strike_off := rng.randf_range(-PI, PI)
		var up := _measure_case(false, look, hz, action, from_walk, turn_angle, moment, hit_side, strike_off)
		var lo := _measure_case(true, look, hz, action, from_walk, turn_angle, moment, hit_side, strike_off)
		_record(stats[action], up, lo)
		var bkey := "%s %s %dHz" % [action, "walk" if from_walk else "stand", int(hz)]
		if not buckets.has(bkey):
			buckets[bkey] = _empty_stat()
		_record(buckets[bkey], up, lo)
		if lo.hip > up.hip + EPS:
			failures.append(
				"case %d (%s, %s, %d Hz, %s/%s, turn %.0f deg @ %.3fs): hip %.2f vs %.2f cm" % [
					c, action, "walk" if from_walk else "stand", int(hz), weapon, armor,
					rad_to_deg(turn_angle), moment, lo.hip * 100.0, up.hip * 100.0
				]
			)
	for action: String in ["hurt", "windup"]:
		var s: Dictionary = stats[action]
		var n := float(s.count)
		print("  %s (%d): standing max head %.2f (avg %.2f) / hip %.2f (avg %.2f) cm; crouched max head %.2f (avg %.2f) / hip %.2f (avg %.2f) cm" % [
			action, s.count,
			s.up_head * 100.0, s.up_head_sum / n * 100.0, s.up_hip * 100.0, s.up_hip_sum / n * 100.0,
			s.lo_head * 100.0, s.lo_head_sum / n * 100.0, s.lo_hip * 100.0, s.lo_hip_sum / n * 100.0,
		])
		if s.lo_head > s.up_head + EPS or s.lo_hip > s.up_hip + EPS:
			failures.append("%s max: crouched %.2f/%.2f cm > standing %.2f/%.2f cm" % [
				action, s.lo_head * 100.0, s.lo_hip * 100.0, s.up_head * 100.0, s.up_hip * 100.0
			])
		if s.lo_head_sum > s.up_head_sum + EPS * n or s.lo_hip_sum > s.up_hip_sum + EPS * n:
			failures.append("%s avg: crouched %.2f/%.2f cm > standing %.2f/%.2f cm" % [
				action, s.lo_head_sum / n * 100.0, s.lo_hip_sum / n * 100.0,
				s.up_head_sum / n * 100.0, s.up_hip_sum / n * 100.0
			])
	var keys := buckets.keys()
	keys.sort()
	for bkey: String in keys:
		var b: Dictionary = buckets[bkey]
		if b.lo_head > b.up_head + EPS or b.lo_hip > b.up_hip + EPS:
			failures.append("bucket %s: crouched max %.2f/%.2f cm > standing %.2f/%.2f cm" % [
				bkey, b.lo_head * 100.0, b.lo_hip * 100.0, b.up_head * 100.0, b.up_hip * 100.0
			])
	if not failures.is_empty():
		push_error("%d checks failed:\n%s" % [failures.size(), "\n".join(failures.slice(0, 12))])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


static func _empty_stat() -> Dictionary:
	return {
		"up_head": 0.0, "up_hip": 0.0, "lo_head": 0.0, "lo_hip": 0.0,
		"up_head_sum": 0.0, "up_hip_sum": 0.0, "lo_head_sum": 0.0, "lo_hip_sum": 0.0,
		"count": 0,
	}


static func _record(s: Dictionary, up: Dictionary, lo: Dictionary) -> void:
	s.count += 1
	s.up_head = maxf(s.up_head, up.head)
	s.up_hip = maxf(s.up_hip, up.hip)
	s.lo_head = maxf(s.lo_head, lo.head)
	s.lo_hip = maxf(s.lo_hip, lo.hip)
	s.up_head_sum += up.head
	s.up_hip_sum += up.hip
	s.lo_head_sum += lo.head
	s.lo_hip_sum += lo.hip


## Exact #408 rule trajectory: tick-by-tick yaw, spin, position, velocity.
class RuleTrack:
	var low: bool
	var pos := Vector3.ZERO
	var vel := Vector3.ZERO
	var yaw := 0.0
	var spin := 0.0
	var bound := 0.0
	var samples: Array[Dictionary] = []

	func _init(crouched: bool) -> void:
		low = crouched
		samples.append({"pos": pos, "yaw": yaw, "bound": bound, "moving": false})

	func step_tick(moving: bool, target_yaw: float) -> void:
		if moving:
			bound = target_yaw
		var off := angle_difference(yaw, bound)
		var twist := TURN_ACCEL / (TPS * TPS)
		var max_spin := MAX_TURN / TPS
		var wanted := 0.0
		if absf(off) > 0.0001:
			var root := sqrt(twist * twist + 2.0 * twist * absf(off))
			wanted = minf(root - twist, max_spin) * signf(off)
		spin = move_toward(spin, wanted, twist)
		if absf(off) <= absf(spin) and absf(wanted) <= twist:
			yaw = bound
			spin = 0.0
		else:
			yaw = wrapf(yaw + spin, -PI, PI)
		var pace := WALK_SPEED * (LOW_PACE if low else 1.0)
		var share := (1.0 + cos(angle_difference(yaw, bound))) * 0.5
		var dir := Vector3(sin(bound), 0.0, cos(bound))
		var target_vel := dir * pace * share if moving else Vector3.ZERO
		vel = vel.move_toward(target_vel, RAMP_ACCEL / TPS)
		pos += vel / TPS
		samples.append({"pos": pos, "yaw": yaw, "bound": bound, "moving": moving})

	func at(seconds: float) -> Dictionary:
		var tick_f := maxf(seconds * TPS, 0.0)
		var i0 := mini(int(floor(tick_f)), samples.size() - 1)
		var i1 := mini(i0 + 1, samples.size() - 1)
		var f := tick_f - float(i0)
		var s0: Dictionary = samples[i0]
		var s1: Dictionary = samples[i1]
		return {
			"pos": (s0.pos as Vector3).lerp(s1.pos, f),
			"yaw": lerp_angle(s0.yaw, s1.yaw, f),
			"bound": s1.bound,
			"moving": s1.moving,
		}


func _measure_case(
	low: bool, look: Dictionary, hz: float, action: String, from_walk: bool,
	turn_angle: float, moment: float, hit_side: float, strike_off: float
) -> Dictionary:
	var dt := 1.0 / hz
	var pre := 0.45 if from_walk else 0.15
	var blow_time := pre + moment
	var track := RuleTrack.new(low)
	var pre_ticks := int(round(pre * TPS))
	var blow_ticks := int(ceil((blow_time + dt * 2.0) * TPS)) + 2
	for tick in range(1, blow_ticks + 1):
		if tick <= pre_ticks:
			track.step_tick(from_walk, 0.0)
		else:
			track.step_tick(true, turn_angle)

	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	figure.crouched = low
	figure.wear(look)
	figure.teleport(Vector3.ZERO, 0.0)
	for i in 30:
		figure.advance(1.0 / 60.0)

	var sk: Skeleton3D = figure.skeleton()
	var head_idx := sk.find_bone("head")
	var hip_idx := sk.find_bone("pelvis")

	var steps := int(floor(blow_time * hz))
	var t := 0.0
	for s in range(1, steps + 1):
		t = s * dt
		var sample := track.at(t)
		figure.off = angle_difference(sample.yaw, sample.bound)
		figure.place(sample.pos, sample.yaw, sample.moving, t)
		figure.advance(dt)

	var prev_pos := figure.position
	var prev_head := sk.global_transform * sk.get_bone_global_pose(head_idx).origin - prev_pos
	var prev_hip := sk.global_transform * sk.get_bone_global_pose(hip_idx).origin - prev_pos

	# First frame of combat (struck or striking at once).
	var next_t := t + dt
	var next_sample := track.at(next_t)
	var tick_now := int(floor(next_t * TPS))
	var state := {
		"observed_id": 0,
		"heading": next_sample.yaw,
		"phase": action,
		"phase_start_tick": tick_now,
		"phase_end_tick": tick_now + (12 if action == "hurt" else 24),
	}
	if action == "hurt":
		var push := Vector3.BACK.rotated(Vector3.UP, hit_side)
		var blow := Blow.new()
		blow.toward = push
		blow.motion = push * 0.22 + Vector3.UP * 0.975
		blow.at = Vector3.UP * 0.85 - push * 0.15
		blow.force = 0.8
		var sway := StruckSway.new()
		sway.take(tick_now, blow, 0.55 if look.body != "" else 1.0)
		sway.look(state, float(tick_now), TPS)
		figure.struck = sway
		figure.off = angle_difference(next_sample.yaw, next_sample.bound)
	else:
		figure.off = angle_difference(next_sample.yaw, wrapf(next_sample.yaw + strike_off, -PI, PI))
	figure.place(next_sample.pos, next_sample.yaw, false, next_t)
	figure.present_combat(state, 0.0, false, {}, dt)

	var now_pos := figure.position
	var now_head := sk.global_transform * sk.get_bone_global_pose(head_idx).origin - now_pos
	var now_hip := sk.global_transform * sk.get_bone_global_pose(hip_idx).origin - now_pos
	figure.free()
	return {
		"head": now_head.distance_to(prev_head),
		"hip": now_hip.distance_to(prev_hip),
	}
