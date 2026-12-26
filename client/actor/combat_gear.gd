extends RefCounted
## The gear a figure shows, chosen only by its public look (see worn_look.gd): the body item
## drawn on the body (worn_body.gd) and the weapon. How any hand holds any thing follows from the
## hand and from the thing's properties through HandHold.place() — never from a table by weapon
## name. Never load resources from an observation or inspect the bag; the look is all this reads.

const HandHold := preload("res://actor/hand_hold.gd")
const HumanScale := preload("res://explore/human_scale.gd")
const ItemDefs := preload("res://actor/item_defs.gd")
const Rig := preload("res://actor/rig.gd")
const ItemLook := preload("res://explore/item_look.gd")
const MaterialLooks := preload("res://explore/material_looks.gd")
const FallShape := preload("res://actor/fall_shape.gd")
const Heft := preload("res://actor/weapon_heft.gd")
const Parts := preload("res://actor/weapon_parts.gd")

const UNARMED_CLIP := "Attack_Jab"
## A closed fist covers so much of a haft to either side of its middle [m].
const HALF_FIST := 4.0 / 128.0
const HAND_SOCKET := "weapon"

var look := {"hand": "", "body": ""}
## How far down the haft the left hand is now. A blow closes and opens the two (attack_pose.gd) [m].
var apart := 0.0
## How what the right hand holds is turned in it from where the clips have it. A blow turns it over to
## bring the part that strikes to bear (attack_pose.gd).
var lies := Quaternion.IDENTITY:
	set(next):
		lies = next
		if _weapon != null:
			_weapon.transform = _held_transform()
## What strikes of what is in the hand.
var parts := Parts.fist()
var _rig: Rig
var _weapon: MeshInstance3D
var _weapon_key := ""
var _weapon_material := ""
var _weapon_broken := false
var _thing: HandHold.Thing = HandHold.Thing.new()
var _hand: BoneAttachment3D
var _cached_hand: HandHold.Hand
var _cached_heft: Heft
var _cached_heft_mesh: Mesh


func _init(rig: Rig) -> void:
	_rig = rig


## All weapons the world has a definition of.
static func weapon_keys() -> Array[String]:
	return ItemDefs.weapon_ids()


## The attack clip of a weapon from its grip and striking parts, or the jab when empty/unknown.
static func clip_of(key: String) -> String:
	if key == "" or not Parts.has(key):
		return UNARMED_CLIP
	return clip_for_properties(Parts.thing(key).is_two_handed(), Parts.raw_parts(key))


static func clip_for_properties(both_hands: bool, strike_parts: Array[Parts.Part]) -> String:
	if both_hands:
		return "Attack_Heavy"
	if not strike_parts.is_empty() and strike_parts[0].is_ahead():
		return "Attack_Thrust"
	return "Attack_Slash"


## Shows `next` (a WornLook): what is worn on the body (rig.gd dress()), the weapon in
## the hand, the slot the observation puts it in.
func show(next: Dictionary) -> void:
	_rig.dress(next)
	var key: String = next.get("hand", "")
	var material: String = next.get("hand_material", "")
	var broken: bool = next.get("hand_broken", false)
	if key != _weapon_key or material != _weapon_material or broken != _weapon_broken:
		_mount_weapon(key, material, broken)
	elif _weapon != null:
		_weapon.transform = _held_transform()
	apart = default_apart()
	look = {"hand": _weapon_key}.merged(_rig.dressed)


## The attack clip of the weapon shown, or the jab when the hand is empty.
func attack_clip() -> String:
	if _weapon == null:
		return UNARMED_CLIP
	return clip_for_properties(is_in_both_hands(), parts)


## Whether the thing held takes both hands, and still has haft where the second grip lies.
func is_in_both_hands() -> bool:
	if _weapon == null or not _thing.is_two_handed():
		return false
	return _thing.other_grip.y >= _weapon.mesh.get_aabb().position.y + HALF_FIST


## How far down the haft the left hand sits at rest, from the thing's own two grips [m].
func default_apart() -> float:
	return _thing.spread() if is_in_both_hands() else 0.0


## Where the middle of the left hand is on a weapon in both, in the space of the right hand bone.
func other_hand() -> Vector3:
	return _held_transform() * (_thing.grip - _thing.along.normalized() * apart)


## Where the middle of the right hand is on the weapon's model.
func grip() -> Vector3:
	return _thing.grip if _weapon != null else Vector3.ZERO


## The primary hand's palm and axes, in its bone's frame.
func hand() -> HandHold.Hand:
	if _cached_hand == null:
		_cached_hand = HandHold.hand_from_socket(_rig.meta.socket(HAND_SOCKET), _rig.meta)
	return _cached_hand


## What the hand holds (grips and axes).
func thing() -> HandHold.Thing:
	return _thing


func heft() -> Heft:
	if _weapon == null:
		return Heft.none()
	if _cached_heft == null or _cached_heft_mesh != _weapon.mesh:
		_cached_heft_mesh = _weapon.mesh
		_cached_heft = Heft.of_item(_weapon_key, _weapon_material, _weapon_broken, _weapon.mesh, _thing.grip)
	return _cached_heft


## How what the hand holds lies in it, from where it is held; with nothing in it, as if there were.
func in_hand() -> Transform3D:
	return HandHold.grip_frame(hand(), lies)


## The weapon's mesh instance, or null with nothing in hand.
func weapon() -> MeshInstance3D:
	return _weapon


## The weapon as a falling body has it in hand, or null with nothing in it.
func held() -> FallShape.Held:
	if _weapon == null:
		return null
	var out := FallShape.Held.new()
	out.bone = _rig.bone_index[_hand.bone_name]
	out.place = in_hand()
	out.box = _weapon.mesh.get_aabb()
	out.box.position -= _thing.grip
	return out


## Has the weapon hang loose, its grip at `place` in the hand's space, until show() is called.
func hang(place: Transform3D) -> void:
	_weapon.transform = HandHold.place_at(place, _thing)


func _mount_weapon(key: String, material: String, broken: bool) -> void:
	if _weapon != null:
		_weapon.get_parent().remove_child(_weapon)
		_weapon.free()
		_weapon = null
	parts = Parts.fist()
	lies = Quaternion.IDENTITY
	_thing = HandHold.Thing.new()
	_weapon_key = ""
	_weapon_material = material
	_weapon_broken = broken
	_cached_heft = null
	_cached_heft_mesh = null
	var model := _model(key, material, broken)
	if model == null:
		return
	if _hand == null:
		_hand = BoneAttachment3D.new()
		_hand.name = "Attach_" + HAND_SOCKET
		_hand.bone_name = str(_rig.meta.socket(HAND_SOCKET).get("bone", ""))
		_rig.skeleton.add_child(_hand)
	_thing = Parts.thing(key)
	_weapon = MeshInstance3D.new()
	_weapon.name = "Weapon"
	_weapon.mesh = model
	_weapon.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_weapon.transform = _held_transform()
	_hand.add_child(_weapon)
	_weapon_key = key
	parts = Parts.of(key, model)


## The worn size is the item's size beside the person (#138): a display enlargement for
## finding small things on the floor never reaches the hand. A weapon known only from its item
## definition gets a mesh built from its own dimensions rather than falling back to bare hands.
func _model(key: String, material: String, broken: bool) -> Mesh:
	if not ItemDefs.has_weapon(key) or not Parts.has(key):
		return null
	if HumanScale.has(key) and not is_equal_approx(HumanScale.target(key), HumanScale.physical(key)):
		push_error("worn %s would carry a floor display factor" % key)
		return null
	var drawn := ItemLook.mesh(key, material, broken)
	if drawn != null:
		return drawn
	return _defined_mesh(key, material, broken)


## Procedural haft-and-head mesh built from a weapon definition's dimensions and striking parts.
static func _defined_mesh(key: String, material: String, broken: bool) -> Mesh:
	var size := ItemDefs.size_m(key, broken)
	if size.y <= 0.0:
		return null
	var mesh := ArrayMesh.new()
	var haft_w := minf(size.x, 0.024)
	var haft_t := minf(size.z, 0.024)
	var haft_paint := StandardMaterial3D.new()
	haft_paint.albedo_color = Color(0.42, 0.31, 0.21)
	haft_paint.roughness = 0.95
	_add_box(mesh, Vector3(haft_w, size.y, haft_t), size.y * 0.5, haft_paint)
	if not broken and (size.x > haft_w * 1.05 or size.z > haft_t * 1.05):
		var y0 := INF
		var y1 := -INF
		for part: Parts.Part in Parts.raw_parts(key):
			y0 = minf(y0, minf(part.start.y, part.stop.y))
			y1 = maxf(y1, maxf(part.start.y, part.stop.y))
		if not is_finite(y0) or y1 - y0 < 0.04:
			y0 = maxf(size.y * 0.6, 0.0)
			y1 = size.y
		y0 = clampf(y0, 0.0, maxf(size.y - 0.04, 0.0))
		y1 = clampf(y1, minf(y0 + 0.04, size.y), size.y)
		var head_paint := StandardMaterial3D.new()
		var mat_look := MaterialLooks.of(material)
		if mat_look != null:
			head_paint.albedo_color = mat_look.base
			head_paint.metallic = mat_look.metallic
			head_paint.roughness = mat_look.roughness
		else:
			head_paint.albedo_color = Color(0.56, 0.58, 0.62)
			head_paint.metallic = 0.5
			head_paint.roughness = 0.55
		_add_box(mesh, Vector3(size.x, y1 - y0, size.z), (y0 + y1) * 0.5, head_paint)
	return mesh


static func _add_box(mesh: ArrayMesh, box_size: Vector3, middle_y: float, paint: Material) -> void:
	var box := BoxMesh.new()
	box.size = box_size
	var arrays := box.surface_get_arrays(0)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in points.size():
		points[i].y += middle_y
	arrays[Mesh.ARRAY_VERTEX] = points
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(mesh.get_surface_count() - 1, paint)


## The one rule: HandHold.place() from this hand and the held thing.
func _held_transform() -> Transform3D:
	return HandHold.place(hand(), _thing, lies)
