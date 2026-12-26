extends SubViewportContainer
## 物理 3D アタッシェケース（鞄）のトレイ本体と実物の 3D ボクセル品物を
## 同一 3D 空間・狭視野遠近法カメラ・実影付きで描画する層。
## 床面（z = 0）で 1 マス = ワールド 1.0m = CELL_PX ピクセルを厳密に保つ。
## v1 src/view/bag_tray_3d.gd（ba6af630）を移した。v2 の品は長方形なので形は幅×高さのマスで作り、
## 絵は観測に載る外見キーだけで選ぶ（材質や名前は使わない）。外見キーが空の品は v1 の未鑑定と同じ布包み。

const TrayMesh := preload("bag_tray_mesh.gd")
const Wave2Widgets := preload("res://explore/ui/wave2_widgets.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")

const CELL_PX := int(Wave2Widgets.MAT_CELL_SIZE.x)
const SELECT_WASH := Color(0.95, 0.78, 0.38, 0.12)
const SELECT_RIM := Color("e2b35e")
const HOVER_RIM := Color(0.86, 0.74, 0.54, 0.72)
## 着地予定の枠。配置できるかは Rust が答えるので、画面では緑・赤を決めない。
const PENDING_RIM := Color(0.95, 0.80, 0.48, 0.95)
const UPRIGHT_MIN_Y := 0.12
const CAMERA_FOV := 10.0
## 1 マスは品の定義（content/items/items.json の bag_cell）の一辺と同じ大きさ。品のマス数はその実寸から
## 決まるので（#120）、同じ縮尺で描けば枠に合う。#136 の ItemLook.mesh は #138 の人の背丈に合わせ済みなので、
## ここで人の縮尺を掛け直したり、品ごとに拡大したり厚みを潰したりはしない。
const CELLS_PER_UNIT := 1024.0 / 192.0
const HumanScale := preload("res://explore/human_scale.gd")
const MARGIN_CELLS := 0.26
## マスの枠線に触れないように空ける、四方の余白（マス。約 2 px）。
const INSET := 0.04
## 鞄の真ん中を見る目の位置。
static var BAG_EYE := Vector3(GocchaExplore.BAG_COLUMNS * 0.5, -GocchaExplore.BAG_ROWS * 0.5, GocchaExplore.BAG_ROWS * 0.5 / tan(deg_to_rad(CAMERA_FOV * 0.5)))
const TRAY_SURFACE_Z := 0.012
const SELECTED_Z := 0.06

## 外見キー → Mesh。モデルの無い鍵には null を返す。
var mesh_for: Callable
var _viewport: SubViewport
var _world_root: Node3D
var _key_light: DirectionalLight3D
var _camera: Camera3D
var _case_root: Node3D
var _wells_root: Node3D
var _drop_zone_root: Node3D
var _items_root: Node3D
var _mesh_nodes: Array[Node3D] = []
var _drop_zone_sig := ""
var _frame_dims := Vector2i.ZERO
var _cols := 8
var _rows := 4


## 幅×高さの長方形を v1 のポリオミノ表現（左上からのずれの列）にする。
static func rect_shape(box_size: Vector2i) -> Array:
	var shape: Array = []
	for y in maxi(1, box_size.y):
		for x in maxi(1, box_size.x):
			shape.append(Vector2i(x, y))
	return shape


class Backdrop:
	extends Control
	## アタッシェケースのスエード内張りと格子溝、各品物の型抜き窪みを描く背景層。

	const FLOOR_BG := Color("231813")
	const BORDER_COL := Color("5b412f")
	const RIVET_COL := Color("9f7b4f")
	const GRID_LINE := Color(0.075, 0.048, 0.036, 0.84)
	const INSET_SHADOW := Color(0.0, 0.0, 0.0, 0.38)
	const WELL_FILL := Color(0.075, 0.050, 0.038, 0.62)
	const WELL_DIM_FILL := Color(0.04, 0.03, 0.025, 0.80)
	const WELL_RIM := Color(0.46, 0.34, 0.24, 0.88)
	const WELL_DIM_RIM := Color(0.24, 0.18, 0.14, 0.55)

	var cols := 8
	var rows := 4
	var entries: Array[Dictionary] = []
	var drag_item_id := 0

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var rect := Rect2(Vector2.ZERO, size)
		draw_rect(rect, FLOOR_BG)
		for ry: int in rows:
			var py := float(ry * CELL_PX)
			for rx: int in cols:
				var px := float(rx * CELL_PX)
				draw_line(Vector2(px + 1.0, py + 1.0), Vector2(px + CELL_PX - 1.0, py + 1.0), INSET_SHADOW, 1.0)
				draw_line(Vector2(px + 1.0, py + 1.0), Vector2(px + 1.0, py + CELL_PX - 1.0), INSET_SHADOW, 1.0)
		for cx: int in range(1, cols):
			var gx := float(cx * CELL_PX)
			draw_line(Vector2(gx, 0.0), Vector2(gx, size.y), GRID_LINE, 1.0)
		for cy: int in range(1, rows):
			var gy := float(cy * CELL_PX)
			draw_line(Vector2(0.0, gy), Vector2(size.x, gy), GRID_LINE, 1.0)
		for entry: Dictionary in entries:
			var pid: int = entry["primary_id"]
			if drag_item_id != 0 and pid == drag_item_id:
				continue
			var dimmed: bool = entry["dimmed"]
			var selected: bool = entry["selected"]
			var fill := SELECT_WASH if selected else (WELL_DIM_FILL if dimmed else WELL_FILL)
			var rim := WELL_DIM_RIM if dimmed else WELL_RIM
			draw_polyomino(self, entry["pos"], entry["shape"], fill, rim, 1.5)
		draw_rect(rect, BORDER_COL, false, 2.0)
		for corner: Vector2 in [
			Vector2(4.0, 4.0), Vector2(size.x - 6.0, 4.0),
			Vector2(4.0, size.y - 6.0), Vector2(size.x - 6.0, size.y - 6.0),
		]:
			draw_rect(Rect2(corner, Vector2(2.0, 2.0)), RIVET_COL)

	static func draw_polyomino(
		canvas: CanvasItem, origin: Vector2i, shape: Array, fill: Color, rim: Color, rim_width: float
	) -> void:
		var occupied: Dictionary = {}
		var cells: Array[Vector2i] = []
		for raw_off: Variant in shape:
			if raw_off is Vector2i:
				var c: Vector2i = origin + raw_off
				occupied[c] = true
				cells.append(c)
		for c: Vector2i in cells:
			var tl := Vector2(c.x * CELL_PX, c.y * CELL_PX)
			canvas.draw_rect(Rect2(tl + Vector2(1.0, 1.0), Vector2(CELL_PX - 2.0, CELL_PX - 2.0)), fill)
		for c: Vector2i in cells:
			var x0 := float(c.x * CELL_PX) + 1.0
			var y0 := float(c.y * CELL_PX) + 1.0
			var x1 := float((c.x + 1) * CELL_PX) - 1.0
			var y1 := float((c.y + 1) * CELL_PX) - 1.0
			if not occupied.has(c + Vector2i.UP):
				canvas.draw_line(Vector2(x0, y0), Vector2(x1, y0), rim, rim_width)
			if not occupied.has(c + Vector2i.DOWN):
				canvas.draw_line(Vector2(x0, y1), Vector2(x1, y1), rim, rim_width)
			if not occupied.has(c + Vector2i.LEFT):
				canvas.draw_line(Vector2(x0, y0), Vector2(x0, y1), rim, rim_width)
			if not occupied.has(c + Vector2i.RIGHT):
				canvas.draw_line(Vector2(x1, y0), Vector2(x1, y1), rim, rim_width)


class Overlay:
	extends Control
	## 選択枠・ホバー枠・ドラッグ中の着地予定枠を 3D モデルの上に描く層。

	var entries: Array[Dictionary] = []
	var hovered_id := 0
	var drag_active := false
	var drag_item_id := 0
	var drag_preview: Dictionary = {}

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		for entry: Dictionary in entries:
			var pid: int = entry["primary_id"]
			if drag_active and pid == drag_item_id:
				continue
			if entry["selected"]:
				Backdrop.draw_polyomino(self, entry["pos"], entry["shape"], Color.TRANSPARENT, SELECT_RIM, 2.0)
			elif pid == hovered_id:
				Backdrop.draw_polyomino(self, entry["pos"], entry["shape"], Color.TRANSPARENT, HOVER_RIM, 1.5)
		if drag_active and not drag_preview.is_empty():
			Backdrop.draw_polyomino(
				self, drag_preview["pos"], drag_preview["shape"], Color.TRANSPARENT, PENDING_RIM, 2.0
			)


func setup(item_meshes: Callable, items_only: bool = false) -> void:
	mesh_for = item_meshes
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	stretch = true
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR

	_viewport = SubViewport.new()
	_viewport.own_world_3d = true
	_viewport.transparent_bg = items_only
	_viewport.handle_input_locally = false
	_viewport.msaa_3d = Viewport.MSAA_2X
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(_viewport)

	_world_root = Node3D.new()
	_viewport.add_child(_world_root)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = TrayMesh.SEAM_COLOR
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 0.96
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.84, 0.80, 0.76)
	env.ambient_light_energy = 0.26
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	_world_root.add_child(world_env)

	_key_light = DirectionalLight3D.new()
	_key_light.light_color = Color(1.0, 0.96, 0.89)
	_key_light.light_energy = 0.78
	_key_light.shadow_enabled = true
	_key_light.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	_key_light.shadow_bias = 0.012
	_key_light.shadow_normal_bias = 0.28
	_key_light.shadow_blur = 1.6
	_key_light.transform.basis = Basis.looking_at(Vector3(0.46, -0.48, -0.75).normalized(), Vector3.UP)
	_world_root.add_child(_key_light)

	var rim_light := DirectionalLight3D.new()
	rim_light.light_color = Color(0.68, 0.80, 0.96)
	rim_light.light_energy = 0.20
	rim_light.shadow_enabled = false
	rim_light.transform.basis = Basis.looking_at(Vector3(-0.55, 0.44, -0.70).normalized(), Vector3.UP)
	_world_root.add_child(rim_light)

	_camera = Camera3D.new()
	_camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	_camera.fov = CAMERA_FOV
	_camera.keep_aspect = Camera3D.KEEP_HEIGHT
	_camera.near = 0.5
	_world_root.add_child(_camera)

	_case_root = Node3D.new()
	_case_root.name = "CaseRoot"
	_world_root.add_child(_case_root)
	_wells_root = Node3D.new()
	_wells_root.name = "WellsRoot"
	_world_root.add_child(_wells_root)
	_drop_zone_root = Node3D.new()
	_drop_zone_root.name = "DropZoneRoot"
	_world_root.add_child(_drop_zone_root)
	_items_root = Node3D.new()
	_items_root.name = "ItemsRoot"
	_world_root.add_child(_items_root)

	_sync_dimensions(8, 4)


func _notification(what: int) -> void:
	if (
		_viewport != null
		and (what == NOTIFICATION_RESIZED or (what == NOTIFICATION_VISIBILITY_CHANGED and is_visible_in_tree()))
	):
		_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


func mesh_count() -> int:
	return _mesh_nodes.size()


## render_entries は primary_id・appearance・material・broken・pos・size・shape・dimmed・selected を持つ。
## モデルを描けた品の id を返す（描けない品は呼び出し側が名前を添える）。
## 並んだ品は一つの倍率を共有し、item_scale() だけがそれを縮める。scale を渡すと（持ち上げた品など）その倍率で描く。
var shared_scale := CELLS_PER_UNIT
## カメラから床面までの距離。0 なら行数に合わせた既定の距離。持ち上げた品は並んだ鞄と同じ距離から
## 見る（近いカメラは高さのある部分だけを遠近で大きく見せる）。床面の 1 マス = CELL_PX は画角で保つ。
var view_distance := 0.0


## 今の床面までの距離（持ち上げた品を同じ距離から見るため）。
func camera_distance() -> float:
	return _camera.position.z


func sync_entries(cols: int, rows: int, render_entries: Array[Dictionary], drag_item_id: int = 0, scale := -1.0) -> Array[int]:
	_sync_dimensions(cols, rows)
	shared_scale = scale if scale > 0.0 else CELLS_PER_UNIT
	_clear_node_children(_wells_root)
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	if not _viewport.transparent_bg:
		_wells_root.add_child(TrayMesh.build_grid_and_wells(_cols, _rows, render_entries, drag_item_id))

	_clear_node_children(_items_root)
	_mesh_nodes.clear()
	var drawn: Array[int] = []
	for entry: Dictionary in render_entries:
		var primary_id: int = entry.primary_id
		if drag_item_id != 0 and primary_id == drag_item_id:
			continue
		var dimmed: bool = entry.dimmed
		var pos: Vector2i = entry.pos
		var box_size: Vector2i = entry.size
		var z_lift := SELECTED_Z if entry.selected else 0.0
		var centre := Vector3(float(pos.x) + float(box_size.x) * 0.5, -(float(pos.y) + float(box_size.y) * 0.5), 0.0)
		var appearance: String = entry.appearance
		if appearance == "":
			var parcel := TrayMesh.build_wrapped_parcel(entry.shape, box_size, dimmed)
			parcel.position = centre + Vector3(0.0, 0.0, TRAY_SURFACE_Z + z_lift)
			parcel.scale = Vector3.ONE * parcel_scale(box_size, shared_scale)
			_items_root.add_child(parcel)
			_mesh_nodes.append(parcel)
			drawn.append(primary_id)
			continue
		var mesh: Mesh = mesh_for.call(appearance, entry.material, entry.broken) if mesh_for.is_valid() else null
		if mesh == null:
			continue
		var inst := MeshInstance3D.new()
		inst.mesh = mesh
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		inst.transform = fitted_transform(mesh, box_size, item_scale(mesh, box_size, shared_scale, appearance))
		if dimmed:
			inst.transparency = 0.55
		var pivot := Node3D.new()
		pivot.position = centre + Vector3(0.0, 0.0, z_lift)
		pivot.add_child(inst)
		_items_root.add_child(pivot)
		_place(inst, pivot.position, Vector2(box_size))
		_mesh_nodes.append(inst)
		drawn.append(primary_id)
	return drawn


## 品の見えている形を、その品のマスの中央に置く。立ち上がった部分はトレイの縁へ倒れて見えるので、模型の
## 中心を合わせただけでは縁の品ほど片寄る。マスに収まらない品は縮める。その大きさは鞄のいちばん隅、つまり
## 最も倒れて見える所で決めるので、どこに置いても、手に持っても、ほかの窓でも同じになる。
func _place(inst: MeshInstance3D, centre: Vector3, cells: Vector2) -> void:
	var points := _outline(inst.mesh)
	var corner := Vector3(cells.x * 0.5, -cells.y * 0.5, 0.0)
	var seen := _seen(points, inst.transform, corner, BAG_EYE)
	var room := cells - Vector2.ONE * INSET * 2.0
	var small := minf(1.0, minf(room.x / seen.size.x, room.y / seen.size.y))
	if small < 1.0:
		inst.transform = Transform3D(Basis.from_scale(Vector3.ONE * small), Vector3.ZERO) * inst.transform
	# 高い所ほど床より大きく動いて見えるので、一度では少し行き過ぎる。
	for i in 2:
		seen = _seen(points, inst.transform, centre, _camera.position)
		var off := Vector2(centre.x, -centre.y) - seen.get_center()
		inst.position += Vector3(off.x, -off.y, 0.0)


## 模型の凸包の頂点。見える範囲の端はいつもこのどれかになる。
static var _outlines: Dictionary[Mesh, PackedVector3Array] = {}


static func _outline(mesh: Mesh) -> PackedVector3Array:
	if not _outlines.has(mesh):
		_outlines[mesh] = mesh.create_convex_shape().points
	return _outlines[mesh]


## eye から見て、centre に置いた品が覆う床面の範囲。マスの単位、左上が原点。
static func _seen(points: PackedVector3Array, at: Transform3D, centre: Vector3, eye: Vector3) -> Rect2:
	var low := Vector2.INF
	var high := -Vector2.INF
	for point in points:
		var there := centre + at * point
		var flat := eye + (there - eye) * eye.z / (eye.z - there.z)
		low = low.min(Vector2(flat.x, -flat.y))
		high = high.max(Vector2(flat.x, -flat.y))
	return Rect2(low, high - low)


func show_drop_zone(preview: Dictionary) -> void:
	if preview.is_empty():
		if _drop_zone_sig != "":
			_clear_node_children(_drop_zone_root)
			_drop_zone_sig = ""
			_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		return
	var shape: Array = preview.shape
	var pos: Vector2i = preview.pos
	var signature := str(shape)
	var changed := false
	if signature != _drop_zone_sig:
		_clear_node_children(_drop_zone_root)
		_drop_zone_root.add_child(TrayMesh.build_drop_zone(Vector2i.ZERO, shape, null))
		_drop_zone_sig = signature
		changed = true
	var next_pos := Vector3(float(pos.x), -float(pos.y), 0.0)
	if _drop_zone_root.position != next_pos:
		_drop_zone_root.position = next_pos
		changed = true
	if changed:
		_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


func _sync_dimensions(cols: int, rows: int) -> void:
	_cols = maxi(1, cols)
	_rows = maxi(1, rows)
	var px_size := Vector2(_cols * CELL_PX, _rows * CELL_PX)
	custom_minimum_size = px_size
	size = px_size
	if _camera != null:
		# 行の少ない枠も鞄と同じ距離から見る。近いほど、立ち上がった部分が大きく見えるため。
		var cam_z := (float(maxi(_rows, GocchaExplore.BAG_ROWS)) * 0.5) / tan(deg_to_rad(CAMERA_FOV * 0.5))
		if view_distance > 0.0:
			cam_z = view_distance
		_camera.fov = rad_to_deg(2.0 * atan(float(_rows) * 0.5 / cam_z))
		_camera.position = Vector3(float(_cols) * 0.5, -float(_rows) * 0.5, cam_z)
		var depth := cam_z + 10.0
		_camera.far = maxf(96.0, depth)
		if _key_light != null:
			_key_light.directional_shadow_max_distance = depth
	var dims := Vector2i(_cols, _rows)
	if not _viewport.transparent_bg and _frame_dims != dims:
		_frame_dims = dims
		_clear_node_children(_case_root)
		_case_root.add_child(TrayMesh.build_case_frame(_cols, _rows))
		_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


static func _clear_node_children(node: Node) -> void:
	if node == null:
		return
	for child: Node in node.get_children():
		node.remove_child(child)
		child.free()


## 正体の分からない包みは、どの隠れた品でも #138 の "parcel" の大きさ（登録されていれば）で、
## 並んだ品と同じ倍率に置く。枠より大きくはしない。未登録なら枠いっぱいの v1 の包み。
static func parcel_scale(box_size: Vector2i, scale: float) -> float:
	if not HumanScale.has("parcel"):
		return 1.0
	var longest := float(maxi(box_size.x, box_size.y))
	return minf(1.0, HumanScale.target("parcel") * scale / longest)


## 共有の倍率、ただし枠に収まらないときはその品だけ収まる大きさ。ここで縮むのは、小物を見やすく拡大した分
## （#138）だけ。実寸でもマスから見えてはみ出す品（壊れた鎧など）は _place が収める。
static func item_scale(mesh: Mesh, box_size: Vector2i, scale: float, appearance: String) -> float:
	var real := HumanScale.physical(appearance) / HumanScale.target(appearance) if HumanScale.has(appearance) else 0.0
	return maxf(minf(scale, largest_fit(mesh, box_size)), scale * real)


## 品の長辺が枠の長辺に沿う向き（0 か 90 度、v1 _fitted_mesh_transform）で、その品が枠に収まる最大の倍率。
static func largest_fit(mesh: Mesh, box_size: Vector2i) -> float:
	var best := 0.0
	for rot in 2:
		best = maxf(best, _fit(_oriented(mesh, rot), box_size))
	return best


## 共有の倍率 scale を縦横奥行きに同じく掛け、より余裕のある向きで枠の中央に置く。
## 向きは見た目だけで、鞄の中の位置や寸法は観測のまま使う。
static func fitted_transform(mesh: Mesh, box_size: Vector2i, scale: float) -> Transform3D:
	var rot := 0 if _fit(_oriented(mesh, 0), box_size) >= _fit(_oriented(mesh, 1), box_size) else 1
	var flat := _flat(mesh, rot)
	var oriented: AABB = Transform3D(flat, Vector3.ZERO) * mesh.get_aabb()
	var center := oriented.get_center()
	return Transform3D(
		Basis.from_scale(Vector3.ONE * scale) * flat,
		Vector3(-center.x, -center.y, -oriented.position.z) * scale + Vector3(0.0, 0.0, TRAY_SURFACE_Z)
	)


static func _flat(mesh: Mesh, rot: int) -> Basis:
	return Basis(Vector3.BACK, -float(rot) * PI * 0.5) * _base_projection_basis(mesh.get_aabb().size)


static func _oriented(mesh: Mesh, rot: int) -> AABB:
	return Transform3D(_flat(mesh, rot), Vector3.ZERO) * mesh.get_aabb()


static func _fit(oriented: AABB, box_size: Vector2i) -> float:
	var avail_w := maxf(0.25, float(maxi(1, box_size.x)) - MARGIN_CELLS)
	var avail_h := maxf(0.25, float(maxi(1, box_size.y)) - MARGIN_CELLS)
	return minf(avail_w / maxf(oriented.size.x, 0.001), avail_h / maxf(oriented.size.y, 0.001))


## v1 tools/art/voxel/bag_shapes.py の投影軸と一致する基底を返す。
static func _base_projection_basis(ext: Vector3) -> Basis:
	if ext.y >= UPRIGHT_MIN_Y:
		if ext.x >= ext.z:
			return Basis.IDENTITY
		return Basis(Vector3.UP, PI * 0.5)
	if ext.z <= ext.x and ext.z <= ext.y:
		return Basis.IDENTITY
	if ext.x <= ext.y and ext.x <= ext.z:
		return Basis(Vector3(0.0, 0.0, 1.0), Vector3(1.0, 0.0, 0.0), Vector3(0.0, 1.0, 0.0))
	return Basis(Vector3.RIGHT, PI * 0.5)


## v1 build_hit_cell を長方形 1 枚にまとめた入力面。番号（左上）と個数の札（右下）を載せる。
static func build_hit_area(rect: Rect2i, dimmed: bool, hb_slot: int, count: int) -> Control:
	var hit := Control.new()
	hit.position = Vector2(rect.position * CELL_PX)
	hit.size = Vector2(rect.size * CELL_PX)
	hit.mouse_filter = Control.MOUSE_FILTER_STOP
	hit.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if hb_slot >= 0:
		var slot_lbl := UiStyle.clipped_label(str((hb_slot + 1) % 10), UiStyle.WHEAT, 10, true)
		slot_lbl.add_theme_constant_override("outline_size", 3)
		UiStyle.anchor_to(slot_lbl, Control.PRESET_TOP_LEFT, Vector4(3.0, 1.0, 21.0, 13.0))
		hit.add_child(slot_lbl)
	if count > 1:
		var pill := PanelContainer.new()
		pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var pill_style := StyleBoxFlat.new()
		pill_style.bg_color = Color(0.08, 0.05, 0.04, 0.86)
		pill_style.border_color = Color(0.62, 0.47, 0.30, 0.78)
		pill_style.set_border_width_all(1)
		pill_style.set_corner_radius_all(3)
		pill_style.content_margin_left = 4
		pill_style.content_margin_right = 4
		pill.add_theme_stylebox_override("panel", pill_style)
		var count_lbl := UiStyle.label(str(count), UiStyle.PARCHMENT, 11, true)
		count_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		count_lbl.add_theme_constant_override("outline_size", 2)
		pill.add_child(count_lbl)
		UiStyle.anchor_to(pill, Control.PRESET_BOTTOM_RIGHT, Vector4(-4.0, -4.0, -4.0, -4.0))
		pill.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		pill.grow_vertical = Control.GROW_DIRECTION_BEGIN
		if dimmed:
			pill.modulate = Color(1.0, 1.0, 1.0, 0.45)
		hit.add_child(pill)
	return hit


class DragCursor:
	extends Control
	## 鞄から装備欄まで同じモデルを持ち運ぶ。着地点だけを格子に合わせる。

	func _init() -> void:
		top_level = true
		z_index = 200
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func show_token(pos_global: Vector2) -> void:
		global_position = pos_global
		visible = true

	func hide_token() -> void:
		visible = false
