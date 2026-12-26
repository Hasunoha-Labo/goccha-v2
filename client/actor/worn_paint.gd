extends RefCounted
## The paint of a surface in which several colours of one finish lie (look_surfaces.gd): that of the floor
## model (ItemLook.mesh), its colours as rows of a picture. So one item looks the same on the floor and on
## the body, in every material and broken, and its colours cost one surface.

const BrokenLook := preload("res://explore/broken_look.gd")
const ItemLook := preload("res://explore/item_look.gd")
const LookSurfaces := preload("res://actor/look_surfaces.gd")

static var _mixed: Dictionary[String, StandardMaterial3D] = {}


## The paint of the colours `names` of the floor model `model` made of `material`, "" for one its observer does
## not know.
static func of(model: String, names: PackedStringArray, material: String, broken: bool) -> StandardMaterial3D:
	var key := "%s/%s/%s/%s" % [model, ",".join(names), material, broken]
	if not _mixed.has(key):
		var paints: Array[StandardMaterial3D] = []
		for name in names:
			var paint := named(name, ItemLook.mesh(model, material))
			paints.append(BrokenLook.on_body(paint) if broken else paint)
		_mixed[key] = _together(paints)
	return _mixed[key]


static func named(name: String, from: Mesh) -> StandardMaterial3D:
	for surface in from.get_surface_count():
		var material := from.surface_get_material(surface)
		if material != null and material.resource_name in [name, "vox_" + name]:
			return material
	push_error("WornPaint: no material %s" % name)
	return null


static func _together(paints: Array[StandardMaterial3D]) -> StandardMaterial3D:
	var first := paints[0]
	if paints.size() == 1 and first.albedo_texture == null:
		return first
	var out: StandardMaterial3D = first.duplicate()
	out.albedo_color = Color.WHITE
	out.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	out.texture_repeat = false
	if first.albedo_texture != null:
		out.albedo_texture = _cracked(paints)
	else:
		out.albedo_texture = _rows(paints.map(func(paint: StandardMaterial3D) -> Color: return paint.albedo_color))
	if first.emission_enabled:
		out.emission_texture = _rows(paints.map(func(paint: StandardMaterial3D) -> Color: return paint.emission))
		out.emission = Color.BLACK
	return out


## A texel a colour, exactly as a material holds it.
static func _rows(colours: Array) -> ImageTexture:
	var image := Image.create_empty(1, colours.size(), false, Image.FORMAT_RGBAF)
	for row in colours.size():
		image.set_pixel(0, row, colours[row])
	return ImageTexture.create_from_image(image)


## The cracks of each colour, side by side as many times as a face may reach over.
static func _cracked(paints: Array[StandardMaterial3D]) -> ImageTexture:
	var side := BrokenLook.TILE * LookSurfaces.ROW_TILES
	var image := Image.create_empty(side, side * paints.size(), false, Image.FORMAT_RGBA8)
	for row in paints.size():
		var tile := paints[row].albedo_texture.get_image()
		for i in LookSurfaces.ROW_TILES ** 2:
			@warning_ignore("integer_division")
			var at := Vector2i(i % LookSurfaces.ROW_TILES, i / LookSurfaces.ROW_TILES) * BrokenLook.TILE
			image.blit_rect(tile, Rect2i(Vector2i.ZERO, tile.get_size()), at + Vector2i(0, side * row))
	return ImageTexture.create_from_image(image)
