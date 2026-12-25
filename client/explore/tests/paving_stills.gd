extends SceneTree
## Stills of a town's paving where the traveller starts, laid by hand over the land as it is
## drawn, since no land has any yet: a street with its footways, a lane without, a lane across the
## street, and the country road going on at the street's end. Test ground, not the game's.
## Writes /out/street.png, /out/lane.png, /out/end.png and /out/wide.png. Each is drawn once more with
## the ground of a chunk that has water, far from its shore, which has to give the same picture.
## Through tools/offscreen/run.sh.

const Driver := preload("res://explore/tests/driver.gd")
const JourneyStart := preload("res://explore/tests/journey_start.gd")
const Port := preload("res://explore/world_port.gd")
const Kit := preload("res://explore/v1_look/kit.gd")
const SHORE := preload("res://explore/water/shore.gdshader")
const CALL := 0.25
## Where the traveller stands on the street's own axes in each still, and how far the wheel is
## rolled back.
const STANDS := {"street": [Vector2i(-6, -2), 0], "lane": [Vector2i(5, 6), 0], "end": [Vector2i(-15, 1), 0], "wide": [Vector2i(-3, 0), 7]}

var _saves := DirAccess.create_temp("paving")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	JourneyStart.at(_saves, 10, 0)
	for title: String in STANDS:
		var texts := Port.definitions()
		var begun: Dictionary = GocchaExplore.expedition(Port.SEED, GocchaExplore.DEFAULT_RADIUS_M, texts[0], texts[1], texts[2], texts[3], texts[4])
		begun.world.begin_at(FileAccess.get_file_as_string(Port.start_file))
		RenderingServer.render_loop_enabled = false
		var drive := Driver.new(self, begun.world)
		var view: Node3D = drive.view
		view.get_node("JourneySave").path = _saves.get_current_dir().path_join("journey")
		current_scene = view
		drive.frame(0.0)
		for i in STANDS[title][1]:
			drive.wheel(MOUSE_BUTTON_WHEEL_DOWN)
		for i in 12:
			drive.frame(CALL)
		_lay(view.terrain, Vector2i(drive.here().floor()) - STANDS[title][0])
		for node: Node in view.find_children("Cell_*", "Node3D", true, false):
			node.visible = false
		RenderingServer.render_loop_enabled = true
		var dry := await _drawn()
		dry.save_png("/out/%s.png" % title)
		_beside_water(view.terrain)
		var wet := await _drawn()
		await drive.dispose()
		var unlike := _unlike(dry, wet)
		print("%s: %d bytes painted otherwise in a chunk with water" % [title, unlike])
		if unlike >= 100:
			wet.save_png("/out/%s_beside_water.png" % title)
			push_error("%s: the ground is painted otherwise in a chunk with water" % title)
			quit(1)
			return
	print("GOCCHA_PAVING_STILLS_OK")
	quit()


func _drawn() -> Image:
	for i in 2:
		await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


## In how many bytes two pictures differ by more than the rounding of two shaders.
static func _unlike(one: Image, other: Image) -> int:
	var a := one.get_data()
	var b := other.get_data()
	var count := 0
	for i in a.size():
		if absi(a[i] - b[i]) > 4:
			count += 1
	return count


## Paints every chunk's ground as if its water lay far off.
func _beside_water(terrain: Node3D) -> void:
	var material := ShaderMaterial.new()
	material.shader = SHORE
	Kit.paint(material)
	var far := Image.create(1, 1, false, Image.FORMAT_RF)
	far.set_pixel(0, 0, Color(-9.0, 0, 0))
	material.set_shader_parameter("shore", ImageTexture.create_from_image(far))
	for key: Vector2i in terrain._chunks:
		var ground := terrain._chunks[key].get_node_or_null("Ground") as MeshInstance3D
		if ground != null:
			ground.material_override = material


static func ground_at(at: Vector2i) -> String:
	var lane := at.x >= 4 and at.x <= 6 and at.y > 1 and at.y < 20
	var across := at.x >= -10 and at.x <= -8 and absi(at.y) > 1 and absi(at.y) < 14
	if at.x < -18:
		return "road" if at.y == 0 else "grass"
	if at.x > 26:
		return "grass"
	if absi(at.y) <= 1 or lane or across:
		return "cartway"
	return "footway" if absi(at.y) <= 3 else "grass"


func _lay(terrain: Node3D, here: Vector2i) -> void:
	var flat: int = terrain.corners(here).x
	for key: Vector2i in terrain._chunks.keys():
		var data: Dictionary = terrain._terrain(key)
		if data.is_empty():
			continue
		var ground: PackedByteArray = data.ground
		var natural: PackedByteArray = data.natural
		var heights: PackedByteArray = data.heights
		for y in data.size.y + 1:
			for x in data.size.x + 1:
				var at: Vector2i = data.origin + Vector2i(x, y) - here
				if absi(at.x) > 34 or absi(at.y) > 24:
					continue
				heights[y * (data.size.x + 1) + x] = flat
				if x < data.size.x and y < data.size.y:
					ground[y * data.size.x + x] = data.ground_names.find(ground_at(at))
					natural[y * data.size.x + x] = 0
		data.ground = ground
		data.natural = natural
		data.heights = heights
		terrain._rebuild(key)
