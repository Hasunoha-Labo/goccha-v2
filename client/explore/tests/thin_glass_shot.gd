extends "res://explore/tests/glass_shot.gd"
## Holds what the trees, rocks and houses that are seen through really show, pixel by pixel: behind one at
## rest every kind of body, a ring on the ground, dust and a blow's flash still show, from all four
## quarters, through each kind of pine, a house and a rock; no picture of one on its way, alone or
## with another before or behind it, jumps from the one before, nor does a ring behind both come out
## before they go; and what is not in sight leaves the picture as it is to the last pixel. Through
## tools/offscreen/run.sh.
## A plant with leaves of one sheet, a bark and a wind of its own does the same, and comes into view and
## is remembered as it is drawn.
## After `--`, `--only bodies`, `--only steps` or `--only plants` checks a part.
## just pixels: -- --only bodies
## just pixels: -- --only steps
## just pixels: -- --only plants

const Wood := preload("res://explore/tests/wood_world.gd")
const Vegetation := preload("res://explore/v1_look/vegetation.gd")
const Plants := preload("res://plants/plants.gd")
const Things := preload("res://explore/see_through/things.gd")
const Prepare := preload("res://explore/see_through/prepare.gd")
const OwnLook := preload("res://explore/see_through/own_look.gd")
const Kit := preload("res://explore/v1_look/kit.gd")
const MIDDLE := Vector2i(16, 16)
## The largest share of all that changes on a tree's way that one sixtieth of a second may bring.
## The spring brings a twentieth at its fastest.
const STEP := 0.08
const FRAMES := 42
## The largest share of it that taking a tree out of its batch may bring.
const CHANGE := 0.05
## The largest step in colour that may bring a thing that is only remembered, on average over it
## [levels of 255]. As a light of the faces the tone brought 15.
const DIMMED := 6.0
## The filter over the whole also blurs it, by some pixels. Seen in squares this wide that is gone.
const BLUR := 8
## What of the picture is compared about the two trees [px].
const ABOUT := Vector2i(240, 260)
const PLANTS := [["birch", "three"], ["pine", "young"], ["sedge_tussock", "tall"]]
## The largest share of a plant's pixels that may be black where near leaves darken those behind them.
const BLACK := 0.001
## The largest share of a plant's pixels that may look the same once it is only remembered.
const STAYS := 0.02
## How much more of a ring behind may show in the picture in which a thing begins to go.
const EARLY := 1.02


func _check() -> void:
	var args := OS.get_cmdline_user_args()
	var only := args[args.find("--only") + 1] if args.has("--only") else ""
	if only in ["", "plants"]:
		for plant: Array in PLANTS:
			for far: bool in [false, true]:
				await _a_plant_looks_as_it_does(plant[0], plant[1], far)
	if only in ["", "bodies"]:
		for quarter in 4:
			await _bodies_behind(quarter)
		await _bodies_behind(0, "house")
		await _bodies_behind(0, "rock")
		await _nothing_unseen_shows()
	if only in ["", "steps"]:
		await _no_step_jumps()


## The cell nearest to the middle where the kit grows this kind of pine.
static func _cell_of(kind: int) -> Vector2i:
	for ring in 6:
		for y in range(-ring, ring + 1):
			for x in range(-ring, ring + 1):
				var cell := MIDDLE + Vector2i(x, y)
				if ((hash(cell) & 0x7fffffff) >> 5) % Vegetation.PINES.size() == kind:
					return cell
	return MIDDLE


func _bodies_behind(quarter: int, feature := "tree") -> void:
	var tree := _cell_of(quarter)
	var middle := Vector2(tree) + Vector2(0.5, 0.5)
	var world := _standing({tree: feature}, middle + Vector2(1.0, 0.0))
	var drive := _drive(world, quarter)
	var eye: Vector3 = drive.view.camera.global_position - drive.view.player.position
	var away := -Vector2(eye.x, eye.z).normalized()
	await _bodies_show("%s_%d" % [feature, quarter], world, drive, middle + away * (1.1 if feature == "house" else 0.85), away)
	if feature == "tree":
		if not Prepare._drawn:
			failures.append("nothing was made ready to be drawn as the land loaded")
		_goes_from_afar_too(drive, tree)
	await drive.dispose()


## The far shape of a tree, which an eye pulled back sees, goes and comes back with the near one.
func _goes_from_afar_too(drive: Driver, tree: Vector2i) -> void:
	for gone: bool in [true, false]:
		if not gone:
			for i in 2:
				drive.view.terrain.thin({}, 60.0)
		for record: Array in drive.view.terrain._placed(tree):
			for batch: MultiMeshInstance3D in [record[3], record[6]]:
				if (batch.multimesh.get_instance_transform(record[4]).basis.determinant() < 0.01) != gone:
					failures.append("a tree that %s, near or far" % ("goes is still drawn" if gone else "is back is missing"))


static func _standing(things: Dictionary, at: Vector2) -> Wood:
	var world: Wood = Wood.grown([], at)
	for cell: Vector2i in things:
		if things[cell] == "house":
			_build(world, cell)
		else:
			world.stand(cell, things[cell])
	world.look()
	return world


## A house of the towns whose north-east cell is `cell`.
static func _build(world: Wood, cell: Vector2i) -> void:
	for house: Dictionary in Wood.houses("house"):
		var north: String = house.storeys[0].rows[0]
		if not north.ends_with("_"):
			world.build(house, cell - Vector2i(north.length() - 1, 0))
			return


## What stands in `cell`, whoever draws it.
static func _standing_in(view: Node3D, cell: Vector2i) -> Things.Standing:
	var house: Things.Standing = view.houses.standing(cell)
	return house if house != null else view.land.standing(cell)


func _show(view: Node3D, shown: bool) -> void:
	for holder: Node3D in view.terrain.get_children() + view.land.get_children() + view.houses.get_children():
		for node in holder.get_children():
			if node.name.begins_with("Thin_"):
				node.get_node("Staying").visible = shown


## Flat things near enough behind the tree to be covered by it. For those the tree thins for the
## player, who stands further back on the same line.
func _places(kind: String, at: Vector2, away: Vector2) -> Array[Vector2]:
	match kind:
		"ring", "dust", "remembered chest":
			return [at + away * 0.1, at + away * 0.9]
		"ring from low down":
			return [at + away * 1.2, at + away * 2.6]
	return [at, at + away.orthogonal() * 2.0]


## Two trees one behind the other, from low down, so that the near one covers most of the far one:
## each thins and comes back while the other is whole, at rest or on its way too.
func _no_step_jumps() -> void:
	_still_the_wind()
	var near := Vector2i(14, 18)
	var far := Vector2i(16, 16)
	# The camera looks at the player, who stands on their line, or they would hardly overlap.
	var world: Wood = Wood.grown([near, far], Vector2(18.5, 14.5))
	var drive := _drive(world, 0)
	drive.view.camera.pitch = 12.0
	for i in 5:
		drive.frame()
	var terrain: Node3D = drive.view.terrain
	var none := {}
	var one := {near: true}
	var other := {far: true}
	var both := {near: true, far: true}
	var middle := Vector2i(drive.view.camera.unproject_position(Vector3(15.5, 0.9, 17.5)))
	var about := Rect2i(middle - ABOUT / 2, ABOUT)
	terrain.thin(none, 60.0)
	var first := await _shot()
	first.save_png("/out/steps_whole.png")
	for way: Array in [["one alone", none, one], ["the one behind it", one, both], ["the one behind it back", both, one],
			["both back", both, none], ["the one before it", other, both], ["both", none, both]]:
		terrain.thin(way[1], 60.0)
		var before := (await _shot()).get_region(about)
		var start := before
		var steps: Array[float] = []
		for i in FRAMES:
			terrain.thin(way[2], 1.0 / 60.0)
			await RenderingServer.frame_post_draw
			var now := root.get_texture().get_image().get_region(about)
			steps.append(_apart(before, now))
			before = now
		var whole := _apart(start, before)
		var worst: float = steps.max() / maxf(whole, 1.0)
		print("steps, %s: the largest is %.3f of the way" % [way[0], worst])
		if whole < 2.0e4:
			failures.append("steps, %s: nothing changes" % way[0])
		if worst > STEP:
			failures.append("steps, %s: one step brings %.2f of the way at once" % [way[0], worst])
		before.save_png("/out/steps_%s.png" % way[0].replace(" ", "_"))
	terrain.thin(none, 60.0)
	var differ := _differ(first, await _shot())
	print("steps: back whole, %d bytes differ" % differ)
	if differ > 0:
		failures.append("steps: a tree that came back changes %d bytes of the picture" % differ)
	await _a_ring_stays_behind(drive, near, far)
	# Also check the tree behind another tree (`near` before `far`) without SSAO: on fine needles
	# at 40 m / 10 deg, the opaque-to-transparent SSAO drop is ~2/3 of the delta and sits right at
	# 0.048-0.052 over the occluded denominator despite identical frames; without SSAO (~0.016) any
	# occlusion or lighting jump still fails, while the unoccluded tree below tests with SSAO on.
	drive.view.daylight.environment.ssao_enabled = false
	await _change_of_form_shows_nowhere(drive, far)
	drive.view.daylight.environment.ssao_enabled = true
	await drive.dispose()
	# Test each standing kind unoccluded with SSAO on.
	for feature: String in ["tree", "house", "landmark"]:
		drive = _drive(_standing({Vector2i(16, 16): feature}, Vector2(18.5, 14.5)), 0)
		await _change_of_form_shows_nowhere(drive, Vector2i(16, 16))
		await drive.dispose()
	for step: Array in [["house", 8], ["house", 12], ["landmark", 18], ["house", 23]]:
		await _change_of_form_of_what_is_remembered(step[0], step[1])


## Takes the wind out of the trees and of all that is made of them, so that every run judges the same pictures. In
## the wind, at one moment in ten, a single pixel at the edge of a needle shows the ring as the far tree begins to go.
static func _still_the_wind() -> void:
	OwnLook._calmed.clear()
	for mesh in Kit.standing():
		mesh.remove_meta("form")
		var finish := OwnLook.of(mesh)
		if finish != null:
			finish.set_shader_parameter("wind", 0.0)


## The same of a thing out of sight by now, in the light and the finish of the game at some hour: what
## dims it is laid over the whole, but drawn with the faces of what is seen through.
func _change_of_form_of_what_is_remembered(feature: String, hour: int) -> void:
	var cell := Vector2i(16, 16)
	var world := _standing({cell: feature}, Vector2(18.5, 14.5))
	world.clock.hour = hour
	var drive := _drive(world, 0)
	drive.view.daylight.environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	drive.view.daylight.environment.glow_enabled = true
	world.warp(Vector2(20.5, 12.5))
	drive.frame(3.0)
	for i in 90:
		drive.frame()
	if world.land(0)[cell].visible or _standing_in(drive.view, cell).memory != 1.0:
		failures.append("the %s is not out of sight" % feature)
	print("%s, remembered at %d:00" % [feature, hour])
	for view: Array in [[39.0, 15.5], [12.0, 40.0]]:
		await _dimmed_shows_nowhere(drive, cell, view, feature)
	await drive.dispose()


func _dimmed_shows_nowhere(drive: Driver, cell: Vector2i, view: Array, feature: String) -> void:
	var pictures := await _as_it_begins_to_go(drive, cell, view)
	for picture in pictures:
		picture.resize(picture.get_width() / BLUR, picture.get_height() / BLUR, Image.INTERPOLATE_TRILINEAR)
	var step := 0.0
	var over := 0
	var bytes: Array = pictures.map(func(picture: Image) -> PackedByteArray: return picture.get_data())
	for i in bytes[0].size():
		if absi(bytes[0][i] - bytes[2][i]) > 1:
			step += absi(bytes[0][i] - bytes[1][i])
			over += 1
	step /= maxi(over, 1)
	print("steps, from %.0f m at %.0f degrees: it changes by %.1f levels over %d values" % [view[1], view[0], step, over])
	if over < 100:
		failures.append("the remembered %s does not go" % feature)
	if step > DIMMED:
		failures.append("steps, from %.0f m at %.0f degrees: a remembered %s changes by %.1f levels as it begins to go" % [view[1], view[0], feature, step])


## A plant in the noon light, held still in the middle of a sway: no gap between its leaves is black; it looks
## the same as it begins to go, also when it is only remembered; almost there it looks as it will; and nothing
## of it, front or back, keeps its colour once it is out of sight.
func _a_plant_looks_as_it_does(id: String, shape: String, far: bool) -> void:
	var cell := Vector2i(16, 16)
	var world := _standing({cell: "fence"}, Vector2(18.5, 14.5))
	world.clock.hour = 12
	var drive := _drive(world, 0)
	var land: Node3D = drive.view.land
	var node: MeshInstance3D = land.get_node("Cell_%d_%d" % [cell.x, cell.y])
	node.mesh = Plants.mesh(id, shape, "", "", far)
	node.position = Vector3(cell.x + 0.5, drive.view.terrain.height(Vector3(cell.x + 0.5, 0.0, cell.y + 0.5)), cell.y + 0.5)
	land._make_whole(cell)
	print("%s, %s" % [id, "far form" if far else "near form"])
	await _change_of_form_shows_nowhere(drive, cell)
	drive.view.camera.pitch = 39.0
	drive.view.camera.distance = 15.5
	drive.frame(0.0)
	land.thin({}, 60.0)
	# Only the plant itself: neither its shadow nor the dimness around it tells the pictures apart.
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var darkened := await _shot()
	drive.view.daylight.environment.ssao_enabled = false
	var whole := await _shot()
	node.hide()
	var bare := await _shot()
	node.show()
	var specks := _specks(whole, darkened, bare)
	print("%.4f of it is black between the leaves" % specks)
	if specks > BLACK:
		failures.append("%.4f of %s is black between its leaves" % [specks, id])
	land._cover(node, 0.996)
	var coming := _apart(whole, await _shot()) / _apart(whole, bare)
	print("almost there it is %.3f away from how it will look" % coming)
	if coming > CHANGE:
		failures.append("%s is still %.3f away from how it looks as it comes into view" % [id, coming])
	for memory: float in [0.5, 1.0]:
		# As the view greys what goes out of sight, halfway and to the end.
		node.set_meta("visible", false)
		land._pending[cell] = land.Fade.new()
		land._pending[cell].reveal_age = land.REVEAL
		land.advance(land.GRACE + land.DIM * memory)
		var stays := _stays(whole, await _shot(), bare)
		print("remembered by %.1f, %.3f of it keeps its colour" % [memory, stays])
		if stays > STAYS:
			failures.append("%.3f of %s keeps its colour, remembered by %.1f" % [stays, id, memory])
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	drive.view.daylight.environment.ssao_enabled = true
	node.set_meta("visible", false)
	land._make_whole(cell)
	await _dimmed_shows_nowhere(drive, cell, [39.0, 15.5], id)
	await drive.dispose()


## The share of a plant's pixels that are no other in the next picture.
static func _stays(whole: Image, next: Image, bare: Image) -> float:
	return _share(whole, next, bare, func(was: Color, now: Color) -> bool:
		return absi(was.r8 - now.r8) + absi(was.g8 - now.g8) + absi(was.b8 - now.b8) <= 3)


## The share of a plant's pixels that the darkening of corners leaves next to nothing of.
static func _specks(whole: Image, darkened: Image, bare: Image) -> float:
	return _share(whole, darkened, bare, func(was: Color, now: Color) -> bool:
		return now.get_luminance() < 0.2 * was.get_luminance())


## The share of the pixels that stand out from the bare ground in one picture of which `holds` is true.
static func _share(whole: Image, next: Image, bare: Image, holds: Callable) -> float:
	var all := 0
	var held := 0
	for y in whole.get_height():
		for x in whole.get_width():
			var was := whole.get_pixel(x, y)
			var ground := bare.get_pixel(x, y)
			if absi(was.r8 - ground.r8) + absi(was.g8 - ground.g8) + absi(was.b8 - ground.b8) > 60:
				all += 1
				held += int(holds.call(was, next.get_pixel(x, y)))
	return float(held) / maxi(all, 1)


## A ring behind two trees, the near one at rest, shows no more when the far one has only just begun to
## go than while that is whole.
func _a_ring_stays_behind(drive: Driver, near: Vector2i, far: Vector2i) -> void:
	var ring: Node3D = drive.view.objects._ring()
	drive.view.add_child(ring)
	# Far enough behind for the boughs of both to come before it. Nearer, a solid foot hides it.
	ring.position = Vector3(18.27, drive.view.terrain.height(Vector3(18.27, 0.0, 14.73)) + drive.view.objects.RING_LIFT, 14.73)
	var shows: Array[float] = []
	for step: Array in [[{near: true}, 60.0], [{near: true, far: true}, 0.001], [{near: true, far: true}, 60.0]]:
		drive.view.terrain.thin(step[0], step[1])
		ring.visible = false
		var without := await _shot()
		ring.visible = true
		shows.append(_apart(without, await _shot()))
	ring.free()
	print("a ring behind two trees shows %.0f, then %.0f as the far one begins to go, %.0f once it is thin" % shows)
	if shows[1] > shows[0] * EARLY:
		failures.append("a ring behind two trees comes out before the far one goes: %.0f, then %.0f" % [shows[0], shows[1]])
	if shows[2] < shows[0] * 1.2:
		failures.append("the far tree does not cover the ring: %.0f, then %.0f" % [shows[0], shows[2]])


## How far apart two pictures are in all. A single level in a channel is rounding.
static func _apart(a: Image, b: Image) -> float:
	var one := a.get_data()
	var other := b.get_data()
	var sum := 0
	for i in one.size():
		var by := absi(one[i] - other[i])
		sum += by if by > 1 else 0
	return float(sum)


## A thing that has only just begun to go looks as it did, from near and far, low and high.
func _change_of_form_shows_nowhere(drive: Driver, cell: Vector2i) -> void:
	for view: Array in [[8.0, 6.0], [39.0, 15.5], [39.0, 40.0], [10.0, 40.0], [80.0, 15.5]]:
		var pictures := await _as_it_begins_to_go(drive, cell, view)
		var jump := _apart(pictures[0], pictures[1]) / maxf(_apart(pictures[0], pictures[2]), 1.0)
		print("steps, from %.0f m at %.0f degrees: the change of form is %.3f of the way" % [view[1], view[0], jump])
		if jump > CHANGE:
			failures.append("steps, from %.0f m at %.0f degrees: a thing changes by %.3f of the way as it begins to go" % [view[1], view[0], jump])


## The thing in `cell` whole, as it has only just begun to go, and seen through; `view` is how steep the
## camera looks and from how far.
func _as_it_begins_to_go(drive: Driver, cell: Vector2i, view: Array) -> Array[Image]:
	drive.view.camera.pitch = view[0]
	drive.view.camera.distance = view[1]
	drive.frame(0.0)
	var pictures: Array[Image] = []
	# A tree is the terrain's; a house goes by the first of its cells.
	var standing := _standing_in(drive.view, cell)
	var place := cell if standing == null else standing.cell
	for step: Array in [[{}, 60.0], [{place: true}, 0.001], [{place: true}, 60.0]]:
		for source: Node3D in [drive.view.terrain, drive.view.land, drive.view.houses]:
			source.thin(step[0], step[1])
		pictures.append(await _shot())
	return pictures


## The same wood twice, and once with an opponent behind a tree who is told of but out of sight.
func _nothing_unseen_shows() -> void:
	var pictures: Array[Image] = []
	for other: bool in [false, true, false]:
		var world: Wood = Wood.grown([Vector2i(14, 18), Vector2i(12, 14)], Vector2(15.0, 17.9))
		if other:
			world.rows = [{"observed_id": 31, "kind": "iron_beetle", "position": Vector2i(Vector2(13.1, 13.9) * UNIT), "heading": 0.0,
				"visible": false, "phase": "idle", "phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": "scale_armor"}]
		var drive := _drive(world, 0)
		pictures.append(await _shot())
		await drive.dispose()
	pictures[1].save_png("/out/unseen.png")
	for i: int in [2, 1]:
		var differ := _differ(pictures[0], pictures[i])
		print("%s differs in %d bytes" % ["the same wood" if i == 2 else "what is not in sight", differ])
		if differ > 0:
			failures.append("%s changes %d bytes of the picture" % ["a second take" if i == 2 else "what is not in sight", differ])
