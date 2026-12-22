extends RefCounted
## Ported from goccha ba6af630 src/view/ui_fonts.gd; only res:// paths differ.

const BODY := "res://assets/MPLUSRounded1c-Medium.ttf"
const BOLD := "res://assets/v1/fonts/MPLUSRounded1c-Bold.ttf"
const DISPLAY := "res://assets/v1/fonts/PixelMplus12-Regular.ttf"
const SECTION := "res://assets/v1/fonts/JF-Dot-Shinonome14.ttf"
const EMPHASIS := "res://assets/v1/fonts/JF-Dot-Shinonome16B.ttf"

static var _faces: Dictionary[String, Font] = {}


static func face(path: String) -> Font:
	if not _faces.has(path):
		_faces[path] = _load_face(path)
	return _faces[path]


static func _load_face(path: String) -> Font:
	var file: FontFile
	if FileAccess.file_exists(path):
		file = FontFile.new()
		if file.load_dynamic_font(path) != OK:
			push_error("Cannot read UI font: " + path)
			return ThemeDB.fallback_font
	else:
		file = load(path) as FontFile
		if file == null:
			push_error("Missing UI font: " + path)
			return ThemeDB.fallback_font
	file.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_DISABLED
	if path != BODY and path != BOLD:
		file.antialiasing = TextServer.FONT_ANTIALIASING_NONE
		file.hinting = TextServer.HINTING_NONE
		return file
	file.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	file.hinting = TextServer.HINTING_LIGHT
	var rounded := FontVariation.new()
	rounded.base_font = file
	rounded.fallbacks = [face(SECTION)]
	rounded.spacing_top = -2
	rounded.spacing_bottom = -2
	return rounded
