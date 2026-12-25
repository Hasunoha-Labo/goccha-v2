extends "res://actor/skin_contract.gd"
## The skin contract of a rig with the regions of hanging pieces (parts_hang.gd) added.

const PartsHang := preload("res://actor/parts_hang.gd")


## `base` and those regions.
static func bound(base: RefCounted) -> RefCounted:
	var out := new()
	for property in base.get_property_list():
		if property.usage & PROPERTY_USAGE_SCRIPT_VARIABLE:
			out.set(property.name, base.get(property.name))
	return out


func vertex_skin(lattice: Vector3, cell_z: int, region: int, bone_index: Dictionary) -> Array:
	if region < PartsHang.FIRST:
		return super(lattice, cell_z, region, bone_index)
	var piece: Dictionary = PartsHang.piece(region)
	var at := _way(lattice, piece.way) / float(piece.segment)
	var last: int = piece.count - 1
	var root: int = bone_index[head_bone if PartsHang.is_ear(region) else torso_bones[0]]
	# The baked skin's binds come first, one a name, whichever skin the numbers are of.
	var first: int = bone_index.size() + PartsHang.chain(region) * PartsHang.JOINTS
	var from := root
	var to := first
	var t := _smoothstep(0.0, 0.5, at)
	if at >= 0.5:
		var k := clampi(floori(at - 0.5), 0, last)
		from = first + k
		to = first + mini(k + 1, last)
		t = clampf(at - 0.5 - k, 0.0, 1.0)
	if from == to:
		t = 0.0
	return [PackedInt32Array([from, to, 0, 0]), PackedFloat32Array([1.0 - t, t, 0.0, 0.0])]


## The way of the cells that meet at a point: a corner all its cells agree on opens no crack.
static func _way(at: Vector3, ways: Dictionary) -> float:
	var sum := 0.0
	var count := 0
	for x in range(ceili(at.x - 1.0), floori(at.x) + 1):
		for y in range(ceili(at.y - 1.0), floori(at.y) + 1):
			for z in range(ceili(at.z - 1.0), floori(at.z) + 1):
				var way: Variant = ways.get(Vector3i(x, y, z))
				if way != null:
					sum += float(way)
					count += 1
	return sum / maxi(count, 1)
