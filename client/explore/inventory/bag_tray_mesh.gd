extends RefCounted
## 物理 3D アタッシェケースのトレイ本体（革床・格子溝・ポリオミノ型の窪み・木枠・真鍮鋲）と
## 未鑑定品の 3D 布包みメッシュを組み立てるビルダー。
## v1 src/view/bag_tray_mesh.gd（ba6af630）をそのまま移した。着地枠だけは、配置の可否を
## 画面で判定しないため ok = null（判定前）の真鍮色を足している。

const FLOOR_Z := 0.0
const PAD_HEIGHT := 0.022
const WELL_HEIGHT := 0.010
const RIM_HEIGHT := 0.040
const RIM_WIDTH := 0.034
const WELL_GAP := 0.030
const FRAME_INSET := 0.032
const FRAME_OUTER := 0.24
const FRAME_HEIGHT := 0.18
const FRAME_TOP_Z := 0.088
const PARCEL_HEIGHT := 0.20

const SEAM_COLOR := Color("120b07")
const EMPTY_PAD_COLOR := Color("3b2b1f")
const FRAME_WOOD_COLOR := Color("523724")
const RIVET_BRASS_COLOR := Color("c99c4e")
const WELL_FELT_COLOR := Color("271c14")
const WELL_SEL_COLOR := Color("3e2f1e")
const WELL_DIM_COLOR := Color("19120d")
const LIP_WALNUT_COLOR := Color("694b34")
const LIP_SEL_COLOR := Color("e2b35a")
const LIP_DIM_COLOR := Color("36271c")
const PARCEL_LINEN_COLOR := Color("8c7456")
const PARCEL_DIM_COLOR := Color("4a3f32")
const PARCEL_TWINE_COLOR := Color("472d1c")
const PARCEL_SEAL_COLOR := Color("a82c24")
## 配置の可否を Rust が答える前の着地枠。v1 の選択縁（LIP_SEL_COLOR）を半透明にした色。
const PENDING_ZONE_COLOR := Color(0.89, 0.70, 0.35, 0.40)


static func make_matte_material(
	vertex_colored: bool, roughness: float = 0.90
) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = vertex_colored
	mat.roughness = roughness
	mat.metallic = 0.0
	return mat


static func make_metal_material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.34
	mat.metallic = 0.72
	return mat


static func build_case_frame(cols: int, rows: int) -> Node3D:
	var root := Node3D.new()
	root.name = "CaseFrame"
	var w := float(cols)
	var h := float(rows)

	# 深い革底（溝の奥の色）。すべての影を受け止める基盤スラブ。
	var base_mat := make_matte_material(false, 0.95)
	base_mat.albedo_color = SEAM_COLOR
	var base := _box_node(
		Vector3(w + FRAME_OUTER * 2.0, h + FRAME_OUTER * 2.0, 0.14),
		Vector3(w * 0.5, -h * 0.5, FLOOR_Z - 0.07),
		base_mat,
		false
	)
	root.add_child(base)

	# 胡桃材の外枠 4 辺（内縁を FRAME_INSET だけ内側に入れ、遠近法でも額縁と内影が映るようにする）。
	var wood_mat := make_matte_material(false, 0.62)
	wood_mat.albedo_color = FRAME_WOOD_COLOR
	var wall_thick := FRAME_INSET + FRAME_OUTER
	var wall_z := FRAME_TOP_Z - FRAME_HEIGHT * 0.5
	var top_w := _box_node(
		Vector3(w + FRAME_OUTER * 2.0, wall_thick, FRAME_HEIGHT),
		Vector3(w * 0.5, -FRAME_INSET + wall_thick * 0.5, wall_z),
		wood_mat,
		true
	)
	var bot_w := _box_node(
		Vector3(w + FRAME_OUTER * 2.0, wall_thick, FRAME_HEIGHT),
		Vector3(w * 0.5, -h + FRAME_INSET - wall_thick * 0.5, wall_z),
		wood_mat,
		true
	)
	var left_w := _box_node(
		Vector3(wall_thick, h - FRAME_INSET * 2.0, FRAME_HEIGHT),
		Vector3(FRAME_INSET - wall_thick * 0.5, -h * 0.5, wall_z),
		wood_mat,
		true
	)
	var right_w := _box_node(
		Vector3(wall_thick, h - FRAME_INSET * 2.0, FRAME_HEIGHT),
		Vector3(w - FRAME_INSET + wall_thick * 0.5, -h * 0.5, wall_z),
		wood_mat,
		true
	)
	root.add_child(top_w)
	root.add_child(bot_w)
	root.add_child(left_w)
	root.add_child(right_w)

	# 四隅の真鍮鋲。
	var brass_mat := make_metal_material(RIVET_BRASS_COLOR)
	for corner: Vector2 in [
		Vector2(0.08, -0.08),
		Vector2(w - 0.08, -0.08),
		Vector2(0.08, -h + 0.08),
		Vector2(w - 0.08, -h + 0.08),
	]:
		var rivet := _box_node(
			Vector3(0.085, 0.085, 0.036),
			Vector3(corner.x, corner.y, FRAME_TOP_Z + 0.004),
			brass_mat,
			true
		)
		root.add_child(rivet)
	return root


## entries は鞄の描画レコード（primary_id・pos・shape・dimmed・selected を持つ）。
static func build_grid_and_wells(
	cols: int, rows: int, entries: Array[Dictionary], drag_item_id: int
) -> Node3D:
	var root := Node3D.new()
	root.name = "GridAndWells"

	var occupied_all: Dictionary[Vector2i, bool] = {}
	var pad_xforms: Array[Transform3D] = []
	var pad_colors: Array[Color] = []
	var rim_xforms: Array[Transform3D] = []
	var rim_colors: Array[Color] = []

	for entry: Dictionary in entries:
		var pid: int = entry.primary_id
		if drag_item_id != 0 and pid == drag_item_id:
			continue
		var origin: Vector2i = entry.pos
		var shape: Array = entry.shape
		var dimmed: bool = entry.dimmed
		var selected: bool = entry.selected
		var felt_col := (
			WELL_SEL_COLOR if selected else (WELL_DIM_COLOR if dimmed else WELL_FELT_COLOR)
		)
		var lip_col := (
			LIP_SEL_COLOR if selected else (LIP_DIM_COLOR if dimmed else LIP_WALNUT_COLOR)
		)

		var cell_list := _shape_cells(origin, shape)
		var local_cells := _cell_set(cell_list)
		occupied_all.merge(local_cells)

		for cell: Vector2i in cell_list:
			var has_l := local_cells.has(cell + Vector2i.LEFT)
			var has_r := local_cells.has(cell + Vector2i.RIGHT)
			var has_u := local_cells.has(cell + Vector2i.UP)
			var has_d := local_cells.has(cell + Vector2i.DOWN)
			# 占有セルの連続フェルト底（隣接する同品セル間は継ぎ目なしで連結し、別品とは溝で分離）。
			var x_min := float(cell.x) + (0.0 if has_l else WELL_GAP)
			var x_max := float(cell.x + 1) - (0.0 if has_r else WELL_GAP)
			var y_top := -float(cell.y) - (0.0 if has_u else WELL_GAP)
			var y_bot := -float(cell.y + 1) + (0.0 if has_d else WELL_GAP)
			var sx := maxf(0.1, x_max - x_min)
			var sy := maxf(0.1, y_top - y_bot)
			pad_xforms.append(
				_scaled_box(
					Vector3(sx, sy, WELL_HEIGHT),
					Vector3((x_min + x_max) * 0.5, (y_top + y_bot) * 0.5, WELL_HEIGHT * 0.5)
				)
			)
			pad_colors.append(felt_col)

			# 外周の立体縁取り（内部の格子線は一切引かず、L 字・T 字の内角も継ぎ目なく繋ぐ）。
			var rim_z := WELL_HEIGHT + (RIM_HEIGHT - WELL_HEIGHT) * 0.5
			var rim_h := RIM_HEIGHT - WELL_HEIGHT
			if not has_u:
				var rx0 := (
					float(cell.x)
					+ (
						-WELL_GAP
						if (has_l and local_cells.has(cell + Vector2i(-1, -1)))
						else (0.0 if has_l else WELL_GAP)
					)
				)
				var rx1 := (
					float(cell.x + 1)
					+ (
						WELL_GAP
						if (has_r and local_cells.has(cell + Vector2i(1, -1)))
						else (0.0 if has_r else -WELL_GAP)
					)
				)
				rim_xforms.append(
					_scaled_box(
						Vector3(maxf(0.05, rx1 - rx0), RIM_WIDTH, rim_h),
						Vector3(
							(rx0 + rx1) * 0.5, -float(cell.y) - WELL_GAP - RIM_WIDTH * 0.5, rim_z
						)
					)
				)
				rim_colors.append(lip_col)
			if not has_d:
				var rx0 := (
					float(cell.x)
					+ (
						-WELL_GAP
						if (has_l and local_cells.has(cell + Vector2i(-1, 1)))
						else (0.0 if has_l else WELL_GAP)
					)
				)
				var rx1 := (
					float(cell.x + 1)
					+ (
						WELL_GAP
						if (has_r and local_cells.has(cell + Vector2i(1, 1)))
						else (0.0 if has_r else -WELL_GAP)
					)
				)
				rim_xforms.append(
					_scaled_box(
						Vector3(maxf(0.05, rx1 - rx0), RIM_WIDTH, rim_h),
						Vector3(
							(rx0 + rx1) * 0.5,
							-float(cell.y + 1) + WELL_GAP + RIM_WIDTH * 0.5,
							rim_z
						)
					)
				)
				rim_colors.append(lip_col)
			if not has_l:
				var ry_top := (
					-float(cell.y)
					+ (
						WELL_GAP
						if (has_u and local_cells.has(cell + Vector2i(-1, -1)))
						else (0.0 if has_u else -WELL_GAP)
					)
				)
				var ry_bot := (
					-float(cell.y + 1)
					+ (
						-WELL_GAP
						if (has_d and local_cells.has(cell + Vector2i(-1, 1)))
						else (0.0 if has_d else WELL_GAP)
					)
				)
				rim_xforms.append(
					_scaled_box(
						Vector3(RIM_WIDTH, maxf(0.05, ry_top - ry_bot), rim_h),
						Vector3(
							float(cell.x) + WELL_GAP + RIM_WIDTH * 0.5,
							(ry_top + ry_bot) * 0.5,
							rim_z
						)
					)
				)
				rim_colors.append(lip_col)
			if not has_r:
				var ry_top := (
					-float(cell.y)
					+ (
						WELL_GAP
						if (has_u and local_cells.has(cell + Vector2i(1, -1)))
						else (0.0 if has_u else -WELL_GAP)
					)
				)
				var ry_bot := (
					-float(cell.y + 1)
					+ (
						-WELL_GAP
						if (has_d and local_cells.has(cell + Vector2i(1, 1)))
						else (0.0 if has_d else WELL_GAP)
					)
				)
				rim_xforms.append(
					_scaled_box(
						Vector3(RIM_WIDTH, maxf(0.05, ry_top - ry_bot), rim_h),
						Vector3(
							float(cell.x + 1) - WELL_GAP - RIM_WIDTH * 0.5,
							(ry_top + ry_bot) * 0.5,
							rim_z
						)
					)
				)
				rim_colors.append(lip_col)

	# 空きマスのスエード革パッド（マス間に 0.10 の彫り溝ができる）。
	for ry: int in rows:
		for rx: int in cols:
			var cell := Vector2i(rx, ry)
			if occupied_all.has(cell):
				continue
			pad_xforms.append(
				_scaled_box(
					Vector3(0.90, 0.90, PAD_HEIGHT),
					Vector3(float(rx) + 0.5, -(float(ry) + 0.5), PAD_HEIGHT * 0.5)
				)
			)
			pad_colors.append(EMPTY_PAD_COLOR)

	if not pad_xforms.is_empty():
		var pad_mat := make_matte_material(true, 0.92)
		root.add_child(_multimesh_boxes(pad_xforms, pad_colors, pad_mat, false))
	if not rim_xforms.is_empty():
		var rim_mat := make_matte_material(true, 0.52)
		rim_mat.metallic = 0.28
		root.add_child(_multimesh_boxes(rim_xforms, rim_colors, rim_mat, true))
	return root


## 未鑑定品用の 3D 麻布包み（ポリオミノの全占有マスを物理的に埋める＋紐と封蝋）。
static func build_wrapped_parcel(
	shape: Array, box_size: Vector2i, dimmed: bool, ghost_mat: Material = null
) -> Node3D:
	var pivot := Node3D.new()
	var cells := _shape_cells(Vector2i.ZERO, shape)
	if cells.is_empty():
		cells.append(Vector2i.ZERO)
	var occupied := _cell_set(cells)

	var half_w := float(maxi(1, box_size.x)) * 0.5
	var half_h := float(maxi(1, box_size.y)) * 0.5
	var xforms: Array[Transform3D] = []
	var colors: Array[Color] = []
	var cloth_col := PARCEL_DIM_COLOR if dimmed else PARCEL_LINEN_COLOR
	var twine_col := PARCEL_DIM_COLOR.darkened(0.25) if dimmed else PARCEL_TWINE_COLOR
	var seal_col := PARCEL_DIM_COLOR.lerp(PARCEL_SEAL_COLOR, 0.35) if dimmed else PARCEL_SEAL_COLOR

	for off: Vector2i in cells:
		var has_l := occupied.has(off + Vector2i.LEFT)
		var has_r := occupied.has(off + Vector2i.RIGHT)
		var has_u := occupied.has(off + Vector2i.UP)
		var has_d := occupied.has(off + Vector2i.DOWN)
		var x0 := float(off.x) - half_w + (0.0 if has_l else 0.13)
		var x1 := float(off.x + 1) - half_w - (0.0 if has_r else 0.13)
		var y1 := half_h - float(off.y) - (0.0 if has_u else 0.13)
		var y0 := half_h - float(off.y + 1) + (0.0 if has_d else 0.13)
		var sx := maxf(0.16, x1 - x0)
		var sy := maxf(0.16, y1 - y0)
		var cx := (x0 + x1) * 0.5
		var cy := (y0 + y1) * 0.5
		# 包み本体（同品の隣接セル間は継ぎ目なしで連結し、外周だけ面取りクッション）
		xforms.append(
			_scaled_box(
				Vector3(sx, sy, PARCEL_HEIGHT * 0.74), Vector3(cx, cy, PARCEL_HEIGHT * 0.37)
			)
		)
		colors.append(cloth_col.darkened(0.10))
		var tx0 := x0 + (0.0 if has_l else 0.045)
		var tx1 := x1 - (0.0 if has_r else 0.045)
		var ty1 := y1 - (0.0 if has_u else 0.045)
		var ty0 := y0 + (0.0 if has_d else 0.045)
		xforms.append(
			_scaled_box(
				Vector3(maxf(0.10, tx1 - tx0), maxf(0.10, ty1 - ty0), PARCEL_HEIGHT * 0.28),
				Vector3((tx0 + tx1) * 0.5, (ty0 + ty1) * 0.5, PARCEL_HEIGHT * 0.86)
			)
		)
		colors.append(cloth_col)
		# 麻紐（外周まで回し、隣接セルがある方向は途切れずに連結）
		var twine_w := sx + (0.0 if has_l else 0.015) + (0.0 if has_r else 0.015)
		var twine_cx := cx + ((0.0 if has_r else 0.015) - (0.0 if has_l else 0.015)) * 0.5
		xforms.append(
			_scaled_box(
				Vector3(twine_w, 0.072, PARCEL_HEIGHT + 0.018),
				Vector3(twine_cx, cy, (PARCEL_HEIGHT + 0.018) * 0.5)
			)
		)
		colors.append(twine_col)
		if off == cells[0] or (not has_l and not has_r):
			var twine_h := sy + (0.0 if has_u else 0.015) + (0.0 if has_d else 0.015)
			var twine_cy := cy + ((0.0 if has_u else 0.015) - (0.0 if has_d else 0.015)) * 0.5
			xforms.append(
				_scaled_box(
					Vector3(0.072, twine_h, PARCEL_HEIGHT + 0.018),
					Vector3(cx, twine_cy, (PARCEL_HEIGHT + 0.018) * 0.5)
				)
			)
			colors.append(twine_col)

	# 先頭セルの結び目に立体封蝋（外縁＋印面）。
	var first := cells[0]
	var fx := float(first.x) + 0.5 - half_w
	var fy := half_h - (float(first.y) + 0.5)
	xforms.append(_scaled_box(Vector3(0.22, 0.22, 0.036), Vector3(fx, fy, PARCEL_HEIGHT + 0.018)))
	colors.append(seal_col.darkened(0.18))
	xforms.append(_scaled_box(Vector3(0.14, 0.14, 0.024), Vector3(fx, fy, PARCEL_HEIGHT + 0.040)))
	colors.append(seal_col.lightened(0.08))

	var mat: Material = ghost_mat if ghost_mat != null else make_matte_material(true, 0.88)
	var mm_node := _multimesh_boxes(xforms, colors, mat, true)
	pivot.add_child(mm_node)
	return pivot


## ドラッグ中の着地予定ポリオミノを 3D 床面（浮いた品物の下）へ描く。
## 浮遊している品物自体の色を濁らせず、その実影が着地枠の上へ落ちるようにする。
static func build_drop_zone(origin: Vector2i, shape: Array, ok: Variant) -> Node3D:
	var root := Node3D.new()
	root.name = "DropZone"
	var cells := _shape_cells(origin, shape)
	if cells.is_empty():
		return root
	var occupied := _cell_set(cells)

	var xforms: Array[Transform3D] = []
	var colors: Array[Color] = []
	var zone_col := Color(0.24, 0.78, 0.42, 0.42) if ok == true else Color(0.88, 0.24, 0.24, 0.46)
	if ok == null:
		zone_col = PENDING_ZONE_COLOR
	var z_top := PAD_HEIGHT + 0.008
	for cell: Vector2i in cells:
		var x0 := float(cell.x) + (0.0 if occupied.has(cell + Vector2i.LEFT) else WELL_GAP)
		var x1 := float(cell.x + 1) - (0.0 if occupied.has(cell + Vector2i.RIGHT) else WELL_GAP)
		var y1 := -float(cell.y) - (0.0 if occupied.has(cell + Vector2i.UP) else WELL_GAP)
		var y0 := -float(cell.y + 1) + (0.0 if occupied.has(cell + Vector2i.DOWN) else WELL_GAP)
		xforms.append(
			_scaled_box(
				Vector3(maxf(0.1, x1 - x0), maxf(0.1, y1 - y0), 0.006),
				Vector3((x0 + x1) * 0.5, (y0 + y1) * 0.5, z_top)
			)
		)
		colors.append(zone_col)

	var mat := make_matte_material(true, 0.85)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	root.add_child(_multimesh_boxes(xforms, colors, mat, false))
	return root


static func _box_node(
	box_size: Vector3, pos: Vector3, mat: Material, cast_shadows: bool
) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = box_size
	var inst := MeshInstance3D.new()
	inst.mesh = mesh
	inst.material_override = mat
	inst.position = pos
	inst.cast_shadow = _shadow_setting(cast_shadows)
	return inst


## shape の各ずれ（Vector2i）に origin を足したマス。Vector2i でない要素は読み飛ばす。
static func _shape_cells(origin: Vector2i, shape: Array) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for raw_off: Variant in shape:
		if raw_off is Vector2i:
			var off: Vector2i = raw_off
			cells.append(origin + off)
	return cells


static func _cell_set(cells: Array[Vector2i]) -> Dictionary[Vector2i, bool]:
	var found: Dictionary[Vector2i, bool] = {}
	for cell: Vector2i in cells:
		found[cell] = true
	return found


static func _shadow_setting(cast_shadows: bool) -> GeometryInstance3D.ShadowCastingSetting:
	if cast_shadows:
		return GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	return GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


static func _scaled_box(box_size: Vector3, pos: Vector3) -> Transform3D:
	return Transform3D(Basis.from_scale(box_size), pos)


static func _multimesh_boxes(
	xforms: Array[Transform3D], colors: Array[Color], mat: Material, cast_shadows: bool
) -> MultiMeshInstance3D:
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = box
	mm.instance_count = xforms.size()
	for i: int in xforms.size():
		mm.set_instance_transform(i, xforms[i])
		mm.set_instance_color(i, colors[i])
	var node := MultiMeshInstance3D.new()
	node.multimesh = mm
	node.material_override = mat
	node.cast_shadow = _shadow_setting(cast_shadows)
	return node
