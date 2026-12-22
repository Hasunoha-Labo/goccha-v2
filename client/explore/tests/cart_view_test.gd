extends "res://explore/tests/world_target_test.gd"
## A hand cart on the scripted world: how it stands and follows, the way to it by click and by menu,
## and the window on it, which tells nothing while somebody pulls it and stays when it is empty.

const CartView := preload("res://explore/cart_view.gd")
const Foreground := preload("res://explore/foreground.gd")
const CART := 32
const HERBS := 41
## What the menu only tells.
const NOTES := ["空っぽだ", "人が引いている"]


## A world with a cart at `at`. What it holds is in `loot`.
class Carted extends Field:
	var at := Vector2.ZERO
	var seen := true
	var pulled := false
	var heading := 0.7

	func object_snapshot() -> Dictionary:
		return super().merged({"carts": [{"observed_id": CART, "position": Vector2i(at * UNIT), "heading": heading,
				"pulled": pulled, "visible": seen, "last_seen_tick": 0}]})

	func query_loot(id: Variant) -> Dictionary:
		if id != CART:
			return super(id)
		var reason := "unavailable" if not seen else "pulled" if pulled else "out_of_reach" if _distance(at) > 1.5 else ""
		return {"reason": reason, "items": loot[CART].duplicate(true) if reason == "" else [], "take_all_blocked": ""}

	func loot_action(id: Variant, item: Variant, action: Variant, _x := -1, _y := -1) -> String:
		log.append(["loot_action", id, item, action])
		loot[id] = []
		return ""


func _cases() -> Array:
	return [_rests_on_the_ground_whichever_way_it_stands, _follows_without_a_jump, _drawn_as_it_was_left,
			_the_menu_tells_what_it_knows, _a_click_opens_it_and_it_stays_when_empty, _a_pulled_one_says_so,
			_one_taken_along_ends_the_order]


func _leave(at: Vector2, state := {}) -> void:
	if drive != null and is_instance_valid(drive.view):
		await drive.dispose()
	field = Carted.new(ScriptedWorld.meadow(Vector2i(34, 34)), START)
	field.at = at
	field.loot = {CART: [LootRows.good_row(HERBS, {"name": "薬草", "weight_g": 100, "slot": "", "identified": true,
			"description": "", "appearance": "", "actions": ["take"], "width": 1, "height": 1})]}
	for key: String in state:
		field.set(key, state[key])
	drive = Driver.new(self, field)
	drive.frame(0.0)
	drive.frame(0.6)
	field.log.clear()


func _drawn() -> Node3D:
	return drive.view.carts.shown(CART)


## Over every direction and every moment of being let down: its lowest corner is just in the ground,
## it stands over its place, and only let down do the shafts, its front, point up.
func _rests_on_the_ground_whichever_way_it_stands() -> String:
	var view := CartView.new()
	root.add_child(view)
	var cart: Node3D = view._make(1)
	var corners: PackedVector3Array = cart.body.mesh.get_faces()
	var dice := RandomNumberGenerator.new()
	dice.seed = 115
	var wrong := ""
	for i in 40:
		cart.yaw = dice.randf_range(-PI, PI)
		cart.tip = [0.0, 1.0, dice.randf()][i % 3]
		var pose: Transform3D = view._pose(cart)
		var low := INF
		var high := -INF
		var middle := Vector3.ZERO
		for corner in corners:
			var at := pose * corner
			low = minf(low, at.y)
			high = maxf(high, at.y)
			middle += at / corners.size()
		var ahead := pose.basis * Vector3.BACK
		var level := Vector2(ahead.x, ahead.z).normalized()
		if absf(low + CartView.SUNK) > 0.001 or Vector2(middle.x, middle.z).length() > 0.25 or high > 1.1 \
				or level.dot(Vector2(sin(cart.yaw), cos(cart.yaw))) < 0.999 \
				or absf(ahead.y - CartView.SIZE * sin(CartView.TIPPED * cart.tip)) > 0.001:
			wrong = "yaw %.2f, tip %.2f: from %.3f to %.3f, middle %s, front %s" % [cart.yaw, cart.tip, low, high, middle, ahead]
			break
	view.free()
	return wrong


## Seen a step or a jump further, it is never drawn faster than CATCH_UP and comes to where it is
## seen; far off it is there at once.
func _follows_without_a_jump() -> String:
	await _leave(START + Vector2(0.0, -3.0), {"pulled": true})
	var dice := RandomNumberGenerator.new()
	dice.seed = 116
	var frame := 1.0 / 60.0
	for i in 30:
		var before: Vector3 = _drawn().position
		field.at += Vector2.from_angle(dice.randf_range(-PI, PI)) * [0.04, 0.625, 1.4][i % 3]
		field.heading = dice.randf_range(-PI, PI)
		for step in 40:
			drive.view.port.objects = field.object_snapshot()
			drive.view.carts.refresh(drive.view.port, drive.view.terrain, frame)
			var now: Vector3 = _drawn().position
			if Vector2(now.x - before.x, now.z - before.z).length() > CartView.CATCH_UP * frame + 0.001:
				return "it jumped from %s to %s" % [before, now]
			before = now
		if Vector2(before.x, before.z).distance_to(field.at) > 0.002 or absf(angle_difference(_drawn().yaw, field.heading)) > 0.001:
			return "it never came to %s, turned %.2f: %s, %.2f" % [field.at, field.heading, before, _drawn().yaw]
	field.at += Vector2(3.0, 0.0)
	drive.view.port.objects = field.object_snapshot()
	drive.view.carts.refresh(drive.view.port, drive.view.terrain, frame)
	return "" if absf(_drawn().position.x - field.at.x) < 0.002 else "far off it was still drawn on its way"


func _drawn_as_it_was_left() -> String:
	await _leave(START + Vector2(0.0, -3.0))
	var port: RefCounted = drive.view.port
	var stands := func() -> bool: return Foreground.bodies(port.player_point(), port).any(
			func(body: Vector2) -> bool: return body.distance_to(field.at) < 0.002)
	if _drawn() == null or _drawn().tip != 1.0 or _drawn().body.material_overlay != null or not stands.call():
		return "in sight, left standing, it is drawn as %s" % _drawn()
	field.seen = false
	for i in 30:
		drive.frame()
	if _drawn() == null or _drawn().body.material_overlay == null or stands.call():
		return "out of sight it is not drawn as remembered"
	field.pulled = true
	drive.frame()
	if _drawn() != null:
		return "one that was last seen in somebody's hands is still drawn there"
	field.seen = true
	drive.frame()
	return "" if _drawn() != null and _drawn().tip == 0.0 else "in somebody's hands it is not level"


func _the_menu_tells_what_it_knows() -> String:
	var near := START + Vector2(0.0, -1.2)
	var far := START + Vector2(1.5, -3.0)
	var walk := ["近づいて中を見る", "近づく"]
	for row: Array in [[near, {}, ["中を見る"]], [near, {"loot": {CART: []}}, ["空っぽだ"]], [far, {}, walk],
			[far, {"seen": false}, walk], [near, {"pulled": true}, ["人が引いている", "近づく"]],
			[far, {"pulled": true, "loot": {CART: []}}, ["人が引いている", "近づく"]]]:
		await _leave(row[0], row[1])
		drive.click(MOUSE_BUTTON_RIGHT, _pixel(row[0], Pointer.CART, CART))
		var told: Array = _menu().menu._main_box.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text)
		var offers: Array = row[2].filter(func(label: String) -> bool: return label not in NOTES)
		if not _menu().is_open() or _labels() != offers or row[2].any(func(label: String) -> bool: return label not in told + offers) \
				or _menu()._title(_menu().target) != "荷車":
			return "%s offers %s and says %s" % [row, _labels(), told]
	return "" if field.log.is_empty() else "the menus sent %s" % [field.log]


func _a_click_opens_it_and_it_stays_when_empty() -> String:
	await _leave(START + Vector2(1.5, -3.0))
	_click_on(MOUSE_BUTTON_LEFT, _pixel(field.at, Pointer.CART, CART))
	if not _until(func() -> bool: return drive.view.loot.visible):
		return "it never opened: %s" % [field.log]
	var loot: Control = drive.view.loot
	if loot.source_id != CART or loot._title.text != "荷車" or loot.find_child("Loot%d" % HERBS, true, false) == null:
		return "the window is on %s, called %s" % [loot.source_id, loot._title.text]
	drive.tap(KEY_R)
	drive.frame()
	return "" if _drawn() != null and field.loot[CART].is_empty() else "the emptied cart is gone"


## Clicked from afar or taken up while its window is open, it is told why nothing can be seen in it.
func _a_pulled_one_says_so() -> String:
	var why := "人が引いている荷車は調べられない"
	for before: bool in [true, false]:
		await _leave(START + Vector2(0.0, -1.2), {"pulled": before})
		_click_on(MOUSE_BUTTON_LEFT, _pixel(field.at, Pointer.CART, CART))
		if not before:
			if not _until(func() -> bool: return drive.view.loot.visible):
				return "it never opened"
			field.pulled = true
		for i in 3:
			drive.frame()
		var loot: Control = drive.view.loot
		if loot.visible or drive.view._status.text != why:
			return "pulled %s: open %s, told '%s'" % ["before" if before else "meanwhile", loot.visible, drive.view._status.text]
	return ""


## On the way to a remembered one that has gone meanwhile the walk ends where it stood, for good.
func _one_taken_along_ends_the_order() -> String:
	await _leave(START + Vector2(1.0, -3.4), {"seen": false})
	_click_on(MOUSE_BUTTON_LEFT, _pixel(field.at, Pointer.CART, CART))
	drive.frame()
	if not drive.view.orders.active():
		return "no order on a remembered cart"
	if not _until(func() -> bool: return not drive.view.orders.active()):
		return "the order never ended"
	return "" if not drive.view.loot.visible else "a window opened on nothing"
