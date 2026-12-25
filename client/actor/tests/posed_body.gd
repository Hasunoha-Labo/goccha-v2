extends RefCounted
## The protagonist's drawn cells and weapon posed by CPU skinning, as the GPU draws them, and
## the distances between them, for the tests that measure parts against each other.

const WornBody := preload("res://actor/worn_body.gd")
const SkinContract := preload("res://actor/skin_contract.gd")
const META_PATH := "res://assets/v1/actors/actor_player_wanderer_motion_meta.json"
const VOXEL := 1.0 / 32.0
## Two parts interpenetrate where a posed cell centre (or a point of the weapon's surface,
## sampled at half a voxel) comes closer than this to another part's cell centre.
const OVERLAP := 0.6 * VOXEL
## Grid cells of OVERLAP searched for the closest approach: 1.2 voxels.
const REACH := 2

var contract: RefCounted
var _cells := {}
var _surfaces := {}


func _init() -> void:
	contract = SkinContract.from_meta(JSON.parse_string(FileAccess.get_file_as_string(META_PATH)))


## Draws the figure with the elbow made for bends of up to `degrees`, 0 for the baked body's.
static func bend_for(figure: Node3D, degrees: float) -> void:
	var rig: Node3D = figure.body()
	rig._contract.deepest_bend = degrees
	# Figures share their meshes by this name.
	rig.identity = "%s bent for %.1f" % [figure.BODY_SCENE, degrees]
	var worn: String = rig.dressed
	rig.dressed = "-"
	rig.dress(worn, rig._dyed[0], rig._dyed[1])


## Every drawn cell of the figure's current pose as [region, lattice z, centre in skeleton
## space]. Empty when the renderer would draw the body at rest, without the figure's skeleton.
func cells(figure: Node3D) -> Array:
	var skeleton: Skeleton3D = figure.skeleton()
	var drawn: MeshInstance3D = figure.body_mesh()
	var out := []
	if drawn.get_node_or_null(drawn.skeleton) != skeleton:
		return out
	var posed := _skinning(drawn.skin, skeleton)
	for cell: Array in _look_cells(figure.body().drawn, drawn.skin, skeleton):
		var at := Vector3.ZERO
		for k in 4:
			var weight: float = cell[3][1][k]
			if weight > 0.0:
				at += posed[cell[3][0][k]] * (cell[2] as Vector3) * weight
		out.append([cell[0], cell[1], at])
	return out


## Points over the weapon's surface in skeleton space; none with nothing in hand.
func weapon(figure: Node3D) -> Array:
	var held: MeshInstance3D = figure.weapon()
	var out := []
	if held != null:
		var to_skeleton: Transform3D = figure.skeleton().global_transform.affine_inverse() * held.global_transform
		for point in _surface(held.mesh):
			out.append(to_skeleton * point)
	return out


## A look's cells as [region, lattice z, rest centre, [binds, weights]], built once per look.
func _look_cells(key: String, skin: Skin, skeleton: Skeleton3D) -> Array:
	if not _cells.has(key):
		var binds := WornBody.binds(skin, skeleton)
		var look := WornBody.cells(key)
		var out := []
		for cell: Vector3i in look:
			var region: int = look[cell][1]
			var centre := Vector3(cell) + Vector3.ONE * 0.5
			out.append([region, cell.z, _rest_point(centre, region), contract.vertex_skin(centre, cell.z, region, binds)])
		_cells[key] = out
	return _cells[key]


## Points over a mesh's triangles, at most half a voxel apart, one per half-voxel cell.
func _surface(mesh: Mesh) -> PackedVector3Array:
	if not _surfaces.has(mesh):
		var seen := {}
		var faces := mesh.get_faces()
		for i in range(0, faces.size(), 3):
			var u := faces[i + 1] - faces[i]
			var v := faces[i + 2] - faces[i]
			var steps := maxi(1, ceili(maxf(maxf(u.length(), v.length()), (u - v).length()) / (VOXEL * 0.5)))
			for a in steps + 1:
				for b in steps + 1 - a:
					var at := faces[i] + u * (float(a) / steps) + v * (float(b) / steps)
					seen.get_or_add(Vector3i((at / (VOXEL * 0.5)).round()), at)
		_surfaces[mesh] = PackedVector3Array(seen.values())
	return _surfaces[mesh]


## Each bind's skinning transform in skeleton space for the current pose.
static func _skinning(skin: Skin, skeleton: Skeleton3D) -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	for bind in skin.get_bind_count():
		var bone := skin.get_bind_bone(bind)
		if bone < 0:
			bone = skeleton.find_bone(skin.get_bind_name(bind))
		out.append(skeleton.get_bone_global_pose(bone) * skin.get_bind_pose(bind))
	return out


func _rest_point(lattice: Vector3, region: int) -> Vector3:
	var data := WornBody.data()
	var at := Vector3(lattice.x - float(data.pivot[0]), lattice.y - float(data.pivot[1]),
		contract.fitted_height(lattice.z, region)) * VOXEL
	return Vector3(at.x, at.z, -at.y)


## The smallest distance in voxels from `points` to a centre in `grid`, where it is under REACH.
static func closest(points: Array, grid: Dictionary) -> float:
	var best := INF
	for at: Vector3 in points:
		var key := _key(at)
		for x in range(-REACH, REACH + 1):
			for y in range(-REACH, REACH + 1):
				for z in range(-REACH, REACH + 1):
					for other: Vector3 in grid.get(key + Vector3i(x, y, z), []):
						best = minf(best, other.distance_to(at))
	return best / VOXEL


static func _key(at: Vector3) -> Vector3i:
	return Vector3i((at / OVERLAP).floor())


static func bucket(grid: Dictionary, at: Vector3) -> void:
	var key := _key(at)
	if not grid.has(key):
		grid[key] = []
	grid[key].append(at)


## How many centres in `grid` lie within OVERLAP of `at`.
static func near(grid: Dictionary, at: Vector3) -> int:
	var out := 0
	var key := _key(at)
	for x in range(-1, 2):
		for y in range(-1, 2):
			for z in range(-1, 2):
				for other: Vector3 in grid.get(key + Vector3i(x, y, z), []):
					if other.distance_to(at) < OVERLAP:
						out += 1
	return out
