extends RefCounted
## Everything the exploration scene shows now, as text by the place it has in the tree: the paints
## of every mesh, the picture of every icon, and every word with its colour. The land is left out.

const Previews := preload("res://explore/inventory/item_previews.gd")
const LAND := ["Terrain", "Land"]


static func read(view: Node) -> Dictionary[String, String]:
	var pictures := {}
	for previews: Node in view.find_children("*", "Node", true, false):
		if previews is Previews:
			for key: Array in previews._textures:
				pictures[previews._textures[key]] = "%s %s" % [paints(key[0]), key[1]]
	var shown: Dictionary[String, String] = {}
	_read(view, "", pictures, shown)
	return shown


static func _read(node: Node, path: String, pictures: Dictionary, shown: Dictionary[String, String]) -> void:
	# The pages the pictures are cut from are not on the screen themselves.
	if node is Previews or ((node is CanvasItem or node is Node3D) and not node.visible):
		return
	var told := ""
	if node is MeshInstance3D and node.mesh != null:
		told = "%s %s %s" % [node.mesh.get_aabb().size, paints(node.mesh, node), node.material_overlay != null]
	elif (node is Label or node is Button) and node.text != "":
		told = "%s %s" % [node.text, node.get_theme_color("font_color").to_html()]
	if node is TextureRect:
		told = _picture(node.texture, pictures)
	elif node is Button and node.icon != null:
		told += " " + _picture(node.icon, pictures)
	if node is Control and node.tooltip_text != "":
		told += " " + node.tooltip_text
	if told != "":
		shown[path] = told
	for child: Node in node.get_children(true):
		if not child.name in LAND:
			var called := str(child.name)
			_read(child, "%s/%s" % [path, child.get_index(true) if called.begins_with("@") else called], pictures, shown)


static func _picture(texture: Texture2D, pictures: Dictionary) -> String:
	return "none" if texture == null else pictures.get(texture, texture.resource_path)


## The paints of a mesh, or of `drawn` that draws it with paints of its own over them.
static func paints(mesh: Mesh, drawn: MeshInstance3D = null) -> String:
	var told := PackedStringArray()
	for surface in mesh.get_surface_count():
		var paint := drawn.get_active_material(surface) if drawn != null else mesh.surface_get_material(surface)
		if paint is StandardMaterial3D:
			told.append("%s,%.2f,%.2f,%d,%s" % [_colours(paint.albedo_color, paint.albedo_texture), paint.metallic, paint.roughness, paint.specular_mode,
					"%s*%.2f" % [_colours(paint.emission, paint.emission_texture), paint.emission_energy_multiplier] if paint.emission_enabled else "-"])
		else:
			told.append("none" if paint == null else paint.get_class())
	return " ".join(told)


## A colour and those of the picture over it: each row of a palette (worn_paint.gd), of another picture what tells it.
static func _colours(colour: Color, picture: Texture2D) -> String:
	if picture == null:
		return colour.to_html()
	var image := picture.get_image()
	if image.get_width() > 1:
		return "%s@%x" % [colour.to_html(), hash(image.get_data())]
	return "+".join(range(image.get_height()).map(func(row: int) -> String: return image.get_pixel(0, row).to_html()))


## Where two screens differ, a place only one of them has included.
static func apart(one: Dictionary[String, String], other: Dictionary[String, String]) -> PackedStringArray:
	var places := PackedStringArray()
	for place: String in one.merged(other):
		if one.get(place, "") != other.get(place, ""):
			places.append(place)
	return places
