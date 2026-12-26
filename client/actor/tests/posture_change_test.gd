extends SceneTree
## Posture changes (#120) over all shipped weapons, armours and 30..240 Hz:
##   1. Walking down: hips rebound no more than an upright walk's bob and never rise above the
##      upright walk's peak, stride shortens with speed, hands stay on grip/haft, weapon stays
##      clear of the floor, head and both ends of the weapon never leap beyond temporal neighbours.
##   2. Standing down and up over every weapon x armour: no sole enters the floor or slides while
##      bearing, both feet never leave the ground together, hands stay on grip/haft, weapon stays
##      clear of the floor, collar/cape/shoulder stay within head-overlap limits, hips -> chest ->
##      head keep their order, knees catch <= 1 cm, up shifts chest forward first, heavier weapons
##      lag further by their physical heft, head and weapon ends never leap.
##   3. Interruptions (standing V -> walk off, walk + V -> stop, mid-change reversals, V at any
##      phase of a blow through recovery and settle, and a hit in the middle of V): no joint leaps
##      beyond the crouch-clock bound, no tracked point (head, feet, or either end of the weapon)
##      moves in one frame by more than its neighbours in time allow plus LEEWAY, soles and weapons
##      stay clear of the floor, hands stay on grip/haft.
##   4. Upright walk: returning from a crouch leaves zero lingering offset, and carried upright
##      swing clearance keeps its full lag lift unaffected by crouch floor clamping.

const Blow := preload("res://actor/fall_blow.gd")
const CombatGear := preload("res://actor/combat_gear.gd")
const Crouch := preload("res://actor/crouch.gd")
const CrouchAction := preload("res://actor/tests/crouch_action_toggle_test.gd")
const CrouchTest := preload("res://actor/tests/crouch_test.gd")
const CrouchToggle := preload("res://actor/tests/crouch_toggle_test.gd")
const Figure := preload("res://actor/protagonist_figure.gd")
const Footfall := preload("res://actor/tests/footfall_test.gd")
const HeadOverlap := preload("res://actor/tests/head_overlap.gd")
const OneHold := preload("res://actor/tests/one_hold_test.gd")
const StruckSway := preload("res://actor/struck_sway.gd")
const WornPiece := preload("res://actor/worn_piece.gd")

const RAMP := Footfall.WALK / CrouchToggle.SETS_OFF
## Bearing sole height and maximum horizontal slide while bearing [m].
const BEARING := 0.0015
const SLIDE_MAX := 0.002
## Maximum knee-catch dip below the low stand, and rounding margins over upright walk bob/peak [m].
const CATCH_MAX := 0.0105
const BOB_EPS := 0.0005
const PEAK_EPS := 0.0004
const STAND_RATES: Array[float] = [30.0, 60.0, 60.0, 144.0, 240.0]
const WALK_CASES := 20
const INTERRUPT_CASES := 24
const WALK_STOP_CASES := 16
const BLOW_CASES := 10
const HIT_STAND_CASES := 24
const HIT_BLEND_CASES := 25
const UPRIGHT_CASES := 6

var _verts := {}
var _head_overlaps := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 12044
	var failures: Array[String] = []
	for check: Array in [
		["walk_down_no_double_dip", _walk_down_no_double_dip],
		["stand_motion_and_contacts", _stand_motion_and_contacts],
		["mid_change_interruptions", _mid_change_interruptions],
		["walk_stop_continuity", _walk_stop_continuity],
		["blow_crouch_continuity", _blow_crouch_continuity],
		["hit_during_crouch", _hit_during_crouch],
		["upright_walk_unchanged", _upright_walk_unchanged],
		["heft_increases_lag", _heft_increases_lag],
	]:
		var failure: String = (check[1] as Callable).call(rng)
		if failure != "":
			failures.append("%s: %s" % [check[0], failure])
	if not failures.is_empty():
		push_error("\n".join(failures))
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _figure(low: bool, look: Dictionary) -> Node3D:
	var f: Node3D = Figure.new()
	f.auto_advance = false
	root.add_child(f)
	f.crouched = low
	f.wear(look)
	f.teleport(Vector3.ZERO, 0.0)
	for i in (12 if low else 6):
		f.advance(0.04)
	return f


static func _hips_y(f: Node3D) -> float:
	var sk: Skeleton3D = f.skeleton()
	return sk.get_bone_global_pose(sk.find_bone("pelvis")).origin.y


static func _pitch_deg(f: Node3D, bone: String) -> float:
	var sk: Skeleton3D = f.skeleton()
	var i := sk.find_bone(bone)
	var b := (sk.get_bone_global_pose(i).basis * sk.get_bone_global_rest(i).basis.inverse()).orthonormalized()
	return rad_to_deg(asin(clampf((b * Vector3.UP).z, -1.0, 1.0)))


func _weapon_floor(f: Node3D) -> float:
	var weapon: MeshInstance3D = f.weapon()
	if weapon == null:
		return INF
	var mesh := weapon.mesh
	var xf := weapon.global_transform
	var box := mesh.get_aabb()
	var aabb_low := INF
	for ci in 8:
		aabb_low = minf(aabb_low, (xf * box.get_endpoint(ci)).y)
	if aabb_low >= 0.01:
		return aabb_low
	if not _verts.has(mesh):
		var seen := {}
		for surface in mesh.get_surface_count():
			for at: Vector3 in mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]:
				seen[at] = true
		_verts[mesh] = PackedVector3Array(seen.keys())
	var low := INF
	for at: Vector3 in xf * (_verts[mesh] as PackedVector3Array):
		low = minf(low, at.y)
	return low


func _head_overlap(f: Node3D, body: String) -> HeadOverlap:
	if not _head_overlaps.has(body):
		_head_overlaps[body] = HeadOverlap.new(f)
	return _head_overlaps[body]


## Records per-frame displacement of head and both weapon ends (and feet when `with_feet`), checking
## that no frame leaps past its temporal neighbours plus LEEWAY (or reference swing/hit motion).
class PointLeap:
	const NAMES_BASE := ["head", "weapon_butt", "weapon_tip"]
	const NAMES_FEET := ["head", "foot_l", "foot_r", "weapon_butt", "weapon_tip"]
	var _names: Array = NAMES_BASE
	var _with_feet := false
	var _prev: Array[PackedVector3Array] = []
	var _steps: Array[PackedFloat32Array] = []
	var _labels: Array[String] = []
	var _active: Array[bool] = []
	var _ref_prev: Array = [[], []]
	var _ref_steps: Array = [[], []]

	func _init(with_feet := false) -> void:
		_with_feet = with_feet
		_names = NAMES_FEET if with_feet else NAMES_BASE

	static func _step_of(now: Array[PackedVector3Array], prev: Array[PackedVector3Array]) -> PackedFloat32Array:
		var out := PackedFloat32Array()
		var n := mini(now[0].size(), prev[0].size())
		out.resize(n)
		for i in n:
			out[i] = minf(now[0][i].distance_to(prev[0][i]), now[1][i].distance_to(prev[1][i]))
		return out

	func sample(f: Node3D, label: String, check := true, refs: Array[Node3D] = []) -> void:
		var now := PosturePoints.of(f, _with_feet)
		var ref_now: Array = []
		for r in refs:
			ref_now.append(PosturePoints.of(r, _with_feet))
		if not _prev.is_empty():
			_steps.append(_step_of(now, _prev))
			_labels.append(label)
			_active.append(check)
			for k in 2:
				if k < ref_now.size() and not (_ref_prev[k] as Array).is_empty():
					(_ref_steps[k] as Array).append(_step_of(ref_now[k], _ref_prev[k]))
				else:
					(_ref_steps[k] as Array).append(PackedFloat32Array())
		_prev = now
		for k in mini(2, ref_now.size()):
			_ref_prev[k] = ref_now[k]

	static func _at(steps: Array, idx: int, pt: int) -> float:
		if idx < 0 or idx >= steps.size():
			return 0.0
		var row: PackedFloat32Array = steps[idx]
		return row[pt] if pt < row.size() else 0.0

	static func _allowed(steps: Array, idx: int, pt: int) -> float:
		var p1 := _at(steps, idx - 1, pt)
		var p2 := _at(steps, idx - 2, pt)
		var n1 := _at(steps, idx + 1, pt)
		var n2 := _at(steps, idx + 2, pt)
		return maxf(p1 + maxf(0.0, p1 - p2), n1 + maxf(0.0, n1 - n2))

	static func _spike(steps: Array, idx: int, pt: int) -> float:
		return _at(steps, idx, pt) - _allowed(steps, idx, pt)

	func check_all() -> Dictionary:
		var worst := -INF
		var failure := ""
		for i in _steps.size():
			if not _active[i]:
				continue
			var cur := _steps[i]
			for pt in cur.size():
				var sp := _spike(_steps, i, pt)
				var ref_sp := 0.0
				for k in 2:
					var rs: Array = _ref_steps[k]
					if i < rs.size() and pt < (rs[i] as PackedFloat32Array).size():
						ref_sp = maxf(ref_sp, _spike(rs, i, pt))
				var excess := sp - ref_sp
				if excess > worst:
					worst = excess
					if excess > CrouchToggle.LEEWAY:
						var allow := _allowed(_steps, i, pt)
						failure = "%s: %s leaped %.1f mm (step %.1f, allow %.1f, ref %.1f, limit %.1f mm)" % [
							_labels[i], _names[pt], excess * 1000.0,
							cur[pt] * 1000.0, allow * 1000.0,
							ref_sp * 1000.0, CrouchToggle.LEEWAY * 1000.0
						]
		return {"worst": worst, "failure": failure}


class PosturePoints:
	const BONES_BASE := ["head"]
	const BONES_FEET := ["head", "foot_l", "foot_r"]

	static func of(f: Node3D, with_feet := false) -> Array[PackedVector3Array]:
		var sk: Skeleton3D = f.skeleton()
		var into: Transform3D = f.body().global_transform.affine_inverse()
		var world := PackedVector3Array()
		var own := PackedVector3Array()
		var bones: Array = BONES_FEET if with_feet else BONES_BASE
		for bone: String in bones:
			var pt := sk.global_transform * sk.get_bone_global_pose(sk.find_bone(bone)).origin
			world.append(pt)
			own.append(into * pt)
		var weapon: MeshInstance3D = f.weapon()
		if weapon != null:
			var box := weapon.mesh.get_aabb()
			var c := box.get_center()
			for y: float in [box.position.y, box.end.y]:
				var pt := weapon.global_transform * Vector3(c.x, y, c.z)
				world.append(pt)
				own.append(into * pt)
		return [world, own]


func _check_weapon(f: Node3D, tag: String) -> String:
	var weapon: MeshInstance3D = f.weapon()
	if weapon == null:
		return ""
	var sk: Skeleton3D = f.skeleton()
	var hand_r := sk.global_transform * sk.get_bone_global_pose(sk.find_bone("hand_r"))
	var palm_r: Vector3 = hand_r * f._gear.hand().palm
	var grip_at: Vector3 = weapon.global_transform * f._gear.grip()
	var grip_off := palm_r.distance_to(grip_at)
	if grip_off > OneHold.GRIP_EPS:
		return "%s: primary fist %.2f mm off grip" % [tag, grip_off * 1000.0]
	if f._gear.is_in_both_hands():
		var fist_l := sk.global_transform * sk.get_bone_global_pose(sk.find_bone("hand_l")).origin
		var local_l: Vector3 = weapon.global_transform.affine_inverse() * fist_l
		var box: AABB = weapon.mesh.get_aabb()
		var off_l := Vector3(local_l.x, maxf(0.0, box.position.y + CombatGear.HALF_FIST - local_l.y), local_l.z).length()
		if off_l > OneHold.SHAFT_OFF:
			return "%s: left fist %.2f mm off haft" % [tag, off_l * 1000.0]
	var floor_y := _weapon_floor(f)
	if floor_y < -OneHold.GROUND_EPS:
		return "%s: weapon %.2f mm into floor" % [tag, -floor_y * 1000.0]
	return ""


## Upright walk bob (x) and peak hip height (y) at `speed`, `hz`, `carried`.
func _upright_walk_range(speed: float, hz: float, carried: bool) -> Vector2:
	var f := _figure(false, {"hand": "sword", "body": ""})
	var dt := 1.0 / hz
	var at := Vector3.ZERO
	var lo := INF
	var hi := -INF
	var total := int(ceil(1.3 * hz))
	var start := int(ceil(0.6 * hz))
	for i in total:
		at.z += speed * dt
		if carried:
			f.off = 0.0
		f.place(at, 0.0, true, (i + 1) * dt)
		f.advance(dt)
		if i >= start:
			var y := _hips_y(f)
			lo = minf(lo, y)
			hi = maxf(hi, y)
	f.free()
	return Vector2(hi - lo, hi)


static func _looks() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for body: String in [""] + WornPiece.keys():
		for hand: String in [""] + Array(CombatGear.weapon_keys()):
			out.append({"hand": hand, "body": body})
	return out


func _walk_down_no_double_dip(rng: RandomNumberGenerator) -> String:
	var looks := _looks()
	var rates := CrouchToggle.RATES
	var range_cache := {}
	var worst_rebound := 0.0
	var sum_rebound := 0.0
	var worst_over_peak := -INF
	var worst_leap := -INF
	for c in WALK_CASES:
		var hz := rates[c % rates.size()]
		var carried := (c / rates.size()) % 2 == 0
		var dt := 1.0 / hz
		var speed := snappedf(rng.randf_range(1.4, 3.2), 0.4)
		var decel_s := rng.randf_range(0.35, 0.80)
		var bkey := [speed, hz, carried]
		if not range_cache.has(bkey):
			range_cache[bkey] = _upright_walk_range(speed, hz, carried)
		var walk_range: Vector2 = range_cache[bkey]
		var bob := walk_range.x
		var up_peak := walk_range.y
		var look: Dictionary = looks[rng.randi_range(0, looks.size() - 1)]
		var f := _figure(false, look)
		var at := Vector3.ZERO
		var cur_speed := speed
		var pre_steps := int(ceil((0.6 + rng.randf_range(0.0, 0.45)) * hz))
		for i in pre_steps:
			at.z += cur_speed * dt
			if carried:
				f.off = 0.0
			f.place(at, 0.0, true, (i + 1) * dt)
			f.advance(dt)
		var step_before: float = f.observe().step_length
		var leap := PointLeap.new()
		leap.sample(f, "walk case %d start" % c, false)
		f.crouched = true
		var min_y := _hips_y(f)
		var max_y := min_y
		var max_rebound := 0.0
		var down_steps := int(ceil(0.65 * hz))
		var target_speed := speed * Footfall.LOW
		var ramp := (speed - target_speed) / decel_s
		for i in down_steps:
			cur_speed = move_toward(cur_speed, target_speed, ramp * dt)
			at.z += cur_speed * dt
			if carried:
				f.off = 0.0
			f.place(at, 0.0, true, (pre_steps + i + 1) * dt)
			f.advance(dt)
			var y := _hips_y(f)
			max_y = maxf(max_y, y)
			if y < min_y:
				min_y = y
			else:
				max_rebound = maxf(max_rebound, y - min_y)
			var tag := "walk case %d (%d Hz, car=%s, v=%.1f, %s) f%d" % [c, int(hz), carried, speed, look.hand, i]
			leap.sample(f, tag)
			var err := _check_weapon(f, tag)
			if err != "":
				f.free()
				return err
		var step_after: float = f.observe().step_length
		f.free()
		var lr := leap.check_all()
		worst_leap = maxf(worst_leap, float(lr.worst))
		if lr.failure != "":
			return lr.failure
		sum_rebound += max_rebound
		worst_rebound = maxf(worst_rebound, max_rebound)
		if max_rebound > bob + BOB_EPS:
			return "case %d (%d Hz, carried=%s, v=%.1f, dec=%.2f, %s): hips rebounded %.2f cm > upright bob %.2f cm" % [
				c, int(hz), carried, speed, decel_s, look, max_rebound * 100.0, bob * 100.0
			]
		if carried:
			worst_over_peak = maxf(worst_over_peak, max_y - up_peak)
			if max_y > up_peak + PEAK_EPS:
				return "case %d (%d Hz, v=%.1f, %s): hips rose %.2f mm above upright walk peak" % [
					c, int(hz), speed, look, (max_y - up_peak) * 1000.0
				]
		if step_after >= step_before:
			return "case %d: stride did not shorten (%.3f -> %.3f m)" % [c, step_before, step_after]
	print("  walk->down (%d cases, 30..240 Hz): avg rebound %.2f cm, max %.2f cm, max over peak %+.2f mm, worst leap %.1f mm" % [
		WALK_CASES, sum_rebound / WALK_CASES * 100.0, worst_rebound * 100.0, worst_over_peak * 1000.0, worst_leap * 1000.0
	])
	return ""


static func _t50(vals: Array[float], start_v: float, end_v: float, dt: float) -> float:
	var span := end_v - start_v
	if absf(span) < 1e-6:
		return 0.0
	for i in vals.size():
		var frac := (vals[i] - start_v) / span
		if frac >= 0.5:
			if i == 0:
				return 0.0
			var prev := (vals[i - 1] - start_v) / span
			var alpha := clampf((0.5 - prev) / maxf(frac - prev, 1e-6), 0.0, 1.0)
			return (float(i) + alpha) * dt
	return -1.0


func _stand_motion_and_contacts(_rng: RandomNumberGenerator) -> String:
	var looks := _looks()
	var rates := STAND_RATES
	var weapons_per_body := CombatGear.weapon_keys().size() + 1
	var worst_sole := INF
	var worst_slide := 0.0
	var worst_dip := 0.0
	var worst_overlap := 0.0
	var worst_weapon := INF
	var worst_leap := -INF
	for c in looks.size():
		var look: Dictionary = looks[c]
		var hz := rates[(c + c / weapons_per_body) % rates.size()]
		var dt := 1.0 / hz
		var f := _figure(false, look)
		var up_hy := _hips_y(f)
		var up_cp := _pitch_deg(f, "chest")
		var up_hp := _pitch_deg(f, "head")
		var lo_hy := 0.0
		var lo_cp := 0.0
		var lo_hp := 0.0
		var head := _head_overlap(f, look.body)
		var leap := PointLeap.new()
		leap.sample(f, "stand case %d start" % c, false)
		var frames := int(ceil(0.50 * hz))
		var ov_stride := maxi(1, int(round(hz / 8.0)))
		var down_hy: Array[float] = []
		var down_cp: Array[float] = []
		var down_hp: Array[float] = []
		var up_hy_a: Array[float] = []
		var up_cp_a: Array[float] = []
		var up_hp_a: Array[float] = []
		var peak_up_cp := -INF
		for phase in [1, -1]:
			var edges := {}
			f.crouched = phase == 1
			for i in frames:
				f.advance(dt)
				var hy := _hips_y(f)
				var cp := _pitch_deg(f, "chest")
				var hp := _pitch_deg(f, "head")
				if phase == 1:
					down_hy.append(hy); down_cp.append(cp); down_hp.append(hp)
				else:
					up_hy_a.append(hy); up_cp_a.append(cp); up_hp_a.append(hp)
					if i * dt < 0.14:
						peak_up_cp = maxf(peak_up_cp, cp)
				var tag := "stand case %d (%s, %s, %d Hz) %s f%d" % [c, look.hand, look.body, int(hz), "down" if phase == 1 else "up", i]
				leap.sample(f, tag)
				var soles := Footfall.soles(f)
				if soles.min() < -OneHold.GROUND_EPS:
					f.free()
					return "%s: sole penetrated floor (%.2f mm)" % [tag, soles.min() * 1000.0]
				if soles.min() > Footfall.LIFTED:
					f.free()
					return "%s: both feet off ground (%s)" % [tag, soles]
				worst_sole = minf(worst_sole, soles.min())
				for foot in Footfall.FEET:
					var cs := Footfall.corners(f, foot)
					for ei in cs.size():
						var pt: Vector3 = cs[ei]
						var key := [foot, ei]
						if pt.y > BEARING:
							edges.erase(key)
						else:
							var held: Vector3 = edges.get_or_add(key, pt)
							var slide := Vector2(pt.x - held.x, pt.z - held.z).length()
							worst_slide = maxf(worst_slide, slide)
							if slide > SLIDE_MAX:
								f.free()
								return "%s: %s slid %.2f mm while bearing" % [tag, foot, slide * 1000.0]
				var werr := _check_weapon(f, tag)
				if werr != "":
					f.free()
					return werr
				if f.weapon() != null:
					worst_weapon = minf(worst_weapon, _weapon_floor(f))
				if i % ov_stride == 0:
					var shown: Dictionary = head.shown(f)
					for part: String in shown:
						var high: float = shown[part]
						worst_overlap = maxf(worst_overlap, high)
						if high > CrouchTest.SHOWS:
							f.free()
							return "%s: %s showed %.2f mm through head (> %.1f mm)" % [tag, part, high * 1000.0, CrouchTest.SHOWS * 1000.0]
			if phase == 1:
				lo_hy = down_hy[-1]
				lo_cp = down_cp[-1]
				lo_hp = down_hp[-1]
				var min_down_hy: float = down_hy.min()
				worst_dip = maxf(worst_dip, lo_hy - min_down_hy)
				if lo_hy - min_down_hy > CATCH_MAX:
					f.free()
					return "case %d (%s, %d Hz): knee catch %.2f cm > 1.0 cm" % [c, look, int(hz), (lo_hy - min_down_hy) * 100.0]
		f.free()
		var lr := leap.check_all()
		worst_leap = maxf(worst_leap, float(lr.worst))
		if lr.failure != "":
			return lr.failure
		var dh := _t50(down_hy, up_hy, lo_hy, dt)
		var dc := _t50(down_cp, up_cp, lo_cp, dt)
		var dhd := _t50(down_hp, up_hp, lo_hp, dt)
		if not (dh < dc and dc < dhd):
			return "case %d (%s, %d Hz): down order broken (hips %.0f, chest %.0f, head %.0f ms)" % [
				c, look, int(hz), dh * 1000.0, dc * 1000.0, dhd * 1000.0
			]
		var uh := _t50(up_hy_a, lo_hy, up_hy, dt)
		var uc := _t50(up_cp_a, lo_cp, up_cp, dt)
		var uhd := _t50(up_hp_a, lo_hp, up_hp, dt)
		if not (uh < uc and uc < uhd):
			return "case %d (%s, %d Hz): up order broken (hips %.0f, chest %.0f, head %.0f ms)" % [
				c, look, int(hz), uh * 1000.0, uc * 1000.0, uhd * 1000.0
			]
		if peak_up_cp <= lo_cp + 1.5:
			return "case %d (%s): up did not shift chest forward first (peak %.1f vs low %.1f deg)" % [c, look, peak_up_cp, lo_cp]
	print("  stand (%d looks, 30..240 Hz): min sole %.2f mm, max slide %.2f mm, max dip %.2f cm, min weapon %.1f mm, max head overlap %.2f mm, worst leap %.1f mm" % [
		looks.size(), worst_sole * 1000.0, worst_slide * 1000.0, worst_dip * 100.0, worst_weapon * 1000.0, worst_overlap * 1000.0, worst_leap * 1000.0
	])
	return ""


## Standing V followed by walking off at any moment (or reversed mid-change, including during settle).
func _mid_change_interruptions(rng: RandomNumberGenerator) -> String:
	var weapons: Array[String] = CombatGear.weapon_keys()
	weapons.append("")
	var armours := ["", "vest", "scale_armor"]
	var rates := CrouchToggle.RATES
	var worst_excess := -INF
	var worst_leap := -INF
	for c in INTERRUPT_CASES:
		var hz := rates[c % rates.size()]
		var dt := 1.0 / hz
		var look := {"hand": weapons[c % weapons.size()], "body": armours[(c / weapons.size()) % armours.size()]}
		var sets_off := c >= 8
		var start_low := (c >= 4 and c < 8) or c >= 16
		var carried := sets_off and (c % 2 == 1)
		var first_v := rng.randf_range(0.02, 0.10)
		var slot := ((c - 8) % 8) / 2
		var move_at := first_v + 0.03 + (float(slot) + rng.randf()) / 4.0 * 0.24 if sets_off else INF
		var speed := rng.randf_range(1.0, Footfall.WALK)
		var heading := 0.0
		var turn_rate := rng.randf_range(-2.2, 2.2) if sets_off and (c % 3 == 0) else 0.0
		var flips: Array[float] = [first_v]
		if not sets_off:
			# Cover both early reversal and reversal during the 0.32..0.44 s settle window.
			flips.append(first_v + (rng.randf_range(0.32, 0.42) if c % 4 == 0 else rng.randf_range(0.04, 0.28)))
			if rng.randf() < 0.4:
				flips.append(flips[1] + rng.randf_range(0.05, 0.24))
		elif rng.randf() < 0.45:
			flips.append(move_at + rng.randf_range(0.03, 0.22))
		var bodies: Array[Node3D] = [_figure(false, look), _figure(true, look), _figure(start_low, look)]
		var tracker := CrouchAction.Tracker.new(bodies[0], hz)
		var leap := PointLeap.new(hz >= 144.0)
		leap.sample(bodies[2], "interrupt %d start" % c, false)
		var low := start_low
		var at := [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
		var cur_speed := 0.0
		var total := int(ceil(0.85 * hz))
		for i in total:
			var now := i * dt
			while not flips.is_empty() and now >= flips[0]:
				flips.pop_front()
				low = not low
			var walking := now >= move_at
			if walking:
				cur_speed = move_toward(cur_speed, speed, RAMP * dt)
				heading += turn_rate * dt
			for k in 3:
				var is_low: bool = [false, true, low][k]
				bodies[k].crouched = is_low
				if walking:
					at[k] += Vector3(sin(heading), 0.0, cos(heading)) * cur_speed * (Footfall.LOW if is_low else 1.0) * dt
				if carried:
					bodies[k].off = 0.0
				bodies[k].place(at[k], heading, walking, now + dt)
				bodies[k].advance(dt)
			var tag := "interrupt %d (%s, %s, %d Hz @ %.3fs)" % [c, "walk" if sets_off else "stand", look.hand, int(hz), now]
			tracker.record(bodies, tag, true, false, walking)
			leap.sample(bodies[2], tag)
			if not walking:
				var soles := Footfall.soles(bodies[2])
				if soles.min() < -OneHold.GROUND_EPS:
					for b in bodies:
						b.free()
					return "%s: sole %.2f mm in floor" % [tag, soles.min() * 1000.0]
			var werr := _check_weapon(bodies[2], tag)
			if werr != "":
				for b in bodies:
					b.free()
				return werr
		tracker.finish()
		for b in bodies:
			b.free()
		worst_excess = maxf(worst_excess, tracker.worst)
		if tracker.failure != "":
			return tracker.failure
		var lr := leap.check_all()
		worst_leap = maxf(worst_leap, float(lr.worst))
		if lr.failure != "":
			return lr.failure
	print("  interruptions (%d cases, 30..240 Hz): worst joint %.2f cm, worst point leap %.1f mm (limit %.1f mm)" % [
		INTERRUPT_CASES, worst_excess * 100.0, worst_leap * 1000.0, CrouchToggle.LEEWAY * 1000.0
	])
	return ""


## Walking (upright or crouched), pressing V before or right after stopping so the idle blend
## hands over into a live posture change without leaping the head or weapon ends.
func _walk_stop_continuity(rng: RandomNumberGenerator) -> String:
	var weapons: Array[String] = CombatGear.weapon_keys()
	var rates := CrouchToggle.RATES
	var worst_leap := -INF
	for c in WALK_STOP_CASES:
		var hz := rates[c % rates.size()]
		var dt := 1.0 / hz
		var hand := weapons[c % weapons.size()]
		var look := {"hand": hand, "body": "" if c % 2 == 0 else "scale_armor"}
		var start_low := (c / rates.size()) % 2 == 1
		var before_stop := (c / (rates.size() * 2)) % 2 == 0
		var carried := c % 3 != 0
		var speed := Footfall.WALK * (Footfall.LOW if start_low else rng.randf_range(0.6, 1.0))
		var stop_at := rng.randf_range(0.50, 0.78)
		# Press V either while walking before stopping, or during the idle blend right after stopping.
		var wslot := float(c % rates.size()) + rng.randf()
		var v_at := stop_at + (-0.20 + wslot / float(rates.size()) * 0.13 if before_stop else 0.01 + wslot / float(rates.size()) * 0.26)
		var second_v := v_at + rng.randf_range(0.08, 0.22) if rng.randf() < 0.4 else INF
		var f := _figure(start_low, look)
		var leap := PointLeap.new(hz >= 144.0)
		var at := Vector3.ZERO
		var low := start_low
		var cur_speed := speed
		var total := int(ceil((stop_at + 0.65) * hz))
		for i in total:
			var now := i * dt
			if v_at >= 0.0 and now >= v_at:
				low = not low
				v_at = -1.0
			if second_v < INF and now >= second_v:
				low = not low
				second_v = INF
			f.crouched = low
			var walking := now < stop_at
			if walking:
				var want := Footfall.WALK * (Footfall.LOW if low else 1.0)
				cur_speed = move_toward(cur_speed, want, RAMP * dt)
				at.z += cur_speed * dt
			if carried:
				f.off = 0.0
			f.place(at, 0.0, walking, now + dt)
			f.advance(dt)
			var tag := "walk-stop %d (%s, start_low=%s, %d Hz @ %.3fs)" % [c, hand, start_low, int(hz), now]
			leap.sample(f, tag, now >= 0.35)
			if now >= 0.35:
				var werr := _check_weapon(f, tag)
				if werr != "":
					f.free()
					return werr
		f.free()
		var lr := leap.check_all()
		worst_leap = maxf(worst_leap, float(lr.worst))
		if lr.failure != "":
			return lr.failure
	print("  walk->stop+V (%d cases, 30..240 Hz): worst point leap %.1f mm (limit %.1f mm)" % [
		WALK_STOP_CASES, worst_leap * 1000.0, CrouchToggle.LEEWAY * 1000.0
	])
	return ""


## V pressed at any phase of a blow (windup, strike, recover) and followed through recovery and
## settle, across all weapons and 30..240 Hz: weapon never enters the floor and neither end leaps.
func _blow_crouch_continuity(rng: RandomNumberGenerator) -> String:
	var weapons: Array[String] = CombatGear.weapon_keys()
	var rates := STAND_RATES
	var worst_leap := -INF
	var first_weapon_err := ""
	for c in BLOW_CASES:
		var hz := rates[c % rates.size()]
		var dt := 1.0 / hz
		var hand := weapons[c % weapons.size()]
		var look := {"hand": hand, "body": "" if c % 2 == 0 else "scale_armor"}
		var start_low := (c / weapons.size()) % 2 == 1
		var phase_pick := (c + c / weapons.size()) % 3
		var d_wind := rng.randf_range(0.22, 0.30)
		var d_strike := rng.randf_range(0.08, 0.12)
		var d_rec := rng.randf_range(0.28, 0.44)
		var v_at := 0.0
		match phase_pick:
			0: v_at = rng.randf_range(0.02, d_wind * 0.85)
			1: v_at = d_wind + rng.randf_range(0.01, d_strike * 0.85)
			_: v_at = d_wind + d_strike + rng.randf_range(0.01, d_rec * 0.85)
		var v2_at := v_at + rng.randf_range(0.08, 0.24) if rng.randf() < 0.35 else INF
		var total := d_wind + d_strike + d_rec + 0.55
		var body := _figure(start_low, look)
		var need_refs: bool = hz <= 60.0 or bool(body._gear.is_in_both_hands())
		var bodies: Array[Node3D] = []
		var refs: Array[Node3D] = []
		if need_refs:
			var r0 := _figure(false, look)
			var r1 := _figure(true, look)
			bodies.append(r0)
			bodies.append(r1)
			refs.append(r0)
			refs.append(r1)
		bodies.append(body)
		var no_refs: Array[Node3D] = []
		var leap := PointLeap.new()
		leap.sample(body, "blow %d start" % c, false, refs)
		var low := start_low
		var in_combat := false
		var ref_until := d_wind + d_strike + d_rec + 0.08
		for i in int(ceil(total * hz)):
			var t := (i + 1) * dt
			if v_at >= 0.0 and t >= v_at:
				low = not low
				v_at = -1.0
			if v2_at < INF and t >= v2_at:
				low = not low
				v2_at = INF
			var phase := "idle"
			var progress := 0.0
			if t < d_wind:
				phase = "windup"
				progress = t / d_wind
			elif t < d_wind + d_strike:
				phase = "strike"
				progress = (t - d_wind) / d_strike
			elif t < d_wind + d_strike + d_rec:
				phase = "recover"
				progress = (t - d_wind - d_strike) / d_rec
			var entering := phase != "idle" and not in_combat
			in_combat = phase != "idle"
			var track_refs := need_refs and t <= ref_until
			var state := {"observed_id": 0, "heading": 0.0, "phase": phase, "phase_start_tick": 1, "phase_end_tick": 20}
			if track_refs:
				for k in 2:
					bodies[k].crouched = k == 1
					if not bodies[k].present_combat(state, progress, false, {}, dt):
						bodies[k].advance(dt)
			body.crouched = low
			if not body.present_combat(state, progress, false, {}, dt):
				body.advance(dt)
			var tag := "blow %d (%s, start_low=%s, %s, %d Hz @ %.3fs)" % [c, hand, start_low, phase, int(hz), t]
			leap.sample(body, tag, not entering, refs if track_refs else no_refs)
			if phase == "idle" and first_weapon_err == "":
				first_weapon_err = _check_weapon(body, tag)
		for b in bodies:
			b.free()
		var lr := leap.check_all()
		worst_leap = maxf(worst_leap, float(lr.worst))
		if lr.failure != "":
			return lr.failure
	if first_weapon_err != "":
		return first_weapon_err
	print("  blow+V (%d cases, 30..240 Hz): worst point leap %.1f mm (limit %.1f mm)" % [
		BLOW_CASES, worst_leap * 1000.0, CrouchToggle.LEEWAY * 1000.0
	])
	return ""


static func _check_sync_clock(f: Node3D, prev_low: float, prev_trail: float, prev_way: float, dt: float, tag: String) -> String:
	var want := Crouch.Change.new()
	want.low = clampf(prev_low, 0.0, 1.0)
	want.trail = clampf(prev_trail, 0.0, 1.0)
	want.way = prev_way
	want.step(f.crouched, dt)
	if absf(float(f._posture.low) - want.low) > 0.0005 or absf(float(f._posture.trail) - want.trail) > 0.0005:
		return "%s: posture clock jumped (got low=%.4f trail=%.4f, expected %.4f / %.4f)" % [
			tag, float(f._posture.low), float(f._posture.trail), want.low, want.trail
		]
	return ""


## Hit (`hurt`) landing at generated moments during V — standing (with off=0, StruckSway and varied
## idle waits), stopping blends, setting-off blends, turns, blow-recovery blends and steady walks,
## across all weapons, both directions and 30..240 Hz: the posture clock always continues from the
## drawn (low, trail) of the frame before, and drawn weapon ends (plus feet at >= 144 Hz) do not leap.
func _hit_during_crouch(rng: RandomNumberGenerator) -> String:
	var weapons: Array[String] = CombatGear.weapon_keys()
	var rates := CrouchToggle.RATES
	var worst_stand_leap := -INF
	for c in HIT_STAND_CASES:
		var hz := rates[c % rates.size()]
		var dt := 1.0 / hz
		var hand := weapons[c % weapons.size()]
		var look := {"hand": hand, "body": "" if c % 2 == 0 else "scale_armor"}
		var start_low := c >= 12
		var pre_wait := rng.randf_range(0.0, 0.45)
		var band := (c % 12) / rates.size()
		var hit_at := 0.04 + (float(band) + rng.randf()) / 3.0 * 0.34 if band < 2 else rng.randf_range(0.28, 0.41)
		var with_sway := c % 2 == 1
		var body := _figure(start_low, look)
		var r0 := _figure(false, look)
		var r1 := _figure(true, look)
		var refs: Array[Node3D] = [r0, r1]
		for i in int(ceil(pre_wait * hz)):
			var pt := (i + 1) * dt
			for b: Node3D in [body, r0, r1]:
				b.off = 0.0
				b.place(Vector3.ZERO, 0.0, false, pt)
				b.advance(dt)
		var leap := PointLeap.new(hz >= 144.0)
		leap.sample(body, "hit %d start" % c, false, refs)
		body.crouched = not start_low
		var hurt_dur := 0.28
		var total := hit_at + 0.22
		var hit_started := false
		var sways: Array = [null, null, null]
		for i in int(ceil(total * hz)):
			var t := (i + 1) * dt
			var prev_low: float = body._shown_low
			var prev_trail: float = body._shown_trail
			var prev_way: float = body._posture.way
			var sim_t := pre_wait + t
			for b: Node3D in [body, r0, r1]:
				b.off = 0.0
				b.place(Vector3.ZERO, 0.0, false, sim_t)
			var entering := t >= hit_at and not hit_started
			if t >= hit_at:
				if entering:
					hit_started = true
					if with_sway:
						for k in 3:
							var sw := StruckSway.new()
							sw.take(0, Blow.unseen(0.0, 0.14, 0.34), 1.0)
							sways[k] = sw
				var prog := clampf((t - hit_at) / hurt_dur, 0.0, 1.0)
				var st := {"observed_id": 0, "heading": 0.0, "phase": "hurt", "phase_start_tick": 1, "phase_end_tick": 20}
				var all_b: Array[Node3D] = [body, r0, r1]
				for k in 3:
					if sways[k] != null:
						(sways[k] as StruckSway).look(st, (t - hit_at) * 60.0, 60.0)
						all_b[k].struck = sways[k]
					all_b[k].present_combat(st, prog, false, {}, dt)
			else:
				r0.advance(dt)
				r1.advance(dt)
				body.advance(dt)
			var tag := "hit-stand %d (%s, %s, %d Hz d=%.3f @ %.3fs)" % [c, hand, "up" if start_low else "dn", int(hz), hit_at, t]
			if entering:
				var cerr := _check_sync_clock(body, prev_low, prev_trail, prev_way, dt, tag)
				if cerr != "":
					body.free(); r0.free(); r1.free()
					return cerr
			leap.sample(body, tag, true, refs)
			var werr := _check_weapon(body, tag)
			if werr != "":
				body.free(); r0.free(); r1.free()
				return werr
		body.free(); r0.free(); r1.free()
		var lr := leap.check_all()
		worst_stand_leap = maxf(worst_stand_leap, float(lr.worst))
		if lr.failure != "":
			return lr.failure

	# Blended and moving interruptions (0=stop blend, 1=set-off blend, 2=turn, 3=blow recovery blend,
	# 4=steady walk) over generated times, gaps, frame rates and both directions.
	var worst_blend_leap := -INF
	var blend_leap_cases := 0
	for c in HIT_BLEND_CASES:
		var kind := 0 if c < weapons.size() else (1 + (c - weapons.size()) % 4)
		var hz := rates[c % rates.size()]
		var dt := 1.0 / hz
		var hand := weapons[c % weapons.size()]
		var look := {"hand": hand, "body": "scale_armor" if c % 2 == 0 else ""}
		var start_low := (c / rates.size()) % 2 == 1
		var f := _figure(start_low, look)
		var track_pts := kind == 0
		var r0: Node3D = _figure(false, look) if track_pts else null
		var r1: Node3D = _figure(true, look) if track_pts else null
		var refs: Array[Node3D] = []
		var all_b: Array[Node3D] = [f]
		if track_pts:
			refs = [r0, r1]
			all_b = [f, r0, r1]
		var leap := PointLeap.new(hz >= 144.0) if track_pts else null
		var at := Vector3.ZERO
		var heading := 0.0
		var speed := Footfall.WALK * (Footfall.LOW if start_low else 1.0)
		var stop_at := rng.randf_range(0.42, 0.68)
		var move_at := rng.randf_range(0.04, 0.22)
		var turn_rate := rng.randf_range(1.2, 2.6) * (-1.0 if c % 2 == 0 else 1.0)
		var d_w := 0.24; var d_s := 0.09; var d_r := 0.30
		var blow_end := d_w + d_s + d_r
		var v_at := 0.0
		var hit_at := 0.0
		match kind:
			0:
				v_at = stop_at + rng.randf_range(0.01, 0.11)
				hit_at = v_at + rng.randf_range(0.09, 0.18)
			1:
				v_at = rng.randf_range(0.02, 0.08)
				move_at = v_at + rng.randf_range(0.04, 0.20)
				hit_at = move_at + rng.randf_range(0.03, 0.18)
			2:
				v_at = rng.randf_range(0.18, 0.38)
				hit_at = v_at + rng.randf_range(0.05, 0.22)
			3:
				v_at = blow_end + rng.randf_range(-0.12, 0.12)
				hit_at = maxf(blow_end + 0.04, v_at + rng.randf_range(0.04, 0.16))
			_:
				v_at = rng.randf_range(0.38, 0.58)
				hit_at = v_at + rng.randf_range(0.06, 0.24)
		var total := hit_at + (0.14 if track_pts else 0.04)
		var hit_started := false
		var idle_reset_done := false
		var v_done := false
		var hurt_dur := 0.28
		for i in int(ceil(total * hz)):
			var t := (i + 1) * dt
			if not v_done and t >= v_at:
				f.crouched = not start_low
				v_done = true
			var walking := false
			match kind:
				0:
					walking = t < stop_at
					if walking:
						at.z += speed * dt
					elif not idle_reset_done:
						idle_reset_done = true
						for b in all_b:
							b._idle_phase = 0.0
				1:
					walking = t >= move_at
					if walking:
						var want_s := Footfall.WALK * (Footfall.LOW if f.crouched else 1.0)
						speed = move_toward(speed, want_s, RAMP * dt)
						at.z += speed * dt
				2:
					walking = c % 2 == 0
					heading += turn_rate * dt
					if walking:
						at += Vector3(sin(heading), 0.0, cos(heading)) * speed * dt
				3:
					walking = false
					if t >= blow_end and not idle_reset_done:
						idle_reset_done = true
						for b in all_b:
							b._idle_phase = 0.0
				_:
					walking = true
					var want_w := Footfall.WALK * (Footfall.LOW if f.crouched else 1.0)
					speed = move_toward(speed, want_w, RAMP * dt)
					at.z += speed * dt
			var prev_low: float = f._shown_low
			var prev_trail: float = f._shown_trail
			var prev_way: float = f._posture.way
			for b in all_b:
				b.off = 0.0
				b.place(at, heading, walking, t)
			var entering := t >= hit_at and not hit_started
			if t >= hit_at:
				hit_started = true
				var prog := clampf((t - hit_at) / hurt_dur, 0.0, 1.0)
				var st := {"observed_id": 0, "heading": heading, "phase": "hurt", "phase_start_tick": 1, "phase_end_tick": 20}
				for b in all_b:
					b.present_combat(st, prog, false, {}, dt)
			elif kind == 3:
				var bphase := "idle"
				var bprog := 0.0
				if t < d_w:
					bphase = "windup"; bprog = t / d_w
				elif t < d_w + d_s:
					bphase = "strike"; bprog = (t - d_w) / d_s
				elif t < blow_end:
					bphase = "recover"; bprog = (t - d_w - d_s) / d_r
				var bst := {"observed_id": 0, "heading": heading, "phase": bphase, "phase_start_tick": 1, "phase_end_tick": 20}
				for b in all_b:
					if not b.present_combat(bst, bprog, false, {}, dt):
						b.advance(dt)
			else:
				for b in all_b:
					b.advance(dt)
			var tag := "hit-blend %d (k=%d %s %s %dHz @ %.3fs)" % [c, kind, hand, "up" if start_low else "dn", int(hz), t]
			if entering:
				var cerr := _check_sync_clock(f, prev_low, prev_trail, prev_way, dt, tag)
				if cerr != "":
					for b in all_b:
						b.free()
					return cerr
			if leap != null:
				var check_now := t >= hit_at - 3.0 * dt
				leap.sample(f, tag, check_now, refs)
			if t >= hit_at:
				var werr := _check_weapon(f, tag)
				if werr != "":
					for b in all_b:
						b.free()
					return werr
		for b in all_b:
			b.free()
		if leap != null:
			blend_leap_cases += 1
			var lr := leap.check_all()
			worst_blend_leap = maxf(worst_blend_leap, float(lr.worst))
			if lr.failure != "":
				return lr.failure
	print("  hit+V (%d stand + %d blend/move cases, %d weapon-end blend checks, 30..240 Hz): worst stand %.1f mm, worst blend %.1f mm (limit %.1f mm)" % [
		HIT_STAND_CASES, HIT_BLEND_CASES, blend_leap_cases,
		worst_stand_leap * 1000.0, worst_blend_leap * 1000.0, CrouchToggle.LEEWAY * 1000.0
	])
	return ""


## Upright carried walk matches a body that never crouched, and keeps its full upright lag clearance
## unaffected by crouch floor-clamping (while crouched swing still avoids double-lifting).
func _upright_walk_unchanged(rng: RandomNumberGenerator) -> String:
	var weapons := ["", "sword", "great_sword", "halberd", "spear", "hatchet"]
	var rates := CrouchToggle.RATES
	var worst_diff := 0.0
	for c in UPRIGHT_CASES:
		var hz := rates[c % rates.size()]
		var dt := 1.0 / hz
		var look := {"hand": weapons[c % weapons.size()], "body": "" if c % 2 == 0 else "scale_armor"}
		var fresh := _figure(false, look)
		var returned := _figure(false, look)
		# Put `returned` through a full crouch and stand-up cycle while `fresh` stands for the same time.
		returned.crouched = true
		for i in int(ceil(0.55 * hz)):
			fresh.advance(dt)
			returned.advance(dt)
		returned.crouched = false
		for i in int(ceil(0.55 * hz)):
			fresh.advance(dt)
			returned.advance(dt)
		var mode := c % 3
		var speed := rng.randf_range(1.0, Footfall.WALK)
		var turn := rng.randf_range(-2.0, 2.0) if mode == 1 else 0.0
		var stop_at := rng.randf_range(0.65, 0.95) if mode == 2 else INF
		var at := Vector3.ZERO
		var heading := 0.0
		for i in int(ceil(1.25 * hz)):
			var t := (i + 1) * dt
			var walking := t < stop_at
			if walking:
				heading += turn * dt
				at += Vector3(sin(heading), 0.0, cos(heading)) * speed * dt
			for b: Node3D in [fresh, returned]:
				b.off = 0.0
				b.place(at, heading, walking, t)
				b.advance(dt)
			if i % maxi(1, int(round(hz / 12.0))) == 0:
				var sk_a: Skeleton3D = fresh.skeleton()
				var sk_b: Skeleton3D = returned.skeleton()
				for bi in sk_a.get_bone_count():
					var d := sk_a.get_bone_global_pose(bi).origin.distance_to(sk_b.get_bone_global_pose(bi).origin)
					worst_diff = maxf(worst_diff, d)
					if d > 0.0005:
						var bname := sk_a.get_bone_name(bi)
						fresh.free(); returned.free()
						return "upright case %d (%d Hz, mode=%d @ %.3fs): %s differed %.2f mm after crouch cycle" % [
							c, int(hz), mode, t, bname, d * 1000.0
						]
		fresh.free(); returned.free()
	# Verify carried swing lag clearance invariant over generated lag and phase values.
	var f := _figure(false, {"hand": "sword", "body": ""})
	var at := Vector3.ZERO
	for i in 24:
		at.z += Footfall.WALK / 60.0
		f.off = 0.0
		f.place(at, 0.0, true, (i + 1) / 60.0)
		f.advance(1.0 / 60.0)
	var g: RefCounted = f._gait
	var leg: RefCounted = g.legs[0]
	var min_up_ratio := INF
	var max_low_extra := -INF
	for k in 12:
		var lag_len := rng.randf_range(0.05, 0.12)
		var through := rng.randf_range(0.25, 0.65)
		var support := 1.0
		var t := support + through * (2.0 - support)
		var base_goal: Transform3D = leg.ankle_rest
		base_goal.origin.y += rng.randf_range(0.04, 0.07)
		var expected_up := minf(0.03, lag_len * 0.4) * smoothstep(0.0, 0.2, through) * (1.0 - smoothstep(0.75, 1.0, through))
		leg.swinging = true
		leg.planted = false
		leg.bears = -0.1
		leg.lag_turn = 0.0
		leg.anchor = g.last_root * base_goal
		leg.lag = Vector3.ZERO
		g.crouch = 0.0
		var y_up_0: float = g._follow(leg, base_goal, t, support).origin.y
		leg.lag = Vector3(lag_len, 0.0, 0.0)
		var y_up_1: float = g._follow(leg, base_goal, t, support).origin.y
		var got_up := y_up_1 - y_up_0
		min_up_ratio = minf(min_up_ratio, got_up / maxf(expected_up, 1e-6))
		if absf(got_up - expected_up) > 0.002:
			f.free()
			return "upright lag_clear sample %d (lag=%.3f, through=%.2f): got %.1f mm, expected %.1f mm" % [
				k, lag_len, through, got_up * 1000.0, expected_up * 1000.0
			]
		leg.lag = Vector3.ZERO
		g.crouch = 1.0
		var y_lo_0: float = g._follow(leg, base_goal, t, support).origin.y
		leg.lag = Vector3(lag_len, 0.0, 0.0)
		var y_lo_1: float = g._follow(leg, base_goal, t, support).origin.y
		var got_lo := y_lo_1 - y_lo_0
		max_low_extra = maxf(max_low_extra, got_lo)
		if got_lo > 0.002:
			f.free()
			return "crouched lag_clear sample %d double-lifted already-clear foot by %.1f mm" % [k, got_lo * 1000.0]
	f.free()
	print("  upright walk (%d cases + 12 lag samples): max diff after crouch %.4f mm, upright lag ratio %.3f, crouched extra %.2f mm" % [
		UPRIGHT_CASES, worst_diff * 1000.0, min_up_ratio, max_low_extra * 1000.0
	])
	return ""


## Pure property check over generated heft values: heavier weapons lag further behind the body.
func _heft_increases_lag(rng: RandomNumberGenerator) -> String:
	var ch := Crouch.Change.new()
	for dir_down: bool in [true, false]:
		ch.reset(not dir_down)
		var samples: Array = []
		var hefts: Array[float] = [0.0, rng.randf_range(0.2, 0.4), rng.randf_range(0.65, 0.95)]
		for h in hefts:
			var arr: Array[float] = []
			samples.append(arr)
		for i in 30:
			ch.step(dir_down, 1.0 / 60.0)
			for k in hefts.size():
				(samples[k] as Array[float]).append(float(Crouch.sample(ch, hefts[k]).arm))
		var start_v := 0.0 if dir_down else 1.0
		var end_v := 1.0 if dir_down else 0.0
		var t0 := _t50(samples[0] as Array[float], start_v, end_v, 1.0 / 60.0)
		var t1 := _t50(samples[1] as Array[float], start_v, end_v, 1.0 / 60.0)
		var t2 := _t50(samples[2] as Array[float], start_v, end_v, 1.0 / 60.0)
		if not (t0 < t1 and t1 < t2):
			return "dir_down=%s: arm lag did not increase with heft (%.0f, %.0f, %.0f ms)" % [
				dir_down, t0 * 1000.0, t1 * 1000.0, t2 * 1000.0
			]
	return ""
