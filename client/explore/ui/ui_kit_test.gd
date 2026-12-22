extends SceneTree
## The shared v1 UI kit loads the original art and fonts through the same calls v1 made:
## every sliced frame and button state finds its sprite at its recorded size, icons keep
## nearest sampling, and each font face resolves to its own file with v1's settings. The gauge's
## threshold label names the exact tenth of a percent and its mark stays inside the gauge.

const UiStyle := preload("res://explore/ui/ui_style.gd")
const Widgets := preload("res://explore/ui/wave2_widgets.gd")
const Gauge := preload("res://explore/ui/ui_voxel_gauge.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
const ART := "res://assets/v1/ui_voxel/"
## Original sizes of a few sprites whose look the HUD and the inventory depend on.
const SIZES := {
	"emblem_heart": Vector2i(36, 40),
	"hud_panel_clean": Vector2i(184, 112),
	"folio_frame": Vector2i(888, 476),
	"popup_frame": Vector2i(124, 92),
}
## Button states the inventory and the HUD switch between; each has its own sprite.
const STATES := [
	"btn_slab", "btn_slab_hover", "btn_slab_pressed", "btn_slab_disabled", "btn_slab_brass",
	"btn_slab_stone", "btn_slab_stone_hover", "btn_close", "btn_close_hover", "btn_close_pressed",
]

var _root: Control


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_root = Control.new()
	root.add_child(_root)
	await Runner.run(self, [_every_sprite, _sliced_frames, _buttons, _fonts, _icons, _threshold_label],
			func() -> void: _root.free(),
			func(count: int) -> String: return "ui kit: %d cases" % count)


func _every_sprite() -> String:
	var names := Array(DirAccess.get_files_at(ART)).filter(func(n: String) -> bool: return n.ends_with(".png"))
	if names.size() != 165:
		return "expected the 165 original sprites, found %d" % names.size()
	for file: String in names:
		var tex := UiStyle.voxel_texture(file.get_basename())
		if tex == null or tex.get_width() == 0:
			return "cannot draw %s" % file
	for sprite: String in SIZES:
		var size := Vector2i(UiStyle.voxel_texture(sprite).get_size())
		if size != SIZES[sprite]:
			return "%s is %s, not %s" % [sprite, size, SIZES[sprite]]
	return ""


func _sliced_frames() -> String:
	for sprite: String in Widgets.SLICE_MARGINS:
		var box := Widgets.frame_box(sprite)
		if not box is StyleBoxTexture or (box as StyleBoxTexture).texture == null:
			return "%s falls back to a plain box" % sprite
		var margins: Vector4i = Widgets.SLICE_MARGINS[sprite]
		var tiled := box as StyleBoxTexture
		if Vector4i(tiled.texture_margin_left, tiled.texture_margin_top, tiled.texture_margin_right,
				tiled.texture_margin_bottom) != margins:
			return "%s lost its slice margins" % sprite
		if tiled.axis_stretch_horizontal != StyleBoxTexture.AXIS_STRETCH_MODE_TILE:
			return "%s stretches its border pixels" % sprite
	var padded := Widgets.frame_box("hud_panel_clean", Vector4i(16, 14, 16, 18))
	if padded.content_margin_top != 14 or padded.content_margin_bottom != 18:
		return "a padding override was ignored"
	return ""


func _buttons() -> String:
	for sprite: String in STATES:
		if UiStyle.voxel_texture(sprite) == null:
			return "missing button state %s" % sprite
	var button := Widgets.style_compact_slab(Button.new())
	_root.add_child(button)
	for state: String in ["normal", "hover", "pressed", "disabled"]:
		var box := button.get_theme_stylebox(state) as StyleBoxTexture
		if box == null or box.texture == null or box.region_rect != Rect2(0, 3, box.texture.get_width(), 26):
			return "compact slab %s is not the trimmed v1 sprite" % state
	var close := Widgets.voxel_close_button(func() -> void: pass)
	_root.add_child(close)
	if close.name != "CloseButton" or close.text != "":
		return "the close button gained a caption"
	if (close.get_theme_stylebox("hover") as StyleBoxTexture).texture != UiStyle.voxel_texture("btn_close_hover"):
		return "the close button hover state is not its own sprite"
	return ""


func _fonts() -> String:
	var faces := {}
	for path: String in [UiStyle.Fonts.BODY, UiStyle.Fonts.BOLD, UiStyle.Fonts.DISPLAY,
			UiStyle.Fonts.SECTION, UiStyle.Fonts.EMPHASIS]:
		var face := UiStyle.Fonts.face(path)
		if face == ThemeDB.fallback_font:
			return "font %s did not load" % path
		faces[path] = face
	var body := faces[UiStyle.Fonts.BODY] as FontVariation
	if body == null or body.fallbacks != [faces[UiStyle.Fonts.SECTION]]:
		return "the rounded body face lost its dot-font fallback"
	if (body.base_font as FontFile).antialiasing != TextServer.FONT_ANTIALIASING_GRAY:
		return "the rounded body face is not grey antialiased"
	for path: String in [UiStyle.Fonts.DISPLAY, UiStyle.Fonts.SECTION, UiStyle.Fonts.EMPHASIS]:
		var dots := faces[path] as FontFile
		if dots == null or dots.antialiasing != TextServer.FONT_ANTIALIASING_NONE:
			return "dot font %s is smoothed" % path
	return ""


func _icons() -> String:
	var icon := UiStyle.voxel_icon("emblem_heart", Vector2(14, 14))
	_root.add_child(icon)
	if icon.texture_filter != CanvasItem.TEXTURE_FILTER_NEAREST or icon.custom_minimum_size != Vector2(14, 14):
		return "voxel icons are not drawn nearest at their box size"
	var mule := UiStyle.icon_texture("perk_pack_mule")
	if mule == null or mule.get_size() != Vector2(128, 128):
		return "the pack mule perk icon is missing"
	var gauge := Gauge.new(Color("bc3b32"), 14)
	if gauge.custom_minimum_size != Vector2(48, 14) or gauge.texture_filter != CanvasItem.TEXTURE_FILTER_NEAREST:
		return "the gauge lost its v1 size or sampling"
	gauge.free()
	return ""


func _threshold_label() -> String:
	var gauge := Gauge.new(Color("49a854"), 14)
	gauge.size = Vector2(176, 14)
	var labels := {1: "0.1%", 10: "1%", 400: "40%", 845: "84.5%", 850: "85%", 855: "85.5%",
			859: "85.9%", 990: "99%", 994: "99.4%", 995: "99.5%", 999: "99.9%"}
	var failure := ""
	for permille: int in labels:
		gauge.threshold_ratio = permille / 1000.0
		if gauge.threshold_text() != labels[permille]:
			failure = "%d permille reads %s" % [permille, gauge.threshold_text()]
	# Every whole permille marks a place inside the frame and reads back as itself.
	for permille in range(1, 1000):
		gauge.threshold_ratio = permille / 1000.0
		if gauge.threshold_x() < 1.0 or gauge.threshold_x() >= gauge.size.x - 1.0:
			failure = "%d permille is marked at %s" % [permille, gauge.threshold_x()]
		if roundi(gauge.threshold_text().trim_suffix("%").to_float() * 10.0) != permille:
			failure = "%d permille reads %s" % [permille, gauge.threshold_text()]
	# No rule falls between permilles, but a ratio there still never reads as 0% or 100%.
	for edge: Array in [[0.0001, "0.1%"], [0.9999, "99.9%"], [-1.0, ""], [0.0, ""], [1.0, ""], [1.2, ""]]:
		gauge.threshold_ratio = edge[0]
		if gauge.threshold_text() != edge[1]:
			failure = "a ratio of %s reads \"%s\"" % [edge[0], gauge.threshold_text()]
		if edge[1] == "" and gauge.threshold_x() != -1.0:
			failure = "a ratio of %s is marked at %s" % [edge[0], gauge.threshold_x()]
	gauge.free()
	return failure
