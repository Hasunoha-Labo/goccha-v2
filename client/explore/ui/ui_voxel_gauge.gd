extends Control
## Ported from goccha ba6af630 src/view/ui_voxel_gauge.gd. Only the threshold label's
## text differs: v1 rounded it to a whole percent, this one shows tenths when it has them.
## 2x2 マイクロボクセル粒の集合・飛散アニメーション付きゲージ（HP / SP / 満腹度 / 重量共通）。
## 10% 刻みの目盛（50% 中央強調）と、任意の警告境界線（重量 85% 超過ライン等）を描く。
##
## 粒の格子（列数・段数・最上段の位置）は _grid だけが決め、塗りと粒の発生の両方がそれを使う。
## 塗る列数は切り捨てで数えるので、値が境界線に届くまで塗りが線を越えて見えることはない。
## 色（塗り・枠）は呼び出し側が決める。このゲージは値の意味（何 % から危険か等）を持たない。

const CELL := 2
const MAX_PARTICLES := 260
const TICK_DIVISIONS := 10
const MID_TICK := 5
const CLIFF_COLOR := Color("f6cf54")
const CLIFF_OUTLINE := Color("140d0a")
const CLIFF_LABEL_COLOR := Color("d8b462")
const CAUTION_BG := Color(0.847, 0.596, 0.141, 0.17)
const CAUTION_DITHER := Color(0.965, 0.812, 0.329, 0.16)
const GRAIN_DARK := Color(0.0, 0.0, 0.0, 0.12)
const TICK_DARK := Color(0.047, 0.035, 0.031, 0.62)
const MID_TICK_DARK := Color(0.039, 0.031, 0.027, 0.88)
const MID_TICK_HI := Color(0.973, 0.910, 0.737, 0.38)
const FLASH_COLOR := Color("fff2cc")
const TEXT_OUTLINE := Color("120e0c")
const TEXT_COLOR := Color("f5efe2")
const CAPTION_PAD := 2.0


class _Particle:
	extends RefCounted

	var is_out := false
	## 行き先（集合）または出どころ（飛散）の格子の升。x = 列、y = 段。
	var cell := Vector2i.ZERO
	var sx := 0.0
	var sy := 0.0
	var tx := 0.0
	var ty := 0.0
	var t := 0.0
	var dur := 0.3
	var col := Color.WHITE

	func _init(
		out_mode: bool,
		grid_cell: Vector2i,
		start: Vector2,
		target: Vector2,
		duration: float,
		color: Color,
	) -> void:
		is_out = out_mode
		cell = grid_cell
		sx = start.x
		sy = start.y
		tx = target.x
		ty = target.y
		dur = duration
		col = color


var value := 0.0
var maximum := 1.0
var fill := Color("bc3b32"):
	set(col):
		fill = col
		_custom_palette = false
		queue_redraw()
var back := Color("161413")
var border_color := Color("4d4840"):
	set(col):
		border_color = col
		queue_redraw()
var caption := ""
var caption_size := 11
## 警告の境界線を引く割合（0〜1 の内側）。範囲の外なら引かない。
var threshold_ratio := -1.0:
	set(ratio):
		threshold_ratio = ratio
		queue_redraw()
## true のとき境界線の真上に「85%」の小さな目印文字を描く。
var show_threshold_label := false:
	set(on):
		show_threshold_label = on
		queue_redraw()

var _custom_palette := false
var _col_top := Color("e25c50")
var _col_mid := Color("bc3b32")
var _col_bot := Color("82221c")
var _initialized := false
var _particles: Array[_Particle] = []
var _rng := RandomNumberGenerator.new()


func _init(fill_color: Color = Color("bc3b32"), height: int = 12) -> void:
	fill = fill_color
	custom_minimum_size = Vector2(48, height)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = false
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_rng.seed = 20260401
	set_process(false)


func set_palette(top_col: Color, mid_col: Color, bot_col: Color) -> void:
	_col_top = top_col
	_col_mid = mid_col
	_col_bot = bot_col
	fill = mid_col
	_custom_palette = true
	queue_redraw()


## 値 current と上限 top を入れる。top が 0 以下でも割合は 0〜1 に収まる（0 / 0 は空）。
func set_value(current: float, top: float, text: String = "") -> void:
	var grid := _grid()
	var prev_cols := filled_columns(grid.x)
	value = current
	maximum = maxf(top, 0.001)
	caption = text
	var next_cols := filled_columns(grid.x)
	if _initialized and size.x >= 8.0 and next_cols != prev_cols:
		_spawn_delta_particles(prev_cols, next_cols, grid)
	_initialized = true
	queue_redraw()


func particle_count() -> int:
	return _particles.size()


## 今の値の割合（0〜1）。
func ratio() -> float:
	return clampf(value / maxf(maximum, 0.001), 0.0, 1.0)


## 全 cols 列のうち塗る列数。切り捨てで数え、値が少しでもあれば 1 列、上限以上なら全列。
func filled_columns(cols: int) -> int:
	var part := ratio()
	if part >= 1.0:
		return cols
	if part <= 0.0:
		return 0
	return clampi(int(floorf(cols * part)), 1, cols)


## 警告の境界線の x（px）。引かないときは -1。
func threshold_x() -> float:
	if threshold_ratio <= 0.0 or threshold_ratio >= 1.0:
		return -1.0
	return 1.0 + floorf(maxf(0.0, size.x - 2.0) * threshold_ratio)


## 境界線の目印文字。0.1% 単位で読み、端数が無ければ「85%」、あれば「85.5%」。境界線を引く
## 割合は 0〜1 の内側なので、0% や 100% とは書かない。引かないときは空。
func threshold_text() -> String:
	if threshold_x() < 0.0:
		return ""
	var tenths := clampi(roundi(threshold_ratio * 1000.0), 1, 999)
	if tenths % 10 == 0:
		@warning_ignore("integer_division")
		return "%d%%" % (tenths / 10)
	return "%.1f%%" % (tenths / 10.0)


## 粒の格子。x = 列数、y = 段数、z = 最上段の y（px）。枠 1px の内側に、縦は中央寄せで敷く。
func _grid() -> Vector3i:
	var inner_w := maxi(CELL, int(size.x) - 2)
	var inner_h := maxi(CELL, int(size.y) - 2)
	@warning_ignore("integer_division")
	var cols := maxi(1, inner_w / CELL)
	@warning_ignore("integer_division")
	var rows := maxi(1, inner_h / CELL)
	@warning_ignore("integer_division")
	return Vector3i(cols, rows, 1 + (inner_h - rows * CELL) / 2)


func _palette_colors() -> Array[Color]:
	if _custom_palette:
		return [_col_top, _col_mid, _col_bot]
	return [fill.lightened(0.24), fill, fill.darkened(0.32)]


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and not _particles.is_empty():
		_particles.clear()
		set_process(false)
		queue_redraw()


func _spawn_delta_particles(prev_cols: int, next_cols: int, grid: Vector3i) -> void:
	var rows := grid.y
	var is_out := next_cols < prev_cols
	# 向きが変わったら、新しい塗りの端と食い違う古い粒を捨てる。
	var kept: Array[_Particle] = []
	for existing: _Particle in _particles:
		var stale_in := is_out and not existing.is_out and existing.cell.x >= next_cols
		var stale_out := not is_out and existing.is_out and existing.cell.x < next_cols
		if not stale_in and not stale_out:
			kept.append(existing)
	_particles = kept
	var c0 := mini(prev_cols, next_cols)
	var c1 := maxi(prev_cols, next_cols)
	var pal := _palette_colors()
	@warning_ignore("integer_division")
	var stride := maxi(1, ((c1 - c0) * rows) / 80)
	var spawned := 0
	for col: int in range(c0, c1):
		for row: int in rows:
			spawned += 1
			if stride > 1 and (spawned % stride) != 0:
				continue
			if _particles.size() >= MAX_PARTICLES:
				break
			var cell := Vector2i(col, row)
			var home := Vector2(1.0 + col * CELL, grid.z + row * CELL)
			if is_out:
				var dst := home + Vector2((_rng.randf() - 0.3) * 14.0, (_rng.randf() - 0.5) * 12.0)
				var dur := 0.28 + _rng.randf() * 0.22
				var col_out := FLASH_COLOR if row == 0 else pal[0]
				_particles.append(_Particle.new(true, cell, home, dst, dur, col_out))
			else:
				var src := home + Vector2(10.0 + _rng.randf() * 12.0, (_rng.randf() - 0.5) * 10.0)
				var dur := 0.24 + float(col - c0) * 0.014 + _rng.randf() * 0.09
				var col_in := pal[0] if row == 0 else pal[1]
				_particles.append(_Particle.new(false, cell, src, home, dur, col_in))
	if not _particles.is_empty():
		set_process(true)


func _process(delta: float) -> void:
	if _particles.is_empty():
		set_process(false)
		return
	var alive: Array[_Particle] = []
	for p: _Particle in _particles:
		p.t += delta
		if p.t < p.dur:
			alive.append(p)
	_particles = alive
	if _particles.is_empty():
		set_process(false)
	queue_redraw()


func _draw() -> void:
	var rect := Rect2(Vector2.ZERO, size)
	if rect.size.x < 4.0 or rect.size.y < 4.0:
		return
	draw_rect(rect, border_color)
	var inner := rect.grow(-1.0)
	draw_rect(inner, back)

	var grid := _grid()
	var rows := grid.y
	var bar_h := float(rows * CELL)
	var top_y := float(grid.z)
	var cliff_x := threshold_x()

	if cliff_x >= 0.0:
		draw_rect(Rect2(cliff_x, top_y, maxf(0.0, inner.end.x - cliff_x), bar_h), CAUTION_BG)
		var dx := cliff_x
		while dx < inner.end.x - 1.0:
			var dy := 0.0
			while dy < bar_h - 1.0:
				draw_rect(Rect2(dx, top_y + dy, CELL, CELL), CAUTION_DITHER)
				dy += 4.0
			dx += 4.0

	var arriving: Dictionary = {}
	for p: _Particle in _particles:
		if not p.is_out:
			arriving[p.cell] = true

	var pal := _palette_colors()
	for col: int in filled_columns(grid.x):
		for row: int in rows:
			if arriving.has(Vector2i(col, row)):
				continue
			var gx := 1.0 + float(col * CELL)
			var gy := top_y + float(row * CELL)
			var c: Color = pal[0] if row == 0 else (pal[2] if row == rows - 1 else pal[1])
			draw_rect(Rect2(gx, gy, CELL, CELL), c)
			if ((col + row) & 1) == 1:
				draw_rect(Rect2(gx + 1.0, gy + 1.0, 1.0, 1.0), GRAIN_DARK)

	for k: int in range(1, TICK_DIVISIONS):
		var tx := 1.0 + floorf(inner.size.x * float(k) / float(TICK_DIVISIONS))
		if k == MID_TICK:
			draw_rect(Rect2(tx - 1.0, top_y, 2.0, bar_h), MID_TICK_DARK)
			draw_rect(Rect2(tx, top_y, 1.0, bar_h), MID_TICK_HI)
		else:
			draw_rect(Rect2(tx, top_y, 1.0, bar_h), TICK_DARK)

	if cliff_x >= 0.0:
		draw_rect(Rect2(cliff_x - 2.0, -2.0, 4.0, size.y + 4.0), CLIFF_OUTLINE)
		draw_rect(Rect2(cliff_x - 1.0, -1.0, 2.0, size.y + 2.0), CLIFF_COLOR)
		if show_threshold_label:
			var pct_text := threshold_text()
			var lfont: Font = get_theme_default_font()
			var lsize := 9
			var lw := lfont.get_string_size(pct_text, HORIZONTAL_ALIGNMENT_LEFT, -1, lsize).x
			var lx := clampf(cliff_x - lw * 0.5, 0.0, maxf(0.0, size.x - lw))
			var ly := -3.0
			draw_string_outline(
				lfont,
				Vector2(lx, ly),
				pct_text,
				HORIZONTAL_ALIGNMENT_LEFT,
				-1,
				lsize,
				2,
				CLIFF_OUTLINE
			)
			draw_string(
				lfont,
				Vector2(lx, ly),
				pct_text,
				HORIZONTAL_ALIGNMENT_LEFT,
				-1,
				lsize,
				CLIFF_LABEL_COLOR
			)

	for q: _Particle in _particles:
		var u := clampf(q.t / maxf(q.dur, 0.001), 0.0, 1.0)
		var eu := 1.0 - (1.0 - u) * (1.0 - u)
		var px := floorf(lerpf(q.sx, q.tx, eu))
		var py := floorf(lerpf(q.sy, q.ty, eu))
		var col := q.col
		col.a = maxf(0.0, 1.0 - u) if q.is_out else minf(1.0, 0.35 + u * 0.65)
		draw_rect(Rect2(px, py, CELL, CELL), col)

	if caption != "":
		# 文字はゲージの幅の中に収め、はみ出す分は切る。
		var font: Font = get_theme_default_font()
		var room := maxf(1.0, size.x - CAPTION_PAD * 2.0)
		var pos := Vector2(
			CAPTION_PAD,
			floorf((size.y + font.get_ascent(caption_size) - font.get_descent(caption_size)) * 0.5)
		)
		draw_string_outline(
			font, pos, caption, HORIZONTAL_ALIGNMENT_CENTER, room, caption_size, 3, TEXT_OUTLINE
		)
		draw_string(font, pos, caption, HORIZONTAL_ALIGNMENT_CENTER, room, caption_size, TEXT_COLOR)
