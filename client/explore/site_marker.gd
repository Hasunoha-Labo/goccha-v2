extends MeshInstance3D
## A drawing of a reported place, not a terrain feature or an obstacle.
## The two shared meshes are centred on the observed position in metres. The shape tells a camp
## from a cairn and the memory overlay tells a last sighting from one in view; no text is drawn.

const Blocks := preload("res://explore/v1_look/blocks.gd")
## The roles drawn; a site in view with any other role is not drawn.
const ROLES := ["camp", "cairn"]
static var _models := {}

var site_id: int
var role: String


func _init(entry: Dictionary, point: Vector3) -> void:
	site_id = entry.id
	role = entry.site_role
	name = "Site_%d" % site_id
	position = point
	set_meta("cell", entry.cell)
	if not _models.has(role):
		_models[role] = _tent() if role == "camp" else _cairn()
	mesh = _models[role]


func display(filter: ShaderMaterial) -> void:
	if has_meta("visible") and material_overlay == filter:
		return
	material_overlay = filter
	set_meta("visible", filter == null)


func approach() -> Array[AABB]:
	return [global_transform * mesh.get_aabb()]


## Amber canvas, dark open flap, two cream seams and a wooden ridgepole.
static func _tent() -> ArrayMesh:
	var b := Blocks.new()
	b.voxel(Vector3(-13, -5, -12), Vector3(13, 3, 12), Color("653f30"))
	for row in 14:
		var w := 14 - row
		var y := 3 + row * 2
		b.voxel(Vector3(-w, y, -12), Vector3(w, y + 2, 12), Color("ba542f"))
		for side: int in [-1, 1]:
			var x := side * w
			b.voxel(Vector3(x - 1, y, -14), Vector3(x + 1, y + 2, 14), Color("e99437"))
			for z in [-10, 8]:
				b.voxel(Vector3(x - 1.2, y, z), Vector3(x + 1.2, y + 2, z + 2), Color("ffe2a3"))
		if row < 10:
			b.voxel(Vector3(-w + 4, y, 12), Vector3(w - 4, y + 2, 13), Color("402931"))
	b.voxel(Vector3(-1, 30, -15), Vector3(1, 33, 15), Color("70412b"))
	return b.mesh()


## Uneven courses of slate with a pale capstone and a vermilion trail ribbon.
static func _cairn() -> ArrayMesh:
	var b := Blocks.new()
	b.voxel(Vector3(-14, -5, -11), Vector3(14, 6, 11), Color("555260"))
	b.voxel(Vector3(-10, 6, -12), Vector3(12, 12, 10), Color("918b7e"))
	b.voxel(Vector3(-11, 12, -7), Vector3(8, 19, 8), Color("646778"))
	b.voxel(Vector3(-7, 19, -8), Vector3(9, 24, 7), Color("bcb49f"))
	b.voxel(Vector3(-5, 24, -4), Vector3(4, 36, 5), Color("797583"))
	b.voxel(Vector3(-6, 27, -5), Vector3(5, 30, 6), Color("d84029"))
	b.voxel(Vector3(-8, 20, 6), Vector3(-5, 30, 8), Color("ac3025"))
	b.voxel(Vector3(-7, 36, -6), Vector3(6, 40, 6), Color("e1d7b7"))
	return b.mesh()
