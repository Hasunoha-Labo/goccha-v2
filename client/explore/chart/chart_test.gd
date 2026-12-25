extends SceneTree
## The map of known land in the game, with raw keys and mouse: what is on it for several worlds and
## after a load, above ground and below, and how its window behaves among the others. What must
## never be on it is told by the port alone: land not within reach of a cell seen, and any place
## the character does not know.

const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const Port := preload("res://explore/world_port.gd")
const Land := preload("res://explore/chart/chart_land.gd")
const Walk := preload("res://explore/chart/chart_walk.gd")
const Marks := preload("res://explore/chart/chart_marks.gd")
const Models := preload("res://explore/chart/chart_models.gd")
const Tray := preload("res://explore/chart/chart_tray.gd")
const Model := preload("res://explore/chart/chart_model.gd")
const Chart := preload("res://explore/chart/chart_window.gd")
const Actions := preload("res://explore/ui/actions.gd")
const WINDOWS: Array[Vector2i] = [Vector2i(1360, 820), Vector2i(1920, 1080), Vector2i(660, 760), Vector2i(520, 550), Vector2i(2560, 1080), Vector2i(900, 1400)]
const SEEDS: Array[int] = [7, 21, 404]

var drive: Driver
var saves := DirAccess.create_temp("chart_test")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Driver.game_window()
	drive = Driver.new(self, Port.begin(Port.SEED).world)
	drive.frame(0.0)
	await CaseRunner.run(self, [_every_kind_of_place_and_feature_is_on_it, _only_land_known_or_near_it, _pale_land_names_no_place, _marks_only_known_places,
			_a_landmark_from_afar_opens_nothing, _same_after_a_load, _marks_lie_apart, _the_tray_is_where_it_is_seen, _no_height_tells_of_the_unknown, _no_hill_hides_anyone, _opens_and_closes, _moves_only_the_map, _a_hidden_bar_takes_no_press, _keeps_the_world_from_other_keys,
			_nothing_is_drawn_anew, _fits_every_window],
			func() -> void: await drive.dispose(), func(ran: int) -> String: return "chart: %d cases" % ran)


func _chart() -> Chart:
	return drive.view.chart


func _every_kind_of_place_and_feature_is_on_it() -> String:
	var kinds: Array = GocchaExplore.place_kinds()
	for place: Dictionary in kinds:
		var kind := Marks.kind(place)
		if not Marks.KINDS.has(kind):
			return "no mark for %s" % place
		if kind != "something" and Models.of(kind).get_aabb() == Models.of("something").get_aabb():
			return "no model for %s" % kind
	if Array(GocchaExplore.features()) != Land.FEATURES.keys().slice(1) or Land.FEATURES.values() != range(1, Land.FEATURES.size() + 1):
		return "the map knows %s, the world has %s" % [Land.FEATURES, GocchaExplore.features()]
	return "" if kinds.size() > 25 else "only %d kinds" % kinds.size()


## Walks a little in each world, and into the crypt of one, and holds the map against the port.
func _only_land_known_or_near_it() -> String:
	for number in SEEDS:
		var port := Port.new(Port.begin(number).world)
		var land := Land.new()
		land.begin(port.area_size())
		land.learn(port.observe())
		for i in 5:
			land.make(port)
			var towards := Vector2.from_angle(number + i * 1.3) * 12.0
			_learn_on_the_way(port, land, port.player_point() + Vector3(towards.x, 0, towards.y))
		land.make(port)
		var failure := _hold(land, port)
		if failure != "":
			return "world %d: %s" % [number, failure]
	var port := Port.new(Port.begin(Port.SEED).world)
	port.observe()
	var land := Land.new()
	land.begin(port.area_size())
	for at in Walk.ENTRANCE:
		_learn_on_the_way(port, land, Vector3(at.x, 0, at.y))
	if not port.use_stairs():
		return "no way into the crypt at %s" % port.player_point()
	land.begin(port.area_size())
	land.learn(port.observe())
	land.make(port)
	# M shows the floor stood on, never an empty sheet.
	var under := Vector2i(Vector2(port.snapshot.player.position) / GocchaExplore.UNITS_PER_TILE)
	return _hold(land, port) if land.seen(under) else "the crypt's map does not have the floor stood on"


func _learn_on_the_way(port: Port, land: Land, to: Vector3) -> void:
	port.move_to(to)
	for step in 60:
		port.advance(0.25)
		land.learn(port.observe())
		if port.snapshot.player.destination == null:
			return


## The ground of land known from afar is what the world tells of all land; nothing it names stands
## for a building, an entrance or a camp.
func _pale_land_names_no_place() -> String:
	var port: RefCounted = drive.view.port
	var told: Dictionary = port.terrain(Rect2i(700, 700, 128, 128))
	var chart := _chart()
	chart.land.make(port)
	if Array(told.natural_names) != Land.NATURAL or told.ground_names.size() > 16:
		return "the world tells %s and %s of its land" % [told.ground_names, told.natural_names]
	for i in told.ground_names.size():
		if not Land.GROUNDS.has(told.ground_names[i]):
			return "the map has no colour for %s" % told.ground_names[i]
		var afar: String = told.ground_names[chart.land.legend.from_afar[i]]
		if afar not in ["grass", "road", "dirt", "water", "rock", "stone", "unknown"]:
			return "%s looks like %s from afar, which tells of a place" % [told.ground_names[i], afar]
	for paving: String in ["cartway", "footway"]:
		if told.ground_names[chart.land.legend.from_afar[told.ground_names.find(paving)]] != "road":
			return "%s never seen is no road" % paving
	if chart.land.legend.looks[told.ground_names.find("unknown")] != Land.Look.BARE:
		return "ground not known is on the map"
	for cell: Vector2i in port.known_land():
		if chart.land._known[cell.y * chart.land.size.x + cell.x] != Land.FEATURES[port.land_at(cell).feature]:
			return "another thing at %s" % cell
	return ""


## Places come from the entities and sacks the character knows; people, creatures and loose things
## bring none, though all of them are in sight here.
func _marks_only_known_places() -> String:
	var port: RefCounted = drive.view.port
	var objects: Dictionary = port.objects.duplicate()
	var here: Vector2i = port.snapshot.player.position
	if objects.items.is_empty() or objects.combatants.is_empty():
		return "nothing else is in sight: %d things, %d bodies" % [objects.items.size(), objects.combatants.size()]
	objects.sacks = [{"observed_id": 9, "position": here, "visible": false, "last_seen_tick": 0}]
	var known := {Vector2(here) / GocchaExplore.UNITS_PER_TILE: true}
	for entity: Dictionary in port.snapshot.entities:
		known[Vector2(entity.cell) + Vector2(0.5, 0.5)] = true
	var places := Marks.places(port.snapshot, objects)
	for place in places:
		if not known.has(place.at) or not _chart().land.seen(Vector2i(place.at)):
			return "a %s at %s, of which nothing is known" % [place.kind, place.at]
	return "" if places.size() <= port.snapshot.entities.size() + 1 and places[0].kind == "sack" else "%d places" % places.size()


## Every cell seen on the map is one the world says is known and the other way round, no land is
## on it outside the reach of those, and of a sample inside each is there exactly if it is near.
func _hold(land: Land, port: Port) -> String:
	var known := port.known_land()
	var rows := {}
	var box := Rect2i()
	for cell: Vector2i in known:
		if not land.seen(cell):
			return "%s is known and not on the map" % cell
		if not known[cell].get("afar", false):
			box = Rect2i(cell, Vector2i.ONE) if not box.has_area() else box.merge(Rect2i(cell, Vector2i.ONE))
			rows.get_or_add(cell.y, []).append(cell.x)
	if land._known.size() - land._known.count(0) != known.size():
		return "%d cells seen, %d known" % [land._known.size() - land._known.count(0), known.size()]
	for i in range(0, land._share.get_width() * land._share.get_height(), 7):
		var square := Vector2i(i % land._share.get_width(), i / land._share.get_width())
		var here := 0
		for y in Land.SQUARE:
			for x in Land.SQUARE:
				here += int(land.seen(square * Land.SQUARE + Vector2i(x, y)))
		if land._share.get_pixelv(square).r8 != mini(here, 255):
			return "%d cells seen in the square %s, kept as %d" % [here, square, land._share.get_pixelv(square).r8]
	var pale := land._near.get_data().count(255)
	if port.is_below():
		return "" if pale == 0 else "%d cells known from afar below ground" % pale
	box = box.grow(Land.REACH).intersection(Rect2i(Vector2i.ZERO, land.size))
	if land._near.get_region(box).get_data().count(255) != pale:
		return "land outside %s" % box
	var told := [0, 0]
	for i in range(0, box.get_area(), 29):
		var cell := box.position + Vector2i(i % box.size.x, i / box.size.x)
		var near := _near(rows, cell)
		told[int(near)] += 1
		if land.shown(cell) != (near or known.has(cell)):
			return "%s shown %s, near %s" % [cell, land.shown(cell), near]
	return "" if mini(told[0], told[1]) > 50 else "too little to tell: %s" % [told]


func _near(rows: Dictionary, cell: Vector2i) -> bool:
	for y in range(cell.y - Land.REACH, cell.y + Land.REACH + 1):
		var half := int(sqrt(Land.REACH * Land.REACH - (y - cell.y) * (y - cell.y)))
		for x: int in rows.get(y, []):
			if absi(x - cell.x) <= half:
				return true
	return false


func _a_landmark_from_afar_opens_nothing() -> String:
	var port: RefCounted = drive.view.port
	var land := Land.new()
	land.begin(port.area_size())
	land.make(port)
	var at := Vector2i(300, 300)
	land.learn({at: {"feature": "landmark"}})
	land.make(port)
	if not land.seen(at) or land.shown(at + Vector2i.RIGHT):
		return "from afar: seen %s, beside it %s" % [land.seen(at), land.shown(at + Vector2i.RIGHT)]
	# Anything else noticed from afar (buildings, entrances, cave mouths, cairns) opens nothing around it either,
	# until it is later seen close by.
	var offset := 0
	for feature: String in ["house", "fence", "stones", "entrance", "shaft", "cave_mouth", ""]:
		offset += 1
		var spot := Vector2i(100 + offset * 8, 100)
		land.learn({spot: {"feature": feature, "afar": true}})
		land.make(port)
		if not land.seen(spot) or land.shown(spot + Vector2i.RIGHT) or land.shown(spot + Vector2i.DOWN):
			return "%s from afar opened land beside %s" % [feature, spot]
	var promoted := Vector2i(108, 100)
	land.learn({promoted: {"feature": "house", "afar": false}})
	land.make(port)
	var edge := promoted + Vector2i(0, Land.REACH)
	if not land.shown(edge) or land.shown(edge + Vector2i.DOWN):
		return "seen close by after afar: wrong reach at %s" % promoted
	land.learn({at + Vector2i.DOWN: {"feature": ""}})
	land.make(port)
	var far := at + Vector2i(0, 1 + Land.REACH)
	return "" if land.shown(far) and not land.shown(far + Vector2i.DOWN) else "from close by: wrong reach"


func _same_after_a_load() -> String:
	var port: RefCounted = drive.view.port
	var path := saves.get_current_dir().path_join("journey")
	if port.save_journey(path) != "":
		return "not saved"
	var again := Port.new(Port.resume_journey(path).world)
	var lands: Array[Land] = [Land.new(), Land.new()]
	for i in 2:
		lands[i].begin(port.area_size())
		# The view that goes on with a journey is told only what it has to draw.
		lands[i].learn(again.observe(true) if i else {})
		lands[i].make([port, again][i])
	var failure := _hold(lands[1], again)
	if failure != "":
		return failure
	if lands[0]._known != lands[1]._known or lands[0]._near.get_data() != lands[1]._near.get_data() \
			or lands[0]._counts != lands[1]._counts or lands[0]._sums != lands[1]._sums:
		return "other land after a load"
	var before := Marks.places(port.snapshot, port.objects)
	var after := Marks.places(again.snapshot, again.objects)
	if before.size() != after.size() or before.is_empty():
		return "%d places, %d after a load" % [before.size(), after.size()]
	for i in before.size():
		if not before[i].same(after[i]):
			return "%s became %s" % [before[i].kind, after[i].kind]
	return ""


## Over towns and places thrown anywhere, in trays of any size, at every scale.
func _marks_lie_apart() -> String:
	var luck := RandomNumberGenerator.new()
	luck.seed = 11
	var kinds: Array = Marks.KINDS.keys().filter(func(kind: String) -> bool: return kind != "settlement")
	var land := _chart().land
	var as_one := 0
	var apart := 0
	for i in 200:
		var tray := Tray.new()
		tray.lay(Vector2(luck.randi_range(300, 1600), luck.randi_range(300, 1000)))
		var found: Array[Marks.Place] = []
		for kind: String in kinds:
			for n in luck.randi_range(0, 2):
				found.append(Marks.Place.new(kind, Vector2(luck.randf_range(700, 900), luck.randf_range(700, 900)), "", found.size() + 1))
		var corner := Vector2(luck.randi_range(720, 850), luck.randi_range(720, 850))
		var along := Vector2(0, 3) if luck.randf() < 0.5 else Vector2(3, 0)
		for n in luck.randi_range(1, 24):
			var kind: String = ["house", "workshop", "chapel", "tavern_inn"][luck.randi_range(0, 3)]
			found.append(Marks.Place.new(kind, corner + along * (n / 2) + Vector2(along.y, along.x) / 3.0 * (4 * (n % 2)), "town"))
		var taken: Array[Rect2] = [Rect2(luck.randf_range(0, 200), luck.randf_range(0, 200), 120, 90)]
		for scale in Chart.SCALES:
			tray.turn_to(land, corner + Vector2(luck.randi_range(-40, 40), luck.randi_range(-40, 40)) * 5.0 / scale, scale / Tray.UNIT)
			var marks := Marks.lay(found, tray, {1: {"above": true}}, taken)
			var plates := marks.filter(func(mark: Marks.Mark) -> bool: return mark.plate.has_area())
			for a in plates.size():
				var plate: Rect2 = plates[a].plate
				if not Rect2(Vector2.ZERO, tray.picture).encloses(plate) or plate.intersects(taken[0]):
					return "the plate of %s at %s reaches out of %s or over %s" % [plates[a].place.kind, plate, tray.picture, taken]
				for b in a:
					if plate.intersects(plates[b].plate):
						return "the plates of %s and %s lie on each other at %s" % [plates[a].place.kind, plates[b].place.kind, scale]
			for mark in marks:
				if mark.leads != (mark.place.id == 1):
					return "a press on %s leads on: %s" % [mark.place.kind, mark.leads]
				if mark.size > 0.0 and (tray.inside(mark.foot) <= 0.0 or mark.foot.distance_to(tray.foot(mark.place.at)) > 0.01):
					return "%s stands at %s in %s" % [mark.place.kind, mark.foot, tray.room]
			var ones := plates.filter(func(mark: Marks.Mark) -> bool: return mark.place.kind == "settlement").size()
			var others := plates.filter(func(mark: Marks.Mark) -> bool: return mark.place.home != "" and mark.place.kind != "settlement").size()
			if ones > 1 or ones and others:
				return "%d plates for the town and %d for its houses" % [ones, others]
			as_one += ones
			apart += int(others > 0)
	return "" if mini(as_one, apart) > 30 else "too few towns: %d as one, %d apart" % [as_one, apart]


## What is seen at a pixel is what stands there, in trays of any size and wherever the map is.
func _the_tray_is_where_it_is_seen() -> String:
	var luck := RandomNumberGenerator.new()
	luck.seed = 12
	for i in 500:
		var tray := Tray.new()
		tray.lay(Vector2(luck.randi_range(300, 2600), luck.randi_range(300, 1500)))
		tray.turn_to(_chart().land, Vector2(luck.randf_range(0, 1500), luck.randf_range(0, 1500)), Chart.SCALES[i % 4] / Tray.UNIT)
		var outer := tray.room.grow(Tray.CORNER)
		for at: Vector3 in [Vector3(outer.position.x, Tray.TOP, outer.end.y), Vector3(outer.end.x, Tray.KNOB, outer.position.y), Vector3(outer.end.x, Tray.FOOT, outer.end.y)]:
			if not Rect2(Vector2.ZERO, tray.picture).has_point(tray.point(at)):
				return "the tray reaches out of a picture of %s to %s" % [tray.picture, tray.point(at)]
		var cell := tray.view().position + tray.view().size * Vector2(luck.randf(), luck.randf())
		var there := tray.foot(cell)
		if tray.under(tray.point(Vector3(there.x, 0.0, there.z))).distance_to(cell) > 0.01 or tray.inside(there) < -0.01:
			return "%s is seen at %s" % [cell, tray.under(tray.point(Vector3(there.x, 0.0, there.z)))]
	return ""


## The same land, but for its heights wherever it is not on the map `like`.
class Strange:
	extends Land
	var like: Land
	var changed := 0

	func _read(port: RefCounted) -> void:
		super(port)
		var near := like._near.get_data()
		for i in size.x * size.y:
			if like._known[i] == 0 and near[i] == 0:
				_told.heights[i / size.x * (size.x + 1) + i % size.x] = 90
				changed += 1


## How high the land lies in the tray, and with it all light on it, tells nothing of land that is not on the map.
func _no_height_tells_of_the_unknown() -> String:
	var port: RefCounted = drive.view.port
	var land := Land.new()
	var other := Strange.new()
	other.like = land
	for one: Land in [land, other]:
		one.begin(port.area_size())
		one.make(port)
	if other.changed < 1000 or land._counts.count(0.0) == land._counts.size():
		return "%d cells are not on the map, %d squares are" % [other.changed, land._counts.size() - land._counts.count(0.0)]
	return "" if land._relief.get_data() == other._relief.get_data() and land._sums == other._sums and land._counts == other._counts else "heights nobody knows change the model"


## Over whole lands with hills: no hill hides who stands behind it, and the models stand on the ground.
func _no_hill_hides_anyone() -> String:
	var luck := RandomNumberGenerator.new()
	luck.seed = 14
	var highest := 0.0
	for number in SEEDS:
		var port := Port.new(Port.begin(number).world)
		port.observe()
		var land := Land.new()
		land.begin(port.area_size())
		land.make(port)
		land._near.fill(Color.WHITE)
		land._weigh(Rect2i(Vector2i.ZERO, land.size))
		var tray := Tray.new()
		for i in 400:
			if i % 20 == 0:
				tray.lay(Vector2(1060, 740) if i == 0 else Vector2(luck.randi_range(500, 2500), luck.randi_range(400, 1400)))
			tray.turn_to(land, Vector2(luck.randf_range(100, land.size.x - 100), luck.randf_range(100, land.size.y - 100)), Chart.SCALES[i % 4] / Tray.UNIT)
			var cell := tray.middle + tray.view().size * Vector2(luck.randf_range(-0.5, 0.5), luck.randf_range(-0.5, 0.3))
			var foot := tray.foot(cell)
			highest = maxf(highest, foot.y)
			var north := tray.foot(Vector2(cell.x, tray.view().position.y + 0.5 * tray.stride()))
			if tray.point(north).y < 0.0:
				return "world %d: land at %s, at %s, is cut off at the top" % [number, cell, tray.size]
			for south in range(1, 40):
				var over: float = tray.foot(cell + Vector2(0.0, south / tray.size)).y - foot.y - south * tan(deg_to_rad(Tray.TILT))
				if over > Model.HERO:
					return "world %d: a hill hides %.1f of who stands at %s, at %s" % [number, over, cell, tray.size]
	return "" if highest > 10.0 else "no land rises over %.1f" % highest


func _opens_and_closes() -> String:
	var port: RefCounted = drive.view.port
	port.move_to(port.player_point() + Vector3(0, 0, 3))
	drive.frame(0.0)
	var goal: Vector3 = port.destination_point()
	drive.tap(KEY_M)
	drive.frame(0.0)
	if not _chart().visible or not goal.is_finite() or port.destination_point() != goal:
		return "M: open %s, walking to %s" % [_chart().visible, port.destination_point()]
	var from: Vector3 = port.player_point()
	for i in 10:
		drive.frame()
	if port.player_point().distance_to(from) < 0.2 or _chart().middle.distance_to(Vector2(from.x, from.z)) < 0.2:
		return "the walk stood still under the map"
	drive.tap(KEY_ESCAPE)
	drive.frame(0.0)
	if _chart().visible or drive.view.get_node("PauseDesk").busy() or port.destination_point() != goal:
		return "Esc: open %s, menu %s" % [_chart().visible, drive.view.get_node("PauseDesk").busy()]
	drive.tap(KEY_M)
	drive.tap(KEY_M)
	if _chart().visible:
		return "M again left it open"
	drive.tap(KEY_M)
	drive.tap(KEY_TAB)
	drive.frame(0.0)
	if _chart().visible or not drive.view.pickup.is_bag_open():
		return "Tab: map %s, bag %s" % [_chart().visible, drive.view.pickup.is_bag_open()]
	drive.tap(KEY_M)
	drive.frame(0.0)
	if not _chart().visible or drive.view.pickup.is_bag_open():
		return "M left the bag open"
	drive.tap(KEY_K)
	drive.frame(0.0)
	if _chart().visible or not drive.view.pickup.is_bag_open() or drive.view.inventory.page != "stats":
		return "K: map %s, bag %s, page %s" % [_chart().visible, drive.view.pickup.is_bag_open(), drive.view.inventory.page]
	drive.tap(KEY_M)
	drive.frame(0.0)
	return "" if _chart().visible and not drive.view.pickup.is_bag_open() else "M left the status page open"


func _moves_only_the_map() -> String:
	var chart := _chart()
	var port: RefCounted = drive.view.port
	port.stop()
	await process_frame
	drive.frame(0.0)
	var sent: int = port.issued.size()
	var camera: Dictionary = drive.view.camera.state()
	var at := chart._paper.get_global_rect().get_center() + Vector2(60, 40)
	var step := chart.step
	drive.click(MOUSE_BUTTON_WHEEL_UP, at)
	if chart.step != step + 1 or not chart.follows:
		return "the wheel led from step %d to %d" % [step, chart.step]
	var middle := chart.middle
	var on := at - chart._paper.global_position
	var held := chart.cell_at(on)
	_mouse(at, true)
	_motion(at + Vector2(-48, 32), Vector2(-48, 32), true)
	_mouse(at + Vector2(-48, 32), false)
	if chart.follows or chart.middle.distance_to(middle) < 1.0 or chart.cell_at(on + Vector2(-48, 32)).distance_to(held) > 0.01:
		return "a drag of %s led to %s" % [held, chart.cell_at(on + Vector2(-48, 32))]
	# The land under the pointer stays there.
	var under := chart.cell_at(on)
	drive.click(MOUSE_BUTTON_WHEEL_DOWN, at)
	var now := chart.cell_at(on)
	if (now - under).length() * chart.SCALES[chart.step] > 1.5:
		return "zooming led from %s to %s under the pointer" % [under, now]
	drive.click(MOUSE_BUTTON_RIGHT, at)
	drive.frame(0.0)
	if port.issued.size() != sent or drive.view.camera.state() != camera or drive.view.menu.is_open() or not chart._back.visible:
		return "the world took %s, camera %s, back %s" % [port.issued.slice(sent), drive.view.camera.state() != camera, chart._back.visible]
	drive.click(MOUSE_BUTTON_LEFT, chart._back.get_global_rect().get_center())
	drive.frame(0.0)
	var hero := Vector2(port.snapshot.player.position) / GocchaExplore.UNITS_PER_TILE
	return "" if chart.follows and chart.middle.is_equal_approx(hero) else "not back at the character"


## With nothing in the bag there is no bar, and a press there is one on the ground.
func _a_hidden_bar_takes_no_press() -> String:
	var bar: Control = drive.view.inventory.hotbar
	if bar.visible or not _chart().visible:
		return "bar %s, map %s" % [bar.visible, _chart().visible]
	drive.view.orders.give("pick_up", {"kind": "item", "id": drive.view.pickup.target})
	var given: bool = drive.view.orders.active()
	drive.click(MOUSE_BUTTON_LEFT, bar.get_global_rect().get_center())
	var goes_on: bool = drive.view.orders.active()
	drive.view.orders.end()
	drive.view.port.stop()
	return "" if given and not goes_on else "ordered %s, still so after a press on the ground: %s" % [given, goes_on]


## With things at hand and in the quick slots, also once the bag's menu was open, which puts the bag
## over the map in the order of the windows.
func _keeps_the_world_from_other_keys() -> String:
	var folio: Control = drive.view.inventory
	drive.tap(KEY_M)
	drive.frame()
	if drive.choose_at_hand("携帯食"):
		drive.tap(KEY_G)
	drive.frame()
	for i in 2:
		await process_frame
	if drive.view.pickup._choices.size() < 2 or folio.hotbar.bound.max() == 0:
		return "nothing to use or to take: %s at hand, slots %s" % [drive.view.pickup._choices, folio.hotbar.bound]
	drive.tap(KEY_M)
	drive.frame()
	var failure := _nothing_acts()
	if failure != "":
		return failure
	drive.tap(KEY_TAB)
	drive.frame()
	folio._open_context(folio.bag.rows[0])
	drive.view.windows.share()
	folio.menu.close()
	drive.view.windows.share()
	drive.tap(KEY_TAB)
	drive.tap(KEY_M)
	drive.frame()
	if folio.get_index() < _chart().get_index():
		return "the bag's menu left the windows in their order"
	failure = _nothing_acts()
	if failure != "":
		return "after the bag's menu: %s" % failure
	if drive.view.pickup.visible:
		return "the prompt looks out from behind the map"
	drive.tap(KEY_M)
	drive.frame()
	if not drive.view.pickup.visible:
		return "the prompt did not come back"
	drive.click(MOUSE_BUTTON_LEFT, _filled_slot())
	var used: Array = drive.view.port.issued.back()
	drive.tap(KEY_M)
	drive.frame()
	return "" if used[0] == "bag_action" else "the quick slot does nothing with the map closed either: %s" % [used]


func _filled_slot() -> Vector2:
	var bar: Control = drive.view.inventory.hotbar
	return bar.slots[bar.bound.find(bar.bound.max())].get_global_rect().get_center()


## Every key but those of time, the record and the map leaves the world alone save for what
## Actions.BESIDE lets through for walking; so do the quick slots themselves, which do not end what
## the character is about to do either.
func _nothing_acts() -> String:
	var port: RefCounted = drive.view.port
	var journey: Node = drive.view.get_node("JourneySave")
	var target: int = drive.view.pickup.target
	var crouched_before: bool = port.snapshot.player.crouched
	var acts := func(from: int, allowed: Array) -> Array:
		return port.issued.slice(from).filter(func(command: Array) -> bool: return command[0] not in allowed)
	journey._pending = "load"
	for code: int in range(KEY_SPACE, KEY_ASCIITILDE + 1) + range(KEY_F1, KEY_F12 + 1) + [KEY_ENTER, KEY_KP_ENTER, KEY_DELETE, KEY_BACKSPACE, KEY_INSERT]:
		var key := InputEventKey.new()
		key.physical_keycode = code
		if ["chart", "stats", "explore_pause", "journey_save", "journey_load"].any(key.is_action):
			continue
		var before: int = port.issued.size()
		drive.tap(code)
		drive.frame()
		var allowed: Array = ["set_move", "stop"]
		if &"explore_crouch" in Actions.BESIDE and key.is_action(&"explore_crouch"):
			allowed.append("set_crouched")
		var bad: Array = acts.call(before, allowed)
		if port.snapshot.player.crouched != crouched_before:
			port.set_crouched(crouched_before)
			drive.frame()
		if not bad.is_empty() or drive.view.pickup.target != target or not _chart().visible:
			return "%s under the map: %s, takes %d, map %s" % [OS.get_keycode_string(code), bad, drive.view.pickup.target, _chart().visible]
	if journey._pending != "":
		return "a key the map took left the question of the record open"
	journey._pending = "load"
	var sent: int = port.issued.size()
	drive.click(MOUSE_BUTTON_LEFT, _chart()._paper.get_global_rect().get_center())
	if journey._pending != "":
		return "a click on the map left the question of the record open"
	drive.view.orders.give("pick_up", {"kind": "item", "id": target})
	drive.click(MOUSE_BUTTON_LEFT, _filled_slot())
	var goes_on: bool = drive.view.orders.active()
	drive.view.orders.end()
	drive.frame()
	var slot_bad: Array = acts.call(sent, ["set_move", "stop"])
	if not slot_bad.is_empty() or not goes_on:
		return "a quick slot under the map: %s, the order %s" % [slot_bad, "stands" if goes_on else "ended"]
	return ""


func _nothing_is_drawn_anew() -> String:
	var chart := _chart()
	# The walk before this case runs out first.
	for i in ceili(1.0 / Driver.DT):
		drive.frame()
		await process_frame
	var drawn := [0]
	chart._over.draw.connect(func() -> void: drawn[0] += 1)
	var pictures := chart._picture.drawings
	var version := chart.land.version
	for i in 6:
		drive.frame()
		await process_frame
	if drawn[0] or chart._picture.drawings != pictures or chart.land.version != version:
		return "names drawn %d times, the model %d, %d versions, with nothing new" % [drawn[0], chart._picture.drawings - pictures, chart.land.version - version]
	drive.tap(KEY_M)
	chart.land.learn({Vector2i(10, 10): {"feature": ""}})
	drive.frame()
	return "" if chart.land.version == version else "the closed map was made anew"


func _fits_every_window() -> String:
	drive.tap(KEY_M)
	for window in WINDOWS:
		root.size = window
		await process_frame
		drive.frame(0.0)
		drive.frame(0.0)
		var chart := _chart()
		var paper := chart._paper.get_global_rect()
		if not chart.get_global_rect().encloses(paper) or minf(paper.size.x, paper.size.y) < 300.0:
			return "%s: %s on %s" % [window, paper, chart.size]
		for other: Control in [drive.view.status_panel, drive.view.inventory.hotbar]:
			if other.visible and other.get_global_rect().intersects(paper):
				return "%s: the map covers %s" % [window, other.name]
		var parts: Array = [chart._close, chart._back, chart._hints, chart._title, chart._north].filter(func(part: Control) -> bool: return part.visible)
		for a: Control in parts:
			if not paper.encloses(a.get_global_rect()):
				return "%s: %s at %s reaches out of %s" % [window, a.name, a.get_global_rect(), paper]
			for b: Control in parts:
				if a != b and a.get_global_rect().intersects(b.get_global_rect()):
					return "%s: %s lies on %s" % [window, a.name, b.name]
		var tray := chart._picture.tray
		if tray.foot(chart._hero).distance_to(Vector3(tray.room.get_center().x, tray.foot(chart._hero).y, tray.room.get_center().y)) > 0.01:
			return "%s: the character is at %s, not in the middle" % [window, tray.foot(chart._hero)]
	return ""


func _mouse(at: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = at
	event.pressed = pressed
	root.push_input(event, true)


func _motion(at: Vector2, by: Vector2, held: bool) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.relative = by
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	root.push_input(event, true)
