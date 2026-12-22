extends RefCounted
## The surface of a broken piece, whose shape is broken_shape.gd's, over the colours of whatever it is made of (#120, owner: 「身に着けたまま、
## 壊れて見せる」): all of it dull and ashen, and its hard parts split by cracks with a pale
## chipped edge. The dark core shows on a light material and the pale edge on a dark one, so that
## obsidian, dark by nature, still tells whole from broken.

## A texel in metres: the voxel of the bodies, so that a crack still shows from the usual view.
const TEXEL := 1.0 / 32.0
## What every colour fades towards, and how far: a light piece darkens and a dark one turns ashen.
const ASH := Color("4a443f")
const FADE := 0.35
const CORE := Color("0d0a09")
const CHIP := Color("c9bda9")
const CHIP_SHARE := 0.75
## The cracks, "#" the core and "+" the chipped edge; they run across a blade and round a chest, and
## go on where the pattern repeats.
const CRACKS: Array[String] = [
	"................",
	"...........++...",
	"++........+##+..",
	"##+......+#..#++",
	"..#+....+#....##",
	"...#++++#.......",
	"....####........",
	".....+#.........",
	"......#.........",
	"................",
	"................",
	"................",
	"................",
	"................",
	"................",
	"................",
]
const TILE := 16

static var _pictures: Dictionary[Color, ImageTexture] = {}
static var _broken: Dictionary[Material, StandardMaterial3D] = {}
static var _on_body: Dictionary[Material, StandardMaterial3D] = {}


## `whole`, a painted item's material, as it looks once the item is broken.
static func of(whole: StandardMaterial3D) -> StandardMaterial3D:
	if not _broken.has(whole):
		var paint: StandardMaterial3D = whole.duplicate()
		paint.emission_enabled = false
		paint.metallic = 0.0
		paint.metallic_specular = 0.05
		paint.roughness = 1.0
		paint.albedo_color = _worn(whole.albedo_color)
		if paint.resource_name.begins_with("mat_"):
			paint.albedo_texture = _cracked(whole.albedo_color)
			paint.albedo_color = Color.WHITE
			paint.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
			paint.uv1_triplanar = true
			paint.uv1_scale = Vector3.ONE / (TEXEL * TILE)
		_broken[whole] = paint
	return _broken[whole]


## The same for a mesh that moves with bones: the pattern goes by the mesh's own UVs, for in space it
## would slide over the moving body.
static func on_body(whole: StandardMaterial3D) -> StandardMaterial3D:
	if not _on_body.has(whole):
		var paint: StandardMaterial3D = of(whole).duplicate()
		paint.uv1_triplanar = false
		paint.uv1_scale = Vector3.ONE
		_on_body[whole] = paint
	return _on_body[whole]


## The UV of a point, in metres, of a face across `axis`.
static func uv(at: Vector3, axis: int) -> Vector2:
	var flat := Vector2(at.z, -at.y) if axis == 0 else Vector2(at.x, at.z) if axis == 1 else Vector2(at.x, -at.y)
	return flat / (TEXEL * TILE)


static func _worn(colour: Color) -> Color:
	return Color(colour.lerp(ASH, FADE), colour.a)


static func _cracked(colour: Color) -> ImageTexture:
	if not _pictures.has(colour):
		var image := Image.create_empty(TILE, TILE, false, Image.FORMAT_RGBA8)
		var ground := _worn(colour)
		image.fill(ground)
		for y in TILE:
			for x in TILE:
				if CRACKS[y][x] != ".":
					image.set_pixel(x, y, CORE if CRACKS[y][x] == "#" else ground.lerp(CHIP, CHIP_SHARE))
		_pictures[colour] = ImageTexture.create_from_image(image)
	return _pictures[colour]
