extends RefCounted
## The v1 stone stairs, from v1 97d5acbc assets/models/stairs_up.glb and stairs_down.glb as
## v1 src/view/zone_terrain_chunk_3d.gd placed them: one model fills the cell, about its centre.
## Up keeps v1 src/view/wooden_stairs_3d.gd yaw 0. v1 turned down by PI, its deep end towards
## the south, for v1 src/view/zone_view_3d.gd's overhead view from the south at 76°. From
## v2's 39° quarter view its near curb hid the whole descent. Unturned, the flight goes down
## away from the camera, under the gate's arch.
## Materials follow v1 src/view/model_catalog.gd MAT_SPECS, the colour multiplying the floor
## texture.
## The landing is always known from the descent: its flight stays drawn on the floor that
## owns it, even when the camera is looking away from the character.
## Feet stand on the model's highest face, as v1 src/view/zone_terrain_3d.gd stand_lift.

const MODELS := {
	"up": preload("res://assets/v1/props/stairs_up.glb"),
	"down": preload("res://assets/v1/props/stairs_down.glb"),
}
const YAW := {"up": 0.0, "down": 0.0}
## Where a body can stand on the flight up, about the cell's centre: both soles clear of the
## rails, which begin 0.34 m either side, and on a tread from the first to the last.
const TREADS_UP := AABB(Vector3(-0.24, 0.0, -0.36), Vector3(0.48, 0.03, 0.72))
const STONE := preload("res://assets/v1/terrain/tile_stone_floor.png")
## Mean of v1 tile_dungeon_floor.png over mean of tile_stone_floor.png, per channel.
const DUNGEON_PER_STONE := Color(0.543, 0.663, 0.859)
## v1 MAT_SPECS: colour, roughness. Every face but the void is textured with the v1 floor:
## stone faces with tile_stone_floor, the dungeon floor faces with tile_dungeon_floor, which
## v2 does not carry, so their colour folds in its mean, measured from v1's tile.
const SPECS := {
	"stone": [Color("e2dbd0"), 0.94],
	"stone_light": [Color("f7f0df"), 0.92],
	"stone_dark": [Color("968a84"), 0.96],
	"dungeon": [Color("c4bac8") * DUNGEON_PER_STONE, 0.96],
	"dungeon_dark": [Color("82788a") * DUNGEON_PER_STONE, 0.98],
	"void": [Color("1e1621"), 1.0],
}
## Mean of tile_stone_floor.png, for faces drawn with vertex colour only.
const STONE_MEAN := Color(0.401, 0.374, 0.334)
## A slit narrower than twice this between a flight and its wall or curb is stepped over,
## not into: the foot stands on the lower of the faces either side of it, never on the
## higher, so a rail or curb beside a tread does not lift it.
const FOOT := 0.05
## Along the flight the soles span about this far either side of the body, and the body
## stands on the higher tread they cover, one riser up at most: a wall or curb at the end of
## the flight does not lift it.
const STRIDE := 0.13
const RISER := 0.2

static var _materials := {}
static var _faces := {}


static func create(at: Vector3) -> Node3D:
	var stair := Node3D.new()
	stair.name = "ReturnStair"
	stair.position = at
	var flight := MeshInstance3D.new()
	flight.name = "Flight"
	flight.mesh = textured("up")
	flight.rotation.y = YAW.up
	stair.add_child(flight)
	return stair


## The model's imported mesh: model space, centred on the cell, floor at y = 0.
static func source(kind: String) -> ArrayMesh:
	var scene: Node = MODELS[kind].instantiate()
	var part := scene.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
	var mesh := part.mesh as ArrayMesh
	scene.free()
	return mesh


## The model with v1's textured materials, shared by every copy.
static func textured(kind: String) -> ArrayMesh:
	var mesh := source(kind).duplicate() as ArrayMesh
	for surface in mesh.get_surface_count():
		mesh.surface_set_material(surface, _material(face_name(mesh, surface)))
	return mesh


## v1 names a face by its glTF material.
static func face_name(mesh: Mesh, surface: int) -> String:
	var material := mesh.surface_get_material(surface)
	return material.resource_name.get_slice(".", 0) if material else ""


## v1's colour of a face drawn without texture: its MAT_SPECS colour on the mean of its tile.
static func flat_colour(face: String) -> Color:
	var spec: Array = SPECS.get(face, SPECS.stone)
	var colour: Color = spec[0]
	return colour if face == "void" else colour * STONE_MEAN


static func _material(face: String) -> StandardMaterial3D:
	if not _materials.has(face):
		var spec: Array = SPECS.get(face, SPECS.stone)
		var material := StandardMaterial3D.new()
		material.resource_name = face
		material.albedo_color = spec[0]
		material.roughness = spec[1]
		if face == "void":
			material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		else:
			material.albedo_texture = STONE
			material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		_materials[face] = material
	return _materials[face]


## Where feet stand on a model whose floor centre is `centre`, at world point `foot`: the
## highest upward face under it, or the floor beside the model, out of any slit, then the
## higher tread the soles reach along the flight.
static func stand_height(kind: String, centre: Vector3, foot: Vector3) -> float:
	var turn := Basis(Vector3.UP, -YAW[kind])
	var local := turn * (foot - centre)
	var at := Vector2(local.x, local.z)
	var top := surface(kind, at)
	for side: Vector2 in [Vector2(FOOT, 0), Vector2(0, FOOT)]:
		top = maxf(top, minf(surface(kind, at + side), surface(kind, at - side)))
	var stand := top
	for along: float in [STRIDE, -STRIDE]:
		var tread := surface(kind, at + Vector2(0, along))
		if tread <= top + RISER:
			stand = maxf(stand, tread)
	return centre.y + stand


## The highest upward face over model point `xz`; 0 off the model, as for the floor around it.
static func surface(kind: String, xz: Vector2) -> float:
	if not _faces.has(kind):
		_faces[kind] = source(kind).get_faces()
	var faces: PackedVector3Array = _faces[kind]
	var top := -INF
	var probe := Vector3(xz.x, 8.0, xz.y)
	for i in range(0, faces.size(), 3):
		var hit: Variant = Geometry3D.ray_intersects_triangle(probe, Vector3.DOWN, faces[i], faces[i + 1], faces[i + 2])
		if hit != null:
			top = maxf(top, (hit as Vector3).y)
	return top if top > -INF else 0.0
