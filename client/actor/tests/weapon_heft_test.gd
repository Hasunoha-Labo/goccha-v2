extends SceneTree
## Weapon heft comes from what the rules of the world tell of its definition (never a second calculation
## here or from model triangles), combat audio follows from striking parts and heft, and a weapon that
## exists only as a definition gets hold, mesh, strokes and sounds.

const Beat := preload("res://actor/attack_beat.gd")
const CombatAudio := preload("res://actor/combat_audio.gd")
const CombatGear := preload("res://actor/combat_gear.gd")
const Figure := preload("res://actor/protagonist_figure.gd")
const Heft := preload("res://actor/weapon_heft.gd")
const ItemDefs := preload("res://actor/item_defs.gd")
const ItemLook := preload("res://explore/item_look.gd")
const MadeWeapons := preload("res://actor/tests/made_weapons.gd")
const Parts := preload("res://actor/weapon_parts.gd")
const WorldPort := preload("res://explore/world_port.gd")
const UNITS := 1024.0
const EPS := 0.0001

var _failures: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_matches_single_item_definition()
	_generated_heft_properties()
	_what_takes_both_hands_is_held_and_sounds_so()
	_breadth_of_one_sided_heads()
	_audio_from_parts_and_weight()
	_definition_only_weapons_work_end_to_end()
	_what_cannot_be_known_is_told()
	if not _failures.is_empty():
		push_error("\n".join(_failures))
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _matches_single_item_definition() -> void:
	var path := ProjectSettings.globalize_path("res://").path_join("../content/items/items.json")
	var told := {}
	for item: Dictionary in JSON.parse_string(FileAccess.get_file_as_string(path)).records:
		told[item.id] = item
	var mat_path := ProjectSettings.globalize_path("res://").path_join("../content/materials/materials.json")
	var mats := {}
	for row: Dictionary in JSON.parse_string(FileAccess.get_file_as_string(mat_path)).records:
		mats[row.id] = row.multipliers_permille.weight

	for key: String in CombatGear.weapon_keys():
		var mesh := ItemLook.mesh(key, "")
		var own: Heft = Heft.of_item(key, "", false, mesh, Parts.grip(key))
		var expected_r: float = told[key].kind.weapon.swing_radius_units / UNITS
		print("%s: load %.2f, radius %.3f, balance %.3f, heft %.2f, top-heavy %s, swing %s, hit %s" % [
				key, own.swing_load, own.radius, own.balance, own.heft(), own.is_top_heavy(),
				CombatAudio.swing(key), CombatAudio.hit(key)])
		if absf(own.radius - expected_r) > EPS:
			_failures.append("%s: radius is %.4f, definition has %.4f" % [key, own.radius, expected_r])
		if own.heft() <= 0.0 or own.heft() >= 1.0:
			_failures.append("%s: heft out of range (%.4f)" % [key, own.heft()])

		# Of another material it is as much harder to swing as it is heavier, in whole grams.
		var grams := int(told[key].base_weight_grams)
		for mat_id: String in mats:
			var by_mat: Heft = Heft.of_item(key, mat_id, false, mesh, Parts.grip(key))
			var heavier := float(grams * int(mats[mat_id]) / 1000) / grams
			if absf(by_mat.swing_load / own.swing_load - heavier) > EPS:
				_failures.append("%s (%s): %.4f times the load at %.4f times the weight" % [
						key, mat_id, by_mat.swing_load / own.swing_load, heavier])

		# Broken stump swings less than whole.
		var broken_mesh := ItemLook.mesh(key, "", true)
		var broken: Heft = Heft.of_item(key, "", true, broken_mesh, Parts.grip(key))
		if broken.swing_load >= own.swing_load or broken.radius >= own.radius:
			_failures.append("%s: broken (load=%.3f radius=%.3f) should be easier to swing than whole (load=%.3f radius=%.3f)" % [
					key, broken.swing_load, broken.radius, own.swing_load, own.radius])


func _generated_heft_properties() -> void:
	for above: float in [0.2, 0.5, 0.9, 1.3]:
		var last := 0.0
		for swing_load: float in [0.02, 0.3, 1.0, 2.5, 6.0]:
			for r_frac: float in [0.25, 0.45, 0.65, 0.85]:
				var own: Heft = Heft.of_properties(swing_load, above * r_frac, above, 0.15, 0.1)
				if own.is_top_heavy() != (r_frac > Heft.UNIFORM_RATIO):
					_failures.append("top-heavy mismatch at r/above=%.2f: got %s" % [r_frac, own.is_top_heavy()])
				if own.balance <= 0.0 or own.balance > above:
					_failures.append("the middle of the weight is %.3f m up what is %.2f m long" % [own.balance, above])
			var heft: float = Heft.of_properties(swing_load, above * 0.5, above, 0.15, 0.1).heft()
			if heft <= last or heft >= 1.0:
				_failures.append("a load of %.2f has a heft of %.3f after %.3f" % [swing_load, heft, last])
			last = heft


## Every model has a second grip just where the rules say that the weapon takes both hands, and a swing
## sounds heavy from the least load on that does.
func _what_takes_both_hands_is_held_and_sounds_so() -> void:
	var held := {true: 0, false: 0}
	for key: String in CombatGear.weapon_keys():
		var both := ItemDefs.takes_both_hands(key)
		held[both] += 1
		if Parts.thing(key).has_other != both:
			_failures.append("%s: its model has a second grip: %s, the rules say %s" % [key, not both, both])
		if both and Heft.of_key(key).heft() < CombatAudio.HEAVY_HEFT:
			_failures.append("%s takes both hands and does not sound heavy" % key)
	if 0 in held.values():
		_failures.append("not both ways to hold a weapon were looked at: %s" % [held])
	for swing_load: float in [0.01, 0.5, 0.99, 1.0, 1.01, 4.0]:
		var own: Heft = Heft.of_properties(swing_load, 0.3, 0.5, 0.12, 0.1)
		if (own.heft() >= CombatAudio.HEAVY_HEFT) != (swing_load >= 1.0):
			_failures.append("a load of %.2f has a heft of %.4f" % [swing_load, own.heft()])


## A head may stand out to one side of its haft: what is kept clear of the ground reaches as far as it does.
func _breadth_of_one_sided_heads() -> void:
	for aside: float in [-0.12, -0.04, 0.0, 0.06, 0.15]:
		var head := BoxMesh.new()
		head.size = Vector3(0.1, 0.12, 0.02)
		var arrays := head.surface_get_arrays(0)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var furthest := 0.0
		for i in points.size():
			points[i] += Vector3(aside, 0.7, 0.0)
			furthest = maxf(furthest, absf(points[i].x))
		arrays[Mesh.ARRAY_VERTEX] = points
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var own: Heft = Heft.of_item("sword", "", false, mesh, Vector3(0.0, 0.2, 0.0))
		if absf(own.breadth - 2.0 * furthest) > EPS:
			_failures.append("a head %.2f m aside reaches %.3f m from its haft, told as %.3f" % [aside, furthest, own.breadth * 0.5])


func _audio_from_parts_and_weight() -> void:
	var point_part: Array[Parts.Part] = [Parts.made("point", Vector3(0.0, 0.5, 0.0), Vector3(0.0, 0.5, 0.0), Vector3.UP)]
	var edge_part: Array[Parts.Part] = [Parts.made("edge", Vector3(0.05, 0.3, 0.0), Vector3(0.05, 0.5, 0.0), Vector3.RIGHT)]
	var face_part: Array[Parts.Part] = [Parts.made("face", Vector3(0.0, 0.3, 0.0), Vector3(0.0, 0.4, 0.0), Vector3.ZERO)]

	for heft_val: float in [0.05, 0.49, 0.5, 0.9]:
		if CombatAudio.swing_for(point_part, heft_val) != "thrust":
			_failures.append("ahead point at heft %.2f did not sound thrust" % heft_val)
		if CombatAudio.hit_for(point_part) != "hit_pierce":
			_failures.append("ahead point did not hit_pierce")
		var want_edge := "swing_heavy" if heft_val >= CombatAudio.HEAVY_HEFT else "slash"
		if CombatAudio.swing_for(edge_part, heft_val) != want_edge:
			_failures.append("edge at heft %.2f sounded %s, want %s" % [heft_val, CombatAudio.swing_for(edge_part, heft_val), want_edge])
		var want_face := "swing_heavy" if heft_val >= CombatAudio.HEAVY_HEFT else "swing_light"
		if CombatAudio.swing_for(face_part, heft_val) != want_face:
			_failures.append("face at heft %.2f sounded %s, want %s" % [heft_val, CombatAudio.swing_for(face_part, heft_val), want_face])
		if CombatAudio.hit_for(edge_part) != "hit" or CombatAudio.hit_for(face_part) != "hit":
			_failures.append("non-point hit did not sound hit")

	if CombatAudio.swing("") != "swing_light" or CombatAudio.hit("") != "hit":
		_failures.append("empty hand sounds wrong: %s / %s" % [CombatAudio.swing(""), CombatAudio.hit("")])
	if CombatAudio.swing("", true) != "swing_heavy":
		_failures.append("heavy body swing flag did not produce swing_heavy")


func _definition_only_weapons_work_end_to_end() -> void:
	var failure := MadeWeapons.add([
		["made_up_falchion", 1100, [120, 500, 32], [48, 260, 32], [120, 2], 1520, 220, 300],
		["made_up_estoc", 1200, [80, 720, 32], [32, 360, 32], [35, 2], 1900, 340, 500],
		["made_up_cudgel", 1000, [64, 460, 64], [32, 240, 32], [45, 25], 1480, 320, 340],
		["made_up_glaive", 2300, [160, 940, 36], [32, 480, 32], [110, 3], 2250, 500, 540],
		["made_up_maul", 2600, [220, 780, 96], [32, 400, 32], [65, 45], 1860, 440, 430],
	])
	if failure != "":
		_failures.append(failure)

	var expected := {
		"made_up_falchion": {"both": false, "clip": "Attack_Slash", "swing": "slash", "hit": "hit", "first": "right"},
		"made_up_estoc": {"both": false, "clip": "Attack_Thrust", "swing": "thrust", "hit": "hit_pierce", "first": "thrust"},
		"made_up_cudgel": {"both": false, "clip": "Attack_Slash", "swing": "swing_light", "hit": "hit", "first": "right"},
		"made_up_glaive": {"both": true, "clip": "Attack_Heavy", "swing": "swing_heavy", "hit": "hit", "first": "down"},
		"made_up_maul": {"both": true, "clip": "Attack_Heavy", "swing": "swing_heavy", "hit": "hit", "first": "down"},
	}
	# Of a heavier material the same one sounds heavy, without renaming anything.
	if CombatAudio.swing("made_up_cudgel", false, "gold") != "swing_heavy":
		_failures.append("a cudgel of gold sounds %s" % CombatAudio.swing("made_up_cudgel", false, "gold"))
	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	figure.teleport(Vector3.ZERO, 0.0)
	for id: String in expected:
		var want: Dictionary = expected[id]
		if ItemLook.has_model(id):
			_failures.append("%s unexpectedly has a baked model" % id)
		figure.wear({"hand": id, "body": ""})
		for _t in 10:
			figure.advance(1.0 / 60.0)
		if figure.weapon() == null:
			_failures.append("definition-only %s fell back to bare hands (weapon is null; has_weapon=%s parts=%s size=%s root=%s)" % [
				id, ItemDefs.has_weapon(id), Parts.has(id), ItemDefs.size_m(id), WorldPort.content_root])
			continue
		if figure._gear.is_in_both_hands() != want.both:
			_failures.append("%s: two-handed %s != %s" % [id, figure._gear.is_in_both_hands(), want.both])
		var clip := CombatGear.clip_of(id)
		if clip != want.clip or figure._gear.attack_clip() != want.clip:
			_failures.append("%s: clip %s / %s != %s" % [id, clip, figure._gear.attack_clip(), want.clip])
		var first_move := Beat.first(figure._gear.parts, figure._gear.heft(), figure._gear.is_in_both_hands())
		if first_move != want.first:
			_failures.append("%s: first move %s != %s" % [id, first_move, want.first])
		var sw := CombatAudio.swing(id)
		var ht := CombatAudio.hit(id)
		if sw != want.swing or ht != want.hit:
			_failures.append("%s: sounds %s/%s != %s/%s" % [id, sw, ht, want.swing, want.hit])
		# Exercise a full blow without falling back to bare hands.
		for phase: String in ["windup", "strike", "recover"]:
			figure.present_combat({"phase": phase, "heading": 0.0, "phase_start_tick": 100}, 0.5, false)
			if figure.observe().clip == CombatGear.UNARMED_CLIP:
				_failures.append("%s fell back to unarmed clip during %s" % [id, phase])
	figure.free()
	MadeWeapons.restore()
	for id: String in expected:
		if ItemDefs.has_weapon(id):
			_failures.append("%s is still known without its definition" % id)


## A material without a definition is told of in the log, and the weapon weighs what it is defined with.
## Without definitions nothing is a weapon.
func _what_cannot_be_known_is_told() -> void:
	Engine.print_error_messages = false
	var strange := ItemDefs.load_of("sword", "no_such_material")
	var shipped := WorldPort.content_root
	WorldPort.content_root = shipped.path_join("no_such_folder")
	var known := ItemDefs.weapon_ids()
	var clip := CombatGear.clip_of("no_such_weapon")
	WorldPort.content_root = shipped
	Engine.print_error_messages = true
	if strange != ItemDefs.load_of("sword") or strange <= 0.0:
		_failures.append("a sword of an unknown material has a load of %.3f" % strange)
	if not known.is_empty() or clip != CombatGear.UNARMED_CLIP:
		_failures.append("without definitions there are weapons: %s, %s" % [known, clip])
	if not ItemDefs.has_weapon("sword"):
		_failures.append("the shipped definitions did not come back")
