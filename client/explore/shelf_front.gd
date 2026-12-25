extends Node3D
## The front of one place in a wall that somebody can open, and its lid once it is taken off. The
## wall itself draws the shelf (cave/cave_set_in.gd), with the lid come loose or without it; until
## it is touched the lid stays drawn where it hung. What is in the shelf shows nowhere.

const FURNITURE := "res://furniture/furniture.gd"
## What the pointer meets and what the ring lies around, in metres from the middle of the foot of
## the wall: the place as wide and high as it is cut, and the ground right before it. Neither is
## drawn. The first is a little before the wall, whose corners stray.
const PLACE := AABB(Vector3(-0.45, 0.54, 0.06), Vector3(0.9, 0.42, 0.0))
const FOOT := AABB(Vector3(-0.45, 0.02, 0.03), Vector3(0.9, 0.0, 0.07))
## No camera draws these layers.
const UNDRAWN := 0
## How far the lid comes out before it goes down, as a share of its way [m].
const OUT := 0.16

var _place := MeshInstance3D.new()
var _foot := MeshInstance3D.new()
var _lid := MeshInstance3D.new()
var _hung := Transform3D.IDENTITY
var _off := Transform3D.IDENTITY
## Where the middle of the front edge of the lid is, for a hand.
var _edge := Vector3.ZERO


func _init() -> void:
	name = "Front"
	_place.name = "Place"
	_place.mesh = _sheet([PLACE.position, PLACE.position + Vector3(PLACE.size.x, 0, 0), PLACE.end, PLACE.position + Vector3(0, PLACE.size.y, 0)])
	_foot.name = "Foot"
	_foot.mesh = _sheet([FOOT.position + Vector3(0, 0, FOOT.size.z), FOOT.end, FOOT.position + Vector3(FOOT.size.x, 0, 0), FOOT.position])
	for part: MeshInstance3D in [_place, _foot]:
		part.layers = UNDRAWN
		part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_lid.name = "Lid"
	_lid.visible = false
	for part: MeshInstance3D in [_place, _foot, _lid]:
		add_child(part)


## Stands before the wall that `row` of `port.objects.chests` is part of.
func refresh(row: Dictionary, port: RefCounted, terrain: Node3D) -> void:
	var facing := Vector3(sin(row.heading), 0.0, cos(row.heading))
	var middle: Vector3 = port.point(row.position, 0)
	var wall := (middle - facing).floor()
	var behind := Vector2i(int(wall.x), int(wall.z))
	var foot := middle - facing * 0.5
	foot.y = terrain.height(middle)
	position = foot
	rotation.y = row.heading
	var piece: String = terrain.loosen(behind, row.opened)
	# A place seen through is neither met nor marked, but the ground before it is.
	_place.visible = terrain.cave == null or terrain.cave.field.gone(behind) < 0.5
	if _lid.mesh == null and piece != "":
		var furniture: GDScript = load(FURNITURE)
		var hung: RefCounted = furniture.lid(piece, "shut")
		_lid.mesh = furniture.mesh(hung.id) if terrain.cave == null else terrain.cave.placed(hung.id)
		_hung = hung.place
		_off = furniture.lid(piece, "off").place
		var box := _lid.mesh.get_aabb()
		_edge = Vector3(0.0, box.end.y, box.end.z)
	_lid.visible = row.opened


## The lid on its way, from where it hung at 0 to where it leans at 1.
func pose(turn: float) -> void:
	var share := smoothstep(0.0, 1.0, turn)
	var at := _hung.interpolate_with(_off, share)
	at.origin.z += OUT * sin(PI * share)
	_lid.transform = at


## Where a hand takes the lid.
func edge() -> Vector3:
	return _lid.global_transform * _edge


## Seen from where its corners go round counter-clockwise.
static func _sheet(corners: Array) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array(corners)
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 2, 1, 0, 3, 2])
	var made := ArrayMesh.new()
	made.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return made
