extends RefCounted
## Pieces of furniture that stand in place of a wall (mount "recess"), as the walls' shaders draw
## them: such a piece goes see-through, casts its shadow and lies in the dark just as the wall would.
## cave/wall.gdshaderinc says what the numbers on its corners mean.

const FURNITURE := "res://furniture/furniture.gd"
const Look := preload("res://explore/cave/cave_look.gd")
const PIECE := -1.0
const WALL := -1.25
const CAP := -2.0
## From the middle of the wall's cell to its face [m], where the piece has its origin.
const FACE := Vector3(0.0, 0.0, 0.5)

## After the id of a piece that opens: with its lid come loose, still hanging in its place.
const AJAR := " ajar"

static var _meshes := {}


## The piece with all that is loose in it as one mesh about the middle of its wall's cell.
static func mesh(id: String) -> ArrayMesh:
	if not _meshes.has(id):
		_meshes[id] = _made(id)
	return _meshes[id]


static func _made(id: String) -> ArrayMesh:
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var colours := PackedColorArray()
	var order := PackedInt32Array()
	var furniture: GDScript = load(FURNITURE)
	var hung: Array = []
	if id.ends_with(AJAR):
		var whole := id.trim_suffix(AJAR)
		hung = [furniture.lid(whole, "shut")]
		id = furniture.row(whole).lid.open
	for part: Array in [[id, Transform3D.IDENTITY, 1.0]] + (furniture.loose(id) + hung).map(
			func(one: RefCounted) -> Array: return [one.id, one.place, one.shade]):
		var whole: ArrayMesh = furniture.mesh(part[0])
		var place := Transform3D(Basis.IDENTITY, FACE) * (part[1] as Transform3D)
		for i in whole.get_surface_count():
			var arrays := whole.surface_get_arrays(i)
			var first := points.size()
			points.append_array(place * (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array))
			normals.append_array(Transform3D(place.basis, Vector3.ZERO) * (arrays[Mesh.ARRAY_NORMAL] as PackedVector3Array))
			for colour: Color in arrays[Mesh.ARRAY_COLOR]:
				colours.append(Color(colour.r * part[2], colour.g * part[2], colour.b * part[2]))
			for corner: int in arrays[Mesh.ARRAY_INDEX]:
				order.append(first + corner)
	var kinds := PackedFloat32Array()
	kinds.resize(points.size() * 4)
	kinds.fill(PIECE)
	# A piece fills the front half of its cell at most. The rest is still the wall: like any stone
	# it says how light it is, and nothing of the piece's colour.
	for i in range(0, order.size(), 3):
		var corners := order.slice(i, i + 3)
		if Array(corners).all(func(corner: int) -> bool: return points[corner].z < 0.001) and normals[corners[0]].z < 0.5:
			for corner in corners:
				kinds[corner * 4] = WALL
				colours[corner] = Color.WHITE
	# Closes it at the height that stays of a wall that is seen through.
	var from := points.size()
	for corner: Vector2 in [Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, 0.5)]:
		points.append(Vector3(corner.x, Look.HEIGHT * Look.LOW, corner.y))
		normals.append(Vector3.UP)
		colours.append(Color.WHITE)
		kinds.append_array(PackedFloat32Array([CAP, CAP, CAP, CAP]))
	order.append_array(PackedInt32Array([from, from + 1, from + 2, from, from + 2, from + 3]))
	# The faces that touch the walls beside and behind.
	var shared := PackedVector2Array()
	for i in points.size():
		var outward := normals[i]
		var out := maxf(points[i].x * outward.x, points[i].z * minf(outward.z, 0.0))
		shared.append(Vector2(float(out > 0.499 and kinds[i * 4] != CAP), 0.0))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colours
	arrays[Mesh.ARRAY_TEX_UV2] = shared
	arrays[Mesh.ARRAY_CUSTOM0] = kinds
	arrays[Mesh.ARRAY_INDEX] = order
	var made := ArrayMesh.new()
	made.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
			Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	return made
