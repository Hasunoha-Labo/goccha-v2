extends SceneTree
## The map of the floors the character is not on, with a raw mouse: from the crypt to the land above
## and back by the marks of the ways between them, and while the character goes on.

const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const Port := preload("res://explore/world_port.gd")
const Walk := preload("res://explore/chart/chart_walk.gd")
const Chart := preload("res://explore/chart/chart_window.gd")
const Floor := preload("res://explore/chart/chart_floor.gd")
const Marks := preload("res://explore/chart/chart_marks.gd")
const ChartTest := preload("res://explore/chart/chart_test.gd")

var drive: Driver
## What was known above ground on leaving it.
var above := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Driver.game_window()
	var world: Object = Port.begin(Port.SEED).world
	var port := Port.new(world)
	port.observe()
	var unseen := _leading(port)
	for at in Walk.ENTRANCE:
		port.move_to(Vector3(at.x, 0, at.y))
		for i in 200:
			port.advance(0.25)
			port.observe()
			if port.snapshot.player.destination == null:
				break
	unseen += _leading(port)
	above = port.known_features()
	port.use_stairs()
	drive = Driver.new(self, world)
	# The screen is laid out first.
	for i in 3:
		drive.frame()
		await process_frame
	await CaseRunner.run(self, [
			func() -> String: return "%d ways lead on before any was taken" % unseen if unseen > 0 or above.is_empty() else "",
			_the_land_above_is_as_it_was_left, _back_by_the_other_end, _a_drag_leads_nowhere, _a_drag_ends_where_the_known_land_does, _the_floor_stood_on_goes_on_being_learnt,
			_fits_every_window, _the_stairs_end_it,
			_counts_only_storeys_it_knows, _a_floor_opens_as_large_as_it_fits, _no_floor_opens_too_small_or_too_large, _a_floor_below_fills_the_view, _a_zoom_outlasts_the_window],
			func() -> void: await drive.dispose(), func(ran: int) -> String: return "chart floors: %d cases" % ran)


func _leading(port: Port) -> int:
	return port.snapshot.entities.filter(func(entity: Dictionary) -> bool:
		return not port.floor_beyond(port.floor_number(), entity.id).is_empty()).size()


func _chart() -> Chart:
	return drive.view.chart


## Where on the screen the only mark of that kind lies.
func _mark(kind: String) -> Vector2:
	var found := _chart().marks.filter(func(mark: Marks.Mark) -> bool: return mark.place.kind == kind)
	return _chart()._paper.global_position + found[0].rect.get_center() if found.size() == 1 else Vector2.INF


func _open() -> void:
	if not _chart().visible:
		drive.tap(KEY_M)
	_chart().go_back()
	drive.frame(0.0)


## Presses the mark of the way up, at the character's own feet.
func _look_up() -> String:
	_open()
	var at := _mark("up")
	if not at.is_finite() or not _chart()._way_hint.visible:
		return "no way up on the map (open %s, below %s, %s): %s" % [_chart().visible, drive.view.port.is_below(), _chart()._places.size(), _chart().marks.map(func(mark: Marks.Mark) -> String: return mark.place.kind)]
	drive.click(MOUSE_BUTTON_LEFT, at)
	drive.frame(0.0)
	return "" if _chart().away != null else "the mark of the way up leads nowhere"


func _the_land_above_is_as_it_was_left() -> String:
	var failure := _look_up()
	if failure != "":
		return failure
	var chart := _chart()
	var there := chart._shown_land()
	if there == chart.land or there._known != above.features or there.size == chart.land.size:
		return "another land than the one left"
	if chart._picture.hero.is_finite() or chart._title_text.text != "地上" or not chart._back.visible:
		return "character %s, called %s, back %s" % [chart._picture.hero, chart._title_text.text, chart._back.visible]
	# It is what is drawn, though both lands were made as often.
	for layer in there.textures:
		if chart._picture._paint.get_shader_parameter(layer) != there.textures[layer]:
			return "the %s of another floor is drawn" % layer
	for place in chart._places:
		if not there.seen(Vector2i(place.at)):
			return "a %s at %s, of which nothing is known" % [place.kind, place.at]
	var from: Vector2 = Walk.ENTRANCE[-1]
	return "" if chart.middle.distance_to(from) < 1.5 else "it opens on %s, not on the entrance at %s" % [chart.middle, from]


func _back_by_the_other_end() -> String:
	var chart := _chart()
	drive.click(MOUSE_BUTTON_LEFT, _mark("crypt"))
	drive.frame(0.0)
	if chart.away != null or not chart._picture.hero.is_finite() or chart._title_text.text != "墓所 地下1階" or chart._picture._paint.get_shader_parameter("known") != chart.land.textures.known:
		return "the entrance does not lead back to the floor stood on"
	var failure := _look_up()
	if failure != "":
		return failure
	drive.click(MOUSE_BUTTON_LEFT, chart._back.get_global_rect().get_center())
	drive.frame(0.0)
	return "" if chart.away == null and chart.follows else "not back at the character"


func _a_drag_leads_nowhere() -> String:
	_open()
	var from := _mark("up")
	for to: Vector2 in [from + Vector2(30, 0), from + Vector2(6, 4)]:
		for step: Array in [[from, true], [to, false]]:
			var press := InputEventMouseButton.new()
			press.button_index = MOUSE_BUTTON_LEFT
			press.pressed = step[1]
			press.position = step[0]
			press.global_position = step[0]
			root.push_input(press, true)
		drive.frame(0.0)
		if _chart().away != null:
			return "a drag to %s changed the floor" % (to - from)
	return ""


## Where a drag ends tells how far the known land goes, on either floor, and not how large the floor is.
func _a_drag_ends_where_the_known_land_does() -> String:
	for other: bool in [false, true]:
		var failure := ""
		if other:
			failure = _look_up()
		else:
			_open()
		if failure != "":
			return failure
		var chart := _chart()
		var land := chart._shown_land()
		var known := Rect2i()
		for y in land.size.y:
			for x in land.size.x:
				if land.shown(Vector2i(x, y)):
					known = Rect2i(x, y, 1, 1) if not known.has_area() else known.merge(Rect2i(x, y, 1, 1))
		if known == Rect2i(Vector2i.ZERO, land.size):
			return "the whole floor is known"
		var at := chart._paper.get_global_rect().get_center()
		for towards: Vector2 in [Vector2.ONE, -Vector2.ONE]:
			for held: Array in [[true, 0], [true, 60], [false, 0]]:
				for i in held[1]:
					var motion := InputEventMouseMotion.new()
					motion.position = at
					motion.relative = towards * 300.0
					motion.button_mask = MOUSE_BUTTON_MASK_LEFT
					root.push_input(motion, true)
				if held[1] == 0:
					var press := InputEventMouseButton.new()
					press.button_index = MOUSE_BUTTON_LEFT
					press.pressed = held[0]
					press.position = at + towards * 9.0 * float(not held[0])
					root.push_input(press, true)
			var end := Vector2(known.position if towards.x > 0.0 else known.end)
			if chart.middle.distance_to(end) > 0.01:
				return "a drag of the land %s ends at %s, the known land at %s" % ["above" if other else "below", chart.middle, end]
	return ""


func _the_floor_stood_on_goes_on_being_learnt() -> String:
	var failure := _look_up()
	if failure != "":
		return failure
	var chart := _chart()
	var port: RefCounted = drive.view.port
	var before: int = port.known_land().size()
	var hero: Vector3 = port.player_point()
	port.move_to(Vector3(13.5, 0, 18.5))
	for i in 240:
		drive.frame()
	if port.player_point().distance_to(hero) < 2.0 or port.known_land().size() <= before:
		return "nothing new was seen"
	if chart.away == null or chart._shown_land()._known != above.features:
		return "the walk below changed the map of the land above"
	chart.go_back()
	drive.frame(0.0)
	return "" if chart.land._known == port.known_features().features else "the map below missed what was seen meanwhile"


func _fits_every_window() -> String:
	var failure := ""
	for window in ChartTest.WINDOWS:
		root.size = window
		for i in 3:
			drive.frame()
			await process_frame
		_look_up()
		drive.frame(0.0)
		var chart := _chart()
		var parts: Array = [chart._back, chart._hints, chart._way_hint, chart._title, chart._north, chart._close].filter(func(part: Control) -> bool: return part.visible)
		for i in parts.size():
			var rect: Rect2 = parts[i].get_rect()
			if not Rect2(Vector2.ZERO, chart._paper.size).encloses(rect) or parts.slice(i + 1).any(func(other: Control) -> bool: return rect.intersects(other.get_rect())):
				failure = "%s: %s at %s of %s" % [window, parts[i].name, rect, chart._paper.size]
		if chart.away == null:
			failure = "%s: the way up does not show the land above" % window
	root.size = Driver.game_window()
	drive.frame()
	return failure


func _the_stairs_end_it() -> String:
	var port: RefCounted = drive.view.port
	_open()
	port.move_to(port.point(port.stairs.return_at, 0))
	for i in 400:
		drive.frame()
	var failure := _look_up()
	if failure != "":
		return failure
	drive.view._take_stairs()
	drive.frame()
	var chart := _chart()
	drive.frame()
	if port.is_below() or chart.away != null or not chart.follows or chart.land._known != port.known_features().features:
		return "below %s, another floor on the map %s" % [port.is_below(), chart.away != null]
	return ""


## Floors one below another, of which the ways between some are known.
class Storeys:
	extends RefCounted
	## By the number of a floor, the one its way up is known to lead to.
	var up := {}
	var here := 0

	func is_below() -> bool:
		return here != 0

	func floor_number() -> int:
		return here

	func floor_memory(which: int) -> Dictionary:
		return {"place": "crypt" if which else "", "entities": [{"id": 1, "leads": "down"}, {"id": 2, "leads": "up"}, {"id": 3, "leads": "out"}]}

	func floor_beyond(which: int, id: int) -> Dictionary:
		if id == 3:
			return {"floor": 0}
		return {"floor": up[which]} if id == 2 and up.has(which) else {}


## A floor reached by a back way has no number until the ways between it and the entrance were seen.
func _counts_only_storeys_it_knows() -> String:
	var port := Storeys.new()
	for case: Array in [[{}, [0, 0, 0, 0]], [{1: 0}, [0, 1, 0, 0]], [{1: 0, 3: 2}, [0, 1, 0, 0]], [{1: 0, 2: 1, 3: 2}, [0, 1, 2, 3]]]:
		port.up = case[0]
		for which in 4:
			port.here = which
			var depth := Floor.depth(port, which)
			if depth != case[1][which]:
				return "floor %d counts as storey %d where %s are known" % [which, depth, case[0]]
	return ""


## All that is known of the small floor is on the map at once and larger than the land above, which opens
## as wide as ever.
func _a_floor_opens_as_large_as_it_fits() -> String:
	var chart := _chart()
	var failure := ""
	for window in ChartTest.WINDOWS:
		root.size = window
		for i in 3:
			drive.frame()
			await process_frame
		_open()
		if chart.step != Chart.OPENS_AT:
			failure = "%s: the land above opens at step %d" % [window, chart.step]
		drive.click(MOUSE_BUTTON_LEFT, _mark("crypt"))
		drive.frame(0.0)
		if chart.away == null:
			failure = "%s: the crypt does not open" % window
			continue
		if chart.step == Chart.OPENS_AT:
			failure = "%s: so little of the crypt opens as wide as the land" % window
		var ground := chart._shown_land()
		for i in ground._known.size():
			if ground._known[i] != 0 and chart._picture.tray.inside(chart._picture.tray.foot(Vector2(i % ground.size.x, i / ground.size.x) + Vector2(0.5, 0.5))) < 0.0:
				failure = "%s: at %d pixels a cell some of the crypt is outside" % [window, chart.SCALES[chart.step]]
	root.size = Driver.game_window()
	drive.frame()
	return failure


## Over floors and windows of any size: no closer step would do, and only the widest may be too close.
func _no_floor_opens_too_small_or_too_large() -> String:
	var random := RandomNumberGenerator.new()
	random.seed = 115
	var steps := {}
	for i in 2000:
		var wide := Vector2(random.randf_range(1, 200), random.randf_range(1, 200))
		var room := Vector2(random.randf_range(300, 2600), random.randf_range(300, 1500))
		var step := Chart.fitting(wide, room)
		steps[step] = true
		for other in Chart.SCALES.size():
			var fits := wide.x * Chart.SCALES[other] <= room.x - 2.0 * Chart.FREE.x and wide.y * Chart.SCALES[other] <= room.y - 2.0 * Chart.FREE.y
			if step < Chart.OPENS_AT or other > step and fits or other == step and not fits and step > Chart.OPENS_AT:
				return "%s cells in %s pixels open at step %d" % [wide, room, step]
	return "" if steps.size() == 3 else "only steps %s" % [steps.keys()]


## Below ground the map goes along with the character no further than the floor is known: all of it is
## there where it fits, and they always are.
func _a_floor_below_fills_the_view() -> String:
	var random := RandomNumberGenerator.new()
	random.seed = 116
	var whole := 0
	for i in 2000:
		var known := Rect2(random.randf_range(0, 900), random.randf_range(0, 900), random.randf_range(3, 200), random.randf_range(3, 200))
		var half := Vector2(random.randf_range(5, 120), random.randf_range(5, 120))
		var at := known.position + known.size * Vector2(random.randf(), random.randf())
		var view := Rect2(Chart.kept_in(at, known, half) - half, half * 2.0).grow(0.01)
		whole += int(view.encloses(known))
		if not view.has_point(at) or view.encloses(known) != (known.size.x <= view.size.x and known.size.y <= view.size.y):
			return "%s of %s is seen from %s" % [view, known, at]
	return "" if whole > 200 and whole < 1800 else "%d floors fit" % whole


## The step the player zoomed to lasts while they are on the floor.
func _a_zoom_outlasts_the_window() -> String:
	_open()
	var chart := _chart()
	drive.click(MOUSE_BUTTON_WHEEL_DOWN, chart._paper.get_global_rect().get_center())
	var step := chart.step
	for i in 2:
		drive.tap(KEY_M)
		drive.frame()
	return "" if chart.visible and step < Chart.OPENS_AT and chart.step == step else "opened again at step %d, left at %d" % [chart.step, step]
