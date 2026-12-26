extends RefCounted
## The protagonist's drawn body, what it wears and its weapon posed by CPU skinning, as the GPU draws them, and
## the distances between them, for the tests that measure parts against each other. The body is taken cell by
## cell; what is worn from its drawn faces, whatever its lattice, at points a voxel apart and half a voxel under
## them. On the body's own lattice those are the centres of its outer cells.

const WornBody := preload("res://actor/worn_body.gd")
const WornPiece := preload("res://actor/worn_piece.gd")
const SkinContract := preload("res://actor/skin_contract.gd")
const META_PATH := "res://assets/v1/actors/actor_player_wanderer_motion_meta.json"
const VOXEL := 1.0 / 32.0
## Two parts interpenetrate where a posed cell centre (or a point of the weapon's surface,
## sampled at half a voxel) comes closer than this to another part's cell centre.
const OVERLAP := 0.6 * VOXEL
## How far `approach` looks for the closest centre.
const REACH := 2 * OVERLAP

var contract: RefCounted
var _cells := {}
## The skins of a look's cells, each once: whole rows of cells go with the same bones.
var _skins := {}
var _surfaces := {}


func _init() -> void:
	contract = SkinContract.from_meta(JSON.parse_string(FileAccess.get_file_as_string(META_PATH)))


## Draws the figure with the elbow made for bends of up to `degrees`, 0 for the baked body's.
static func bend_for(figure: Node3D, degrees: float) -> void:
	var rig: Node3D = figure.body()
	rig._contract.deepest_bend = degrees
	# Figures share their meshes by this name.
	rig.identity = "%s bent for %.1f" % [figure.BODY_SCENE, degrees]
	rig.redraw()


## Every drawn cell of the figure's current pose as [region, lattice z, centre in skeleton
## space]. Empty when the renderer would draw the body at rest, without the figure's skeleton.
func cells(figure: Node3D) -> Array:
	var skeleton: Skeleton3D = figure.skeleton()
	var drawn: MeshInstance3D = figure.body_mesh()
	var out := []
	if drawn.get_node_or_null(drawn.skeleton) != skeleton:
		return out
	var posed := _skinning(drawn.skin, skeleton)
	var key: String = figure.body().mesh_name(figure.body().drawn, figure.body().worn)
	var look := _look_cells(key, figure)
	var blended: Array[Transform3D] = []
	for skin: Array in _skins[key]:
		var sum := Transform3D(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
		for k: int in skin[0].size():
			var bone := posed[skin[0][k]]
			var weight: float = skin[1][k]
			sum.basis.x += bone.basis.x * weight
			sum.basis.y += bone.basis.y * weight
			sum.basis.z += bone.basis.z * weight
			sum.origin += bone.origin * weight
		blended.append(sum)
	for cell: Array in look:
		out.append([cell[0], cell[1], blended[cell[3]] * (cell[2] as Vector3)])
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


## A look's cells as [region, lattice z, rest centre, which of its `_skins`], built once per look.
func _look_cells(key: String, figure: Node3D) -> Array:
	if not _cells.has(key):
		var rig: Node3D = figure.body()
		var binds := WornBody.binds(figure.body_mesh().skin, figure.skeleton())
		var look := WornBody.under(rig.drawn, rig.worn)
		var out := []
		var skins := {}
		for cell: Vector3i in look:
			var region: int = look[cell][1]
			var centre := Vector3(cell) + Vector3.ONE * 0.5
			out.append([region, cell.z, _rest_point(centre, region),
				skins.get_or_add(contract.vertex_skin(centre, cell.z, region, binds), skins.size())])
		var seen := {}
		for face in worn_faces(figure):
			for point in face.points(VOXEL):
				var at: Vector3 = point[0] - face.normal * VOXEL * 0.5
				if not seen.has([at.snappedf(VOXEL * 0.25), face.region]):
					seen[[at.snappedf(VOXEL * 0.25), face.region]] = true
					out.append([face.region, _row(at.y), at, skins.get_or_add([point[1].keys(), point[1].values()], skins.size())])
		_cells[key] = out
		_skins[key] = skins.keys()
	return _cells[key]


## A drawn face of what is worn, at rest: its corners in the order they go round, and their shares of the bones.
class Face:
	var at: PackedVector3Array
	## A corner's bones -> weights.
	var skins: Array[Dictionary] = []
	var normal := Vector3.ZERO
	var region := 0

	## Points over it as [place, bone -> weight], the middles of pieces at most `apart` wide.
	func points(apart: float) -> Array:
		var out := []
		var wide := maxi(1, ceili(at[0].distance_to(at[1]) / apart - 0.01))
		var high := maxi(1, ceili(at[0].distance_to(at[3]) / apart - 0.01))
		for i in wide:
			for j in high:
				out.append(point((i + 0.5) / wide, (j + 0.5) / high))
		return out

	func point(u: float, v: float) -> Array:
		var held := {}
		var place := Vector3.ZERO
		for k in 4:
			var share := (u if k in [1, 2] else 1.0 - u) * (v if k >= 2 else 1.0 - v)
			place += at[k] * share
			for bone: int in skins[k]:
				if share > 0.0:
					held[bone] = held.get(bone, 0.0) + skins[k][bone] * share
		return [place, held]


## What is drawn of all `figure` wears, read from its mesh; the part of the body a face is of, which the mesh
## does not say, from the piece's file, whose faces a surface has in their order.
func worn_faces(figure: Node3D) -> Array[Face]:
	var out: Array[Face] = []
	var mesh: ArrayMesh = figure.body_mesh().mesh
	for one: Array in figure.body().worn:
		var piece := WornPiece.of(one[0])
		var regions: Array[PackedInt32Array] = []
		var of_colour := PackedInt32Array()
		for i in piece.surfaces.size():
			regions.append(PackedInt32Array())
			for colour: String in piece.surfaces[i]:
				of_colour.append(i)
		var rows := piece.shape(one[1]).faces
		for i in range(0, rows.size(), 8):
			regions[of_colour[rows[i + 6]]].append(rows[i + 7])
		for i in piece.surfaces.size():
			if not regions[i].is_empty():
				var arrays := mesh.surface_get_arrays(mesh.surface_find_by_name("%s/%s" % [one[0], ",".join(PackedStringArray(piece.surfaces[i]))]))
				for k in regions[i].size():
					out.append(_face(arrays, k * 4, regions[i][k]))
	return out


static func _face(arrays: Array, first: int, region: int) -> Face:
	var face := Face.new()
	face.at = arrays[Mesh.ARRAY_VERTEX].slice(first, first + 4)
	face.normal = arrays[Mesh.ARRAY_NORMAL][first]
	face.region = region
	for corner in range(first, first + 4):
		var held := {}
		for k in range(corner * 4, corner * 4 + 4):
			if arrays[Mesh.ARRAY_WEIGHTS][k] > 0.0:
				held[arrays[Mesh.ARRAY_BONES][k]] = arrays[Mesh.ARRAY_WEIGHTS][k]
		face.skins.append(held)
	return face


## The row of the lattice at a height.
func _row(height: float) -> int:
	var row := 0
	while contract.fitted_height(row + 1) * VOXEL <= height:
		row += 1
	return row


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


## How `points` stand to `centres`: how many `pairs` lie within OVERLAP, how many `points` are in one, and the
## `closest` distance in voxels where it is under REACH. Only what is that near the other's box is looked at.
static func approach(points: Array, centres: Array) -> Dictionary:
	var out := {"pairs": 0, "points": 0, "closest": INF}
	var grid := {}
	var near := _within(centres, points)
	for at: Vector3 in near:
		(grid.get_or_add(Vector3i((at / REACH).floor()), []) as Array).append(at)
	for at: Vector3 in _within(points, near):
		var key := Vector3i((at / REACH).floor())
		var pairs := 0
		for x in range(-1, 2):
			for y in range(-1, 2):
				for z in range(-1, 2):
					var cell := key + Vector3i(x, y, z)
					if grid.has(cell):
						for other: Vector3 in grid[cell]:
							var gap := other.distance_to(at)
							out.closest = minf(out.closest, gap / VOXEL)
							if gap < OVERLAP:
								pairs += 1
		out.pairs += pairs
		out.points += mini(pairs, 1)
	return out


## Those of `points` that may be within REACH of one of `others`.
static func _within(points: Array, others: Array) -> Array:
	if others.is_empty():
		return []
	var box := AABB(others[0], Vector3.ZERO)
	for at: Vector3 in others:
		box = box.expand(at)
	box = box.grow(REACH + VOXEL * 0.1)
	return points.filter(func(at: Vector3) -> bool: return box.has_point(at))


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
				var cell := key + Vector3i(x, y, z)
				if grid.has(cell):
					for other: Vector3 in grid[cell]:
						if other.distance_to(at) < OVERLAP:
							out += 1
	return out
