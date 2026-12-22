extends "res://explore/tests/fallen_pickup_test.gd"
## The same rule through ordinary play on the seeded region.

## How many supplies are left lying where the journey began.
const LEFT := 3
const SALVE := "薬草軟膏"
## A window in which the folio would reach the status panel if it did not make room (#171).
const LOW := Vector2i(1080, 640)

## The ids _hovered pointed at last.
var pointed: Array[int] = []


func _story(dir: String) -> String:
	var failure := await _alike()
	if failure == "":
		failure = await _journey(dir.path_join("slot"))
	if failure == "":
		print("GOCCHA_FALLEN_PICKUP_JOURNEY_TEST_OK")
	return failure


## Things with one name are told apart by the ids they are observed under, and gathering ends at
## the first G that takes nothing.
func _alike() -> String:
	root.size = Driver.game_window()
	var world := Ground.new(ScriptedWorld.meadow(Vector2i(17, 17)), START)
	world.names[93] = world.names[HERB]
	world.carried[8] = world.carried[7]
	var drive := Driver.new(self, world)
	drive.frame(0.0)
	var stuck := drive.gather()
	var failure := "" if world.attempts == [HERB] and stuck.contains("薬草 (%d)" % HERB) and stuck.contains("unavailable") \
			else "a refused G asked for %s and reads: %s" % [world.attempts, stuck]
	world.fallen = true
	drive.tap(KEY_TAB)
	await _look(drive, true)
	if failure == "":
		failure = await _hovered(drive, true)
	if failure == "" and pointed != [HERB, 93, 94, 71, 7, 8]:
		failure = "among things alike the pointer met only %s" % [pointed]
	await drive.dispose()
	return failure


## Beaten down on the seeded region with supplies in sight behind, then brought back by F9.
## The beetle keeps to its place, so ordinary play leaves nothing at the feet of the fallen.
func _journey(path: String) -> String:
	root.size = Driver.game_window()
	var drive := Driver.new(self, null, null, await _open(path))
	var port: RefCounted = drive.view.port
	drive.frame(STEP)
	var failure := drive.gather(LEFT, STEP)
	if failure != "":
		return failure
	drive.tap(KEY_F5)
	if drive.view.pickup.target == 0 or not FileAccess.file_exists(path):
		return "no supply was offered before the fight"
	var bag: Dictionary = port.objects.bag
	failure = _beaten(drive)
	if failure != "":
		return failure
	var seen: Array = port.objects.items.filter(func(item: Dictionary) -> bool: return item.visible)
	var reach: float = seen.map(func(item: Dictionary) -> float:
		return Vector2(item.position - port.snapshot.player.position).length() / GocchaExplore.UNITS_PER_TILE).min() if seen else INF
	if seen.size() != LEFT or reach < 1.0:
		return "%d supplies in sight, the nearest %.1f tiles away" % [seen.size(), reach]
	print("fell with %d supplies in sight, the nearest %.1f tiles away" % [seen.size(), reach])
	for open: bool in [false, true]:
		if open:
			drive.tap(KEY_TAB)
		await _settle()
		failure = await _nothing_offered(drive, open)
		if failure == "":
			failure = await _hovered(drive, open)
		if failure == "" and not await _still("fallen_" + ("open" if open else "closed")):
			failure = "no capture"
		if failure != "":
			return failure
	# Only an order that was really given is told why it is refused, and once.
	var asked: int = port.issued.size()
	var vitals: Dictionary = port.snapshot.vitals
	_double(_piece(drive, SALVE).get_center())
	await _look(drive, true)
	failure = _unmoved(port, asked, BagContract.USE, bag, vitals)
	if failure != "" or _falls_told(drive) != [FALLEN_TOLD] or drive.view.pickup.target != 0:
		return "the salve after the fall: %s, told %s" % [failure, _falls_told(drive)]
	if not await _still("refused_open"):
		return "no capture"
	if port.objects.items.size() != LEFT:
		return "the ground changed"
	drive.tap(KEY_F9)
	drive.tap(KEY_F9)
	await scene_changed
	current_scene.set_process(false)
	drive = Driver.new(self, null, null, current_scene)
	port = current_scene.port
	drive.frame(0.0)
	await _settle()
	if not _prompt(drive, false).contains("足もと　") or not await _still("restored"):
		return "F9 does not offer the supplies again: " + _prompt(drive, false)
	failure = await _load_in_sight(drive)
	if failure != "":
		return failure
	drive.tap(KEY_G)
	drive.frame(STEP)
	return "" if port.objects.items.size() == LEFT - 1 else "G did not take a supply after F9"


## The pointer over every supply in sight and, in the open folio, over every piece, each by the id
## it is observed under: that orders nothing, chooses nothing on the ground and tells nothing of
## the fall.
func _hovered(drive: Driver, open: bool) -> String:
	var port: RefCounted = drive.view.port
	var folio: Inventory = _folio(drive)
	var asked: int = port.issued.size()
	pointed.clear()
	for item: Dictionary in port.objects.items + (port.objects.bag.items if open else []):
		var id: int = item.observed_id
		var carried := not item.has("position")
		var at := _piece_of(drive, id).get_center() if carried else \
				root.get_camera_3d().unproject_position(drive.view.objects._markers[id].global_position)
		_motion(at)
		drive.frame(0.0)
		await process_frame
		if carried:
			OS.delay_msec(Card.ITEM_DELAY_MS + 10)
			folio.card.layout(folio.size, at)
			var shown := folio.card.find_children("*", "Label", true, false).any(func(l: Label) -> bool: return l.text.begins_with(item.name))
			if not folio.card.visible or not shown or folio._hovered_id != id:
				return "the pointer over the bag's %s (%d) shows the card of %d" % [item.name, id, folio._hovered_id]
		if port.issued.size() != asked or drive.view.pickup.target != 0 or not _falls_told(drive).is_empty():
			return "the pointer over %s (%d) sent %s, chose %d, told %s" % [
					item.name, id, port.issued.slice(asked), drive.view.pickup.target, _falls_told(drive)]
		pointed.append(id)
	return ""


## With the bag open in LOW, the panel's load can be read in full beside the folio.
func _load_in_sight(drive: Driver) -> String:
	root.size = LOW
	drive.tap(KEY_TAB)
	await _look(drive, true)
	await _settle()
	var panel: Control = drive.view.status_panel
	var book: Rect2 = _folio(drive).book.get_global_rect()
	if not panel.weight_pill.is_visible_in_tree() or not _folio(drive).book.visible \
			or book.intersects(panel.get_global_rect()) or not root.get_visible_rect().encloses(book):
		return "in %s the folio %s meets the panel %s" % [LOW, book, panel.get_global_rect()]
	if not await _still("restored_open_1080x640"):
		return "no capture"
	drive.tap(KEY_TAB)
	root.size = Driver.game_window()
	await _look(drive, true)
	return ""


## Every shown line that speaks of the fall.
func _falls_told(drive: Driver) -> Array:
	return drive.view.find_children("*", "Label", true, false) \
			.filter(func(l: Label) -> bool: return l.is_visible_in_tree() and l.text.contains("倒れ")) \
			.map(func(l: Label) -> String: return l.text)
