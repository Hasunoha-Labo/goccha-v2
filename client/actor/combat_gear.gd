extends RefCounted
## The gear a figure shows, chosen only by its public look (see worn_look.gd): the body item
## drawn on the body (worn_body.gd) and the weapon. Ported from v1
## @ ba6af630 src/view/voxel_equip_rig.gd: a weapon hangs from the hand socket at its grip
## (_mount_gripped, _calibrated_socket_transform). Never load resources from an observation or
## inspect the bag; the look is all this reads, and a key without a model shows nothing.

const HumanScale := preload("res://explore/human_scale.gd")
const Rig := preload("res://actor/rig.gd")
const ItemLook := preload("res://explore/item_look.gd")
const FallShape := preload("res://actor/fall_shape.gd")

## Public weapon key -> attack clip and grip in model space (v1
## assets/manifest/voxel_manifest.json attachment.godot_grip). The model is the shared one the
## floor and bag draw (item_look.gd). v1 calibrated its hand socket on the iron sword, so the
## sword hangs at the socket pose itself and other weapons put their grip where the sword's is.
const WEAPONS := {
	"sword": {"clip": "Attack_Slash", "grip": Vector3(0.0, 0.09375, 0.0), "calibrated": true},
	"spear": {"clip": "Attack_Thrust", "grip": Vector3(0.0, 0.15625, 0.0), "calibrated": false},
}
const UNARMED_CLIP := "Attack_Jab"
const HAND_SOCKET := "weapon"

var look := {"hand": "", "body": ""}
var _rig: Rig
var _weapon: MeshInstance3D
var _weapon_key := ""
var _weapon_material := ""
var _weapon_broken := false
var _hand: BoneAttachment3D


func _init(rig: Rig) -> void:
	_rig = rig


## Shows `next` (a WornLook): the body item worn on the body (rig.gd dress()), the weapon in
## the hand, the slot the observation puts it in.
func show(next: Dictionary) -> void:
	_rig.dress(next.get("body", ""), next.get("body_material", ""), next.get("body_broken", false))
	var key: String = next.get("hand", "")
	var material: String = next.get("hand_material", "")
	var broken: bool = next.get("hand_broken", false)
	if key != _weapon_key or material != _weapon_material or broken != _weapon_broken:
		_mount_weapon(key, material, broken)
	elif _weapon != null:
		_weapon.transform = _held_transform(key)
	look = {"hand": _weapon_key, "body": _rig.dressed}


## The attack clip of the weapon shown, or the jab when the hand is empty.
func attack_clip() -> String:
	return WEAPONS[_weapon_key].clip if WEAPONS.has(_weapon_key) else UNARMED_CLIP


## The weapon's mesh instance, or null with nothing in hand.
func weapon() -> MeshInstance3D:
	return _weapon


## The weapon as a falling body has it in hand, or null with nothing in it.
func held() -> FallShape.Held:
	if _weapon == null:
		return null
	var out := FallShape.Held.new()
	out.bone = _rig.bone_index[_hand.bone_name]
	out.place = _held_transform(_weapon_key).translated_local(WEAPONS[_weapon_key].grip)
	out.box = _weapon.mesh.get_aabb()
	out.box.position -= WEAPONS[_weapon_key].grip
	return out


## Has the weapon hang loose, its grip at `place` in the hand's space, until show() is called.
func hang(place: Transform3D) -> void:
	_weapon.transform = place.translated_local(-WEAPONS[_weapon_key].grip)


func _mount_weapon(key: String, material: String, broken: bool) -> void:
	if _weapon != null:
		_weapon.get_parent().remove_child(_weapon)
		_weapon.free()
		_weapon = null
	_weapon_key = ""
	_weapon_material = material
	_weapon_broken = broken
	var model := _model(key, material, broken)
	if model == null:
		return
	if _hand == null:
		_hand = BoneAttachment3D.new()
		_hand.name = "Attach_" + HAND_SOCKET
		_hand.bone_name = str(_rig.meta.socket(HAND_SOCKET).get("bone", ""))
		_rig.skeleton.add_child(_hand)
	_weapon = MeshInstance3D.new()
	_weapon.name = "Weapon"
	_weapon.mesh = model
	_weapon.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_weapon.transform = _held_transform(key)
	_hand.add_child(_weapon)
	_weapon_key = key


## The worn size is the item's size beside the person (#138): a display enlargement for
## finding small things on the floor never reaches the hand.
func _model(key: String, material: String, broken: bool) -> Mesh:
	if not WEAPONS.has(key):
		return null
	if HumanScale.has(key) and not is_equal_approx(HumanScale.target(key), HumanScale.physical(key)):
		push_error("worn %s would carry a floor display factor" % key)
		return null
	return ItemLook.mesh(key, material, broken)


## v1 _mount_gripped: the calibrated sword sits at the socket; other handled weapons put
## their own grip where the socket's grip is.
func _held_transform(key: String) -> Transform3D:
	var sock: Dictionary = _rig.meta.socket(HAND_SOCKET)
	var base: Transform3D = _rig.meta.socket_transform(sock)
	if WEAPONS[key].calibrated:
		return base
	var ref: Array = sock.get("godot_grip_m", [0.0, 0.0, 0.0])
	var anchor := base.origin + base.basis * Vector3(ref[0], ref[1], ref[2])
	return Transform3D(base.basis, anchor - base.basis * (WEAPONS[key].grip as Vector3))
