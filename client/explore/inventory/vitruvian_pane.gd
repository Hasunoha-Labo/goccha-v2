extends Control
## 鞄右ページ：1/2 整数縮小（264×272）の細ボクセル浮き彫りウィトルウィウス人体図を中央に据え、
## 装備部位を 44×44 枠で解剖順に囲む。平常時は引き出し線を引かず、ホバー・選択・ドラッグの
## 瞬間だけ人体図の該当部位を真鍮で直接発光させ、4 隅の角括弧で焦点を結ぶ。
## v1 src/view/inventory_vitruvian_pane.gd（ba6af630）を移した。v1 の人型 11 部位のうち、
## v2 の観測が名前を持つ部位（手・胴・頭）だけを v1 と同じ位置に置く。架空の部位は作らない。

const Contract := preload("bag_rows.gd")
const Durability := preload("durability_gauge.gd")
const Items := preload("item_text.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")

const PANE_SIZE := Vector2(376.0, 380.0)
const SOCKET := 44.0
const LABEL_H := 14.0
const LABEL_GAP := 2.0
const LABEL_W := 56.0
const RELIEF_W := 264.0
const RELIEF_H := 272.0
const RELIEF_TOP := 50.0
const SOCKET_INSET := 4.0
## 枠の下端に敷く耐久の細い帯。
const GAUGE_H := 6.0
const NATIVE_TINT := Color("e4d2b4")
const FOCUS_BRASS := Color("f2d492")
const FOCUS_GLOW := Color("ffeaa8")
const DRAG_OK_RIM := Color("76d880")
const DRAG_OK_HI := Color("d8ffe0")
const TRACK_BG := Color(0.07, 0.047, 0.035, 0.36)
const TRACK_RIM := Color("453125")

## 観測の部位名 → v1 の人型部位（位置・名前・空き枠の影絵・発光領域）。
## 装備できる品の説明は v1 BodyPartView.hint と UiStyle.SLOT_LABELS の文言。
## 着けられる部位（#156 は右手と胴）だけを置く。頭の品は観測にあっても着けられないので欄を作らない。
const SLOTS := {
	"hand": {"x": 6.0, "y": 134.0, "label": "右手", "sil": "rhand", "region": "weapon", "accepts": "武器"},
	"body": {"x": 326.0, "y": 68.0, "label": "胴", "sil": "body", "region": "body", "accepts": "胴"},
}
## 264×272 人体図内の部位矩形（角括弧の枠と人体図逆引きホバーに使う）。
const REGION_RECTS := {
	"body": Rect2(110, 94, 44, 56),
	"weapon": Rect2(28, 92, 18, 20),
}
## 人体図上をホバーしたときのヒット判定順（小さい部位を優先）。
const HIT_ORDER := ["hand", "body"]

## 部位名 → {box, label, sil, region, row}
var sockets: Dictionary = {}
## 選択中の品の部位を枠と人体図で示す。
var selected_slot := ""
## 品の絵。外見キー → Texture2D（無ければ null）。
var icon_for: Callable

var _backdrop: _TrackBackdrop
var _relief: TextureRect
var _region_glow: TextureRect
var _sockets_host: Control
var _focus_overlay: _FocusOverlay
var _drop_overlay: _DropOverlay
var _socket_nodes: Dictionary = {}
var _hovered_slot := ""
var _relief_hover_slot := ""

signal socket_input(event: InputEvent, slot: String, row: Contract.Row)


class _TrackBackdrop:
	extends Control
	## 左右の腕系の枠を束ねる薄い彫り込み溝を描く背景層。

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var rr := Rect2(1.0, 116.0, 54.0, 190.0)
		var rl := Rect2(321.0, 116.0, 54.0, 190.0)
		draw_rect(rr, TRACK_BG)
		draw_rect(rr, TRACK_RIM, false, 1.0)
		draw_rect(rl, TRACK_BG)
		draw_rect(rl, TRACK_RIM, false, 1.0)


class _FocusOverlay:
	extends Control
	## ホバー／選択／ドラッグ先ソケットの強調枠と、人体図の該当部位を囲む 4 隅の角括弧を描く。

	const DARK := Color("140d09")

	var socket_box := Rect2()
	var region_box := Rect2()
	var accent := FOCUS_BRASS
	var active := false

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_focus(s_box: Rect2, r_box: Rect2, col: Color) -> void:
		socket_box = s_box
		region_box = r_box
		accent = col
		active = true
		queue_redraw()

	func clear_focus() -> void:
		if active:
			active = false
			queue_redraw()

	func _draw() -> void:
		if not active:
			return
		if socket_box.has_area():
			draw_rect(socket_box.grow(1.0), DARK, false, 1.0)
			draw_rect(socket_box, accent, false, 2.0)
		if region_box.has_area():
			_draw_brackets(region_box.grow(4.0))

	func _draw_brackets(r: Rect2) -> void:
		var arm := maxf(4.0, minf(7.0, floorf(minf(r.size.x, r.size.y) * 0.4)))
		var corners := [
			[Vector2(r.position.x, r.position.y + arm), r.position, Vector2(r.position.x + arm, r.position.y)],
			[Vector2(r.end.x - arm, r.position.y), Vector2(r.end.x, r.position.y), Vector2(r.end.x, r.position.y + arm)],
			[Vector2(r.position.x, r.end.y - arm), Vector2(r.position.x, r.end.y), Vector2(r.position.x + arm, r.end.y)],
			[Vector2(r.end.x - arm, r.end.y), r.end, Vector2(r.end.x, r.end.y - arm)],
		]
		for pts: Array in corners:
			var poly := PackedVector2Array(pts)
			draw_polyline(poly, DARK, 4.0)
			draw_polyline(poly, accent, 2.0)


class _DropOverlay:
	extends Control
	## ドラッグ中、品の部位に合うソケットだけを緑で迎える（着けられるかは Rust が答える）。

	const READY_FILL := Color(0.24, 0.84, 0.46, 0.16)
	const ACTIVE_OK_FILL := Color(0.24, 0.86, 0.46, 0.28)

	var boxes: Dictionary = {}
	var target := ""
	var active_slot := ""

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		if target == "" or not boxes.has(target):
			return
		var box: Rect2 = boxes[target]
		var hot := active_slot == target
		draw_rect(box.grow(-1.0), ACTIVE_OK_FILL if hot else READY_FILL)
		draw_rect(box, DRAG_OK_HI if hot else DRAG_OK_RIM, false, 2.0)


func _init() -> void:
	custom_minimum_size = PANE_SIZE
	size = PANE_SIZE
	mouse_filter = Control.MOUSE_FILTER_PASS
	mouse_exited.connect(_on_pane_mouse_exited)
	_backdrop = _TrackBackdrop.new()
	UiStyle.fill_parent(_backdrop)
	add_child(_backdrop)
	_relief = UiStyle.voxel_icon("vit_base", relief_rect().size)
	_relief.name = "Relief_base"
	_relief.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	UiStyle.place(_relief, relief_rect())
	add_child(_relief)
	_region_glow = UiStyle.fixed_icon(null, relief_rect().size)
	_region_glow.name = "RegionGlow"
	_region_glow.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	UiStyle.place(_region_glow, relief_rect())
	_region_glow.visible = false
	add_child(_region_glow)
	_sockets_host = Control.new()
	_sockets_host.mouse_filter = Control.MOUSE_FILTER_PASS
	UiStyle.fill_parent(_sockets_host)
	add_child(_sockets_host)
	_focus_overlay = _FocusOverlay.new()
	UiStyle.fill_parent(_focus_overlay)
	add_child(_focus_overlay)
	_drop_overlay = _DropOverlay.new()
	UiStyle.fill_parent(_drop_overlay)
	add_child(_drop_overlay)


## 浮き彫りの矩形。元絵 528×544 のちょうど 1/2（264×272）で滲みゼロ表示する。
static func relief_rect() -> Rect2:
	return Rect2(floorf((PANE_SIZE.x - RELIEF_W) * 0.5), RELIEF_TOP, RELIEF_W, RELIEF_H)


static func region_rect_in_pane(region_key: String) -> Rect2:
	var local: Rect2 = REGION_RECTS.get(region_key, Rect2())
	if not local.has_area():
		return Rect2()
	return Rect2(relief_rect().position + local.position, local.size)


func refresh(bag: Contract.Bag) -> void:
	UiStyle.clear_children(_sockets_host)
	_socket_nodes.clear()
	sockets.clear()
	_hovered_slot = ""
	_relief_hover_slot = ""
	for pair: Array in [[Vector2(0.0, 34.0), "右半身"], [Vector2(320.0, 34.0), "左半身"]]:
		var lbl := UiStyle.clipped_label(str(pair[1]), Color(0.75, 0.66, 0.56, 0.72), 9, false, HORIZONTAL_ALIGNMENT_CENTER)
		_sockets_host.add_child(lbl)
		UiStyle.place(lbl, Rect2(pair[0], Vector2(LABEL_W, 13.0)))
	for slot: String in SLOTS:
		var spec: Dictionary = SLOTS[slot]
		var box := Rect2(spec.x, spec.y, SOCKET, SOCKET)
		var lx := clampf(box.position.x + floorf((SOCKET - LABEL_W) * 0.5), 0.0, PANE_SIZE.x - LABEL_W)
		sockets[slot] = {"box": box, "label": Rect2(lx, box.position.y - LABEL_GAP - LABEL_H, LABEL_W, LABEL_H)}
		_spawn_socket(slot, spec, bag.worn(slot))
	_drop_overlay.boxes = {}
	for slot: String in sockets:
		_drop_overlay.boxes[slot] = sockets[slot].box
	_refresh_focus()


func socket_node(slot: String) -> Control:
	return _socket_nodes.get(slot, {}).get("pit")


## グローバル座標から、ソケット矩形→浮き彫り部位の順で該当する部位名を返す。
func hit_test_slot_at_global(global_pos: Vector2) -> String:
	for slot: String in _socket_nodes:
		var pit: Control = _socket_nodes[slot].pit
		if pit.is_visible_in_tree() and pit.get_global_rect().has_point(global_pos):
			return slot
	if not is_visible_in_tree():
		return ""
	var local_pos := get_global_transform_with_canvas().affine_inverse() * global_pos
	if Rect2(Vector2.ZERO, size).has_point(local_pos):
		return _hit_test_relief(local_pos)
	return ""


## ドラッグ中の品が向かえる部位（品の部位）と、ポインタの下の部位。
func set_drop_highlight(target_slot: String, active_slot: String) -> void:
	_drop_overlay.target = target_slot
	_drop_overlay.active_slot = active_slot
	_drop_overlay.queue_redraw()
	for slot: String in _socket_nodes:
		var alpha := 1.0 if slot == target_slot else 0.38
		_socket_nodes[slot].pit.modulate = Color(1.0, 1.0, 1.0, alpha)
		_socket_nodes[slot].caption.modulate = Color(1.0, 1.0, 1.0, alpha)
	if active_slot != "" and active_slot == target_slot:
		_show_region_focus(active_slot, DRAG_OK_RIM, false)
	else:
		_region_glow.visible = false
		_focus_overlay.clear_focus()


func clear_drop_highlight() -> void:
	if _drop_overlay.target == "":
		return
	_drop_overlay.target = ""
	_drop_overlay.active_slot = ""
	_drop_overlay.queue_redraw()
	for slot: String in _socket_nodes:
		_socket_nodes[slot].pit.modulate = Color.WHITE
		_socket_nodes[slot].caption.modulate = Color.WHITE
	_refresh_focus()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var hit := _hit_test_relief(event.position)
		if hit != _relief_hover_slot:
			_relief_hover_slot = hit
			_refresh_focus()
	elif event is InputEventMouseButton and event.pressed:
		var hit := _hit_test_relief(event.position)
		if hit != "":
			socket_input.emit(event, hit, _socket_nodes[hit].row)
			accept_event()


func _spawn_socket(slot: String, spec: Dictionary, worn: Contract.Row) -> void:
	var socket: Dictionary = sockets[slot]
	var caption := UiStyle.clipped_label(spec.label, NATIVE_TINT, 10, true, HORIZONTAL_ALIGNMENT_CENTER)
	caption.add_theme_constant_override("outline_size", 2)
	_sockets_host.add_child(caption)
	UiStyle.place(caption, socket.label)
	var pit := Panel.new()
	pit.name = "Socket_" + slot
	pit.mouse_filter = Control.MOUSE_FILTER_STOP
	pit.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	pit.add_theme_stylebox_override("panel", UiStyle.voxel_box("socket_pit", 8, 3, 3))
	_sockets_host.add_child(pit)
	UiStyle.place(pit, socket.box)
	if worn != null:
		var tex: Texture2D = icon_for.call(worn.look, worn.material, worn.slot, worn.broken) if icon_for.is_valid() and worn.look != "" else null
		if tex != null:
			var icon := UiStyle.fixed_icon(tex)
			UiStyle.fill_parent(icon, SOCKET_INSET)
			pit.add_child(icon)
		else:
			# 絵の無い品は v1 の空き枠の影絵ではなく、品の名前を枠に彫る。
			var name_lbl := UiStyle.clipped_label(worn.name, Items.ink(worn, UiStyle.WHEAT), 9, true, HORIZONTAL_ALIGNMENT_CENTER)
			name_lbl.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
			name_lbl.clip_text = true
			name_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			UiStyle.fill_parent(name_lbl, 3.0)
			pit.add_child(name_lbl)
		if not worn.durability.is_empty():
			var bar := Durability.gauge(worn.durability, int(GAUGE_H))
			bar.name = "Durability"
			pit.add_child(bar)
			bar.custom_minimum_size.x = 0.0
			UiStyle.place(bar, Rect2(SOCKET_INSET, SOCKET - SOCKET_INSET - GAUGE_H, SOCKET - SOCKET_INSET * 2.0, GAUGE_H))
	else:
		var sil := UiStyle.voxel_icon("sil_" + str(spec.sil), Vector2.ZERO)
		sil.modulate = Color(1.55, 1.42, 1.24, 0.88)
		UiStyle.fill_parent(sil, SOCKET_INSET)
		pit.add_child(sil)
	_socket_nodes[slot] = {"pit": pit, "caption": caption, "row": worn}
	pit.mouse_entered.connect(_on_socket_hover.bind(slot))
	pit.mouse_exited.connect(_on_socket_unhover.bind(slot))
	pit.gui_input.connect(func(event: InputEvent) -> void: socket_input.emit(event, slot, worn))


func _hit_test_relief(local_pos: Vector2) -> String:
	var rr := relief_rect()
	if not rr.has_point(local_pos):
		return ""
	var rel := local_pos - rr.position
	for slot: String in HIT_ORDER:
		var rect: Rect2 = REGION_RECTS.get(SLOTS[slot].region, Rect2())
		if rect.has_point(rel):
			return slot
	return ""


func _on_pane_mouse_exited() -> void:
	if _relief_hover_slot != "":
		_relief_hover_slot = ""
		_refresh_focus()


func _on_socket_hover(slot: String) -> void:
	_hovered_slot = slot
	_refresh_focus()


func _on_socket_unhover(slot: String) -> void:
	if _hovered_slot == slot:
		_hovered_slot = ""
		_refresh_focus()


func _refresh_focus() -> void:
	if _drop_overlay.target != "":
		return
	var focus := _hovered_slot
	if focus == "":
		focus = _relief_hover_slot
	if focus == "":
		focus = selected_slot
	for slot: String in _socket_nodes:
		_socket_nodes[slot].caption.add_theme_color_override("font_color", Color("fff8e2") if slot == focus else NATIVE_TINT)
	if focus == "" or not sockets.has(focus):
		_region_glow.visible = false
		_focus_overlay.clear_focus()
		return
	_show_region_focus(focus, FOCUS_BRASS, true)


func _show_region_focus(slot: String, accent: Color, draw_socket_box: bool) -> void:
	var region: String = SLOTS[slot].region
	var tex := UiStyle.voxel_texture("vit_region_" + region)
	_region_glow.texture = tex
	_region_glow.visible = tex != null
	if _region_glow.visible:
		_region_glow.modulate = FOCUS_GLOW if accent == FOCUS_BRASS else accent
	_focus_overlay.set_focus(sockets[slot].box if draw_socket_box else Rect2(), region_rect_in_pane(region), accent)
