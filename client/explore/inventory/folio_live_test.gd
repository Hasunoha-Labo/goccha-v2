extends "folio_stage.gd"
const Contract := preload("bag_rows.gd")
const EncumbranceView := preload("res://explore/ui/encumbrance_view.gd")
## Plays the folio on the real world and bridge: supplies picked up at the departure, worn, taken
## off, and the keys the open bag takes or leaves.


func _suite() -> String:
	return "folio_live_test"


func _cases() -> Array:
	return [_live, _attack_key, _compared, _single_page]


## Stands in for whatever sits under the folio (the pause menu): counts the escapes left to it.
class EscapeProbe:
	extends Node
	var seen := 0

	func _unhandled_input(event: InputEvent) -> void:
		var key := event as InputEventKey
		if key != null and key.pressed and key.physical_keycode == KEY_ESCAPE:
			seen += 1


func _live() -> String:
	if drive.view.pickup.target == 0:
		return "no supplies within reach at the departure"
	# Every supply: the pieces to compare, the scroll that identifies one, and the rations.
	var stuck := drive.gather()
	if stuck != "":
		return stuck
	drive.tap(KEY_TAB)
	await _frame()
	if not ui.book.visible or drive.view.pickup.self_modulate.a != 0:
		return "expected exactly one bag"
	# A valid world must never show a read error (#156 rows carry every contract field).
	if not ui.bag.ok() or ui._footer.text.contains("読み取れ"):
		return "live observation rejected: %s" % [ui.bag.errors]
	var weapon: Variant = null
	for row in ui.bag.rows:
		# Wearing a piece identifies it; the unidentified sword is left for _identified.
		if row.slot == "hand" and row.identified and not row.equipped and row.offers(BagContract.EQUIP):
			weapon = row
	if weapon == null:
		return "no hand weapon among the supplies: %s" % [ui.bag.rows.map(func(r: Variant) -> String: return r.name)]
	var at := _center("Item%d" % weapon.id)
	var card := await _hover(at)
	if not card.contains(weapon.name) or not card.contains("武器"):
		return "live card: %s" % card
	stuck = await _gear()
	if stuck != "":
		return stuck
	drive.click(MOUSE_BUTTON_LEFT, at)
	drive.click(MOUSE_BUTTON_LEFT, ui.book.get_global_rect().get_center())
	drive.click(MOUSE_BUTTON_RIGHT, at)
	if not ui.menu.visible:
		return "no context menu on a live row"
	# Dismissing the menu over open ground must not walk there.
	drive.click(MOUSE_BUTTON_LEFT, Vector2(ui.size.x - 6, ui.size.y * 0.5))
	if ui.menu.visible or _travelled():
		return "menu dismissal: travel %s" % [drive.view.port.issued]
	await _frame()
	_left(at, true)
	_motion(_center("Socket_hand"))
	_left(_center("Socket_hand"), false)
	await _frame()
	var worn = ui.bag.worn("hand")
	if worn == null or worn.id != weapon.id or _node("Item%d" % weapon.id) != null:
		return "the real bridge did not put the weapon in the hand socket"
	# The card now tells of the worn weapon: its new rows fill it from the top with no space left.
	await _hover(_center("Socket_hand"))
	await _frame()
	var last: Control = ui.card._body.get_child(-1)
	if not ui.card.visible or ui.card.get_global_rect().end.y - last.get_global_rect().end.y > 24.0:
		return "the card %s is taller than its rows, which end at %s" % [ui.card.get_global_rect(), last.get_global_rect().end]
	if not await _shot("live"):
		return "live capture"
	_left(_center("Socket_hand"), true, true)
	_left(_center("Socket_hand"), false)
	await _frame()
	if ui.bag.worn("hand") != null or _node("Item%d" % weapon.id) == null or _travelled():
		return "double click did not unequip through the bridge, or travelled: %s" % [drive.view.port.issued]
	var armour: Variant = null
	for row in ui.bag.rows:
		if row.slot == "body" and not row.equipped and row.offers(BagContract.EQUIP):
			armour = row
	if armour == null:
		return "no body armour among the supplies: %s" % [ui.bag.rows.map(func(r: Variant) -> String: return "%s/%s" % [r.name, r.slot])]
	_left(_center("Item%d" % armour.id), true, true)
	_left(_center("Item%d" % armour.id), false)
	await _frame()
	worn = ui.bag.worn("body")
	if worn == null or worn.id != armour.id or _travelled():
		return "double click did not put the armour in the body socket"
	# ESC closes the topmost layer only: the menu, then the bag. With nothing open it is left
	# unhandled for the pause menu (owned by the menu author) underneath.
	var below := EscapeProbe.new()
	drive.view.add_child(below)
	drive.click(MOUSE_BUTTON_RIGHT, _center("Item%d" % weapon.id))
	drive.tap(KEY_ESCAPE)
	if ui.menu.visible or not ui.book.visible or below.seen != 0:
		return "escape did not close only the menu"
	drive.tap(KEY_ESCAPE)
	await _frame()
	if ui.book.visible or below.seen != 0:
		return "escape did not close only the bag"
	if drive.view.pickup.self_modulate.a != 1:
		return "closed state not restored"
	var panel: Control = drive.view.status_panel
	if ui.loadout.visible == (panel.visible and panel.weight_pill.visible):
		return "the closed bag's load is told %s" % ("twice" if ui.loadout.visible else "nowhere")
	drive.tap(KEY_ESCAPE)
	below.queue_free()
	if not drive.view.get_node("PauseDesk").busy():
		return "escape with the bag closed must open the pause menu"
	drive.tap(KEY_ESCAPE)
	return ""


## J strikes a nearby foe with the bag closed and never one only seen from afar or with the bag
## open; a held press is dropped by opening it.
func _attack_key() -> String:
	var view := drive.view
	var struck := func() -> bool:
		view._attack_left = 0.0
		drive.tap(KEY_J)
		return view._attack_left > 0.0
	var here: Vector2i = view.port.snapshot.player.position
	var radius: int = view.port.snapshot.near_units
	var near := here + Vector2i(radius, 0)
	var afar := here + Vector2i(radius + 1, 0)
	if not view.port.is_near(near) or view.port.is_near(afar):
		return "near-sight rule did not separate %s and %s" % [near, afar]
	view.port.objects["combatants"] = [{"observed_id": 5, "phase": "idle", "position": afar}]
	if view.pickup.is_bag_open() or struck.call():
		return "J chose a foe only seen from afar"
	view.port.objects["combatants"] = [{"observed_id": 5, "phase": "idle", "position": near}]
	if view.pickup.is_bag_open() or not struck.call():
		return "J is not taken with the bag closed"
	drive.tap(KEY_TAB)
	view.port.objects["combatants"] = [{"observed_id": 5, "phase": "idle", "position": near}]
	if not view.pickup.is_bag_open() or struck.call():
		return "J is taken with the bag open"
	view._attack_target = 5
	view._attack_left = 0.5
	var issued: int = view.port.issued.size()
	view._continue_attack_input(0.0)
	if view._attack_target != 0 or view.port.issued.size() != issued:
		return "a held attack went on behind the open bag"
	drive.tap(KEY_TAB)
	await _frame()
	return ""


## With two identified weapons from the departure, the card tells the published difference, and a
## saved and resumed journey tells every card in the same words.
func _compared() -> String:
	drive.tap(KEY_TAB)
	await _frame()
	var known := ui.bag.rows.filter(func(r: Contract.Row) -> bool: return r.slot == "hand" and not r.gear.is_empty())
	if known.size() < 2 or ui.bag.worn("hand") != null:
		return "expected two identified weapons and an empty hand: %s" % [ui.bag.rows.map(func(r: Contract.Row) -> String: return r.name)]
	# On goes the one whose force the unidentified sword does not share: the spear.
	known.sort_custom(func(a: Contract.Row, b: Contract.Row) -> bool: return a.gear.force < b.gear.force)
	var other: Contract.Row = known[1]
	_left(_center("Item%d" % known[0].id), true, true)
	_left(_center("Item%d" % known[0].id), false)
	await _frame()
	var worn := ui.bag.worn("hand")
	if worn == null or worn.id != known[0].id:
		return "the weapon was not put on"
	var card := await _hover(_center("Item%d" % other.id))
	var change: int = other.gear.force - worn.gear.force
	if not card.contains("比較（装備中の%s）" % worn.name) or (change != 0 and not card.contains("勢い %+d" % change)):
		return "%s against %s: %s" % [other.name, worn.name, card]
	if not await _shot("compare"):
		return "no capture"
	var failure := await _identified(worn)
	if failure != "":
		return failure
	var saves := DirAccess.create_temp("gear")
	var path := saves.get_current_dir().path_join("journey")
	if drive.view.port.save_journey(path) != "":
		return "could not save"
	var resumed := WorldPort.new(WorldPort.resume_journey(path).world)
	resumed.observe()
	var after := Contract.read(resumed.objects.bag)
	for row in ui.bag.rows:
		if not after.ok() or Card.item_rows(after.row(row.id), after, "") != Card.item_rows(row, ui.bag, ""):
			return "%s reads differently after resuming" % row.name
	drive.tap(KEY_TAB)
	await _frame()
	return ""


## The card of the unidentified sword gives no difference from `worn`, not even of the weight, and
## the true one once the scroll has told what it is.
func _identified(worn: Contract.Row) -> String:
	var unknown := ui.bag.rows.filter(func(r: Contract.Row) -> bool: return not r.identified)
	if unknown.size() != 1 or not unknown[0].gear.is_empty():
		return "expected one unidentified piece without numbers: %s" % [unknown]
	var weighs := EncumbranceView.grams(unknown[0].weight_g)
	var id: int = unknown[0].id
	var at := _center("Item%d" % id)
	var card := await _hover(at)
	if not card.contains("現在の装備") or card.contains("比較（") or card.contains("重さ") or not card.contains(weighs) or card.contains("銀"):
		return "the card tells of an unidentified piece: %s" % card
	drive.click(MOUSE_BUTTON_RIGHT, at)
	await _frame()
	if not _button("巻物で鑑定"):
		return "the menu offers no scroll"
	await _frame()
	var known := ui.bag.row(id)
	if not known.identified or known.gear.is_empty() or known.gear.force == worn.gear.force:
		return "the scroll did not tell the sword's numbers: %s" % [known.gear]
	card = await _hover(at)
	# A ported material by its whole name, and the weight it showed all along.
	if not card.contains("銀製の剣") or not card.contains(weighs):
		return "the card does not name the silver sword: %s" % card
	var lighter := "重さ -" + EncumbranceView.grams(worn.weight_g - known.weight_g)
	if not card.contains("比較（装備中の%s）" % worn.name) or not card.contains(lighter) \
			or not card.contains("勢い %+d" % (known.gear.force - worn.gear.force)):
		return "the identified piece: %s" % card
	return "" if await _shot("identified") else "no capture"


## On either page of the narrow folio the close button ends the tab rail, and a click on it closes
## the bag.
func _single_page() -> String:
	drive.tap(KEY_TAB)
	ui.size = Vector2(520, 550)
	await _frame()
	for page: String in ["bag", "body"]:
		if page == "body":
			var failure := await _gear()
			if failure != "":
				return failure
		var rail: Rect2 = ui._tabs.root.get_global_rect()
		var close: Rect2 = ui._tabs.close_button.get_global_rect()
		var inset := (rail.end.x - close.end.x) / ui.book.scale.x
		if ui.spread or _node("BagPage").visible == ui.gear_open or ui.gear_open != (page == "body") or inset < 0.0 or inset > 6.0:
			return "%s page, gear %s: close at %s in the rail %s" % [page, ui.gear_open, close, rail]
		if not await _shot("single_" + page):
			return "no capture"
		drive.view.port.issued.clear()
		drive.click(MOUSE_BUTTON_LEFT, close.get_center())
		await _frame()
		if ui.book.visible or drive.view.pickup.is_bag_open() or _travelled():
			return "the close button of the %s page: open %s, %s" % [page, ui.book.visible, drive.view.port.issued]
		drive.tap(KEY_TAB)
		await _frame()
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	drive.tap(KEY_TAB)
	await _frame()
	return ""
