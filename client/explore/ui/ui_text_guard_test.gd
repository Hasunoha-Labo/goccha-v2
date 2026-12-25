extends SceneTree
## Guards live HUD, folio and exploration windows against unapproved tooltips, hover cards
## (`InspectionCard.watch_text`) and explanatory prose (#60, #120, #138). Inspecting the mounted
## Control tree after Godot evaluates every loop, helper default argument and scene property catches
## additions, replacements and duplicates without static GDScript parsing heuristics.

const BagRows := preload("res://explore/inventory/bag_rows.gd")
const Driver := preload("res://explore/tests/driver.gd")
const InspectionCard := preload("res://explore/ui/inspection_card.gd")
const ItemCard := preload("res://explore/inventory/item_card.gd")
const ItemText := preload("res://explore/inventory/item_text.gd")
const JourneySlots := preload("res://explore/journey_slots.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
const StatusPanel := preload("res://explore/ui/status_panel.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")
const WorldPort := preload("res://explore/world_port.gd")

## Exact ratified non-close, non-reset tooltips on mounted exploration Controls:
## key = "<panel>|<control text or name>|<tooltip_text>" -> exact occurrence count.
const RATIFIED_TOOLTIPS := {
	"Inventory|Tab|鞄": 1,
	"Inventory|K|状態": 1,
	"Inventory|自動整理|まとめられる品をまとめ、大きい品から左上へ詰めて空き枠を作る": 1,
	"Inventory|重量順|重い品から左上へ並べる": 1,
	"DefeatWindow|記録を読み込む|旅の記録がない": 1,
}

## Exact ratified InspectionCard hover cards (`watch_text`):
## key = "<title>|<description>" -> exact occurrence count.
const RATIFIED_HOVER_CARDS := {
	"HP　体力|ダメージを受けると減り、0になると力尽きる。": 1,
	"SP　スタミナ|空腹のあいだ減っていく。": 1,
	"満腹度|時間とともに減り、重い荷を背負って歩くと多く減る。食事で回復する。空腹になるとSPが減り、飢餓ではHPも減る。": 1,
	"積載重量（荷）|重い荷を背負って歩くと、満腹度が多く減る。": 1,
	"所持金|品を売ると増え、買うと減る。倒れて街へ運ばれると、一部を礼拝堂に納める。": 1,
}

## Exact ratified explanatory sentences permitted on live Controls, refusals and item cards.
const RATIFIED_PROSE := {
	"このまま重ねていると、装備の頁が開く": true,
	"まとめられる品をまとめ、大きい品から左上へ詰めて空き枠を作る": true,
	"同じ品を入手すると自動補充。右クリックで登録解除。": true,
	"まだ手がかりが掴めない。しばらく時間を置こう。": true,
	"鑑定できる未鑑定の品がない。": true,
	"性能は、鞄に入れると分かる。": true,
	"店の金が足りない。残りは棚の品で受け取れる": true,
	"地図は、タイトル画面の「ニューゲーム」で選べます": true,
	"まだ記録していません。": true,
	"この旅の記録は、別の画面で書き換えられました。": true,
	"この旅の記録は、なくなっています。": true,
	"記録せずに戻ると、続きから遊べません。": true,
	"倒れているので、ここからは記録できません。": true,
	"いまの旅を記録できなかったので、タイトルへ戻っていません": true,
	"タイトルへ戻ります": true,
	"空きが足りません": true,
	"重量を超えます": true,
	"今はできません": true,
	"一時停止中です": true,
	"その位置には置けません": true,
	"手が届きません": true,
	"拾う窓の定義を確認してください。": true,
	"棚墓には骨しか残っていない。": true,
}

const PANELS := [
	"StatusPanel", "PickupHud", "CompassClock", "Inventory", "Chart",
	"DefeatWindow", "LootPanel", "ShopPanel", "WorldMenu", "PauseDesk", "GraphicsWindow",
]

var drive: Driver
var _temp_journeys: DirAccess


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_temp_journeys = DirAccess.create_temp("ui_guard_journeys", true)
	JourneySlots.folder = _temp_journeys.get_current_dir()
	root.size = Driver.game_window()
	var texts := WorldPort.definitions()
	drive = Driver.new(
		self,
		GocchaExplore.expedition(
			WorldPort.SEED, GocchaExplore.DEFAULT_RADIUS_M,
			texts[0], texts[1], texts[2], texts[3], texts[4]
		).world
	)
	drive.frame(0)
	await process_frame
	await process_frame
	# Gather issued ground items into the bag (keeping two on the ground so both bag and ground item
	# surfaces are populated) before auditing live HUD, folio cards and DefeatWindow.
	var gather_err := drive.gather(2)
	if gather_err != "":
		push_error("ui_text_guard_test: failed to gather items into bag: %s" % gather_err)
		quit(1)
		return
	drive.frame(0)
	await process_frame
	await process_frame
	# Populate StatusPanel hover cards and DefeatWindow's no-record disabled load button tooltip.
	drive.view.status_panel.refresh(drive.view.port)
	drive.view.defeat._show(
		drive.view.port,
		{
			"reason": "", "at_rest": true, "left": [], "cause": "hunger", "by": "",
			"place": Vector2i.ZERO, "refuge": Vector2i.ZERO, "underground": false,
			"journeyed": 10, "minutes": 60, "paid_money": 0, "refuge_building": "",
		}
	)
	await process_frame
	await Runner.run(
		self,
		[
			_mounted_tooltips_match_ratified_multiset,
			_mounted_hover_cards_match_ratified_multiset,
			_mounted_controls_and_cards_hold_no_unapproved_prose,
			_generated_mutations_are_caught,
		],
		func() -> void:
			await drive.dispose(),
		func(count: int) -> String:
			return "ui_text_guard_test: %d cases" % count
	)


static func _panel_of(node: Node) -> String:
	var cur: Node = node
	while cur != null:
		var nm := String(cur.name)
		if PANELS.has(nm):
			return nm
		cur = cur.get_parent()
	return "Explore"


static func _control_caption(control: Control) -> String:
	if control is Button:
		var btn_text := (control as Button).text.strip_edges()
		if btn_text != "":
			return btn_text
	for child: Node in control.find_children("*", "Label", true, false):
		var lbl := (child as Label).text.strip_edges()
		if lbl != "":
			return lbl
	return String(control.name)


static func _is_close_or_reset_tooltip(panel: String, tip: String) -> bool:
	if tip.contains("。") or tip.length() > 28:
		return false
	if tip.begins_with("閉じる (") and tip.ends_with(")"):
		return true
	if panel == "GraphicsWindow" and tip.ends_with("を初期設定に戻す") and tip.length() > 9:
		return true
	return false


static func _audit_tooltips(subtree: Node, expected: Dictionary) -> Array[String]:
	var counts := {}
	var nodes: Array[Node] = [subtree]
	nodes.append_array(subtree.find_children("*", "Control", true, false))
	for raw: Node in nodes:
		if not (raw is Control):
			continue
		var control := raw as Control
		var tip := control.tooltip_text.strip_edges()
		if tip == "":
			continue
		var panel := _panel_of(control)
		if _is_close_or_reset_tooltip(panel, tip):
			continue
		var key := "%s|%s|%s" % [panel, _control_caption(control), tip]
		counts[key] = int(counts.get(key, 0)) + 1

	var errors: Array[String] = []
	for key: String in counts.keys():
		var got := int(counts[key])
		var want := int(expected.get(key, 0))
		if got != want:
			errors.append(
				"[ui_tooltip] %s (found %d, expected %d)\n  Fix: remove unapproved or duplicate tooltip_text; convey behavior through voxel objects, icons or unavailability reasons (#60, #120)."
				% [key, got, want]
			)
	for key: String in expected.keys():
		if not counts.has(key):
			errors.append(
				"[ui_tooltip] missing ratified tooltip %s (expected %d)\n  Fix: if an existing tooltip was intentionally removed or reworded with owner approval, shrink RATIFIED_TOOLTIPS in ui_text_guard_test.gd."
				% [key, int(expected[key])]
			)
	return errors


static func _audit_hover_cards(subtree: Node, expected: Dictionary) -> Array[String]:
	var counts := {}
	var nodes: Array[Node] = [subtree]
	nodes.append_array(subtree.find_children("*", "Control", true, false))
	for raw: Node in nodes:
		if not (raw is Control):
			continue
		var control := raw as Control
		var meta: Variant = control.get_meta(InspectionCard.TEXT_META, [])
		if meta is Array and (meta as Array).size() >= 2:
			var arr := meta as Array
			var key := "%s|%s" % [str(arr[0]), str(arr[1])]
			counts[key] = int(counts.get(key, 0)) + 1

	var errors: Array[String] = []
	for key: String in counts.keys():
		var got := int(counts[key])
		var want := int(expected.get(key, 0))
		if got != want:
			errors.append(
				"[ui_hover_card] %s (found %d, expected %d)\n  Fix: do not attach new or duplicate InspectionCard.watch_text hover explanations without owner approval (#60, #120)."
				% [key, got, want]
			)
	for key: String in expected.keys():
		if not counts.has(key):
			errors.append(
				"[ui_hover_card] missing ratified hover card %s (expected %d)\n  Fix: update RATIFIED_HOVER_CARDS in ui_text_guard_test.gd when removing legacy hover prose."
				% [key, int(expected[key])]
			)
	return errors


static func _looks_like_explanatory_prose(text: String) -> bool:
	var t := text.strip_edges()
	if t.length() < 10:
		return false
	if RATIFIED_PROSE.has(t):
		return false
	if t.ends_with("は空っぽだ。") or t.ends_with("で目を覚ました。") or t.ends_with("礼拝堂に納めた。") or t.ends_with("に残っている。"):
		return false
	if t.begins_with("探索中は ") and t.ends_with(" で性能表示を切り替えられます"):
		return false
	if t.contains("。"):
		return true
	if t.ends_with("ます") or t.ends_with("ません") or t.ends_with("ください"):
		return true
	if t.contains("、") and t.length() >= 38:
		return true
	return false


static func _audit_prose_in_tree(subtree: Node) -> Array[String]:
	var errors: Array[String] = []
	var nodes: Array[Node] = [subtree]
	nodes.append_array(subtree.find_children("*", "Control", true, false))
	for raw: Node in nodes:
		var text := ""
		if raw is Label:
			text = (raw as Label).text
		elif raw is Button:
			text = (raw as Button).text
		elif raw is RichTextLabel:
			text = (raw as RichTextLabel).text
		if text != "" and _looks_like_explanatory_prose(text):
			errors.append(
				"[ui_prose] %s/%s: unapproved explanatory prose %s\n  Fix: cut explanatory sentences from HUD and windows; keep only concise labels, numerical comparisons and unavailability reasons (#60, #120)."
				% [_panel_of(raw), String(raw.name), text.strip_edges()]
			)
	return errors


func _mounted_tooltips_match_ratified_multiset() -> String:
	var errors := _audit_tooltips(drive.view, RATIFIED_TOOLTIPS)
	return "\n".join(errors)


func _mounted_hover_cards_match_ratified_multiset() -> String:
	var errors := _audit_hover_cards(drive.view, RATIFIED_HOVER_CARDS)
	if not errors.is_empty():
		return "\n".join(errors)
	# Also verify the no-food load description constant stays concise and unchanged.
	if StatusPanel.LOAD_TEXT_NO_FOOD != "背負っている荷の重さと、背負える上限。":
		return "[ui_hover_card] unexpected LOAD_TEXT_NO_FOOD: %s" % StatusPanel.LOAD_TEXT_NO_FOOD
	return ""


func _mounted_controls_and_cards_hold_no_unapproved_prose() -> String:
	var errors := _audit_prose_in_tree(drive.view)
	var sample_row := BagRows.Row.new()
	sample_row.name = "鉄製の剣"
	sample_row.durability = {"points": 2, "max": 20, "condition": "worn"}
	for condition: String in ["worn", "broken"]:
		var notice := ItemText.wear(sample_row, condition)
		if _looks_like_explanatory_prose(notice):
			errors.append("[ui_prose] ItemText.wear(%s): %s\n  Fix: keep wear/break notices terse without explanatory sentences (#120)." % [condition, notice])

	for reason_code: String in ItemText.BAG_REASONS.keys():
		var msg := str(ItemText.BAG_REASONS[reason_code])
		if _looks_like_explanatory_prose(msg):
			errors.append("[ui_prose] ItemText.BAG_REASONS[%s]: %s\n  Fix: keep refusal reason concise." % [reason_code, msg])
	for pickup_code: String in ItemText.PICKUP_REASONS.keys():
		var msg := str(ItemText.PICKUP_REASONS[pickup_code])
		if _looks_like_explanatory_prose(msg):
			errors.append("[ui_prose] ItemText.PICKUP_REASONS[%s]: %s\n  Fix: keep pickup refusal concise." % [pickup_code, msg])

	for waiting_entry: Array in ItemCard.waiting_rows("薬草軟膏"):
		if waiting_entry[0] is String and _looks_like_explanatory_prose(str(waiting_entry[0])):
			errors.append("[ui_prose] ItemCard.waiting_rows: %s\n  Fix: remove unapproved waiting-slot prose." % str(waiting_entry[0]))

	# Exercise real bridge item descriptions (crates/sim/items/src/equipment.rs) through ItemCard.item_rows
	# and ground-item cards through WorldMenu._item_rows, asserting both collections are non-empty.
	var bag := BagRows.read(drive.view.port.objects.bag)
	if not bag.ok() or bag.rows.is_empty():
		errors.append("[ui_prose] bag must be valid and non-empty during ItemCard audit (rows=%d, errors=%s)" % [bag.rows.size(), bag.errors])
	for row: BagRows.Row in bag.rows:
		for card_line: Array in ItemCard.item_rows(row, bag, ItemText.BAG_REASONS[BagContract.COOLDOWN]):
			if card_line[0] is String and _looks_like_explanatory_prose(str(card_line[0])):
				errors.append("[ui_prose] ItemCard.item_rows(%s): %s\n  Fix: keep item descriptions to compact stats and comparisons (#60, #138)." % [row.name, str(card_line[0])])

	var ground_items: Array = drive.view.port.objects.items
	if ground_items.is_empty():
		errors.append("[ui_prose] ground items must be non-empty during world item card audit")
	for world_item: Dictionary in ground_items:
		var desc := str(world_item.get("description", ""))
		if desc != "" and _looks_like_explanatory_prose(desc):
			errors.append("[ui_prose] world item %s description: %s\n  Fix: keep item descriptions to compact stats (#60, #138)." % [str(world_item.get("name", "")), desc])
		var found := {"kind": drive.view.menu.Pointer.ITEM, "id": int(world_item.observed_id)}
		for ground_line: Array in drive.view.menu._item_rows(found):
			if ground_line[0] is String and _looks_like_explanatory_prose(str(ground_line[0])):
				errors.append("[ui_prose] WorldMenu._item_rows(%s): %s\n  Fix: keep world item card prose concise (#60)." % [str(world_item.get("name", "")), str(ground_line[0])])

	return "\n".join(errors)


func _generated_mutations_are_caught() -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261225
	var card := InspectionCard.new()
	var inventory_node: Control = drive.view.inventory

	for trial: int in 24:
		var mode := trial % 6
		if mode == 0:
			# Table-driven button addition inside Inventory (exact Round 4 harness-inventory-table-tooltip case 1).
			var extra_btn := UiStyle.button("整理%d" % trial, func() -> void: pass, "新しいヒント_%d" % rng.randi_range(100, 9999))
			inventory_node.add_child(extra_btn)
			var errs := _audit_tooltips(drive.view, RATIFIED_TOOLTIPS)
			inventory_node.remove_child(extra_btn)
			extra_btn.free()
			if errs.is_empty() or not errs[0].contains("Fix:"):
				return "trial %d (extra table button tooltip) escaped audit" % trial
		elif mode == 1:
			# Mutating an existing organize button's tooltip wording (exact Round 4 case 2).
			var weight_btn: Button = null
			for child: Node in inventory_node.find_children("*", "Button", true, false):
				if (child as Button).text == "重量順":
					weight_btn = child as Button
					break
			if weight_btn == null:
				card.free()
				return "could not locate 重量順 button in mounted Inventory"
			var saved_tip := weight_btn.tooltip_text
			weight_btn.tooltip_text = "軽い品から並べる_%d" % rng.randi_range(10, 999)
			var errs := _audit_tooltips(drive.view, RATIFIED_TOOLTIPS)
			weight_btn.tooltip_text = saved_tip
			if errs.size() < 2:
				card.free()
				return "trial %d (mutated table tooltip wording) escaped audit: %s" % [trial, errs]
		elif mode == 2:
			# Duplicating an already-ratified tooltip onto a second button.
			var dup_btn := UiStyle.button("重量順", func() -> void: pass, "重い品から左上へ並べる")
			inventory_node.add_child(dup_btn)
			var errs := _audit_tooltips(drive.view, RATIFIED_TOOLTIPS)
			inventory_node.remove_child(dup_btn)
			dup_btn.free()
			if errs.is_empty():
				card.free()
				return "trial %d (duplicate ratified tooltip) escaped audit" % trial
		elif mode == 3:
			# Default-argument / helper fallback tooltip leak onto a normally tooltip-free filter button.
			var filter_btn: Button = inventory_node._filter_buttons[trial % inventory_node._filter_buttons.size()]
			var saved_filter_tip := filter_btn.tooltip_text
			filter_btn.tooltip_text = "既定ヒント_%d" % rng.randi_range(1, 999)
			var errs := _audit_tooltips(drive.view, RATIFIED_TOOLTIPS)
			filter_btn.tooltip_text = saved_filter_tip
			if errs.is_empty():
				card.free()
				return "trial %d (filter button default tooltip leak) escaped audit" % trial
		elif mode == 4:
			# Extra or duplicate InspectionCard.watch_text hover card.
			var probe := Control.new()
			drive.view.status_panel.add_child(probe)
			if trial % 12 == 4:
				card.watch_text(probe, StatusPanel.HP_TITLE, StatusPanel.HP_TEXT)
			else:
				card.watch_text(probe, "見出し%d" % trial, "新しい説明カードを追加します。")
			var errs := _audit_hover_cards(drive.view, RATIFIED_HOVER_CARDS)
			drive.view.status_panel.remove_child(probe)
			probe.free()
			if errs.is_empty() or not errs[0].contains("Fix:"):
				card.free()
				return "trial %d (hover card intrusion) escaped audit" % trial
		else:
			# Unapproved explanatory prose sentence mounted on a HUD/folio Label.
			var prose_lbl := UiStyle.label("このボタンを押すと鞄の中の品物を自動的に売却します。（試行%d）" % trial)
			inventory_node.add_child(prose_lbl)
			var errs := _audit_prose_in_tree(drive.view)
			inventory_node.remove_child(prose_lbl)
			prose_lbl.free()
			if errs.is_empty() or not errs[0].contains("Fix:"):
				card.free()
				return "trial %d (unapproved prose Label) escaped audit" % trial

	card.free()
	return ""
