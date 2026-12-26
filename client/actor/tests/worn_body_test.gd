extends SceneTree
## The body the protagonist wears, drawn from worn_looks.json in place of the baked body: the
## bare look rebuilds the baked body, armour goes on and comes off by the public body key, the
## arms move out with their hands, sockets and the held sword, and the cape lies over the
## armour. Expected sizes come from the baked GLB and the motion metadata.

const Figure := preload("res://actor/protagonist_figure.gd")
const WornBody := preload("res://actor/worn_body.gd")
const WornPiece := preload("res://actor/worn_piece.gd")
const CharacterParts := preload("res://actor/character_parts.gd")
const BrokenLook := preload("res://explore/broken_look.gd")
const ItemLook := preload("res://explore/item_look.gd")
const SkinContract := preload("res://actor/skin_contract.gd")
const PosedBody := preload("res://actor/tests/posed_body.gd")
const META_PATH := "res://assets/v1/actors/actor_player_wanderer_motion_meta.json"
const DT := 1.0 / 60.0
const VOXEL := 1.0 / 32.0
## The bake bevels every edge by 0.0423 voxels (tools/art/model.py), inset on each axis.
const BEVEL := 0.0025
const EPS := 0.0005
const ARMOURS: Array[String] = ["scale_armor", "vest"]

static var _images := {}

var meta: Dictionary
var cases := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	meta = JSON.parse_string(FileAccess.get_file_as_string(META_PATH))
	var checks: Array[Callable] = [
		_bare_look_rebuilds_the_baked_body_colour_by_colour,
		_bare_look_bends_like_the_baked_body,
		_every_look_is_drawn_in_the_skeletons_pose,
		_the_baked_body_is_hidden_and_the_face_stays,
		_armour_goes_on_and_off_by_the_body_key,
		_armour_uses_the_floor_models_materials,
		_armour_keeps_its_materials_colours_around_a_composed_character,
		_armour_that_breaks_under_a_composed_character_looks_broken_after_it,
		_arms_move_out_with_the_hand_and_the_held_sword,
		_cape_lies_over_the_armour,
		_unknown_body_key_draws_the_bare_body,
		_armour_while_paused_shows_at_once,
	]
	for check in checks:
		var failure: String = check.call()
		cases += 1
		if failure != "":
			push_error("%s: %s" % [check.get_method(), failure])
			quit(1)
			return
	print("worn body checks ran: %d" % cases)
	if cases != checks.size():
		push_error("only %d of %d worn body checks ran" % [cases, checks.size()])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _figure(look: Dictionary) -> Node3D:
	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	figure.teleport(Vector3.ZERO, 0.0)
	figure.wear(look)
	figure.advance(DT)
	return figure


func _done(figure: Node3D, failure: String) -> String:
	figure.free()
	return failure


func _baked(figure: Node3D) -> MeshInstance3D:
	for part: MeshInstance3D in figure.skeleton().find_children("*", "MeshInstance3D", false, false):
		if part.name != "WornBody" and part.name != "WandererFaceOverlay":
			return part
	return null


## Each colour of the bare look spans the baked body's surface of that colour, within the
## bake's bevel: same lattice, pivot, axes and the bake's stretched legs and arms.
func _bare_look_rebuilds_the_baked_body_colour_by_colour() -> String:
	var figure := _figure({"hand": "", "body": ""})
	var baked := _baked(figure).mesh
	var drawn: Mesh = figure.body_mesh().mesh
	var boxes := {}
	for surface in baked.get_surface_count():
		boxes[baked.surface_get_material(surface).resource_name.trim_prefix("vox_")] = _surface_box(baked, surface)
	var compared := 0
	for surface in drawn.get_surface_count():
		var colour := (drawn as ArrayMesh).surface_get_name(surface).get_slice("/", 1)
		if not boxes.has(colour):
			return _done(figure, "the bare look draws %s, which the baked body has not" % colour)
		var mine := _surface_box(drawn, surface)
		var theirs: AABB = boxes[colour]
		if mine.position.distance_to(theirs.position) > BEVEL or mine.end.distance_to(theirs.end) > BEVEL:
			return _done(figure, "%s spans %s, baked %s" % [colour, mine, theirs])
		compared += 1
	# The baked face colours (eyes, cheeks, ink) live on the face overlay, not the body.
	if compared < 12:
		return _done(figure, "only %d colours compared" % compared)
	return _done(figure, "")


## Posed in the middle of a run, the bare look's vertices land where the baked body's do: the
## per-vertex weights follow the bake's rules. Compared as the bounds of each colour. The game
## bends the elbow by a rule of its own (elbow_test.gd), so here it is the bake's; and it stands
## the head higher, so here the head and the top of the neck are put back.
func _bare_look_bends_like_the_baked_body() -> String:
	var figure := _figure({"hand": "", "body": ""})
	PosedBody.bend_for(figure, 0.0)
	figure.body()._lift_head(-1.0)
	var skeleton: Skeleton3D = figure.skeleton()
	for i in 20:
		figure.place(Vector3(0, 0, (i + 1) * 0.1), 0.0)
		figure.advance(DT)
	var baked := _baked(figure)
	var drawn: MeshInstance3D = figure.body_mesh()
	var doc := WornBody.data()
	var neck_top: float = figure.body()._contract.fitted_height(doc.neck_plug.max[2]) * VOXEL
	var theirs := {}
	for surface in baked.mesh.get_surface_count():
		theirs[baked.mesh.surface_get_material(surface).resource_name.trim_prefix("vox_")] = _posed_box(baked, skeleton, surface)
	var compared := 0
	for surface in drawn.mesh.get_surface_count():
		var colour := (drawn.mesh as ArrayMesh).surface_get_name(surface).get_slice("/", 1)
		var mine := _posed_box(drawn, skeleton, surface, neck_top, doc.neck_rise * VOXEL)
		var other: AABB = theirs[colour]
		if mine.position.distance_to(other.position) > 2.0 * BEVEL or mine.end.distance_to(other.end) > 2.0 * BEVEL:
			return _done(figure, "running, %s spans %s, baked %s" % [colour, mine, other])
		compared += 1
	if compared < 12:
		return _done(figure, "only %d colours compared" % compared)
	return _done(figure, "")


## The renderer poses a skinned mesh only through the mesh's own link to a skeleton; a body
## without it is drawn at rest whatever the bones do. No other check here sees that, as they
## work out positions from the bones themselves.
func _every_look_is_drawn_in_the_skeletons_pose() -> String:
	for key: String in ["", "scale_armor", "vest"]:
		var figure := _figure({"hand": "sword", "body": key})
		var drawn: MeshInstance3D = figure.body_mesh()
		if drawn.get_node_or_null(drawn.skeleton) != figure.skeleton():
			return _done(figure, "'%s' is drawn at rest: its skeleton path is '%s'" % [key, drawn.skeleton])
		figure.free()
	return ""


func _the_baked_body_is_hidden_and_the_face_stays() -> String:
	var figure := _figure({"hand": "", "body": "scale_armor"})
	var face: MeshInstance3D = figure.skeleton().get_node_or_null("WandererFaceOverlay")
	if _baked(figure) == null or _baked(figure).visible:
		return _done(figure, "the baked body still shows")
	if face == null or not face.visible or not figure.body_mesh().visible or figure.body_mesh().skin == null:
		return _done(figure, "the face or the worn body does not show")
	return _done(figure, "")


func _armour_goes_on_and_off_by_the_body_key() -> String:
	var figure := _figure({"hand": "", "body": ""})
	var bare: Mesh = figure.body_mesh().mesh
	for key: String in ARMOURS:
		figure.wear({"hand": "", "body": key})
		figure.advance(DT)
		if figure.worn().body != key or figure.body_mesh().mesh == bare:
			return _done(figure, "wearing %s shows %s" % [key, figure.worn()])
		if not _names(figure.body_mesh().mesh).any(func(name: String) -> bool: return name.begins_with(key + "/")):
			return _done(figure, "%s draws no armour surface" % key)
		figure.wear({"hand": "", "body": ""})
		figure.advance(DT)
		if figure.worn().body != "" or figure.body_mesh().mesh != bare:
			return _done(figure, "taking %s off does not give the bare body back" % key)
	return _done(figure, "")


func _armour_uses_the_floor_models_materials() -> String:
	for key: String in ARMOURS:
		for material: String in ["", "iron", "voidglass"]:
			for broken: bool in [false, true]:
				var figure := _figure({"hand": "", "body": key, "body_material": material, "body_broken": broken})
				var failure := _painted(figure.body_mesh(), key, material, broken)
				figure.free()
				if failure != "":
					return failure
	return ""


## A composed character (#229) is drawn in place of the wanderer and its armour. When the wanderer
## comes back, the armour has the colours of its material: the one known before the character, or
## the one told while the character was drawn.
func _armour_keeps_its_materials_colours_around_a_composed_character() -> String:
	var figure := _figure({"hand": "", "body": "vest", "body_material": "silver"})
	var key := CharacterParts.look([CharacterParts.catalog().body])
	var failure := _painted(figure.body_mesh(), "vest", "silver")
	if failure != "":
		return _done(figure, "before the character, " + failure)
	for material: String in ["silver", "leather", ""]:
		figure.body().show_character(key)
		figure.wear({"hand": "", "body": "vest", "body_material": material})
		figure.advance(DT)
		if figure.body().drawn != key:
			return _done(figure, "the character is not drawn")
		figure.body().show_character("")
		failure = _painted(figure.body_mesh(), "vest", material)
		if failure != "":
			return _done(figure, "after the character, " + failure)
	return _done(figure, "")


## The same for wear: when the wanderer comes back, the gear is as it is by then, whether it broke,
## was mended, came off or was put on while the character was drawn, or was left alone.
func _armour_that_breaks_under_a_composed_character_looks_broken_after_it() -> String:
	var key := CharacterParts.look([CharacterParts.catalog().body])
	var whole := {"hand": "sword", "body": "vest", "hand_material": "silver", "body_material": "silver"}
	var broken := whole.merged({"hand_broken": true, "body_broken": true})
	var figure := _figure(whole)
	var intact: Mesh = figure.body_mesh().mesh
	var steps := [broken, broken, whole, broken.merged({"body_material": "leather"}, true),
		{"hand": "", "body": ""}, {"hand": "spear", "body": "scale_armor", "hand_broken": true, "body_broken": true},
		{"hand": "spear", "body": "scale_armor"}]
	for look: Dictionary in steps:
		figure.body().show_character(key)
		figure.wear(look)
		figure.advance(DT)
		if figure.body().drawn != key:
			return _done(figure, "the character is not drawn")
		figure.body().show_character("")
		var plain := _figure(look)
		var same := _look(figure) == _look(plain)
		plain.free()
		if not same:
			return _done(figure, "after the character, %s does not look as without it" % look)
		var failure := "" if look.body == "" else _painted(
			figure.body_mesh(), look.body, look.get("body_material", ""), look.get("body_broken", false))
		if failure == "" and look.body == "vest" and (figure.body_mesh().mesh == intact) == look.has("body_broken"):
			failure = "%s has the wrong shape" % look
		if failure != "":
			return _done(figure, "after the character, " + failure)
	# Broken after the character, and left alone under the next one.
	for look: Dictionary in [whole, broken]:
		figure.wear(look)
		figure.advance(DT)
	if figure.body_mesh().mesh == intact:
		return _done(figure, "armour that breaks after the character keeps its shape")
	var before := _look(figure)
	figure.body().show_character(key)
	figure.body().show_character("")
	return _done(figure, "" if _look(figure) == before else "broken gear changed under the character")


## What the body and the weapon are drawn as: each surface's name, points and paint.
static func _look(figure: Node3D) -> Array:
	var out := []
	for part: MeshInstance3D in [figure.body_mesh(), figure.weapon()]:
		if part == null:
			continue
		for surface in part.mesh.get_surface_count():
			out.append([(part.mesh as ArrayMesh).surface_get_name(surface),
				part.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX], part.get_active_material(surface)])
	return out


## "" when every face of the armour `body` wears has the colour, the shine and the glow of the floor model in
## `material`, and the cracks of a broken one where it is broken.
static func _painted(body: MeshInstance3D, key: String, material: String, broken := false) -> String:
	var paints := {}
	var model := ItemLook.mesh(key, material)
	for surface in model.get_surface_count():
		var paint: StandardMaterial3D = model.surface_get_material(surface)
		paints[paint.resource_name.trim_prefix("vox_")] = BrokenLook.on_body(paint) if broken else paint
	var piece := WornPiece.of(key)
	var colours: Array = piece.surfaces.reduce(func(all: Array, some: Array) -> Array: return all + some, [])
	var drawn := {}
	for surface in body.mesh.get_surface_count():
		var name := (body.mesh as ArrayMesh).surface_get_name(surface)
		if name.get_slice("/", 0) == key:
			drawn[name.get_slice("/", 1)] = [body.get_active_material(surface), body.mesh.surface_get_arrays(surface), 0]
	var faces := piece.shape(broken).faces
	for i in range(0, faces.size(), 8):
		var colour: String = colours[faces[i + 6]]
		var there: Array = drawn[",".join(PackedStringArray(piece.surfaces.filter(func(some: Array) -> bool: return some.has(colour))[0]))]
		var mine: StandardMaterial3D = there[0]
		var paint: StandardMaterial3D = paints[colour]
		var uv: PackedVector2Array = there[1][Mesh.ARRAY_TEX_UV].slice(there[2], there[2] + 4)
		var at: PackedVector3Array = there[1][Mesh.ARRAY_VERTEX].slice(there[2], there[2] + 4)
		var normal: Vector3 = there[1][Mesh.ARRAY_NORMAL][there[2]]
		there[2] += 4
		if mine.metallic != paint.metallic or mine.roughness != paint.roughness or mine.metallic_specular != paint.metallic_specular \
				or mine.emission_enabled != paint.emission_enabled or mine.emission_energy_multiplier != paint.emission_energy_multiplier:
			return "%s does not shine as %s%s" % [colour, "broken " if broken else "", material]
		# A face's own corners are not looked at: there lies the edge of a texel.
		for u: float in [0.02, 0.31, 0.77, 0.98]:
			for v: float in [0.02, 0.43, 0.98]:
				var spot := uv[0].lerp(uv[1], u).lerp(uv[3].lerp(uv[2], u), v)
				var place := at[0].lerp(at[1], u).lerp(at[3].lerp(at[2], u), v)
				var axis := 0 if absf(normal.x) > 0.5 else 2 if absf(normal.y) > 0.5 else 1
				var seen := _texel(mine.albedo_texture, spot, mine.albedo_color)
				var due := _texel(paint.albedo_texture, BrokenLook.uv(Vector3(place.x, -place.z, place.y), axis), paint.albedo_color)
				if not seen.is_equal_approx(due):
					return "%s at %s is %s, not %s as in %s%s" % [colour, place, seen, due, "broken " if broken else "", material]
				if paint.emission_enabled and not _texel(mine.emission_texture, spot, mine.emission, true).is_equal_approx(paint.emission):
					return "%s glows otherwise in %s" % [colour, material]
	return "" if not faces.is_empty() else "no armour is drawn"


static func _texel(picture: Texture2D, at: Vector2, by: Color, adds := false) -> Color:
	if picture == null:
		return by
	if not _images.has(picture):
		_images[picture] = picture.get_image()
	var image: Image = _images[picture]
	var found := image.get_pixel(posmod(floori(at.x * image.get_width()), image.get_width()), posmod(floori(at.y * image.get_height()), image.get_height()))
	return Color(found + by, 1.0) if adds else found * by


## In the same pose, armour moves both hands out by the look's room along the chest's width and
## the held sword with its hand: the body stands the same way dressed and undressed.
func _arms_move_out_with_the_hand_and_the_held_sword() -> String:
	var bare := _hands_and_sword("")
	for key: String in ARMOURS:
		var worn := _hands_and_sword(key)
		var room := WornPiece.of(key).wide + WornPiece.of(key).inner
		var right: Vector3 = worn.across
		var moved_r: float = (worn.hand_r - bare.hand_r).dot(right)
		var moved_l: float = (worn.hand_l - bare.hand_l).dot(right)
		if absf(moved_r - room.y * VOXEL) > EPS or absf(moved_l + room.x * VOXEL) > EPS:
			return "%s moves the hands %.4f and %.4f, room %s" % [key, moved_r, moved_l, room]
		if worn.sword.origin.distance_to(bare.sword.origin + right * room.y * VOXEL) > EPS:
			return "%s leaves the sword at %s, hand moved to %s" % [key, worn.sword.origin, worn.hand_r]
	return ""


func _hands_and_sword(body: String) -> Dictionary:
	var figure := _figure({"hand": "sword", "body": body})
	var skeleton: Skeleton3D = figure.skeleton()
	var out := {
		"hand_r": skeleton.get_bone_global_pose(skeleton.find_bone("hand_r")).origin,
		"hand_l": skeleton.get_bone_global_pose(skeleton.find_bone("hand_l")).origin,
		# rig.gd _move_arms(): the chest's width, as posed.
		"across": skeleton.get_bone_global_pose(skeleton.find_bone("chest")).basis
			* skeleton.get_bone_global_rest(skeleton.find_bone("chest")).basis.inverse() * Vector3.RIGHT,
		"sword": skeleton.global_transform.affine_inverse() * figure.weapon().global_transform,
	}
	figure.free()
	return out


## The cape hangs one cell further back over armour at every height.
func _cape_lies_over_the_armour() -> String:
	var bare := _cape_back("")
	if bare.is_empty():
		return "the bare look draws no cape"
	for key: String in ARMOURS:
		var worn := _cape_back(key)
		for z: int in bare:
			if worn.get(z, -99) != bare[z] + 1:
				return "%s: the cape at height %d reaches %s, bare %d" % [key, z, worn.get(z), bare[z]]
	return ""


## Lattice height -> the cape's rearmost cell in a look.
static func _cape_back(key: String) -> Dictionary:
	var out := {}
	var cells := WornBody.under("", [] if key == "" else [[key, false]])
	for cell: Vector3i in cells:
		if cells[cell][1] == SkinContract.REGION_CAPE:
			out[cell.z] = maxi(out.get(cell.z, -99), cell.y)
	return out


func _unknown_body_key_draws_the_bare_body() -> String:
	var figure := _figure({"hand": "", "body": ""})
	var bare: Mesh = figure.body_mesh().mesh
	for key: String in ["helm", "robe", "Scale_Armor"]:
		figure.wear({"hand": "", "body": key})
		figure.advance(DT)
		if figure.body_mesh().mesh != bare or figure.worn().body != "":
			return _done(figure, "unknown body key %s draws %s" % [key, figure.worn()])
	return _done(figure, "")


func _armour_while_paused_shows_at_once() -> String:
	var figure := _figure({"hand": "", "body": ""})
	var skeleton: Skeleton3D = figure.skeleton()
	var hand := skeleton.find_bone("hand_r")
	var before := skeleton.get_bone_global_pose(hand).origin
	figure.paused = true
	figure.wear({"hand": "", "body": "vest"})
	figure.advance(DT)
	var chest := skeleton.find_bone("chest")
	var right := skeleton.get_bone_global_pose(chest).basis * skeleton.get_bone_global_rest(chest).basis.inverse() * Vector3.RIGHT
	if figure.worn().body != "vest" or absf((skeleton.get_bone_global_pose(hand).origin - before).dot(right) - VOXEL) > EPS:
		return _done(figure, "armour put on while paused does not show at once")
	figure.wear({"hand": "", "body": ""})
	figure.advance(DT)
	if not skeleton.get_bone_global_pose(hand).origin.is_equal_approx(before):
		return _done(figure, "taking armour off while paused leaves the arm out")
	return _done(figure, "")


static func _names(mesh: Mesh) -> Array[String]:
	var out: Array[String] = []
	for surface in mesh.get_surface_count():
		out.append((mesh as ArrayMesh).surface_get_name(surface))
	return out


static func _surface_box(mesh: Mesh, surface: int) -> AABB:
	var points: PackedVector3Array = mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
	var box := AABB(points[0], Vector3.ZERO)
	for point in points:
		box = box.expand(point)
	return box


## CPU skinning of one surface in the skeleton's current pose, in skeleton space, with the points
## at height `top` put `lower` down.
static func _posed_box(part: MeshInstance3D, skeleton: Skeleton3D, surface: int, top := INF, lower := 0.0) -> AABB:
	var arrays := part.mesh.surface_get_arrays(surface)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var skin := part.skin
	var by_bone := {}
	for bind in skin.get_bind_count():
		var bone := skin.get_bind_bone(bind)
		if bone < 0:
			bone = skeleton.find_bone(skin.get_bind_name(bind))
		by_bone[bind] = skeleton.get_bone_global_pose(bone) * skin.get_bind_pose(bind)
	var box := AABB()
	for i in points.size():
		var at := Vector3.ZERO
		if is_equal_approx(points[i].y, top):
			points[i].y -= lower
		for k in 4:
			var w := weights[i * 4 + k]
			if w > 0.0:
				at += (by_bone[bones[i * 4 + k]] as Transform3D) * points[i] * w
		box = AABB(at, Vector3.ZERO) if i == 0 else box.expand(at)
	return box
