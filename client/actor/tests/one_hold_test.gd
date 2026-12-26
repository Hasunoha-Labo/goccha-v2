extends SceneTree
## Property-based verification of the unified hand-hold rule (#428 step 1, actor/one-hold):
##   1. Primary fist closes round the grip on every body that holds a thing (hero bare/armoured,
##      townsperson, crypt guardian, all 5 human-shaped folk monsters) and across generated
##      (Hand, Thing, lies) transforms.
##   2. Both fists stay on the shaft whenever the thing takes two hands (stand, walk, run, turn,
##      stop, gear transitions, blows, hurt); the left hand stays free otherwise.
##   3. Every joint stays inside tools/art/joints limits (JointRange) in every phase and
##      transition, with no ready exception, across bare, vest and scale_armor.
##   4. The striking part leads the stroke within #414's 10-degree limit on generated weapons.
##   5. Held weapons stay out of the ground and within present body-clearance limits (PosedBody)
##      across bare, vest and scale_armor.
##   6. Definition-only generated weapons get hold, procedural mesh, strokes and property-derived
##      sounds without silently falling back to bare hands.
## A body that keeps low, and one that gets down and up as it goes, is held to all of it (POSTURES).

const Beat := preload("res://actor/attack_beat.gd")
const CharacterParts := preload("res://actor/character_parts.gd")
const CombatAudio := preload("res://actor/combat_audio.gd")
const CombatGear := preload("res://actor/combat_gear.gd")
const Creature := preload("res://actor/creature_figure.gd")
const EdgeLead := preload("res://actor/tests/edge_lead.gd")
const Figure := preload("res://actor/protagonist_figure.gd")
const FolkSheet := preload("res://explore/tests/folk_sheet.gd")
const HandHold := preload("res://actor/hand_hold.gd")
const Heft := preload("res://actor/weapon_heft.gd")
const ItemDefs := preload("res://actor/item_defs.gd")
const JointRange := preload("res://actor/tests/joint_range.gd")
const MadeWeapons := preload("res://actor/tests/made_weapons.gd")
const Parts := preload("res://actor/weapon_parts.gd")
const PersonLook := preload("res://actor/person_look.gd")
const PosedBody := preload("res://actor/tests/posed_body.gd")
const SkinContract := preload("res://actor/skin_contract.gd")

const DT := 1.0 / 60.0
## Upright, low, and getting down or up in every so many frames, sooner than either is done.
const POSTURES: Array[String] = ["up", "low", "both"]
const BOBS := 13
const LOW_NAME: Dictionary[String, String] = {"up": "", "low": ", low", "both": ", down and up"}
## How fast one goes low, of its walk: CROUCHED_PERMILLE of the rules.
const LOW_PACE := 0.2
const WALK_MPS := 0.6
const RUN_MPS := 2.4
const GRIP_EPS := 0.0005
const SHAFT_OFF := 1.0 / 128.0
const HALF_FIST := CombatGear.HALF_FIST
const GROUND_EPS := 0.001
const ASTRAY := 10.0
const SHOULDER := 12
const ARMS: Array[int] = [SkinContract.REGION_ARM_L, SkinContract.REGION_ARM_R]
const CAPS: Array[int] = [SkinContract.REGION_CAP_L, SkinContract.REGION_CAP_R]
## Present clearance limits from worn_clearance.gd.
const CROSSED := {"arms": 14, "weapon": 11}
const FOLK_KINDS: Array[String] = ["goblin", "goblin_archer", "orc_berserker", "skeleton_knight", "skeleton_knight_captain"]
const ARMOURS: Array[String] = ["", "vest", "scale_armor"]

var _failures: Array[String] = []
var _bodies := PosedBody.new()
var _worst_joints := {}
var _joint_peaks := {}
var _checks := 0
## How far beyond its range the low stand and walk have each joint of a body with nothing in its hands, or in one
## (crouch_test.gd): what is held adds nothing to it. By whether both hands hold something.
var _low_over := {}
## The corners of each mesh looked at.
var _corners := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_check_hand_hold_math()
	_check_crypt_guardian()
	_check_folk_monsters()
	var gen_ids := _install_generated_definitions()
	_low_over = {true: _over_low(""), false: _over_low("sword")}
	_check_shipped_weapons_and_joints()
	_check_generated_weapons(gen_ids)
	_check_townsperson(gen_ids)
	_check_gear_transitions(gen_ids)
	_check_generated_clearance(gen_ids)
	MadeWeapons.restore()

	for bucket: String in _worst_joints:
		var row: Array = _worst_joints[bucket]
		print("joints[%s]: worst excess %.1f deg (%s at %.1f deg; %s)" % [bucket, row[0], row[1], row[2], row[3]])
	for bucket: String in ["2H stand (bare)", "2H stand (scale_armor)", "2H walk/run (bare)", "2H walk/run (scale_armor)"]:
		if _joint_peaks.has(bucket):
			var p: Dictionary = _joint_peaks[bucket]
			print("span[%s]: wrist_bent_r=%s wrist_aside_r=%s wrist_aside_l=%s elbow_r=%s back_round=%s" % [
				bucket,
				_fmt_span(p.get("wrist, bent r")), _fmt_span(p.get("wrist, aside r")),
				_fmt_span(p.get("wrist, aside l")), _fmt_span(p.get("elbow r")), _fmt_span(p.get("back, round ")),
			])
	for both: bool in _low_over:
		print("beyond range in the low posture itself, %s: %s" % ["empty hands" if both else "one hand", _low_over[both]])
	print("one_hold checks sampled: %d" % _checks)
	if not _failures.is_empty():
		var shown := _failures.slice(0, mini(_failures.size(), 25))
		push_error("%d one_hold failures:\n%s" % [_failures.size(), "\n".join(shown)])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _fail(msg: String) -> void:
	_failures.append(msg)


## 1. Mathematical invariants of HandHold.place() over generated hands, things and rotations.
func _check_hand_hold_math() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 42801
	for i in 200:
		var hand := HandHold.Hand.new()
		hand.palm = Vector3(rng.randf_range(-0.2, 0.2), rng.randf_range(-0.2, 0.2), rng.randf_range(-0.2, 0.2))
		hand.along = _rand_dir(rng)
		hand.ahead = _rand_perp(rng, hand.along)

		var thing := HandHold.Thing.new()
		thing.grip = Vector3(rng.randf_range(-0.1, 0.1), rng.randf_range(0.03, 0.4), rng.randf_range(-0.1, 0.1))
		thing.along = _rand_dir(rng)
		thing.ahead = _rand_perp(rng, thing.along)
		if i % 2 == 0:
			thing.has_other = true
			thing.other_grip = thing.grip - thing.along * rng.randf_range(0.07, 0.25)

		var axis := _rand_dir(rng)
		var lies := Quaternion(axis, rng.randf_range(-PI, PI))
		var placed := HandHold.place(hand, thing, lies)
		var palm_at := placed * thing.grip
		if palm_at.distance_to(hand.palm) > 1e-5:
			_fail("HandHold.place(%d): grip lands %.6f m off palm" % [i, palm_at.distance_to(hand.palm)])
		var want_basis := hand.frame() * Basis(lies)
		var got_along := (placed.basis * thing.along).normalized()
		if got_along.angle_to(want_basis.y) > 1e-4:
			_fail("HandHold.place(%d): along off by %.4f rad" % [i, got_along.angle_to(want_basis.y)])
		var got_ahead := (placed.basis * thing.ahead.slide(thing.along)).normalized()
		if got_ahead.angle_to(want_basis.x) > 1e-4:
			_fail("HandHold.place(%d): ahead off by %.4f rad" % [i, got_ahead.angle_to(want_basis.x)])
		var via_at := HandHold.place_at(HandHold.grip_frame(hand, lies), thing)
		if not placed.is_equal_approx(via_at):
			_fail("HandHold.place(%d): place != place_at(grip_frame)" % i)
		_checks += 1


static func _rand_dir(rng: RandomNumberGenerator) -> Vector3:
	while true:
		var v := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0))
		if v.length_squared() > 0.01:
			return v.normalized()
	return Vector3.UP


static func _rand_perp(rng: RandomNumberGenerator, v: Vector3) -> Vector3:
	while true:
		var u := _rand_dir(rng).slide(v)
		if u.length_squared() > 0.01:
			return u.normalized()
	return Vector3.RIGHT


## 2. Crypt guardian holds tomb_great_sword by HandHold.place across all phases.
func _check_crypt_guardian() -> void:
	var g: Node3D = Creature.new("crypt_guardian", 0)
	root.add_child(g)
	var held: Node3D = g._gear._hand
	if held == null:
		_fail("crypt_guardian has no held weapon")
		g.free()
		return
	var hand := HandHold.hand_from_socket(g.meta.socket("weapon"), g.meta)
	var thing := Parts.thing("tomb_great_sword")
	var expected := HandHold.place(hand, thing)
	if not held.transform.is_equal_approx(expected):
		_fail("crypt_guardian held transform differs from HandHold.place")
	for phase: String in ["idle", "move", "windup", "strike", "recover", "hurt"]:
		for step in 5:
			var prog := float(step) / 4.0
			g.present(Vector3.ZERO, {"phase": phase, "heading": 0.0, "phase_start_tick": step}, prog, prog, 0.2 + step * 0.15)
			g.skeleton.force_update_all_bone_transforms()
			var bone: int = g.skeleton.find_bone(g.meta.socket("weapon").bone)
			var bone_xf: Transform3D = g.skeleton.global_transform * g.skeleton.get_bone_global_pose(bone)
			var palm_world := bone_xf * hand.palm
			var grip_world := bone_xf * held.transform * thing.grip
			if palm_world.distance_to(grip_world) > GRIP_EPS:
				_fail("crypt_guardian %s %.2f: grip %.4f m off palm" % [phase, prog, palm_world.distance_to(grip_world)])
			_checks += 1
	g.free()


## 3. All five human-shaped folk monsters hold their gear by HandHold.place across every pose.
func _check_folk_monsters() -> void:
	var clips := FolkSheet.Clips.new()
	root.add_child(clips)
	for kind in FOLK_KINDS:
		var body := FolkSheet.Body.new(kind, clips)
		root.add_child(body)
		var hands: Dictionary = body.told.get("hands", {})
		if hands.is_empty():
			_fail("folk %s declares no hands" % kind)
		var joints := JointRange.new(body.skeleton)
		for pose_name: String in body.told.poses:
			body.pose(clips, pose_name)
			_check_joints(joints, "folk", "%s %s" % [kind, pose_name])
		var hand_items := 0
		for i in body.told.gear.size():
			var row: Dictionary = body.told.gear[i]
			var bone_name := str(row.bone)
			var model_name := str(row.model)
			if not hands.has(bone_name) or not Parts.has(model_name):
				continue
			hand_items += 1
			var hand := HandHold.hand_from_dict(hands[bone_name])
			var thing := Parts.thing(model_name)
			var piece: MeshInstance3D = body.worn[i]
			var expected := HandHold.place(hand, thing)
			if not piece.transform.is_equal_approx(expected):
				_fail("folk %s (%s on %s): transform differs from HandHold.place" % [kind, model_name, bone_name])
			var palm_dist := (piece.transform * thing.grip).distance_to(hand.palm)
			if palm_dist > GRIP_EPS:
				_fail("folk %s (%s): grip %.4f m off palm" % [kind, model_name, palm_dist])
			var got_ahead := (piece.transform.basis * thing.ahead.slide(thing.along)).normalized()
			var want_ahead := hand.ahead.slide(hand.along).normalized()
			if rad_to_deg(got_ahead.angle_to(want_ahead)) > 0.1:
				_fail("folk %s (%s): striking side off by %.1f deg" % [kind, model_name, rad_to_deg(got_ahead.angle_to(want_ahead))])
			# Verify across all authored poses (ready, runs, strikes).
			for pose_name: String in body.told.poses:
				body.pose(clips, pose_name)
				var b_idx := body.skeleton.find_bone(bone_name)
				var b_xf := body.skeleton.global_transform * body.skeleton.get_bone_global_pose(b_idx)
				var world_palm := b_xf * hand.palm
				var world_grip := b_xf * piece.transform * thing.grip
				if world_palm.distance_to(world_grip) > GRIP_EPS:
					_fail("folk %s %s (%s): grip %.4f m off palm" % [kind, pose_name, model_name, world_palm.distance_to(world_grip)])
				if pose_name in ["ready", "runs"] and (body.only[i].is_empty() or pose_name in body.only[i]):
					var low := _lowest(piece.mesh, b_xf * piece.transform)
					if low < -GROUND_EPS:
						_fail("folk %s %s (%s): gear %.3f m in ground" % [kind, pose_name, model_name, -low])
				_checks += 1
		if hand_items == 0:
			_fail("folk %s checked zero hand-held items" % kind)
		body.free()
	clips.free()


func _over_low(key: String) -> Dictionary:
	var out := {}
	for posture: String in ["low", "both"]:
		var figure := _hero(key, "", posture)
		var joints := JointRange.new(figure.skeleton())
		var look := func(_at := "") -> void:
			for row in joints.measure():
				out[row[0]] = maxf(out.get(row[0], 0.0), row[2])
		look.call()
		_walk_turn_stop(figure, look, posture)
		figure.free()
	return out


## Adds 8 generated definition-only weapons (varied length, head, grip, weight, 1H/2H) to the
## definitions of the world. With `heavier` also the same shapes once more, each twice as heavy and with
## that after its id.
func _install_generated_definitions(heavier := "") -> Array[String]:
	var specs := [
		# [id, grams, w_u, h_u, t_u, form_w_mm, form_t_mm, reach_u, radius_u, strikes_u]
		["gen_short_blade", 450, 100, 348, 32, 65, 2, 1440, 140, 185],
		["gen_mid_blade", 1000, 160, 550, 40, 140, 2, 1580, 225, 320],
		["gen_long_pike", 1300, 104, 960, 40, 40, 2, 2320, 530, 680],
		["gen_light_club", 900, 104, 470, 104, 42, 18, 1500, 275, 305],
		["gen_heavy_blade", 2400, 200, 860, 44, 180, 2, 2040, 345, 445],
		["gen_long_axe", 2200, 220, 990, 36, 105, 3, 2300, 520, 550],
		["gen_heavy_hammer", 1800, 210, 750, 80, 55, 40, 1800, 420, 430],
		["gen_extra_long", 2600, 190, 1060, 40, 165, 2, 2380, 465, 570],
	]
	var rows := []
	for weight: int in [1, 2] if heavier != "" else [1]:
		for s: Array in specs:
			rows.append([s[0] + (heavier if weight == 2 else ""), s[1] * weight, [s[2], s[3], s[4]],
					[mini(s[2], 48), int(s[3] * 0.52), mini(s[4], 48)], [s[5], s[6]], s[7], s[8], s[9]])
	var failure := MadeWeapons.add(rows)
	if failure != "":
		_fail(failure)
	var ids: Array[String] = []
	ids.assign(rows.map(func(row: Array) -> String: return row[0]))
	return ids


## 4. All 9 shipped weapons across bare, vest and scale_armor: stand, walk, run, turn, stop.
func _check_shipped_weapons_and_joints() -> void:
	var shipped := CombatGear.weapon_keys().filter(func(k: String) -> bool: return not k.begins_with("gen_"))
	for i in ARMOURS.size() * shipped.size() * POSTURES.size():
		var posture := POSTURES[i % POSTURES.size()]
		var key: String = shipped[i / POSTURES.size() % shipped.size()]
		var body := ARMOURS[i / POSTURES.size() / shipped.size()]
		var figure := _hero(key, body, posture)
		var both: bool = figure._gear.is_in_both_hands()
		var bucket_stand: String = ("%s stand (%s)" % ["2H" if both else "1H", "bare" if body == "" else body]) + LOW_NAME[posture]
		var bucket_move: String = ("%s walk/run (%s)" % ["2H" if both else "1H", "bare" if body == "" else body]) + LOW_NAME[posture]
		var joints := JointRange.new(figure.skeleton())
		_check_pose_invariants(figure, joints, bucket_stand, "%s %s stand %s" % [key, posture, body], true)
		_check_on_the_way(figure, joints, bucket_move, "%s %s %s" % [key, posture, body], posture)
		figure.free()


## 5. All 8 generated definition-only weapons: hold, mesh, strokes, edge-lead, joints, audio, no bare fallback.
func _check_generated_weapons(gen_ids: Array[String]) -> void:
	var saw_one := false
	var saw_two := false
	for key in gen_ids:
		var sw := CombatAudio.swing(key)
		var ht := CombatAudio.hit(key)
		if not CombatAudio.CUES.has(sw) or not CombatAudio.CUES.has(ht):
			_fail("generated %s produced unknown audio cues %s / %s" % [key, sw, ht])
		if CombatGear.clip_of(key) == CombatGear.UNARMED_CLIP:
			_fail("generated %s fell back to unarmed clip" % key)
		for i in 2 * POSTURES.size():
			var body: String = ["", "scale_armor"][i / POSTURES.size()]
			var posture := POSTURES[i % POSTURES.size()]
			var figure := _hero(key, body, posture)
			if figure.weapon() == null:
				_fail("generated %s fell back to bare hands (weapon null)" % key)
				figure.free()
				continue
			var both: bool = figure._gear.is_in_both_hands()
			saw_one = saw_one or not both
			saw_two = saw_two or both
			var joints := JointRange.new(figure.skeleton())
			_check_pose_invariants(figure, joints, "gen stand" + LOW_NAME[posture], "%s %s stand %s" % [key, posture, body], true)
			_check_on_the_way(figure, joints, "gen move" + LOW_NAME[posture], "%s %s %s" % [key, posture, body], posture)
			figure.teleport(Vector3.ZERO, 0.0)
			for _i in 40:
				figure.advance(DT)
			_check_blows_and_edge_lead(figure, joints, key, body)
			figure.free()
	if not saw_one or not saw_two:
		_fail("generated set did not cover both 1H (%s) and 2H (%s)" % [saw_one, saw_two])


## 6. Townsperson rig holds shipped and generated 1H/2H weapons by the same rule.
func _check_townsperson(gen_ids: Array[String]) -> void:
	var keys: Array[String] = ["sword", "great_sword", gen_ids[0], gen_ids[4]]
	for key in keys:
		var posture := POSTURES[keys.find(key) % POSTURES.size()]
		var figure: Node3D = Figure.new(5)
		figure.auto_advance = false
		root.add_child(figure)
		figure.crouched = posture == "low"
		var look: Dictionary = PersonLook.of(5, "")
		figure.body().show_character(CharacterParts.look_key(look.parts, look.colours))
		figure.teleport(Vector3.ZERO, 0.0)
		figure.wear({"hand": key, "body": ""})
		for _i in 35:
			figure.advance(DT)
		var joints := JointRange.new(figure.skeleton())
		_check_pose_invariants(figure, joints, "townsperson", "townsperson %s" % key, true)
		_check_on_the_way(figure, joints, "townsperson", "townsperson %s %s" % [key, posture], posture)
		figure.free()


## 7. Transitions between empty, 1H, 2H and back stay valid on every frame.
func _check_gear_transitions(gen_ids: Array[String]) -> void:
	var sequence: Array[String] = ["", "sword", "great_sword", gen_ids[4], gen_ids[1], "battle_axe", ""]
	for i in 2 * POSTURES.size():
		var body: String = ["", "scale_armor"][i % 2]
		var posture := POSTURES[i / 2]
		var figure := _hero("", body, posture)
		var joints := JointRange.new(figure.skeleton())
		for step in sequence.size():
			var next_key := sequence[step]
			figure.wear({"hand": next_key, "body": body})
			for frame in 20:
				if posture == "both" and frame == BOBS:
					figure.crouched = not figure.crouched
				figure.advance(DT)
				if next_key != "":
					_check_pose_invariants(figure, joints, "transitions", "swap->%s f%d %s %s" % [next_key, frame, posture, body], false, frame >= 15)
				else:
					_check_joints(joints, "transitions", "swap->bare f%d %s %s" % [frame, posture, body], _low_over[false] if figure._shown_low > 0.0 else {})
		figure.free()


## 8. Body clearance (PosedBody) on generated 1H and 2H weapons across bare, vest and scale_armor.
func _check_generated_clearance(gen_ids: Array[String]) -> void:
	# Representative 1H (short blade, long pike, club) and 2H (heavy blade, long axe, heavy hammer).
	var sample_ids: Array[String] = [gen_ids[0], gen_ids[2], gen_ids[3], gen_ids[4], gen_ids[5], gen_ids[6]]
	for n in sample_ids.size() * 2:
		var key := sample_ids[n / 2]
		var posture := POSTURES[n % 2]
		var bare_samples := _clearance_samples(key, "", posture)
		var both: bool = bare_samples[0].both
		for body: String in ["vest", "scale_armor"]:
			var worn_samples := _clearance_samples(key, body, posture)
			for i in bare_samples.size():
				var b: Dictionary = bare_samples[i]
				var w: Dictionary = worn_samples[i]
				for kind: String in ["arms", "weapon"]:
					var over: int = w[kind] - b[kind]
					var limit: int = CROSSED[kind] if both else 0
					if over > limit:
						_fail("clearance %s (%s) at %s: %d %s overlaps vs bare %d (over %d > %d)" % [
								key, body, posture + " " + w.label, w[kind], kind, b[kind], over, limit])
				_checks += 1


func _clearance_samples(key: String, body: String, posture: String) -> Array[Dictionary]:
	var figure := _hero(key, body, posture)
	var out: Array[Dictionary] = []
	out.append(_count_clearance(figure, "stand"))
	var pos := Vector3.ZERO
	for pace: Array in [["walk", WALK_MPS, 45], ["run", RUN_MPS, 35]]:
		for _i in int(pace[2]):
			pos += Vector3(0, 0, 1) * float(pace[1]) * _paces(figure) * DT
			figure.place(pos, 0.0)
			figure.advance(DT)
		out.append(_count_clearance(figure, pace[0]))
	for _i in 25:
		figure.advance(DT)
	var moves: Array = Beat.moves(figure._gear.parts, figure._gear.is_in_both_hands())
	for phase: String in ["windup", "strike", "recover"]:
		for at: float in [0.0, 0.5, 1.0]:
			figure.present_combat({"observed_id": 0, "heading": 0.0, "phase": phase, "phase_start_tick": 200}, at, phase == "windup" and at == 0.0)
			out.append(_count_clearance(figure, "%s %s %.1f" % [moves[0], phase, at]))
	figure.free()
	return out


func _count_clearance(figure: Node3D, label: String) -> Dictionary:
	var arms := {SkinContract.REGION_ARM_L: [], SkinContract.REGION_ARM_R: []}
	var right := {}
	var trunk := {}
	var around := {}
	var gripping: Array[int] = []
	if figure.weapon() != null:
		gripping.append(SkinContract.REGION_ARM_R)
	if figure._gear.is_in_both_hands():
		gripping.append(SkinContract.REGION_ARM_L)
	for cell: Array in _bodies.cells(figure):
		var region: int = cell[0]
		var at: Vector3 = cell[2]
		if region in ARMS:
			if cell[1] < SHOULDER - 2:
				arms[region].append(at)
				if region == SkinContract.REGION_ARM_R:
					PosedBody.bucket(right, at)
		elif region not in CAPS:
			PosedBody.bucket(trunk, at)
		if not region in gripping:
			PosedBody.bucket(around, at)
	var arm_hits := 0
	for region in ARMS:
		for at: Vector3 in arms[region]:
			arm_hits += PosedBody.near(trunk, at)
			if region == SkinContract.REGION_ARM_L:
				arm_hits += PosedBody.near(right, at)
	var weapon_hits := 0
	for point: Vector3 in _bodies.weapon(figure):
		if PosedBody.near(around, point) > 0:
			weapon_hits += 1
	return {"label": label, "arms": arm_hits, "weapon": weapon_hits, "both": gripping.size() == 2}


static func _paces(figure: Node3D) -> float:
	return LOW_PACE if figure.crouched else 1.0


func _hero(key: String, body: String, posture := "up") -> Node3D:
	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	figure.crouched = posture == "low"
	figure.teleport(Vector3.ZERO, 0.0)
	figure.wear({"hand": key, "body": body})
	for _i in 35:
		figure.advance(DT)
	return figure


## Walks, runs, turns and stops, and has `look` see to every fifth frame.
func _walk_turn_stop(figure: Node3D, look: Callable, posture: String) -> void:
	var pos := Vector3.ZERO
	for pace: Array in [["walk", WALK_MPS], ["run", RUN_MPS]]:
		for i in 75:
			var walks := i < 50
			var heading := deg_to_rad(120.0) if i >= 25 else 0.0
			if posture == "both" and i % BOBS == BOBS - 1:
				figure.crouched = not figure.crouched
			if walks:
				pos += Vector3(sin(heading), 0.0, cos(heading)) * float(pace[1]) * _paces(figure) * DT
			figure.place(pos, heading, walks)
			figure.advance(DT)
			if i % 5 == 0:
				look.call("%s f%d" % [pace[0], i])


func _check_on_the_way(figure: Node3D, joints: JointRange, bucket: String, tag: String, posture := "up") -> void:
	_walk_turn_stop(figure, func(at: String) -> void: _check_pose_invariants(figure, joints, bucket, "%s %s" % [tag, at], false), posture)


func _check_blows_and_edge_lead(figure: Node3D, joints: JointRange, key: String, body: String) -> void:
	var both: bool = figure._gear.is_in_both_hands()
	var heft_val: float = figure._gear.heft().heft()
	var among: Array = Beat.moves(figure._gear.parts, both)
	const STEPS := 16
	for turn in among.size():
		var course: Array[Transform3D] = []
		var times := PackedFloat64Array()
		var lands := 0
		for phase_i in 3:
			var phase: String = ["windup", "strike", "recover"][phase_i]
			var begins := 1.0 - Beat.strike_of(heft_val)
			for step in STEPS + 1:
				var on := float(step) / STEPS
				var at := on if phase != "windup" else (begins * on * 2.0 if on <= 0.5 else lerpf(begins, 1.0, on * 2.0 - 1.0))
				figure.present_combat({"phase": phase, "heading": 0.0, "phase_start_tick": turn * 100 + phase_i}, at, false)
				if figure.observe().clip == CombatGear.UNARMED_CLIP:
					_fail("generated %s fell back to unarmed clip at %s %.2f" % [key, phase, at])
				_check_pose_invariants(figure, joints, "blows", "%s %s %s %.2f %s" % [key, figure._last_move, phase, at, body], false)
				if phase == "strike" or (phase == "windup" and at > begins):
					if step == 0 and phase == "strike":
						lands = course.size() - 1
					else:
						course.append(figure.weapon().global_transform)
						times.append(at * 20.0 if phase == "windup" else 20.0 + at * 6.0)
			if phase == "strike" and course.size() >= 3:
				var astray := EdgeLead.measure(course, times, figure._gear.parts, Beat.is_straight(figure._last_move, both), lands)
				if astray.is_empty():
					_fail("generated %s %s has no leading striking part" % [key, figure._last_move])
				elif astray.worst > ASTRAY:
					_fail("generated %s %s (%s): edge astray %.1f deg (> %.1f)" % [key, figure._last_move, body, astray.worst, ASTRAY])
	# Mid-blow hurt transition keeps weapon in hand(s) and out of the ground.
	figure.present_combat({"phase": "windup", "heading": 0.0, "phase_start_tick": 900}, 0.8, false)
	figure.present_combat({"phase": "hurt", "heading": 0.0, "phase_start_tick": 901}, 0.2, false)
	_check_pose_invariants(figure, joints, "hurt", "%s hurt %s" % [key, body], false)


func _check_pose_invariants(figure: Node3D, joints: JointRange, bucket: String, when: String, check_free_left: bool, check_both_haft := true) -> void:
	var weapon: MeshInstance3D = figure.weapon()
	if weapon == null:
		_fail("null weapon at %s" % when)
		return
	var sk: Skeleton3D = figure.skeleton()
	var hand_r := sk.global_transform * sk.get_bone_global_pose(sk.find_bone("hand_r"))
	var palm_r: Vector3 = hand_r * figure._gear.hand().palm
	var grip_at: Vector3 = weapon.global_transform * figure._gear.grip()
	if palm_r.distance_to(grip_at) > GRIP_EPS:
		_fail("primary fist %.4f m off grip at %s" % [palm_r.distance_to(grip_at), when])

	var both: bool = figure._gear.is_in_both_hands()
	var fist_l := sk.global_transform * sk.get_bone_global_pose(sk.find_bone("hand_l")).origin
	var local_l := weapon.global_transform.affine_inverse() * fist_l
	var box := weapon.mesh.get_aabb()
	var off_l := Vector3(local_l.x, maxf(0.0, box.position.y + HALF_FIST - local_l.y), local_l.z).length()
	if both and check_both_haft and off_l > SHAFT_OFF:
		_fail("left fist %.4f m off shaft at %s" % [off_l, when])
	if not both and check_free_left and off_l <= SHAFT_OFF:
		_fail("1H weapon has left fist stuck on shaft at %s" % when)

	var low := _lowest(weapon.mesh, weapon.global_transform)
	if low < -GROUND_EPS:
		_fail("weapon %.4f m into ground at %s" % [-low, when])

	_check_joints(joints, bucket, when, _low_over[both and check_both_haft] if figure._shown_low > 0.0 else {})
	_checks += 1


## The lowest point of `mesh` itself at `place`: a corner of its box may be where there is nothing of it.
func _lowest(mesh: Mesh, place: Transform3D) -> float:
	if not _corners.has(mesh):
		var seen := {}
		for surface in mesh.get_surface_count():
			for at: Vector3 in mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]:
				seen[at] = true
		_corners[mesh] = PackedVector3Array(seen.keys())
	var low := INF
	for at: Vector3 in place * _corners[mesh]:
		low = minf(low, at.y)
	return low


func _fmt_span(pair: Variant) -> String:
	if pair == null:
		return "n/a"
	return "[%.1f,%.1f]" % [pair[0], pair[1]]


## `has` is how far beyond its range the posture itself has a joint.
func _check_joints(joints: JointRange, bucket: String, when: String, has := {}) -> void:
	var peaks: Dictionary = _joint_peaks.get_or_add(bucket, {})
	for row in joints.measure():
		var name: String = row[0]
		var angle: float = row[1]
		var over: float = maxf(row[2] - has.get(name, 0.0), 0.0)
		if not peaks.has(name):
			peaks[name] = [angle, angle]
		else:
			peaks[name][0] = minf(float(peaks[name][0]), angle)
			peaks[name][1] = maxf(float(peaks[name][1]), angle)
		if not name.begins_with("ankle") and (not _worst_joints.has(bucket) or over > _worst_joints[bucket][0]):
			_worst_joints[bucket] = [over, name, angle, when]
		# The legs are the gait's and the blow's (gait_test.gd, attack_beat_test.gd), not the hold's.
		if over > 0.0 and not name.begins_with("ankle"):
			_fail("joint %s at %.1f deg (%.1f beyond range) at %s" % [name, angle, over + JointRange.TOLERANCE, when])
