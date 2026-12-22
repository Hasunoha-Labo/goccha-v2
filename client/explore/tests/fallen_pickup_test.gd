extends "res://explore/tests/expedition_vitals_test.gd"
## What lies on the ground is offered to a standing traveller only. The world answers "fallen" to
## every pickup question before it looks at the distance, so without that answer told apart all
## that is in sight, however far, would read as lying at the feet.

const ScriptedWorld := preload("res://explore/tests/scripted_world.gd")
const Inventory := preload("res://explore/inventory/inventory.gd")
const START := Vector2(8.5, 8.5)
const FOOT := Vector2i(START * GocchaExplore.UNITS_PER_TILE)
const SMALL := Vector2i(520, 550)
const HERB := 42
## The F5 before the fight may still be told: these fights take less real time than its notice.
const SAVED := "旅の記録を保存しました"


## Three things in reach and one in sight beyond it, answered in World::query's order.
class Ground extends ScriptedWorld:
	var fallen := false
	var attempts: Array[int] = []
	var answers := {HERB: "", 93: "too_heavy", 94: "no_space", 71: "out_of_reach"}
	var names := {HERB: "薬草", 93: "鉄の塊", 94: "木箱", 71: "小石"}
	var carried := {7: "石材"}
	var offsets := {HERB: Vector2i(512, 0), 93: Vector2i(-512, 0), 94: Vector2i(0, 512), 71: Vector2i(0, 3072)}

	func object_snapshot() -> Dictionary:
		var items := names.keys().map(func(id: int) -> Dictionary: return {"name": names[id], "observed_id": id,
			"visible": true, "position": FOOT + offsets[id], "last_seen_tick": 0})
		return {"items": items, "residents": [], "combatants": [{"observed_id": 0, "kind": "player",
				"position": FOOT, "heading": 0.0, "phase": "fallen" if fallen else "idle", "phase_start_tick": 0,
				"phase_end_tick": 0, "weapon": "", "armor": "", "hp": 0 if fallen else 25, "max_hp": 36}],
			"bag": {"items": carried.keys().map(func(id: int) -> Dictionary: return {"name": carried[id],
				"observed_id": id, "count": 1, "weight_g": 800, "slot": "", "equipped": false, "identified": true,
				"description": "", "appearance": "", "actions": ["move"], "x": carried.keys().find(id), "y": 0,
				"width": 1, "height": 1, "rotated": false, "retry_tick": null}),
				"used_slots": carried.size(), "max_slots": 32, "weight_g": 800 * carried.size(), "max_weight_g": 29000}}

	func query_pick_up(id: int) -> String:
		return "fallen" if fallen else answers[id]

	func pick_up(id: int, _x := -1, _y := -1) -> String:
		attempts.append(id)
		return "fallen" if fallen else "unavailable"


func _story(_dir: String) -> String:
	var failure := ""
	for window: Vector2i in [Driver.game_window(), SMALL]:
		for open: bool in [false, true]:
			if failure == "":
				failure = await _fixture(window, open)
				failure = "" if failure == "" else "%s, bag %s: %s" % [window, "open" if open else "closed", failure]
	root.size = Driver.game_window()
	if failure == "":
		print("GOCCHA_FALLEN_PICKUP_TEST_OK")
	return failure


func _fixture(window: Vector2i, open: bool) -> String:
	root.size = window
	var world := Ground.new(ScriptedWorld.meadow(Vector2i(17, 17)), START)
	var drive := Driver.new(self, world)
	var failure := await _stand_fall_stand(drive, world, open)
	await drive.dispose()
	return failure


func _stand_fall_stand(drive: Driver, world: Ground, open: bool) -> String:
	var hud: Label = drive.view.pickup
	drive.frame(0.0)
	if open:
		drive.tap(KEY_TAB)
	await _settle()
	# X goes round what lies in reach, whatever the answer to G, and never to the stone beyond it.
	var told := {}
	for i in 3:
		await _look(drive, open)
		told[hud.target] = _prompt(drive, open)
		drive.tap(KEY_X)
	if told.keys() != [HERB, 93, 94]:
		return "a standing traveller reaches %s" % [told]
	for i in 3:
		var id: int = told.keys()[i]
		if told[id] != "足もと　" + world.names[id]:
			return "%s is told as '%s'" % [world.names[id], told[id]]
	# The stone beyond the reach has a rim as well; what is refused at hand has none.
	if _rimmed(drive) != ([] if open else [HERB, 71]):
		return "Alt rims %s for a standing traveller" % [_rimmed(drive)]
	# The fall leaves a target chosen by X behind.
	drive.tap(KEY_X)
	world.fallen = true
	var failure := await _nothing_offered(drive, open)
	if failure != "" or not world.attempts.is_empty():
		return "after the fall: %s %s" % [failure, world.attempts]
	world.fallen = false
	await _look(drive, open)
	if hud.target != HERB or not _prompt(drive, open).contains("足もと　薬草"):
		return "standing again, the herb is not offered: %s" % _prompt(drive, open)
	drive.tap(KEY_G)
	return "" if world.attempts == [HERB] else "standing again, G asked for %s" % [world.attempts]


## Nothing on the ground is named, chosen, ringed, rimmed or ordered, and no line tells of the fall.
func _nothing_offered(drive: Driver, open: bool) -> String:
	var port: RefCounted = drive.view.port
	var hud: Label = drive.view.pickup
	await _look(drive, open)
	var before: int = port.issued.size()
	for key: Key in [KEY_NONE, KEY_X, KEY_G]:
		if key != KEY_NONE:
			drive.tap(key)
			await _look(drive, open)
		if hud.target != 0 or _prompt(drive, open) not in ["", SAVED] or _folio(drive).notice.visible:
			return "target %d, prompt '%s'" % [hud.target, _prompt(drive, open)]
	if port.issued.size() != before:
		return "sent %s" % [port.issued.slice(before)]
	for marker: Node3D in drive.view.objects._markers.values():
		var ring := marker.get_node_or_null("Body/Ring") as Node3D
		if ring != null and ring.is_visible_in_tree():
			return "a ring still marks a thing"
	return "" if _rimmed(drive).is_empty() else "Alt rims %s" % [_rimmed(drive)]


## The HUD is written with the frame. The open folio reads it when the nodes process.
func _look(drive: Driver, open: bool) -> void:
	drive.frame(0.0)
	if open:
		await _settle()


## What G would take, which only the ring on the ground marks, and what the open folio says.
func _prompt(drive: Driver, open: bool) -> String:
	var folio: Inventory = _folio(drive)
	if folio.book.visible != open or (drive.view.pickup.self_modulate.a != 0) == open:
		return "both or neither of the prompt and the folio show"
	var hud: Label = drive.view.pickup
	return ("足もと　%s" % hud._choices[hud.target] if hud.target else "") + (folio._footer.text if open else "")


func _rimmed(drive: Driver) -> Array:
	drive.hold(KEY_ALT, true)
	drive.frame(0.0)
	var ids: Array = drive.view.objects.rimmed()
	drive.hold(KEY_ALT, false)
	drive.frame(0.0)
	return ids
