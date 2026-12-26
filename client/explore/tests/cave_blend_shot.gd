extends SceneTree
## Holds that the depth-driven surroundings blend across a cave_mouth passage keeps the hero whole
## and opaque in both directions (down into the cave and back up to the surface) while blending
## the outgoing surroundings over the incoming floor (#291).
## Compares the live blended frame against the exact same frozen frame with the blend overlay
## hidden, over interior pixels of the hero's CPU-projected posed silhouette (eroded 2 px inward).
## Through tools/offscreen/run.sh.
## just pixels:

const Driver := preload("res://explore/tests/driver.gd")
const Port := preload("res://explore/world_port.gd")
const JourneyStart := preload("res://explore/tests/journey_start.gd")
const LandView := preload("res://explore/land_view.gd")
const BodyProbe := preload("res://actor/tests/body_probe.gd")
const DrawnCover := preload("res://explore/tests/drawn_cover.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
const DT := 1.0 / 30.0
const RADIUS := 180
const APART := 40
const SEED := 7
## Maximum RGB channel difference [0..255] tolerated on an interior hero pixel (rounding/sampling).
const HERO_TOL := 10
## Maximum share of interior hero pixels allowed to differ from the unblended opaque hero.
const MAX_BROKEN_SHARE := 0.02
## Minimum interior hero pixels required so the check never passes vacuously.
const MIN_HERO_PIXELS := 250
## Minimum share of interior hero pixels where the old-floor image differs from the hero itself
## (proving an unmasked or punched-out hero would visibly ghost against the old surroundings).
const MIN_OLD_CONTRAST_SHARE := 0.30
## Minimum share of non-hero pixels altered by the blend overlay (proving surroundings actually blend).
const MIN_BG_BLEND_SHARE := 0.25

var failures: Array[String] = []
var drive: Driver
var view: Node3D
var port: RefCounted
var _mouth := Vector2i(-1, -1)
var _saves := DirAccess.create_temp("cave_blend_shot")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	RenderingServer.render_loop_enabled = false
	var err := await _setup_at_mouth()
	if err != "":
		failures.append(err)
	else:
		await _check_round_trip()
	RenderingServer.render_loop_enabled = false
	if drive != null and is_instance_valid(drive.view):
		await drive.dispose()
	RenderingServer.render_loop_enabled = true
	for failure in failures:
		push_error(failure)
	if failures.is_empty():
		print("GOCCHA_CAVE_BLEND_SHOT_OK")
	quit(int(not failures.is_empty()))


func _setup_at_mouth() -> String:
	var given := Port.definitions()
	var begun := GocchaExplore.set_out(SEED, RADIUS, false, given[0],
			PackedStringArray(given.slice(1)), JourneyStart.text(12, 0, 0, APART))
	if begun.has("error"):
		return "set_out failed: %s" % begun.error
	var arrived: Dictionary = begun.under_way.arrive()
	if arrived.has("error"):
		return "arrive failed: %s" % arrived.error
	var w: GocchaExplore = arrived.world
	_mouth = _find_good_mouth(w)
	if _mouth.x < 0:
		return "no flat cave_mouth found on seed %d" % SEED

	drive = Driver.new(self, w)
	view = drive.view
	port = view.port
	view.get_node("JourneySave").path = _saves.get_current_dir().path_join("journey")
	for child in view.get_children():
		if child is CanvasLayer:
			child.visible = false
	drive.frame(0.0)

	var approach := Vector2(_mouth.x + 0.5, _mouth.y + 2.2)
	var dist := drive.here().distance_to(approach)
	var err := _walk_unrendered(approach, maxf(25.0, dist / 1.2 + 25.0))
	if err != "":
		return "approach failed: %s" % err
	for _i in 25:
		drive.frame(DT)
	view.camera.distance = 5.5
	view.camera.pitch = 34.0
	view.camera.yaw = -42.0
	view.camera.attached = true
	drive.frame(0.0)
	return ""


static func _find_good_mouth(w: GocchaExplore) -> Vector2i:
	var sz := w.area_size()
	var start := Vector2(w.snapshot().player.position) / UNIT
	var fallback := Vector2i(-1, -1)
	var rev := 0
	var r := 142.0
	while r <= float(RADIUS) - 22.0:
		var n := maxi(24, ceili(TAU * r / 14.0))
		for i in n:
			var a := TAU * i / n
			var wp := start + Vector2(cos(a), sin(a)) * r
			var c := Vector2i(wp.floor())
			if c.x < 22 or c.y < 22 or c.x >= sz.x - 22 or c.y >= sz.y - 22:
				continue
			if w.move_to(Vector2i(roundi(wp.x * UNIT), roundi(wp.y * UNIT))) != "":
				continue
			for _k in 60:
				w.advance(250000)
				if w.snapshot().player.destination == null:
					break
			var snap := w.snapshot()
			if snap.land_revision == rev:
				continue
			var delta := w.land(rev)
			rev = snap.land_revision
			for cell: Vector2i in delta:
				if delta[cell].feature != "cave_mouth":
					continue
				var c4: Vector4i = delta[cell].corners
				if c4.x == c4.y and c4.x == c4.z and c4.x == c4.w:
					if fallback.x < 0:
						fallback = cell
					if (LandView.variant(cell) & 1) == 0:
						return cell
		r += 12.0
	return fallback


func _walk_unrendered(goal: Vector2, limit_s: float) -> String:
	var target := Vector3(goal.x, 0.0, goal.y)
	if not port.move_to(view.land.on_ground(target, target)):
		return "move_to refused for %s" % goal
	var elapsed := 0.0
	drive.frame(0.1)
	while port.snapshot.player.destination != null and elapsed < limit_s:
		drive.frame(0.1)
		elapsed += 0.1
	return "" if drive.here().distance_to(goal) < 0.8 else "stopped at %s" % drive.here()


func _check_round_trip() -> void:
	RenderingServer.render_loop_enabled = true
	await RenderingServer.frame_post_draw
	var mx := float(_mouth.x) + 0.5
	var mz := float(_mouth.y)

	# 1. Walk down across the cave_mouth threshold until underground.
	if not _walk_until(Vector2(mx, mz - 0.5), 90, func() -> bool: return port.is_below()):
		failures.append("did not cross down into cave")
		return
	var landing := Vector2(port.stairs.return_at) / UNIT
	var cx := floorf(landing.x) + 0.5
	var cz := floorf(landing.y)

	# Capture two frames during the down-blend: right after the rock edge (~0.78) and mid-blend (~0.50).
	var down_edge := false
	var down_mid := false
	for _i in 90:
		var pos := Vector2(view.player.position.x, view.player.position.z)
		var dir := (Vector2(cx, cz - 1.8) - pos).normalized()
		port.set_move(dir)
		drive.frame(DT)
		if not view._cave_blend.active:
			break
		var oa: float = view._cave_blend.alpha
		if not down_edge and oa <= 0.82 and oa >= 0.55:
			down_edge = true
			await _judge_blend_frame("down_edge", oa)
		elif down_edge and not down_mid and oa <= 0.54 and oa >= 0.25:
			down_mid = true
			await _judge_blend_frame("down_mid", oa)
	port.set_move(Vector2.ZERO)
	if not down_edge or not down_mid:
		failures.append("missed down-blend samples (edge=%s mid=%s)" % [down_edge, down_mid])
		return
	# Finish the down-blend cleanly before turning back up.
	for _i in 40:
		if not view._cave_blend.active:
			break
		port.set_move(Vector2(0.0, -1.0))
		drive.frame(DT)
	port.set_move(Vector2.ZERO)

	# 2. Walk back up across the cave stair threshold to the surface.
	if not _walk_until(Vector2(cx, cz + 0.9), 120, func() -> bool: return not port.is_below()):
		failures.append("did not cross back up to surface")
		return
	var up_edge := false
	var up_mid := false
	for _i in 90:
		var pos := Vector2(view.player.position.x, view.player.position.z)
		var dir := (Vector2(mx, mz + 2.5) - pos).normalized()
		port.set_move(dir)
		drive.frame(DT)
		if not view._cave_blend.active:
			break
		var oa: float = view._cave_blend.alpha
		if not up_edge and oa <= 0.82 and oa >= 0.55:
			up_edge = true
			await _judge_blend_frame("up_edge", oa)
		elif up_edge and not up_mid and oa <= 0.54 and oa >= 0.25:
			up_mid = true
			await _judge_blend_frame("up_mid", oa)
	port.set_move(Vector2.ZERO)
	if not up_edge or not up_mid:
		failures.append("missed up-blend samples (edge=%s mid=%s)" % [up_edge, up_mid])


func _walk_until(goal: Vector2, max_frames: int, done: Callable) -> bool:
	for _i in max_frames:
		if done.call():
			port.set_move(Vector2.ZERO)
			return true
		var pos := Vector2(view.player.position.x, view.player.position.z)
		port.set_move((goal - pos).normalized())
		drive.frame(DT)
	port.set_move(Vector2.ZERO)
	return done.call()


func _shot() -> Image:
	for _i in 2:
		await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	return img


## Compares the live blended frame against the exact same frozen frame with CaveBlend hidden.
func _judge_blend_frame(tag: String, old_alpha: float) -> void:
	var blend = view._cave_blend
	if blend._layer == null or blend._old_vp == null:
		failures.append("%s: CaveBlend viewports missing" % tag)
		return
	blend._layer.visible = true
	var img_blend := await _shot()
	var img_old: Image = blend._old_vp.get_texture().get_image()
	img_old.convert(Image.FORMAT_RGB8)
	blend._layer.visible = false
	var img_opaque := await _shot()
	blend._layer.visible = true

	img_blend.save_png("/out/%s_blend.png" % tag)
	img_opaque.save_png("/out/%s_opaque.png" % tag)

	var sz := img_blend.get_size()
	var tris := BodyProbe.triangles(view.player.skeleton())
	var proj := DrawnCover._project(tris, view.camera)
	if proj.is_empty():
		failures.append("%s: hero projected to zero triangles" % tag)
		return
	var box := Rect2i()
	for i in proj.size():
		var px := Rect2i(Vector2i(floori(proj[i].x), floori(proj[i].y)), Vector2i.ONE)
		box = px if i == 0 else box.merge(px)
	box = box.intersection(Rect2i(Vector2i.ZERO, sz))
	if box.size.x < 6 or box.size.y < 6:
		failures.append("%s: hero screen box too small %s" % [tag, box])
		return
	var depth := DrawnCover._nearest(proj, box)
	var bw := box.size.x
	var bh := box.size.y
	var b_data := img_blend.get_data()
	var o_data := img_opaque.get_data()
	var old_data := img_old.get_data()
	var old_sz := img_old.get_size()

	# Erode the CPU-projected hero mask by 2 px so MSAA/raster edge rounding never creates noise.
	var interior := 0
	var broken := 0
	var worst_diff := 0
	var old_contrast := 0
	for ly in range(2, bh - 2):
		for lx in range(2, bw - 2):
			var inside := true
			for dy in range(-2, 3):
				var row := (ly + dy) * bw + lx
				for dx in range(-2, 3):
					if not is_finite(depth[row + dx]):
						inside = false
						break
				if not inside:
					break
			if not inside:
				continue
			interior += 1
			var sx := box.position.x + lx
			var sy := box.position.y + ly
			var off := (sy * sz.x + sx) * 3
			var d := maxi(absi(b_data[off] - o_data[off]),
					maxi(absi(b_data[off + 1] - o_data[off + 1]), absi(b_data[off + 2] - o_data[off + 2])))
			worst_diff = maxi(worst_diff, d)
			if d > HERO_TOL:
				broken += 1
			var ox := clampi(sx * old_sz.x / sz.x, 0, old_sz.x - 1)
			var oy := clampi(sy * old_sz.y / sz.y, 0, old_sz.y - 1)
			var ooff := (oy * old_sz.x + ox) * 3
			var od := maxi(absi(old_data[ooff] - o_data[off]),
					maxi(absi(old_data[ooff + 1] - o_data[off + 1]), absi(old_data[ooff + 2] - o_data[off + 2])))
			if od > 18:
				old_contrast += 1

	# Check surroundings outside the hero's screen box actually blended.
	var bg_total := 0
	var bg_changed := 0
	var pad := box.grow(8)
	for sy in range(0, sz.y, 4):
		for sx in range(0, sz.x, 4):
			if pad.has_point(Vector2i(sx, sy)):
				continue
			bg_total += 1
			var off := (sy * sz.x + sx) * 3
			var d := maxi(absi(b_data[off] - o_data[off]),
					maxi(absi(b_data[off + 1] - o_data[off + 1]), absi(b_data[off + 2] - o_data[off + 2])))
			if d > 12:
				bg_changed += 1

	var broken_share := float(broken) / float(maxi(interior, 1))
	var contrast_share := float(old_contrast) / float(maxi(interior, 1))
	var bg_share := float(bg_changed) / float(maxi(bg_total, 1))
	print("%s (alpha=%.2f): hero=%d px, broken=%d (%.2f%%, max_diff=%d), old_contrast=%.1f%%, bg_blended=%.1f%%" % [
		tag, old_alpha, interior, broken, broken_share * 100.0, worst_diff, contrast_share * 100.0, bg_share * 100.0])
	if interior < MIN_HERO_PIXELS:
		failures.append("%s: only %d interior hero pixels (need >= %d)" % [tag, interior, MIN_HERO_PIXELS])
	if contrast_share < MIN_OLD_CONTRAST_SHARE:
		failures.append("%s: old surroundings only contrasted %.1f%% of hero pixels" % [tag, contrast_share * 100.0])
	if bg_share < MIN_BG_BLEND_SHARE:
		failures.append("%s: surroundings only blended %.1f%% of background" % [tag, bg_share * 100.0])
	if broken_share > MAX_BROKEN_SHARE:
		failures.append("%s: %.1f%% of hero interior pixels (%d/%d, max_diff=%d) ghosted or cut off during blend" % [
			tag, broken_share * 100.0, broken, interior, worst_diff])
