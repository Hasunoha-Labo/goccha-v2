extends "folio_stage.gd"
## The folio's drawing, words, commands and failures on a fixed observation. folio_live_test.gd
## plays it on the real world, folio_input_test.gd where it stands and what it takes as input.
const ItemLook := preload("res://explore/item_look.gd")
const Previews := preload("item_previews.gd")


func _suite() -> String:
	return "inventory_test"


func _cases() -> Array:
	return [_fixture, _quiet, _placement, _medicine, _pictures, _hotbar, _appraisal, _broken, _compact]


## The tray's shared scale when every model is drawn at it, each axis alike, or only as small as
## its own footprint needs; -1 when any model is enlarged, squashed or off that scale.
func _scales() -> float:
	var shared: float = ui._tray.shared_scale
	for node: Node3D in ui._tray._mesh_nodes:
		if node is MeshInstance3D:
			var each := node.transform.basis.get_scale()
			var box: Vector2i = _box_of(node)
			var expected: float = ui._tray.item_scale(node.mesh, box, shared, _entry_of(node).get("appearance", ""))
			if not (is_equal_approx(each.x, expected) and is_equal_approx(each.y, expected) and is_equal_approx(each.z, expected)):
				return -1.0
	return shared


## A model that reaches past its own footprint (it would overlap a neighbour or the case), or "".
func _spill() -> String:
	for node: Node3D in ui._tray._mesh_nodes:
		if node is MeshInstance3D:
			var box := Vector2(_box_of(node))
			var drawn: AABB = node.transform * node.mesh.get_aabb()
			if drawn.size.x > box.x + 0.001 or drawn.size.y > box.y + 0.001:
				return "%s spills out of its %s footprint: %s" % [node.mesh.resource_name, box, drawn.size]
	return ""


## The footprint of the row a tray model belongs to.
func _box_of(node: Node3D) -> Vector2i:
	return _entry_of(node).get("size", Vector2i.ONE)


## What was drawn there, found by its centre cell.
func _entry_of(node: Node3D) -> Dictionary:
	var centre: Vector3 = node.get_parent().position
	for entry: Dictionary in ui._render:
		var middle := Vector2(entry.pos) + Vector2(entry.size) * 0.5
		if middle.is_equal_approx(Vector2(centre.x, -centre.y)):
			return entry
	return {}


## A wrapped card line whose last line is a stray fragment (under a quarter of its widest line),
## found by breaking each label at its laid-out width with the text server, or "".
func _short_last_line() -> String:
	var server := TextServerManager.get_primary_interface()
	for label: Label in ui.card.find_children("*", "Label", true, false):
		# A line of separate fields may end on a short field; only running text can leave a stray end.
		if label.size.x < 1.0 or label.get_line_count() < 2 or label.text.contains("\n"):
			continue
		var font := label.get_theme_font("font")
		var size := label.get_theme_font_size("font_size")
		var shaped := server.create_shaped_text()
		server.shaped_text_add_string(shaped, label.text, font.get_rids(), size)
		var breaks := server.shaped_text_get_line_breaks(shaped, label.size.x, 0,
				TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE)
		if breaks.size() / 2 != label.get_line_count():
			server.free_rid(shaped)
			return "card line %s: %d lines drawn, %d measured" % [label.text, label.get_line_count(), breaks.size() / 2]
		server.free_rid(shaped)
		var widest := 0.0
		var last := 0.0
		for i in range(0, breaks.size(), 2):
			last = font.get_string_size(label.text.substr(breaks[i], breaks[i + 1] - breaks[i]), HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
			widest = maxf(widest, last)
		if last < widest / 4.0:
			return "card line %s leaves a stray last line" % label.text
	return ""


## Fields the card broke apart: each must stand whole on one drawn line, a value with its unit.
func _split_field(fields: Array) -> String:
	for field: String in fields:
		var whole := false
		for label: Label in ui.card.find_children("*", "Label", true, false):
			var lines := label.text.split("\n")
			if label.get_line_count() != lines.size():
				continue
			for line in lines:
				whole = whole or line.contains(field)
		if not whole:
			return "the card splits %s" % field
	return ""


## The model key the tray was asked to draw for a row ("" is v1's wrapped parcel).
func _look(id: int) -> String:
	for entry: Dictionary in ui._render:
		if entry.primary_id == id:
			return entry.appearance
	return "absent"


func _named(id: int) -> bool:
	var name := ui.bag.row(id).name
	return _node("Item%d" % id).find_children("*", "Label", true, false).any(func(l: Label) -> bool: return l.text == name)


func _fixture() -> String:
	var failure := await _mount()
	if failure != "":
		return failure
	if not ui.bag.ok() or ui.spread or _node("EquipmentPage").is_visible_in_tree():
		return "fixture rejected or Tab opened more than the bag: %s" % [ui.bag.errors]
	failure = await _gear()
	if failure != "" or not ui.spread:
		return "%s, both pages in the game's window %s" % [failure, ui.spread]
	if not root.get_visible_rect().encloses(ui.book.get_global_rect()) or not root.get_visible_rect().encloses(ui.hotbar.get_global_rect()):
		return "folio or hotbar outside the window"
	if ui.book.get_global_rect().intersects(ui.hotbar.get_global_rect()):
		return "folio covers the hotbar"
	if _node("Socket_hand") == null or _node("Socket_body") == null or _node("Socket_head") != null or _node("Socket_feet") != null:
		return "sockets are not exactly the wearable slots (hand, body)"
	var card := await _hover(_center("Item11"))
	for part in ["未鑑定の槍", "未鑑定", "武器", "現在の装備　鉄製の剣", "勢い 30　硬さ 60"]:
		if not card.contains(part):
			return "missing inspection: %s in %s" % [part, card]
	if card.contains("teleport") or card.contains("右クリック"):
		return "unknown action or fixed key help shown"
	# The card's labels take their wrapping width when its container lays them out.
	await _frame()
	var stray := _short_last_line()
	if stray != "":
		return stray
	var split := _split_field(["間合い 1.5 m", "予備 0.16 秒 / 硬直 0.25 秒", "4.2s"])
	if split != "":
		return split
	for label: Label in ui.card.find_children("*", "Label", true, false):
		if label.text.begins_with("未鑑定：") and label.size.x < Card.TEXT_WIDTH * 0.7:
			return "the description is squeezed to %s px" % label.size.x
	# An unidentified piece publishes no numbers, and its weight is only its type's usual one.
	if card.contains("比較") or card.contains("重さ") or card.contains("+0.6"):
		return "a difference against an unidentified spear: %s" % card
	if not await _shot("spread"):
		return "spread capture"
	var whetstone := await _hover(_center("Item15"))
	if not whetstone.contains("砥石") or whetstone.contains("鉄製の剣") or whetstone.contains("重さ"):
		return "stale comparison on a non-gear row"
	if _look(11) != "" or _look(15) != "whetstone" or _named(15):
		return "unappraised parcel or whetstone model wrong: %s %s" % [_look(11), _look(15)]
	if _look(16) != "-" or not _named(16):
		return "an unregistered look is not named in its well"
	var scale := _scales()
	if scale <= 0.0 or scale > ui._tray.CELLS_PER_UNIT:
		return "tray models do not share one uniform scale: %s" % scale
	var spill := _spill()
	if spill != "":
		return spill
	if not _button("装備品"):
		return "filter missing"
	await _frame()
	if _scales() != scale:
		return "filtering changed the shared scale"
	if _node("Item12").mouse_filter != Control.MOUSE_FILTER_IGNORE or not _button("すべて"):
		return "gear filter left supplies active"
	await _frame()
	return ""


## Notices, a pending appraisal and their expiry change words only; the tray is rebuilt only
## when the observation or the open state changes.
func _quiet() -> String:
	var hit := _node("Item12")
	var model: Node = ui._tray._mesh_nodes[0]
	var prompt := ui._footer.text
	ui._notify("通知")
	for i in 3:
		await _frame()
	ui._appraisal = {"id": 11, "identified": false, "retry_tick": -1, "name": "槍",
			"deadline": Time.get_ticks_msec() + 60000}
	for i in 3:
		await _frame()
	if _node("Item12") != hit or ui._tray._mesh_nodes[0] != model:
		return "tray rebuilt during a notice or a pending appraisal"
	ui._appraisal.deadline = 0
	await _frame()
	if not ui._appraisal.is_empty() or not ui._footer.text.contains("まだ分からない") or _node("Item12") != hit:
		return "appraisal timeout not told, or rebuilt the tray: %s" % ui._footer.text
	ui._notice_left = 0.0001
	await _frame()
	if ui._footer.text != prompt or _node("Item12") != hit:
		return "notice expiry rebuilt the tray or left the footer: %s" % ui._footer.text
	world.objects.bag.items[1].count = 2
	port.objects = world.object_snapshot()
	await _frame()
	if _node("Item12") == hit or not ui.bag.row(12).count == 2:
		return "a real row change was not drawn"
	world.objects.bag.items[1].count = 3
	port.objects = world.object_snapshot()
	await _frame()
	return ""


func _placement() -> String:
	world.commands.clear()
	var start := _center("Item11")
	var cell := 52.0 * ui.book.scale.x
	var end := start + Vector2(2, 0) * cell
	_left(start, true)
	_motion(end)
	if not ui._cursor.visible:
		return "no held model while dragging"
	var held: MeshInstance3D = ui._held._mesh_nodes[0] if not ui._held._mesh_nodes.is_empty() and ui._held._mesh_nodes[0] is MeshInstance3D else null
	if ui._held.shared_scale != ui._tray.shared_scale or (held != null and not is_equal_approx(held.transform.basis.get_scale().x, ui._tray.item_scale(held.mesh, Vector2i(1, 4), ui._tray.shared_scale, ""))):
		return "the held model is not drawn at the tray's scale"
	_left(end, false)
	# The ring is held at the tray's scale (only shrunk if its own footprint needs it), then let go.
	_left(_center("Item17"), true)
	_motion(_center("Item17") + Vector2(cell, 0))
	var ring: MeshInstance3D = ui._held._mesh_nodes[0] if not ui._held._mesh_nodes.is_empty() else null
	if ring == null or not is_equal_approx(ring.transform.basis.get_scale().x, ui._tray.item_scale(ring.mesh, Vector2i.ONE, ui._tray.shared_scale, "silver_ring")):
		return "the held ring is not drawn at the tray's scale"
	if not await _shot("held_ring"):
		return "held ring capture"
	drive.tap(KEY_ESCAPE)
	_left(_center("Item17") + Vector2(cell, 0), false)
	if not world.commands.slice(1).is_empty() or ui._cursor.visible:
		return "escape did not cancel the ring drag: %s" % [world.commands]
	# Pressed on the spear's third cell, so its top lands two columns right on the same line.
	if world.commands != [[11, "move", 2, 0]] or _center("Item11") != start:
		return "wrong grabbed cell or speculative move: %s" % [world.commands]
	await _frame()
	_left(start, true)
	_motion(end)
	drive.tap(KEY_T)
	if not ui._cursor.visible:
		return "rotating dropped the held item"
	_left(end, false)
	if world.commands.slice(1) != [[11, "rotate", -1, -1]]:
		return "T during drag must rotate without a stale move in the same frame: %s" % [world.commands]
	await _frame()
	_left(start, true)
	_motion(_center("Socket_hand"))
	_left(_center("Socket_hand"), false)
	await _frame()
	_left(_center("Socket_hand"), true)
	_motion(_center("Item12") + Vector2(cell, 0))
	_left(_center("Item12") + Vector2(cell, 0), false)
	await _frame()
	if not _button("自動整理"):
		return "organize buttons missing"
	await _frame()
	if not _button("重量順"):
		return "organize buttons missing"
	await _frame()
	var expected := [[11, "equip", -1, -1], [13, "unequip", -1, -1], [0, "pack", -1, -1], [0, "sort_weight", -1, -1]]
	if world.commands.slice(2) != expected:
		return "socket or organize commands: %s" % [world.commands]
	return ""


## One world unit of an item is this many cells, each 0.1875 on a side (#120).
const TRAY_CELLS_PER_UNIT := 1.0 / 0.1875
## The #138 data rounds ratios to four places and accepts meshes within 3 %.
const SCALE_TOLERANCE := 0.05


## The displayed longest side in tray cells, read straight from the shared #138 data: the
## physical ratio to the protagonist times the owner's display multiplier, applied once.
func _data_cells(key: String) -> float:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/human_scale.json"))
	var row: Dictionary = data.appearances[key]
	return float(row.ratio) * float(data.reference.standing_height) * float(row.get("display", 1.0)) * TRAY_CELLS_PER_UNIT


## A drawn model's longest side in its tray's cells, and its longest side on screen in pixels,
## projected through that tray's own camera and placed by its container.
func _extent(tray: Control, node: MeshInstance3D) -> Vector2:
	var box: AABB = node.global_transform * node.mesh.get_aabb()
	var camera: Camera3D = tray._camera
	var place := tray.get_global_transform_with_canvas()
	var screen := Rect2(place * camera.unproject_position(box.position), Vector2.ZERO)
	for corner in 8:
		screen = screen.expand(place * camera.unproject_position(box.get_endpoint(corner)))
	return Vector2(maxf(box.size.x, maxf(box.size.y, box.size.z)), maxf(screen.size.x, screen.size.y))


## The salve (a medicine, 1.5x in #138) is drawn at the shared data's size in the tray and the
## same size on screen while held; measured from the drawn meshes, not the tray's helpers.
func _medicine() -> String:
	await _frame()
	var expected := _data_cells("salve")
	if expected >= 1.0:
		return "the salve's data size %.3f no longer fits one cell unclipped" % expected
	var lying: MeshInstance3D = null
	for node: Node3D in ui._tray._mesh_nodes:
		if node is MeshInstance3D and _box_of(node) == Vector2i.ONE and node.mesh == ItemLook.mesh("salve", ""):
			lying = node
	if lying == null:
		return "no drawn salve in the tray"
	var before := _extent(ui._tray, lying)
	# Picking it up redraws the tray without it, so keep only what was measured.
	var model := lying.mesh
	if absf(before.x / expected - 1.0) > SCALE_TOLERANCE:
		return "tray salve is %.3f cells, the data says %.3f" % [before.x, expected]
	var at := _center("Item12")
	_left(at, true)
	_motion(at + Vector2(0, 52.0 * ui.book.scale.x))
	var held: MeshInstance3D = ui._held._mesh_nodes[0] if not ui._held._mesh_nodes.is_empty() else null
	if held == null or held.mesh != model:
		return "no held salve"
	var during := _extent(ui._held, held)
	if not await _shot("held_salve"):
		return "held salve capture"
	drive.tap(KEY_ESCAPE)
	_left(at, false)
	if absf(during.x / expected - 1.0) > SCALE_TOLERANCE:
		return "held salve is %.3f cells, the data says %.3f" % [during.x, expected]
	if absf(during.y / before.y - 1.0) > SCALE_TOLERANCE:
		return "held salve is %.1f px on screen, %.1f px in the tray" % [during.y, before.y]
	return ""


## A shine depends on where it is seen from, so every place on a page of pictures is seen from one
## side, or a dark blade would be white in some of them (#138). No piece is cut off by the camera.
func _pictures() -> String:
	var camera: Camera3D = ui.previews._pages[0].get_camera_3d()
	var corner := Vector3(-1.0, 1.0, 0.0) * Previews.SIDE * 0.5
	var turn := rad_to_deg((camera.position - corner).angle_to(camera.position + corner))
	if turn > 2.0:
		return "the view turns by %.1f degrees over a page" % turn
	for look: String in ItemLook.MODELS.keys() + ItemLook.FORMS:
		for slot: String in ["", "hand", "body"]:
			var bounds := ItemLook.mesh(look, "").get_aabb()
			var framed := Previews.framing(bounds, slot) * bounds
			for i in 8:
				if not camera.is_position_in_frustum(framed.get_endpoint(i)):
					return "%s in the %s frame is cut off at %s" % [look, slot, framed.get_endpoint(i)]
	return ""


func _hotbar() -> String:
	world.commands.clear()
	world.refusal = "no_space"
	_motion(Vector2(4, 4))
	# The worn sword only offers unequip, so it is not a quick item.
	if ui.hotbar.bound.slice(0, 4) != [11, 12, 14, 0]:
		return "hotbar did not take the usable items in order: %s" % [ui.hotbar.bound]
	drive.tap(KEY_2)
	drive.tap(KEY_2)
	await _frame()
	if world.commands != [[12, "use", -1, -1]] or not ui._footer.text.contains("鞄に空きがない"):
		return "refusal: %s %s" % [world.commands, ui._footer.text]
	world.refusal = ""
	_motion(_center("Item14"))
	drive.tap(KEY_9)
	if ui.hotbar.bound[8] != 14 or ui.hotbar.bound[2] != 0:
		return "hover + digit did not move the item to slot 9: %s" % [ui.hotbar.bound]
	drive.click(MOUSE_BUTTON_LEFT, _center("Quick9"))
	await _frame()
	var salve := _center("Item12")
	_left(salve, true, true)
	_left(salve, false)
	await _frame()
	if world.commands.slice(1) != [[14, "equip", -1, -1], [12, "use", -1, -1]]:
		return "hotbar click or double click: %s" % [world.commands]
	if not await _shot("hotbar"):
		return "hotbar capture"
	return ""


func _appraisal() -> String:
	world.commands.clear()
	port.snapshot = {"tick": 300}
	# A failed attempt answers with a retry tick 20 seconds (64 ticks each) ahead.
	world.on_accept = func(_id: int, action: String) -> void:
		if action == "identify":
			var tried: Dictionary = world.objects.bag.items[0]
			tried.actions.erase("identify")
			tried.retry_tick = 300 + 64 * 20
	drive.click(MOUSE_BUTTON_RIGHT, _center("Item11"))
	# The menu's entries are laid out by their containers on the next frame.
	await _frame()
	if not ui.menu.visible or _button("teleport") or not _button("自分で鑑定"):
		return "menu offers the wrong entries"
	if not ui._footer.text.contains("鑑定しています"):
		return "appraisal not acknowledged: %s" % ui._footer.text
	await _frame()
	if not ui._footer.text.contains("正体は分からなかった　再鑑定まであと約 20 秒") or ui._footer.text.contains("tick"):
		return "failed appraisal not reported with a readable retry: %s" % ui._footer.text
	drive.click(MOUSE_BUTTON_RIGHT, _center("Item11"))
	await _frame()
	var notes := ui.menu.find_children("*", "Label", true, false).filter(func(l: Label) -> bool: return l.text.contains("あと約 20 秒"))
	if notes.is_empty() or _button("自分で鑑定"):
		return "pending retry not shown as a note"
	if not _button("巻物で鑑定"):
		return "scroll appraisal missing"
	if not ui._footer.text.contains("鑑定しています"):
		return "reported a result before the observation changed: %s" % ui._footer.text
	var spear: Dictionary = world.objects.bag.items[0]
	spear.merge({"identified": true, "name": "鉄製の槍", "description": "勢い 28　硬さ 60　間合い 2.25 m　予備 0.31 秒 / 硬直 0.38 秒", "durability": {"points": 45, "max": 45, "condition": "good"},
			"actions": ["equip", "move", "rotate"], "retry_tick": null, "appearance": "spear",
			"gear_stats": {"force": 28, "hardness": 60, "reach": 2304, "windup_ticks": 20, "recovery_ticks": 24}}, true)
	port.objects = world.object_snapshot()
	await _frame()
	if not ui._footer.text.contains("鑑定結果　鉄製の槍"):
		return "late result not reported: %s" % ui._footer.text
	var card := await _hover(_center("Item11"))
	if not card.contains("勢い 28") or card.contains("未鑑定"):
		return "card stale after reveal: %s" % card
	# The differences appear with the numbers, in a card that already has its final height, and
	# follow the worn sword breaking and being mended under the resting pointer.
	var shown := ui.card.size
	await _frame()
	if ui.card.size != shown:
		return "the comparison appears as %s and settles to %s" % [shown, ui.card.size]
	var sword: Dictionary = world.objects.bag.items[2]
	var numbers: Dictionary = sword.gear_stats
	for known: bool in [true, false, true]:
		if known:
			sword.gear_stats = numbers
		else:
			sword.erase("gear_stats")
		port.objects = world.object_snapshot()
		await _frame()
		card = await _hover(_center("Item11"))
		for part in ["比較（装備中の鉄製の剣）", "勢い -2", "間合い +0.75 m", "予備 +0.16 秒", "硬直 +0.13 秒", "重さ +0.6s"]:
			if card.contains(part) != known:
				return "the worn sword's numbers are %s, but the card says: %s" % ["known" if known else "gone", card]
		if card.contains("現在の装備　鉄製の剣") == known:
			return "the worn sword is named wrongly: %s" % card
	if _look(11) != "spear" or _named(11) or ui.hotbar.bound[0] != 11:
		return "revealed look not drawn for the same observed id: %s" % _look(11)
	if world.commands != [[11, "identify", -1, -1], [11, "identify_scroll", -1, -1]]:
		return "appraisal commands: %s" % [world.commands]
	world.on_accept = Callable()
	if not await _shot("identified"):
		return "identified capture"
	return ""


func _broken() -> String:
	world.commands.clear()
	var rows := _rows()
	drive.click(MOUSE_BUTTON_RIGHT, _center("Item12"))
	rows.remove_at(1)
	_observe(rows)
	await _frame()
	if _button("使う") or ui.menu.visible:
		return "menu kept a row the observation dropped"
	rows[0].erase("x")
	_observe(rows)
	await _frame()
	if ui.bag.ok():
		return "accepted a row without x"
	_left(_center("Item14"), true, true)
	_left(_center("Item14"), false)
	_button("自動整理")
	drive.tap(KEY_1)
	await _frame()
	if not world.commands.is_empty():
		return "sent from a broken observation: %s" % [world.commands]
	if not ui._footer.text.contains("読み取れない"):
		return "broken observation not disclosed: %s" % ui._footer.text
	_observe(_rows())
	# Let the notice run out so later pages show the restored bag, not the old warning.
	ui._notice_left = 0.0001
	await _frame()
	if ui._footer.text.contains("読み取れ"):
		return "the warning outlived the restored observation: %s" % ui._footer.text
	return ""


func _compact() -> String:
	ui.size = Vector2(520, 550)
	await _frame()
	if ui.spread or not _node("BagPage").visible or ui.gear_open:
		return "the narrow folio does not keep the bag page"
	var tag := _center("GearTag")
	var failure := await _gear()
	if failure != "":
		return failure
	if _center("GearTag") != tag:
		return "the tag went from %s to %s as the pages changed places" % [tag, _center("GearTag")]
	if not ui.book.get_global_rect().encloses(_node("Socket_hand").get_global_rect()) or _node("BagPage").visible:
		return "body page overflow or both pages visible"
	if not Rect2(Vector2.ZERO, ui.size).encloses(ui.book.get_global_rect()):
		return "folio outside the narrow area"
	if not await _shot("compact"):
		return "compact capture"
	failure = await _gear(false)
	if failure != "" or not _node("BagPage").visible:
		return "cannot return to the bag page: %s" % failure
	if _travelled():
		return "click through: %s" % [drive.view.port.issued]
	return ""
