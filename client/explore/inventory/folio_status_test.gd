extends "folio_stage.gd"
## The folio beside the character's own condition: what the status lines say while it covers
## them, the load's tier and threshold as the world publishes them, and its place below the
## real status panel with every row shown.
const SelfVitals := preload("res://explore/ui/self_vitals.gd")
const EncumbranceView := preload("res://explore/ui/encumbrance_view.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")
const Widgets := preload("res://explore/ui/wave2_widgets.gd")
const VITALS := {"sp": 40, "max_sp": 60, "hunger": 700, "max_hunger": 1000, "hunger_tier": "normal",
		"needs_food": true, "burden_tier": "normal", "burden_threshold_permille": 850}
const OWN := {"observed_id": 0, "kind": "player", "position": Vector2i(12800, 12800), "heading": 0.0,
		"phase": "idle", "phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": "", "hp": 25, "max_hp": 36}


func _suite() -> String:
	return "folio_status_test"


func _cases() -> Array:
	return [_status_lines, _save_messages, _mount, _burden, _below_the_panel]


## On the real world: the open folio hides the status lines it covers and says the pause and the
## pickup result itself, on either page; closing it hands both back, each said once.
func _status_lines() -> String:
	var view := drive.view
	var folio := ui
	if view.pickup.target == 0:
		return "nothing to pick up at the departure"
	drive.tap(KEY_G)
	await _frame()
	var result: String = folio._feedback
	if not result.contains("拾った") or not view._status.text.contains(result) or not view._status.visible or folio.notice.visible:
		return "closed pickup: folio %s, notice %s, status %s" % [result, folio.notice.visible, view._status.text]
	drive.tap(KEY_TAB)
	drive.tap(KEY_SPACE)
	await _frame()
	if view._status.visible or not folio.book.visible:
		return "the status lines still show under the open folio"
	if not folio._footer.text.contains(result) or not folio._footer.text.contains("一時停止中") or folio.notice.visible:
		return "the bag page says %s, notice %s" % [folio._footer.text, folio.notice.visible]
	folio.size = Vector2(693, 733)
	await _frame()
	drive.click(MOUSE_BUTTON_LEFT, _center("GearTag"))
	await _frame()
	if folio._left_page.visible or not folio.notice.visible or folio._notice_text.text != folio._footer.text:
		return "the body page says %s" % ("nothing" if not folio.notice.visible else folio._notice_text.text)
	if not folio.book.get_global_rect().encloses(folio.notice.get_global_rect()):
		return "the notice %s leaves the folio %s" % [folio.notice.get_global_rect(), folio.book.get_global_rect()]
	drive.click(MOUSE_BUTTON_LEFT, _center("GearTag"))
	folio.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	drive.tap(KEY_TAB)
	await _frame()
	if not view._status.visible or not view._status.text.contains("一時停止中") or folio.notice.visible:
		return "closed again: status %s %s, notice %s" % [view._status.visible, view._status.text, folio.notice.visible]
	# The folio's own words have no other place, so they stay beside the pause.
	folio._notify("鞄に空きがない")
	if not folio.notice.visible or folio._notice_text.text != "鞄に空きがない":
		return "the folio's own notice is lost with the bag closed"
	folio._notice_left = 0.0001
	drive.tap(KEY_SPACE)
	await _frame()
	return "still shown or paused" if folio.notice.visible or view.port.paused else ""


## F5 and F9 with the folio open: the question and the outcome are told in the folio on either
## page, never under or over it, and a question another key or message replaced is not answered.
func _save_messages() -> String:
	var view := drive.view
	var saves := DirAccess.create_temp("folio")
	var slot: Node = view.get_node("JourneySave")
	var toast: CanvasLayer = slot.get_node("JourneyNotice")
	slot.path = saves.get_current_dir().path_join("journey")
	current_scene = view
	drive.tap(KEY_TAB)
	drive.tap(KEY_F9)
	await _frame()
	if toast.visible or not ui._footer.text.contains("旅の記録がありません"):
		return "no record: toast %s, folio %s" % [toast.visible, ui._footer.text]
	drive.tap(KEY_F5)
	await _frame()
	if not slot.has_record() or not ui._footer.text.contains("保存しました"):
		return "F5 in the folio: %s" % ui._footer.text
	var before := FileAccess.get_file_as_bytes(slot.path)
	drive.frame()
	var item := _center("Item%d" % view.port.objects.bag.items[0].observed_id)
	var question := "未保存"
	drive.tap(KEY_F9)
	await _frame()
	if not ui._footer.text.contains(question):
		return "no confirmation before the menu: %s" % ui._footer.text
	drive.click(MOUSE_BUTTON_RIGHT, item)
	await _frame()
	if not ui.menu.visible or ui._footer.text.contains(question):
		return "right click must open the menu and withdraw %s" % question
	drive.tap(KEY_ESCAPE)
	await _frame()
	if ui.menu.visible or not ui.book.visible or ui._footer.text.contains(question):
		return "Esc must close only the menu and withdraw %s: %s" % [question, ui._footer.text]
	drive.tap(KEY_F9)
	await _frame()
	if current_scene != view or FileAccess.get_file_as_bytes(slot.path) != before or not ui._footer.text.contains(question):
		return "one press after Esc answered %s" % question
	drive.tap(KEY_SHIFT)
	# Esc must also cancel a question asked after opening the menu.
	drive.click(MOUSE_BUTTON_RIGHT, item)
	drive.tap(KEY_F9)
	await _frame()
	if not ui.menu.visible or not ui._footer.text.contains(question):
		return "no confirmation with the menu open"
	drive.tap(KEY_ESCAPE)
	await _frame()
	if ui.menu.visible or slot.notice.visible or ui._footer.text.contains(question):
		return "Esc on the menu left %s pending" % question
	# A key the folio takes, and a message of its own, each withdraw the question.
	for withdraw: Callable in [drive.tap.bind(KEY_T), ui._notify.bind("鞄を整理した")]:
		drive.tap(KEY_F9)
		await _frame()
		if not ui._footer.text.contains(question):
			return "the folio does not ask before loading: %s" % ui._footer.text
		withdraw.call()
		await _frame()
		if ui._footer.text.contains(question):
			return "a withdrawn question still stands: %s" % ui._footer.text
		drive.tap(KEY_SPACE)
		drive.frame()
		drive.tap(KEY_F9)
		if current_scene != view or not slot.notice.text.contains(question):
			return "a withdrawn question was answered"
		slot.cancel_pending()
	# The longest lines, beside the pause and the ground, on both pages of the narrow folio.
	ui.size = Vector2(693, 733)
	for text: String in [slot.WORDS.elsewhere,
			"前の版のゲームの記録なので読み込めません（記録は形式 12、この版は形式 13）"]:
		slot._notice(text)
		await _frame()
		if not ui._footer.text.contains(text) or ui._footer.get_line_count() * ui._footer.get_line_height() > ui._footer.size.y:
			return "the bag page cuts %s: %d lines in %s" % [ui._footer.text, ui._footer.get_line_count(), ui._footer.size]
		var failure := await _gear()
		if failure != "":
			return failure
		var told := ui.notice.get_global_rect()
		if not ui.notice.visible or not ui._notice_text.text.contains(text) or not ui.book.get_global_rect().encloses(told):
			return "the body page tells %s at %s in %s" % [ui._notice_text.text, told, ui.book.get_global_rect()]
		if not await _shot("save_body"):
			return "no capture"
		failure = await _gear(false)
		if failure != "":
			return failure
	await _frame()
	if not await _shot("save_bag"):
		return "no capture"
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui._notice_left = 0.0001
	drive.tap(KEY_TAB)
	slot._notice("旅の記録を保存しました")
	await _frame()
	current_scene = null
	if not toast.visible or ui.notice.visible:
		return "closed: the toast is %s, the folio's notice %s" % [toast.visible, ui.notice.visible]
	slot._clear()
	return "still paused" if view.port.paused else ""


## The gauge, its readout and icon follow the published tier and threshold, also when only
## those change; they are never worked out from the weight, and nothing is marked without them.
func _burden() -> String:
	var cases := [
		[null, -1.0, "normal"],
		[{}, 0.85, "normal"],
		[{"burden_tier": "overburdened", "burden_threshold_permille": 855}, 0.855, "overburdened"],
		[{"burden_tier": "overloaded", "burden_threshold_permille": 400, "needs_food": false}, 0.4, "overloaded"],
		[{"burden_threshold_permille": 1000}, -1.0, "normal"],
		[{"burden_tier": "overburdened", "burden_threshold_permille": 1200}, -1.0, "overburdened"],
		[{"burden_threshold_permille": 850.0}, -1.0, "normal"],
		[null, -1.0, "normal"],
	]
	for case: Array in cases:
		port.snapshot = {"vitals": null if case[0] == null else VITALS.merged(case[0], true)}
		await process_frame
		await process_frame
		var look: Dictionary = EncumbranceView.style(case[2])
		for foot: Dictionary in [ui._weight, ui._loadout_weight]:
			var told := "%s: ratio %s, text %s, rim %s" % [case, foot.bar.threshold_ratio, foot.text.text, foot.bar.border_color]
			if not is_equal_approx(foot.bar.threshold_ratio, case[1]) or not foot.bar.show_threshold_label:
				return told
			if foot.bar.border_color != look.rim or foot.bar._col_mid != look.gauge[1] \
					or foot.text.get_theme_color("font_color") != look.text \
					or foot.icon.texture != UiStyle.voxel_texture(Widgets.weight_icon_name(case[2])):
				return told
		if case[1] == 0.855 and ui._weight.bar.threshold_text() != "85.5%":
			return "the mark reads %s" % ui._weight.bar.threshold_text()
	return ""


## The folio below the real panel with health, stamina, food and load, in v1's window, today's
## and a narrow one.
func _below_the_panel() -> String:
	var panel: Control = drive.view.status_panel
	port.objects["combatants"] = [OWN]
	port.snapshot = {"vitals": VITALS}
	panel.refresh(port)
	panel.size = panel.get_combined_minimum_size()
	for row: Control in [panel._hp_row, panel._sp_row, panel._food_row, panel.weight_pill]:
		if not row.visible:
			return "a row of the panel is missing: %s" % row.name
	# The panel and the folio word one load alike. The published tier stands, whatever the rounded
	# weight would suggest: 28960 g reads as the full 29.0s and 999 g never as 1.0s.
	for load: Array in [[999, "0.99s / 29.0s"], [28960, "29.0s / 29.0s"], [26780, "26.8s / 29.0s"]]:
		port.objects.bag.merge({"weight_g": load[0], "max_weight_g": 29000}, true)
		panel.refresh(port)
		await process_frame
		await process_frame
		for text: Label in [panel.weight_value, ui._weight.text, ui._loadout_weight.text]:
			if text.text != load[1]:
				return "%d g reads %s" % [load[0], text.text]
		if ui._weight.text.get_theme_color("font_color") != EncumbranceView.style("normal").text:
			return "%d g changed the published tier" % load[0]
	panel.size = panel.get_combined_minimum_size()
	for area: Vector2 in [Vector2(1360, 820), Vector2(1080, 640), Vector2(693, 733)]:
		ui.size = area
		await process_frame
		await process_frame
		var failure := _stands(area, panel)
		if failure == "":
			failure = await _gear()
		if failure == "":
			failure = _stands(area, panel)
		if failure == "":
			failure = await _gear(false)
		if failure != "":
			return "%s below a panel of %s: %s" % [area, panel.size, failure]
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await process_frame
	if not await _shot("status"):
		return "no capture"
	# The closed bag leaves the load to the panel, and tells it itself without one.
	drive.tap(KEY_TAB)
	for vitals: Variant in [VITALS, null]:
		port.snapshot = {"vitals": vitals}
		panel.refresh(port)
		await process_frame
		await process_frame
		if panel.weight_pill.visible != (vitals != null) or ui.loadout.visible == panel.weight_pill.visible:
			return "closed bag: the panel's load is %s, the folio's %s" % [panel.weight_pill.visible, ui.loadout.visible]
	return ""
